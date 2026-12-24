import AVFoundation
import Foundation

/// Hands samples to the system's encoder and closes the file, without waiting forever for either.
///
/// The encoder works in another process. When it hangs, the writer keeps saying "writing" and its
/// inputs are simply never ready again; when the writer fails or is cancelled they are not either.
struct EncoderFeed {
    /// What a track has to offer when its input is ready.
    enum Step {
        case sample(CMSampleBuffer)
        /// Something was read, but it is not meant for the file.
        case skipped
        /// Nothing is left, apart from this sample if there is one.
        case end(CMSampleBuffer?)
    }

    struct Track {
        let input: any SampleInput
        let next: () throws -> Step
    }

    let writer: any SampleWriter
    /// How long the encoder may take nothing at all before it counts as stalled. A busy encoder
    /// takes a frame every few milliseconds, a very busy one every second or so.
    var stallLimit: Duration = .seconds(30)
    /// Does not run while the Mac sleeps, so closing the lid during an export is not a stall.
    private let clock = SuspendingClock()

    init(writer: any SampleWriter, stallLimit: Duration = .seconds(30)) {
        self.writer = writer
        self.stallLimit = stallLimit
    }

    /// Moves every track into the writer, each as fast as its input takes it.
    func run(_ tracks: [Track]) async throws {
        var open = tracks
        var lastMove = clock.now
        while !open.isEmpty {
            try Task.checkCancellation()
            try checkWriting()
            var moved = false
            var index = 0
            while index < open.count {
                let track = open[index]
                guard track.input.isReadyForMoreMediaData else {
                    index += 1
                    continue
                }
                moved = true
                switch try track.next() {
                case .sample(let sample):
                    try append(sample, to: track.input)
                    index += 1
                case .skipped:
                    index += 1
                case .end(let last):
                    if let last {
                        try append(last, to: track.input)
                    }
                    // Reading the end of a track can take a moment, in which the writer can fail.
                    try checkWriting()
                    track.input.markAsFinished()
                    open.remove(at: index)
                }
            }
            if moved {
                lastMove = clock.now
            } else {
                guard lastMove.duration(to: clock.now) < stallLimit else {
                    Log.error(.export, "the encoder took nothing for \(stallLimit); giving up")
                    throw ExportError.encoderStalled
                }
                try await Task.sleep(for: .milliseconds(2))
            }
        }
    }

    /// Ends the session and closes the file.
    /// - Parameter limit: how long that may take, see `finishLimit(bytes:)`.
    func finish(at end: CMTime, limit: Duration) async throws {
        do {
            try await writer.close(at: end, limit: limit)
        } catch WriterFailure.stopped(let reason) {
            throw ExportError.writeFailed(reason)
        } catch WriterFailure.stalled {
            Log.error(.export, "the encoder did not close the file within \(limit); giving up")
            throw ExportError.encoderStalled
        }
    }

    /// How long closing a file may take. The writer moves the index to the front of it, which means
    /// writing the whole file once more: a minute, and as much more as a memory stick or a network
    /// folder that takes 1 MB a second would need. Being generous costs little, because the user can
    /// cancel in the meantime.
    static func finishLimit(bytes: Int64) -> Duration {
        .seconds(60 + max(bytes, 0) / 1_000_000)
    }

    private func append(_ sample: CMSampleBuffer, to input: any SampleInput) throws {
        guard input.append(sample) else { throw failure }
    }

    private func checkWriting() throws {
        guard writer.status == .writing else { throw failure }
    }

    private var failure: ExportError {
        .writeFailed(writer.failureReason)
    }
}

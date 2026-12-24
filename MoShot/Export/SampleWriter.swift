import AVFoundation
import Foundation

/// The part of `AVAssetWriter` that recording and exporting need. A protocol, so that tests can
/// stand in for an encoder that stalls: making the real one do that can take the whole Mac down.
protocol SampleWriter: AnyObject {
    var status: AVAssetWriter.Status { get }
    var error: (any Error)? { get }
    func startSession(atSourceTime startTime: CMTime)
    func endSession(atSourceTime endTime: CMTime)
    func finishWriting() async
    func cancelWriting()
}

/// The part of `AVAssetWriterInput` that recording and exporting need.
protocol SampleInput: AnyObject {
    var isReadyForMoreMediaData: Bool { get }
    func append(_ sampleBuffer: CMSampleBuffer) -> Bool
    func markAsFinished()
}

extension AVAssetWriter: SampleWriter {}
extension AVAssetWriterInput: SampleInput {}

/// The files given up with `abandon` whose encoder has not let go yet.
///
/// A process that exits in the meantime takes a hanging encoder down with it, and that can crash the
/// whole Mac. The self-tests, which quit by themselves, therefore wait.
enum AbandonedFiles {
    fileprivate static let group = DispatchGroup()

    static var areGone: Bool { group.wait(timeout: .now()) == .success }

    /// With an encoder that hangs this may never return.
    static func wait() async {
        await withCheckedContinuation { continuation in
            group.notify(queue: .global()) { continuation.resume() }
        }
    }
}

/// Why a file could not be closed.
enum WriterFailure: Error {
    /// The writer gave up by itself, for this reason.
    case stopped(String)
    /// The writer never came back.
    case stalled
}

extension SampleWriter {
    var failureReason: String {
        error?.localizedDescription ?? "the encoder stopped (\(status.rawValue))"
    }

    /// Ends the session and closes the file. Throws a `WriterFailure`, or a `CancellationError` as
    /// soon as the task is cancelled.
    func close(at end: CMTime, limit: Duration) async throws {
        // Ending the session of a writer that is no longer writing raises an exception that
        // nothing in Swift can catch.
        guard status == .writing else { throw WriterFailure.stopped(failureReason) }
        endSession(atSourceTime: end)

        // `finishWriting` cannot be cancelled and may never return, so it is not awaited here: this
        // waits for whichever comes first, its end, the limit or the cancellation of this task.
        let (outcome, report) = AsyncStream.makeStream(of: Bool.self)
        let writer = UncheckedSendable<any SampleWriter>(self)
        Task.detached {
            if writer.value.status == .writing {
                await writer.value.finishWriting()
            }
            report.yield(true)
        }
        // This clock stops while the Mac sleeps, so closing the lid does not use up the limit.
        let timer = Task.detached {
            try await Task.sleep(for: limit, clock: SuspendingClock())
            report.yield(false)
        }
        defer { timer.cancel() }
        let finished = await outcome.first { _ in true }
        try Task.checkCancellation()
        // Also when the limit ran out at the very moment the file was done.
        if status == .completed { return }
        throw finished == true ? WriterFailure.stopped(failureReason) : WriterFailure.stalled
    }

    /// Stops writing and deletes the file. Cancelling blocks until the encoder has let go, which one
    /// that hangs may never do, so this happens in the background and nobody waits for it.
    /// - Parameter first: something else to stop before that.
    func abandon(file: URL, first: @escaping @Sendable () -> Void = {}) {
        let writer = UncheckedSendable<any SampleWriter>(self)
        DispatchQueue.global(qos: .utility).async(group: AbandonedFiles.group) {
            first()
            if writer.value.status == .writing {
                writer.value.cancelWriting()
            }
            try? FileManager.default.removeItem(at: file)
        }
    }
}

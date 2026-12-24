import AVFoundation
import Foundation

/// The part of `AVAssetWriterInputPixelBufferAdaptor` a recording needs.
protocol PictureInput: AnyObject {
    func append(_ pixelBuffer: CVPixelBuffer, withPresentationTime presentationTime: CMTime) -> Bool
}

extension AVAssetWriterInputPixelBufferAdaptor: PictureInput {}

/// Writes the master file of one recording while it is captured.
///
/// The writer can fail at any moment, on a full disk for example. Ending the session of a writer
/// that is no longer writing raises an exception that nothing in Swift can catch, so its status is
/// checked before each call that changes its state.
///
/// Not thread-safe: `CaptureEngine` calls it on its queue, except for `close`.
final class MasterWriter {
    /// How long closing the file may take. There is little more than the index left to write, so
    /// this is far more than it needs; giving up costs the user the recording.
    static let closeLimit: Duration = .seconds(120)

    private let writer: any SampleWriter
    private let video: any SampleInput
    private let pictures: any PictureInput
    private let sounds: [any SampleInput]
    private let onFailure: (CaptureError) -> Void

    private var isOpen = true
    private var start = CMTime.invalid
    private var end = CMTime.invalid
    private var frameCount = 0

    private(set) var hasSound = false
    var duration: TimeInterval { start.isValid && end.isValid ? max((end - start).seconds, 0) : 0 }

    /// - Parameter writer: has started writing, but has no session yet.
    /// - Parameter pictures: hands its pictures to `video`.
    /// - Parameter onFailure: called once when the writer turns out to have failed before the
    ///   recording was ended. After that, `endTracks` and `close` report it.
    init(
        writer: any SampleWriter, video: any SampleInput, pictures: any PictureInput, sounds: [any SampleInput],
        onFailure: @escaping (CaptureError) -> Void
    ) {
        self.writer = writer
        self.video = video
        self.pictures = pictures
        self.sounds = sounds
        self.onFailure = onFailure
    }

    /// Adds a picture. The first one starts the recording.
    func append(_ picture: CVPixelBuffer, at time: CMTime) {
        guard isWriting() else { return }
        if !start.isValid {
            writer.startSession(atSourceTime: time)
            start = time
        }
        guard !end.isValid || time > end, video.isReadyForMoreMediaData else { return }
        if pictures.append(picture, withPresentationTime: time) {
            end = time
            frameCount += 1
        }
    }

    /// Adds sound to one of `sounds`. What came before the first picture is left out.
    func append(_ sample: CMSampleBuffer, to sound: any SampleInput) {
        guard isWriting(), start.isValid, CMSampleBufferGetPresentationTimeStamp(sample) >= start,
              sound.isReadyForMoreMediaData
        else { return }
        if sound.append(sample) {
            hasSound = true
        }
    }

    /// Looks whether the writer still works. For the times when there is nothing to append: a still
    /// screen delivers no pictures.
    func checkWriter() {
        _ = isWriting()
    }

    /// Ends the recording; nothing is taken after this.
    /// - Parameter picture: what the screen shows at `time`. A still screen delivers no new frames,
    ///   so it is repeated to keep the trailing pause in the recording.
    func endTracks(with picture: CVPixelBuffer?, at time: CMTime) throws {
        isOpen = false
        try checkWriting()
        guard frameCount > 0 else { throw CaptureError.noFrames }
        if let picture, time > end, video.isReadyForMoreMediaData,
           pictures.append(picture, withPresentationTime: time) {
            end = time
        }
        for input in [video] + sounds {
            try checkWriting()
            input.markAsFinished()
        }
    }

    /// Closes the file, after `endTracks`.
    func close(limit: Duration = closeLimit) async throws {
        do {
            try await writer.close(at: end, limit: limit)
        } catch WriterFailure.stopped(let reason) {
            throw CaptureError.writerFailed(reason)
        } catch WriterFailure.stalled {
            throw CaptureError.encoderStalled
        }
    }

    /// Stops writing and deletes the file, without waiting for either.
    func abandon(file: URL) {
        isOpen = false
        writer.abandon(file: file)
    }

    private func isWriting() -> Bool {
        guard isOpen else { return false }
        guard writer.status == .writing else {
            isOpen = false
            Log.error(.record, "the writer stopped while recording: \(writer.error.map(Log.describe) ?? "no reason given")")
            onFailure(.writerFailed(writer.failureReason))
            return false
        }
        return true
    }

    private func checkWriting() throws {
        guard writer.status == .writing else { throw CaptureError.writerFailed(writer.failureReason) }
    }
}

import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

struct CaptureRequest: Sendable {
    var displayID: CGDirectDisplayID
    /// The region to record, in points, relative to the display's top-left corner.
    var sourceRect: CGRect
    var pixelSize: PixelSize
    var showsCursor: Bool
    var capturesSystemAudio: Bool
    var capturesMicrophone: Bool
    var outputURL: URL
    /// MoShot's own windows that belong in the recording (pinned pictures). Its other windows,
    /// such as the control bar, are always left out.
    var keepWindowIDs: Set<CGWindowID> = []
}

enum CaptureError: LocalizedError {
    case displayNotFound
    case notStarted
    case noFrames
    case writerFailed(String)
    /// The system's encoder never closed the file.
    case encoderStalled

    var errorDescription: String? {
        switch self {
        case .displayNotFound: "The display to record is no longer available."
        case .notStarted: "The recording was never started."
        case .noFrames: "No frames were captured."
        case .writerFailed(let detail): L10n.recordingNotWritten(detail)
        case .encoderStalled: L10n.recordingStalled
        }
    }
}

/// Captures one region of one display with ScreenCaptureKit and writes it to an H.264 master file.
///
/// The stream starts in `prepare()` so that it is already delivering frames when the countdown ends;
/// nothing is written until `beginWriting()`. All mutable state is confined to `queue`, which is
/// also the queue ScreenCaptureKit delivers samples on.
final class CaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let request: CaptureRequest
    private let onWriterFailed: @Sendable (Error) -> Void
    private let onStreamStopped: @Sendable (Error) -> Void
    private let queue = DispatchQueue(label: "io.github.luozhiyun993.moshot.capture", qos: .userInitiated)

    private var stream: SCStream?
    private var streamStopped = false

    private var master: MasterWriter?
    private var systemAudioInput: AVAssetWriterInput?
    private var microphoneInput: AVAssetWriterInput?

    private var latestPixelBuffer: CVPixelBuffer?
    private var systemAudioFormat: CMFormatDescription?
    private var microphoneFormat: CMFormatDescription?

    /// System audio was requested but could not be started; the recording carries on without it.
    private var systemAudioDropped = false

    /// - Parameter onWriterFailed: called on an arbitrary thread when the file cannot be written any
    ///   more while recording, for example because the disk is full. Nothing of it can be saved then.
    /// - Parameter onStreamStopped: called on an arbitrary thread when the system ends the stream,
    ///   for example because the display went away or the user stopped sharing from the menu bar.
    init(
        request: CaptureRequest,
        onWriterFailed: @escaping @Sendable (Error) -> Void,
        onStreamStopped: @escaping @Sendable (Error) -> Void
    ) {
        self.request = request
        self.onWriterFailed = onWriterFailed
        self.onStreamStopped = onStreamStopped
    }

    // MARK: - Lifecycle

    /// Starts the capture stream. Frames are delivered but not yet written.
    func prepare() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == request.displayID }) else {
            throw CaptureError.displayNotFound
        }
        // Leave MoShot's own windows (selection border, control bar, result card) out of the picture,
        // except the pinned pictures the request asks to keep.
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let ownApplications = content.applications.filter { $0.processID == ownProcess }
        let kept = content.windows.filter { request.keepWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: kept)

        let stream: SCStream
        do {
            stream = try await startStream(filter: filter, systemAudio: request.capturesSystemAudio)
        } catch where request.capturesSystemAudio {
            // System audio can fail to start, for example while another app holds it. A silent
            // recording is more useful than no recording, so try once more without it.
            Log.warning(.capture, "system audio could not start (\(Log.describe(error))); recording without it")
            stream = try await startStream(filter: filter, systemAudio: false)
            try await onQueue { self.systemAudioDropped = true }
        }

        let box = UncheckedSendable(stream)
        try await onQueue { self.stream = box.value }
    }

    /// Changes which of MoShot's own windows the running stream shows, for pictures pinned or
    /// closed while recording. Failures leave the stream as it was.
    func updateKeptWindows(_ ids: Set<CGWindowID>) async {
        guard let stream = try? await onQueue({ UncheckedSendable(self.stream) }).value,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == request.displayID })
        else { return }
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let ownApplications = content.applications.filter { $0.processID == ownProcess }
        let kept = content.windows.filter { ids.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: kept)
        try? await stream.updateContentFilter(filter)
    }

    private func startStream(filter: SCContentFilter, systemAudio: Bool) async throws -> SCStream {
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = request.sourceRect
        configuration.width = request.pixelSize.width
        configuration.height = request.pixelSize.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.showsCursor = request.showsCursor
        configuration.queueDepth = 6
        if systemAudio {
            configuration.capturesAudio = true
            configuration.sampleRate = 48_000
            configuration.channelCount = 2
            configuration.excludesCurrentProcessAudio = true
        }
        if request.capturesMicrophone {
            configuration.captureMicrophone = true
        }

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if systemAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        if request.capturesMicrophone {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }
        try await stream.startCapture()
        return stream
    }

    /// Starts writing. The frame currently on screen becomes the first frame of the recording.
    func beginWriting() async throws {
        try await onQueue { try self.startWriter() }
    }

    /// Stops the stream and finalises the master file. When this fails, `cancel()` cleans up.
    func finish(id: UUID, pointSize: CGSize) async throws -> MasterRecording {
        let ending = try await onQueue { try self.endWriting() }
        if let stream = ending.stream.value {
            try? await stream.stopCapture()
        }
        let master = ending.master.value
        try await master.close()
        return MasterRecording(
            id: id,
            url: request.outputURL,
            pointSize: pointSize,
            pixelSize: request.pixelSize,
            duration: master.duration,
            hasAudio: master.hasSound,
            createdAt: Date()
        )
    }

    /// Stops everything and deletes the partial file.
    func cancel() async {
        let stream = try? await onQueue { () -> UncheckedSendable<SCStream?> in
            if let master = self.master {
                master.abandon(file: self.request.outputURL)
            } else {
                try? FileManager.default.removeItem(at: self.request.outputURL)
            }
            self.master = nil
            self.latestPixelBuffer = nil
            return UncheckedSendable(self.takeStream())
        }
        if let stream = stream?.value {
            try? await stream.stopCapture()
        }
    }

    // MARK: - Writer (on `queue`)

    private func startWriter() throws {
        guard master == nil else { return }
        try? FileManager.default.removeItem(at: request.outputURL)
        let writer = try AVAssetWriter(outputURL: request.outputURL, fileType: .mp4)

        let pixels = request.pixelSize.width * request.pixelSize.height
        let bitrate = min(max(pixels * 6, 2_000_000), 60_000_000)
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: request.pixelSize.width,
                AVVideoHeightKey: request.pixelSize.height,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrate,
                    AVVideoExpectedSourceFrameRateKey: 60,
                    // Long GOPs: every key frame re-encodes the whole picture, which shows up as
                    // noise when the GIF exporter looks for pixels that changed.
                    AVVideoMaxKeyFrameIntervalDurationKey: 10,
                    AVVideoMaxKeyFrameIntervalKey: 600,
                    AVVideoAllowFrameReorderingKey: false,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ]
        )
        videoInput.expectsMediaDataInRealTime = true
        writer.add(videoInput)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: nil
        )

        if request.capturesSystemAudio, !systemAudioDropped {
            let input = Self.makeAudioInput(format: systemAudioFormat, fallbackChannels: 2)
            writer.add(input)
            systemAudioInput = input
        }
        if request.capturesMicrophone {
            let input = Self.makeAudioInput(format: microphoneFormat, fallbackChannels: Self.defaultMicrophoneChannels())
            writer.add(input)
            microphoneInput = input
        }

        guard writer.startWriting() else {
            throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "unknown")
        }
        let master = MasterWriter(
            writer: writer,
            video: videoInput,
            pictures: adaptor,
            sounds: [systemAudioInput, microphoneInput].compactMap { $0 },
            onFailure: onWriterFailed
        )
        self.master = master

        // With a frame already in hand the recording starts now; otherwise it starts with
        // the first frame that arrives.
        if let buffer = latestPixelBuffer {
            master.append(buffer, at: CMClockGetTime(CMClockGetHostTimeClock()))
        }
    }

    private struct Ending {
        var master: UncheckedSendable<MasterWriter>
        var stream: UncheckedSendable<SCStream?>
    }

    private func endWriting() throws -> Ending {
        guard let master else { throw CaptureError.notStarted }
        try master.endTracks(with: latestPixelBuffer, at: CMClockGetTime(CMClockGetHostTimeClock()))
        latestPixelBuffer = nil
        return Ending(master: UncheckedSendable(master), stream: UncheckedSendable(takeStream()))
    }

    /// The stream, for the caller to stop, unless the system has stopped it already.
    private func takeStream() -> SCStream? {
        defer { stream = nil }
        return streamStopped ? nil : stream
    }

    private static func makeAudioInput(format: CMFormatDescription?, fallbackChannels: Int) -> AVAssetWriterInput {
        var channels = fallbackChannels
        if let format, let description = CMAudioFormatDescriptionGetStreamBasicDescription(format) {
            channels = Int(description.pointee.mChannelsPerFrame)
        }
        channels = min(max(channels, 1), 2)
        let input = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: channels == 1 ? 96_000 : 160_000,
            ],
            sourceFormatHint: format
        )
        input.expectsMediaDataInRealTime = true
        return input
    }

    private static func defaultMicrophoneChannels() -> Int {
        guard let device = AVCaptureDevice.default(for: .audio),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(device.activeFormat.formatDescription)
        else { return 1 }
        return Int(description.pointee.mChannelsPerFrame)
    }

    // MARK: - SCStreamOutput (on `queue`)

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }
        switch type {
        case .screen:
            guard Self.isCompleteFrame(sampleBuffer), let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                master?.checkWriter()
                return
            }
            latestPixelBuffer = buffer
            master?.append(buffer, at: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        case .audio:
            if systemAudioFormat == nil {
                systemAudioFormat = CMSampleBufferGetFormatDescription(sampleBuffer)
            }
            if let systemAudioInput {
                master?.append(sampleBuffer, to: systemAudioInput)
            }
        case .microphone:
            if microphoneFormat == nil {
                microphoneFormat = CMSampleBufferGetFormatDescription(sampleBuffer)
            }
            if let microphoneInput {
                master?.append(sampleBuffer, to: microphoneInput)
            }
        @unknown default:
            break
        }
    }

    /// ScreenCaptureKit also delivers "idle" samples with no new picture; only complete frames count.
    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus)
        else { return false }
        return status == .complete
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.streamStopped = true }
        onStreamStopped(error)
    }

    // MARK: - Helpers

    private func onQueue<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}

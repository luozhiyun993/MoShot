import AppKit
import ScreenCaptureKit

/// How a scrolling screenshot stands after a frame.
struct ScrollCaptureUpdate: @unchecked Sendable {
    enum State: Sendable {
        /// Nothing has been scrolled yet.
        case waiting
        /// Frames are being joined.
        case following
        /// The last frames could not be joined to the picture; scrolling back a little helps.
        case lost
        /// The picture has reached its maximum height.
        case full
    }

    var state: State
    /// The picture's height so far, in pixels.
    var height: Int
    /// The lower end of the picture, when it changed since the last update.
    var preview: CGImage?
}

enum ScrollCaptureError: Error {
    case displayNotFound
}

/// Watches a region of a display while the user scrolls in it and joins what it sees into one
/// tall picture. Nothing is written to disk.
final class ScrollCaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Request: Sendable {
        var displayID: CGDirectDisplayID
        /// In the display's points, origin top-left.
        var sourceRect: CGRect
        /// The region in pixels; frames are delivered at this size, one to one.
        var pixelWidth: Int
        var pixelHeight: Int
        /// The size of the preview in pixels.
        var previewWidth: Int
        var previewHeight: Int
        /// MoShot's own windows are left out of the picture, except these.
        var keptWindows: Set<CGWindowID> = []
        /// Watch this window alone instead of the display; `sourceRect` is then relative to it.
        /// For the self-test, which must not depend on what else is on the screen.
        var isolatedWindow: CGWindowID?
        var maximumHeight = 30_000
    }

    private let request: Request
    private let onUpdate: @Sendable (ScrollCaptureUpdate) -> Void
    private let onStopped: @Sendable (Error) -> Void
    /// Frames arrive here. Nothing slow happens on it, so it never falls behind the screen.
    private let deliveryQueue = DispatchQueue(label: "io.github.luozhiyun993.moshot.scroll-delivery", qos: .userInitiated)
    /// Frames are stitched here, always the newest one: those that arrive meanwhile are skipped.
    private let queue = DispatchQueue(label: "io.github.luozhiyun993.moshot.scroll-capture", qos: .userInitiated)

    // Guarded by `lock`.
    private let lock = NSLock()
    private var pending: CVPixelBuffer?
    private var isDraining = false
    private var isFinished = false

    // Used on `queue` only.
    private var stream: SCStream?
    private var stitcher: ScrollStitcher?
    private var state = ScrollCaptureUpdate.State.waiting
    private var misses = 0
    private var lastPreview = CFAbsoluteTime(0)
    private var previewIsStale = true

    init(
        request: Request,
        onUpdate: @escaping @Sendable (ScrollCaptureUpdate) -> Void,
        onStopped: @escaping @Sendable (Error) -> Void
    ) {
        self.request = request
        self.onUpdate = onUpdate
        self.onStopped = onStopped
    }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let filter: SCContentFilter
        if let isolated = request.isolatedWindow, let window = content.windows.first(where: { $0.windowID == isolated }) {
            filter = SCContentFilter(desktopIndependentWindow: window)
        } else {
            guard let display = content.displays.first(where: { $0.displayID == request.displayID }) else {
                throw ScrollCaptureError.displayNotFound
            }
            let ownProcess = ProcessInfo.processInfo.processIdentifier
            let ownApplications = content.applications.filter { $0.processID == ownProcess }
            let kept = content.windows.filter { request.keptWindows.contains($0.windowID) }
            filter = SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: kept)
        }

        let configuration = SCStreamConfiguration()
        configuration.sourceRect = request.sourceRect
        configuration.width = request.pixelWidth
        configuration.height = request.pixelHeight
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.showsCursor = false
        // One frame being stitched, one waiting its turn, and room for the next to arrive.
        configuration.queueDepth = 4

        let stitcher = ScrollStitcher(width: request.pixelWidth, height: request.pixelHeight, maximumHeight: request.maximumHeight)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: deliveryQueue)
        let boxedStream = UncheckedSendable(stream), boxedStitcher = UncheckedSendable(stitcher)
        await onQueue {
            self.stream = boxedStream.value
            self.stitcher = boxedStitcher.value
        }
        try await stream.startCapture()
    }

    /// Stops watching and hands over the picture: the first frame alone when nothing was scrolled.
    func finish() async -> CGImage? {
        markFinished()
        let stream = await onQueue { UncheckedSendable(self.stream) }
        try? await stream.value?.stopCapture()
        return await onQueue {
            let image = self.stitcher?.finish()
            self.stitcher = nil
            self.stream = nil
            return UncheckedSendable(image)
        }.value
    }

    func cancel() async {
        _ = await finish()
    }

    private func markFinished() {
        lock.lock()
        isFinished = true
        pending = nil
        lock.unlock()
    }

    private func onQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, Self.isCompleteFrame(sampleBuffer), let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return
        }
        pending = buffer
        let startsDraining = !isDraining
        isDraining = true
        lock.unlock()
        if startsDraining {
            queue.async { self.drain() }
        }
    }

    /// Stitches the newest frame, again and again until none is waiting.
    private func drain() {
        while true {
            lock.lock()
            let buffer = pending
            pending = nil
            if buffer == nil || isFinished {
                isDraining = false
                lock.unlock()
                return
            }
            lock.unlock()
            if let buffer {
                process(buffer)
            }
        }
    }

    private func process(_ buffer: CVPixelBuffer) {
        guard let stitcher, CVPixelBufferGetWidth(buffer) == stitcher.width, CVPixelBufferGetHeight(buffer) == stitcher.height else {
            return
        }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let step = stitcher.add(base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))

        let previous = state
        switch step {
        case .placed:
            misses = 0
            state = .following
            previewIsStale = true
        case .full:
            misses = 0
            state = .full
        case .unmatched:
            // One odd frame is not worth a warning.
            misses += 1
            if misses >= 4 { state = .lost }
        case .unchanged:
            // Back where the last placed frame was.
            if misses > 0 {
                misses = 0
                state = stitcher.hasScrolled ? .following : .waiting
            }
        }

        var preview: CGImage?
        let now = CFAbsoluteTimeGetCurrent()
        if previewIsStale, now - lastPreview >= 0.1 {
            preview = stitcher.preview(width: request.previewWidth, height: request.previewHeight)
            lastPreview = now
            previewIsStale = false
        }
        guard preview != nil || state != previous else { return }
        let update = ScrollCaptureUpdate(state: state, height: stitcher.stitchedHeight, preview: preview)
        let onUpdate = self.onUpdate
        DispatchQueue.main.async { onUpdate(update) }
    }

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
        lock.lock()
        let wasFinished = isFinished
        lock.unlock()
        guard !wasFinished else { return }
        let onStopped = self.onStopped
        DispatchQueue.main.async { onStopped(error) }
    }
}

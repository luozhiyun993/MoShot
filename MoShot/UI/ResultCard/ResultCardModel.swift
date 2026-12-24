import AppKit
import AVFoundation
import Foundation

/// Why a recording ended without the user stopping it.
enum AutomaticStop {
    case diskSpaceLow
    case gifLengthLimit
}

/// State and actions behind the result card for one recording.
@MainActor
final class ResultCardModel: ObservableObject {
    enum Phase: Equatable {
        case exporting(Double)
        case ready(ExportResult)
        case failed(String)
    }

    /// Something to know about this recording apart from the state of its export.
    enum Note: Equatable {
        case stopped(AutomaticStop)
        /// The export failed, but the recording itself is there.
        case originalKept
    }

    let master: MasterRecording
    private let automaticStop: AutomaticStop?
    private let settings: AppSettings

    @Published private(set) var phase: Phase = .exporting(0)
    @Published private(set) var format: OutputFormat
    @Published private(set) var didCopy = false
    @Published private(set) var thumbnail: NSImage?
    @Published var isHovering = false

    var onClose: (() -> Void)?

    private var exportTask: Task<Void, Never>?
    private var finished: [OutputFormat: ExportResult] = [:]
    private var dismissTimer: Timer?

    init(master: MasterRecording, format: OutputFormat, automaticStop: AutomaticStop?, settings: AppSettings) {
        self.master = master
        self.automaticStop = automaticStop
        self.format = format
        self.settings = settings
    }

    var result: ExportResult? {
        if case .ready(let result) = phase { return result }
        return nil
    }

    /// The original recording, when that is all there is to show because its export failed.
    var original: URL? {
        guard case .failed = phase, FileManager.default.fileExists(atPath: master.url.path) else { return nil }
        return master.url
    }

    var note: Note? {
        if case .failed = phase { return original == nil ? nil : .originalKept }
        // Its advice is to switch to video, so it has done its work once that has happened.
        if automaticStop == .gifLengthLimit, format != .gif { return nil }
        return automaticStop.map(Note.stopped)
    }

    func start() {
        loadThumbnail()
        export(format)
    }

    // MARK: - Actions

    func select(_ newFormat: OutputFormat) {
        guard newFormat != format else { return }
        format = newFormat
        settings.format = newFormat
        didCopy = false
        if let existing = finished[newFormat], FileManager.default.fileExists(atPath: existing.url.path) {
            exportTask?.cancel()
            phase = .ready(existing)
            scheduleDismissal()
        } else {
            export(newFormat)
        }
    }

    func copy() {
        guard let result else { return }
        didCopy = ShareService.copyFileReference(result.url)
        scheduleDismissal()
    }

    func saveAs() {
        guard let result else { return }
        _ = ShareService.saveCopy(of: result.url, format: result.format)
    }

    func reveal() {
        guard let url = result?.url ?? original else { return }
        ShareService.revealInFinder(url)
    }

    func cancelExport() {
        exportTask?.cancel()
        close()
    }

    func close() {
        exportTask?.cancel()
        dismissTimer?.invalidate()
        onClose?()
    }

    func setHovering(_ hovering: Bool) {
        isHovering = hovering
        if hovering {
            dismissTimer?.invalidate()
        } else {
            scheduleDismissal()
        }
    }

    // MARK: - Export

    private func export(_ format: OutputFormat) {
        exportTask?.cancel()
        dismissTimer?.invalidate()
        phase = .exporting(0)

        let request = ExportRequest(
            master: master,
            format: format,
            gifPreset: settings.gifPreset,
            videoPreset: settings.videoPreset,
            budgetBytes: settings.sizeBudgetBytes,
            outputDirectory: settings.autoSave ? settings.saveDirectory : FileLocations.scratchExportsDirectory,
            baseName: FileLocations.baseName(for: master.createdAt)
        )
        let autoCopy = settings.autoCopy
        let clipboardAtStart = NSPasteboard.general.changeCount

        let started = CFAbsoluteTimeGetCurrent()
        Log.info(.export, "exporting \(format.rawValue) from a \(master.pixelSize.width)x\(master.pixelSize.height) px, "
            + "\(String(format: "%.1f", master.duration)) s master")
        exportTask = Task { [weak self] in
            do {
                let result = try await ExportPipeline.run(request) { [weak self] fraction in
                    let model = self
                    Task { @MainActor in
                        model?.reportProgress(fraction, for: format)
                    }
                }
                guard let self, !Task.isCancelled, self.format == format else { return }
                self.finished[format] = result
                self.phase = .ready(result)
                Trace.log("card ready \(result.format.label) \(result.size.width)x\(result.size.height) \(result.bytes) bytes")
                Log.info(.export, "exported \(result.format.rawValue) \(result.size.width)x\(result.size.height) px at \(result.fps) fps, "
                    + "\(result.bytes) bytes in \(String(format: "%.1f", CFAbsoluteTimeGetCurrent() - started)) s"
                    + (result.downgraded ? ", stepped down" : "") + (result.overBudget ? ", over budget" : ""))
                // Never overwrite something the user copied while the export was running.
                if autoCopy, NSPasteboard.general.changeCount == clipboardAtStart {
                    self.didCopy = ShareService.copyFileReference(result.url)
                }
                self.scheduleDismissal()
            } catch is CancellationError {
                return
            } catch {
                Log.error(.export, "\(format.rawValue) export failed: \(Log.describe(error))")
                guard let self, !Task.isCancelled, self.format == format else { return }
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    private func reportProgress(_ fraction: Double, for format: OutputFormat) {
        guard case .exporting = phase, self.format == format else { return }
        phase = .exporting(fraction)
    }

    private func scheduleDismissal() {
        dismissTimer?.invalidate()
        let delay = settings.cardAutoDismissSeconds
        guard delay > 0, !isHovering, result != nil else { return }
        dismissTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(delay), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    private func loadThumbnail() {
        let url = master.url
        Task { [weak self] in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 640)
            guard let image = try? await generator.image(at: .zero).image else { return }
            self?.thumbnail = NSImage(cgImage: image, size: .zero)
        }
    }

    // MARK: - Text

    var statusText: String {
        switch phase {
        case .exporting:
            return format == .gif ? L10n.generatingGIF : L10n.generatingVideo
        case .ready(let result):
            if didCopy { return L10n.copied }
            return result.overBudget ? L10n.overBudget : L10n.readyToShare
        case .failed:
            return L10n.exportFailed
        }
    }

    var detailText: String {
        switch phase {
        case .exporting:
            return L10n.dragHint
        case .ready(let result):
            let length = Duration.seconds(max(1, result.duration.rounded()))
                .formatted(.units(allowed: [.minutes, .seconds], width: .narrow))
            let bytes = ByteCountFormatter.string(fromByteCount: result.bytes, countStyle: .file)
            return "\(result.format.label) · \(result.size.width) × \(result.size.height) · \(length) · \(bytes)"
        case .failed(let message):
            return message
        }
    }
}

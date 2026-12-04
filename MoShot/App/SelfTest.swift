import AppKit
import AVFoundation
import Foundation

/// `MoShot --self-test [--audio]`: records a small region of the main display for a few seconds
/// without any UI, exports it both ways and prints what came out. Run the binary from a terminal
/// that already has Screen Recording permission to check the capture path end to end.
@MainActor
enum SelfTest {
    static func run(withAudio: Bool) async -> Bool {
        func log(_ message: String) {
            FileHandle.standardOutput.write(Data(("[self-test] " + message + "\n").utf8))
        }

        if let index = CommandLine.arguments.firstIndex(of: "--input"), CommandLine.arguments.count > index + 1 {
            return await exportExisting(URL(fileURLWithPath: CommandLine.arguments[index + 1]), log: log)
        }

        guard PermissionManager.hasScreenRecordingAccess else {
            log("SKIPPED: no Screen Recording permission for this process")
            return false
        }
        guard let screen = NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else {
            log("FAILED: no main screen")
            return false
        }

        let rect = CGRect(x: 80, y: 80, width: 640, height: 400).intersection(CGRect(origin: .zero, size: screen.frame.size))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MoShotSelfTest", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        let id = UUID()
        let request = CaptureRequest(
            displayID: CGDirectDisplayID(number.uint32Value),
            sourceRect: rect,
            pixelSize: ExportSizing.masterPixelSize(pointSize: rect.size, scale: screen.backingScaleFactor),
            showsCursor: true,
            capturesSystemAudio: withAudio,
            capturesMicrophone: false,
            outputURL: directory.appendingPathComponent("master.mp4")
        )

        do {
            try FileLocations.ensureDirectory(directory)
            let engine = CaptureEngine(request: request) { error in
                FileHandle.standardOutput.write(Data("[self-test] stream stopped: \(error.localizedDescription)\n".utf8))
            }
            try await engine.prepare()
            try await Task.sleep(for: .milliseconds(500))
            try await engine.beginWriting()
            try await Task.sleep(for: .seconds(3))
            let master = try await engine.finish(id: id, pointSize: rect.size)
            log("master: \(master.pixelSize.width)x\(master.pixelSize.height), \(String(format: "%.2f", master.duration)) s, audio=\(master.hasAudio), \(size(of: master.url)) bytes")

            let asset = AVURLAsset(url: master.url)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let assetDuration = try await asset.load(.duration).seconds
            log("master file: \(videoTracks.count) video track(s), \(audioTracks.count) audio track(s), \(String(format: "%.2f", assetDuration)) s")

            for format in OutputFormat.allCases {
                let result = try await ExportPipeline.run(
                    ExportRequest(
                        master: master, format: format, gifPreset: .standard, videoPreset: .standard,
                        budgetBytes: 5_000_000, outputDirectory: directory, baseName: "export"
                    ),
                    progress: { _ in }
                )
                log("\(format.label): \(result.size.width)x\(result.size.height) @ \(Int(result.fps)) fps, \(result.bytes) bytes, overBudget=\(result.overBudget), \(result.url.path)")
            }

            let copied = ShareService.copyFileReference(
                directory.appendingPathComponent("export.gif"),
                to: NSPasteboard(name: NSPasteboard.Name("io.github.luozhiyun993.moshot.selftest"))
            )
            log("clipboard write (private pasteboard): \(copied)")
            log("PASSED")
            return true
        } catch {
            log("FAILED: \(error.localizedDescription)")
            return false
        }
    }

    /// `--self-test --input <master.mp4>`: exports an existing recording and reports how long it took.
    private static func exportExisting(_ url: URL, log: (String) -> Void) async -> Bool {
        do {
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                log("FAILED: no video track")
                return false
            }
            let pixels = try await track.load(.naturalSize)
            let duration = try await asset.load(.duration).seconds
            let master = MasterRecording(
                id: UUID(), url: url,
                pointSize: CGSize(width: pixels.width / 2, height: pixels.height / 2),
                pixelSize: PixelSize(width: Int(pixels.width), height: Int(pixels.height)),
                duration: duration, hasAudio: false, createdAt: Date()
            )
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MoShotSelfTest", isDirectory: true)
            log("input: \(Int(pixels.width))x\(Int(pixels.height)), \(String(format: "%.2f", duration)) s")
            for (format, preset) in [(OutputFormat.gif, GIFPreset.standard), (.gif, .high), (.mp4, .standard)] {
                let started = Date()
                let result = try await ExportPipeline.run(
                    ExportRequest(
                        master: master, format: format, gifPreset: preset, videoPreset: .standard,
                        budgetBytes: 0, outputDirectory: directory, baseName: "export-\(preset.rawValue)"
                    ),
                    progress: { _ in }
                )
                let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
                log("\(format.label) \(preset.rawValue): \(result.size.width)x\(result.size.height) @ \(Int(result.fps)) fps, \(result.bytes) bytes in \(elapsed) s")
            }
            return true
        } catch {
            log("FAILED: \(error.localizedDescription)")
            return false
        }
    }

    private static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}

#if DEBUG
/// `MoShot --ui-demo`: walks the real UI through select, countdown, record and result so each
/// step can be checked with screenshots. Debug builds only.
@MainActor
enum UIDemo {
    static let argument = "--ui-demo"
    /// Opens the settings window at launch.
    static let settingsArgument = "--ui-settings"

    static func run(with coordinator: RecordingCoordinator) {
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            coordinator.startRegionSelection()
            try? await Task.sleep(for: .milliseconds(1500))
            coordinator.debugSetSelection(CGRect(x: 200, y: 150, width: 640, height: 400))
            try? await Task.sleep(for: .milliseconds(1500))
            coordinator.debugConfirmSelection()
            // Countdown (default 3 s), then a few seconds of recording.
            try? await Task.sleep(for: .milliseconds(7500))
            coordinator.stop()
        }
    }
}
#endif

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

    /// `--ui-shot <step>`: opens the screenshot overlay and stops at the given state.
    static let screenshotArgument = "--ui-shot"

    static var screenshotStep: String? {
        guard let index = CommandLine.arguments.firstIndex(of: screenshotArgument),
              CommandLine.arguments.count > index + 1
        else { return nil }
        return CommandLine.arguments[index + 1]
    }

    /// Steps: `hover` (just the overlay), `select` (a region with the toolbar), `annotate`
    /// (one of everything drawn), `pin` (a pinned picture), `pinrec` (a pinned picture moved
    /// aside, then the recording walkthrough over it).
    static func runScreenshot(
        _ step: String, with screenshots: ScreenshotCoordinator, pins: PinManager, record: @escaping () -> Void
    ) {
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            screenshots.trigger()
            try? await Task.sleep(for: .milliseconds(1200))
            guard let overlay = screenshots.debugOverlay, step != "hover" else { return }
            let region = CGRect(x: 220, y: 160, width: 720, height: 420)
            overlay.debugSetSelection(region)
            guard step != "select" else { return }

            var items: [Annotation] = []
            var style = AnnotationStyle()
            items.append(Annotation(kind: .rectangle, style: style, start: CGPoint(x: 250, y: 190), end: CGPoint(x: 430, y: 290)))
            style.color = RGBAColor.presets[4]
            items.append(Annotation(kind: .ellipse, style: style, start: CGPoint(x: 460, y: 190), end: CGPoint(x: 620, y: 290)))
            style.color = RGBAColor.presets[0]
            items.append(Annotation(kind: .arrow, style: style, start: CGPoint(x: 660, y: 280), end: CGPoint(x: 780, y: 200)))
            style.color = RGBAColor.presets[3]
            var pen = Annotation(kind: .pen, style: style)
            pen.points = (0...40).map { CGPoint(x: 250 + CGFloat($0) * 4, y: 330 + sin(CGFloat($0) / 4) * 14) }
            items.append(pen)
            style.color = RGBAColor.presets[2]
            var marker = Annotation(kind: .highlighter, style: style)
            marker.points = [CGPoint(x: 460, y: 330), CGPoint(x: 640, y: 330)]
            items.append(marker)
            items.append(Annotation(kind: .mosaicRect, style: style, start: CGPoint(x: 680, y: 300), end: CGPoint(x: 900, y: 380)))
            var blur = AnnotationStyle()
            blur.mosaicBlur = true
            items.append(Annotation(kind: .mosaicRect, style: blur, start: CGPoint(x: 680, y: 400), end: CGPoint(x: 900, y: 470)))
            style.color = RGBAColor.presets[0]
            var text = Annotation(kind: .text, style: style, start: CGPoint(x: 250, y: 400))
            text.text = "MoShot 标注 Text"
            text.textSize = AnnotationRenderer.textSize(text.text, style: style)
            items.append(text)
            style.textBackground = true
            var label = Annotation(kind: .text, style: style, start: CGPoint(x: 250, y: 450))
            label.text = "带底色"
            label.textSize = AnnotationRenderer.textSize(label.text, style: style)
            items.append(label)
            style.color = RGBAColor.presets[4]
            for index in 1...2 {
                var number = Annotation(kind: .number, style: style, start: CGPoint(x: 420 + CGFloat(index) * 60, y: 450))
                number.end = index == 2 ? CGPoint(x: 600, y: 520) : number.start
                number.number = index
                items.append(number)
            }
            overlay.document.perform { document in
                for item in items { document.add(item) }
            }
            overlay.debugSelect(.arrow)
            guard step == "pin" || step == "pinrec" else { return }
            try? await Task.sleep(for: .milliseconds(800))
            overlay.finish(.pin)
            guard step == "pinrec", let pin = pins.pins.first else { return }
            // Shifted, so the recording shows the picture apart from the screen under it.
            pin.move(imageOriginTo: CGPoint(x: pin.imageFrame.minX + 90, y: pin.imageFrame.minY - 70), snapping: false)
            record()
        }
    }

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

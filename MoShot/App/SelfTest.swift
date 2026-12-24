import AppKit
import AVFoundation
import Foundation
import ScreenCaptureKit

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
            let engine = CaptureEngine(request: request, onWriterFailed: { error in
                FileHandle.standardOutput.write(Data("[self-test] writing failed: \(error.localizedDescription)\n".utf8))
            }) { error in
                FileHandle.standardOutput.write(Data("[self-test] stream stopped: \(error.localizedDescription)\n".utf8))
            }
            let master: MasterRecording
            do {
                try await engine.prepare()
                try await Task.sleep(for: .milliseconds(500))
                try await engine.beginWriting()
                try await Task.sleep(for: .seconds(3))
                master = try await engine.finish(id: id, pointSize: rect.size)
            } catch {
                await engine.cancel()
                throw error
            }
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

    /// Call before the process exits, see `AbandonedFiles`.
    static func waitForEncoder() async {
        guard !AbandonedFiles.areGone else { return }
        FileHandle.standardOutput.write(Data("[self-test] waiting for the video encoder to let go; do not force this process to quit\n".utf8))
        await AbandonedFiles.wait()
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

    // MARK: - Diagnostics

    static let diagnosticsArgument = "--diagnostics"

    /// `--self-test --diagnostics`: builds a diagnostics package in a temporary folder from this
    /// Mac's real log and crash reports, prints what is in it, and checks that nothing in it
    /// names the user. The folder is removed again; add `--keep` to look at the zip.
    static func runDiagnostics(settings: AppSettings) async -> Bool {
        func log(_ message: String) {
            FileHandle.standardOutput.write(Data(("[self-test] " + message + "\n").utf8))
        }
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("moshot-diagnostics-\(UUID().uuidString.prefix(8))")
        let keep = CommandLine.arguments.contains("--keep")
        defer {
            if !keep { try? manager.removeItem(at: directory) }
        }

        Log.info(.diagnostics, "self-test: a line for the package to carry, with a path: \(NSHomeDirectory())/Movies/MoShot")
        let crash = DiagnosticsPackage.latestCrash()
        let summary = DiagnosticsSummary.current(settings: settings, crash: crash)
        let now = Date()
        let reports = CrashReports.recent(since: now.addingTimeInterval(-DiagnosticsPackage.reportAge), limit: DiagnosticsPackage.reportLimit)
        log("log files: \(Log.file.files.count), reports in the last 30 days: \(reports.count), latest crash: \(crash?.exception ?? "none")")

        do {
            let folder = try DiagnosticsPackage.stage(
                summary: summary.text(now: now), logFiles: Log.file.files, reports: reports, in: directory, now: now
            )
            // Look for anything that names the user before the folder becomes a zip.
            let secrets = [NSHomeDirectory(), NSUserName()].filter { $0.count > 2 }
            var leaks = 0
            let files = manager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?
                .compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true } ?? []
            for file in files.sorted(by: { $0.path < $1.path }) {
                let text = String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)
                let found = secrets.filter { text.range(of: "(?<![A-Za-z0-9])\(NSRegularExpression.escapedPattern(for: $0))(?![A-Za-z0-9])", options: .regularExpression) != nil }
                leaks += found.count
                let name = file.path.components(separatedBy: folder.lastPathComponent + "/").last ?? file.lastPathComponent
                log("  \(name): \(text.utf8.count) bytes\(found.isEmpty ? "" : " — NAMES THE USER")")
            }
            log("summary.txt:")
            let written = try String(contentsOf: folder.appendingPathComponent("summary.txt"), encoding: .utf8)
            written.split(separator: "\n", omittingEmptySubsequences: false).forEach { log("  | \($0)") }

            let archive = try DiagnosticsPackage.zip(folder)
            let size = (try? manager.attributesOfItem(atPath: archive.path))?[.size] as? Int ?? 0
            log("zip: \(keep ? archive.path : archive.lastPathComponent), \(size) bytes")
            let link = IssueReporter.url(version: summary.appVersion, system: summary.systemLine, crash: summary.crash)
            log("issue link (\(link.absoluteString.count) characters): \(link.absoluteString)")

            let hasLog = files.contains { $0.lastPathComponent == "moshot.log" }
            let passed = leaks == 0 && size > 0 && hasLog && link.absoluteString.count <= IssueReporter.maxLength
            log(passed ? "PASSED" : "FAILED: leaks \(leaks), zip \(size) bytes, log in package \(hasLog)")
            return passed
        } catch {
            log("FAILED: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Text recognition

    static let textArgument = "--ocr"

    /// `--self-test --ocr`: draws ten lines of mixed Chinese and English the way a screen shows
    /// them, recognises them and counts the wrong characters. Needs no permission.
    static func runTextRecognition() async -> Bool {
        func log(_ message: String) {
            FileHandle.standardOutput.write(Data(("[self-test] " + message + "\n").utf8))
        }
        let lines = [
            "MoShot 是一个 macOS 菜单栏工具，按 ⌃⌘R 框选区域后开始录屏。",
            "录制结果默认不自动复制到剪贴板，可以在设置里修改。",
            "The quick brown fox jumps over the lazy dog, 1234567890.",
            "let image = try await SCScreenshotManager.captureImage(contentFilter: filter)",
            "长截图需要处理滚动拼接；文字识别使用系统自带的能力，全部在本机完成。",
            "价格：¥128.50，折扣 15%，订单号 A7X-20261206-0093。",
            "Error: failed to open file “config.json” (No such file or directory)",
            "第三季度营收同比增长 23.4%，净利润 5.6 亿元，超出市场预期。",
            "https://github.com/luozhiyun993/MoShot/releases/tag/v0.2.0",
            "设置 → 隐私与安全性 → 录屏与系统录音，然后重新启动应用。",
        ]
        let fontSize: CGFloat = 13, scale: CGFloat = 2, lineHeight = fontSize * 1.7
        let width: CGFloat = 760, height = lineHeight * CGFloat(lines.count) + 24
        guard let context = CGContext(
            data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            log("FAILED: no bitmap")
            return false
        }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor(white: 0.1, alpha: 1),
        ]
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(
                at: CGPoint(x: 16, y: height - 12 - lineHeight * CGFloat(index + 1) + 4), withAttributes: attributes
            )
        }
        NSGraphicsContext.current = nil
        guard let image = context.makeImage() else {
            log("FAILED: no image")
            return false
        }

        func strip(_ text: String) -> [Character] { Array(text.filter { !$0.isWhitespace }) }
        do {
            var text = ""
            for round in 1...2 {
                let started = CFAbsoluteTimeGetCurrent()
                text = try await TextRecognizer.recognize(image, language: .simplifiedChinese)
                log("\(round == 1 ? "first" : "second") request: \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms")
            }
            let recognised = text.components(separatedBy: "\n")
            for line in recognised { log("    " + line) }
            let expected = strip(lines.joined()), got = strip(text)
            let errors = editDistance(expected, got)
            let rate = Double(errors) / Double(expected.count)
            log("\(image.width)x\(image.height) px, \(recognised.count) lines (expected \(lines.count)), "
                + "\(errors) wrong of \(expected.count) characters (\(String(format: "%.1f", rate * 100))%)")
            let passed = rate <= 0.05 && recognised.count == lines.count
            log(passed ? "PASSED" : "FAILED: more than 5% wrong, or the lines came out differently")
            return passed
        } catch {
            log("FAILED: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Scrolling screenshot

    static let scrollArgument = "--scroll"

    /// `--self-test --scroll [--window]`: opens a window with a long page, scrolls it from top to
    /// bottom in uneven steps, stitches what the screen showed and compares the result with the
    /// page drawn directly. With `--window` only that window is watched, so the test does not
    /// depend on what else is on the screen; without it the display is, as in real use.
    static func runScrollCapture() async -> Bool {
        func log(_ message: String) {
            FileHandle.standardOutput.write(Data(("[self-test] " + message + "\n").utf8))
        }
        guard PermissionManager.hasScreenRecordingAccess else {
            log("SKIPPED: no Screen Recording permission for this process")
            return false
        }
        let test = ScrollTestWindow()
        test.show()
        defer { test.close() }
        try? await Task.sleep(for: .milliseconds(600))
        guard let screen = test.window.screen,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else {
            log("FAILED: the test window is on no screen")
            return false
        }
        let scale = screen.backingScaleFactor
        let isolated = CommandLine.arguments.contains("--window")
        let region = isolated ? test.rectInWindow : test.rectOnScreen
        var request = ScrollCaptureEngine.Request(
            displayID: CGDirectDisplayID(number.uint32Value), sourceRect: region,
            pixelWidth: Int(region.width * scale), pixelHeight: Int(region.height * scale),
            previewWidth: 240, previewHeight: 800
        )
        if isolated {
            request.isolatedWindow = test.windowID
        } else {
            request.keptWindows = [test.windowID]
        }

        let progress = ScrollTestProgress()
        let engine = ScrollCaptureEngine(
            request: request,
            onUpdate: { update in MainActor.assumeIsolated { progress.record(update) } },
            onStopped: { error in
                FileHandle.standardOutput.write(Data("[self-test] stream stopped: \(error.localizedDescription)\n".utf8))
            }
        )
        do {
            try await engine.start()
        } catch {
            log("FAILED: \(error.localizedDescription)")
            return false
        }
        try? await Task.sleep(for: .milliseconds(500))

        let steps: [CGFloat] = [6, 14, 22, 9, 31, 18, 40, 12]
        var offset: CGFloat = 0
        var index = 0
        let started = CFAbsoluteTimeGetCurrent()
        while offset < test.maximumOffset {
            offset = min(offset + steps[index % steps.count], test.maximumOffset)
            // Now and then a little way back up, as people do.
            if index % 20 == 19, offset < test.maximumOffset { offset -= 24 }
            test.scroll(to: offset)
            index += 1
            try? await Task.sleep(for: .milliseconds(16))
        }
        let scrolled = CFAbsoluteTimeGetCurrent() - started
        try? await Task.sleep(for: .milliseconds(700))
        let image = await engine.finish()

        guard let image, let expected = test.renderPage() else {
            log("FAILED: no picture")
            return false
        }
        log("\(isolated ? "window" : "display") capture, region \(request.pixelWidth)x\(request.pixelHeight) px, "
            + "\(index) scroll steps in \(String(format: "%.1f", scrolled)) s, \(progress.updates) updates, "
            + "warned \(progress.warnings) times, last state \(progress.state)")
        log("stitched \(image.width)x\(image.height) px, expected \(expected.width)x\(expected.height) px")
        guard image.width == expected.width, image.height == expected.height,
              let a = grayPixels(image), let b = grayPixels(expected)
        else {
            log("FAILED: the stitched picture has the wrong size")
            return false
        }
        // The two pictures were drawn by different routes; allow each row a small average error.
        var badRows = 0, worst = 0.0
        var badList: [Int] = []
        for y in 0..<image.height {
            var sum = 0
            for x in 0..<image.width {
                sum += abs(Int(a[y * image.width + x]) - Int(b[y * image.width + x]))
            }
            let mean = Double(sum) / Double(image.width)
            worst = max(worst, mean)
            if mean > 6 {
                badRows += 1
                if badList.count < 12 { badList.append(y) }
            }
        }
        if !badList.isEmpty { log("first rows that differ: \(badList)") }
        log("rows that differ from the page: \(badRows) of \(image.height) (largest mean difference \(String(format: "%.1f", worst)) of 255)")
        let passed = badRows == 0
        log(passed ? "PASSED" : "FAILED")
        return passed
    }

    private static func grayPixels(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? pixels : nil
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    private static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}

/// What the scrolling self-test heard from the engine.
@MainActor
private final class ScrollTestProgress {
    var updates = 0
    var warnings = 0
    var state = ScrollCaptureUpdate.State.waiting

    func record(_ update: ScrollCaptureUpdate) {
        updates += 1
        if update.state == .lost, state != .lost { warnings += 1 }
        if update.state != state {
            FileHandle.standardOutput.write(Data("[self-test] \(state) -> \(update.state) at \(update.height) px\n".utf8))
        }
        state = update.state
    }
}

/// A window with a long page in it that scrolls on command, for checking scrolling screenshots
/// without touching the mouse.
@MainActor
final class ScrollTestWindow {
    private final class PageView: NSView {
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.white.setFill()
            bounds.fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(white: 0.1, alpha: 1),
            ]
            var y: CGFloat = 16
            var line = 1
            while y < bounds.height - 220 {
                if line % 17 == 0 {
                    let height = CGFloat(60 + (line * 37) % 140)
                    NSColor(hue: CGFloat((line * 53) % 100) / 100, saturation: 0.55, brightness: 0.85, alpha: 1).setFill()
                    CGRect(x: 24, y: y, width: bounds.width * 0.6, height: height).fill()
                    y += height + 18
                } else {
                    let text = "\(line)  长截图 scrolling screenshot · 第 \(line) 行 · \(line * line) "
                        + String(repeating: "#", count: line % 23)
                    (text as NSString).draw(at: CGPoint(x: 24, y: y), withAttributes: attributes)
                    y += 26
                }
                line += 1
            }
            ("— end of the page · 到底了 —" as NSString).draw(at: CGPoint(x: 24, y: bounds.height - 60), withAttributes: attributes)
        }
    }

    static let visibleSize = CGSize(width: 640, height: 480)
    static let pageHeight: CGFloat = 4200

    let window: NSWindow
    private let scrollView: NSScrollView
    private let page: PageView

    init() {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = Self.visibleSize
        window = NSWindow(
            contentRect: CGRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded(), width: size.width, height: size.height),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.title = "MoShot scroll test"
        window.level = .floating
        window.isReleasedWhenClosed = false
        scrollView = NSScrollView(frame: CGRect(origin: .zero, size: size))
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .white
        page = PageView(frame: CGRect(x: 0, y: 0, width: size.width, height: Self.pageHeight))
        scrollView.documentView = page
        window.contentView = scrollView
    }

    func show() {
        window.orderFrontRegardless()
    }

    func close() {
        window.orderOut(nil)
    }

    var windowID: CGWindowID { CGWindowID(window.windowNumber) }
    var maximumOffset: CGFloat { Self.pageHeight - Self.visibleSize.height }

    func scroll(to offset: CGFloat) {
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The region to capture stays this far inside the page area, clear of the window's border
    /// and rounded corners.
    static let margin: CGFloat = 12

    /// The region in the window's own points, origin top-left.
    var rectInWindow: CGRect {
        CGRect(x: 0, y: window.frame.height - Self.visibleSize.height, width: Self.visibleSize.width, height: Self.visibleSize.height)
            .insetBy(dx: Self.margin, dy: Self.margin)
    }

    /// The region in its screen's points, origin top-left.
    var rectOnScreen: CGRect {
        let frame = window.convertToScreen(scrollView.frame)
        let screen = window.screen?.frame ?? frame
        return CGRect(x: frame.minX - screen.minX, y: screen.maxY - frame.maxY, width: frame.width, height: frame.height)
            .insetBy(dx: Self.margin, dy: Self.margin)
    }

    /// What a scrolling screenshot of the region, scrolled from top to bottom, should come out as.
    func renderPage() -> CGImage? {
        guard let representation = page.bitmapImageRepForCachingDisplay(in: page.bounds) else { return nil }
        page.cacheDisplay(in: page.bounds, to: representation)
        guard let image = representation.cgImage else { return nil }
        let scale = CGFloat(image.width) / page.bounds.width
        return image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: image.height)
            .insetBy(dx: Self.margin * scale, dy: Self.margin * scale))
    }
}

#if DEBUG
/// `MoShot --ui-demo`: walks the real UI through select, countdown, record and result so each
/// step can be checked with screenshots. Debug builds only.
@MainActor
enum UIDemo {
    static let argument = "--ui-demo"
    /// With `--ui-demo`: the disk seems to fill up two seconds into the recording.
    static let lowDiskArgument = "--ui-low-disk"
    /// With `--ui-demo`: writing the file seems to fail two seconds into the recording.
    static let writerFailsArgument = "--ui-writer-fails"
    /// Opens the settings window at launch.
    static let settingsArgument = "--ui-settings"
    static let languageArgument = "--ui-language"

    /// `--ui-shot <step>`: opens the screenshot overlay and stops at the given state.
    static let screenshotArgument = "--ui-shot"
    /// `--ui-shot crashnotice`: shows the card that follows a crash, without one having happened.
    static let crashNoticeStep = "crashnotice"
    /// `--ui-shot diagexport`: what "Export Diagnostics…" does, package in Finder included.
    static let exportStep = "diagexport"
    /// `--ui-shot diagreport`: what "Report a Problem…" does. It opens the browser.
    static let reportStep = "diagreport"

    /// `--ui-update <state>`: shows the update row in Settings → About in one of its states
    /// (checking, uptodate, available, ownsignature, nopackage, downloading, installing, failed, offline, busy)
    /// without going online.
    static let updateStateArgument = "--ui-update"
    /// `--update-feed <file URL>`: reads the latest release from a local file, not from GitHub.
    static let updateFeedArgument = "--update-feed"
    /// `--update-now`: checks for an update at launch and installs it without asking.
    static let updateNowArgument = "--update-now"

    /// `--debug-crash`: crashes two seconds after launch, the way a bug in Swift code would, so
    /// that the system writes a real crash report. The next launch should then offer to report it.
    static let crashArgument = "--debug-crash"

    @inline(never)
    static func crash() {
        Log.info(.app, "crashing on purpose (\(crashArgument))")
        let empty: [Int] = []
        _ = empty[CommandLine.arguments.count]
    }

    /// `--ui-dump <folder> [--ui-dump-after <seconds>]`: some seconds after launch, writes a picture
    /// of each of MoShot's windows and of the main display into the folder. For checking the UI
    /// when the screen itself cannot be looked at.
    static let dumpArgument = "--ui-dump"

    static func dumpWindowsIfAsked() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: dumpArgument), arguments.count > index + 1 else { return }
        let directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        var delay = 4.0
        if let after = arguments.firstIndex(of: "--ui-dump-after"), arguments.count > after + 1 {
            delay = Double(arguments[after + 1]) ?? delay
        }
        Task {
            try? await Task.sleep(for: .seconds(delay))
            await dumpWindows(to: directory)
        }
    }

    static func dumpWindows(to directory: URL) async {
        func log(_ message: String) {
            FileHandle.standardOutput.write(Data(("[ui-dump] " + message + "\n").utf8))
        }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
            log("no shareable content")
            return
        }
        try? FileLocations.ensureDirectory(directory)
        func write(_ filter: SCContentFilter, name: String) async {
            let configuration = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            configuration.width = max(Int(filter.contentRect.width * scale), 1)
            configuration.height = max(Int(filter.contentRect.height * scale), 1)
            configuration.showsCursor = false
            do {
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                let url = directory.appendingPathComponent(name).appendingPathExtension("png")
                try ImageWriter.write(RenderedScreenshot(image: image, scale: scale), format: .png, to: url)
                log("\(name): \(image.width)x\(image.height) at \(Int(filter.contentRect.minX)),\(Int(filter.contentRect.minY))")
            } catch {
                log("\(name) failed: \(error.localizedDescription)")
            }
        }
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let windows = content.windows.filter { $0.owningApplication?.processID == ownProcess }
        for (index, window) in windows.enumerated() {
            await write(SCContentFilter(desktopIndependentWindow: window), name: "window-\(index)-layer\(window.windowLayer)")
        }
        if let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first {
            await write(SCContentFilter(display: display, excludingWindows: []), name: "display")
        }
        log("done")
    }

    /// `--ui-region x,y,width,height`: the region the walkthrough selects, in points from the
    /// top-left corner of the main screen.
    static var debugRegion: CGRect? {
        guard let index = CommandLine.arguments.firstIndex(of: "--ui-region"), CommandLine.arguments.count > index + 1 else {
            return nil
        }
        let parts = CommandLine.arguments[index + 1].split(separator: ",").compactMap { Double($0) }
        return parts.count == 4 ? CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3]) : nil
    }

    static var screenshotStep: String? {
        guard let index = CommandLine.arguments.firstIndex(of: screenshotArgument),
              CommandLine.arguments.count > index + 1
        else { return nil }
        return CommandLine.arguments[index + 1]
    }

    /// Steps: `hover` (just the overlay), `select` (a region with the toolbar), `annotate`
    /// (one of everything drawn), `pin` (a pinned picture), `pinrec` (a pinned picture moved
    /// aside, then the recording walkthrough over it), `ocr` (the overlay for recognising text),
    /// `ocrpanel` (the text of a region in the result panel), `ocrtool` (the same, started from
    /// the screenshot toolbar), `scrollidle` (a scrolling screenshot that waits for the first scroll),
    /// `scroll` (one of a test window that scrolls by itself, left running), `scrollsave` (the
    /// same, saved at the end). With `--ui-isolated` the scrolling steps watch the test window
    /// alone instead of the display.
    static func runScreenshot(
        _ step: String, with screenshots: ScreenshotCoordinator, pins: PinManager, record: @escaping () -> Void
    ) {
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            let region = debugRegion ?? CGRect(x: 220, y: 160, width: 720, height: 420)
            if step == "ocr" || step == "ocrpanel" {
                screenshots.recognizeText()
                try? await Task.sleep(for: .milliseconds(1200))
                guard step == "ocrpanel", let overlay = screenshots.debugOverlay else { return }
                overlay.debugSetSelection(region)
                overlay.finish(.recognizeText)
                return
            }
            if step.hasPrefix("scroll") {
                await runScrollCapture(scrolls: step != "scrollidle", saves: step == "scrollsave", with: screenshots)
                return
            }
            screenshots.trigger()
            try? await Task.sleep(for: .milliseconds(1200))
            guard let overlay = screenshots.debugOverlay, step != "hover" else { return }
            overlay.debugSetSelection(region)
            guard step != "select" else { return }
            if step == "ocrtool" {
                try? await Task.sleep(for: .milliseconds(800))
                overlay.perform(.recognizeSelection, at: nil, screen: 0)
                return
            }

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

    private static var scrollTestWindow: ScrollTestWindow?

    private static func runScrollCapture(scrolls: Bool, saves: Bool, with screenshots: ScreenshotCoordinator) async {
        let test = ScrollTestWindow()
        scrollTestWindow = test
        test.show()
        try? await Task.sleep(for: .milliseconds(600))
        let isolated = CommandLine.arguments.contains("--ui-isolated")
        screenshots.debugAdjustScrollRequest = { request in
            if isolated {
                request.isolatedWindow = test.windowID
                request.sourceRect = test.rectInWindow
            } else {
                request.keptWindows = [test.windowID]
            }
        }
        screenshots.trigger()
        try? await Task.sleep(for: .milliseconds(1200))
        guard let overlay = screenshots.debugOverlay else { return }
        overlay.debugSetSelection(test.rectOnScreen)
        try? await Task.sleep(for: .milliseconds(500))
        overlay.perform(.scrollCapture, at: nil, screen: 0)
        try? await Task.sleep(for: .milliseconds(1000))
        guard scrolls else { return }
        var offset: CGFloat = 0
        while offset < 1500 {
            offset += 11
            test.scroll(to: offset)
            try? await Task.sleep(for: .milliseconds(16))
        }
        guard saves else { return }
        try? await Task.sleep(for: .milliseconds(800))
        screenshots.finishScrollCapture(.save)
    }

    static func run(with coordinator: RecordingCoordinator) {
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if CommandLine.arguments.contains(lowDiskArgument) {
                // The first look is made before the selection, the second when the recording starts.
                coordinator.debugRunOutOfSpace(atLook: 3)
            }
            coordinator.startRegionSelection()
            try? await Task.sleep(for: .milliseconds(1500))
            coordinator.debugSetSelection(CGRect(x: 200, y: 150, width: 640, height: 400))
            try? await Task.sleep(for: .milliseconds(1500))
            coordinator.debugConfirmSelection()
            if CommandLine.arguments.contains(writerFailsArgument) {
                // The countdown is a setting, so wait for its end.
                while coordinator.state == .countdown {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                try? await Task.sleep(for: .seconds(2))
                coordinator.debugFailWriter()
                return
            }
            // Countdown (default 3 s), then a few seconds of recording.
            try? await Task.sleep(for: .milliseconds(7500))
            coordinator.stop()
        }
    }
}
#endif

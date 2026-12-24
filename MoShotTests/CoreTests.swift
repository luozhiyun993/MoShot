import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import MoShot

@Suite struct SessionStateMachineTests {
    @Test func happyPathRunsFromSelectionToResult() {
        var machine = SessionStateMachine()
        #expect(machine.handle(.trigger) == [.presentSelection])
        #expect(machine.state == .selecting)
        #expect(machine.handle(.selectionConfirmed) == [.dismissSelection, .prepareCapture, .startCountdown])
        #expect(machine.state == .countdown)
        #expect(machine.handle(.countdownFinished) == [.beginRecording])
        #expect(machine.state == .recording)
        #expect(machine.handle(.trigger) == [.finishRecording])
        #expect(machine.state == .finishing)
        #expect(machine.handle(.masterFinalized) == [.presentResult])
        #expect(machine.state == .idle)
    }

    @Test func triggerTogglesSelectionOff() {
        var machine = SessionStateMachine()
        _ = machine.handle(.trigger)
        #expect(machine.handle(.trigger) == [.dismissSelection])
        #expect(machine.state == .idle)
    }

    @Test func cancelDuringCountdownAbortsTheCapture() {
        var machine = SessionStateMachine()
        _ = machine.handle(.trigger)
        _ = machine.handle(.selectionConfirmed)
        #expect(machine.handle(.cancel) == [.cancelCountdown, .abortCapture])
        #expect(machine.state == .idle)
    }

    @Test func cancelIsIgnoredWhileRecording() {
        var machine = SessionStateMachine()
        _ = machine.handle(.trigger)
        _ = machine.handle(.selectionConfirmed)
        _ = machine.handle(.countdownFinished)
        #expect(machine.handle(.cancel).isEmpty)
        #expect(machine.state == .recording)
    }

    @Test func durationLimitStopsLikeAManualStop() {
        var machine = SessionStateMachine()
        _ = machine.handle(.trigger)
        _ = machine.handle(.selectionConfirmed)
        _ = machine.handle(.countdownFinished)
        #expect(machine.handle(.durationLimitReached) == [.finishRecording])
    }

    @Test func aDiskThatFillsUpEndsTheRecordingAndKeepsIt() {
        var machine = SessionStateMachine()
        _ = machine.handle(.trigger)
        _ = machine.handle(.selectionConfirmed)
        // Nothing to keep yet.
        #expect(machine.handle(.diskSpaceLow).isEmpty)
        _ = machine.handle(.countdownFinished)
        #expect(machine.handle(.diskSpaceLow) == [.finishRecording])
        #expect(machine.handle(.diskSpaceLow).isEmpty)
        #expect(machine.handle(.masterFinalized) == [.presentResult])
    }

    @Test func triggersAreIgnoredWhileFinishing() {
        var machine = SessionStateMachine()
        _ = machine.handle(.trigger)
        _ = machine.handle(.selectionConfirmed)
        _ = machine.handle(.countdownFinished)
        _ = machine.handle(.stop)
        #expect(machine.handle(.trigger).isEmpty)
        #expect(machine.handle(.stop).isEmpty)
        #expect(machine.state == .finishing)
    }

    @Test func failuresReturnToIdleFromEveryActiveState() {
        var countdown = SessionStateMachine()
        _ = countdown.handle(.trigger)
        _ = countdown.handle(.selectionConfirmed)
        #expect(countdown.handle(.captureFailed) == [.cancelCountdown, .abortCapture, .reportFailure])
        #expect(countdown.state == .idle)

        var recording = countdown
        _ = recording.handle(.trigger)
        _ = recording.handle(.selectionConfirmed)
        _ = recording.handle(.countdownFinished)
        #expect(recording.handle(.captureFailed) == [.abortCapture, .reportFailure])
        #expect(recording.state == .idle)

        var finishing = recording
        _ = finishing.handle(.trigger)
        _ = finishing.handle(.selectionConfirmed)
        _ = finishing.handle(.countdownFinished)
        _ = finishing.handle(.stop)
        #expect(finishing.handle(.captureFailed) == [.abortCapture, .reportFailure])
        #expect(finishing.state == .idle)
    }

    @Test func stopDoesNothingWhenIdle() {
        var machine = SessionStateMachine()
        #expect(machine.handle(.stop).isEmpty)
        #expect(machine.state == .idle)
    }
}

@Suite struct ExportSizingTests {
    @Test func masterSizeIsEvenAndAtBackingScale() {
        let size = ExportSizing.masterPixelSize(pointSize: CGSize(width: 641, height: 401), scale: 2)
        #expect(size == PixelSize(width: 1282, height: 802))
        let odd = ExportSizing.masterPixelSize(pointSize: CGSize(width: 333, height: 201), scale: 1)
        #expect(odd == PixelSize(width: 332, height: 200))
    }

    @Test func masterSizeIsCappedForTheEncoder() {
        let size = ExportSizing.masterPixelSize(pointSize: CGSize(width: 2560, height: 1440), scale: 2)
        #expect(size == PixelSize(width: 4096, height: 2304))
        let tall = ExportSizing.masterPixelSize(pointSize: CGSize(width: 800, height: 1600), scale: 2)
        #expect(tall.height == 2304)
        #expect(tall.width == 1152)
    }

    @Test func gifPresetsLimitTheLongSide() {
        let point = CGSize(width: 1440, height: 810)
        let master = PixelSize(width: 2880, height: 1620)
        let standard = ExportSizing.gifSpec(preset: .standard, pointSize: point, masterSize: master)
        #expect(standard == GIFExportSpec(fps: 15, size: PixelSize(width: 720, height: 405), maxColors: 256))
        let small = ExportSizing.gifSpec(preset: .small, pointSize: point, masterSize: master)
        #expect(small == GIFExportSpec(fps: 10, size: PixelSize(width: 480, height: 270), maxColors: 128))
        let high = ExportSizing.gifSpec(preset: .high, pointSize: point, masterSize: master)
        #expect(high.size == PixelSize(width: 1440, height: 810))
        #expect(high.fps == 20)
    }

    @Test func gifNeverUpscalesASmallSelection() {
        let spec = ExportSizing.gifSpec(
            preset: .standard, pointSize: CGSize(width: 300, height: 200), masterSize: PixelSize(width: 600, height: 400)
        )
        #expect(spec.size == PixelSize(width: 300, height: 200))
    }

    @Test func videoPresetsPickPointOrPixelSize() {
        let point = CGSize(width: 801, height: 601)
        let master = PixelSize(width: 1602, height: 1202)
        let standard = ExportSizing.videoSpec(preset: .standard, pointSize: point, masterSize: master)
        #expect(standard.size == PixelSize(width: 800, height: 600))
        #expect(standard.fps == 30)
        let high = ExportSizing.videoSpec(preset: .high, pointSize: point, masterSize: master)
        #expect(high.size == master)
        #expect(high.fps == 60)
        #expect(standard.bitrate >= 1_000_000 && high.bitrate <= 20_000_000)
    }

    @Test func downgradeDropsFrameRateFirstThenSize() {
        let spec = GIFExportSpec(fps: 15, size: PixelSize(width: 720, height: 404), maxColors: 256)
        let mild = ExportSizing.downgraded(spec, overshoot: 1.2)
        #expect(mild.fps == 10)
        #expect(mild.size == spec.size)
        let severe = ExportSizing.downgraded(spec, overshoot: 2.5)
        #expect(severe.fps == 10)
        #expect(severe.size == PixelSize(width: 540, height: 303))
    }
}

@Suite struct OverlayLayoutTests {
    let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func rectFromTwoPointsIsNormalisedAndClipped() {
        let rect = OverlayLayout.rect(from: CGPoint(x: 500, y: 400), to: CGPoint(x: -50, y: 100), in: bounds)
        #expect(rect == CGRect(x: 0, y: 100, width: 500, height: 300))
    }

    @Test func clampKeepsTheSizeAndMovesInside() {
        let rect = OverlayLayout.clamp(CGRect(x: 1400, y: -20, width: 200, height: 100), to: bounds)
        #expect(rect == CGRect(x: 1240, y: 0, width: 200, height: 100))
    }

    @Test func barGoesBelowThenAboveThenInside() {
        let bar = CGSize(width: 400, height: 60)
        let middle = CGRect(x: 400, y: 300, width: 600, height: 300)
        #expect(OverlayLayout.barOrigin(selection: middle, barSize: bar, bounds: bounds) == CGPoint(x: 500, y: 612))

        let low = CGRect(x: 400, y: 500, width: 600, height: 380)
        #expect(OverlayLayout.barOrigin(selection: low, barSize: bar, bounds: bounds) == CGPoint(x: 500, y: 428))

        let full = bounds
        #expect(OverlayLayout.barOrigin(selection: full, barSize: bar, bounds: bounds) == CGPoint(x: 520, y: 828))
    }

    @Test func barStaysOnScreenHorizontally() {
        let bar = CGSize(width: 400, height: 60)
        let leftEdge = CGRect(x: 0, y: 100, width: 100, height: 100)
        #expect(OverlayLayout.barOrigin(selection: leftEdge, barSize: bar, bounds: bounds).x == 12)
        let rightEdge = CGRect(x: 1340, y: 100, width: 100, height: 100)
        #expect(OverlayLayout.barOrigin(selection: rightEdge, barSize: bar, bounds: bounds).x == 1028)
    }

    @Test func resizeMovesOnlyTheDraggedEdges() {
        let rect = CGRect(x: 100, y: 100, width: 300, height: 200)
        let grown = OverlayLayout.resize(rect, handle: .bottomRight, to: CGPoint(x: 500, y: 400), in: bounds)
        #expect(grown == CGRect(x: 100, y: 100, width: 400, height: 300))
        let top = OverlayLayout.resize(rect, handle: .top, to: CGPoint(x: 999, y: 50), in: bounds)
        #expect(top == CGRect(x: 100, y: 50, width: 300, height: 250))
    }

    @Test func resizeStopsAtTheMinimumSize() {
        let rect = CGRect(x: 100, y: 100, width: 300, height: 200)
        let collapsed = OverlayLayout.resize(rect, handle: .left, to: CGPoint(x: 900, y: 150), in: bounds)
        #expect(collapsed.width == OverlayLayout.minimumSelection)
        #expect(collapsed.maxX == 400)
    }

    @Test func handlesAreHitNearTheirPoints() {
        let rect = CGRect(x: 100, y: 100, width: 300, height: 200)
        #expect(OverlayLayout.handle(at: CGPoint(x: 103, y: 97), for: rect) == .topLeft)
        #expect(OverlayLayout.handle(at: CGPoint(x: 250, y: 300), for: rect) == .bottom)
        #expect(OverlayLayout.handle(at: CGPoint(x: 250, y: 200), for: rect) == nil)
    }
}

@Suite struct KeyComboTests {
    @Test func defaultShortcutReadsControlCommandR() {
        #expect(KeyCombo.defaultRecord.displayString == "⌃⌘R")
        #expect(KeyCombo.defaultRecord.isValidGlobalShortcut)
        #expect(KeyCombo.defaultRecord.menuKeyEquivalent?.key == "r")
    }

    @Test func optionShiftOnlyShortcutsAreRejected() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_R), flags: [.option, .shift])
        #expect(combo.displayString == "⌥⇧R")
        #expect(!combo.isValidGlobalShortcut)
    }

    @Test func modifiersAreListedInSystemOrder() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_6), flags: [.command, .shift, .control, .option])
        #expect(combo.displayString == "⌃⌥⇧⌘6")
    }
}

@Suite struct FileLocationsTests {
    @Test func baseNameUsesTheRecordingTime() {
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = 2
        components.hour = 14; components.minute = 30; components.second = 5
        let date = Calendar.current.date(from: components)!
        #expect(FileLocations.baseName(for: date) == "MoShot 2026-12-02 14.30.05")
    }

    @Test func removesOnlyFilesPastTheRetentionPeriod() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MoShotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let old = directory.appendingPathComponent("old.mp4")
        let recent = directory.appendingPathComponent("recent.mp4")
        try Data([1]).write(to: old)
        try Data([1]).write(to: recent)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-8 * 86_400)], ofItemAtPath: old.path
        )

        #expect(FileLocations.removeFiles(in: directory, olderThan: 7) == 1)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: recent.path))
    }
}

@Suite @MainActor struct AppSettingsTests {
    private func freshDefaults() -> UserDefaults {
        let name = "MoShotTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func defaultsMatchTheDesign() {
        let settings = AppSettings(defaults: freshDefaults())
        #expect(settings.format == .gif)
        #expect(settings.gifPreset == .standard)
        #expect(settings.autoCopy == false)
        #expect(settings.autoSave == true)
        #expect(settings.countdownSeconds == 3)
        #expect(settings.gifMaxDuration == 60)
        #expect(settings.hotkey == .defaultRecord)
        #expect(settings.captureSystemAudio == false)
        #expect(settings.captureMicrophone == false)
        #expect(settings.sizeBudgetBytes == 5_000_000)
    }

    @Test func changesPersistAcrossInstances() {
        let defaults = freshDefaults()
        let first = AppSettings(defaults: defaults)
        first.format = .mp4
        first.hotkey = KeyCombo(keyCode: UInt16(kVK_ANSI_6), flags: [.command, .shift])
        first.countdownSeconds = 5
        first.autoCopy = true

        let second = AppSettings(defaults: defaults)
        #expect(second.format == .mp4)
        #expect(second.hotkey.displayString == "⇧⌘6")
        #expect(second.countdownSeconds == 5)
        #expect(second.autoCopy)
    }

    @Test func countdownCyclesThroughItsChoices() {
        let settings = AppSettings(defaults: freshDefaults())
        settings.cycleCountdown()
        #expect(settings.countdownSeconds == 5)
        settings.cycleCountdown()
        #expect(settings.countdownSeconds == 0)
        settings.cycleCountdown()
        #expect(settings.countdownSeconds == 3)
    }

    @Test func copyingWritesOnlyAFileReference() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("MoShotTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MoShotTests-clip.gif")
        try Data(repeating: 7, count: 200_000).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(ShareService.copyFileReference(url, to: pasteboard))
        let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(urls?.first?.standardizedFileURL == url.standardizedFileURL)
        // Nothing on the pasteboard is anywhere near the size of the file itself.
        let largest = pasteboard.pasteboardItems?
            .flatMap { item in item.types.compactMap { item.data(forType: $0)?.count } }
            .max() ?? 0
        #expect(largest < 4_096)
    }
}

@Suite struct FontsTests {
    /// What a font lookup that AppKit declares non-optional hands back when it fails: a nil that
    /// the type says cannot be there.
    @inline(never) private static func missingFont() -> NSFont {
        unsafeBitCast(0, to: NSFont.self)
    }

    @Test func aNilFromANonOptionalLookupIsSeenAndSkipped() {
        let menlo = NSFont(name: "Menlo", size: 11)
        let font = Fonts.firstAvailable("test", size: 11, [{ Self.missingFont() }, { menlo }, { NSFont.systemFont(ofSize: 11) }])
        #expect(menlo != nil)
        #expect(font == menlo)
    }

    @Test func textStillDrawsWhenEveryLookupFails() {
        let font = Fonts.firstAvailable("test", size: 11, [{ Self.missingFont() }, { nil }])
        #expect(font == nil)
        let attributes = Fonts.attributes(font, color: .white)
        #expect(attributes[.font] == nil)
        #expect(attributes.count == 1)
        // The crash was Core Text throwing while it laid out a line with a nil font among the attributes.
        #expect(("1234, 567" as NSString).size(withAttributes: attributes).width > 0)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "1234, 567", attributes: attributes))
        #expect(CTLineGetGlyphCount(line) == 9)
    }

    @Test func attributesHoldOnlyWhatIsThere() {
        let font = NSFont.systemFont(ofSize: 12)
        let full = Fonts.attributes(font, color: .white)
        #expect(full[.font] as? NSFont == font)
        #expect(full[.foregroundColor] as? NSColor == .white)
        #expect(Fonts.attributes(font).count == 1)
        #expect(Fonts.attributes(nil).isEmpty)
    }

    @Test func systemLookupsGiveTheFontsAppKitGives() {
        #expect(Fonts.monospaced(ofSize: 11, weight: .medium) == NSFont.monospacedSystemFont(ofSize: 11, weight: .medium))
        #expect(Fonts.monospacedDigits(ofSize: 12, weight: .medium) == NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium))
        #expect(Fonts.system(ofSize: 13) == NSFont.systemFont(ofSize: 13))
        #expect(Fonts.system(ofSize: 14, weight: .semibold) == NSFont.systemFont(ofSize: 14, weight: .semibold))
    }

    @Test func aRepeatedFailureIsLoggedEveryPowerOfTen() {
        var tally = FailureTally()
        let logged = (1...1000).compactMap { _ in tally.failed("monospaced", fallback: "Menlo-Regular") }
        #expect(logged == [1, 10, 100, 1000])
    }

    @Test func aChangedFallbackIsLoggedAtOnce() {
        var tally = FailureTally()
        #expect(tally.failed("monospaced", fallback: "Menlo-Regular") == 1)
        #expect(tally.failed("monospaced", fallback: "Menlo-Regular") == nil)
        #expect(tally.failed("monospaced", fallback: "Helvetica") == 3)
        #expect(tally.failed("monospaced", fallback: "Helvetica") == nil)
        // Lookups of different kinds are counted apart.
        #expect(tally.failed("system", fallback: "Helvetica") == 1)
    }

    @Test func recoveryReportsTheFailuresOnce() {
        var tally = FailureTally()
        #expect(tally.recovered("monospaced") == nil)
        _ = tally.failed("monospaced", fallback: "Menlo-Regular")
        _ = tally.failed("monospaced", fallback: "Menlo-Regular")
        #expect(tally.recovered("monospaced") == 2)
        #expect(tally.recovered("monospaced") == nil)
        #expect(tally.failed("monospaced", fallback: "Menlo-Regular") == 1)
    }
}

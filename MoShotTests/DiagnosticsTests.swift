import Foundation
import Testing
@testable import MoShot

private func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("moshot-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct LogFileTests {
    @Test func linesCarryTimeLevelAndCategory() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = LogFile(directory: directory)
        file.append(level: "INFO ", category: "record", message: "idle + trigger -> selecting", date: Date(timeIntervalSince1970: 0))
        let text = try String(contentsOf: directory.appendingPathComponent("moshot.log"), encoding: .utf8)
        #expect(text.hasSuffix(" INFO  [record] idle + trigger -> selecting\n"))
        #expect(text.hasPrefix("19"))
    }

    @Test func aMessageWithLineBreaksStaysOneEntry() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = LogFile(directory: directory)
        file.append(level: "ERROR", category: "app", message: "exception\nframe 0\nframe 1")
        let lines = try String(contentsOf: directory.appendingPathComponent("moshot.log"), encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 3)
        #expect(lines[1] == "    frame 0")
    }

    @Test func aFullFileIsSetAsideAndTheOldestIsDropped() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = LogFile(directory: directory, maxBytes: 400, fileCount: 3)
        for index in 0..<40 {
            file.append(level: "INFO ", category: "app", message: "line \(index) " + String(repeating: "x", count: 40))
        }
        let names = file.files.map(\.lastPathComponent)
        #expect(names == ["moshot.log", "moshot.1.log", "moshot.2.log"])
        for url in file.files {
            let size = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
            #expect(size <= 400)
        }
        // The newest line is in the current file, and the first one is long gone.
        let all = try file.files.map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(all[0].contains("line 39 "))
        #expect(!all.joined().contains("line 0 "))
        // Older files hold older lines.
        #expect(all[1].contains("line 3"))
    }

    @Test func twoWritersDoNotOverwriteEachOther() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Two copies of the app, each with the file open, as after an update or beside a debug build.
        let first = LogFile(directory: directory)
        let second = LogFile(directory: directory)
        first.append(level: "INFO ", category: "app", message: "first 1")
        second.append(level: "INFO ", category: "app", message: "second 1")
        first.append(level: "INFO ", category: "app", message: "first 2")
        second.append(level: "INFO ", category: "app", message: "second 2")
        let lines = try String(contentsOf: directory.appendingPathComponent("moshot.log"), encoding: .utf8).split(separator: "\n")
        #expect(lines.map { String($0.split(separator: "] ").last ?? "") } == ["first 1", "second 1", "first 2", "second 2"])
    }

    @Test func writingGoesOnAfterReopening() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        LogFile(directory: directory).append(level: "INFO ", category: "app", message: "first run")
        LogFile(directory: directory).append(level: "INFO ", category: "app", message: "second run")
        let text = try String(contentsOf: directory.appendingPathComponent("moshot.log"), encoding: .utf8)
        #expect(text.contains("first run") && text.contains("second run"))
    }
}

@Suite struct RedactorTests {
    let redactor = Redactor(home: "/Users/alice", user: "alice", hosts: ["Alice’s MacBook Pro", "alices-mbp.local", "alices-mbp"])

    @Test func theHomeFolderBecomesATilde() {
        #expect(redactor.redact("saved to /Users/alice/Movies/MoShot/a.gif") == "saved to ~/Movies/MoShot/a.gif")
    }

    @Test func theUserNameGoesWhereverItStandsAlone() {
        #expect(redactor.redact("\"userName\":\"alice\", owner alice.") == "\"userName\":\"user\", owner user.")
        // Part of another word is not the user's name.
        #expect(redactor.redact("malice and alice2") == "malice and alice2")
    }

    @Test func theNameOfTheMacGoes() {
        #expect(redactor.redact("MoShot_2026-12-07_alices-mbp.local.hang on Alice’s MacBook Pro") == "MoShot_2026-12-07_host.hang on host")
    }

    @Test func theCrashReporterKeyGoes() {
        let text = "{\"crashReporterKey\" : \"0A1B2C3D-0000-1111-2222-333344445555\",\"pid\":1}"
        #expect(redactor.redact(text) == "{\"crashReporterKey\":\"removed\",\"pid\":1}")
    }

    @Test func aMacCalledMacLeavesTheModelAlone() {
        let plain = Redactor(home: "/Users/bob", user: "bob", hosts: ["Mac", "MacBook"])
        #expect(plain.redact("Model: Mac15,6 on macOS; MacBookPro18,3") == "Model: Mac15,6 on macOS; MacBookPro18,3")
    }
}

@Suite struct CrashReportTests {
    /// The shape of a report the system writes for a Swift runtime trap, cut down to what is read.
    static let sample = """
    {"app_name":"MoShot","timestamp":"2026-12-07 15:30:02.00 +0800","app_version":"0.3.1","slice_uuid":"0bcafe6d-0d87-3e90-8a16-a66ea0978df9","build_version":"4","platform":1,"bundleID":"io.github.luozhiyun993.moshot","bug_type":"309","os_version":"macOS 15.2 (24C101)","incident_id":"11111111-2222-3333-4444-555555555555","name":"MoShot"}
    {
      "pid" : 4242, "procName" : "MoShot", "procPath" : "\\/Applications\\/MoShot.app\\/Contents\\/MacOS\\/MoShot",
      "crashReporterKey" : "0A1B2C3D-0000-1111-2222-333344445555",
      "exception" : {"codes":"0x0000000000000001, 0x00000001a2b3c4d5","rawCodes":[1,7024657621],"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},
      "termination" : {"flags":0,"code":5,"namespace":"SIGNAL","indicator":"Trace\\/BPT trap: 5","byProc":"exc handler","byPid":4242},
      "asi" : {"libswiftCore.dylib":["Fatal error: Index out of range"]},
      "faultingThread" : 1,
      "threads" : [
        {"id":100,"queue":"com.apple.main-thread","frames":[{"imageOffset":2908,"symbol":"mach_msg2_trap","symbolLocation":8,"imageIndex":2}]},
        {"triggered":true,"id":101,"queue":"io.github.luozhiyun993.moshot.capture","frames":[
          {"imageOffset":253140,"symbol":"_assertionFailure(_:_:file:line:flags:)","symbolLocation":176,"imageIndex":1},
          {"imageOffset":109240,"imageIndex":0},
          {"imageOffset":98300,"symbol":"$s6MoShot13CaptureEngineC11appendVideo","symbolLocation":412,"imageIndex":0}
        ]}
      ],
      "usedImages" : [
        {"source":"P","arch":"arm64","base":4294967296,"size":1638400,"uuid":"0bcafe6d-0d87-3e90-8a16-a66ea0978df9","path":"\\/Applications\\/MoShot.app\\/Contents\\/MacOS\\/MoShot","name":"MoShot"},
        {"source":"P","arch":"arm64e","base":6800000000,"size":5300000,"uuid":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee","path":"\\/usr\\/lib\\/swift\\/libswiftCore.dylib","name":"libswiftCore.dylib"},
        {"source":"P","arch":"arm64e","base":6700000000,"size":240000,"uuid":"ffffffff-bbbb-cccc-dddd-eeeeeeeeeeee","path":"\\/usr\\/lib\\/system\\/libsystem_kernel.dylib","name":"libsystem_kernel.dylib"}
      ]
    }
    """

    @Test func theSummaryNamesTheExceptionAndTheCrashedThread() throws {
        let summary = try #require(CrashReports.summary(of: Self.sample))
        #expect(summary.timestamp == "2026-12-07 15:30:02.00 +0800")
        #expect(summary.appVersion == "0.3.1 (4)")
        #expect(summary.osVersion == "macOS 15.2 (24C101)")
        #expect(summary.exception == "EXC_BREAKPOINT (SIGTRAP)")
        #expect(summary.termination == "SIGNAL: Trace/BPT trap: 5")
        #expect(summary.messages == ["Fatal error: Index out of range"])
        #expect(summary.crashedThread == 1)
        #expect(summary.frames == [
            "0  libswiftCore.dylib +0x3dcd4  _assertionFailure(_:_:file:line:flags:)",
            // No symbol in a stripped build: the offset is what the dSYM resolves.
            "1  MoShot +0x1aab8",
            "2  MoShot +0x17ffc  $s6MoShot13CaptureEngineC11appendVideo",
        ])
    }

    @Test func theTextShowsOnlyAsMuchStackAsAsked() throws {
        let summary = try #require(CrashReports.summary(of: Self.sample))
        let text = summary.text(maxFrames: 2)
        #expect(text.contains("Exception: EXC_BREAKPOINT (SIGTRAP)"))
        #expect(text.contains("Message: Fatal error: Index out of range"))
        #expect(text.contains("Crashed thread 1:"))
        #expect(text.contains("1  MoShot +0x1aab8"))
        #expect(!text.contains("appendVideo"))
        #expect(text.hasSuffix("… 1 more"))
    }

    @Test func somethingElseIsNotACrashReport() {
        #expect(CrashReports.summary(of: "not a report") == nil)
        #expect(CrashReports.summary(of: "{\"name\":\"MoShot\"}\n{\"note\":\"nothing here\"}") == nil)
    }

    @Test func onlyMoShotsRecentReportsAreListedNewestFirst() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        func make(_ name: String, age: TimeInterval) throws {
            let url = directory.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        try make("MoShot-2026-12-07-153002.ips", age: 60)
        try make("MoShot-2026-12-01-090000.ips", age: 6 * 86_400)
        try make("MoShot-2026-10-01-090000.ips", age: 60 * 86_400)
        try make("MoShot_2026-12-06-120000_alices-mbp.hang", age: 86_400)
        try make("MoShotHelper-2026-12-07-153002.ips", age: 30)
        try make("Safari-2026-12-07-153002.ips", age: 30)
        try make("MoShot-2026-12-07-153002.txt", age: 30)

        let reports = CrashReports.recent(in: directory, since: now.addingTimeInterval(-30 * 86_400))
        #expect(reports.map(\.name) == [
            "MoShot-2026-12-07-153002.ips", "MoShot_2026-12-06-120000_alices-mbp.hang", "MoShot-2026-12-01-090000.ips",
        ])
        #expect(reports.map(\.isCrash) == [true, false, true])
        #expect(CrashReports.recent(in: directory, since: now.addingTimeInterval(-30 * 86_400), limit: 1).count == 1)
    }

    @Test func aCrashIsNoticedOnceAndOnlyIfItBelongsToThePreviousRun() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func report(_ name: String, _ offset: TimeInterval) -> CrashReport {
            CrashReport(url: URL(fileURLWithPath: "/tmp/\(name)"), date: start.addingTimeInterval(offset))
        }
        let old = report("MoShot-old.ips", -3600)
        let crash = report("MoShot-new.ips", 120)
        let hang = report("MoShot_new.hang", 300)

        #expect(CrashReports.crashToNotice(among: [old, crash, hang], since: start, lastNoticed: nil) == crash)
        #expect(CrashReports.crashToNotice(among: [old, crash, hang], since: start, lastNoticed: "MoShot-new.ips") == nil)
        // A crash from before that run is not this run's crash.
        #expect(CrashReports.crashToNotice(among: [old, hang], since: start, lastNoticed: nil) == nil)
        #expect(CrashReports.crashToNotice(among: [], since: start, lastNoticed: nil) == nil)
    }
}

@Suite struct RunMarkerTests {
    @Test func aMarkerLeftBehindMeansTheRunDidNotEndProperly() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = RunMarker(url: directory.appendingPathComponent("running.json"))
        let firstStart = Date(timeIntervalSince1970: 1_000_000)

        // First run: nothing before it. It crashes, so `end` is never called.
        #expect(marker.begin(pid: 100, now: firstStart, isRunning: { _ in false }) == nil)
        // Second run finds the marker of a process that is gone.
        let found = marker.begin(pid: 200, now: firstStart.addingTimeInterval(60), isRunning: { _ in false })
        #expect(found == firstStart)
        // It quits normally; the third run finds nothing.
        marker.end(pid: 200)
        #expect(marker.begin(pid: 300, now: firstStart.addingTimeInterval(120), isRunning: { _ in false }) == nil)
    }

    @Test func handingOverToANewCopyIsNotACrash() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = RunMarker(url: directory.appendingPathComponent("running.json"))
        let start = Date(timeIntervalSince1970: 1_000_000)

        _ = marker.begin(pid: 100, now: start, isRunning: { _ in false })
        // The relaunched copy starts while the old one is still on its way out.
        #expect(marker.begin(pid: 200, now: start.addingTimeInterval(5), isRunning: { $0 == 100 }) == nil)
        // The old copy quits; the marker now belongs to the new one and stays.
        marker.end(pid: 100)
        #expect(FileManager.default.fileExists(atPath: marker.url.path))
        // If the new copy then crashes, the run after it is told.
        #expect(marker.begin(pid: 300, now: start.addingTimeInterval(90), isRunning: { _ in false }) == start.addingTimeInterval(5))
    }

    @Test func releaseAndDevelopmentBuildsBothCountAsMoShot() {
        #expect(RunMarker.isMoShot(bundleIdentifier: "io.github.luozhiyun993.moshot"))
        #expect(RunMarker.isMoShot(bundleIdentifier: "io.github.luozhiyun993.moshot.debug"))
        #expect(!RunMarker.isMoShot(bundleIdentifier: "io.github.luozhiyun993.moshot.tests"))
        #expect(!RunMarker.isMoShot(bundleIdentifier: "com.apple.Safari"))
        #expect(!RunMarker.isMoShot(bundleIdentifier: nil))
    }
}

@Suite struct DiagnosticsPackageTests {
    @Test func thePackageHoldsTheSummaryTheLogsAndTheReportsAllRedacted() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let log = source.appendingPathComponent("moshot.log")
        try "INFO  [shot] saved to /Users/alice/Pictures/MoShot\n".write(to: log, atomically: true, encoding: .utf8)
        let crash = source.appendingPathComponent("MoShot_2026-12-07-153002_alices-mbp.ips")
        try CrashReportTests.sample.replacingOccurrences(of: "\\/Applications", with: "\\/Users\\/alice\\/Applications")
            .write(to: crash, atomically: true, encoding: .utf8)
        let huge = source.appendingPathComponent("MoShot_2026-12-06-120000_alices-mbp.hang")
        try Data(count: DiagnosticsPackage.maxReportBytes + 1).write(to: huge)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let redactor = Redactor(home: "/Users/alice", user: "alice", hosts: ["alices-mbp"])
        let folder = try DiagnosticsPackage.stage(
            summary: "MoShot diagnostics\nfolder /Users/alice/x\n", logFiles: [log],
            reports: [CrashReport(url: crash, date: now), CrashReport(url: huge, date: now.addingTimeInterval(-60))],
            in: directory.appendingPathComponent("out"), redactor: redactor, now: now
        )

        #expect(folder.lastPathComponent.hasPrefix("MoShot-Diagnostics-"))
        let summary = try String(contentsOf: folder.appendingPathComponent("summary.txt"), encoding: .utf8)
        #expect(summary == "MoShot diagnostics\nfolder ~/x\n")
        let copiedLog = try String(contentsOf: folder.appendingPathComponent("logs/moshot.log"), encoding: .utf8)
        #expect(copiedLog == "INFO  [shot] saved to ~/Pictures/MoShot\n")

        // The report is renamed, so the Mac's name in the file name does not travel with it.
        let reports = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("crashes").path)
        #expect(reports.count == 1)
        #expect(reports[0].hasPrefix("MoShot-") && reports[0].hasSuffix(".ips") && !reports[0].contains("alice"))
        let copiedCrash = try String(contentsOf: folder.appendingPathComponent("crashes/\(reports[0])"), encoding: .utf8)
        #expect(!copiedCrash.contains("alice"))
        #expect(!copiedCrash.contains("0A1B2C3D"))
        // What makes it useful is still there, and it still reads as a crash report.
        #expect(CrashReports.summary(of: copiedCrash)?.exception == "EXC_BREAKPOINT (SIGTRAP)")
    }

    @Test func theFolderBecomesAZip() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = try DiagnosticsPackage.stage(
            summary: "MoShot diagnostics\n", logFiles: [], reports: [], in: directory,
            redactor: Redactor(home: "/Users/alice", user: "alice", hosts: [])
        )
        let archive = try DiagnosticsPackage.zip(folder)
        #expect(archive.pathExtension == "zip")
        // "PK": the signature every zip starts with.
        #expect(try Data(contentsOf: archive).prefix(2) == Data([0x50, 0x4B]))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
}

@Suite struct IssueReporterTests {
    @Test func theLinkFillsInTheFormFields() throws {
        let summary = try #require(CrashReports.summary(of: CrashReportTests.sample))
        let url = IssueReporter.url(version: "0.3.1 (4, release, arm64)", system: "macOS 15.2 · Mac15,6 · Apple M3 Pro", crash: summary)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "github.com")
        #expect(components.path == "/luozhiyun993/MoShot/issues/new")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["template"] == "bug_report.yml")
        #expect(items["title"] == "Crash: EXC_BREAKPOINT (SIGTRAP)")
        #expect(items["version"] == "0.3.1 (4, release, arm64)")
        #expect(items["system"] == "macOS 15.2 · Mac15,6 · Apple M3 Pro")
        // A "+" must survive the trip: unescaped, it would arrive as a space.
        #expect(items["crash"]?.contains("1  MoShot +0x1aab8") == true)
        #expect(url.absoluteString.contains("%2B0x1aab8"))
        #expect(!url.absoluteString.contains(" "))
    }

    @Test func withoutACrashThereIsNoTitleAndNoCrashField() throws {
        let url = IssueReporter.url(version: "0.3.1", system: "macOS 15.2", crash: nil)
        let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name)
        #expect(names == ["template", "version", "system"])
    }

    @Test func aLongStackIsCutUntilTheLinkFits() throws {
        var summary = try #require(CrashReports.summary(of: CrashReportTests.sample))
        summary.frames = (0..<40).map { "\($0)  MoShot +0x\(String($0 * 4096, radix: 16))  " + String(repeating: "s", count: 700) }
        let url = IssueReporter.url(version: "0.3.1", system: "macOS 15.2", crash: summary)
        #expect(url.absoluteString.count <= IssueReporter.maxLength)
        // The fields that say which build crashed are never what gets dropped.
        #expect(url.absoluteString.contains("version=0.3.1"))
    }
}

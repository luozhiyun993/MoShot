import Foundation
import Testing
@testable import MoShot

@MainActor @Suite(.timeLimit(.minutes(1))) struct ResultCardModelTests {
    /// A card for a recording that cannot be read, so every export of it fails before it gets to an
    /// encoder.
    private func card(automaticStop: AutomaticStop? = nil, in directory: URL) throws -> ResultCardModel {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("master.mp4")
        try Data([1]).write(to: url)
        let master = MasterRecording(
            id: UUID(), url: url, pointSize: CGSize(width: 10, height: 10), pixelSize: PixelSize(width: 20, height: 20),
            duration: 1, hasAudio: false, createdAt: Date()
        )
        let settings = AppSettings(defaults: MemoryDefaults())
        settings.saveDirectoryPath = directory.path
        return ResultCardModel(master: master, format: .gif, automaticStop: automaticStop, settings: settings)
    }

    private func withDirectory(_ body: (URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MoShotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory)
    }

    private func waitForFailure(of model: ResultCardModel) async throws {
        while true {
            if case .failed = model.phase { return }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test func leadsToTheOriginalWhenTheExportFails() async throws {
        try await withDirectory { directory in
            let model = try card(automaticStop: .diskSpaceLow, in: directory)
            #expect(model.original == nil && model.note == .stopped(.diskSpaceLow))
            model.start()
            try await waitForFailure(of: model)
            #expect(model.original == model.master.url && model.note == .originalKept)

            // Nothing to lead to once it is gone.
            try FileManager.default.removeItem(at: model.master.url)
            #expect(model.original == nil && model.note == nil)
        }
    }

    @Test func saysWhyTheRecordingEndedByItself() async throws {
        try await withDirectory { directory in
            let limited = try card(automaticStop: .gifLengthLimit, in: directory)
            let ordinary = try card(in: directory)
            #expect(limited.note == .stopped(.gifLengthLimit) && ordinary.note == nil)

            // The advice to switch to video goes away once it is taken; the full disk is still full.
            let full = try card(automaticStop: .diskSpaceLow, in: directory)
            limited.select(.mp4)
            full.select(.mp4)
            #expect(limited.note == nil && full.note == .stopped(.diskSpaceLow))
            limited.close()
            full.close()
        }
    }
}

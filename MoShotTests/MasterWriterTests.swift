import AVFoundation
import Foundation
import os
import Testing
@testable import MoShot

/// The end of a recording, with a simulated writer; see `FakeWriter`.
@Suite(.timeLimit(.minutes(1))) struct MasterWriterTests {
    private struct Setup {
        var writer: FakeWriter
        var video: FakeInput
        var sound: FakeInput
        var master: MasterWriter
        var picture: CVPixelBuffer
        /// How often the recording was told that writing failed.
        var failures: OSAllocatedUnfairLock<Int>

        init(ending: FakeWriter.Ending = .completes, cancelGate: DispatchSemaphore? = nil) throws {
            let writer = FakeWriter(ending: ending, cancelGate: cancelGate)
            self.writer = writer
            let failures = OSAllocatedUnfairLock(initialState: 0)
            self.failures = failures
            video = FakeInput(writer: writer)
            sound = FakeInput(writer: writer)
            master = MasterWriter(writer: writer, video: video, pictures: video, sounds: [sound]) { _ in
                failures.withLock { $0 += 1 }
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &buffer)
            picture = try #require(buffer)
        }

        func show(at seconds: Double) {
            master.append(picture, at: time(seconds))
        }

        func hear(at seconds: Double) throws {
            master.append(try emptySample(at: seconds), to: sound)
        }

        func stop(at seconds: Double) throws {
            try master.endTracks(with: picture, at: time(seconds))
        }

        private func time(_ seconds: Double) -> CMTime {
            CMTime(seconds: seconds, preferredTimescale: 600)
        }
    }

    private enum Outcome { case done, noFrames, writerFailed, stalled, other }

    private func outcome(_ body: () async throws -> Void) async -> Outcome {
        do {
            try await body()
            return .done
        } catch CaptureError.noFrames {
            return .noFrames
        } catch CaptureError.writerFailed {
            return .writerFailed
        } catch CaptureError.encoderStalled {
            return .stalled
        } catch {
            return .other
        }
    }

    @Test func writesFromTheFirstPictureToTheStop() async throws {
        let setup = try Setup()
        try setup.hear(at: 9)
        setup.show(at: 10)
        try setup.hear(at: 10.5)
        setup.show(at: 11)
        setup.show(at: 11)
        // The screen was still for the last two seconds.
        try setup.stop(at: 13)
        // What the stream still delivers after the stop is not part of the recording.
        setup.show(at: 14)
        try setup.hear(at: 14)
        try await setup.master.close()

        #expect(setup.video.times == [10, 11, 13] && setup.video.isFinished)
        #expect(setup.sound.times == [10.5] && setup.sound.isFinished)
        #expect(setup.writer.calls == ["start", "mark", "mark", "end 13.0", "finish"])
        #expect(setup.master.duration == 3 && setup.master.hasSound)
    }

    @Test func endsAtTheLastPictureWhenTheEncoderHasNoRoomForAnother() async throws {
        let setup = try Setup()
        setup.show(at: 10)
        setup.show(at: 12)
        setup.video.ready = { false }
        try setup.stop(at: 13)
        try await setup.master.close()
        #expect(setup.writer.calls.contains("end 12.0"))
        #expect(setup.master.duration == 2 && !setup.master.hasSound)
    }

    /// A full disk, for example. Ending the session of the real writer would now quit the app.
    @Test func reportsAWriterThatFailedDuringTheRecording() async throws {
        let setup = try Setup()
        setup.show(at: 10)
        setup.writer.status = .failed
        #expect(setup.failures.withLock { $0 } == 0)
        setup.show(at: 11)
        try setup.hear(at: 11)
        #expect(setup.failures.withLock { $0 } == 1)
        let result = await outcome { try setup.stop(at: 12) }
        #expect(result == .writerFailed)
        #expect(setup.writer.calls == ["start"])
        #expect(setup.video.times == [10] && !setup.video.isFinished)
    }

    /// A still screen brings no pictures that could run into the failure.
    @Test func noticesAFailureWithoutANewPicture() throws {
        let setup = try Setup()
        setup.show(at: 10)
        setup.master.checkWriter()
        #expect(setup.failures.withLock { $0 } == 0)
        setup.writer.status = .failed
        setup.master.checkWriter()
        setup.master.checkWriter()
        #expect(setup.failures.withLock { $0 } == 1)
    }

    /// From the stop on, the failure is the result of stopping and must not be reported twice.
    @Test func doesNotAnnounceAFailureAfterTheStop() throws {
        let setup = try Setup()
        setup.show(at: 10)
        try setup.stop(at: 12)
        setup.writer.status = .failed
        setup.show(at: 13)
        setup.master.checkWriter()
        #expect(setup.failures.withLock { $0 } == 0)
    }

    @Test func reportsAWriterThatFailedBeforeTheFirstPicture() async throws {
        let setup = try Setup()
        setup.writer.status = .failed
        setup.show(at: 10)
        let result = await outcome { try setup.stop(at: 12) }
        #expect(result == .writerFailed && setup.writer.calls.isEmpty)
    }

    @Test func reportsAWriterThatFailsBetweenTheStopAndTheClose() async throws {
        let setup = try Setup()
        setup.show(at: 10)
        try setup.stop(at: 12)
        setup.writer.status = .failed
        let result = await outcome { try await setup.master.close() }
        #expect(result == .writerFailed && setup.writer.calls == ["start", "mark", "mark"])
    }

    @Test func reportsARecordingWithoutPictures() async throws {
        let setup = try Setup()
        let result = await outcome { try setup.stop(at: 12) }
        #expect(result == .noFrames && setup.writer.calls.isEmpty)
    }

    @Test func reportsAFileThatCouldNotBeClosed() async throws {
        let setup = try Setup(ending: .fails)
        setup.show(at: 10)
        try setup.stop(at: 12)
        let result = await outcome { try await setup.master.close() }
        #expect(result == .writerFailed)
    }

    /// The limit and the end can come at the same moment. The recording is there, so it counts.
    @Test func keepsAFileThatIsDoneWhenTheLimitRunsOut() async throws {
        let setup = try Setup(ending: .never)
        defer { setup.writer.letGo() }
        setup.show(at: 10)
        try setup.stop(at: 12)
        let closing = Task { [master = UncheckedSendable(setup.master)] in
            try await master.value.close(limit: .seconds(1))
        }
        while !setup.writer.calls.contains("finish") {
            try await Task.sleep(for: .milliseconds(1))
        }
        setup.writer.status = .completed
        let result = await outcome { try await closing.value }
        #expect(result == .done)
    }

    @Test func givesUpOnAFileThatNeverCloses() async throws {
        let setup = try Setup(ending: .never)
        defer { setup.writer.letGo() }
        setup.show(at: 10)
        try setup.stop(at: 12)
        let result = await outcome { try await setup.master.close(limit: .milliseconds(50)) }
        #expect(result == .stalled)
    }

    /// Stopping the real writer blocks for as long as the encoder hangs, so whoever gives up on it
    /// must not wait. Its file goes away all the same.
    @Test func abandonsTheFileInTheBackground() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let gate = DispatchSemaphore(value: 0)
        let setup = try Setup(cancelGate: gate)
        setup.show(at: 10)
        setup.master.abandon(file: file)
        // Not waiting: the writer has not let go yet, so its file is still there.
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(!AbandonedFiles.areGone)
        setup.show(at: 11)
        gate.signal()
        while FileManager.default.fileExists(atPath: file.path) {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(setup.writer.calls == ["start", "cancel"] && setup.video.times == [10])
    }

    @Test func doesNotCancelAWriterThatFailedByItself() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = FakeWriter()
        writer.status = .failed
        writer.abandon(file: file)
        while FileManager.default.fileExists(atPath: file.path) {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(writer.calls.isEmpty)
    }
}

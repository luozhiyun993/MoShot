import AVFoundation
import Foundation
import Testing
@testable import MoShot

/// Exporting to an encoder that stalls or fails, with a simulated one; see `FakeWriter`.
@Suite(.timeLimit(.minutes(1))) struct EncoderFeedTests {
    private func track(_ input: FakeInput, _ steps: [EncoderFeed.Step]) -> EncoderFeed.Track {
        var rest = steps[...]
        return EncoderFeed.Track(input: input) { rest.popFirst() ?? .end(nil) }
    }

    private enum Outcome { case done, stalled, writeFailed, cancelled, other }

    private func outcome(_ body: () async throws -> Void) async -> Outcome {
        do {
            try await body()
            return .done
        } catch ExportError.encoderStalled {
            return .stalled
        } catch ExportError.writeFailed {
            return .writeFailed
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .other
        }
    }

    // MARK: - Handing over samples

    @Test func handsOverEveryTrackInOrder() async throws {
        let video = FakeInput(), audio = FakeInput()
        try await EncoderFeed(writer: FakeWriter()).run([
            track(video, [.sample(try emptySample(at: 0)), .skipped, .sample(try emptySample(at: 1)), .end(try emptySample(at: 2))]),
            track(audio, [.sample(try emptySample(at: 0.5))]),
        ])
        #expect(video.times == [0, 1, 2] && video.isFinished)
        #expect(audio.times == [0.5] && audio.isFinished)
    }

    /// The writer holds one track back until the other has caught up.
    @Test func keepsFeedingOneTrackWhileTheOtherWaits() async throws {
        let audio = FakeInput()
        let video = FakeInput(ready: { audio.isFinished })
        try await EncoderFeed(writer: FakeWriter(), stallLimit: .seconds(30)).run([
            track(video, [.sample(try emptySample(at: 0))]),
            track(audio, [.sample(try emptySample(at: 0)), .sample(try emptySample(at: 1))]),
        ])
        #expect(video.isFinished && audio.isFinished)
    }

    @Test func givesUpOnAnEncoderThatTakesNothing() async throws {
        let writer = FakeWriter()
        let video = FakeInput(ready: { false })
        let result = await outcome {
            try await EncoderFeed(writer: writer, stallLimit: .milliseconds(50)).run([track(video, [.end(nil)])])
        }
        #expect(result == .stalled)
        #expect(video.times.isEmpty && !video.isFinished)
        #expect(writer.calls.isEmpty)
    }

    /// Slow is not stalled: the limit is for each pause and not for all of them together.
    @Test func waitsForASlowEncoder() async throws {
        let clock = SuspendingClock()
        var last = clock.now
        let video = FakeInput(ready: {
            guard last.duration(to: clock.now) >= .milliseconds(100) else { return false }
            last = clock.now
            return true
        })
        let start = clock.now
        try await EncoderFeed(writer: FakeWriter(), stallLimit: .milliseconds(800)).run([
            track(video, try (0..<9).map { .sample(try emptySample(at: Double($0))) }),
        ])
        #expect(video.times.count == 9 && video.isFinished)
        #expect(start.duration(to: clock.now) > .milliseconds(800))
    }

    /// A writer that failed, say on a full disk, never says ready again. The limit is far away, so
    /// only the look at its status can end this.
    @Test func noticesAWriterThatFailedWhileWaiting() async throws {
        let writer = FakeWriter()
        var asked = 0
        let video = FakeInput(ready: {
            asked += 1
            if asked == 3 { writer.status = .failed }
            return false
        })
        let result = await outcome {
            try await EncoderFeed(writer: writer, stallLimit: .seconds(3600)).run([track(video, [.end(nil)])])
        }
        #expect(result == .writeFailed)
    }

    @Test func noticesAWriterThatFailsAtTheEndOfATrack() async throws {
        let writer = FakeWriter()
        let video = FakeInput(writer: writer)
        let track = EncoderFeed.Track(input: video) {
            writer.status = .failed
            return .end(nil)
        }
        let result = await outcome { try await EncoderFeed(writer: writer).run([track]) }
        #expect(result == .writeFailed && !video.isFinished)
    }

    @Test func reportsASampleThatIsRefused() async throws {
        for step in [EncoderFeed.Step.sample(try emptySample(at: 0)), .end(try emptySample(at: 0))] {
            let video = FakeInput()
            video.accepts = false
            let result = await outcome { try await EncoderFeed(writer: FakeWriter()).run([track(video, [step])]) }
            #expect(result == .writeFailed && !video.isFinished)
        }
    }

    @Test func canBeCancelledWhileTheEncoderTakesNothing() async throws {
        let task = Task {
            try await EncoderFeed(writer: FakeWriter(), stallLimit: .seconds(3600))
                .run([track(FakeInput(ready: { false }), [.end(nil)])])
        }
        try await Task.sleep(for: .milliseconds(30))
        task.cancel()
        let result = await outcome { try await task.value }
        #expect(result == .cancelled)
    }

    // MARK: - Closing the file

    @Test func closesTheFile() async throws {
        let writer = FakeWriter()
        try await EncoderFeed(writer: writer).finish(at: .zero, limit: .seconds(3600))
        #expect(writer.calls == ["end 0.0", "finish"])
    }

    @Test func givesUpOnAFileThatNeverCloses() async throws {
        let writer = FakeWriter(ending: .never)
        defer { writer.letGo() }
        let result = await outcome { try await EncoderFeed(writer: writer).finish(at: .zero, limit: .milliseconds(50)) }
        #expect(result == .stalled)
    }

    @Test func canBeCancelledWhileTheFileCloses() async throws {
        let writer = FakeWriter(ending: .never)
        defer { writer.letGo() }
        let task = Task { try await EncoderFeed(writer: writer).finish(at: .zero, limit: .seconds(3600)) }
        while !writer.calls.contains("finish") {
            try await Task.sleep(for: .milliseconds(2))
        }
        task.cancel()
        let result = await outcome { try await task.value }
        #expect(result == .cancelled)
    }

    @Test func reportsAFileThatCouldNotBeClosed() async throws {
        let result = await outcome {
            try await EncoderFeed(writer: FakeWriter(ending: .fails)).finish(at: .zero, limit: .seconds(3600))
        }
        #expect(result == .writeFailed)
    }

    /// The real writer raises an exception when a session is ended after it failed, which would
    /// quit the app.
    @Test func leavesAWriterAloneThatIsNoLongerWriting() async throws {
        for status in [AVAssetWriter.Status.failed, .cancelled, .completed] {
            let writer = FakeWriter()
            writer.status = status
            let result = await outcome { try await EncoderFeed(writer: writer).finish(at: .zero, limit: .seconds(3600)) }
            #expect(result == .writeFailed && writer.calls.isEmpty)
        }
    }

    @Test func givesLargeFilesMoreTimeToClose() {
        #expect(EncoderFeed.finishLimit(bytes: 0) == .seconds(60))
        #expect(EncoderFeed.finishLimit(bytes: 5_000_000_000) == .seconds(5060))
        #expect(EncoderFeed.finishLimit(bytes: -1) == .seconds(60))
    }
}

import Foundation
import os
import Testing
@testable import MoShot

@Suite(.timeLimit(.minutes(1))) struct DiskSpaceTests {
    /// Gives one answer after the other and then stays with the last.
    private final class Disk: Sendable {
        private let answers: OSAllocatedUnfairLock<[Int64?]>
        private let count = OSAllocatedUnfairLock(initialState: 0)

        init(_ answers: [Int64?]) {
            self.answers = OSAllocatedUnfairLock(initialState: answers)
        }

        var looks: Int { count.withLock { $0 } }

        @Sendable func measure() -> Int64? {
            count.withLock { $0 += 1 }
            return answers.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
        }
    }

    @Test func waitsUntilTooLittleIsLeft() async {
        let disk = Disk([2_000_000_000, DiskSpace.minimum, DiskSpace.minimum - 1])
        let free = await DiskSpace.waitUntilLow(every: .milliseconds(1), measure: disk.measure)
        #expect(free == DiskSpace.minimum - 1 && disk.looks == 3)
    }

    /// Not every volume says how much room it has.
    @Test func keepsLookingWhenTheAnswerIsMissing() async {
        let disk = Disk([nil, nil, 0])
        let free = await DiskSpace.waitUntilLow(every: .milliseconds(1), measure: disk.measure)
        #expect(free == 0 && disk.looks == 3)
    }

    @Test func endsWithoutAnAnswerWhenCancelled() async throws {
        let disk = Disk([DiskSpace.minimum])
        let task = Task { await DiskSpace.waitUntilLow(every: .seconds(3600), measure: disk.measure) }
        while disk.looks == 0 {
            try await Task.sleep(for: .milliseconds(1))
        }
        task.cancel()
        #expect(await task.value == nil)
    }

    /// The user stops the recording while the system is still being asked.
    @Test func givesNoAnswerThatArrivesAfterTheCancellation() async throws {
        let answer = DispatchSemaphore(value: 0)
        let looks = OSAllocatedUnfairLock(initialState: 0)
        let task = Task {
            await DiskSpace.waitUntilLow(every: .milliseconds(1)) {
                looks.withLock { $0 += 1 }
                _ = answer.wait(timeout: .now() + 5)
                return 0
            }
        }
        while looks.withLock({ $0 }) == 0 {
            try await Task.sleep(for: .milliseconds(1))
        }
        task.cancel()
        answer.signal()
        #expect(await task.value == nil)
    }

    @Test func readsTheFreeSpaceOfAFolderThatDoesNotExistYet() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect((FileLocations.freeSpaceBytes(at: folder) ?? 0) > 0)
    }
}

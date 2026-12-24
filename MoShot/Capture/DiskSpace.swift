import Foundation

/// Room on the disk for a recording.
///
/// The index of a master file is written last, and nothing can play the file without it. One that
/// runs into a full disk is therefore lost as a whole, so a recording has to end before that.
enum DiskSpace {
    /// A recording needs this many bytes to start, and stops by itself when fewer are left.
    static let minimum: Int64 = 500_000_000

    /// Looks until less than `minimum` is left and returns how much that is, or nil when the task
    /// is cancelled first. A disk that does not say how much it has counts as having enough.
    /// - Parameter measure: called in the background; asking the system takes some 25 ms.
    static func waitUntilLow(
        every interval: Duration = .seconds(2), measure: @escaping @Sendable () -> Int64?
    ) async -> Int64? {
        while !Task.isCancelled {
            let free = await Task.detached(priority: .utility) { measure() }.value
            if let free, free < minimum {
                return Task.isCancelled ? nil : free
            }
            try? await Task.sleep(for: interval)
        }
        return nil
    }
}

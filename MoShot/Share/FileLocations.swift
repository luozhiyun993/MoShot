import Foundation

/// Where MoShot keeps its files, and the housekeeping for them.
enum FileLocations {
    static var applicationSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MoShot", isDirectory: true)
    }

    /// Master recordings; removed after the retention period.
    static var mastersDirectory: URL {
        applicationSupport.appendingPathComponent("Masters", isDirectory: true)
    }

    /// Exports made while "save when finished" is off.
    static var scratchExportsDirectory: URL {
        applicationSupport.appendingPathComponent("Exports", isDirectory: true)
    }

    static var defaultSaveDirectory: URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        return movies.appendingPathComponent("MoShot", isDirectory: true)
    }

    static var defaultScreenshotDirectory: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        return pictures.appendingPathComponent("MoShot", isDirectory: true)
    }

    static func ensureDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// "MoShot 2026-12-02 14.30.05"
    static func baseName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "MoShot " + formatter.string(from: date)
    }

    static func newMasterURL(id: UUID) -> URL {
        mastersDirectory.appendingPathComponent(id.uuidString).appendingPathExtension("mp4")
    }

    static func freeSpaceBytes(at url: URL) -> Int64? {
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path), probe.path != "/" {
            probe.deleteLastPathComponent()
        }
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Deletes files in `directory` last modified more than `days` ago. Returns how many were removed.
    @discardableResult
    static func removeFiles(in directory: URL, olderThan days: Int, now: Date = Date()) -> Int {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        var removed = 0
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff, (try? manager.removeItem(at: file)) != nil {
                removed += 1
            }
        }
        return removed
    }
}

import AppKit
import UniformTypeIdentifiers

/// Copy, save and reveal for a finished export.
@MainActor
enum ShareService {
    /// Puts a reference to the file on the clipboard. Only the path is written, never the
    /// file's contents, so the clipboard stays tiny however large the recording is.
    @discardableResult
    static func copyFileReference(_ url: URL, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func openFolder(_ url: URL) {
        try? FileLocations.ensureDirectory(url)
        NSWorkspace.shared.open(url)
    }

    /// Asks where to put a copy of the file. Returns the chosen location, or `nil` if cancelled.
    static func saveCopy(of url: URL, format: OutputFormat) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.allowedContentTypes = [format == .gif ? UTType.gif : UTType.mpeg4Movie]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let destination = panel.url else { return nil }
        do {
            if destination != url {
                _ = try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: url, to: destination)
            }
            return destination
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }
}

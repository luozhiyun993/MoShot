import SwiftUI

/// The line under the version in Settings → About: checks for a new version and installs it.
struct UpdateRow: View {
    @ObservedObject var updates: UpdateController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                status
                Spacer(minLength: 8)
                buttons
            }
            if let caption {
                Text(caption.text)
                    .font(.caption)
                    .foregroundStyle(caption.isProblem ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch updates.state {
        case .idle, .failed:
            EmptyView()
        case .checking:
            ProgressView().controlSize(.small)
            Text(L10n.checkingForUpdates).foregroundStyle(.secondary)
        case .upToDate:
            Label(L10n.upToDate, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .available(let release):
            Label(L10n.updateAvailable(release.version.description), systemImage: "arrow.down.circle.fill")
                .foregroundStyle(Color.accentColor)
        case .downloading(_, let fraction):
            ProgressView(value: fraction).frame(width: 140)
            Text(L10n.downloadingUpdate(Int((fraction * 100).rounded()))).monospacedDigit().foregroundStyle(.secondary)
        case .installing:
            ProgressView().controlSize(.small)
            Text(L10n.installingUpdate).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var buttons: some View {
        switch updates.state {
        case .idle, .upToDate:
            Button(L10n.checkForUpdates) { updates.check(manual: true) }
        case .checking:
            Button(L10n.checkForUpdates) {}.disabled(true)
        case .available:
            Button(L10n.whatsNew, action: updates.openReleasePage)
                .buttonStyle(.link)
            if updates.blocker == nil {
                Button(L10n.update) { updates.install() }
                    .buttonStyle(.borderedProminent)
            } else {
                Button(L10n.openDownloadPage, action: updates.openReleasePage)
            }
        case .downloading:
            Button(L10n.cancel, action: updates.cancelDownload)
        case .installing:
            EmptyView()
        case .failed(_, let release):
            if release != nil {
                Button(L10n.openDownloadPage, action: updates.openReleasePage)
            }
            Button(L10n.checkForUpdates) { updates.check(manual: true) }
        }
    }

    /// What went wrong, why "Update" did nothing, or why this copy only offers the download page.
    private var caption: (text: String, isProblem: Bool)? {
        if case .failed(let message, _) = updates.state {
            return (message, true)
        }
        if let notice = updates.notice {
            return (notice, true)
        }
        guard case .available = updates.state, let blocker = updates.blocker else { return nil }
        switch blocker {
        case .ownSignature: return (L10n.updateBlockedOwnSignature, false)
        case .translocated: return (L10n.updateBlockedTranslocated, false)
        case .folderNotWritable: return (L10n.updateBlockedFolder, false)
        case .noArchive: return (L10n.updateBlockedNoArchive, false)
        }
    }
}

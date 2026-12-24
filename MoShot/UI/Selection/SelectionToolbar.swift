import SwiftUI

/// The bar under the selection: format, capture options, start and cancel.
struct SelectionToolbar: View {
    @ObservedObject var settings: AppSettings
    var onStart: () -> Void
    var onCancel: () -> Void

    @State private var microphoneDenied = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Picker("", selection: $settings.format) {
                    Text(OutputFormat.gif.label).tag(OutputFormat.gif)
                    Text(L10n.video).tag(OutputFormat.mp4)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                ToolbarToggle(
                    systemImage: settings.showCursor ? "cursorarrow" : "cursorarrow.slash",
                    help: L10n.cursor,
                    isOn: $settings.showCursor
                )

                Button(action: settings.cycleCountdown) {
                    Label(
                        settings.countdownSeconds == 0 ? L10n.off : L10n.seconds(settings.countdownSeconds),
                        systemImage: "timer"
                    )
                    .monospacedDigit()
                }
                .help(L10n.countdown)

                if settings.format == .mp4 {
                    ToolbarToggle(
                        systemImage: settings.captureSystemAudio ? "speaker.wave.2.fill" : "speaker.slash",
                        help: L10n.systemAudio,
                        isOn: $settings.captureSystemAudio
                    )
                    ToolbarToggle(
                        systemImage: settings.captureMicrophone ? "mic.fill" : "mic.slash",
                        help: microphoneDenied ? L10n.microphoneDenied : L10n.microphone,
                        isOn: Binding(get: { settings.captureMicrophone }, set: setMicrophone)
                    )
                }

                Button(action: onStart) {
                    Label(L10n.startRecording, systemImage: "record.circle.fill")
                }
                .buttonStyle(.prominent(.red))

                Button(L10n.cancel, action: onCancel)
            }
            .controlSize(.large)
            .padding(8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.15)))

            Text(microphoneDenied ? L10n.microphoneDenied : L10n.selectionKeys)
                .font(.caption)
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.black.opacity(0.6), in: Capsule())
        }
        .focusable(false)
        .fixedSize()
        // Again when the format changes: the microphone only matters for video.
        .task(id: settings.format) { await checkMicrophone() }
    }

    /// The switch can be on while the permission is not there: macOS forgets the permission of an
    /// ad-hoc signed copy when it is updated, and the user can take it away in System Settings.
    /// The recording would then be silent without a word, so this asks, or turns the switch off.
    private func checkMicrophone() async {
        guard settings.format == .mp4 else { return }
        switch PermissionManager.microphoneCheck(wanted: settings.captureMicrophone, status: PermissionManager.microphoneStatus) {
        case .nothing:
            break
        case .ask:
            Log.info(.record, "the microphone switch is on but the permission was never asked for; asking")
            let allowed = await PermissionManager.requestMicrophoneAccess()
            Log.info(.record, "microphone \(allowed ? "allowed" : "not allowed")")
            // Only ever off: the user may have turned the switch off while the question was up.
            if !allowed {
                settings.captureMicrophone = false
            }
            microphoneDenied = !allowed
        case .turnOff:
            Log.info(.record, "the microphone switch is on but the permission is \(PermissionManager.microphoneStatusName); turning it off")
            settings.captureMicrophone = false
            microphoneDenied = true
        }
    }

    private func setMicrophone(_ enabled: Bool) {
        guard enabled else {
            settings.captureMicrophone = false
            return
        }
        Task {
            let allowed = await PermissionManager.requestMicrophoneAccess()
            settings.captureMicrophone = allowed
            microphoneDenied = !allowed
        }
    }
}

private struct ToolbarToggle: View {
    var systemImage: String
    var help: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Image(systemName: systemImage)
                .frame(width: 18)
        }
        .toggleStyle(.button)
        .help(help)
        .accessibilityLabel(help)
    }
}

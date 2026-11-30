import AppKit
import SwiftUI

struct LiveTranscriptSettingsView: View {
    @Environment(AppCore.self) private var core
    @Environment(AppSettings.self) private var settings
    @State private var microphoneAccess = Permissions.microphoneAccess()

    var body: some View {
        Form {
            Section {
                Toggle(isOn: enabledBinding) {
                    SettingsFeatureToggleLabel(
                        anchor: .liveTranscriptLiveTranscript, title: "Enable Live Transcript",
                        subtitle: "Transcribe your microphone and the Mac’s audio as a call goes.")
                }
                if settings.liveTranscriptEnabled, microphoneAccess != .granted {
                    SettingsRow(
                        title: "Microphone access is off",
                        subtitle: "Allow it in Privacy & Security ▸ Microphone."
                    ) {
                        Button("Open System Settings…") { Permissions.openMicrophoneSettings() }
                    }
                }
                SettingsRow(
                    title: "System audio",
                    subtitle: "Needs Screen & System Audio Recording; without it, only you are heard."
                ) {
                    Button("Open System Settings…") { Permissions.openSystemAudioSettings() }
                }
                .settingsEnabled(settings.liveTranscriptEnabled)
            } footer: {
                Text(
                    "Records only while a transcript runs. Audio stays in memory and is "
                        + "transcribed on this Mac, in Dictation’s language; the text is kept "
                        + "only if you copy or save it."
                )
                .foregroundStyle(.secondary)
            }
            .settingsAnchor(.liveTranscriptLiveTranscript)

            FeatureCommandsSection(owner: .liveTranscript, anchor: .liveTranscriptCommands)
                .settingsEnabled(settings.liveTranscriptEnabled)
        }
        .formStyle(.grouped)
        .settingsScrollTarget(.liveTranscript)
        // Nothing announces a grant made in System Settings meanwhile.
        .task {
            microphoneAccess = Permissions.microphoneAccess()
            for await _ in NotificationCenter.default.notifications(
                named: NSApplication.didBecomeActiveNotification)
            {
                microphoneAccess = Permissions.microphoneAccess()
            }
        }
    }

    /// Routed through the coordinator, because turning it on is consent to recording.
    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { settings.liveTranscriptEnabled },
            set: { core.liveTranscriptCoordinator.setEnabled($0) })
    }
}

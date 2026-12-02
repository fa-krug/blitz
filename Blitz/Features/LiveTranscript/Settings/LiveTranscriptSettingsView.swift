import AppKit
import SwiftUI

struct LiveTranscriptSettingsView: View {
    @Environment(AppCore.self) private var core
    @Environment(AppSettings.self) private var settings
    @State private var microphoneAccess = Permissions.microphoneAccess()

    var body: some View {
        @Bindable var settings = settings
        return Form {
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
                Toggle(isOn: $settings.liveTranscriptKeepsRecording) {
                    SettingsRowTitle(.liveTranscriptLiveTranscript, "Keep the recording")
                    Text("Holds the audio in a temporary file until the transcript closes, to save it.")
                }
                .settingsEnabled(settings.liveTranscriptEnabled)
            } footer: {
                Text(
                    "Records only while a transcript runs. Audio stays in memory unless you keep "
                        + "the recording, and is transcribed on this Mac, in Dictation’s language; "
                        + "the text is kept only if you copy or save it."
                )
                .foregroundStyle(.secondary)
            }
            .settingsAnchor(.liveTranscriptLiveTranscript)

            SpeechEngineSection(
                anchor: .liveTranscriptSpeechModel, engine: $settings.liveTranscriptEngine,
                footer: "Apple’s model streams words as they are said. A downloaded model "
                    + "transcribes at each pause, and Parakeet previews the words in between; Qwen "
                    + "times no words, so other voices are split per passage rather than per word."
            )
            .settingsEnabled(settings.liveTranscriptEnabled)

            LiveTranscriptCleanupSection()
                .settingsEnabled(settings.liveTranscriptEnabled && settings.aiEnabled)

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

private struct LiveTranscriptCleanupSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AISettingsStore.self) private var aiSettings
    @Environment(CodexSubscriptionManager.self) private var subscription
    @Environment(InstalledAIManager.self) private var installedAI

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle(isOn: $settings.liveTranscriptAutoCleanup) {
                SettingsRowTitle(.liveTranscriptAICleanup, "Clean up while recording")
                Text(
                    settings.aiEnabled
                        ? "Tidies each finished passage as the conversation goes on."
                        : "Turn on AI in Settings ▸ AI first.")
            }
            AIModelSelectionRows(
                selection: aiSettings.liveTranscriptCleanupModel,
                inheritedTitle: "Same as default model",
                select: aiSettings.selectLiveTranscriptCleanupModel,
                modelLabel: {
                    SettingsRowTitle(.liveTranscriptAICleanup, "Model")
                    Text("Tidies the transcript’s wording and punctuation.")
                },
                effortLabel: {
                    SettingsRowTitle(.liveTranscriptAICleanup, "Reasoning effort")
                }
            )
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    SettingsRowTitle(.liveTranscriptAICleanup, "Vocabulary")
                    Text(
                        "Names and terms the cleanup should spell as written, separated by "
                            + "commas or lines."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                TextField(
                    "Vocabulary", text: $settings.liveTranscriptVocabulary,
                    prompt: Text("Kubernetes, Figma, Siobhan"), axis: .vertical
                )
                .labelsHidden()
                .textFieldStyle(.plain)
                .lineLimit(6, reservesSpace: true)
                .frame(maxHeight: .infinity, alignment: .top)
                .settingsEditorTextArea(height: Theme.Size.editorTextHeight)
            }
        } header: {
            SettingsSectionHeader(.liveTranscriptAICleanup)
        } footer: {
            Text(
                "Cleanup sends the transcript’s text, never audio, to the chosen model. Apple "
                    + "Intelligence keeps it on this Mac; other models send it to their provider."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        // A route that went away while this pane was closed must not show as chosen.
        .onAppear { aiSettings.reconcile(subscription: subscription, installedAI: installedAI) }
    }
}

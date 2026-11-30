import SwiftUI

/// Which speech model a feature uses, and the chosen download; Dictation's and Live Transcript's.
struct SpeechEngineSection: View {
    let anchor: SettingsAnchor
    @Binding var engine: SpeechEngine
    let footer: String

    var body: some View {
        Section {
            Picker(selection: $engine) {
                ForEach(SpeechEngine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            } label: {
                SettingsRowTitle(anchor, "Speech model")
            }
            if let model = engine.model {
                SpeechModelDownloadRow(model: model)
            } else {
                Text(engine.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            SettingsSectionHeader(anchor)
        } footer: {
            Text(footer)
                .foregroundStyle(.secondary)
        }
    }
}

/// One model's download: ready to fetch, running with its progress, or installed.
private struct SpeechModelDownloadRow: View {
    @Environment(AppCore.self) private var core
    let model: SpeechModel

    private var coordinator: SpeechModelCoordinator { core.speechModelCoordinator }
    private var manager: SpeechModelManager { coordinator.manager }

    var body: some View {
        if manager.downloading == model {
            progress
        } else {
            SettingsRow(title: model.title, subtitle: subtitle, subtitleLineLimit: 2) {
                EmptyView()
            } trailing: {
                if manager.isInstalled(model) {
                    Button("Remove") { coordinator.remove(model) }
                        .disabled(manager.removing != nil)
                } else {
                    Button("Download") { coordinator.download(model) }
                        .disabled(manager.downloading != nil)
                }
            }
        }
    }

    private var subtitle: String {
        if manager.removing == model { return "Removing…" }
        if manager.isInstalled(model) { return "\(model.summary) Installed, \(model.coverage)." }
        if manager.downloading != nil { return "Another model is downloading." }
        return "\(model.summary) About \(model.approximateInstalledMegabytes) MB, \(model.coverage)."
    }

    private var progress: some View {
        let received = manager.downloadProgress?.received ?? 0
        let total = manager.downloadProgress?.total ?? 0
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("Downloading \(model.title)…")
                Spacer()
                Button("Cancel") { coordinator.cancelDownload() }
            }
            if total > 0 {
                ProgressView(value: Double(received), total: Double(total))
                    .accessibilityLabel("Speech model download progress")
                Text(
                    "\(received.formatted(.byteCount(style: .file))) of "
                        + total.formatted(.byteCount(style: .file))
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .accessibilityLabel("Preparing speech model download")
            }
        }
    }
}

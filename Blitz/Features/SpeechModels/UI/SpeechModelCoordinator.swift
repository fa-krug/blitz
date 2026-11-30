import Foundation

/// Settings' actions on downloaded speech models: download, cancel and remove, reported in the HUD.
@MainActor
@Observable
final class SpeechModelCoordinator {
    let manager: SpeechModelManager
    private unowned let core: AppCore

    init(manager: SpeechModelManager, core: AppCore) {
        self.manager = manager
        self.core = core
    }

    func download(_ model: SpeechModel) {
        Task {
            do {
                try await manager.download(model)
                core.showMessage("\(model.title) is ready")
            } catch {
                guard !Self.isCancellation(error) else { return }
                core.showMessage("Couldn’t download \(model.title)", tone: .danger)
            }
        }
    }

    func cancelDownload() {
        manager.cancelDownload()
    }

    func remove(_ model: SpeechModel) {
        Task {
            guard
                await core.confirm(
                    title: "Remove \(model.title)?",
                    message: "Frees about \(model.approximateInstalledMegabytes) MB. "
                        + "Download it again to use it.",
                    symbol: "trash", confirmTitle: "Remove")
            else { return }
            do {
                try await manager.delete(model)
            } catch {
                core.showMessage(error.localizedDescription, tone: .danger)
            }
        }
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}

import AppKit
import SwiftUI

/// The transcript's floating panel; the user owns its frame, which AppKit autosaves.
@MainActor
final class LiveTranscriptWindowController: NSObject, NSWindowDelegate {
    private static let frameAutosaveName = "Live Transcript Window"

    private unowned let coordinator: LiveTranscriptCoordinator
    private var panel: LiveTranscriptPanel?

    init(coordinator: LiveTranscriptCoordinator) {
        self.coordinator = coordinator
    }

    /// Ordered front without key, so the app the call runs in keeps the keyboard.
    func show() {
        let panel = ensurePanel()
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        seatTrafficLights(in: panel)
        // The corner is clipped in SwiftUI, so the shadow has to be recut from what was drawn.
        panel.invalidateShadow()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    // MARK: - NSWindowDelegate

    /// The red button and ⌘W both arrive here; the coordinator decides whether the window goes.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        coordinator.close()
        return false
    }

    /// `contentMinSize` alone leaks frames below it; AppKit takes whatever this returns verbatim.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(
            width: max(frameSize.width, Theme.Size.liveTranscriptWindowMinimum.width),
            height: max(frameSize.height, Theme.Size.liveTranscriptWindowMinimum.height))
    }

    func windowDidResize(_ notification: Notification) {
        guard let panel else { return }
        seatTrafficLights(in: panel)
    }

    func windowDidUpdate(_ notification: Notification) {
        guard let panel else { return }
        seatTrafficLights(in: panel)
    }

    // MARK: - Private

    private func ensurePanel() -> LiveTranscriptPanel {
        if let panel { return panel }
        let root = LiveTranscriptView().environment(coordinator).motionScope()
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        let panel = LiveTranscriptPanel(content: hosting, size: Theme.Size.liveTranscriptWindow)
        panel.contentMinSize = Theme.Size.liveTranscriptWindowMinimum
        panel.delegate = self
        panel.onEscape = { [weak coordinator] in coordinator?.escape() }
        panel.onSave = { [weak coordinator] in coordinator?.save() }
        panel.setFrameAutosaveName(Self.frameAutosaveName)
        if !panel.setFrameUsingName(Self.frameAutosaveName) { panel.center() }
        // An autosaved frame can sit below the floor, so it is clamped on the way back in.
        panel.setContentSize(
            CGSize(
                width: max(panel.frame.width, Theme.Size.liveTranscriptWindowMinimum.width),
                height: max(panel.frame.height, Theme.Size.liveTranscriptWindowMinimum.height)))
        if let close = panel.standardWindowButton(.closeButton) {
            close.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(trafficLightFrameDidChange),
                name: NSView.frameDidChangeNotification, object: close)
        }
        self.panel = panel
        return panel
    }

    @objc private func trafficLightFrameDidChange(_ notification: Notification) {
        // AppKit can finish laying out the traffic lights after posting the frame change.
        Task { @MainActor [weak self] in
            guard let self, let panel else { return }
            seatTrafficLights(in: panel)
        }
    }

    /// Idempotent, as Notes' is: AppKit re-seats the lights on a resize and a title change.
    private func seatTrafficLights(in window: NSWindow) {
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap(window.standardWindowButton)
        guard let leading = buttons.first, let band = leading.superview?.bounds.height else {
            return
        }
        // Centred in the drawn band, not AppKit's shorter one, and clamped so none is clipped.
        let size = leading.frame.height
        let y = max(0, band - size - (Theme.Size.noteTitlebar - size) / 2)
        let shift = Theme.Size.noteTrafficLightInset - leading.frame.minX
        guard shift != 0 || leading.frame.origin.y != y else { return }
        for button in buttons {
            button.frame.origin.x += shift
            button.frame.origin.y = y
        }
    }
}

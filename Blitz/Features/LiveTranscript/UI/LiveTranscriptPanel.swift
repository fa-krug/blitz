import AppKit
import Carbon.HIToolbox

/// Floats over a call without taking its keyboard: it becomes key only once clicked.
final class LiveTranscriptPanel: NSPanel, AnimatedPanel {
    var onEscape: (() -> Void)?
    var onSave: (() -> Void)?
    /// Also keeps the panel from inheriting key when the palette or a dialog orders out.
    private var acceptsKey = false

    init(content: NSView, size: CGSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        followMotion()
        isReleasedWhenClosed = false
        isRestorable = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        // `.automatic` draws a hairline the moment the transcript scrolls under the bar.
        titlebarSeparatorStyle = .none
        contentView = content
    }

    /// The main menu is offered chords first, so this is the fallback for a non-activating panel.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !event.isARepeat, modifiers == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "s": onSave?()
        case "w": performClose(nil)
        default: return false
        }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown { acceptsKey = true }
        guard event.type == .keyDown, Int(event.keyCode) == kVK_Escape, !event.isARepeat else {
            super.sendEvent(event)
            return
        }
        onEscape?()
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func resignKey() {
        super.resignKey()
        acceptsKey = false
    }

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }
}

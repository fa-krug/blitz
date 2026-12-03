import SwiftUI

struct LiveTranscriptView: View {
    var body: some View {
        ZStack(alignment: .top) {
            LiveTranscriptBody()
            LiveTranscriptTitleBar()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Colors.panelScrim)
        .background(GlassEffectView())
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        // The band above is the title bar; AppKit must not inset the content a second time.
        .ignoresSafeArea()
    }
}

/// Floats over the transcript, which dissolves beneath it as the palette's list does.
private struct LiveTranscriptTitleBar: View {
    var body: some View {
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .overlay { LiveTranscriptDragRegion() }
            LiveTranscriptActions()
        }
        .frame(height: Theme.Size.noteTitlebar)
        .overlay {
            LiveTranscriptStatus()
                .padding(.horizontal, Theme.Size.noteTitleInset)
                .allowsHitTesting(false)
        }
    }
}

private struct LiveTranscriptStatus: View {
    @Environment(LiveTranscriptCoordinator.self) private var coordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Theme.Spacing.xxs) {
            HStack(spacing: Theme.Spacing.sm) {
                if coordinator.phase == .recording {
                    SymbolImage(name: "circle.fill", size: Theme.Size.colorDot)
                        .foregroundStyle(Theme.Colors.destructive)
                        .symbolEffect(.pulse, isActive: !reduceMotion)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .foregroundStyle(Theme.Colors.textPrimary)
                clock
            }
            .font(Theme.Typography.bar)
            if let localeName = coordinator.localeName {
                Text(localeName)
                    .font(Theme.Typography.rowTrailing)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
    }

    private var title: String {
        switch coordinator.phase {
        case .idle: ""
        case .starting: "Starting…"
        case .recording: "Recording"
        case .stopping: "Finishing…"
        case .stopped: coordinator.isCleaningUp ? "Cleaning up…" : "Stopped"
        }
    }

    @ViewBuilder
    private var clock: some View {
        if coordinator.phase == .recording, let startedAt = coordinator.startedAt {
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                elapsed(coordinator.elapsed(at: context.date))
            }
        } else {
            elapsed(coordinator.elapsed(at: Date()))
        }
    }

    @ViewBuilder
    private func elapsed(_ duration: Duration?) -> some View {
        if let duration {
            Text(duration.formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2))))
                .monospacedDigit()
                .foregroundStyle(Theme.Colors.textSecondary)
        }
    }
}

/// The launcher's footer capsule, with glyphs in place of pills, as Notes' title bar has.
private struct LiveTranscriptActions: View {
    @Environment(LiveTranscriptCoordinator.self) private var coordinator

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            if coordinator.phase.isActive {
                action("stop.circle", "Stop Recording", coordinator.stop)
            }
            if coordinator.offersCleanUp {
                button("Clean up with AI", coordinator.cleanUp) {
                    if coordinator.isCleaningUp || !coordinator.cleaningIDs.isEmpty {
                        Spinner()
                            .font(.system(size: Theme.Size.noteGlyph))
                            .foregroundStyle(Theme.Colors.progress)
                    } else {
                        SymbolImage(name: "wand.and.sparkles", size: Theme.Size.noteGlyph)
                    }
                }
                .disabled(!coordinator.canCleanUp)
            }
            // Shown with AI off too, since Copy and Save still write the rendition chosen here.
            if coordinator.transcript.hasCleanups {
                switch coordinator.rendition {
                case .cleaned:
                    action("text.badge.checkmark", "Show original", coordinator.toggleRendition)
                case .original:
                    action("text.quote", "Show cleaned", coordinator.toggleRendition)
                }
            }
            action("doc.on.doc", "Copy Transcript", coordinator.copy)
                .disabled(!coordinator.canExport)
            action("square.and.arrow.down", "Save as Markdown  ⌘S", coordinator.save)
                .disabled(!coordinator.canExport)
            if coordinator.offersCleanUp {
                action("sparkles", "Ask AI about the Transcript", coordinator.askAI)
                    .disabled(!coordinator.canExport)
            }
            if coordinator.keepsRecording {
                action("waveform", "Save Recording", coordinator.saveRecording)
                    .disabled(coordinator.recording == nil)
            }
        }
        .padding(Theme.Spacing.xs)
        // Behind the buttons, not around them: glass clips content, tooltips draw outside it.
        .background { Capsule().fill(Color.clear).frosted(in: Capsule()) }
        .padding(.trailing, Theme.Spacing.md)
    }

    private func action(
        _ symbol: String, _ label: String, _ perform: @escaping () -> Void
    ) -> some View {
        button(label, perform) { SymbolImage(name: symbol, size: Theme.Size.noteGlyph) }
    }

    private func button(
        _ label: String, _ perform: @escaping () -> Void,
        @ViewBuilder glyph: () -> some View
    ) -> some View {
        BarButton(isCompact: true, action: perform) {
            glyph()
                .frame(width: Theme.Size.noteGlyph, height: Theme.Size.noteGlyph)
        }
        .focusable(false)
        .accessibilityLabel(label)
        // An AppKit tooltip never shows while the app sits inactive behind this panel.
        .tooltip(label, alignment: .trailing, edge: .bottom)
    }
}

private struct LiveTranscriptBody: View {
    @Environment(LiveTranscriptCoordinator.self) private var coordinator

    var body: some View {
        if coordinator.transcript.isEmpty {
            LiveTranscriptEmptyState()
        } else {
            LiveTranscriptList()
        }
    }
}

private struct LiveTranscriptEmptyState: View {
    @Environment(LiveTranscriptCoordinator.self) private var coordinator

    var body: some View {
        VStack(spacing: Theme.Spacing.lg) {
            SymbolImage(name: "waveform", size: Theme.Size.noteEmptyGlyph)
                .foregroundStyle(Theme.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.Typography.rowTitle)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var message: String {
        switch coordinator.phase {
        case .idle, .starting: "Starting…"
        case .recording: "Listening…"
        case .stopping, .stopped: "Nothing was transcribed"
        }
    }
}

private struct LiveTranscriptList: View {
    @Environment(LiveTranscriptCoordinator.self) private var coordinator
    /// Cleared when the reader scrolls up, so new words stop dragging them back down.
    @State private var followsTail = true

    /// Below this a backward move is momentum settling, not the reader asking for the wheel.
    private static let deliberateScroll: CGFloat = 2
    private static let tail = "live-transcript-tail"

    /// Where the reader sits and whether that is the end; new words move the end on their own.
    private struct ScrollMark: Equatable {
        var offset: CGFloat
        var container: CGFloat
        var atEnd: Bool
    }

    var body: some View {
        let suggestions = coordinator.transcript.suggestedNames
        let cleaning = coordinator.cleaningIDs
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    LazyVStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                        ForEach(coordinator.transcript.blocks(coordinator.rendition)) { block in
                            TranscriptBlockView(
                                block: block, suggestion: suggestions[block.speaker],
                                cleaningIDs: cleaning.isEmpty
                                    ? [] : Set(block.pieces.map(\.id).filter(cleaning.contains)),
                                isEditing: coordinator.editingBlockID == block.id
                            )
                            .equatable()
                        }
                    }
                    // Outside the lazy stack, so following the tail never aims at an unbuilt row.
                    Color.clear
                        .frame(height: Theme.Spacing.xxs)
                        .id(Self.tail)
                }
                .padding(.horizontal, Theme.Size.noteEditorInset)
                .padding(.bottom, Theme.Spacing.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            // The title bar floats over the list, so the first block starts below it.
            .contentMargins(.top, Theme.Size.noteTitlebar, for: .scrollContent)
            .ignoresSafeArea()
            .modifier(TranscriptScrollFade(followsTail: followsTail))
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: ScrollMark.self) { geometry in
                ScrollMark(
                    offset: geometry.contentOffset.y,
                    container: geometry.containerSize.height,
                    atEnd: geometry.contentOffset.y + geometry.containerSize.height
                        + geometry.contentInsets.top
                        >= geometry.contentSize.height - Theme.Spacing.chatFollowTailSlack)
            } action: { old, new in
                if new.atEnd {
                    followsTail = true
                } else if new.container != old.container || new.offset >= old.offset {
                    // A scroll asked inside this geometry pass is lost, so the re-pin waits a turn.
                    if followsTail { Task { follow(proxy) } }
                } else if new.offset < old.offset - Self.deliberateScroll {
                    followsTail = false
                }
            }
            .onChange(of: coordinator.transcriptRevision) { follow(proxy) }
        }
    }

    private func follow(_ proxy: ScrollViewProxy) {
        guard followsTail else { return }
        proxy.scrollTo(Self.tail, anchor: .bottom)
    }
}

/// Not `edgeDissolve`: its bottom band waits for a palette bar this panel lacks, and hid live words.
private struct TranscriptScrollFade: ViewModifier {
    let followsTail: Bool

    /// Text hidden past each edge, 0 while the list rests against it.
    @State private var hidden = Hidden()

    private struct Hidden: Equatable {
        var above: CGFloat = 0
        var below: CGFloat = 0
    }

    private static let band = Theme.Size.liveTranscriptScrollFade
    /// Text under the title band ghosts rather than vanishing, as it does under the palette's header.
    private static let titleFloor: CGFloat = 0.15

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Hidden.self) { geometry in
                Hidden(
                    above: geometry.contentOffset.y + geometry.contentInsets.top,
                    below: geometry.contentSize.height + geometry.contentInsets.bottom
                        - geometry.containerSize.height - geometry.contentOffset.y)
            } action: { _, new in
                hidden = Hidden(above: max(0, new.above), below: max(0, new.below))
            }
            .mask(
                GeometryReader { geometry in
                    LinearGradient(
                        stops: stops(height: geometry.size.height),
                        startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea()
            )
    }

    private func stops(height: CGFloat) -> [Gradient.Stop] {
        let titleEnd = Theme.Size.noteTitlebar + Self.band
        guard height > titleEnd + Self.band else { return [.init(color: .black, location: 0)] }
        let top = min(hidden.above / Self.band, 1)
        // A new line outgrows the view a frame before the list re-pins, so a follower never fades.
        let bottom = followsTail ? 0 : min(hidden.below / Self.band, 1)
        return [
            .init(color: .black.opacity(1 - top), location: 0),
            .init(
                color: .black.opacity(1 - top * (1 - Self.titleFloor)),
                location: Theme.Size.noteTitlebar / height),
            .init(color: .black, location: titleEnd / height),
            .init(color: .black, location: 1 - Self.band / height),
            .init(color: .black.opacity(1 - bottom), location: 1)
        ]
    }
}

/// Takes values, not the transcript, so a new line redraws only the blocks it changed.
private struct TranscriptBlockView: View, @MainActor Equatable {
    let block: LiveTranscript.Block
    let suggestion: String?
    /// This block's pieces the model is reading now.
    let cleaningIDs: Set<UUID>
    let isEditing: Bool
    @Environment(LiveTranscriptCoordinator.self) private var coordinator

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.block == rhs.block && lhs.suggestion == rhs.suggestion
            && lhs.cleaningIDs == rhs.cleaningIDs && lhs.isEditing == rhs.isEditing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.sm) {
                Button {
                    coordinator.editSpeaker(of: block.id)
                } label: {
                    Text(block.label)
                        .font(Theme.Typography.sectionHeader)
                        .foregroundStyle(speakerColor)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .pointerStyle(.link)
                .disabled(!hasFinalText)
                .accessibilityHint("Rename, reassign or remove this speaker")
                if let suggestion {
                    Text("Maybe \(suggestion)?")
                        .font(Theme.Typography.rowTrailing)
                        .foregroundStyle(Theme.Colors.textTertiary)
                }
                Text(block.start.formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2))))
                    .font(Theme.Typography.rowTrailing)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Colors.textTertiary)
                if !cleaningIDs.isEmpty {
                    Spinner()
                        .font(Theme.Typography.rowTrailing)
                        .foregroundStyle(Theme.Colors.progress)
                        .accessibilityLabel("Cleaning up")
                }
            }
            if isEditing {
                SpeakerEditor(block: block)
            }
            Text(text)
                .font(Theme.Typography.rowTitle)
                .lineSpacing(Theme.Spacing.chatLine)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Words still being recognised are replaced as they settle, so only settled ones are moved.
    private var hasFinalText: Bool {
        block.pieces.contains { $0.kind != .volatile }
    }

    private var speakerColor: Color {
        switch block.speaker {
        case .you: Theme.Colors.primaryAction
        case .system: Theme.Colors.textSecondary
        case .participant, .named:
            Theme.Colors.transcriptParticipants[
                ((block.participantNumber ?? 1) - 1) % Theme.Colors.transcriptParticipants.count]
        }
    }

    /// Words still being recognized, or being cleaned, read dimmer until they settle.
    private var text: AttributedString {
        block.pieces.enumerated().reduce(into: AttributedString()) { text, item in
            let piece = item.element
            var run = AttributedString(item.offset == 0 ? piece.text : " " + piece.text)
            let settled = piece.kind != .volatile && !cleaningIDs.contains(piece.id)
            run.swiftUI.foregroundColor = settled ? Theme.Colors.noteText : Theme.Colors.textSecondary
            text += run
        }
    }
}

/// Renames the block's speaker, everywhere or for this block, hands it over, or removes them.
private struct SpeakerEditor: View {
    let block: LiveTranscript.Block
    @Environment(LiveTranscriptCoordinator.self) private var coordinator
    @State private var name: String
    @FocusState private var nameFocused: Bool

    init(block: LiveTranscript.Block) {
        self.block = block
        _name = State(initialValue: block.label)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .font(Theme.Typography.rowTitle)
                .foregroundStyle(Theme.Colors.textPrimary)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.barControl, style: .continuous)
                        .fill(Theme.Colors.controlSurface)
                )
                .focused($nameFocused)
                .onSubmit(renameEverywhere)
            if let suggestion = coordinator.suggestedName(for: block.speaker) {
                HStack(spacing: Theme.Spacing.xxs) {
                    pill("Use “\(suggestion)”", tooltip: "Rename this speaker everywhere, as AI suggests") {
                        coordinator.renameSpeaker(block.speaker, to: suggestion)
                    }
                    pill("Not Them", tooltip: "Dismiss AI’s suggestion") {
                        coordinator.dismissSuggestion(for: block.speaker)
                    }
                }
            }
            if !others.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Theme.Spacing.xxs) {
                        Text("Said by")
                            .font(Theme.Typography.rowTrailing)
                            .foregroundStyle(Theme.Colors.textTertiary)
                            .padding(.trailing, Theme.Spacing.xs)
                        ForEach(others, id: \.label) { choice in
                            pill(choice.label, tooltip: "Give this block to \(choice.label)") {
                                coordinator.moveBlock(block.id, to: choice.speaker)
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            HStack(spacing: Theme.Spacing.xxs) {
                pill(
                    "Rename All", tooltip: "Rename this speaker everywhere  ↩",
                    isEnabled: !trimmed.isEmpty || isDefaultable, action: renameEverywhere)
                pill(
                    "This Block Only", tooltip: "Give only this block to that name",
                    isEnabled: !trimmed.isEmpty
                ) {
                    coordinator.renameBlock(block.id, to: name)
                }
                Spacer(minLength: Theme.Spacing.sm)
                pill(
                    "Remove", tooltip: removeTooltip, tint: Theme.Colors.destructive,
                    isEnabled: !others.isEmpty
                ) {
                    coordinator.removeSpeaker(block.speaker)
                }
            }
        }
        .padding(Theme.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.Colors.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.Colors.cardStroke)
        )
        .textSelection(.disabled)
        .onAppear { nameFocused = true }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// An empty name restores a speaker's own label; someone named only for a block keeps theirs.
    private var isDefaultable: Bool {
        if case .named = block.speaker { false } else { true }
    }

    private var others: [(speaker: TranscriptSpeaker, label: String)] {
        coordinator.speakerChoices.filter { $0.speaker != block.speaker }
    }

    private var removeTooltip: String {
        coordinator.offersCleanUp
            ? "Remove this speaker; AI gives each line to whoever fits"
            : "Remove this speaker; each line goes to the speaker before it"
    }

    private func renameEverywhere() {
        guard !trimmed.isEmpty || isDefaultable else { return }
        coordinator.renameSpeaker(block.speaker, to: name)
    }

    private func pill(
        _ title: String, tooltip: String, tint: Color = Theme.Colors.textPrimary,
        isEnabled: Bool = true, action: @escaping () -> Void
    ) -> some View {
        BarButton(action: action) {
            Text(title)
                .font(Theme.Typography.chip)
                .foregroundStyle(isEnabled ? tint : Theme.Colors.textTertiary)
                .lineLimit(1)
        }
        .disabled(!isEnabled)
        .focusable(false)
        .tooltip(tooltip, alignment: .leading, edge: .bottom)
    }
}

/// The band is drawn by SwiftUI over a hidden title bar, so it drags the window itself.
private struct LiveTranscriptDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> LiveTranscriptDragView { LiveTranscriptDragView() }
    func updateNSView(_ view: LiveTranscriptDragView, context: Context) {}
}

private final class LiveTranscriptDragView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

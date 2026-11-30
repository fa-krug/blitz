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
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    ForEach(coordinator.transcript.blocks(coordinator.rendition)) { block in
                        TranscriptBlockView(block: block, cleaningIDs: coordinator.cleaningIDs)
                    }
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
            .edgeDissolve()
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
            .onChange(of: coordinator.transcript) { follow(proxy) }
        }
    }

    private func follow(_ proxy: ScrollViewProxy) {
        guard followsTail else { return }
        proxy.scrollTo(Self.tail, anchor: .bottom)
    }
}

private struct TranscriptBlockView: View {
    let block: LiveTranscript.Block
    let cleaningIDs: Set<UUID>

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.sm) {
                Text(block.label)
                    .font(Theme.Typography.sectionHeader)
                    .foregroundStyle(speakerColor)
                Text(block.start.formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2))))
                    .font(Theme.Typography.rowTrailing)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Colors.textTertiary)
                if block.pieces.contains(where: { cleaningIDs.contains($0.id) }) {
                    Spinner()
                        .font(Theme.Typography.rowTrailing)
                        .foregroundStyle(Theme.Colors.progress)
                        .accessibilityLabel("Cleaning up")
                }
            }
            Text(text)
                .font(Theme.Typography.rowTitle)
                .lineSpacing(Theme.Spacing.chatLine)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var speakerColor: Color {
        switch block.speaker {
        case .you: Theme.Colors.primaryAction
        case .system: Theme.Colors.textSecondary
        case .participant:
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

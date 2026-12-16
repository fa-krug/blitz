import AppKit
import SwiftUI

/// A transcript in its own hosting view: in the composer's, every key had every message checked.
struct ChatTranscriptHost<Content: View>: View {
    @Environment(\.metrics) private var metrics
    let chat: AIChatState
    /// Kept until `chat` changes, so it has to observe whatever else it draws.
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            TranscriptHostingView(
                key: TranscriptHostKey(
                    chat: ObjectIdentifier(chat), metrics: metrics, insets: geometry.safeAreaInsets),
                content: content
            )
            // Still under the bars, as a scroll view is; the insets keep its ends clear of them.
            .ignoresSafeArea()
        }
    }
}

private struct TranscriptHostKey: Equatable {
    let chat: ObjectIdentifier
    let metrics: InterfaceMetrics
    let insets: EdgeInsets
}

private struct TranscriptHostingView<Content: View>: NSViewRepresentable {
    let key: TranscriptHostKey
    let content: () -> Content

    @MainActor
    final class Coordinator {
        var key: TranscriptHostKey?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        // The outer view's insets already count the title bar, so AppKit must not add it again.
        host.safeAreaRegions = []
        return host
    }

    func updateNSView(_ host: NSHostingView<AnyView>, context: Context) {
        guard context.coordinator.key != key else { return }
        context.coordinator.key = key
        host.rootView = AnyView(
            content()
                .safeAreaPadding(key.insets)
                .environment(\.metrics, key.metrics)
                .motionScope())
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: NSHostingView<AnyView>, context: Context
    ) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

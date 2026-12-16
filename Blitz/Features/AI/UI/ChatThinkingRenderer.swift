import AppKit
import SwiftUI

/// Thinking only grows, so an update appends to the text storage and keeps the layout before it.
@MainActor
final class ChatThinkingRenderer {
    private struct Drawn: Equatable {
        var text: String
        let highlight: ChatTextHighlight?
        let leaf: [Int]
        let metrics: InterfaceMetrics
    }

    private var drawn: Drawn?

    func update(
        _ storage: NSTextStorage, to text: String, highlight: ChatTextHighlight?, leaf: [Int],
        metrics: InterfaceMetrics
    ) -> ChatRenderedText {
        let next = Drawn(text: text, highlight: highlight, leaf: leaf, metrics: metrics)
        if let added = added(by: next, in: storage) {
            storage.append(NSAttributedString(string: added, attributes: Self.attributes(metrics)))
            drawn = next
            return ChatRenderedText(string: storage, codeBlocks: [], current: nil)
        }
        let whole = NSMutableAttributedString(string: text, attributes: Self.attributes(metrics))
        let current = highlight?.mark(whole, leaf: leaf)
        storage.setAttributedString(whole)
        drawn = next
        return ChatRenderedText(string: storage, codeBlocks: [], current: current)
    }

    /// Nil when the text has to be drawn afresh; a match can span the join, so find always does.
    private func added(by next: Drawn, in storage: NSTextStorage) -> String? {
        guard let drawn, next.highlight == nil, next.text.hasUTF8Prefix(drawn.text),
            Drawn(text: next.text, highlight: drawn.highlight, leaf: drawn.leaf, metrics: drawn.metrics)
                == next,
            storage.length == drawn.text.utf16.count
        else { return nil }
        return String(next.text.utf8.dropFirst(drawn.text.utf8.count))
    }

    private static func attributes(_ metrics: InterfaceMetrics) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = metrics.spacing.chatLine
        return [
            .font: metrics.typography.textNSFont(.callout), .paragraphStyle: style,
            .foregroundColor: NSColor(Theme.Colors.textSecondary)
        ]
    }
}

import AppKit
import SwiftUI

/// What find is looking for in one message, handed down so every text it draws marks the words.
struct ChatTextHighlight: Equatable {
    let query: String
    /// The match find is on, when it is in this message; only that one takes the solid mark.
    let current: ChatFindOccurrence?

    /// The id the drawn text holding the current match takes, so the transcript can scroll to it.
    static let currentAnchor = "chat-find-current"

    func isCurrent(_ leaf: [Int]) -> Bool { current?.leaf == leaf }

    func attributed(_ string: String, leaf: [Int]) -> AttributedString {
        var text = AttributedString(string)
        apply(to: &text, leaf: leaf)
        return text
    }

    /// Marks every match in place, so Markdown's own runs — code, emphasis — stay as they are.
    func apply(to text: inout AttributedString, leaf: [Int]) {
        let plain = String(text.characters)
        for (index, range) in ChatFindIndex.ranges(of: query, in: plain).enumerated() {
            let start = plain.distance(from: plain.startIndex, to: range.lowerBound)
            let length = plain.distance(from: range.lowerBound, to: range.upperBound)
            let lower = text.characters.index(text.startIndex, offsetBy: start)
            let upper = text.characters.index(lower, offsetBy: length)
            let solid = current?.leaf == leaf && current?.index == index
            text[lower..<upper].backgroundColor = solid ? Theme.Colors.findCurrent : Theme.Colors.findMatch
            if solid { text[lower..<upper].foregroundColor = Theme.Colors.findCurrentInk }
        }
    }

    /// The same marks on AppKit text; answers where the current match is, if it is in this one.
    func mark(_ text: NSMutableAttributedString, leaf: [Int]) -> NSRange? {
        let plain = text.string
        var found: NSRange?
        for (index, range) in ChatFindIndex.ranges(of: query, in: plain).enumerated() {
            let span = NSRange(range, in: plain)
            let solid = current?.leaf == leaf && current?.index == index
            let tint = solid ? Theme.Colors.findCurrent : Theme.Colors.findMatch
            text.addAttribute(.backgroundColor, value: NSColor(tint), range: span)
            guard solid else { continue }
            text.addAttribute(.foregroundColor, value: NSColor(Theme.Colors.findCurrentInk), range: span)
            found = span
        }
        return found
    }
}

extension View {
    /// Only the view drawing the current match carries the anchor the transcript scrolls to.
    @ViewBuilder
    func findAnchor(_ highlight: ChatTextHighlight?, leaf: [Int]) -> some View {
        if highlight?.isCurrent(leaf) == true {
            id(ChatTextHighlight.currentAnchor)
        } else {
            self
        }
    }
}

/// Equal whatever it holds, so handing it down again never redraws a message.
struct ChatStayHere: Equatable {
    var action: @MainActor () -> Void = {}

    @MainActor func callAsFunction() { action() }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

extension EnvironmentValues {
    @Entry var chatTextHighlight: ChatTextHighlight?
    /// Where the enclosing view sits in its message, built as `ChatFindIndex.leaves` builds it.
    @Entry var chatFindPath: [Int] = []
    /// A reply's source numbers by URL key; empty everywhere but a finished reply with sources.
    @Entry var chatCitations: [String: Int] = [:]
    /// Keeps the transcript where it is while something above its end opens.
    @Entry var chatStayHere = ChatStayHere()
}

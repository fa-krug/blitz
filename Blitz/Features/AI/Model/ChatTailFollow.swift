import Foundation

/// Whether a transcript keeps to its end as it grows; the reader's own scrolling always wins.
struct ChatTailFollow: Equatable, Sendable {
    struct Position: Equatable, Sendable {
        var offset: CGFloat
        /// The band between the bars, which the scroll view reports without its insets.
        var container: CGFloat
        var content: CGFloat
        var insetTop: CGFloat

        /// What is left below the band; negative while the end is pulled past its rest.
        var below: CGFloat { content - offset - insetTop - container }
    }

    private(set) var isFollowing = true
    private(set) var isNearEnd = true
    private(set) var isReaderScrolling = false

    /// Below this a step up outside a gesture is layout settling, not the reader.
    private static let deliberateStep: CGFloat = 2

    /// True once the reader left the end far enough to want a way back.
    var offersReturn: Bool { !isFollowing && !isNearEnd }

    /// Never while the reader scrolls: a jump under a moving finger is what felt like a bounce.
    var mayFollow: Bool { isFollowing && !isReaderScrolling }

    mutating func readerScrolls(_ scrolls: Bool) { isReaderScrolling = scrolls }

    mutating func returnToEnd() { isFollowing = true }

    /// The reader opened or found something above the end, so growth must not carry it away.
    mutating func stayHere() { isFollowing = false }

    /// Answers whether the end moved away from a transcript that should be brought back to it.
    mutating func moved(from old: Position, to new: Position, slack: CGFloat) -> Bool {
        isNearEnd = new.below <= slack
        let resized =
            new.content != old.content || new.container != old.container
            || new.insetTop != old.insetTop
        let up = old.offset - new.offset
        if new.below <= 0 {
            isFollowing = true
        } else if isReaderScrolling || !resized {
            // Following rests at the very end, so a step up is never its own doing.
            if up >= (isReaderScrolling ? .ulpOfOne : Self.deliberateStep) {
                // A fold closing under the reader pulls the offset up too.
                if new.content >= old.content { isFollowing = false }
            } else if up < 0, isNearEnd {
                isFollowing = true
            }
        }
        return resized && mayFollow && new.below > 0
    }
}

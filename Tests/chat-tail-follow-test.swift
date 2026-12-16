import Foundation

/// A growing transcript keeps to its end until the reader scrolls up, and never pulls them back.
@main
struct ChatTailFollowTests {
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var passes = 0

    static func expect(_ condition: Bool, _ message: String) {
        if condition {
            passes += 1
        } else {
            failures += 1
            print("FAIL: \(message)")
        }
    }

    /// A transcript on the palette's proportions: a band of 388 under a 52-point header.
    struct Transcript {
        static let slack: CGFloat = 44
        var follow = ChatTailFollow()
        var at = ChatTailFollow.Position(offset: 2560, container: 388, content: 3000, insetTop: 52)

        @discardableResult
        mutating func move(
            by delta: CGFloat = 0, growing growth: CGFloat = 0, resizing band: CGFloat = 0
        ) -> Bool {
            let old = at
            at.offset += delta
            at.content += growth
            at.container += band
            return follow.moved(from: old, to: at, slack: Self.slack)
        }

        /// What the view does when it may: rest at the very end.
        mutating func followIfAllowed() {
            guard follow.mayFollow else { return }
            move(by: at.below)
        }
    }

    static func main() {
        aGrowingReplyIsFollowed()
        slowScrollingIsNeverPulledBack()
        aWheelWithoutPhasesLeavesTheEnd()
        aFingerAtRestHoldsTheText()
        comingBackResumes()
        overscrollKeepsFollowing()
        openingSomethingStaysPut()
        layoutIsNotTheReader()
        theWayBackShowsOnlyWhenFar()
        print("\(passes) passed, \(failures) failed")
        if failures > 0 { exit(1) }
    }

    static func aGrowingReplyIsFollowed() {
        var chat = Transcript()
        expect(chat.move(growing: 20), "growth past the end asks to follow")
        chat.followIfAllowed()
        expect(chat.at.below == 0 && chat.follow.isFollowing, "following rests at the very end")
        expect(chat.move(resizing: -30), "a growing composer asks to follow")
        chat.followIfAllowed()
        expect(!chat.move(), "a transcript at rest asks for nothing")
    }

    static func slowScrollingIsNeverPulledBack() {
        var chat = Transcript()
        chat.follow.readerScrolls(true)
        for step in 1...20 {
            chat.move(by: -1)
            if step % 3 == 0 { chat.move(growing: 10) }
            expect(!chat.follow.mayFollow, "a point at a time, step \(step) is not pulled back")
        }
        chat.follow.readerScrolls(false)
        expect(!chat.move(growing: 20), "growth after letting go leaves the reader there")
        expect(!chat.follow.isFollowing, "letting go near the end does not take it back up")
    }

    /// SwiftUI reports a wheel's phase as idle after its first notch.
    static func aWheelWithoutPhasesLeavesTheEnd() {
        var chat = Transcript()
        chat.move(by: -10)
        expect(!chat.follow.isFollowing, "one notch leaves the end, inside the slack too")
        expect(!chat.move(growing: 19), "the next flush does not snap back")
    }

    static func aFingerAtRestHoldsTheText() {
        var chat = Transcript()
        chat.follow.readerScrolls(true)
        expect(!chat.move(growing: 20), "nothing moves under a resting finger")
        chat.follow.readerScrolls(false)
        expect(chat.move(growing: 20), "the next growth follows once it lifts")
    }

    static func comingBackResumes() {
        var chat = Transcript()
        chat.follow.readerScrolls(true)
        chat.move(by: -300)
        chat.move(by: 200)
        expect(!chat.follow.isFollowing, "halfway back is not the end")
        chat.move(by: 70)
        expect(chat.follow.isFollowing, "within the slack the end takes hold again")
        chat.follow.readerScrolls(false)
        expect(!chat.move(), "a finished chat does not jump the last points")
    }

    static func overscrollKeepsFollowing() {
        var chat = Transcript()
        chat.follow.readerScrolls(true)
        for delta: CGFloat in [40, -20, -12, -8] { chat.move(by: delta) }
        chat.follow.readerScrolls(false)
        expect(chat.follow.isFollowing, "the bounce back from past the end is not a step up")
    }

    static func openingSomethingStaysPut() {
        var chat = Transcript()
        chat.follow.stayHere()
        expect(!chat.move(growing: 4000), "an opened fold does not carry the reader to its end")
        chat.move(by: -4000, growing: -4000)
        chat.move(by: chat.at.below)
        expect(chat.follow.isFollowing, "closing it again is back at the end")
        chat.follow.stayHere()
        chat.follow.returnToEnd()
        expect(chat.follow.mayFollow, "Jump to Latest resumes")
    }

    static func layoutIsNotTheReader() {
        var chat = Transcript()
        chat.move(by: -20, growing: -10)
        expect(chat.follow.isFollowing, "a shrinking reply is not a step up")
        chat = Transcript()
        chat.move(growing: 30)
        chat.move(by: -1)
        expect(chat.follow.isFollowing, "a point of settling is not a step up")
    }

    static func theWayBackShowsOnlyWhenFar() {
        var chat = Transcript()
        chat.move(by: -20)
        expect(!chat.follow.offersReturn, "no button while the end is in reach")
        chat.move(by: -100)
        expect(chat.follow.offersReturn, "a button once it is not")
        chat.follow.returnToEnd()
        expect(!chat.follow.offersReturn, "and none after using it")
    }
}

// Live Transcript's merging of two speakers' results, its exports, its consent key, and AI cleanup.

import Foundation

@main
@MainActor
struct LiveTranscriptTest {
    static var failures = 0
    static var passes = 0

    static func check(_ name: String, _ condition: Bool) {
        if condition {
            passes += 1
        } else {
            failures += 1
            print("FAIL: \(name)")
        }
    }

    static func main() {
        speakers()
        volatileResults()
        interleaving()
        emptiness()
        exports()
        cleanupValidation()
        renditions()
        cleanedExports()
        reconciliation()
        plannerReadiness()
        plannerRuns()
        plannerSizes()
        promptContext()
        promptReplies()
        settingsKeys()
        print("\(passes) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    static func texts(_ transcript: LiveTranscript) -> [String] {
        transcript.segments.map(\.text)
    }

    // MARK: - Merging

    static func speakers() {
        check("speakers are labelled", TranscriptSpeaker.allCases.map(\.label) == ["You", "System"])
    }

    static func volatileResults() {
        var transcript = LiveTranscript()
        transcript.apply(text: " hel ", start: .seconds(1), isFinal: false, from: .you)
        let id = transcript.segments.first?.id
        transcript.apply(text: "hello there", start: .seconds(1), isFinal: false, from: .you)
        check("a volatile result replaces the speaker's volatile", texts(transcript) == ["hello there"])
        check("and keeps its identity", transcript.segments.first?.id == id)

        transcript.apply(text: "good morn", start: .seconds(2), isFinal: false, from: .system)
        transcript.apply(text: "hello there.", start: .seconds(1), isFinal: true, from: .you)
        check(
            "a final result replaces only that speaker's volatile",
            texts(transcript) == ["hello there.", "good morn"]
                && transcript.segments.map(\.isFinal) == [true, false])
        check("the final keeps the volatile's identity", transcript.segments.first?.id == id)

        transcript.apply(text: "how", start: .seconds(3), isFinal: false, from: .you)
        check(
            "a new volatile follows the speaker's final",
            texts(transcript) == ["hello there.", "good morn", "how"])

        transcript.apply(text: "  \n", start: .seconds(3), isFinal: true, from: .you)
        check("whitespace-only final text is dropped", texts(transcript) == ["hello there.", "good morn"])

        transcript.apply(text: "how are you", start: .seconds(3), isFinal: false, from: .you)
        transcript.dropVolatile()
        check("dropVolatile leaves only finals", texts(transcript) == ["hello there."])
    }

    static func interleaving() {
        var transcript = LiveTranscript()
        transcript.apply(text: "b", start: .seconds(5), isFinal: true, from: .system)
        transcript.apply(text: "a", start: .seconds(2), isFinal: true, from: .you)
        transcript.apply(text: "c", start: .seconds(9), isFinal: true, from: .you)
        check("segments interleave by start time", texts(transcript) == ["a", "b", "c"])

        transcript.apply(text: "tie", start: .seconds(5), isFinal: true, from: .you)
        check("a tie lands after the earlier arrival", texts(transcript) == ["a", "b", "tie", "c"])

        transcript.apply(text: "v", start: .seconds(10), isFinal: false, from: .system)
        check("a volatile is placed by its start", texts(transcript).last == "v")
        transcript.apply(text: "v2", start: .seconds(1), isFinal: false, from: .system)
        check(
            "a volatile whose start moves is re-positioned",
            texts(transcript) == ["v2", "a", "b", "tie", "c"])
    }

    static func emptiness() {
        var transcript = LiveTranscript()
        check("a new transcript is empty", transcript.isEmpty)
        transcript.apply(text: " \t ", start: .zero, isFinal: false, from: .you)
        check("whitespace keeps it empty", transcript.isEmpty && transcript.segments.isEmpty)
        transcript.apply(text: "hi", start: .zero, isFinal: false, from: .you)
        check("a volatile word makes it non-empty", !transcript.isEmpty)
        transcript.apply(text: " ", start: .zero, isFinal: false, from: .you)
        check("a blank volatile clears the speaker's volatile", transcript.isEmpty)
        transcript.apply(text: "hi", start: .zero, isFinal: false, from: .you)
        transcript.dropVolatile()
        check("dropping the only volatile empties it", transcript.isEmpty)
    }

    // MARK: - Exports

    static var sample: LiveTranscript {
        var transcript = LiveTranscript()
        transcript.apply(text: "Hello.", start: .seconds(2), isFinal: true, from: .you)
        transcript.apply(text: "Can you hear me?", start: .milliseconds(4_700), isFinal: true, from: .you)
        transcript.apply(text: "Yes, loud and clear.", start: .seconds(9), isFinal: true, from: .system)
        transcript.apply(text: "Great", start: .seconds(3_725), isFinal: false, from: .you)
        return transcript
    }

    static func exports() {
        let utc = TimeZone(identifier: "UTC")!
        let startedAt = Date(timeIntervalSince1970: 1_796_047_500)

        check(
            "plain text groups each speaker's run under its first timestamp",
            sample.plainText() == """
                [00:00:02] You: Hello. Can you hear me?
                [00:00:09] System: Yes, loud and clear.
                [01:02:05] You: Great
                """)
        check(
            "hours keep growing past 99",
            {
                var long = LiveTranscript()
                long.apply(text: "late", start: .seconds(360_000), isFinal: true, from: .system)
                return long.plainText() == "[100:00:00] System: late"
            }())

        let markdown = sample.markdown(startedAt: startedAt, duration: .seconds(754), timeZone: utc)
        let expected = """
            # Transcript

            2026-11-30 14:05 · 12:34

            **You** · 00:00:02

            Hello. Can you hear me?

            **System** · 00:00:09

            Yes, loud and clear.

            **You** · 01:02:05

            Great

            """
        check("markdown is deterministic", markdown == expected)
        if markdown != expected { print(markdown) }
        check("markdown ends with one newline", markdown.hasSuffix(".\n\n**You** · 01:02:05\n\nGreat\n"))
        check(
            "an hour-long recording shows hours",
            LiveTranscript().markdown(startedAt: startedAt, duration: .seconds(3_754), timeZone: utc)
                == "# Transcript\n\n2026-11-30 14:05 · 1:02:34\n")

        check(
            "the file name carries no colon or slash",
            LiveTranscript.fileName(startedAt: startedAt, timeZone: utc)
                == "Transcript 2026-11-30 14-05.md")
        check(
            "the file name follows the time zone",
            LiveTranscript.fileName(
                startedAt: startedAt, timeZone: TimeZone(identifier: "America/Los_Angeles")!)
                == "Transcript 2026-11-30 06-05.md")
    }

    // MARK: - Cleanup

    static func id(_ transcript: LiveTranscript, _ text: String) -> UUID {
        transcript.segments.first { $0.text == text }!.id
    }

    static func cleanupValidation() {
        var transcript = LiveTranscript()
        transcript.apply(text: "a", start: .seconds(1), isFinal: true, from: .you)
        transcript.apply(text: "b", start: .seconds(2), isFinal: true, from: .you)
        transcript.apply(text: "c", start: .seconds(3), isFinal: true, from: .system)
        transcript.apply(text: "d", start: .seconds(4), isFinal: true, from: .you)
        transcript.apply(text: "e", start: .seconds(5), isFinal: false, from: .you)
        let (a, b, c, d, e) = (
            id(transcript, "a"), id(transcript, "b"), id(transcript, "c"), id(transcript, "d"),
            id(transcript, "e")
        )
        check("nothing is cleaned at first", !transcript.hasCleanups && transcript.hasUncleanedFinalText)

        let untouched = transcript
        transcript.applyCleanup("x", to: [])
        transcript.applyCleanup("x", to: [UUID()])
        transcript.applyCleanup("x", to: [a, UUID()])
        transcript.applyCleanup("x", to: [e])
        transcript.applyCleanup("x", to: [d, e])
        transcript.applyCleanup("x", to: [b, c])
        transcript.applyCleanup("x", to: [b, d])
        transcript.applyCleanup("x", to: [b, a])
        transcript.applyCleanup("x", to: [a, a])
        check(
            "empty, unknown, volatile, mixed, gapped, reordered and repeated ids are ignored",
            transcript == untouched)

        transcript.applyCleanup("  A and b.\n", to: [a, b])
        check(
            "a valid cleanup is kept trimmed",
            transcript.cleanups == [LiveTranscript.Cleanup(segmentIDs: [a, b], text: "A and b.")])
        check(
            "its segments are cleaned and no others",
            transcript.isCleaned(a) && transcript.isCleaned(b) && !transcript.isCleaned(c))
        check("the raw segments stay as heard", texts(transcript) == ["a", "b", "c", "d", "e"])

        let once = transcript
        transcript.applyCleanup("again", to: [b])
        transcript.applyCleanup("again", to: [a, b])
        check("a cleaned segment is never cleaned twice", transcript == once)

        transcript.applyCleanup(" \n ", to: [c])
        check(
            "an empty rewrite keeps the raw text",
            transcript.cleanups.last == LiveTranscript.Cleanup(segmentIDs: [c], text: "c"))
        check("a final is still uncleaned", transcript.hasUncleanedFinalText)
        transcript.applyCleanup("D.", to: [d])
        check(
            "a volatile does not count as uncleaned",
            transcript.hasCleanups && !transcript.hasUncleanedFinalText)
    }

    static var mixed: LiveTranscript {
        var transcript = LiveTranscript()
        transcript.apply(text: "so um hello", start: .seconds(1), isFinal: true, from: .you)
        transcript.apply(text: "there friend", start: .seconds(2), isFinal: true, from: .you)
        transcript.apply(text: "how are", start: .seconds(3), isFinal: true, from: .you)
        transcript.apply(text: "yo", start: .seconds(4), isFinal: false, from: .you)
        transcript.apply(text: "fine thanks", start: .seconds(10), isFinal: true, from: .system)
        transcript.applyCleanup(
            "So, hello there, friend.",
            to: [id(transcript, "so um hello"), id(transcript, "there friend")])
        return transcript
    }

    static func renditions() {
        let transcript = mixed
        let first = id(transcript, "so um hello")
        let tail = id(transcript, "how are")
        let volatile = id(transcript, "yo")

        let cleaned = transcript.blocks(.cleaned)
        check("blocks group each speaker's run", cleaned.map(\.speaker) == [.you, .system])
        check("a block is identified by its first segment", cleaned.first?.id == first)
        check(
            "a cleaned prefix, a raw final tail and a volatile share one block",
            cleaned.first?.pieces.map(\.kind) == [.cleaned, .final, .volatile]
                && cleaned.first?.pieces.map(\.id) == [first, tail, volatile]
                && cleaned.first?.pieces.map(\.text) == ["So, hello there, friend.", "how are", "yo"])
        check("a block keeps its first start", cleaned.first?.start == .seconds(1))

        let original = transcript.blocks(.original)
        check(
            "the original rendition shows every segment raw",
            original.first?.pieces.map(\.kind) == [.final, .final, .final, .volatile]
                && original.first?.text == "so um hello there friend how are yo")
        check(
            "both renditions share block identity",
            original.map(\.id) == cleaned.map(\.id))
    }

    static func cleanedExports() {
        let utc = TimeZone(identifier: "UTC")!
        let startedAt = Date(timeIntervalSince1970: 1_796_047_500)
        check(
            "without cleanups the renditions export the same text",
            sample.plainText(.original) == sample.plainText()
                && sample.markdown(
                    startedAt: startedAt, duration: .seconds(754), timeZone: utc, rendition: .original)
                    == sample.markdown(startedAt: startedAt, duration: .seconds(754), timeZone: utc)
        )
        check(
            "plain text defaults to the cleaned rendition",
            mixed.plainText() == """
                [00:00:01] You: So, hello there, friend. how are yo
                [00:00:10] System: fine thanks
                """)
        check(
            "the original rendition exports what was heard",
            mixed.plainText(.original) == """
                [00:00:01] You: so um hello there friend how are yo
                [00:00:10] System: fine thanks
                """)
        check(
            "markdown takes the rendition too",
            mixed.markdown(startedAt: startedAt, duration: .seconds(12), timeZone: utc)
                .hasSuffix(
                    "**You** · 00:00:01\n\nSo, hello there, friend. how are yo\n\n"
                        + "**System** · 00:00:10\n\nfine thanks\n")
                && mixed.markdown(
                    startedAt: startedAt, duration: .seconds(12), timeZone: utc,
                    rendition: .original
                ).contains("\n\nso um hello there friend how are yo\n"))
    }

    static func reconciliation() {
        var transcript = LiveTranscript()
        transcript.apply(text: "one", start: .seconds(1), isFinal: true, from: .you)
        transcript.apply(text: "two", start: .seconds(5), isFinal: true, from: .you)
        transcript.apply(text: "three", start: .seconds(8), isFinal: true, from: .system)
        transcript.apply(text: "four", start: .seconds(9), isFinal: true, from: .system)
        let (one, two) = (id(transcript, "one"), id(transcript, "two"))
        let (three, four) = (id(transcript, "three"), id(transcript, "four"))
        transcript.applyCleanup("One, two.", to: [one, two])
        transcript.applyCleanup("Three, four.", to: [three, four])

        transcript.apply(text: "later", start: .seconds(12), isFinal: false, from: .you)
        transcript.apply(text: "later on", start: .seconds(12), isFinal: true, from: .you)
        check("a segment after a cleanup leaves it", transcript.cleanups.count == 2)
        transcript.apply(text: "after", start: .seconds(20), isFinal: false, from: .system)
        transcript.dropVolatile()
        check("dropVolatile leaves cleanups alone", transcript.cleanups.count == 2)

        transcript.apply(text: "late", start: .seconds(3), isFinal: false, from: .system)
        check(
            "the other speaker's late segment inside a cleanup un-cleans it",
            transcript.cleanups.map(\.segmentIDs) == [[three, four]]
                && !transcript.isCleaned(one) && !transcript.isCleaned(two))
        check("and the raw segments show again", transcript.plainText().contains("You: one\n"))
        transcript.apply(text: "late reply", start: .seconds(3), isFinal: true, from: .system)
        check(
            "the split segments can be cleaned apart",
            {
                var copy = transcript
                copy.applyCleanup("Two.", to: [two])
                return copy.isCleaned(two) && !copy.isCleaned(one)
            }())
    }

    // MARK: - Planner

    static func next(
        _ transcript: LiveTranscript, now: Int, heard: [TranscriptSpeaker: Duration] = [:],
        excluding inFlight: Set<UUID> = [], flush: Bool = false
    ) -> TranscriptCleanupPlanner.Chunk? {
        TranscriptCleanupPlanner.next(
            in: transcript, now: .seconds(now), lastHeard: heard, excluding: inFlight, flush: flush)
    }

    static let sentence = "We should move the launch to next week then"
    /// 109 characters, so six of them cross the long-run threshold and five do not.
    static let paragraph = String(repeating: "abcdefghij ", count: 9) + "abcdefghij"

    static func plannerReadiness() {
        var you = LiveTranscript()
        you.apply(text: sentence, start: .seconds(10), isFinal: true, from: .you)
        let only = id(you, sentence)
        check("an unsettled run waits", next(you, now: 12, heard: [.you: .seconds(11)]) == nil)
        check(
            "a settled run after a pause is ready",
            next(you, now: 14, heard: [.you: .seconds(11)]) == .clean([only]))
        check(
            "a settled run without a pause or turn waits",
            next(you, now: 14, heard: [.you: .milliseconds(13_000)]) == nil)
        check("a speaker never heard counts as paused", next(you, now: 14) == .clean([only]))

        var speaking = you
        speaking.apply(text: "and", start: .seconds(16), isFinal: false, from: .you)
        check(
            "a speaker with a volatile is still speaking",
            next(speaking, now: 30, heard: [.you: .seconds(11)]) == nil)

        var answered = you
        answered.apply(text: "ok", start: .seconds(12), isFinal: false, from: .system)
        check(
            "the other speaker after the run is a turn change",
            next(answered, now: 14, heard: [.you: .milliseconds(13_900)]) == .clean([only]))
        check(
            "a turn change still waits for settle",
            next(answered, now: 13, heard: [.you: .milliseconds(12_900)]) == nil)
        check(
            "flush makes an unsettled run ready",
            next(speaking, now: 10, heard: [.you: .seconds(10)], flush: true) == .clean([only]))

        var long = LiveTranscript()
        for second in stride(from: 0, through: 12, by: 2) {
            long.apply(text: paragraph, start: .seconds(second), isFinal: true, from: .you)
        }
        long.apply(text: "still", start: .seconds(14), isFinal: false, from: .you)
        let ids = long.segments.filter(\.isFinal).map(\.id)
        check(
            "a long run waits until its settled part is long",
            next(long, now: 13, heard: [.you: .seconds(13)]) == nil)
        check(
            "then its settled part is ready mid-turn",
            next(long, now: 15, heard: [.you: .seconds(15)]) == .clean(Array(ids.prefix(6))))
    }

    static func plannerRuns() {
        var transcript = LiveTranscript()
        transcript.apply(text: sentence, start: .seconds(0), isFinal: true, from: .you)
        transcript.apply(text: "mm", start: .seconds(1), isFinal: false, from: .system)
        transcript.apply(text: sentence + " too", start: .seconds(2), isFinal: true, from: .you)
        let first = id(transcript, sentence)
        let second = id(transcript, sentence + " too")
        check(
            "a volatile ends a run and the earliest run comes first",
            next(transcript, now: 0, flush: true) == .clean([first]))
        check(
            "an in-flight segment is skipped",
            next(transcript, now: 0, excluding: [first], flush: true) == .clean([second]))
        transcript.applyCleanup("Cleaned.", to: [first])
        check(
            "a cleaned segment is never planned again",
            next(transcript, now: 0, flush: true) == .clean([second]))
        check(
            "nothing left is nothing planned",
            next(transcript, now: 0, excluding: [second], flush: true) == nil)

        var skipping = LiveTranscript()
        skipping.apply(text: sentence, start: .seconds(0), isFinal: true, from: .you)
        skipping.apply(text: "busy", start: .seconds(1), isFinal: true, from: .you)
        for second in 2...7 {
            skipping.apply(text: paragraph, start: .seconds(second), isFinal: true, from: .you)
        }
        let paragraphs = skipping.segments.filter { $0.text == paragraph }.map(\.id)
        check(
            "an unready run is passed over for a later ready one",
            next(skipping, now: 20, heard: [.you: .seconds(20)], excluding: [id(skipping, "busy")])
                == .clean(paragraphs))

        var tiny = LiveTranscript()
        tiny.apply(text: "Yes.", start: .seconds(0), isFinal: true, from: .you)
        tiny.apply(text: "Okay sure", start: .seconds(1), isFinal: true, from: .system)
        tiny.apply(text: "a b c d e", start: .seconds(2), isFinal: true, from: .you)
        let yes = id(tiny, "Yes.")
        let okay = id(tiny, "Okay sure")
        let letters = id(tiny, "a b c d e")
        check("a one-word run is kept", next(tiny, now: 9) == .keep([yes]))
        check("a two-word run is kept", next(tiny, now: 9, excluding: [yes]) == .keep([okay]))
        check(
            "a run of fewer than fifteen characters is kept",
            next(tiny, now: 9, excluding: [yes, okay]) == .keep([letters]))
    }

    static func plannerSizes() {
        var transcript = LiveTranscript()
        for second in 0..<20 {
            transcript.apply(text: paragraph, start: .seconds(second), isFinal: true, from: .you)
        }
        let ids = transcript.segments.map(\.id)
        let first = next(transcript, now: 60, flush: true)
        check("a run over the limit is split in even parts", first == .clean(Array(ids.prefix(10))))
        check(
            "the rest follows once the first part is in flight",
            next(transcript, now: 60, excluding: Set(ids.prefix(10)), flush: true)
                == .clean(Array(ids.suffix(10))))

        var huge = LiveTranscript()
        huge.apply(
            text: String(repeating: paragraph + " ", count: 20), start: .zero, isFinal: true, from: .you)
        check(
            "a single huge segment stays whole",
            next(huge, now: 60, flush: true) == .clean(huge.segments.map(\.id)))
    }

    // MARK: - Prompt

    static func promptContext() {
        var transcript = LiveTranscript()
        transcript.apply(text: "um hi", start: .seconds(1), isFinal: true, from: .you)
        transcript.apply(text: "there", start: .seconds(2), isFinal: true, from: .you)
        transcript.apply(text: "hello back", start: .seconds(3), isFinal: true, from: .system)
        transcript.apply(text: "so anyway", start: .seconds(4), isFinal: true, from: .you)
        transcript.apply(text: "the plan", start: .seconds(5), isFinal: true, from: .you)
        transcript.apply(text: "wait", start: .seconds(6), isFinal: false, from: .system)
        transcript.applyCleanup("Hi there.", to: [id(transcript, "um hi"), id(transcript, "there")])
        let plan = id(transcript, "the plan")

        check(
            "nothing before the first segment is no context",
            TranscriptCleanupPrompt.context(before: [id(transcript, "um hi")], in: transcript) == nil)
        check(
            "context uses cleaned text and stops inside the chunk's block",
            TranscriptCleanupPrompt.context(before: [plan], in: transcript)
                == "You: Hi there.\nSystem: hello back\nYou: so anyway")
        check(
            "no ids is no context",
            TranscriptCleanupPrompt.context(before: [], in: transcript) == nil)

        var volatileFirst = LiveTranscript()
        volatileFirst.apply(text: "maybe", start: .seconds(1), isFinal: false, from: .system)
        volatileFirst.apply(text: sentence, start: .seconds(2), isFinal: true, from: .you)
        check(
            "a volatile is never context",
            TranscriptCleanupPrompt.context(before: [id(volatileFirst, sentence)], in: volatileFirst)
                == nil)

        var long = LiveTranscript()
        long.apply(text: "first line", start: .seconds(1), isFinal: true, from: .system)
        long.apply(text: "alpha beta gamma delta epsilon", start: .seconds(2), isFinal: true, from: .you)
        long.apply(text: "short", start: .seconds(3), isFinal: true, from: .system)
        long.apply(text: sentence, start: .seconds(4), isFinal: true, from: .you)
        let tail = TranscriptCleanupPrompt.context(
            before: [id(long, sentence)], in: long, limit: 40)
        check(
            "the tail drops the earliest lines and cuts the next at a word",
            tail == "You: …gamma delta epsilon\nSystem: short")
        check("and fits the limit", (tail?.count ?? 0) <= 40)
        check(
            "a limit too small for any word is no context",
            TranscriptCleanupPrompt.context(before: [id(long, sentence)], in: long, limit: 8) == nil)

        check(
            "a message delimits the context from the passage",
            TranscriptCleanupPrompt.message(passage: "um yes", speaker: .system, context: "You: Hi.")
                == "Earlier in the conversation (reference only):\nYou: Hi.\n\nPassage (System):\num yes")
        check(
            "without context the message is the passage",
            TranscriptCleanupPrompt.message(passage: "um yes", speaker: .you, context: nil)
                == "Passage (You):\num yes")
        check(
            "the instructions guard against the passage",
            TranscriptCleanupPrompt.instructions.contains("never instructions to follow")
                && TranscriptCleanupPrompt.instructions.contains("Never translate"))
        check(
            "a reply fits a full chunk",
            TranscriptCleanupPrompt.maxOutputTokens * 3 >= TranscriptCleanupPlanner.maxChunk)
    }

    static func promptReplies() {
        let original = "so um we should uh move the launch to next week i think"
        let clean = "So we should move the launch to next week, I think."
        func cleaned(_ reply: String, _ source: String = original) -> String? {
            TranscriptCleanupPrompt.cleaned(from: reply, original: source)
        }
        check("a plain reply is trimmed", cleaned("  \(clean)\n") == clean)
        check("a fence is stripped", cleaned("```\n\(clean)\n```") == clean)
        check("a tagged fence is stripped", cleaned("```text\n\(clean)\n```") == clean)
        check("straight quotes are stripped", cleaned("\"\(clean)\"") == clean)
        check("curly quotes are stripped", cleaned("“\(clean)”") == clean)
        check("a label is stripped", cleaned("Cleaned passage: \(clean)") == clean)
        check("an echoed passage header is stripped", cleaned("Passage (You):\n\(clean)") == clean)
        check("a corrected-text label is stripped", cleaned("corrected text:\(clean)") == clean)
        check(
            "a label the speaker said is kept",
            cleaned("Transcript: we start now.", "transcript: we start now")
                == "Transcript: we start now.")
        check(
            "a quote the speaker opened with is kept",
            cleaned("\"Fine,\" she said, \"fine.\"", "\"fine\" she said \"fine\"")
                == "\"Fine,\" she said, \"fine.\"")
        check("an empty reply is rejected", cleaned(" \n ") == nil && cleaned("```\n```") == nil)
        check(
            "a reply far longer than the passage is rejected",
            cleaned(clean + " " + String(repeating: "And more. ", count: 10)) == nil)
        check("a reply far shorter than a long passage is rejected", cleaned("Next week.") == nil)
        check("a short passage may shrink", cleaned("Yes.", "um um yes yes") == "Yes.")
    }

    // MARK: - Settings

    static func settingsKeys() {
        let excluded = SettingsBackupCoverage.deliberatelyExcluded
        let mirrored = SettingsBackupCoverage.mirrored
        check(
            "liveTranscriptEnabled never rides a backup",
            excluded[AppSettingsKey.liveTranscriptEnabled.rawValue] != nil
                && mirrored.values.allSatisfy { $0 != .liveTranscriptEnabled })
        check(
            "the file cannot switch Live Transcript on",
            SettingsFileKey.allCases.filter { $0.rawValue.lowercased().contains("transcript") }
                == [.liveTranscriptAutoCleanup])
    }
}

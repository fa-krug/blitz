// Live Transcript's merging of two speakers' results, its exports, and its consent key.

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
            SettingsFileKey.allCases.allSatisfy { !$0.rawValue.lowercased().contains("transcript") })
    }
}

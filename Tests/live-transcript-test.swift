// Live Transcript's merging, echoes, participants, exports, consent key, AI cleanup and chunking.

import Accelerate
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
        participants()
        speakerCorrections()
        cleanupTurns()
        echoes()
        exports()
        cleanupValidation()
        renditions()
        cleanedExports()
        reconciliation()
        plannerReadiness()
        plannerStretches()
        promptContext()
        promptReplies()
        promptParticipantLabels()
        promptVocabulary()
        timelineSpeakers()
        timelineParts()
        voiceWindows()
        clustering()
        voiceFeatures()
        echoCancelling()
        chunkSilence()
        chunkCuts()
        chunkPreviews()
        chunkEvents()
        recordingAlignment()
        headphoneRoutes()
        microphoneDelivery()
        voiceTracking()
        voiceRecognition()
        participantNaming()
        meetingRosters()
        automaticNames()
        promptNames()
        settingsKeys()
        print("\(passes) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    static func texts(_ transcript: LiveTranscript) -> [String] {
        transcript.segments.map(\.text)
    }

    // MARK: - Merging

    static func speakers() {
        let transcript = LiveTranscript()
        check(
            "speakers are labelled",
            [TranscriptSpeaker.you, .system, .participant(4)].map(transcript.label(of:))
                == ["You", "System", "Speaker 1"])
        check(
            "speakers know their source",
            TranscriptSpeaker.you.source == .microphone && TranscriptSpeaker.system.source == .system
                && TranscriptSpeaker.participant(0).source == .system)
    }

    static func speakerCorrections() {
        var transcript = LiveTranscript()
        transcript.apply(text: "Shall we start?", start: .seconds(1), isFinal: true, from: .participant(0))
        transcript.apply(text: "Yes, go ahead.", start: .seconds(3), isFinal: true, from: .you)
        transcript.apply(text: "Fine by me.", start: .seconds(5), isFinal: true, from: .participant(1))
        transcript.apply(text: "Agenda first.", start: .seconds(7), isFinal: true, from: .participant(0))

        transcript.rename(.participant(0), to: "  Martin ")
        check(
            "a rename names the speaker everywhere, exports included",
            transcript.blocks(.original).map(\.label) == ["Martin", "You", "Speaker 2", "Martin"]
                && transcript.plainText(.original).hasPrefix("[00:00:01] Martin: Shall we start?"))
        transcript.rename(.participant(0), to: "")
        check("an empty name gives the default back", transcript.label(of: .participant(0)) == "Speaker 1")

        transcript.rename(.participant(1), to: "speaker 1")
        check(
            "a name another speaker has merges the two",
            transcript.segments.filter { $0.source == .system }.allSatisfy { $0.speaker == .participant(0) })
        transcript.apply(text: "One more thing.", start: .seconds(9), isFinal: true, from: .participant(1))
        check(
            "and the merged voice's later lines follow", transcript.segments.last?.speaker == .participant(0))

        let youBlock = transcript.blocks(.original)[1].id
        transcript.rename(block: youBlock, to: "Laurens")
        check(
            "a new name for one block is someone new",
            transcript.label(of: transcript.segments[1].speaker) == "Laurens"
                && transcript.segments[1].source == .microphone)
        transcript.rename(block: youBlock, to: "SPEAKER 1")
        check(
            "an existing name for one block hands it to them",
            transcript.segments[1].speaker == .participant(0))

        var cleaned = LiveTranscript()
        cleaned.apply(text: "first part", start: .seconds(1), isFinal: true, from: .participant(0))
        cleaned.apply(text: "second part", start: .seconds(2), isFinal: true, from: .participant(0))
        cleaned.applyCleanup("First part, second part.", to: cleaned.segments.map(\.id))
        cleaned.move(block: cleaned.segments[1].id, to: .participant(1))
        check(
            "moving a line out of a cleaned run un-cleans it",
            !cleaned.hasCleanups && cleaned.hasUncleanedFinalText)

        var removing = LiveTranscript()
        removing.apply(text: "Hello all.", start: .seconds(1), isFinal: true, from: .participant(0))
        removing.apply(text: "Mm-hmm.", start: .seconds(2), isFinal: true, from: .system)
        removing.apply(text: "Let us begin.", start: .seconds(3), isFinal: true, from: .participant(1))
        var alone = LiveTranscript()
        alone.apply(text: "Just me.", start: .seconds(1), isFinal: true, from: .you)
        check("removing the only speaker is refused", !alone.remove(.you))
        removing.applyCleanup("Mm-hmm.", to: [removing.segments[1].id])
        removing.remove(.system)
        check("a guess is cleaned again in its new turn", !removing.isCleaned(removing.segments[1].id))
        check(
            "a removed speaker's lines go to the neighbour before them, as guesses",
            removing.segments[1].speaker == .participant(0)
                && removing.guessedIDs == [removing.segments[1].id]
                && !removing.speakers.contains(.system))
        removing.apply(text: "Right.", start: .seconds(4), isFinal: true, from: .system)
        check(
            "and their later lines are guessed as they arrive",
            removing.segments.last?.speaker == .participant(1) && removing.guessedIDs.count == 2)
        removing.move(block: removing.segments[3].id, to: .participant(0))
        check("the user's own choice is no guess", removing.guessedIDs.count == 1)
    }

    static func cleanupTurns() {
        var transcript = LiveTranscript()
        transcript.apply(
            text: "einen gewissen Rahmen", start: .seconds(1), isFinal: true, from: .participant(0))
        transcript.apply(text: "Uh", start: .seconds(2), isFinal: true, from: .you)
        transcript.apply(
            text: "kann. wenn ihr was deployen wollt", start: .seconds(3), isFinal: true,
            from: .participant(0))
        transcript.apply(text: "ja genau", start: .seconds(5), isFinal: true, from: .participant(1))
        transcript.apply(
            text: "aber sehen wir nochmal eine frage", start: .seconds(6), isFinal: true,
            from: .participant(2))
        let ids = transcript.segments.map(\.id)
        let texts = Dictionary(uniqueKeysWithValues: transcript.segments.map { ($0.id, $0.text) })
        guard let request = TranscriptCleanupPrompt.request(for: ids, in: transcript, context: 600)
        else {
            check("a request is built", false)
            return
        }
        check(
            "the request lists the speakers and numbers every line",
            request.message.hasPrefix("Speakers: Speaker 1, You, Speaker 2, Speaker 3\n\nLines:\n")
                && request.message.contains("\n2 You: Uh\n") && request.lines == ids)

        let reply = """
            Speaker 3 = Speaker 2
            [1-3] **Speaker 1**: Einen gewissen Rahmen kann,
            wenn ihr was deployen wollt.
            [4] Speaker 2: Ja, genau.
            [5] Speaker 3 (guess): Aber sehen wir nochmal eine Frage?
            """
        let result = TranscriptCleanupPrompt.result(from: reply, for: request, texts: texts)
        check(
            "a reply's turns join lines across labels, over lines of their own",
            result.turns.map(\.ids) == [Array(ids[0...2]), [ids[3]], [ids[4]]]
                && result.turns.map(\.speaker) == [.participant(0), .participant(1), .participant(2)]
                && result.turns[0].text == "Einen gewissen Rahmen kann,\nwenn ihr was deployen wollt.")
        check(
            "a merge before the turns names two labels one person",
            result.merges == [.init(speaker: .participant(2), into: .participant(1))])

        for turn in result.turns {
            check("each turn applies", transcript.applyTurn(turn.ids, speaker: turn.speaker, text: turn.text))
        }
        for merge in result.merges { transcript.mergeSpeakers(merge.speaker, into: merge.into) }
        check(
            "the echo joins the turn it interrupted and the two labels are one",
            transcript.blocks(.cleaned).map(\.label) == ["Speaker 1", "Speaker 2"]
                && !transcript.hasUncleanedFinalText)
        transcript.apply(text: "noch was", start: .seconds(9), isFinal: true, from: .participant(2))
        check("the merged voice's later lines follow", transcript.segments.last?.speaker == .participant(1))

        let lost = TranscriptCleanupPrompt.result(
            from: """
                [1] Speaker 1: Einen gewissen Rahmen.
                Speaker 3 = Speaker 2
                [1] Speaker 1: Again.
                [2] Nobody: Uh.
                [3-9] Speaker 1: Out of range.
                [4] none
                """, for: request, texts: texts)
        check(
            "repeated, unknown and out-of-range turns are dropped, and a late merge is text",
            lost.turns.map(\.ids) == [[ids[0]]] && lost.dismissed == [[ids[3]]] && lost.merges.isEmpty)
        check(
            "a fenced reply is read",
            TranscriptCleanupPrompt.result(
                from: "```\n[2] none\n```", for: request, texts: texts
            ).dismissed == [[ids[1]]])

        var rules = LiveTranscript()
        rules.apply(text: "Hello there everyone", start: .seconds(1), isFinal: true, from: .participant(0))
        rules.apply(text: "Yeah", start: .seconds(2), isFinal: true, from: .you)
        rules.apply(text: "this is a longer line said here", start: .seconds(3), isFinal: true, from: .you)
        let line = rules.segments.map(\.id)
        check(
            "the other side is never made into the microphone",
            !rules.applyTurn([line[0]], speaker: .you, text: "Hello there everyone."))
        check(
            "a turn's lines must follow one another",
            !rules.applyTurn([line[0], line[2]], speaker: .participant(0), text: "Hello."))
        check("a line with content is never dismissed", !rules.dismiss([line[2]]))
        check("a short one is", rules.dismiss([line[1]]) && !rules.plainText(.cleaned).contains("Yeah"))
        rules.move(block: line[2], to: .participant(0))
        check(
            "a line the user placed keeps its speaker",
            !rules.applyTurn([line[2]], speaker: .you, text: "This is a longer line said here."))
        rules.keepRaw([line[0], line[2]])
        check(
            "lines left unanswered twice keep their raw text, a dismissed line between them apart",
            !rules.hasUncleanedFinalText && rules.cleanups.count == 2)

        var named = LiveTranscript()
        named.apply(text: "One.", start: .seconds(1), isFinal: true, from: .participant(0))
        named.apply(text: "Two.", start: .seconds(2), isFinal: true, from: .participant(1))
        named.apply(text: "Three.", start: .seconds(3), isFinal: true, from: .you)
        named.rename(.participant(1), to: "Martin")
        check("You is never merged", !named.mergeSpeakers(.you, into: .participant(0)))
        named.mergeSpeakers(.participant(1), into: .participant(0))
        check(
            "a name the user gave survives a merge",
            named.blocks(.original).map(\.label) == ["Martin", "You"])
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
            "the recording shares the transcript's name",
            LiveTranscript.fileName(startedAt: startedAt, extension: "m4a", timeZone: utc)
                == "Transcript 2026-11-30 14-05.m4a")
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

    // MARK: - Participants

    static func participants() {
        var transcript = LiveTranscript()
        transcript.apply(text: "so the", start: .seconds(1), isFinal: false, from: .participant(3))
        let id = transcript.segments.first?.id
        transcript.apply(
            [
                .init(speaker: .participant(3), start: .seconds(1), text: "So the plan is"),
                .init(speaker: .participant(1), start: .seconds(3), text: " sounds good")
            ],
            isFinal: true, from: .system)
        check(
            "a diarized final splits into its speakers",
            texts(transcript) == ["So the plan is", "sounds good"]
                && transcript.segments.map(\.speaker) == [.participant(3), .participant(1)])
        check("its first part keeps the volatile's identity", transcript.segments.first?.id == id)
        check(
            "participants number in the order they first speak",
            transcript.blocks(.original).map(\.label) == ["Speaker 1", "Speaker 2"]
                && transcript.blocks(.original).map(\.participantNumber) == [1, 2])

        transcript.apply(text: "me too", start: .seconds(5), isFinal: false, from: .participant(1))
        check(
            "a system volatile replaces only the system source's volatile",
            texts(transcript) == ["So the plan is", "sounds good", "me too"])
        transcript.apply(text: "right", start: .seconds(6), isFinal: false, from: .you)
        check("and the microphone's volatile is its own", transcript.segments.count == 4)

        transcript.relabel(participant: 1, as: 3)
        check(
            "a merge relabels the younger voice as the older one",
            transcript.segments.prefix(3).allSatisfy { $0.speaker == .participant(3) })
        check(
            "and joins their blocks",
            transcript.blocks(.original).map(\.label) == ["Speaker 1", "You"])
        check(
            "the plain text names participants",
            transcript.plainText(.original).hasPrefix("[00:00:01] Speaker 1: So the plan is"))

        var blank = LiveTranscript()
        blank.apply(
            [.init(speaker: .participant(0), start: .zero, text: "  ")], isFinal: true, from: .system)
        check("a blank part is dropped", blank.isEmpty)
    }

    static func echoes() {
        let played = "we should move the launch to next week then"
        var later = LiveTranscript()
        later.apply(text: played, start: .seconds(10), isFinal: true, from: .participant(0))
        later.apply(
            text: "should move the launch to next week", start: .seconds(11), isFinal: true, from: .you)
        check("an overheard line after the played one is dropped", texts(later) == [played])

        var earlier = LiveTranscript()
        earlier.apply(
            text: "should move the lunch to next week", start: .seconds(11), isFinal: true, from: .you)
        earlier.apply(text: played, start: .seconds(10), isFinal: true, from: .system)
        check("one the played line arrives after is dropped too", texts(earlier) == [played])

        var reply = LiveTranscript()
        reply.apply(text: "can you hear me now", start: .seconds(1), isFinal: true, from: .participant(0))
        reply.apply(text: "yes I can hear you fine", start: .seconds(3), isFinal: true, from: .you)
        check("a reply reusing the question's words stays", reply.segments.count == 2)

        var far = LiveTranscript()
        far.apply(text: played, start: .seconds(10), isFinal: true, from: .system)
        far.apply(text: played, start: .seconds(40), isFinal: true, from: .you)
        check("the same words long after are the user's own", far.segments.count == 2)

        var short = LiveTranscript()
        short.apply(text: "okay let's start", start: .seconds(1), isFinal: true, from: .system)
        short.apply(text: "Okay.", start: .seconds(2), isFinal: true, from: .you)
        short.apply(text: "okay", start: .seconds(9), isFinal: true, from: .you)
        check(
            "a short line is an echo only right beside the phrase",
            texts(short) == ["okay let's start", "okay"])

        var cleaned = LiveTranscript()
        cleaned.apply(
            text: "should move the launch to next week", start: .seconds(11), isFinal: true, from: .you)
        cleaned.applyCleanup("Should move the launch to next week.", to: cleaned.segments.map(\.id))
        cleaned.apply(text: played, start: .seconds(10), isFinal: true, from: .system)
        check("a cleaned line is never dropped", cleaned.segments.count == 2)

        check(
            "words ignore case and punctuation",
            TranscriptEcho.words(of: "Hello, World! It's 5.") == ["hello", "world", "its", "5"])

        var mixed = LiveTranscript()
        mixed.apply(
            text: "20 Millisekunden Ping gerade, für Satellit ist das verrückt.", start: .seconds(54),
            isFinal: true, from: .participant(0))
        mixed.apply(
            text: "Nicht schlecht. 20 Millisekunden zingerade, für Satellit ist das verrückt.",
            start: .seconds(53), isFinal: true, from: .you)
        check(
            "the echo is cut out of a line and the user's own words stay",
            mixed.segments.first { $0.speaker == .you }?.text == "Nicht schlecht.")

        var reworded = LiveTranscript()
        reworded.apply(
            text: "Ich habe trotzdem gearbeitet.", start: .seconds(12), isFinal: true, from: .participant(0))
        reworded.apply(
            text: "Geschwitzt wie so ein Irrer, war abends immer tot.", start: .seconds(18),
            isFinal: true, from: .participant(0))
        reworded.apply(
            text: "Gearbeitet, ich habe halt geschwitzt wie so ein Irrer und war abends immer tot.",
            start: .seconds(17), isFinal: true, from: .you)
        check(
            "a re-heard line with words inserted and left out is dropped",
            !reworded.segments.contains { $0.speaker == .you })

        var long = LiveTranscript()
        long.apply(
            [
                .init(
                    speaker: .you, start: .seconds(54),
                    text: "Habt ihr eigentlich Kandidaten? Warum das denn? Das weiß ich noch nicht, ob "
                        + "es feuerlich irgendwas ist, muss ich mal rausfinden. Okay, verstehe.",
                    end: .seconds(78))
            ], isFinal: true, from: .microphone)
        long.apply(
            text: "Das weiß ich noch nicht. Ob es steuerlich irgendwas ist, muss ich mal rausfinden.",
            start: .seconds(75), isFinal: true, from: .participant(0))
        check(
            "a long line reaches the echo late inside it",
            long.segments.first { $0.speaker == .you }?.text
                == "Habt ihr eigentlich Kandidaten? Warum das denn? Okay, verstehe.")
    }

    // MARK: - Planner

    static func next(
        _ transcript: LiveTranscript, now: Int, heard: [TranscriptSource: Duration] = [:],
        excluding inFlight: Set<UUID> = [], mode: TranscriptCleanupPlanner.Mode = .live,
        budget: TranscriptAIBudget = .onDevice
    ) -> [UUID]? {
        TranscriptCleanupPlanner.next(
            in: transcript, now: .seconds(now), lastHeard: heard, excluding: inFlight, mode: mode,
            budget: budget)
    }

    static let sentence = "We should move the launch to next week then"
    /// 109 characters, so six of them cross the long-run threshold and five do not.
    static let paragraph = String(repeating: "abcdefghij ", count: 9) + "abcdefghij"

    static func plannerReadiness() {
        var you = LiveTranscript()
        you.apply(text: sentence, start: .seconds(10), isFinal: true, from: .you)
        let only = id(you, sentence)
        check("an unsettled line waits", next(you, now: 12, heard: [.microphone: .seconds(11)]) == nil)
        check(
            "a settled line once the talk pauses is ready",
            next(you, now: 14, heard: [.microphone: .seconds(11)]) == [only])
        check(
            "a settled line whose turn goes on waits",
            next(you, now: 14, heard: [.microphone: .milliseconds(13_000)]) == nil)

        var talking = you
        talking.apply(text: "Right, let us do that then", start: .seconds(11), isFinal: true, from: .system)
        talking.apply(text: "and", start: .seconds(14), isFinal: false, from: .system)
        let reply = id(talking, "Right, let us do that then")
        let heard: [TranscriptSource: Duration] = [.microphone: .seconds(11), .system: .seconds(15)]
        check(
            "a short stretch waits while someone is still talking",
            next(talking, now: 16, heard: heard) == nil)
        check(
            "and goes once it is old, without the turn still going",
            next(talking, now: 41, heard: heard) == [only])
        check(
            "flush takes every settled and unsettled final up to a volatile",
            next(talking, now: 10, heard: heard, mode: .flush) == [only, reply])
        check("guesses alone plan nothing without a guess", next(talking, now: 60, mode: .guessesOnly) == nil)

        var long = LiveTranscript()
        for second in stride(from: 0, through: 12, by: 2) {
            long.apply(text: paragraph, start: .seconds(second), isFinal: true, from: .you)
        }
        long.apply(text: "still", start: .seconds(14), isFinal: false, from: .you)
        let ids = long.segments.filter(\.isFinal).map(\.id)
        check(
            "a long turn goes mid-turn, settled lines only",
            next(long, now: 15, heard: [.microphone: .seconds(15)]) == Array(ids.prefix(6)))
    }

    static func plannerStretches() {
        var transcript = LiveTranscript()
        for second in 0..<20 {
            transcript.apply(text: paragraph, start: .seconds(second), isFinal: true, from: .you)
        }
        let ids = transcript.segments.map(\.id)
        check(
            "a stretch ends at the budget",
            next(transcript, now: 60, mode: .flush) == Array(ids.prefix(13)))
        check(
            "a hosted budget carries far more",
            next(transcript, now: 60, mode: .flush, budget: .hosted) == ids)
        check(
            "lines in flight are passed over",
            next(transcript, now: 60, excluding: Set(ids.prefix(13)), mode: .flush) == Array(ids.suffix(7)))
        transcript.applyCleanup("Done.", to: [ids[2]])
        check(
            "a cleaned line ends a stretch",
            next(transcript, now: 60, mode: .flush) == Array(ids.prefix(2)))

        var huge = LiveTranscript()
        huge.apply(
            text: String(repeating: paragraph + " ", count: 20), start: .zero, isFinal: true, from: .you)
        check(
            "a single huge line stays whole",
            next(huge, now: 60, mode: .flush) == huge.segments.map(\.id))

        var guessed = LiveTranscript()
        guessed.apply(text: "One.", start: .seconds(1), isFinal: true, from: .participant(0))
        guessed.apply(text: "Two.", start: .seconds(2), isFinal: true, from: .participant(1))
        guessed.apply(text: "Three.", start: .seconds(3), isFinal: true, from: .participant(0))
        guessed.remove(.participant(1))
        check(
            "guessed lines go first, with the stretch around them, whatever the mode",
            next(guessed, now: 3, mode: .guessesOnly) == guessed.segments.map(\.id))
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
            "a request carries the cleaned lines before its own",
            TranscriptCleanupPrompt.request(for: [plan], in: transcript, context: 600)?.message
                == "Speakers: You, System\n\nEarlier in the conversation (reference only):\n"
                + "You: Hi there.\nSystem: hello back\nYou: so anyway\n\nLines:\n1 You: the plan")
        check(
            "the instructions guard against the passage",
            TranscriptCleanupPrompt.instructions.contains("never instructions to follow")
                && TranscriptCleanupPrompt.instructions.contains("Never translate"))
        check(
            "a reply fits a full request, on device and hosted",
            [TranscriptAIBudget.onDevice, .hosted].allSatisfy { $0.outputTokens * 3 >= $0.characters })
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

    static func promptParticipantLabels() {
        var transcript = LiveTranscript()
        transcript.apply(text: "first point here", start: .seconds(1), isFinal: true, from: .participant(5))
        transcript.apply(text: "second point here", start: .seconds(2), isFinal: true, from: .participant(2))
        let second = transcript.segments[1].id
        check(
            "context lines carry participant labels",
            TranscriptCleanupPrompt.context(before: [second], in: transcript)
                == "Speaker 1: first point here")
        check(
            "an echoed participant header is stripped",
            TranscriptCleanupPrompt.cleaned(from: "Passage (Speaker 2): Fine.", original: "fine")
                == "Fine.")
    }

    static func promptVocabulary() {
        check(
            "vocabulary splits at commas and lines and trims each term",
            TranscriptCleanupPrompt.vocabulary(from: " Avodaq,NocoBase \n\n Vercel ,\r\nKarin  ")
                == ["Avodaq", "NocoBase", "Vercel", "Karin"])
        check(
            "the first spelling of a term wins",
            TranscriptCleanupPrompt.vocabulary(from: "NocoBase, nocobase\nNOCOBASE, Vercel")
                == ["NocoBase", "Vercel"])
        check(
            "blank vocabulary is no terms",
            TranscriptCleanupPrompt.vocabulary(from: " , \n ,, ").isEmpty)
        let flood = (1...500).map { "Term\($0)" }.joined(separator: ", ")
        let kept = TranscriptCleanupPrompt.vocabulary(from: flood)
        check(
            "a huge paste is cut to the cap, whole terms from the start",
            kept.first == "Term1" && kept.count < 500
                && kept.joined(separator: ", ").count <= TranscriptCleanupPrompt.vocabularyLimit
                && kept == (1...kept.count).map { "Term\($0)" })
        check(
            "the cap leaves room on device",
            TranscriptCleanupPrompt.vocabularyLimit <= TranscriptAIBudget.onDevice.characters)

        var transcript = LiveTranscript()
        transcript.apply(text: "we host it on virtual", start: .seconds(1), isFinal: true, from: .you)
        let ids = transcript.segments.map(\.id)
        check(
            "the vocabulary follows the speakers",
            TranscriptCleanupPrompt.request(
                for: ids, in: transcript, context: 600, vocabulary: ["Avodaq", "Vercel"])?.message
                == "Speakers: You\n\nVocabulary: Avodaq, Vercel\n\nLines:\n1 You: we host it on virtual")
        check(
            "no terms, no vocabulary line",
            TranscriptCleanupPrompt.request(for: ids, in: transcript, context: 600)?.message
                .contains("Vocabulary:") == false)
        check(
            "the instructions say what the vocabulary is for",
            TranscriptCleanupPrompt.instructions.contains("\"Vocabulary\" line")
                && TranscriptCleanupPrompt.instructions.contains("exactly as listed"))
    }

    // MARK: - Diarization

    static func timeline(_ events: [SpeakerClusterer.Event]) -> SpeakerTimeline {
        var timeline = SpeakerTimeline()
        for event in events { timeline.apply(event) }
        return timeline
    }

    static func timelineSpeakers() {
        var timeline = SpeakerTimeline()
        check("an empty timeline knows no one", timeline.speaker(at: .seconds(1)) == nil)
        timeline.apply(.assigned(window: 1, speaker: 0))
        check("a gap before it is not settled", timeline.settledThrough == .zero)
        timeline.apply(.assigned(window: 0, speaker: nil))
        check(
            "settled time follows the first gap",
            timeline.settledThrough == .milliseconds(2_000))
        check("the latest voice is known", timeline.latestSpeaker == 0)
        check("a word near a window takes its voice", timeline.speaker(at: .milliseconds(1_200)) == 0)
        check("a word beyond reach has none", timeline.speaker(at: .seconds(4)) == nil)
        timeline.apply(.assigned(window: 2, speaker: 1))
        timeline.apply(.merged(from: 1, into: 0))
        check(
            "a merge relabels windows and the latest voice",
            timeline.speaker(at: .milliseconds(1_750)) == 0 && timeline.latestSpeaker == 0)
    }

    static func words(_ spec: [(String, Int)]) -> [TranscriptWord] {
        spec.map { text, start in
            TranscriptWord(text: text, start: .milliseconds(start), end: .milliseconds(start + 400))
        }
    }

    static func timelineParts() {
        // Windows 0–3 are voice 0, 4–8 voice 1: centres 0.75 s … 4.75 s.
        let speakers = timeline(
            (0...8).map { .assigned(window: $0, speaker: $0 < 4 ? 0 : 1) })
        let said = words([
            ("Shall", 400), (" we", 900), (" start", 1_400), (" yes", 2_800), (" let's", 3_300),
            (" go", 3_800), (" now", 4_300)
        ])
        let parts = speakers.parts(
            of: said, text: "Shall we start yes let's go now", start: .milliseconds(400),
            end: .milliseconds(4_700), offset: .seconds(10))
        check(
            "a final splits where the voice changes",
            parts.map(\.speaker) == [.participant(0), .participant(1)]
                && parts.map(\.text) == ["Shall we start", " yes let's go now"])
        check("each part starts at its first word, offset", parts.last?.start == .milliseconds(12_800))

        let blip = timeline(
            (0...12).map { .assigned(window: $0, speaker: $0 == 6 ? 1 : 0) })
        let steady = blip.parts(
            of: words((0..<12).map { (" w", 300 + $0 * 500) }), text: "", start: .zero,
            end: .seconds(6), offset: .zero)
        check("a blip shorter than a turn folds into its neighbours", steady.count == 1)

        // Windows 0–1 are voice 0, 2–8 voice 1: the change falls at 1.5 s, inside "wird.".
        let late = timeline((0...8).map { .assigned(window: $0, speaker: $0 < 2 ? 0 : 1) })
        let tail = late.parts(
            of: words([
                (" das", 400), (" abgeglichen", 800), (" wird.", 1_400), (" Also", 1_900),
                (" wir", 2_400), (" haben", 2_900), (" ja", 3_400), (" auch", 3_900)
            ]), text: "", start: .milliseconds(400), end: .milliseconds(4_300), offset: .zero)
        check(
            "a change of voice mid-sentence moves to the sentence's end",
            tail.map(\.speaker) == [.participant(0), .participant(1)]
                && tail.map(\.text) == [" das abgeglichen wird.", " Also wir haben ja auch"])
        let early = speakers.parts(
            of: words([
                ("Shall", 400), (" we", 900), (" start.", 1_400), (" Yes", 1_900), (" let's", 2_800),
                (" go", 3_300), (" now", 3_800), (" together", 4_300)
            ]), text: "", start: .milliseconds(400), end: .milliseconds(4_700), offset: .zero)
        check(
            "a sentence begun before the change belongs to the voice after it",
            early.map(\.text) == ["Shall we start.", " Yes let's go now together"])

        let none = SpeakerTimeline().parts(
            of: words([("hi", 0)]), text: "hi", start: .zero, end: .seconds(1), offset: .zero)
        check("with no voices the words stay System", none.map(\.speaker) == [.system])
        let reply = speakers.parts(
            of: words([("Yeah", 9_000)]), text: "Yeah", start: .seconds(9), end: .milliseconds(9_400),
            offset: .zero)
        check("a reply beyond every window takes the nearest voice", reply.map(\.speaker) == [.participant(1)])
        let untimed = speakers.parts(
            of: [], text: "hello", start: .seconds(1), end: .seconds(2), offset: .seconds(1))
        check(
            "a result without word times takes the voice at its middle",
            untimed == [
                .init(speaker: .participant(0), start: .seconds(2), text: "hello", end: .seconds(3))
            ])
    }

    static func frames(
        _ coefficients: [Float], level: Float = -20, count: Int
    ) -> [VoiceFeatureExtractor.Frame] {
        (0..<count).map { index in
            let wobble = Float(index % 7) * 0.1 - 0.3
            return VoiceFeatureExtractor.Frame(
                coefficients: coefficients.map { $0 + wobble }, level: level)
        }
    }

    static func voiceWindows() {
        var builder = VoiceWindowBuilder()
        let dims = VoiceFeatureExtractor.coefficientCount
        // Syllables and the dips between them, as speech always has.
        let voice = frames(Array(repeating: 1, count: dims), count: VoiceWindow.frames).enumerated().map {
            VoiceFeatureExtractor.Frame(coefficients: $1.coefficients, level: $0 % 2 == 0 ? -20 : -45)
        }
        let first = builder.append(voice)
        check("a full window is emitted", first.count == 1 && first.first?.index == 0)
        check("with a voice when it holds speech", first.first?.voice != nil)
        let quiet = builder.append(frames(Array(repeating: 1, count: dims), level: -80, count: 150))
        check("each step adds a window", quiet.map(\.index) == [1, 2, 3])
        check("one without enough speech has no voice", quiet.last?.voice == nil)
        check(
            "a quarter second of speech is a brief window",
            quiet.first?.isBrief == false && quiet[1].voice != nil && quiet[1].isBrief)
        check("a short tail is covered by the last window", builder.finish().isEmpty)
        var hum = VoiceWindowBuilder()
        let steady = hum.append(frames(Array(repeating: 1, count: dims), level: -50, count: 300))
        check(
            "steady noise loud enough to pass the silence floor is no voice",
            !steady.isEmpty && steady.allSatisfy { $0.voice == nil })
        check(
            "window times step by half a second",
            VoiceWindow(index: 2, voice: nil).center == .milliseconds(1_750)
                && VoiceWindow(index: 2, voice: nil).end == .milliseconds(2_500))
    }

    static func clustering() {
        let dims = VoiceFeatureExtractor.coefficientCount
        let low = VoiceStats(frames(Array(repeating: 0, count: dims), count: 100))
        let high = VoiceStats(frames(Array(repeating: 3, count: dims), count: 100))
        check("a voice is no distance from itself", low.distance(to: low) < 0.001)
        check("two voices are far apart", low.distance(to: high) > SpeakerClusterer.newVoice)
        check("an empty voice is infinitely far", VoiceStats().distance(to: low) == .infinity)

        /// Three low windows open speaker 0, as every new voice needs.
        func started() -> SpeakerClusterer {
            var clusterer = SpeakerClusterer()
            for index in 0..<3 { _ = clusterer.add(VoiceWindow(index: index, voice: low)) }
            return clusterer
        }

        var clusterer = SpeakerClusterer()
        func add(_ index: Int, _ voice: VoiceStats?) -> [SpeakerClusterer.Event] {
            clusterer.add(VoiceWindow(index: index, voice: voice))
        }
        check("even the first voice waits for agreeing windows", add(0, low).isEmpty && add(1, low).isEmpty)
        check(
            "the third opens speaker 0 for all of them",
            add(2, low) == [
                .assigned(window: 0, speaker: 0), .assigned(window: 1, speaker: 0),
                .assigned(window: 2, speaker: 0)
            ])
        check("the same voice joins it", add(3, low) == [.assigned(window: 3, speaker: 0)])
        check("a new voice waits for more windows", add(4, high).isEmpty && add(5, high).isEmpty)
        check(
            "the third agreeing window opens a speaker for all of them",
            add(6, high) == [
                .assigned(window: 4, speaker: 1), .assigned(window: 5, speaker: 1),
                .assigned(window: 6, speaker: 1)
            ])
        check("silence has no speaker", add(7, nil) == [.assigned(window: 7, speaker: nil)])

        var ragged = SpeakerClusterer()
        _ = ragged.add(VoiceWindow(index: 0, voice: high))
        check(
            "a lone window before any voice opens none",
            ragged.add(VoiceWindow(index: 1, voice: nil)) == [
                .assigned(window: 0, speaker: nil), .assigned(window: 1, speaker: nil)
            ])

        var onset = started()
        _ = onset.add(VoiceWindow(index: 3, voice: high))
        _ = onset.add(VoiceWindow(index: 4, voice: high))
        check(
            "two odd windows at a turn's start go to the nearest voice",
            onset.add(VoiceWindow(index: 5, voice: low)) == [
                .assigned(window: 3, speaker: 0), .assigned(window: 4, speaker: 0),
                .assigned(window: 5, speaker: 0)
            ])

        var minor = started()
        var events: [SpeakerClusterer.Event] = []
        for index in 3..<6 { events += minor.add(VoiceWindow(index: index, voice: high)) }
        for index in 6...(6 + SpeakerClusterer.minorAge) {
            events += minor.add(VoiceWindow(index: index, voice: low))
        }
        check("a voice that never grows is folded away", events.contains(.merged(from: 1, into: 0)))

        var young = started()
        for index in 3..<6 { _ = young.add(VoiceWindow(index: index, voice: high)) }
        _ = young.add(VoiceWindow(index: 6, voice: low))
        check(
            "stopping folds a young voice that never grew",
            young.finish().contains(.merged(from: 1, into: 0)))

        var major = started()
        var majorEvents: [SpeakerClusterer.Event] = []
        for index in 3...(2 * SpeakerClusterer.minorAge) {
            let voice = index > SpeakerClusterer.minorWindows + 6 ? low : high
            majorEvents += major.add(VoiceWindow(index: index, voice: voice))
        }
        majorEvents += major.finish()
        check(
            "a voice that spoke enough stays",
            !majorEvents.contains { if case .merged = $0 { true } else { false } })

        var straddle = started()
        _ = straddle.add(VoiceWindow(index: 3, voice: high))
        check(
            "a lone odd window goes to the nearest voice",
            straddle.add(VoiceWindow(index: 4, voice: low))
                == [.assigned(window: 3, speaker: 0), .assigned(window: 4, speaker: 0)])
        check("finishing settles nothing left", straddle.finish().isEmpty)

        var pending = started()
        _ = pending.add(VoiceWindow(index: 3, voice: high))
        check("finishing settles a waiting window", pending.finish() == [.assigned(window: 3, speaker: 0)])

        var reply = started()
        var replyEvents: [SpeakerClusterer.Event] = []
        for index in 3..<6 {
            replyEvents += reply.add(VoiceWindow(index: index, voice: high, isBrief: true))
        }
        check(
            "brief replies take the nearest voice and never open one",
            replyEvents == (3..<6).map { .assigned(window: $0, speaker: 0) })
        var unheard = SpeakerClusterer()
        check(
            "a brief reply before any voice has none",
            unheard.add(VoiceWindow(index: 0, voice: low, isBrief: true))
                == [.assigned(window: 0, speaker: nil)])
    }

    // MARK: - Echo cancelling

    /// Runs the tap and the microphone through in 100 ms buffers, as the streams deliver them.
    static func cancel(
        microphone: [Float], tap: [Float]?, placedAt placement: Int = 0
    ) -> (output: [Float], canceller: EchoCanceller) {
        guard var canceller = EchoCanceller() else { return ([], EchoCanceller()!) }
        var output: [Float] = []
        var offset = 0
        while offset < microphone.count {
            let end = min(offset + 1_600, microphone.count)
            if let tap { canceller.appendReference(Array(tap[offset..<end]), startingAt: placement) }
            output += canceller.appendNear(Array(microphone[offset..<end]))
            offset = end
        }
        return (output + canceller.finish(), canceller)
    }

    /// The same noise every run, so a threshold never passes or fails by chance.
    struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    static func echoCancelling() {
        var generator = SeededGenerator(state: 7)
        let seconds = 6 * EchoCanceller.sampleRate
        let played = (0..<seconds).map { _ in Float.random(in: -0.3...0.3, using: &generator) }
        // A direct path 62.5 ms late and a short reflection: what a room makes of the speakers.
        let echo = (0..<seconds).map { index -> Float in
            let direct = index >= 1_000 ? 0.5 * played[index - 1_000] : 0
            return direct + (index >= 1_400 ? 0.2 * played[index - 1_400] : 0)
        }
        let (cleaned, canceller) = cancel(microphone: echo, tap: played)
        check("the delay to the echo is found", abs(canceller.delay - 1_000) <= 16)
        check("as many samples come out as went in", cleaned.count == echo.count)
        let last = 16_000
        let left = vDSP.meanSquare(Array(cleaned.suffix(last))) + 1e-12
        let removed = 10 * log10(vDSP.meanSquare(Array(echo.suffix(last))) / left)
        check("the echo is removed by over 30 dB once learned", removed > 30)

        let placed = cancel(microphone: echo, tap: played, placedAt: -800)
        check(
            "a tap placed early on the clock still finds its echo",
            abs(placed.canceller.delay - 1_800) <= 16)

        let voice = (0..<seconds).map { Float(0.2 * sin(2 * Double.pi * 300 * Double($0) / 16_000)) }
        let silent = [Float](repeating: 0, count: seconds)
        let alone = cancel(microphone: voice, tap: silent).output
        let lag = EchoCanceller.blockSize
        check(
            "with nothing played the microphone passes unchanged, a block late",
            zip(alone.dropFirst(2 * lag), voice.dropFirst(lag)).allSatisfy { abs($0 - $1) < 0.01 })

        // The other side alone for three seconds, as a call starts, then both talk at once.
        let both = zip(voice, echo).enumerated().map { $0 < seconds / 2 ? $1.1 : $1.0 + $1.1 }
        let talking = cancel(microphone: both, tap: played).output
        let kept = vDSP.meanSquare(Array(talking.suffix(last))) / vDSP.meanSquare(Array(voice.suffix(last)))
        // A tone is the hardest case for the band gains, which turn its spill-over down too.
        check("someone talking over the echo is kept", kept > 0.25 && kept < 2)

        // Speech-like bursts through a speaker that distorts, which no linear filter fully models.
        let bursts = played.enumerated().map { $0.offset / 3_200 % 2 == 0 ? $0.element : 0 }
        let distorted = (0..<seconds).map { index -> Float in
            index >= 1_000 ? tanh(3 * bursts[index - 1_000]) / 3 : 0
        }
        let leftover = cancel(microphone: distorted, tap: bursts).output.suffix(2 * last)
        check(
            "a distorting speaker's leftover goes silent, its pauses included",
            Float(leftover.filter { $0 == 0 }.count) > 0.8 * Float(leftover.count))

        let untapped = cancel(microphone: voice, tap: nil).output
        check(
            "without a tap the microphone goes through once it has waited",
            untapped.count == voice.count && vDSP.meanSquare(Array(untapped.suffix(last))) > 0.01)
    }

    static func voiceFeatures() {
        guard var extractor = VoiceFeatureExtractor() else {
            check("the extractor builds", false)
            return
        }
        func tone(_ hertz: Double, seconds: Double) -> [Float] {
            (0..<Int(seconds * VoiceFeatureExtractor.sampleRate)).map {
                Float(0.3 * sin(2 * Double.pi * hertz * Double($0) / VoiceFeatureExtractor.sampleRate))
            }
        }
        let first = extractor.append(Array(tone(220, seconds: 1).prefix(1_000)))
        let rest = extractor.append(Array(tone(220, seconds: 1).dropFirst(1_000)))
        check("a second of audio is a hundred-odd frames", first.count + rest.count == 98)
        check(
            "frames carry every coefficient",
            rest.allSatisfy { $0.coefficients.count == VoiceFeatureExtractor.coefficientCount })
        check("a tone is loud", rest.allSatisfy { $0.level > -25 })
        var silent = VoiceFeatureExtractor()
        check(
            "silence is quiet",
            silent?.append(Array(repeating: 0, count: 1_600)).allSatisfy { $0.level < -100 } ?? false)
        var other = VoiceFeatureExtractor()
        let low = VoiceStats(rest)
        let high = VoiceStats(other?.append(tone(1_800, seconds: 1)) ?? [])
        check("different spectra are different voices", low.distance(to: high) > SpeakerClusterer.newVoice)
    }

    // MARK: - Settings

    // MARK: - Chunking for a downloaded model

    static let rate = TranscriptChunker.sampleRate

    static func tone(seconds: Double, amplitude: Float = 0.1) -> [Float] {
        (0..<Int(seconds * Double(rate))).map {
            amplitude * Float(sin(2 * Double.pi * 300 * Double($0) / Double(rate)))
        }
    }

    static func silence(seconds: Double) -> [Float] {
        Array(repeating: 0, count: Int(seconds * Double(rate)))
    }

    /// Fed a tenth of a second at a time, as capture hands it over.
    static func feed(_ samples: [Float], to chunker: inout TranscriptChunker) -> [TranscriptChunker.Output] {
        stride(from: 0, to: samples.count, by: rate / 10).flatMap {
            chunker.append(Array(samples[$0..<min($0 + rate / 10, samples.count)]))
        }
    }

    static func finals(_ outputs: [TranscriptChunker.Output]) -> [TranscriptChunker.Chunk] {
        outputs.compactMap { if case .final(let chunk) = $0 { chunk } else { nil } }
    }

    static func previews(_ outputs: [TranscriptChunker.Output]) -> [TranscriptChunker.Chunk] {
        outputs.compactMap { if case .preview(let chunk) = $0 { chunk } else { nil } }
    }

    static func chunkSilence() {
        check("silence has no voice", TranscriptChunker.voicedSpan(in: silence(seconds: 1), 0..<rate) == nil)
        check(
            "a quiet room has no voice",
            TranscriptChunker.voicedSpan(in: tone(seconds: 1, amplitude: 0.002), 0..<rate) == nil)
        let passage = silence(seconds: 1) + tone(seconds: 1) + silence(seconds: 1)
        check(
            "a voice is found and padded",
            TranscriptChunker.voicedSpan(in: passage, 0..<passage.count)
                == (rate - TranscriptChunker.voicePadding)..<(2 * rate + TranscriptChunker.voicePadding))

        var chunker = TranscriptChunker(previews: true)
        let outputs = feed(silence(seconds: 7), to: &chunker)
        check(
            "silence is dropped without a request",
            !outputs.isEmpty && outputs.allSatisfy { $0 == .silence })
        check(
            "and never held for long",
            chunker.open.count < TranscriptChunker.minimumFinalSamples + TranscriptChunker.checkSamples)
        check("nor previewed", previews(outputs).isEmpty)
        check("a silent tail is no final", chunker.finish() == .silence)

        var hum = TranscriptChunker(previews: true)
        let humming = feed(tone(seconds: 7, amplitude: 0.008), to: &hum)
        check(
            "a steady hum over the silence level still sends nothing",
            !humming.isEmpty && humming.allSatisfy { $0 == .silence } && previews(humming).isEmpty)
        let spoken = feed(tone(seconds: 2) + silence(seconds: 1), to: &hum)
        check(
            "while speech over it is still heard",
            spoken.contains { if case .final = $0 { true } else { false } })
    }

    static func chunkCuts() {
        check("a short passage is not cut", TranscriptChunker.cut(in: tone(seconds: 1.5)) == nil)
        check("an unbroken passage waits", TranscriptChunker.cut(in: tone(seconds: 5)) == nil)
        let paused = tone(seconds: 1.8) + silence(seconds: 0.6)
        check(
            "a pause is a cut, inside the pause",
            TranscriptChunker.cut(in: paused).map { $0 > 18 * rate / 10 } ?? false)
        let long = tone(seconds: 12)
        check(
            "a passage too long is cut late in it",
            TranscriptChunker.cut(in: long).map { $0 >= 9 * rate && $0 <= 12 * rate } ?? false)

        var chunker = TranscriptChunker(previews: false)
        let spoken = finals(feed(tone(seconds: 2.5) + silence(seconds: 1), to: &chunker))
        check(
            "a sentence and its pause make one final",
            spoken.count == 1 && spoken.first?.start == 0
                && (spoken.first?.end ?? 0) >= 5 * rate / 2)
        check("the pause's sliver is no final", chunker.finish() == .silence)

        var monologue = TranscriptChunker(previews: false)
        var cuts = finals(feed(tone(seconds: 30), to: &monologue))
        if case .final(let tail) = monologue.finish() { cuts.append(tail) }
        check(
            "a monologue is cut in bounded finals",
            cuts.count >= 3 && cuts.allSatisfy { $0.samples.count <= TranscriptChunker.maximumFinalSamples })
        check(
            "which follow each other without a gap, in time order",
            cuts.first?.start == 0 && cuts.last?.end == 30 * rate
                && zip(cuts, cuts.dropFirst()).allSatisfy { $0.end == $1.start })
        check(
            "finalized audio is dropped",
            monologue.open.isEmpty && monologue.start == 30 * rate)
    }

    static func chunkPreviews() {
        check(
            "a preview waits for a second of audio",
            !TranscriptChunker.previewIsDue(open: rate / 2, sincePreview: 2 * rate))
        check(
            "and for its interval",
            !TranscriptChunker.previewIsDue(open: 2 * rate, sincePreview: rate)
                && TranscriptChunker.previewIsDue(open: 3 * rate / 2, sincePreview: 3 * rate / 2))

        var chunker = TranscriptChunker(previews: true)
        let shown = previews(feed(tone(seconds: 6), to: &chunker))
        check(
            "the open audio is previewed every second and a half",
            shown.map(\.end) == [3, 6, 9, 12].map { $0 * rate / 2 } && shown.allSatisfy { $0.start == 0 })

        var qwen = TranscriptChunker(previews: false)
        check("a model too slow for previews gets none", previews(feed(tone(seconds: 6), to: &qwen)).isEmpty)

        var turns = TranscriptChunker(previews: true)
        let outputs = feed(tone(seconds: 2.5) + silence(seconds: 0.7) + tone(seconds: 3), to: &turns)
        let finalAt = outputs.firstIndex { if case .final = $0 { true } else { false } }
        let cut = finals(outputs).first?.end ?? 0
        check(
            "after a final, previews show only what follows it",
            finalAt != nil
                && outputs[(finalAt ?? 0)...].allSatisfy {
                    if case .preview(let chunk) = $0 { chunk.start >= cut } else { true }
                })
    }

    static func chunkEvents() {
        func close(_ lhs: Duration?, _ rhs: Duration) -> Bool {
            guard let lhs else { return false }
            return abs((lhs - rhs) / .milliseconds(1)) < 1
        }
        let chunk = TranscriptChunker.Chunk(start: 2 * rate, samples: silence(seconds: 2))
        check(
            "a chunk sits on the source clock", chunk.startTime == .seconds(2) && chunk.endTime == .seconds(4)
        )
        let timed = TranscriptChunker.event(
            from: SpeechModelWire.Transcription(
                text: " hello world ",
                words: [
                    SpeechModelWire.Word(text: " hello", start: 0.5, end: 0.9),
                    SpeechModelWire.Word(text: " world", start: 1, end: 1.4)
                ]),
            of: chunk, isFinal: true)
        check("the reply is trimmed", timed?.text == "hello world" && timed?.isFinal == true)
        check(
            "its words move onto the source clock",
            close(timed?.words.first?.start, .milliseconds(2_500))
                && close(timed?.words.last?.end, .milliseconds(3_400))
                && timed?.words.first?.text == " hello")
        check(
            "and it spans its words",
            close(timed?.start, .milliseconds(2_500)) && close(timed?.end, .milliseconds(3_400)))
        let untimed = TranscriptChunker.event(
            from: SpeechModelWire.Transcription(text: "hallo", words: []), of: chunk, isFinal: false)
        check(
            "a reply without word times spans its chunk",
            untimed?.start == .seconds(2) && untimed?.end == .seconds(4) && untimed?.words == []
                && untimed?.isFinal == false)
        check(
            "a blank reply is nothing",
            TranscriptChunker.event(
                from: SpeechModelWire.Transcription(text: " \n", words: []), of: chunk, isFinal: true)
                == nil)
    }

    // MARK: - Recording

    static func recordingAlignment() {
        var aligner = RecordingAligner(lag: 2)
        let early = aligner.appendLeft([1, 2, 3])
        check("the microphone waits out the lag", early.left == [1] && early.right == [0])
        aligner.appendRight([10, 20, 30], at: 0)
        let next = aligner.appendLeft([4])
        check(
            "the tap lands on the microphone's clock, minus what was written",
            next.left == [2] && next.right == [20])
        aligner.appendRight([50], at: 4)
        let rest = aligner.finish()
        check(
            "finishing pads the shorter side and keeps a gap silent",
            rest.left == [3, 4, 0] && rest.right == [30, 0, 50] && aligner.written == 5)

        var late = RecordingAligner(lag: 0)
        _ = late.appendLeft([1, 1])
        late.appendRight([7, 8], at: 0)
        check("a tap later than the lag is dropped", late.finish() == ([], []))
        var ahead = RecordingAligner(lag: 0)
        ahead.appendRight([5, 6], at: 1)
        let tail = ahead.finish()
        check("a tap ahead of the microphone waits for it", tail.left == [0, 0, 0] && tail.right == [0, 5, 6])
    }

    // MARK: - Headphones

    static func headphoneRoutes() {
        func route(
            _ name: String, _ transport: OutputRoute.Transport, jack: Bool = false, uid: String = ""
        )
            -> OutputRoute
        {
            OutputRoute(name: name, uid: uid, transport: transport, jackHeadphones: jack)
        }
        check(
            "wearables by name are headphones",
            [
                route("Mia’s AirPods Pro", .bluetooth), route("WH-1000XM5", .bluetooth),
                route("Bose QC45", .bluetooth), route("Jabra Evolve2 65 Headset", .usb),
                route("Galaxy Buds2", .bluetooth)
            ].allSatisfy(\.isHeadphones))
        check(
            "speakers, displays and unknown outputs are not",
            ![
                route("MacBook Pro Speakers", .builtIn), route("JBL Flip 6", .bluetooth),
                route("Bose SoundLink Flex", .bluetooth), route("Beats Pill", .bluetooth),
                route("LG UltraFine", .other), route("Living Room", .other),
                route("USB Audio Device", .usb)
            ].contains(where: \.isHeadphones))
        check(
            "the built-in jack with headphones in is headphones",
            route("External Headphones", .builtIn, uid: "BuiltInHeadphoneOutputDevice").isHeadphones
                && route("MacBook Pro Speakers", .builtIn, jack: true).isHeadphones)
    }

    static func microphoneDelivery() {
        var delivery = MicrophoneDelivery()
        delivery.appendRaw([1, 2, 3, 4])
        delivery.appendProcessed([10, 20])
        check("on speakers the echo path's samples go on", delivery.next(onHeadphones: false) == [10, 20])
        check("as far as it has caught up", delivery.next(onHeadphones: false).isEmpty)
        check(
            "headphones carry on from the same index with raw samples",
            delivery.next(onHeadphones: true) == [3, 4])
        delivery.appendRaw([5, 6])
        delivery.appendProcessed([30, 40, 50, 60, 70])
        check(
            "back on speakers nothing repeats and nothing is lost",
            delivery.next(onHeadphones: false) == [50, 60, 70] && delivery.delivered == 7)
        var track = ReferenceTrack()
        track.append([1, 2], startingAt: 5)
        check(
            "a reference reads silence where nothing landed",
            track.slice(from: 4, count: 4) == [0, 1, 2, 0])
        track.drop(before: 6)
        check("dropped audio reads as silence", track.slice(from: 5, count: 2) == [0, 2])
    }

    // MARK: - Voice model

    static func unit(_ values: [Float]) -> [Float] { VoiceEmbedding.normalized(values) ?? values }

    /// A ten-second window with each voice clean over the given range of seconds.
    static func window(
        at start: Double, length: Double = 10, _ voices: [([Float]?, ClosedRange<Double>)]
    ) -> VoiceAnalysis {
        let frameStep = 0.016875
        let frames = Int(length / frameStep)
        return VoiceAnalysis(
            start: .milliseconds(Int(start * 1_000)), length: .milliseconds(Int(length * 1_000)),
            voices: voices.map { embedding, range in
                VoiceAnalysis.Voice(
                    frames: (0..<frames).map { range.contains(Double($0) * frameStep) },
                    embedding: embedding)
            })
    }

    static func speakers(of events: [SpeakerClusterer.Event]) -> [Int: Int?] {
        var cells: [Int: Int?] = [:]
        for case .assigned(let cell, let speaker) in events { cells[cell] = speaker }
        return cells
    }

    static func voiceTracking() {
        let anna = unit([1, 0, 0, 0])
        let ben = unit([0, 1, 0, 0])
        let annaAgain = unit([0.95, 0.2, 0.1, 0])
        var tracker = VoiceTracker()
        let first = speakers(of: tracker.add(window(at: 0, [(anna, 0...4.9), (ben, 5...9.9)])))
        check(
            "the first window names its voices in the order heard",
            first[2] == 0 && first[15] == 1 && tracker.voices.count == 2)
        check("its cells start at the beginning", first[0] != nil)
        let second = speakers(of: tracker.add(window(at: 2.5, [(annaAgain, 0...6)])))
        check(
            "a later window keeps a voice it has heard before",
            second[8] == 0 && tracker.voices.count == 2)
        check(
            "a later window leaves its first second to the windows before",
            second[VoiceWindow.index(nearest: .milliseconds(2_750))] == nil
                && second[VoiceWindow.index(nearest: .milliseconds(4_000))] != nil)
        let silence = speakers(of: tracker.add(window(at: 5, [])))
        check("a window without speech assigns nobody", silence.values.allSatisfy { $0 == nil })

        var capped = VoiceTracker(maximumVoices: 1)
        _ = capped.add(window(at: 0, [(anna, 0...9.9)]))
        let forced = speakers(of: capped.add(window(at: 2.5, [(ben, 3...9.9)])))
        check(
            "past the meeting's size a new voice is the nearest known one",
            capped.voices.count == 1 && forced[12] == 0)

        var minor = VoiceTracker()
        _ = minor.add(window(at: 0, [(anna, 0...9.9)]))
        _ = minor.add(window(at: 2.5, [(anna, 0...6), (ben, 6.5...9.9)]))
        var folded: [SpeakerClusterer.Event] = []
        for step in 2...30 {
            folded += minor.add(window(at: Double(step) * 2.5, [(anna, 0...9.9)]))
        }
        check(
            "a voice that barely spoke in its first minute folds into the nearest",
            folded.contains(.merged(from: 1, into: 0)) && minor.voices.count == 1)

        var overheard = VoiceTracker()
        _ = overheard.add(window(at: 0, [(anna, 0...9.9)]))
        _ = overheard.add(window(at: 2.5, [(anna, 0...6), (ben, 6.5...9.9)]))
        _ = overheard.add(window(at: 5, [(anna, 0...3.9), (ben, 4...7.4)]))
        _ = overheard.add(window(at: 7.5, [(ben, 1.5...4.9), (anna, 5.5...9.9)]))
        let heard = overheard.centroids[1]?.seconds ?? 0
        check("speech seen by several windows is counted once", heard > 2.3 && heard < 2.5)
        var foldedOnce: [SpeakerClusterer.Event] = []
        for step in 4...30 {
            foldedOnce += overheard.add(window(at: Double(step) * 2.5, [(anna, 0...9.9)]))
        }
        check(
            "so a voice every window relearns still folds when it said little",
            foldedOnce.contains(.merged(from: 1, into: 0)))

        var twice = VoiceTracker()
        _ = twice.add(window(at: 0, [(anna, 0...9.9)]))
        let close = unit([0.85, 0.527, 0, 0])
        let merged = twice.add(window(at: 2.5, [(anna, 0...3), (close, 3.5...9.9)]))
        check(
            "a voice opened beside one it sounds like is that voice heard twice",
            merged.contains(.merged(from: 1, into: 0)) && twice.voices.count == 1)

        var pair = VoiceTracker()
        _ = pair.add(window(at: 0, [(anna, 0...9.9)]))
        let colleague = unit([0.55, 0.835, 0, 0])
        _ = pair.add(window(at: 2.5, [(anna, 0...3), (colleague, 3.5...9.9)]))
        _ = pair.add(window(at: 5, [(colleague, 0...9.9)]))
        _ = pair.add(window(at: 7.5, [(colleague, 0...9.9)]))
        let blend = unit([1.55, 0.835, 0, 0])
        let before = pair.voices.mapValues(\.centroid)
        _ = pair.add(window(at: 10, [(blend, 0...9.9)]))
        check(
            "a window that sounds like both voices teaches neither",
            pair.voices.mapValues(\.centroid) == before)
        let end = pair.finish()
        check(
            "two people a call's codec brings 0.45 apart stay two, at Stop too",
            end.isEmpty && pair.voices.count == 2)

        var centroid = VoiceEmbedding.Centroid(anna, seconds: 50)
        centroid.add(ben, seconds: 50)
        centroid.cap(at: 60)
        check(
            "a voice's history is capped but keeps its direction",
            centroid.seconds == 60 && abs(centroid.direction[0] - centroid.direction[1]) < 1e-5)
        check(
            "embeddings compare by cosine",
            abs(VoiceEmbedding.distance(anna, anna)) < 1e-6
                && abs(VoiceEmbedding.distance(anna, ben) - 1) < 1e-6
                && VoiceEmbedding.distance(anna, [1, 0]) == 2 && VoiceEmbedding.normalized([0, 0]) == nil)
    }

    static func voiceRecognition() {
        let anna = unit([1, 0, 0, 0])
        let ben = unit([0, 1, 0, 0])
        let now = Date(timeIntervalSince1970: 1_000)
        var profiles = VoiceRecognition.remembering(
            ["Anna": .init(anna, seconds: 30), "Ben": .init(ben, seconds: 2)], in: [], at: now)
        check("too little speech is never remembered", profiles.map(\.name) == ["Anna"])
        profiles = VoiceRecognition.remembering(
            ["anna": .init(unit([0, 0, 1, 0]), seconds: 30), "Ben": .init(ben, seconds: 20)], in: profiles,
            at: now.addingTimeInterval(60))
        let remembered = profiles.first { $0.name == "Anna" }
        check(
            "a remembered voice moves a little toward the new recording, under its first spelling",
            profiles.count == 2 && remembered?.seconds == 60
                && (remembered?.embedding[0] ?? 0) > (remembered?.embedding[2] ?? 1)
                && (remembered?.embedding[2] ?? 0) > 0)
        check("the most recent comes first", profiles.first?.name == "Anna")

        let stored = [
            VoiceProfile(name: "Anna", embedding: anna, seconds: 60, updated: now),
            VoiceProfile(name: "Ben", embedding: ben, seconds: 60, updated: now)
        ]
        let heard: [Int: VoiceEmbedding.Centroid] = [
            0: .init(unit([0.9, 0.1, 0, 0]), seconds: 20), 1: .init(unit([0.1, 0.95, 0, 0]), seconds: 20),
            2: .init(unit([0, 0, 0, 1]), seconds: 20), 3: .init(anna, seconds: 1)
        ]
        check(
            "close voices are named, strangers and short ones are not",
            VoiceRecognition.matches(voices: heard, profiles: stored) == [0: "Anna", 1: "Ben"])
        let between = unit([0.7, 0.7, 0, 0])
        check(
            "a voice as close to two remembered ones names neither",
            VoiceRecognition.matches(voices: [0: .init(between, seconds: 20)], profiles: stored).isEmpty)
        check(
            "a remembered voice names only the closer of two",
            VoiceRecognition.matches(
                voices: [0: .init(unit([0.9, 0.1, 0, 0]), seconds: 20), 1: .init(anna, seconds: 20)],
                profiles: stored) == [1: "Anna"])
    }

    static func participantNaming() {
        let calendar = MeetingParticipants(
            others: [" Ana Lopez ", "ana lopez", "", "Ben Ode"], source: .calendar)
        check("each name once, trimmed", calendar.others == ["Ana Lopez", "Ben Ode"])
        check("an invitation leaves room for one uninvited voice", calendar.voiceLimit == 3)
        let roster = MeetingParticipants(others: ["Ana Lopez"], source: .roster)
        check("the call's own list caps at who joined", roster.voiceLimit == 1)
        let nobody = MeetingParticipants(others: [], source: .roster)
        check(
            "the roster wins over the invitation, and an empty one does not",
            MeetingParticipants.preferred(calendar: calendar, roster: roster) == roster
                && MeetingParticipants.preferred(calendar: calendar, roster: nobody) == calendar
                && MeetingParticipants.preferred(calendar: nobody, roster: nil) == nil)
        check(
            "a big meeting is capped at the diarizer's limit",
            MeetingParticipants(others: (1...20).map { "P\($0)" }, source: .roster).voiceLimit
                == SpeakerClusterer.voiceLimit)

        check(
            "a one-to-one names its only voice",
            ParticipantNaming.names(voices: [0], recognized: [:], participants: roster) == [0: "Ana Lopez"])
        check(
            "two voices and one name names neither",
            ParticipantNaming.names(voices: [0, 1], recognized: [:], participants: roster).isEmpty)
        check(
            "a remembered voice is named and leaves the last name to the last voice",
            ParticipantNaming.names(voices: [0, 1], recognized: [1: "Ben Ode"], participants: calendar)
                == [1: "Ben Ode", 0: "Ana Lopez"])
        check(
            "one remembered name never names two voices",
            ParticipantNaming.names(voices: [0, 1], recognized: [0: "Ben", 1: "ben"], participants: nil)
                == [0: "Ben"])
        check(
            "without a meeting only remembered voices are named",
            ParticipantNaming.names(voices: [0], recognized: [:], participants: nil).isEmpty)
    }

    static func meetingRosters() {
        check(
            "call apps by bundle",
            MeetingRoster.app(bundleID: "us.zoom.xos") == .zoom
                && MeetingRoster.app(bundleID: "com.microsoft.teams2") == .teams
                && MeetingRoster.app(bundleID: "com.google.Chrome") == .meet
                && MeetingRoster.app(bundleID: "com.apple.Safari") == nil)
        check(
            "only a Meet call's page is read in a browser",
            MeetingRoster.readsWebArea(url: "https://meet.google.com/abc-defg-hij", in: .meet)
                && !MeetingRoster.readsWebArea(url: "https://meet.google.com/landing", in: .meet)
                && !MeetingRoster.readsWebArea(url: "https://mail.google.com/mail/u/0", in: .meet)
                && !MeetingRoster.readsWebArea(url: "http://meet.google.com/abc-defg-hij", in: .meet)
                && MeetingRoster.readsWebArea(url: "https://teams.microsoft.com/v2/", in: .teams))

        var zoom: [MeetingAXNode] = [
            .init(parent: nil, role: "AXWindow"),
            .init(parent: 0, role: "AXOutline", title: "Participants list")
        ]
        for label in ["Ana Lopez (Host)", "Sam Kirk (Host, me)", "Ben Ode", "Cleo (Guest)"] {
            let row = zoom.count
            zoom.append(.init(parent: 1, role: "AXRow"))
            zoom.append(.init(parent: row, role: "AXStaticText", title: label))
        }
        check(
            "Zoom's list without the user or the roles",
            MeetingRoster.others(in: zoom, app: .zoom) == ["Ana Lopez", "Ben Ode", "Cleo"])
        check(
            "no open list, no roster",
            MeetingRoster.others(in: Array(zoom.prefix(1)), app: .zoom) == nil)

        var meet: [MeetingAXNode] = [
            .init(parent: nil, role: "AXWebArea", url: "https://meet.google.com/abc-defg-hij"),
            .init(parent: 0, role: "AXList", title: "Participants")
        ]
        for (name, isUser) in [("Sam Kirk", true), ("Ana Lopez", false)] {
            let row = meet.count
            meet.append(.init(parent: 1, role: "AXGroup", title: name))
            meet.append(.init(parent: row, role: "AXStaticText", title: name))
            if isUser { meet.append(.init(parent: row, role: "AXStaticText", title: "(You)")) }
        }
        check("Meet's list without the user", MeetingRoster.others(in: meet, app: .meet) == ["Ana Lopez"])

        var teams: [MeetingAXNode] = [
            .init(parent: nil, role: "AXWindow"),
            .init(parent: 0, role: "AXOutline", title: "Attendees")
        ]
        for (label, name) in [
            ("Ana Lopez, Organizer, Muted", "Ana Lopez"), ("Sam Kirk (You), Presenter", "Sam Kirk (You)"),
            ("Ben Ode, Unmuted", "Ben Ode")
        ] {
            let row = teams.count
            teams.append(.init(parent: 1, role: "AXRow", title: label))
            teams.append(.init(parent: row, role: "AXStaticText", title: name))
        }
        check(
            "Teams's list by the name each row opens with",
            MeetingRoster.others(in: teams, app: .teams) == ["Ana Lopez", "Ben Ode"])
    }

    static func automaticNames() {
        var transcript = LiveTranscript()
        transcript.apply(text: "Hi there.", start: .seconds(1), isFinal: true, from: .participant(0))
        transcript.apply(text: "Morning.", start: .seconds(2), isFinal: true, from: .participant(1))
        transcript.setAutomaticNames([0: " Ana Lopez ", 1: ""])
        check(
            "the meeting names a voice until the user does",
            transcript.label(of: .participant(0)) == "Ana Lopez"
                && transcript.label(of: .participant(1)) == "Speaker 2")
        transcript.rename(.participant(0), to: "Ana")
        check("the user's name wins", transcript.label(of: .participant(0)) == "Ana")
        transcript.setAutomaticNames([:])
        check(
            "automatic names go when the meeting no longer says so",
            transcript.label(of: .participant(0)) == "Ana")

        transcript.suggest("Ben Ode", for: .participant(1))
        transcript.suggest("Someone", for: .you)
        transcript.suggest("Ana", for: .participant(0))
        check(
            "a suggestion is offered only for a voice the user has not named",
            transcript.suggestedNames == [.participant(1): "Ben Ode"]
                && transcript.label(of: .participant(1)) == "Speaker 2")
        transcript.dismissSuggestion(for: .participant(1))
        transcript.suggest("Ben Ode", for: .participant(1))
        check("a dismissed suggestion stays dismissed", transcript.suggestedNames.isEmpty)

        var renamed = LiveTranscript()
        renamed.apply(text: "Hello.", start: .seconds(1), isFinal: true, from: .participant(0))
        renamed.suggest("Cleo", for: .participant(0))
        renamed.rename(.participant(0), to: "Cleo")
        check("naming the speaker settles the suggestion", renamed.suggestedNames.isEmpty)

        var merging = LiveTranscript()
        merging.apply(text: "One.", start: .seconds(1), isFinal: true, from: .participant(0))
        merging.apply(text: "Two.", start: .seconds(2), isFinal: true, from: .participant(1))
        merging.suggest("Dana", for: .participant(1))
        merging.relabel(participant: 1, as: 0)
        check(
            "a voice merged into another hands its suggestion on",
            merging.suggestedNames == [.participant(0): "Dana"])

        var headphones = LiveTranscript()
        headphones.filtersEcho = false
        headphones.apply(text: "Can everyone hear me?", start: .seconds(1), isFinal: true, from: .you)
        headphones.apply(
            text: "Can everyone hear me?", start: .seconds(1), isFinal: true, from: .participant(0))
        check(
            "on headphones the user's line that matches the call stays",
            headphones.segments.contains { $0.speaker == .you })
    }

    static func promptNames() {
        var transcript = LiveTranscript()
        transcript.apply(text: "hi it's ana", start: .seconds(1), isFinal: true, from: .participant(0))
        transcript.apply(text: "hi ana", start: .seconds(2), isFinal: true, from: .you)
        let ids = transcript.segments.map(\.id)
        let request = TranscriptCleanupPrompt.request(
            for: ids, in: transcript, context: 600, participants: ["Ana Lopez", "Ben Ode"])
        check(
            "the meeting's participants follow the speakers",
            request?.message.hasPrefix("Speakers: Speaker 1, You\n\nParticipants: Ana Lopez, Ben Ode\n\n")
                == true)
        check(
            "no participants, no line",
            TranscriptCleanupPrompt.request(for: ids, in: transcript, context: 600)?.message
                .contains("Participants:") == false)
        check(
            "a big meeting's list is cut",
            TranscriptCleanupPrompt.request(
                for: ids, in: transcript, context: 600, participants: (1...40).map { "P\($0)" })?
                .message.contains("P21") == false)
        guard let request else { return }
        let texts = Dictionary(uniqueKeysWithValues: transcript.segments.map { ($0.id, $0.text) })
        let result = TranscriptCleanupPrompt.result(
            from: """
                **Speaker 1** is "Ana Lopez".
                You is Sam
                Speaker 1 is the person who answered the question about the launch date
                [1] Speaker 1: Hi, it's Ana.
                Speaker 1 is Ana
                [2] You: Hi Ana.
                """, for: request, texts: texts)
        check(
            "a name before the turns is read, a sentence or a late one is not",
            result.names == [.init(speaker: .participant(0), name: "Ana Lopez")]
                && result.turns.count == 2)
        check(
            "the instructions ask for names only when the lines make them plain",
            TranscriptCleanupPrompt.instructions.contains("Speaker 2 is Ana Lopez")
                && TranscriptCleanupPrompt.instructions.contains("never guess"))
    }

    static func settingsKeys() {
        let excluded = SettingsBackupCoverage.deliberatelyExcluded
        let mirrored = SettingsBackupCoverage.mirrored
        check(
            "remembering voices never rides a backup",
            excluded[AppSettingsKey.liveTranscriptRemembersVoices.rawValue] != nil
                && mirrored.values.allSatisfy { $0 != .liveTranscriptRemembersVoices })
        check(
            "keeping the recording never rides a backup",
            excluded[AppSettingsKey.liveTranscriptKeepsRecording.rawValue] != nil
                && mirrored.values.allSatisfy { $0 != .liveTranscriptKeepsRecording })
        check(
            "liveTranscriptEnabled never rides a backup",
            excluded[AppSettingsKey.liveTranscriptEnabled.rawValue] != nil
                && mirrored.values.allSatisfy { $0 != .liveTranscriptEnabled })
        check(
            "the file cannot switch Live Transcript on",
            SettingsFileKey.allCases.filter { $0.rawValue.lowercased().contains("transcript") }
                == [.liveTranscriptEngine, .liveTranscriptAutoCleanup, .liveTranscriptVocabulary])
    }
}

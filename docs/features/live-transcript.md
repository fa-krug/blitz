# Live Transcript

Live Transcript is off by default. **Start Live Transcript** records the microphone and everything
else the Mac plays, transcribes each on this Mac with its own `SpeechAnalyzer` and
`SpeechTranscriber`, and shows the two as one running transcript — **You** and **System** — in a
floating panel that never takes the keyboard from the call it sits over. **Stop Live Transcript**
finalizes the text and leaves it in the panel to copy or save as Markdown. Nothing is written
anywhere unless the user saves it.

`Features/LiveTranscript/` holds:

| File | Role |
| --- | --- |
| `Model/LiveTranscript.swift` | `TranscriptSpeaker` and `LiveTranscript`: the merge of two speakers' results, the plain-text and Markdown exports, the file name |
| `Service/MicrophoneStream.swift` | The default input through `AVAudioEngine` voice processing, delivered as mono buffers |
| `Service/SystemAudioStream.swift` | A private Core Audio process tap of every process but Blitz, read through a private aggregate device |
| `Service/StreamingTranscriber.swift` | One source's long-lived `SpeechAnalyzer`: buffers in, volatile and final `Event`s out |
| `UI/LiveTranscriptCoordinator.swift` | The consent gate, the session's phases and token, Copy, Save and Close |
| `UI/LiveTranscriptWindowController.swift` | Shows, hides and sizes the panel; seats its traffic lights |
| `UI/LiveTranscriptPanel.swift` | The nonactivating `NSPanel`, its key rule and its Escape, ⌘S and ⌘W |
| `UI/LiveTranscriptView.swift` | The title bar's status and actions, the empty state and the transcript list |
| `Settings/LiveTranscriptSettingsView.swift` | The switch, the microphone and system-audio rows, the Commands section |

## Invariants

- **`AppCore` owns `LiveTranscriptCoordinator`, and only it.** It is `lazy`, the streams and
  transcribers are made per session, and launching Blitz or opening Settings records nothing. A view
  reaches it as `core.liveTranscriptCoordinator`.
- **The switch is consent.** `liveTranscriptEnabled` is written only by
  `LiveTranscriptCoordinator.setEnabled`, after Blitz's own dialog has explained the recording and
  macOS has granted the microphone. It is in `SettingsBackupCoverage.deliberatelyExcluded` and has no
  settings.json key, so neither an import nor a file can arm a recording. The feature has no other
  preference.
- **Turning it off discards.** `applyEnabled()` runs from `AppCore`'s `track`, shows or hides both
  commands, and when off drops the running session and its transcript without asking.
- **One session at a time, and a token guards every write.** Each start makes a fresh `UUID`;
  `discard()` replaces it, and every reader, start step and stop task checks it again before touching
  the transcript, so a cancelled or superseded run can never write into the next one.
- **The launcher offers one of Start and Stop.** `applyListed()` follows the phase through
  `AppIndex.setCommandsListed`: Start while idle or stopped, Stop while starting or recording. Both
  stay enabled, so either one's global shortcut works at any time — Start while active does nothing,
  Stop with nothing running says so in the HUD.
- **The panel never takes focus on its own.** It is ordered front without key and can become key only
  after a click on it; until then Escape, ⌘S and ⌘W reach the app the call runs in.
- **Unkept text is never dropped by the user's own gesture without a question.** Closing the panel
  and starting anew both ask, through `DialogController`, while the transcript's plain text differs
  from what was last copied or saved. Turning the feature off and quitting discard silently.
- **Audio never leaves memory.** Buffers are copied into an in-process stream and dropped once their
  analyzer has read them; nothing is written to disk or sent anywhere, and the speech model runs on
  device. The only file is the one the user picks in the save panel.
- **System audio is everything but Blitz, and its grant is unreadable.** The tap excludes Blitz's own
  process, so nothing Blitz plays lands in the transcript. No public API reports System Audio
  Recording, so a denial is not an error: the System side stays silent and only You is transcribed.
- **The language is Dictation's.** The session resolves `dictationLanguage` through
  `DictationTranscriber.locale(choice:)` and fetches a missing model through the same
  `installation(for:)`, so the two features share one model and one reservation.
- **`Model/` imports Foundation only**, and takes the time zone as a parameter, so
  `live-transcript-test` compiles it as shipped.

## Capture

**The microphone** is `MicrophoneStream`: the system's default input (not Dictation's chosen
microphone) through `AVAudioEngine` with `setVoiceProcessingEnabled(true)`, so the speakers it
overhears are cancelled instead of transcribed twice. Ducking of other audio is set to its minimum,
with advanced ducking off, so the call stays audible. Voice processing widens the input to several
channels and only the first carries the voice, so the tap copies that one into a mono buffer. The
tap block is built in a `nonisolated` function: a closure formed on the main actor traps when the
audio thread calls it. Echo cancellation that will not turn on is a failure, not a fallback.

**System audio** is `SystemAudioStream`: a `CATapDescription` of a stereo global tap that excludes
Blitz's process and leaves it audible, inside an aggregate device clocked by the default output
device, with the tap auto-started and drift-compensated; both are private, so no other app sees them.
The IO block runs on a dispatch queue of its own rather than the real-time IO thread, copies the tap's
streams — the trailing buffers of the input list, after any of the output device's own inputs — and
hands them on in the tap's format. Making and tearing down run on detached tasks; teardown goes in
reverse (stop, IOProc, aggregate, tap) because each is in use by the one after it. `stop()` during
`start()` throws `CancellationError` and closes what was opened. The first start is what raises the
System Audio Recording prompt.

## Transcription

Each source gets a `StreamingTranscriber`: a `SpeechTranscriber` with volatile results and audio time
ranges, under a `SpeechAnalyzer` at `.userInitiated` with a lingering model. `start(locale:)` installs
a missing model, picks `bestAvailableAudioFormat`, starts the analyzer on an input stream and a
detached reader that turns each result into an `Event` (text, start, end, final).

`append(_:)` is `nonisolated` and safe on a real-time thread: it copies the buffer and yields it,
never converting there. A detached feeding task converts off the capture threads, keeping one
`AVAudioConverter` per input format because a resampler carries state, with `downmix` on so a call
panned to one side survives the stereo tap. Each conversion ends its input with `.noDataNow` rather
than end of stream, so the resampler keeps its tail for the next buffer.

`finish()` closes the input, runs `finalizeAndFinishThroughEndOfInput()` and waits for the last
finals; `cancel()` drops whatever is queued.

### Starting, and the clock

`begin` runs in order: the unkept-text question, the microphone check, the locale, then both
transcribers. A model that is not installed shows the HUD's progress pill, whose cancel discards the
session. **Both models are ready before any audio flows**, so neither source queues a backlog behind
a download. Then the microphone starts and its moment is `startedAt`; then the tap.

Each analyzer counts from its own first buffer. The microphone's clock is the session's, so its
offset is zero; the tap starts a moment later, so its events are shifted by the time from
`startedAt` to `SystemAudioStream.start()` returning. Every timestamp in the transcript is therefore
an offset from `startedAt`.

A transcriber stream that fails mid-recording finishes the recording and reports the error in the
HUD. A failure while starting discards the session and reports it, unless it was a cancellation.

## The transcript

`LiveTranscript` is a list of segments, each a speaker, a start, text and whether it is final.
`apply(text:start:isFinal:from:)`:

- removes that speaker's volatile segment, if any — **a speaker has at most one** — and the result
  that replaces it keeps its `id`, so the view never rebuilds the row as words settle;
- trims the text, and drops a blank result, so a blank volatile clears that speaker's volatile;
- inserts after the last segment that starts at or before it, so the speakers interleave by start
  time, a tie lands after the earlier arrival, and a volatile whose start moves is re-placed.

`dropVolatile()` runs once both transcribers have finished, so a stopped transcript holds finals
only. The exports group consecutive segments of one speaker into a block under its first start:

- **Plain text** (Copy): one `[hh:mm:ss] Speaker: text` line per block; the hours keep growing past 99.
- **Markdown** (Save): `# Transcript`, the start as `yyyy-MM-dd HH:mm` and the length as `mm:ss`
  (`h:mm:ss` from an hour), then `**Speaker** · hh:mm:ss` and the block's text for each block.
- **File name**: `Transcript yyyy-MM-dd HH-mm.md`, with no colon or slash.

Dates use `en_US_POSIX` and the Gregorian calendar in the given time zone, so both exports are
deterministic.

## Phases and the window

`Phase` is `idle → starting → recording → stopping → stopped`. Stop while starting discards; Stop
while recording finishes: both sources stop, both transcribers finish together, volatiles drop, and
the panel stays up as **Stopped** with the final text and a frozen clock. Close — the red button,
⌘W or Escape — finishes a running recording first, then asks if the text is unkept, then discards.

**Copy** writes the plain text through `Paster.copyPlainText`, unmarked, so it enters clipboard
history like any copy. **Save** (⌘S) runs an `NSSavePanel` for a `.md` file and writes the Markdown
atomically; it works mid-recording, and later words make the transcript unkept again. Either one
records the plain text as kept, which is what the close and start questions compare against.

`LiveTranscriptPanel` is a titled, closable, resizable, full-size-content, nonactivating panel at
`.floating`, on every Space and beside full-screen apps, which stays up when Blitz deactivates and
never becomes main. `canBecomeKey` is false until a mouse-down on the panel and false again on
`resignKey`, which also keeps it from inheriting key when the palette or a dialog orders out.
Escape is caught in `sendEvent`; ⌘S and ⌘W come through `performKeyEquivalent`, since a
nonactivating panel never reaches the main menu. `windowShouldClose` hands the close to the
coordinator and returns false.

`LiveTranscriptWindowController.show()` orders the panel front without key. The user owns its frame,
autosaved as `"Live Transcript Window"`; the opening size and the floor are Theme tokens, and an
autosaved frame below the floor is clamped on the way back in. The traffic lights are seated in the
drawn title band the way Notes seats them, with zoom disabled.

The view is Notes' recipe — scrim, glass, the panel corner clip — with a title band drawn by SwiftUI
over a hidden title bar: a drag region, the centred status (a pulsing dot while recording, the phase,
the clock, and the language under them) and a frosted capsule of Stop, Copy and Save with Blitz's
own tooltips. The transcript scrolls under that band through `edgeDissolve()`. Each block shows its
speaker and start; volatile words are dimmed until they settle. The list follows new words until the
reader scrolls up, and follows again once they are back at the end. See
[ui.md](../ui.md#live-transcript-panel).

## Permissions

- **Microphone** is Dictation's grant: `NSMicrophoneUsageDescription` and
  `com.apple.security.device.audio-input`. Enabling asks for it; Start reads it again, asks once if
  it was never decided, and otherwise reports the refusal with **Open System Settings…**. The pane
  shows a warning row while the feature is on and access is not granted, re-read whenever Blitz
  becomes active.
- **System Audio Recording** is `NSAudioCaptureUsageDescription`, raised by the first tap. Since its
  status cannot be read, the Live Transcript pane and the Permissions pane each carry an open-only
  row (`Permissions.openSystemAudioSettings()`, Privacy & Security › Screen & System Audio
  Recording).
- **Speech recognition** authorization is not needed, as for Dictation: `SpeechTranscriber` runs on
  device.

## Where it is reachable from

- **Settings › Live Transcript** — the switch, the microphone and system-audio rows, and the two
  commands, which `SettingsTab.ownedCommands` gives this pane and no other, so `Enable Commands`
  does not reach them.
- **The launcher** — Start or Stop Live Transcript in the Commands section, found by name or by
  their `CommandID.keywords` (record, recording, transcribe, meeting, call), which make them appear
  but never rank them. Each takes an alias, a global shortcut and a `blitz://run/` deep link.
- **Settings › Permissions** — the System Audio Recording row.

## Testing

`live-transcript-test` compiles `Model/` with `AppSettingsKey`, `SettingsFileKey` and
`SettingsBackupCoverage`. It covers volatile replacement and identity, finals, blank results,
interleaving and ties, a moving volatile, emptiness, both exports and the file name in two time
zones, and that the consent key stays out of backups and the settings file. `settings-backup-test`
and `settings-file-test` pin the key out of both too.

Manual, since nothing here can speak or play into the Mac — see
[testing.md](../testing.md#live-transcript): enabling (dialog, microphone grant and denial), a call
with headphones and with speakers (echo cancellation keeps the far side out of You), System Audio
Recording granted and denied, a language whose model is not downloaded, focus staying in the call
app until the panel is clicked, Stop, Copy into clipboard history, Save, the close and start
questions, turning the feature off mid-recording, and quitting mid-recording.

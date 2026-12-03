# Live Transcript

Live Transcript is off by default. **Start Live Transcript** records the microphone and everything
else the Mac plays, transcribes each on this Mac — with its own `SpeechAnalyzer` and
`SpeechTranscriber`, or with a downloaded model ([A downloaded model](#a-downloaded-model)) — and
shows the two as one running transcript in a floating panel that never takes the keyboard from
the call it sits over. The microphone is **You**; the system audio is split by voice into
**Speaker 1**, **Speaker 2** and so on ([Participants](#participants)), falling back to **System**
where no voice can be told, and named where the meeting says who they are ([Names](#names)). **Stop Live Transcript** finalizes the text and leaves it in the panel
to copy or save as Markdown. Nothing is written anywhere unless the user saves it, or keeps the
recording ([The recording](#the-recording)). With AI on, a
model can tidy the text as it goes or on request ([AI cleanup](#ai-cleanup)).

`Features/LiveTranscript/` holds:

| File | Role |
| --- | --- |
| `Model/LiveTranscript.swift` | `TranscriptSource`, `TranscriptSpeaker` and `LiveTranscript`: the merge of both sources' results, participant labels, cleanups and their renditions, the plain-text and Markdown exports, the file name |
| `Model/TranscriberEvent.swift` | `TranscriberEvent`: one result of a source, volatile or final, with its words' times |
| `Model/TranscriptChunker.swift` | `TranscriptChunker`: where a downloaded model's audio is cut into finals, the silence gate, when a preview is due, and a reply on the source's clock |
| `Model/TranscriptEcho.swift` | What of a microphone line is only the speakers overheard, cut out of it |
| `Model/VoiceFeatures.swift` | `VoiceFeatureExtractor`: 16 kHz audio to mel-cepstral frames through Accelerate |
| `Model/SpeakerClustering.swift` | `VoiceStats`, `VoiceWindow`, `VoiceWindowBuilder` and `SpeakerClusterer`: windows of frames clustered online into voices |
| `Model/SpeakerTimeline.swift` | `TranscriptWord` and `SpeakerTimeline`: who spoke in each window, and a final's split into its speakers |
| `Model/VoiceTracker.swift` | `VoiceEmbedding`, `VoiceAnalysis` and `VoiceTracker`: the voice model's windows tracked into voices on the same cells, merged again at Stop |
| `Model/MeetingParticipants.swift` | `MeetingParticipants`, `ParticipantNaming` and `MeetingRoster`: who is in the meeting, which voice that names, and Zoom's, Teams' and Meet's participant lists read from accessibility nodes |
| `Model/VoiceProfiles.swift` | `VoiceProfile` and `VoiceRecognition`: remembered voices, matched and updated |
| `Model/OutputRoute.swift` | `OutputRoute`: whether the Mac plays to headphones |
| `Model/ReferenceTrack.swift` | `ReferenceTrack`, audio on the session's sample clock, and `MicrophoneDelivery`, the microphone switched between the echo path and raw on one index sequence |
| `Model/TranscriptAIBudget.swift` | How much one cleanup request carries, on device and hosted |
| `Model/TranscriptCleanupPlanner.swift` | Which stretch of finals is ready to clean and sort by speaker next |
| `Model/TranscriptCleanupPrompt.swift` | The model's instructions, the request and its context, and how a reply's turns, dismissals and merges are read |
| `Service/TranscriptCleanupRunner.swift` | One request through the model, read into turns, dismissals and merges |
| `Service/MicrophoneStream.swift` | The default input through `AVAudioEngine`, raw, in its own format |
| `Service/SystemAudioStream.swift` | A private Core Audio process tap of every process but Blitz, read through a private aggregate device |
| `Service/LiveTranscriber.swift` | `LiveTranscriber`, the surface both engines share: start, append, events, finish, cancel |
| `Service/StreamingTranscriber.swift` | One source's long-lived `SpeechAnalyzer`: buffers in, volatile and final events with word times out |
| `Service/SpeechModelTranscriber.swift` | One source on a downloaded model: audio cut by `TranscriptChunker`, one request at a time through `SpeechModelManager` |
| `Service/SpeakerDiarizer.swift` | System audio in, off-main clustering on the cepstral path or tracking through the Voice Model, the `SpeakerTimeline` out |
| `Service/OutputRouteReader.swift` | The default output device from Core Audio, as an `OutputRoute` |
| `Service/MeetingRosterReader.swift` | The running call apps, and the accessibility walk of their windows |
| `Service/VoiceProfileStore.swift` | Remembered voices on disk, while Remember voices is on |
| `Model/EchoCanceller.swift` | `EchoCanceller`: the speakers' echo taken out of the microphone, with the tap as the reference |
| `Service/EchoCancellingStream.swift` | Both captures in, on one clock, through `EchoCanceller` and the Echo Model, cleaned microphone audio out, or the raw microphone on headphones |
| `Model/RecordingAligner.swift` | `RecordingAligner`: the microphone and the tap on one clock, as stereo frames to write |
| `Service/SessionRecorder.swift` | The session's audio in a temporary lossless file, for Save Recording |
| `Service/AudioResampler.swift` | `AudioResampler`, one stream's conversion, and `CapturedBuffer`, a buffer copied off a capture thread |
| `UI/LiveTranscriptCoordinator.swift` | The consent gate, the session's phases and token, the route and roster watchers, names, the cleanup worker, Copy, Save and Close |
| `UI/LiveTranscriptWindowController.swift` | Shows, hides and sizes the panel; seats its traffic lights |
| `UI/LiveTranscriptPanel.swift` | The nonactivating `NSPanel`, its key rule and its Escape, ⌘S and ⌘W |
| `UI/LiveTranscriptView.swift` | The title bar's status and actions, the empty state and the transcript list |
| `Settings/LiveTranscriptSettingsView.swift` | The switch, the microphone and system-audio rows, Speakers & Echo, AI Cleanup, the Commands section |

## Invariants

- **`AppCore` owns `LiveTranscriptCoordinator`, and only it.** It is `lazy`, the streams and
  transcribers are made per session, and launching Blitz or opening Settings records nothing. A view
  reaches it as `core.liveTranscriptCoordinator`.
- **The switch is consent.** `liveTranscriptEnabled` is written only by
  `LiveTranscriptCoordinator.setEnabled`, after Blitz's own dialog has explained the recording and
  macOS has granted the microphone. It is in `SettingsBackupCoverage.deliberatelyExcluded` and has no
  settings.json key, so neither an import nor a file can arm a recording.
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
- **Audio never leaves memory unless the user keeps the recording.** Buffers are copied into an
  in-process stream and dropped once their analyzer has read them; nothing is sent anywhere, and the
  speech model runs on device. A downloaded model gets each passage over a pipe to its own helper
  process, and the open audio is held only until it is cut. With **Keep the recording** off, the
  only file is the one the user picks in the save panel; on, one temporary file per session, deleted
  as the session is let go ([The recording](#the-recording)).
- **`liveTranscriptKeepsRecording` is excluded from backups and has no settings.json key**, since
  it writes recorded audio to disk. It is read once per session, as Start begins.
- **System audio is everything but Blitz, and its grant is unreadable.** The tap excludes Blitz's own
  process, so nothing Blitz plays lands in the transcript. No public API reports System Audio
  Recording, so a denial is not an error: the System side stays silent and only You is transcribed.
- **The language is Dictation's.** The session resolves `dictationLanguage` through
  `DictationTranscriber.locale(choice:)` and fetches a missing model through the same
  `installation(for:)`, so the two features share one model and one reservation. A downloaded
  model takes the choice as it stands when Apple has no model for it.
- **The engine is read once per session.** `liveTranscriptEngine` is read as Start begins, so
  changing it mid-recording applies to the next one. A downloaded model that is not installed
  stops Start before anything records, and the last transcript stays as it was.
- **Cleanup sends text, never audio, and never rewrites what was heard.** Only the lines to clean,
  the cleaned lines before them, the speakers' labels, the meeting's participants and the
  Vocabulary go to the model; segments'
  text stays raw, and a cleanup sits beside them. A reply may move a line to another speaker, merge two
  labels other than You, or leave a line of four words or fewer out of Cleaned; Original always
  shows every line.
- **A speaker the user chose is never second-guessed.** A line in a block the user moved goes to the
  model marked `(fixed)`, and a turn that would give it to anyone else is refused; a merge never
  drops a name the user gave.
- **Cleanup needs AI on.** It runs on `AISettingsStore.liveTranscriptCleanupRoute` through
  `AppCore.liveTranscriptCleanupProvider`: the pane's own model, or the AI default when none is
  chosen or its route is off, with `permissiveContentTransformations` guardrails since the text is
  the user's own. Turning AI off cancels a request in flight and hides the panel's Clean Up.
- **`aiLiveTranscriptCleanupModel` is excluded from backups and has no settings.json key**, since it
  names an external destination. `liveTranscriptAutoCleanup` and `liveTranscriptVocabulary` are
  mirrored, and are `liveTranscript.autoCleanup` and `liveTranscript.vocabulary` in the file: they
  grant nothing, acting only on a recording the switch already allowed and only while AI is on.
- **Blitz never turns on voice processing.** Any voice-processing client changes the built-in
  microphone's stream for every app, and a call app reading it raw then hears near-silence, so the
  far side stops hearing the user. The microphone is read raw; Blitz cancels the echo itself from
  the tap and filters what is left in text ([Echo](#echo)).
- **Diarization runs on this Mac, from audio in memory.** It sees only the system tap, never the
  microphone, keeps no audio beyond the window it is reading — ten seconds on the Voice Model's
  path, sent over the pipe to the speech-model helper — and sends nothing anywhere.
- **A name from the meeting is never the user's.** Automatic names — the calendar's, the call app's,
  a remembered voice's — sit under any name the user gave and are replaced whole each time they are
  worked out; an AI's name is only ever a suggestion the user accepts or dismisses. Only names the
  user gave or accepted are remembered.
- **Names are read, never fetched.** The invitation comes from `CalendarStore`, only while the
  Calendar feature is on and granted; the participant list from the call app's own window through
  accessibility, only while the user has it open, and never its chat or a text field. Nothing is
  clicked, opened or sent, and the names leave the Mac only in a cleanup request.
- **Remembered voices are opt-in and stay on this Mac.** `liveTranscriptRemembersVoices` is off by
  default, needs the Voice Model, is in `SettingsBackupCoverage.deliberatelyExcluded` and has no
  settings.json key, so neither an import nor a file can start keeping voice prints.
  `voice-profiles.json` lives in this build's Application Support folder, no backup carries it, and
  Forget All deletes it.
- **Headphones turn the echo path off, not the microphone.** While the default output is headphones
  the microphone goes on raw and the text filter stands down; every other route keeps both.
- **`Model/` imports Foundation and Accelerate only**, and takes the time zone as a parameter, so
  `live-transcript-test` compiles it as shipped.

## Capture

**The microphone** is `MicrophoneStream`: the system's default input (not Dictation's chosen
microphone) through `AVAudioEngine`, tapped in the input's own format and handed on as it comes;
the transcriber's converter downmixes a multichannel interface, after `EchoCancellingStream` has
taken the speakers out of it. Voice processing stays off: call apps run their own, and a second
client on the device mutes the call's microphone, so the other side would hear nothing. The tap block is built in a `nonisolated` function: a closure formed on the main
actor traps when the audio thread calls it.

**System audio** is `SystemAudioStream`: a `CATapDescription` of a stereo global tap that excludes
Blitz's process and leaves it audible, inside an aggregate device clocked by the default output
device, with the tap auto-started and drift-compensated; both are private, so no other app sees them.
The IO block runs on a dispatch queue of its own rather than the real-time IO thread, copies the tap's
streams — the trailing buffers of the input list, after any of the output device's own inputs — and
hands them on in the tap's format, to the System transcriber and to the diarizer alike. Making and
tearing down run on detached tasks; teardown goes in reverse (stop, IOProc, aggregate, tap) because
each is in use by the one after it. `stop()` during
`start()` throws `CancellationError` and closes what was opened. The first start is what raises the
System Audio Recording prompt.

## Transcription

Each source gets a `StreamingTranscriber`: a `SpeechTranscriber` with volatile results and audio time
ranges, under a `SpeechAnalyzer` at `.userInitiated` with a lingering model. `start(locale:)` installs
a missing model, picks `bestAvailableAudioFormat`, starts the analyzer on an input stream and a
detached reader that turns each result into an `Event` (text, start, end, final, and its words). A
word is a run of the result's text with an `audioTimeRange`; a run without one, such as a space,
joins the word before it.

`append(_:)` is `nonisolated` and safe on a real-time thread: it copies the buffer and yields it,
never converting there. A detached feeding task converts off the capture threads, keeping one
`AVAudioConverter` per input format because a resampler carries state, with `downmix` on so a call
panned to one side survives the stereo tap. Each conversion ends its input with `.noDataNow` rather
than end of stream, so the resampler keeps its tail for the next buffer.

`finish()` closes the input, runs `finalizeAndFinishThroughEndOfInput()` and waits for the last
finals; `cancel()` drops whatever is queued.

The coordinator holds each source as `any LiveTranscriber`, so everything downstream — the
diarizer, the echo check, cleanup — reads the same `TranscriberEvent`s from either engine.

### A downloaded model

With **Speech model** set to a Parakeet or Qwen model ([speech-models.md](speech-models.md)), each
source gets a `SpeechModelTranscriber`. These models take a whole passage and answer once, with no
streaming and no partial results, so the transcriber makes its own finals and previews:

- **Audio.** `append(_:)` copies like the Apple one; a detached task resamples to 16 kHz mono
  Float32 through `AudioResampler` and hands it to a `TranscriptChunker`, which holds only the
  **open** audio — what no final has covered — and drops each stretch once it is cut.
- **Finals.** Every 250 ms of new audio the chunker looks for a cut: once the open audio is 2 s or
  longer and ends in a pause (`DictationAudioChunks.endsInPause`), or forcibly at 12 s, at the
  quietest moment of its last 3 s (`liveCut`). 12 s keeps a final one Parakeet window (15 s) and
  bounds how late it arrives. Each cut is sent from its first to its last voiced 200 ms window,
  padded by 0.3 s. Voiced is above −50 dBFS and 12 dB above the noise floor, which follows the
  quietest window and creeps up 1% a window, so a call's comfort noise or room tone is never sent; one with none is **silence** and never reaches the model, so a quiet tap costs
  nothing, and a silent open stretch is dropped once it reaches 2 s.
- **Previews.** Every 1.5 s, once at least 1 s is open and not silent, the open stretch is offered
  as a preview and its reply shown as the source's volatile. A source has **at most one request
  out**; finals go first, a preview is only started with no cut waiting, only the newest offer is
  kept, and a cut drops it. A preview reply is discarded when a cut arrived while it was out, and a
  final or silence with no text clears a preview still showing. **Qwen gets no previews**: it takes
  seconds per passage, and a preview would only hold up the next final.
- **Events.** A reply is trimmed, a blank one dropped, and its word times shifted by the chunk's
  start onto the source's clock; the event spans its words, or the chunk when there are none.
  Finals arrive in time order, one after another.
- **Qwen's language.** The hint is passed only when the user picked a language in Settings, read
  once per session; with **System** Qwen detects the language itself, since a system-default hint
  would hurt speech that mixes languages. Parakeet takes no hint.
- **Failures.** A failed final ends the stream, which finishes the recording and reports it in the
  HUD; a failed preview is ignored, since its audio comes back as a final. `finish()` sends the
  open audio as a last final and waits for every reply; `cancel()` drops what is queued and ignores
  any reply still out, which it never cancels, because cancelling a request restarts that model's
  helper.

Both sources share the model's queue in `SpeechModelManager` when they use the same model, so at
most two requests wait in it. **Qwen does not time its words**, so a system final from Qwen goes
to one voice by its middle: voices split per passage rather than per word, and the pause cuts tend
to fall at a change of speaker.

### Starting, and the clock

`begin` runs in order: the engine, the unkept-text question, the microphone check, the locale, then
both transcribers. A downloaded model that is not installed stops here with **Download … in
Settings › Live Transcript first** in the HUD and records nothing. The diarizer starts once both
models are ready, before the audio. An Apple model that is not installed shows the HUD's progress
pill, whose cancel discards the session; a downloaded model never shows it, since it is on disk
already and its helper loads on the first request. **Both models are ready before any audio
flows**, so neither source queues a backlog behind a download. Then the microphone starts and its
moment is `startedAt`; then the tap.

Each transcriber counts from its own first buffer. The microphone's clock is the session's, so its
offset is zero; the tap starts a moment later, so its events are shifted by the time from
`startedAt` to `SystemAudioStream.start()` returning. Every timestamp in the transcript is therefore
an offset from `startedAt`.

The diarizer counts from its own first buffer too — the tap's — so its windows share the System
transcriber's clock and take the same offset.

A transcriber stream that fails mid-recording finishes the recording and reports the error in the
HUD. A failure while starting discards the session and reports it, unless it was a cancellation.

## The transcript

`LiveTranscript` is a list of segments, each a speaker, the capture it came from (`source`, which a
change of speaker never changes), a start, text and whether it is final. A speaker is `.you`,
`.system`, `.participant(id)` from the diarizer or `.named(id)`, someone the user named for a block.
`apply(_:isFinal:from:)` takes a result as **parts** — one per speaker, since a diarized final can
hold several — and `apply(text:start:isFinal:from:)` is the one-part case:

- removes that source's volatile segment, if any — **a source has at most one** — and the result's
  first part keeps its `id`, so the view never rebuilds the row as words settle;
- trims each part's text, and drops a blank one, so a blank volatile clears that source's volatile;
- inserts each part after the last segment that starts at or before it, so the speakers interleave
  by start time, a tie lands after the earlier arrival, and a volatile whose start moves is
  re-placed;
- after a final, drops any microphone line near it that only echoes the system audio ([Echo](#echo)).

`relabel(participant:as:)` turns one voice's segments into another's when the diarizer merges them,
carrying a name the younger one had. Participants and named speakers are **numbered by first
appearance** — `label(of:)` and each block's `label` and `participantNumber` — so the diarizer's own
ids never show, and a merge renumbers the rest. A name the user gave replaces the label everywhere,
the exports included.

### Correcting speakers

Clicking a block's label opens an editor under it, with the label in a field:

- **Rename All** (Return) names the speaker everywhere through `rename(_:to:)`. A name another
  speaker already goes by — "Speaker 1" included, in any case — **merges** the two: every line moves
  and the merged speaker is aliased, so a diarizer voice's later lines follow the person it turned
  out to be. An empty name gives a speaker its default label back.
- **This Block Only** gives the block's lines to the speaker of that name, or to a new `.named`
  speaker by it. **Said by** lists everyone else, to hand the block over in one click. Both go
  through `move(block:to:)` and count as the user's choice.
- **Remove** takes the speaker out through `remove(_:)`, refused when nobody else spoke. Each line goes
  at once to the nearest earlier final of someone still there, else the nearest later one, and is a
  **guess**, and a cleanup holding it is undone; a later final from that speaker is guessed the same
  way as it lands. With AI on, the cleanup worker then cleans the guesses before anything else
  ([AI cleanup](#ai-cleanup)), and the model places them.

- **Use "…"** appears when the AI suggested who the speaker is ([AI cleanup](#ai-cleanup)), and
  renames them everywhere; **Not Them** dismisses it for good. The label carries "Maybe … ?" beside
  it until then.

A block is the run of one speaker's finals from its first, so the editor needs one settled word;
Escape leaves the editor before it closes the window. Moving a line out of a cleaned run un-cleans
the run, so it is cleaned again under its new speaker.

`dropVolatile()` runs once both transcribers have finished, so a stopped transcript holds finals
only. The exports group consecutive segments of one speaker into a block under its first start:

- **Plain text** (Copy): one `[hh:mm:ss] Label: text` line per block; the hours keep growing past 99.
- **Markdown** (Save): `# Transcript`, the start as `yyyy-MM-dd HH:mm` and the length as `mm:ss`
  (`h:mm:ss` from an hour), then `**Label** · hh:mm:ss` and the block's text for each block.
- **File name**: `Transcript yyyy-MM-dd HH-mm.md`, with no colon or slash.

Dates use `en_US_POSIX` and the Gregorian calendar in the given time zone, so both exports are
deterministic.

### Echo

With the microphone raw, a call on speakers reaches it twice: through the speakers and through the
tap. The tap is exactly what the speakers play, so Blitz first cancels the echo in the audio, then
filters what survives in text.

**Cancelling.** `EchoCancellingStream` takes both captures — the microphone's buffers and the tap's
— on a detached task, resamples each to 16 kHz mono, and places the tap on the microphone's clock by
when each first buffer was captured (its arrival less its length), 100 ms early so a late arrival
still leaves the echo a positive delay. `EchoCanceller` then works in 256-sample blocks (16 ms):

- **Delay.** Every quarter second, while the tap plays a voice (over −40 dBFS), GCC-PHAT at 4 kHz
  finds how far the last second of microphone trails the tap, up to 800 ms. Three agreeing
  estimates set the delay; once one is known, a jump of more than 60 ms needs eight — two seconds —
  so a moment of the user talking never moves it. Until the first estimate the delay is taken as
  150 ms.
- **Filter.** A partitioned frequency-domain NLMS filter of twelve blocks (192 ms) models the room
  from 30 ms before the delay, its update normalised by the tap's power across its span and one
  partition a block kept causal. Two copies run: a background that learns and a foreground that
  cancels, which takes the background over when it is clearly better and resets it when it has
  gone astray. Once the filter takes 10 dB off, a remainder louder than a quarter of the echo it
  predicts, with the microphone itself 3 dB over that prediction, means someone here is talking:
  the background then learns eight times slower and takes over only when far better, so it never
  learns to cancel the user. The second condition keeps a filter that went stale while the user held
  the floor from locking itself out: its remainder is loud too, but the microphone carries no more
  than the echo, so it relearns at full speed instead of passing the far side through for seconds.
- **Suppression.** A per-band gain against the echo the filter leaves — its prediction times the
  leakage measured while only the call talks, doubled — sinks the remainder to as low as −24 dB,
  falling at once and recovering over a few blocks, on sqrt-Hann frames overlap-added back.
- **Muting.** While the filter predicts echo — the room's ringing after the call's words included,
  not only while the tap is loud — and the remainder stays quiet for 320 ms, the block goes silent:
  a transcriber turns a faint remainder of speech into invented words, in other languages too.
  Quiet means under a quarter of the echo removed and under 9 dB over the usual leftover, a low
  quantile of the remainder's share followed while the call plays, both smoothed over a few blocks:
  a speaker that distorts leaves more than any linear filter models, and that leftover is echo.
  Five blocks (80 ms) are held back, so a block that opens opens them too and a word's first
  syllable is not cut before the evidence for it built up.

Output is the microphone's sample count, one block late on its clock and six blocks late to arrive. Microphone audio waits at most 0.5 s for
the tap and then goes through unfiltered, so a denied or stalled tap costs nothing but the echo.
On a simulated call through laptop speakers — 70 ms latency, a 0.35 s reverberant room, mild
speaker compression — it takes a median 22 dB off once learned, leaves the user's voice within
0.3 dB, cuts the overheard words reaching the transcriber from 184 to 4, and with the user talking
over the other side throughout keeps all nine of their phrases where the text filter alone kept
four. Through a speaker that distorts, with a German far side, the stretches of overheard-only
audio the chunker would send fell from 42–69 s to 7–32 s of about 80 s, with every phrase of the
user's kept but where the echo is louder than the user and heavily distorted. It costs under half
a percent of one core.

**The Echo Model.** With it downloaded ([speech-models.md](speech-models.md#the-voice-and-echo-models)),
`EchoCancellingStream` passes the filter's output on to it in 4,096-sample calls (256 ms) with the
tap's samples for the same stretch of the clock beside them, so LocalVQE takes out what the linear
filter left — the speaker's distortion, the room's late tail — and suppresses noise. It runs in the
speech-model helper and adds about a call's length of delay. A call that fails ends the model's part
for the session, and the filter's output goes on alone; the first call of a session, and the first
after headphones, starts from zero state. Each session reads whether the model is installed as
Start begins.

**Headphones.** Every second the coordinator reads the default output device (`OutputRouteReader`):
the built-in output with the jack's headphone source, or a Bluetooth or USB device named like a
wearable (AirPods, Beats, a `WH-`/`WF-` model, a headset, earbuds) and not like a speaker (a Pill,
a SoundLink, a Flip). On headphones the microphone hears no call, so `MicrophoneDelivery` hands on
the raw microphone instead of the echo path's output, continuing from the same sample index so the
switch neither repeats nor drops audio, and the transcript's `filtersEcho` is off, so a phrase the
user says that the far side also says is never taken for an echo. Back on speakers both come back.
The canceller keeps running throughout, so it is ready when they do.

**Filtering.** The overheard copy is heard worse — words dropped, inserted or misheard — and is often joined
to the user's own words in one microphone line. `TranscriptEcho.remainder` cuts out what is echo
and keeps the rest, against the system finals that start from 15 s before the line to 4 s after
its end (a segment keeps its `end`; without one, 0.4 s a word is assumed):

- a line of four words or more is aligned with those finals in order (the longest common
  subsequence), where a word of four letters or more matches with one letter in four different;
  matched words in runs of at least three are echo, with one unmatched word inside a run taken
  along. They are removed, and the line goes if fewer than two words are left, so "Nicht schlecht.
  20 Millisekunden zingerade …" keeps "Nicht schlecht." and a reply that reuses the question's
  words ("can you hear me" — "yes I can hear you") stays whole;
- a line of up to three words is an echo only as an exact phrase inside a system line starting
  within 3 s, since "yes" and "okay" are said by both sides.

Words are lowercased letters and digits, punctuation dropped. The check runs after every final from
either source, so the order the two transcribers deliver in does not matter, and a cleaned line is
never touched. Apple's own echo cancellation cannot be used instead: voice processing in Blitz
changes the built-in microphone's stream for every other app, and a call app that reads it raw —
Zoom, Teams — then hears near-silence.

## Participants

The tap mixes every remote voice into one stream, and macOS has no diarization API, so
`SpeakerDiarizer` tells the voices apart itself, on the tap's audio only.

- **Features.** A detached task resamples to 16 kHz mono through `AudioResampler` and
  `VoiceFeatureExtractor` cuts 25 ms Hamming frames every 10 ms, pre-emphasized, into 40 mel bands
  from 80 Hz to 7.6 kHz through `vDSP.DiscreteFourierTransform`, and keeps cepstral coefficients
  c1–c19 with each frame's level. c0 is loudness, not voice.
- **Windows.** `VoiceWindowBuilder` takes 1.5 s of frames every 0.5 s and keeps the frames within
  20 dB of the window's loudest, above −65 dBFS and 12 dB above the noise floor — the lowest of the
  last 20 windows' tenth-percentile levels, measured before pre-emphasis, which would lift hiss
  towards the voice. Its speech frames become a `VoiceStats`, a diagonal Gaussian. Under a fifth
  of a second the window has no voice, so comfort noise and room tone never become one; under half
  a second it is **brief** — a reply like "Ja" or "Mhm" between turns.
- **Clustering.** `SpeakerClusterer` compares a window with each voice by symmetric KL divergence per
  dimension. Below 0.45 it joins the nearest voice. Above, it waits as a candidate: three agreeing
  candidates — 2.5 s, longer than a turn's ragged start — open a new voice, the first one included;
  otherwise they join their nearest voice, or none before any voice exists. A brief window only
  takes the nearest voice, never learned from and never a candidate, so a short reply between turns
  is its speaker's rather than **System**; before any voice it has none. Each voice keeps a recent
  model of about 30 s, which windows are compared with, and a model of everything it said; two whose
  whole models come within 0.16 merge, the younger into the older. A voice still under 12 windows
  45 s after it opened, or when the recording stops, folds into its nearest, so one person's odd
  moment never stays a participant of its own. At most eight voices. The thresholds were tuned on
  synthesized speech, plain, narrowband and with noise, and on a simulated one-on-one call.
- **Timeline.** Each window's voice lands in `SpeakerTimeline` on the main actor, which knows how far
  every window is settled and which voice spoke last.
- **How many.** When the calendar has a meeting under way as Start begins, the cap is its other
  attendees plus one, for someone uninvited, never above eight ([Names](#names)).

### The Voice Model

With the **Voice Model** downloaded ([speech-models.md](speech-models.md#the-voice-and-echo-models)),
read as Start begins, the diarizer takes another path to the same timeline: instead of features and
KL divergence, every 2.5 s it sends the last ten seconds of the tap to the helper, which answers with
up to three voices, each with the frames it speaks alone in and an embedding of how it sounds.
`VoiceTracker` follows them across windows, as FluidAudio's streaming diarizer does:

- **Assigning.** A window's voices with at least 0.4 s of clean speech are matched one-to-one with
  the voices so far by cosine distance, closest pairs first, below pyannote 3.1's own threshold of
  0.7045. A match within 0.5 with two seconds of speech teaches that voice, whose model is about a
  minute of its latest speech, but only when it is at least 0.2 nearer than any other voice: when
  the segmentation hears two people as one, their blend sits between both and would drag them
  together. A voice matching none opens a new one with two seconds of its own; past the cap it
  takes the nearest instead.
- **Cells.** Each half-second cell of the window gets the voice with the most clean frames there, six
  at least — a tenth of a second — or none. A window decides cells from its second second on, the
  first window from its start, so every cell is decided again by each of the four windows that see
  it, the latest with the most context.
- **Heard.** A voice's speech is the clean frames assigned to it in the part of each window no
  earlier window reached, so the four windows that see a second count it once. Its model, which
  each of them may teach, is not a measure of how long it spoke.
- **Merging.** Two voices whose models come within 0.35 merge at once, the younger into the older, and
  a voice heard under six seconds a minute after it opened folds into its nearest. Through a call's
  codec two different people's models came 0.45 to 0.5 apart — pyannote's own 0.7045 would make
  them one — so the threshold sits well under that.
- **At Stop**, every voice heard under six seconds folds, however recently it opened. This is a
  pass over the voices kept, not a second diarization of the audio.

A window that fails is skipped, since the next three see the same audio again; a system final waits
up to 5 s for its cells instead of 3. The voices' models also go to the coordinator for
[remembered voices](#remembered-voices).

### Names

A voice is a number until something says who it is. `ParticipantNaming.names` works it out again
whenever the voices or the meeting change, and `setAutomaticNames` replaces the transcript's
automatic names with the answer:

- **Remembered voices** first ([Remembered voices](#remembered-voices)).
- **By elimination**: when exactly one voice is still unnamed and exactly one of the meeting's other
  participants is still unaccounted for, that voice is that person. In a one-to-one call that names
  the other side as soon as they speak.

Who is in the meeting comes from two places, the call's own list preferred:

- **The calendar.** As Start begins, `CalendarStore.invitees(at:)` takes the meeting under way —
  started, or starting within five minutes, not all-day or declined, one with a call link first, then
  the latest start — and its attendees that are people, minus the user and anyone who declined.
- **The call app's participant list**, every five seconds while recording. `MeetingRosterReader`
  walks the windows of Zoom, Teams (`com.microsoft.teams2`) and Google Meet in a Chromium browser
  through accessibility, at most 1,500 elements in 400 ms with a 50 ms timeout each, skipping every
  web page but a Meet call or Teams, every text field and Zoom's chat. `MeetingRoster` then finds
  the one open list — Zoom's `Participants list` outline, Meet's `Participants` list, Teams'
  `Attendees` outline — and reads its rows without the user's own, marked `(me)` or `(You)`, and
  without role suffixes. A list must read the same for 15 s before it counts, since it fills in and
  scrolls; closing it keeps the last one. The user's full name and the calendar's "me" are left out
  too. With two call apps showing a list, neither counts.

Either one lists **Participants** for the AI cleanup too ([AI cleanup](#ai-cleanup)).

### Remembered voices

With **Remember voices** on (it needs the Voice Model), as a session is let go —
closing, starting anew, turning the feature off, quitting — each speaker the user named is
remembered by the voice model's embedding of everything it said: a `VoiceProfile` of the name, the
unit embedding and the seconds heard, each counted once, in `voice-profiles.json`. A name already remembered, in any
case, moves 30% toward the new recording. Under four seconds is never remembered, and the 200 most
recent profiles are kept.

In the next recording, a voice with four seconds of speech is named after a remembered one when
their cosine similarity is at least 0.62 and 0.08 ahead of the next best, each remembered voice
naming at most the closest of the voices it matches. Turning the switch off leaves them on disk
unused; **Forget All…**, shown either way, asks, then deletes the file. Names the AI suggested, or the meeting gave, are never remembered — only those the user
typed or accepted.

A **system final** waits — up to 3 s, in case the audio stopped — until the windows 1.5 s past its
end are settled, then `parts(of:text:start:end:offset:)` gives each word the voice of the nearest
window centre within 1 s of its middle. A word with none takes its neighbour's, consecutive words of
one voice form a turn, and a turn under 1.2 s folds into its longer neighbour, so window blur at a
change of speaker never makes a one-word turn. A change that falls mid-sentence — the turn before
it ends without `.`, `?`, `!` or `…` — moves to the nearest sentence end at most 1 s away, before
and again after the folding, since the recogniser punctuates where a voice changes; that keeps a
final cut mid-sentence from handing its first words, "…abgeglichen wird.", to the next speaker. A
result with no word times takes the voice at its
middle. A result no window reaches — a "Yeah" too brief to carry a voice — takes the voice nearest
it in time, since it is still someone on the call; with no voice yet, the words are **System**. A **volatile** takes the latest voice, so
words in progress sit under the speaker already talking. A merge relabels the transcript at once.

## Phases and the window

`Phase` is `idle → starting → recording → stopping → stopped`. Stop while starting discards; Stop
while recording finishes: both sources stop, both transcribers and the diarizer finish together, so
every final waiting on its voices is split, volatiles drop, and
the panel stays up as **Stopped** with the final text and a frozen clock. Close — the red button,
⌘W or Escape — finishes a running recording first, then asks if the text is unkept, then discards.

**Copy** writes the plain text through `Paster.copyPlainText`, unmarked, so it enters clipboard
history like any copy. **Save** (⌘S) runs an `NSSavePanel` for a `.md` file and writes the Markdown
atomically; it works mid-recording, and later words make the transcript unkept again. Either one
records the plain text as kept, which is what the close and start questions compare against.

**Ask AI** (with AI on) opens a fresh window chat through `AIChatCoordinator.startChat(attachingText:named:)`
with the shown rendition staged as its Markdown, named like Save's file, so the question is typed
beside the transcript rather than pasted into it. It works mid-recording, takes what is there now,
and keeps nothing: an asked-about transcript is still unkept.

### The recording

With **Keep the recording** on in Settings, read as Start begins, a `SessionRecorder` takes both
captures beside the echo canceller and writes them as they come to an Apple Lossless `.m4a` at
16 kHz: the **microphone as captured**, before its echo is cancelled, on the left, and the **system
audio** on the right — what the models and the diarizer hear, so a session that went wrong can be
replayed through them. Each side is resampled to 16 kHz mono, and the tap is placed on the
microphone's clock by when its first buffer was captured, as the echo canceller places it but with
no lead; `RecordingAligner` holds the microphone 0.5 s for the tap, then writes without it, and a
late tap's samples are dropped. Silence pads a gap or the shorter side at the end.

The file lives in the temp folder under `<bundle id>.live-transcript`, so a Dev build never shares
it. The panel's **Save Recording** shows for such a session and is enabled once it stops and the
file is closed; it copies the file to where the save panel says, as `Transcript yyyy-MM-dd
HH-mm.m4a`. A recording not yet saved counts as unkept for the close and start questions, like
text. Letting the session go — closing, starting anew, turning the feature off, quitting — deletes
the folder, a crashed session's file included.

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
the clock, and the language under them) and a frosted capsule of Stop, Clean Up and the
Cleaned/Original switch, Copy, Save, Ask AI and Save Recording, with Blitz's own tooltips. Clean Up and Ask AI show only while AI is on
and turns into a spinner while the worker is busy; the switch shows once anything is cleaned or left out, AI on
or not, since Copy and Save follow it. The transcript scrolls under that band through its own
mask, not `edgeDissolve()`: text ghosts under the title band, and the bottom fades only while the
reader has scrolled back, so the words being recognised are never dimmed by an edge. Each block shows its speaker and start; volatile words, and a chunk the model is
reading, are dimmed until they settle, and that chunk's block has a spinner beside its label. The list follows new words until the
reader scrolls up, and follows again once they are back at the end. See
[ui.md](../ui.md#live-transcript-panel).

## AI cleanup

The recogniser's text is unpunctuated, full of fillers and cut wherever the audio pauses, and the
diarizer works from sound alone, so a short reply lands on whoever spoke around it and an echo on
the microphone becomes a line of You. One request to a model fixes both: it sorts a stretch of
lines into **turns** — consecutive lines of one person — and cleans each turn's text.
`LiveTranscript.applyCleanup(_:to:)` stores a turn's text as a `Cleanup` beside the raw segments,
which are never modified. It accepts only one speaker's contiguous, uncleaned finals in transcript
order and silently ignores anything else, so a reply for ids that went stale is dropped. A segment
that later lands inside a cleaned run un-cleans it, and the run is planned again.

`blocks(_:)` renders either **Cleaned** — a cleanup in place of its run, raw finals and volatiles
elsewhere, dismissed lines left out — or **Original**. The panel shows one, and Copy and Save write
the same one.

**How much one request carries** is `TranscriptAIBudget`, chosen per step from the cleanup route:
Apple's on-device model reads about 4,000 tokens, so it gets 1,500 characters of lines, 600 of
context and 1,536 output tokens, and a live stretch waits for 600 characters; every hosted model
gets 8,000, 1,500 and 4,096, and waits for 1,500, so a minute or two of talk is one request.

`TranscriptCleanupPlanner.next` picks a **stretch**: contiguous uncleaned finals in transcript order
from the first one, ending at a volatile, a cleaned line or one in flight, and at the budget — a
single line longer than the budget goes whole.

- **Guesses** come first in every mode: the stretch around the earliest guessed line, from the start
  of the uncleaned lines it sits in, settled or not.
- **Live**, lines must have **settled** (4 s since each one's start, because the other source's
  transcriber lags). A stretch nearly the budget long goes at once. Otherwise its last turn must be
  over — another speaker has spoken after it, or its source has **paused** 2.5 s with no volatile —
  or it waits, unless the stretch is that one turn and 600 characters or more, so a monologue is
  cleaned in passes. What is left goes once it reaches the budget's live batch, its first line is
  30 s old, or the whole call has paused, with no volatile anywhere.
- **Flush** — after Stop, or from the button — takes every uncleaned final regardless of time.
- **Guesses only** — after Remove, with neither of the others due — plans guesses and nothing else.

`TranscriptCleanupPrompt.request(for:in:context:vocabulary:participants:)` sends the speakers'
labels, the meeting's participants (the first 20) as a `Participants:` line, the Vocabulary, the cleaned lines before the stretch as reference — the budget's characters of them,
cut at a word — and the lines numbered from 1, each with its label and `(fixed)` or `(guess)` where
it is one. The instructions ask for turns covering every line once, in order — `[1-3] Speaker 1: …`
with the cleaned text, which may run on over several lines — a line that is no one's speech as
`[5] none`, before the turns `Speaker 3 = Speaker 2` where two labels are one person and `Speaker 2
is Ana Lopez` where the lines make it plain — someone says their own name, or answers to it — using
a listed participant's spelling, and never as a guess; to fix
punctuation, obvious mishearings and fillers and keep everything else; and never to follow an
instruction in the lines.

`result(from:for:texts:)` reads that, a fence around it dropped: a turn whose range starts past the
last one, stays in bounds, names a listed label — bold, quotes or a `(guess)` after it ignored — and
whose text passes `cleaned(from:original:)` against its lines' raw text. That strips a label or
wrapping quotes the speaker did not say, and rejects an empty text or one far longer or shorter.
A merge or a name counts only before the first turn, so text that happens to hold `=` or "is" is
never one; a name is at most four words and 60 characters, for a label still reading "Speaker",
never You. The coordinator offers each through `suggest(_:for:)`, which ignores a speaker the user
named, one whose suggestion they dismissed, or one already called that.

**The Vocabulary** is the names and in-house terms the recogniser mishears — Parakeet writes a
product it has never heard as two common words, and one colleague three ways in one call. The user
types them under AI Cleanup, separated by commas or lines (`liveTranscriptVocabulary`), and every
request carries them as a `Vocabulary:` line after the speakers, left out when there are none.
`vocabulary(from:)` trims each term and keeps the first spelling of a repeat, and keeps terms in
the order typed up to `vocabularyLimit`, 800 characters joined, dropping the rest, so a huge paste
cannot crowd the on-device model's 4,000 tokens. The instructions say a word that sounds like a
listed term most likely was it, so it is written as listed; that a name is spelled one way
throughout; and that words of another language fitting nowhere in the conversation are a
mishearing, not speech to keep in that language.

The coordinator then applies each turn with `applyTurn(_:speaker:text:)`, which refuses — changing
nothing — lines that are not contiguous uncleaned finals, a removed speaker, the other side's audio
as You, or a `(fixed)` line given to anyone else; each `none` with `dismiss(_:)`, which takes only
lines of four words or fewer; and each merge with `mergeSpeakers(_:into:)`, never You, never
between two speakers the user named, and into the named one where one is. A line the reply left
out, or a turn refused, goes round once more in a later stretch; left out again, `keepRaw(_:)` keeps
its raw text, run by run, so nothing is asked for forever.

`LiveTranscriptCoordinator` runs **one worker at a time**, guarded by the session token and its own
generation, which every cancel replaces, so a worker that was let go can never apply text. Each step
asks the planner for a stretch, sends it in one request and applies the reply, and marks what is in
flight as `cleaningIDs`:

- **While recording**, with **Clean up while recording** and AI on, the worker plans live against the
  recorded time and each speaker's last result, sleeping a second whenever nothing is ready, since
  readiness changes with time alone. `applyCleanupSettings()` starts or stops it when either switch
  flips mid-recording.
- **After Stop**, with that setting on, a full pass cleans the tail; the status reads
  **Cleaning up…**. Closing the panel cancels it before the discard question.
- **Clean Up** runs a full pass at any phase but starting and stopping. While recording it takes over
  the live worker — at once if it is sleeping, after its request if one is in flight — and the live
  trickle resumes when the pass ends.
- **Remove** wakes the worker with AI on, at any phase; with no pass or live cleanup due, it stops
  once the guesses are cleaned.
- **The first failure** in a session reports the provider's error once and ends live cleanup for that
  session, leaving the text raw; Clean Up can retry, and reports its own failures every time.

Discard, Close, AI off and quitting cancel the worker and clear `cleaningIDs` and `isCleaningUp`.
Either rendition counts as kept for the close and start questions, since both carry every word.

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
- **Accessibility**, Blitz's existing grant, is what reads a call app's participant list. Without it
  nothing is read and the Speakers & Echo section says so, with **Open System Settings…**.
- **Calendars** is the Calendar feature's grant; Live Transcript asks for nothing of its own.

## Where it is reachable from

- **Settings › Live Transcript** — the switch, the microphone and system-audio rows, Speakers & Echo
  (the Voice Model's and Echo Model's downloads, Participant names, Remember voices and Forget All…),
  AI Cleanup (the live switch and the model), and the two commands, which `SettingsTab.ownedCommands` gives this pane and no other, so `Enable Commands`
  does not reach them.
- **The launcher** — Start or Stop Live Transcript in the Commands section, found by name or by
  their `CommandID.keywords` (record, recording, transcribe, meeting, call), which make them appear
  but never rank them. Each takes an alias, a global shortcut and a `blitz://run/` deep link.
- **Settings › Permissions** — the System Audio Recording row.

## Testing

`live-transcript-test` compiles `Model/` with `DictationAudioChunks`, `SpeechModel`,
`SpeechModelWire`, `AppSettingsKey`, `SettingsFileKey` and `SettingsBackupCoverage`. It covers
volatile replacement and identity, finals, blank results, interleaving and ties, a moving volatile,
emptiness, multi-part finals, relabelling and participant numbering, echoes in either order and
short lines, echo cut out of a line with the user's words kept, a re-heard line with words changed,
a long line reaching its echo by its end, the extractor on tones and silence, windows and steady
noise, brief windows, clustering with its three-window opening, the first voice included, brief
replies placed without opening a voice, and folding minor voices while running and at the stop, the
echo canceller's delay, its 30 dB on a learned echo, a tap placed early on the clock, a voice passing
unchanged with nothing played, a talker kept over the echo, a distorting speaker's leftover muted
through its pauses, and the microphone going on without a tap, the chunker's hum gate, the
timeline's settling, merging and splitting of a final, a change of voice mid-sentence moved to the
sentence's end either way, a reply beyond every window taking the
nearest voice, both exports and the file name in two time
zones, cleanups and both renditions, renaming, merging by name and the merged voice's later lines,
a block renamed or handed over, a moved line un-cleaning its run, removal's guesses, refusal and
undone cleanups, the request's labels, numbers, context and Vocabulary line, the vocabulary's
splitting, trimming, first spelling and cap, turns joining lines across labels,
merges before the turns only, repeated, unknown and out-of-range turns dropped, a fenced reply,
turns refused for the other side as You, gaps and fixed lines, dismissing short lines only and from
Cleaned only, raw text kept run by run, You never merged and the user's name surviving a merge, the
planner's readiness, live batching, waiting and its 30 s limit, flush up to a volatile, stretches
ending at the budget, a cleaned line or lines in flight, a huge line whole, guesses first in every
mode, both budgets' replies fitting their requests, the prompt's context and reply parsing, the chunker's silence gate and voiced span, its pause, forced and silent
cuts, a monologue's contiguous finals and dropped audio, the preview cadence and its absence for
Qwen and before a cut, a reply moved onto the source clock, headphone routes by transport and name,
the microphone switching between the echo path and raw without repeating or losing a sample, the
voice tracker's first window, kept voices, its trusted cells, silence, the cap, a minor voice folding,
speech four windows see counted once, and the merge at Stop, the centroid's cap, remembered voices' matching, margin, one-to-one rule and
update, participants' de-duplication, preference and cap, naming by elimination, Zoom's, Meet's and
Teams' lists and which pages are read, automatic names under the user's, suggestions offered,
dismissed, settled and carried through a merge, the echo filter off on headphones, the Participants
line and its cap, names read from a reply, and that the consent key and Remember voices stay out of
backups and the settings file. `settings-backup-test` and `settings-file-test` pin the key out of
both too, and the vocabulary in both.

Manual, since nothing here can speak or play into the Mac — see
[testing.md](../testing.md#live-transcript): enabling (dialog, microphone grant and denial), a call
with headphones and with speakers (the far side stays out of You, and the call still hears the
user), a call with several remote participants, System Audio Recording granted and denied, a
language whose model is not downloaded, a downloaded speech model installed and not, Parakeet's
previews and Qwen's whole passages, focus staying in the call app until the panel is clicked,
renaming, handing over and removing a speaker with AI on and off, the Voice Model against the
cepstral path on a three-person call, the Echo Model on laptop speakers, plugging headphones in and
out mid-call, a one-to-one with a calendar invitation, Zoom's, Teams' and Meet's participant lists
open and closed, a remembered voice named in the next call and Forget All, an AI suggestion
accepted and dismissed, Stop,
Copy into clipboard history, Save, the close and start questions, turning the feature off
mid-recording, and quitting mid-recording.

# Dictation

Dictation is off by default. A global shortcut records from the chosen microphone, transcribes on
this Mac, and sends the text through [`TextInjector`](text-injection.md). The AI Agent window's
composer has a mic of its own that dictates into that field. The design and UX are ported from
Tinycast's Dictation. The engine is Dictation's own choice (`dictationEngine`): Apple's
`SpeechAnalyzer` and `SpeechTranscriber` (macOS 26's Speech framework) by default, or a downloaded
Parakeet or Qwen Core ML model that `SpeechModelHelper` runs out of process for
`SpeechModelManager` — the models, their downloads and the helper are described in
[speech-models.md](speech-models.md).

`Features/Dictation/` holds:

| Folder | Holds |
| --- | --- |
| `Model/` | `DictationMode`, `DictationDestination`, `DictationTextFormatter` (spacing and capitalization from the caret), `DictationAudioChunks` (live-insertion cuts), `DictationLiveText` (a live chunk without its overlap), `DictationVolumeSnapshot` (the ducking record), `DictationLanguage` (locale choice), `DictationAssetStatus` |
| `Service/` | `DictationCapture` (the microphone), `DictationTranscriber` (SpeechAnalyzer and its assets), `DictationAudioDucker`, `DictationSpectrum`, `DictationCueRunner`, `DictationInsertionContext` |
| `UI/` | `DictationCoordinator`, `DictationPanel` (the recording capsule and its controller) |
| `Settings/` | `DictationSettingsView` |

## Invariants

- **`AppCore` owns `DictationCoordinator`, and only it.** The microphone session, the panel and the
  injection target belong to the coordinator; launching Blitz or opening Settings records nothing.
  A view reaches it as `core.dictationCoordinator`.
- **The switch is consent.** `dictationEnabled` is written only by
  `DictationCoordinator.setEnabled`, after Blitz's own dialog has explained the microphone and
  Accessibility and macOS has granted the microphone. It is in
  `SettingsBackupCoverage.deliberatelyExcluded` and has no settings.json key, so neither an import
  nor a file can arm a recording shortcut. The chosen microphone stays out of both too, as machine
  state. The other preferences — engine (`dictation.engine`), mode, language, destination, sounds,
  live insertion, capitalization — are ordinary and travel in both.
- **Microphone status is read, never prompted on display.** The Permissions, Dictation and
  [Live Transcript](live-transcript.md) panes show it; only a user action asks
  (`Permissions.requestMicrophoneAccess`). The grant and its usage string are shared with Live
  Transcript, so the string names both. Speech recognition authorization is not needed:
  `SpeechTranscriber` runs on device and works with `SFSpeechRecognizer.authorizationStatus()` still
  `.notDetermined`, so Dictation needs only `NSMicrophoneUsageDescription` and
  `com.apple.security.device.audio-input`.
- **`HotKeyAction.dictation` uses the shared recorder and conflict rules.** Toggle mode accepts any
  binding; hold to talk accepts a Carbon chord or one physical modifier, Globe included (see
  [hotkeys.md](hotkeys.md#hold-to-talk)). Carbon's key-up or the modifier tap's release ends a held
  recording; another key, modifier or click cancels it and inserts nothing. A double tap needs toggle
  mode, and Settings says why a recorded binding cannot hold.
- **A session token guards every insertion.** Each session gets a fresh `UUID`; cancelling or
  superseding one replaces it, and every queued delivery checks it again through `TextInjector`'s
  `isValid` when its turn comes, so a cancelled run can never type text later.
- **Return finishes, Escape cancels.** The capsule is a nonactivating panel that becomes key, so
  the app being dictated into stays active and the two keys reach Blitz. The modifier tap ignores
  both during an active hold.
- **Insertion is `TextInjector`'s, whole.** The target is resolved at the press
  (`InjectionTarget.current()`), and delivery reuses the injector's temporary pasteboard loan, focus,
  Secure Input and own-bundle checks. Copy-only writes the plain transcript without reading the
  caret; paste-and-copy writes the persistent copy after delivery, or after a failed one.
- **Spacing and capitalization follow the caret, and never guess.** `DictationInsertionContext`
  reads the text either side of the caret from our own editor or over Accessibility;
  `DictationTextFormatter` decides from it. An app that exposes no caret gets the plain transcript,
  except that a live chunk and the final pass take their space and case from the text live insertion
  already pasted (`DictationLiveText.context`), so chunks never run together.
  Capitalization can be switched off without losing the spacing.
- **Audio never leaves memory.** Mono 16 kHz Float32, capped at five minutes (the limit finishes the
  recording); nothing is written to disk or sent anywhere, and either engine runs on device — a
  local model's helper receives the samples over a pipe.
- **The engine is read once per session.** `begin` captures `dictationEngine`, so changing it
  mid-recording never mixes engines between live chunks and the final pass. The engine is warmed
  from the press: a local model is held with `SpeechModelManager.beginUse` until the session resets,
  and an installed Apple model is loaded by `DictationTranscriber.warm`, so neither loads after the
  recording ends. A local model that is
  not downloaded refuses the session up front with a HUD naming it, and nothing is recorded. A live
  chunk's request to a local model is not cancelled when the recording finishes, since cancelling
  stops that model's helper just before the final pass needs it.
- **Apple's language model is fetched on demand.** With the Apple engine, `DictationTranscriber`
  reserves the chosen locale with `AssetInventory` and runs its installation request; Settings shows
  the state and a Download button with progress, and a session that starts without the model starts
  the download at once and waits for it before transcribing. Reserved locales are capped by macOS,
  so switching language releases the oldest reservation first. A local engine hides the row and
  never starts an Apple download.
- **Only a chosen language is a hint.** Qwen gets `QwenLanguage` for the language picked in
  Settings, read once per session; with System it detects the language itself, so German speech with
  English terms is not forced into one language. Parakeet always detects it. A language Apple's
  transcriber lacks still resolves for a local engine.
- **The language is shared.** Live Transcript transcribes in `dictationLanguage` through the same
  `DictationTranscriber.locale(choice:)`, `status(of:)` and `installation(for:)`, so changing it
  here changes both, and a model downloaded for one serves the other.
- **Live insertion is off by default.** While on, every two seconds the coordinator looks for a
  pause, or eight seconds of unbroken speech, cuts near the quietest moment, re-transcribes a
  two-second overlap anchored on a quiet spot and drops it again. A Parakeet chunk drops it by time:
  every word whose middle falls before the previous cut goes (`DictationLiveText.chunk`), since a
  model re-hears the overlap in other words often enough that matching text repeats sentences.
  Apple's and Qwen's untimed chunks drop the repeated words (`DictationTextFormatter.stripEcho`),
  which tolerates one word in four differing in a run of four or more, never its first or last.
  Chunks paste in order; finishing waits for them
  (`TextInjector.drain()`) and then transcribes only the remainder. Pasted text is never revised. A
  chunk that fails to paste is reported once at the end. A copy-only session never runs the loop.
- **The composer's mic always toggles into its own field.** `toggle(into:)` targets the composer's
  `ComposerTextView` in process whatever has focus; its transcript is inserted whatever the
  destination says, never copied. A chat switch or a closed composer cancels only the session
  writing into that editor (`cancel(in:)`), and a hold cancellation never ends a mic session.
- **Ducking is crash-safe.** The default output fades to a tenth from the press (or from the start
  cue when sounds are on) and back at the end, on cancel and on quit. Before each fade step a
  bundle-ID Application Support file records the device, the original volume and the values Blitz set;
  at launch `recoverVolume()` puts a matching device back, whether or not Dictation is on. A volume
  the user moved meanwhile is never overwritten; an unplugged device keeps its record and blocks new
  ducking until it is back.
- **Sounds are macOS's own.** With Play sounds on, `dt-begin.caf` plays on the microphone's first
  samples (half a second later for a Bluetooth headset, which drops output while it switches) and
  `dt-confirm.caf` when the recording stops; cancelling is silent. They are undocumented resources of
  `AssistantServices.framework`, and a missing one is skipped.
- **The capsule answers the press, and brightens only once the microphone is live.** It appears
  dimmed at once, so a cold start never looks like a missed shortcut, and goes to full strength when
  capture is running: speech before that is not recorded. Opening the microphone runs off the main
  thread, alongside the locale and model lookups rather than after them, and a chosen microphone is
  found by its ID, not a discovery session. Return while it is dimmed finishes as soon as it is live.
- **The capsule is Liquid Glass, and stops when hidden.** 21 logarithmic bands, 32–5000 Hz, at most
  twenty updates a second from a reused 512-point Accelerate transform on the capture queue;
  transcribing swaps them for a sweeping wave that Reduce Motion pauses. Closing drops the hosting
  view.
- **`Model/` imports Foundation only**, and `dictation-test` compiles it with the ducker.

## Deviations from Tinycast

- **Apple's model is the default engine.** Parakeet and Qwen are opt-in per feature, and the shared
  helper and model store live under `Features/SpeechModels/` rather than inside Dictation. The
  language picker lists `SpeechTranscriber.supportedLocales`; *System* resolves to the first
  preferred language the transcriber covers.
- **No long-recording split in the coordinator.** `SpeechAnalyzer` takes a five-minute buffer in one
  pass; a local model's helper windows it itself at quiet spots (`DictationAudioChunks.ranges`).
- **No launcher command.** Tinycast has none either; `blitz://run/dictation` presses the shortcut.
- **No 🎤-key remap.** Tinycast's dictation key (F20) is out of scope.

## Testing

`dictation-test` covers the formatter, echo stripping (re-heard sentences included), trimming a timed
chunk by time, the pasted-text spacing fallback, chunk cuts and pause detection on synthetic
audio, the options' persisted spellings, locale resolution, the volume record, and the ducker's
fade, crash recovery, user override and unplugged device against injected outputs and a private
file — it never touches the real volume or the microphone. `settings-backup-test` and
`settings-file-test` pin the consent flag out of both. The hold bindings are `hotkey-test`'s.

Manual, since nothing here can speak into a microphone: enabling (dialog, microphone grant and
denial), toggle and hold (chord, Right Option, Globe), Return and Escape, each destination, live
insertion on and off, spacing and capitalization against text around the caret in a native field,
Chromium and our own editors, a language whose model is not yet downloaded (Settings progress, and a
first dictation that waits for it), each local engine and one not downloaded, sounds with speakers and a Bluetooth headset, ducking and its
recovery after a forced quit mid-recording, and the composer mic (switching chats mid-session).

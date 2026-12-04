# Speech models

Dictation and Live Transcript each pick a **speech engine** in their own Settings pane: **Apple**,
the `SpeechAnalyzer` model built into macOS and the default, or one of four models Blitz downloads and
runs itself — **Parakeet · Redux**, **Parakeet · Ultra**, **Qwen · 0.6B** and **Qwen · 1.7B**. The two
choices are independent, so Dictation can use Parakeet while Live Transcript stays on Apple's.
Live Transcript can also download two models that recognise no speech: the **Voice Model**, which
tells a call's voices apart, and the **Echo Model**, which takes the speakers out of the microphone
([The voice and echo models](#the-voice-and-echo-models)). Neither is an engine.

The engine is ported from Tinycast's Dictation: the same pinned Core ML conversions, adapters and
helper process, with the protocol extended to return word times and the store turned into a manager
that serves two features at once. Recognition uses Apple's Core ML and Accelerate only; no model is
bundled and no package is added.

`Features/SpeechModels/` holds:

| File | Role |
| --- | --- |
| `Model/SpeechEngine.swift` | `SpeechEngine`: Apple or one of the models, as each feature's setting stores it |
| `Model/SpeechModel.swift` | `SpeechModel`: each model's repository, pinned revision, files, size and Parakeet tensor details; `isRecognizer` is false for the voice and echo models |
| `Model/QwenLanguage.swift` | The language hints Qwen accepts, matched from a locale |
| `Model/SpeechModelWire.swift` | The pipe protocol: a request's `Job`, responses, transcriptions with timed words, a window's voices, echo-free samples, failures |
| `Model/ParakeetWords.swift` | Parakeet's emitted pieces joined into timed words |
| `Service/SpeechModelManager.swift` | Installed models, the one download, a helper per model, request queues, idle release |
| `Service/SpeechModelWorker.swift` | One running `SpeechModelHelper` and the framed exchange with it |
| `Service/SpeechModelDownloader.swift` | A model's files from Hugging Face, staged, size- and SHA-256-checked, published atomically |
| `Helper/` | `SpeechModelHelper`: the `@main` loop, `ParakeetRecognizer`, `QwenRecognizer`, `VoiceSegmenter`, `EchoRemover`, `SpeechMel`, `SpeechTokenizer`, `SpeechTensor` |
| `UI/SpeechModelCoordinator.swift` | Settings' download, cancel and remove, with the HUD and the remove question |
| `Settings/SpeechEngineSection.swift` | The Speech Model section both panes show: the engine picker and the chosen model's download row; `SpeechModelDownloadRow`, which Live Transcript's Speakers & Echo section shows too |

## Invariants

- **`AppCore` owns `SpeechModelManager` and `SpeechModelCoordinator`, and only it.** Both are lazy;
  listing installed models is the only work on first use, and no helper starts until a feature
  records or transcribes. Dictation and Live Transcript are handed the manager; Settings reaches the coordinator.
- **Core ML never loads in the app.** Model loading, features and decoding run in
  `Contents/Helpers/SpeechModelHelper`, a command-line tool target built from `Helper/` plus the
  Foundation-only files it shares (`SpeechModel`, `SpeechModelWire`, `QwenLanguage`, `ParakeetWords`,
  `DictationAudioChunks`, `PipeFraming`). The app target excludes `Helper/`.
- **One helper per model, one request at a time each.** A request to a model waits behind that
  model's earlier ones instead of being refused, so Live Transcript's two sources and Dictation can
  share a model. Two models run in two helpers. Cancelling an in-flight request terminates its helper,
  and a failed one is dropped too; the next request starts a fresh one, reloading the model.
- **A minute idle releases a model.** Once a model has no request pending and no use held, its helper
  quits after `idleRelease` (60 s), returning its memory. Removing a model stops its helper first;
  quitting Blitz terminates every helper.
- **A recording loads its model up front.** `beginUse` starts the helper with a `load` request and
  holds the model until `endUse`, so a reload — over a second for Parakeet · Ultra once its files
  have left memory, far longer if macOS has purged the Neural Engine cache — runs while the user
  speaks, not after.
- **Audio stays in memory.** Samples cross the pipe as raw Float32 after a JSON frame, at most five
  minutes of 16 kHz mono; nothing is written to disk or sent anywhere. Frames are bounded at 512 KB, room
  for five minutes of timed words, a window's three voices, or an echo call's 4,096 samples.
- **A request says what it is.** `Request.job` is `transcribe`, `voices`, `echo` or `load`, and each
  model answers only its own: a recogniser refuses `voices`, and so on, so a mix-up fails rather than
  answering nonsense. Only an echo request reads `resets`; a `load` carries no samples and only loads.
- **Downloads follow the networked-feature rule.** `SpeechModelDownloader` uses a private
  `.ephemeral` session with `urlCache = nil`. Each model names its repository and full revision; the
  file list comes from the Hugging Face tree API at that revision, every file's size must match it,
  large files must match their SHA-256, and only a complete staging folder is moved into place. A
  lock file stops two downloads into one cache, and stale staging folders from a crash are removed.
  One download runs at a time; cancelling or quitting publishes nothing.
- **Models live in this build's cache.** `AppPaths.caches()/SpeechModels/<folder>`, keyed by the
  bundle id like everything else, so `Blitz Dev` never shares models with an installed copy.
- **The engine settings grant nothing.** `dictationEngine` and `liveTranscriptEngine` are ordinary
  preferences, mirrored as `dictation.engine` and `liveTranscript.engine` and carried by backups. A
  feature whose chosen model is not downloaded says so when it starts and records nothing.
- **`Model/` imports Foundation only**, so `speech-models-test` compiles it as shipped.

## The models

| Engine | Source | Size | Languages | Word times |
| --- | --- | --- | --- | --- |
| Parakeet · Redux | `FluidInference/parakeet-redux-coreml` | ~220 MB | 25 | yes |
| Parakeet · Ultra | `FluidInference/parakeet-ultra-coreml` | ~632 MB | 25 | yes |
| Qwen · 0.6B | `UniMocha/Qwen3-ASR-0.6B-CoreML-INT8` | ~940 MB | 30 and 22 Chinese dialects | no |
| Qwen · 1.7B | `UniMocha/Qwen3-ASR-1.7B-CoreML-INT8` | ~2.35 GB | 30 and 22 Chinese dialects | no |

Qwen's tokenizer files come from `Qwen/Qwen3-ASR-0.6B` at a pinned revision. Licences are in
[NOTICE.md](../../NOTICE.md).

**Parakeet** is a TDT transducer: a preprocessor, an encoder, an LSTM decoder and a joint network.
Audio goes in 15 s windows, split at the quietest 200 ms of the window's last three seconds
(`DictationAudioChunks.ranges`). Redux's 2-bit encoder runs on CPU and GPU, since the Neural Engine
takes minutes to compile it the first time; everything else prefers the Neural Engine. Each emitted
piece is stamped with its encoder frame, 80 ms apart, and `ParakeetWords` joins pieces into words: a
piece opening with `▁` starts one, which ends where the next starts or 0.3 s after its last piece.
Parakeet takes no language hint and detects among its 25 itself.

**Qwen3-ASR** is an audio encoder in front of a language model, run in 30 s windows with its own
128-band mel features and byte-level BPE tokenizer. It takes a language picked in the feature's
Settings as a hint when `QwenLanguage` knows it; with System it detects the language itself, which
suits speech that mixes languages. It returns text without word times, so Live
Transcript attributes a Qwen passage to one voice as a whole.

### The voice and echo models

| Model | Source | Size | Files |
| --- | --- | --- | --- |
| Voice Model | `FluidInference/speaker-diarization-coreml` | ~13 MB | `pyannote_segmentation.mlmodelc`, `wespeaker_v2.mlmodelc` |
| Echo Model | `FluidInference/localvqe-coreml` | ~20 MB | `localvqe-v1.3-4.8M-256ms.mlmodelc` |

**The Voice Model** is pyannote's segmentation 3.0 and WeSpeaker's ResNet34 embedding, the pair
FluidAudio's streaming diarizer runs. `VoiceSegmenter` takes up to ten seconds of 16 kHz audio,
looping a shorter stretch to fill the model's fixed 160,000 samples, and reads the segmentation's 589
frames of seven powerset classes — nobody, one of three voices, or two at once. A voice's **clean**
frames are those where it speaks alone; with ten or more, the audio of just those frames, end to
end and looped to ten seconds, goes to the embedding model in slot 0, fully masked, and its
256-number embedding comes back normalised, else none does. The rest of the window stays out because
the embedding normalises its features over all it is given, and a call's digital silence between
turns would skew that until the speaker sounds like no one heard so far. Both prefer the
Neural Engine. The reply is up to three voices, each its clean frames and embedding; what is done
with them is Live Transcript's ([live-transcript.md](live-transcript.md#participants)).

**The Echo Model** is LocalVQE 1.3, a 4.8 M-parameter streaming echo canceller and noise suppressor
derived from DeepVQE. `EchoRemover` runs it on the CPU, which the model is tuned for, in calls of
4,096 samples (256 ms) of microphone and as many of what the speakers played, carrying the model's
`in_*`/`out_*` recurrent state from one call to the next as FluidAudio's stream does; `resets` starts
a recording from zero state, and a failed call resets it too. Its output trails its input by one hop.

## Settings

`SpeechEngineSection` sits in the Dictation pane above Language and in the Live Transcript pane under
its switch. Its picker lists the five engines, never the voice or echo model; under it, Apple shows its one-line summary and a model
shows a row with its summary, size and languages and Download, or Installed with Remove, which asks
first. A running download replaces the row with its name, Cancel, a bar and the bytes so far; picking
another model meanwhile leaves it running, and that model's Download waits. The coordinator reports a
finished download and a failed one in the HUD and says nothing about a cancelled one.

## Testing

`speech-models-test` compiles `Model/`, `Service/`, `DictationAudioChunks`, `PipeFraming`,
`ProcessExit` and `AppPaths`. It covers the catalog, engines, language hints, the protocol's
round-trip and frame bound, `PipeFraming`, Parakeet's word joining, audio windows, and the manager and
worker end to end against the harness itself re-run as a stand-in helper: a missing model, installed
detection, Qwen's hint and Parakeet without one, a helper per model, queued requests, the voice and
echo jobs and their sample check, a failure that drops its helper and the fresh one after, removal
and release. It pins the six models, that only the four recognisers are engines, and that a
window's voices and an echo call's samples fit a frame. No real model runs in the suite.

Manual: see [testing.md](../testing.md#speech-models) — downloads and removal, all four models on
short and long audio, both features on different models at once, idle release in Activity Monitor,
and the helper's signature and slices in Release.

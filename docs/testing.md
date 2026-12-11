# Testing and verification

How to check that a change holds up. Blitz has no XCTest target and no UI tests: the automated half
is a set of standalone harnesses, and the manual half is the sweep at the bottom of this file.

## Definition of done

The mechanical bar, in one place so it cannot drift. All five pass before a change is finished.

| Check | Command |
| --- | --- |
| The harnesses | `./Scripts/run-tests.sh` |
| Lint | `./Scripts/lint.sh` |
| Pure-layer purity | `grep -rln 'import AppKit\|import SwiftUI\|import Cocoa' Blitz/Features/*/Model/` |
| A clean build | `xcodebuild … -configuration Debug -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO`, zero **new** warnings |
| Docs still true | any doc your change made wrong, fixed in the same commit |

Every item is on you, run locally. The repository's one workflow, `.github/workflows/release.yml`,
builds, signs, notarizes and publishes each push to `main` ([release.md](release.md)); it runs
neither the harnesses nor lint. CodeRabbit reviews each PR, but it is a reviewer, not a gate. Each
item is expanded below; the manual sweep at the end of this file is the sixth, judged by what you
touched.

## The harnesses

```sh
./Scripts/run-tests.sh              # all of them
./Scripts/run-tests.sh calc-test    # just one, while iterating
```

The suite runs in parallel, `hw.ncpu` harnesses at a time; `BLITZ_TEST_JOBS=1` runs them one at a
time. Each result is numbered against the total and shows its run and compile time, a quiet stretch
names the harnesses still running, and a harness that runs longer than `BLITZ_TEST_TIMEOUT` seconds
(default 300) is killed and reported as timed out. Parallelism is safe
because each harness already roots its scratch state somewhere of its own — a UUID-suffixed
`temporaryDirectory`, a `UserDefaults(suiteName:)`, or `NSPasteboard.withUniqueName()` — and a new
harness must keep doing that rather than reach for a fixed path.

The binaries, logs and pass/fail markers land in the checkout's own `.build/harness/` (gitignored),
so worktrees running the suite at the same time never overwrite each other's builds or results.

Two consequences worth knowing. Status lines arrive in **completion order**, not the order the `run`
lines are written; and a failing harness's compiler diagnostics or assertion output are replayed
together at the bottom, under its name, rather than streamed where they happened. That is deliberate:
a compiler diagnostic is far longer than `PIPE_BUF`, so eleven workers streaming at once would
interleave into nonsense.

A `run` line takes two optional markers before the harness name. `-O` compiles that harness optimised,
which is worth it only where the run dominates the compile — `raycast-test` spends 47 seconds in
scrypt at `-Onone` and one second at `-O`. `slow` dispatches it in the first wave, so the longest
harnesses are not still running after everything else has finished.

The script is the **only** place the harness set is written down. Nothing runs it for you, so run it
before you open a PR. Adding a harness means adding one `run` line.

Each harness compiles the **shipped sources** it guards rather than a copy of them, which is what makes
the pure-layer boundary real: a harness that stops *compiling* means AppKit or SwiftUI has leaked into a
`Model/` folder, or an effect has leaked into a decision. That is a more common failure than a broken
assertion, and it is the more important one.

A harness also runs in your own login session against the real system, with no sandbox and no fixture
world, so it must never mutate state the machine shares with the apps you use. `NSPasteboard.general`
is the trap: a running Blitz records every write to it as a genuine copy, so a fixture left there
lands in clipboard history looking like something the user copied. So `notes-editor-test` never
calls the native `copy:`/`cut:`/`paste:` actions; it drives the `writeSelection(to:types:)` and
`readSelection(from:)` primitives those actions delegate to, against
`NSPasteboard.withUniqueName()`. Same AppKit path, no shared side effect. `pasteboard-test` is the
second case, and it is why `ClipboardManager.fileURLs(on:volatileRoots:)` and `Paster.write(_:store:to:)`
each take the thing they act on as a parameter: a seam that exists so the harness never has to reach
for the shared board. Its scratch tree lives under `temporaryDirectory`, which is itself a volatile
root, so the cases about *reading* files inject an empty root list and the one case about durability
is the one that runs against the shipped roots. Both file URL and legacy filename boards also cover
the capture cap, exact ordering, rejected prefixes, duplicates and symlinks using private fixtures.
The reader cases add the limit boundaries, the predicate call counts and modern/legacy precedence.
Note that macOS synthesizes `public.file-url` items for any `NSFilenamesPboardType` write, so a
legacy fixture still exercises the modern representation and the fallback branch stays unreached.
`command-escape-tap-test` is the same rule for input: it shadows `CGEvent.tapCreate` and `tapEnable`
with module-local fakes over private ports, so it drives the shipped worker thread — dispatch while
main is blocked, timeout recovery, stale actions, cancelled installs, teardown — without ever
installing a system-wide event tap.

Never join a compile to its run with `&&` in a `set -e` script. `set -e` is specified to ignore a
failing command in a non-final AND-OR list member, so `swiftc … && /tmp/x` swallows a compile error and
the script sails on, reporting success over a harness that never compiled. `run-tests.sh` keeps the
two steps separate and records both kinds of failure.

### What to run when

`./Scripts/run-tests.sh <name>` runs one harness by its exact name. The `run` lines in
`Scripts/run-tests.sh` are the only list of harnesses and of the shipped sources each one compiles,
so the line itself says what a harness guards. A few test files are compiled into another harness
rather than run on their own: `ext-fetch-test` and `ext-menu-bar-test` run inside `ext-test`, and
`ext-list-key-test` inside `ext-form-test`.

While iterating, run the harnesses for the area you touched; the full suite still runs before a PR.

| Touching | Run |
| --- | --- |
| launcher search and ranking | `fuzz-test` — **a new ranking complaint is a new case in its `denseIndex`** — plus `ranking-test`, `scopes-test`, `query-history-test`, `favorites-test`, `app-installation-test` (the mixed favorites order), `fallback-test`, `app-name-test` |
| the palette shell and shared views | `palette-*`, `compact-bar-test`, `command-escape-tap-test`, `action-menu-search-test`, `hover-arming-test`, `scroll-reveal-test`, `keyboard-focus-test`, `ascii-layout-test`, `interface-size-test`, `appearance-test`, `redaction-test`, `callout-test` |
| icons | `icon-cache-test`, `entry-icon-test`, `ext-icon-test` |
| clipboard | `clipboard-*`, `paste-sequence-test`, `pasteboard-test`, `personal-tool-test` |
| file search and screenshots | `file-search-*`, `screenshot-test` |
| navigation | `menu-search-test`, `window-switch-test` |
| window management, layouts and rooms | `window-*`, `space-gesture-test`, `mac-tool-test` |
| calculator, calendar, reminders, contacts | `calc-test`, `calendar-test`, `reminders-test`, `contacts-test`, `personal-tool-test` |
| emoji and dictionary | `emoji-*`, `dictionary-test` |
| hotkeys and deeplinks | `hotkey-test`, `hid-key-mapping-test`, `deeplink-test` |
| system actions and dialogs | `system-action-test`, `volume-test`, `microphone-mute-test`, `dialog-draft-test`, `mac-tool-test` |
| notes and snippets | `notes-*`, `snippets-test`, `personal-tool-test` |
| dictation | `dictation-test`, plus `hotkey-test` for hold to talk and `settings-*` for its keys |
| live transcript | `live-transcript-test`, plus `settings-*` for its consent key |
| downloaded speech models | `speech-models-test`, plus `dictation-test` and `live-transcript-test` for each feature's use |
| quicklinks, Apple Shortcuts, custom commands, uninstall | `quicklink-*`, `apple-shortcut-test`, `mac-tool-test`, `personal-tool-test`, `custom-command-test`, `uninstall-*` |
| AI, the agent, Quick Actions and MCP | `ai-*`, `agent-policy-test`, `agent-wait-test`, `chat-markdown-test`, `syntax-highlight-test`, `codex-turn-test`, `installed-ai-test`, `apple-intelligence-test`, `shell-tool-test`, `file-tool-test`, `web-fetch-test`, `session-tool-test`, `mac-tool-test`, `personal-tool-test`, `memory-test`, `quick-action-test`, `text-diff-test`, `mcp-*` |
| extensions and Raycast import | `ext-*`, `symbols-test`, `raycast-test` |
| settings, backup and the settings file | `settings-*`, `backup-archive-test`, `window-file-test` |
| updates and onboarding | `updates-test`, `update-check-test`, `onboarding-test` |

The subprocess harnesses bring their own stub servers from `Tests/ai-fixtures/`: `codex-stub.js`
(`codex-turn-test`), `installed-cli-stub.js` (`installed-ai-test`) and `mcp-stub.js`
(`mcp-stdio-test`) are each copied into a scratch directory and put in front of PATH so the locator
finds them the way it would find a real one. Both read fd 0 synchronously rather than through a stream —
`codex-stub.js` stalls mid-turn on purpose, and an event loop would read the next line while it is
still holding — and both write with `fs.writeSync`, so a reply is on the pipe before a mode that
exits does. `installed-cli-stub.js` reads the same way for the one turn shape that answers back:
Claude's consent channel is a reply on stdin in the middle of a turn, so the stub has to be sitting
on the pipe when it arrives.

`mcp-oauth-test` starts `Tests/ai-fixtures/mcp-oauth-stub.js` on a port the kernel picks (it prints
`ready <port>`) and binds the single-use callback through `MCPOAuthListener(port:)` on another free
port, never the shipped `4962`. A fixed port is the same mistake as a fixed path: concurrent runs
from two checkouts would fail each other, and a sign-in in a running Blitz would fail the harness.
Its Keychain scope is unique to each run and removed on completion. `ext-fetch-test` (inside
`ext-test`) serves its requests from `Tests/ext-fixtures/http-server.js`, and its Unix-socket ones
from `Tests/ext-fixtures/unix-server.js` on a socket path unique to each run.

`clipboard-thumbnail-test` plays `ClipboardTextHelper` with a shell script written to its scratch
directory, which reads the source first and writes the copy last, as the real helper does. Against
the real store it checks that a remove or a clear mid-copy leaves no copy, that same-named JPEG and
PNG copies stay apart, that a timeout or a cancel frees the queue, and that a failed or unreadable
copy falls back to the original.

`clipboard-text-test` runs `ClipboardTextIndexer` at `.userInitiated` through its `priority:`
parameter, because under the parallel suite macOS starves the shipped `.background` QoS for tens of
seconds at a time. Its scheduler checks wait for completion signals, not a deadline:
`waitUntilStopped()` returns once the queue has drained and the loop has exited, and the fake
`canRun` and extractor record into a `Tally` the harness can await. A wait that never finishes is
reported by line after 60 seconds, instead of surfacing only as the runner's timeout. A harness
that drives any other `.background` loop should do the same.

A harness that passed before a change passes after it. There is no "I'll fix it next commit" and no
commenting out a case. If a change genuinely invalidates an assertion, the assertion is rewritten in the
same commit with the reason in the message.

### Purity checks

The layering rule reduces to one grep, and it must return nothing:

```sh
grep -rln 'import AppKit\|import SwiftUI\|import Cocoa' Blitz/Features/*/Model/
```

Beyond the imports, these pure files take their environment as parameters so that their harnesses can
control it. Nothing checks that mechanically, so keep it when touching one:

- `Calculator/Model/` takes its clock via `now`/`calendar`, its rates via `rates` and its
  separators via `format`
- `Uninstall/Model/`'s deciding half receives directory **names** and a `PathFacts`, never URLs
- `HotKeys/Model/DoubleTap*` take the clock as a parameter
- `WindowManagement/Model/` touches no `NSScreen` and makes no AX call, layouts included
- `Features/PaletteRowIndex.swift` imports Foundation alone, despite living under `Features/`
- `Quicklinks/Model/` is handed the home directory rather than reading it
- `FileSearch/Model/` is handed the home directory rather than reading it
- `Screenshots/Model/` is handed the home directory, the capture location and the filesystem's
  answers rather than reading them
- `LiveTranscript/Model/` takes the time zone its exports print in

## Build checks

A clean build is part of the bar; nothing builds the app for you, so this is on you.

```sh
xcodegen generate                 # only after editing project.yml
xcodebuild build -project Blitz.xcodeproj -scheme Blitz -configuration Debug \
  -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO
xcodebuild build -project Blitz.xcodeproj -scheme Blitz -configuration Release \
  -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO
find ~/Library/Developer/Xcode/DerivedData -name "Blitz*.app" -maxdepth 6 -print -quit
```

- `-skipPackagePluginValidation` is not optional: without it a command-line build refuses SwiftTerm's
  build plugin ([development.md](development.md#build--run)).
- Zero **new** warnings. Pre-existing ones are not your problem; new ones are.
- No `@unchecked Sendable`, `nonisolated(unsafe)` or `assumeIsolated` added without a stated reason.
- The type-checker did not time out. `LauncherList.rows` already carries an explicit annotation for
  this reason; the fix for a timeout is an annotation, not a restructure.

### Lint

```sh
./Scripts/lint.sh
```

SwiftLint owns the rules that catch defects; errors block, warnings do not. It does not check
comments — the comment rules in [standards.md](standards.md#comments) are on the author, and its one
length rule, `line_length`, warns at 130. The formatter, `./Scripts/format.sh`, is separate and not
part of the bar; see [development.md](development.md#formatting).

The script then runs `Scripts/check-settings-search.js`, one check SwiftLint can't: every
`SettingsAnchor` must be claimed by a section, and every row in `SettingsSearchCatalog` must be
marked by a `SettingsRowTitle`. Either gap compiles and reads fine, and fails only at runtime as a
search result that navigates and then sits there.

## Performance measurement

`Platform/Signposts.swift` emits intervals on the `de.fa-krug.blitz.perf` subsystem: `AppCore.init`
(the whole construction, which `BlitzApp.body` triggers before `applicationDidFinishLaunching`),
`AppCore.start`, `AppIndex.scan`, `AppIndex.rank`, `PaletteWindowController.show`,
`UninstallScanner.discover` and `UninstallScanner.measure`, `FileSearchService.search`, `ScreenshotService.search`,
`ContactsStore.fetch` and `Notes.search`. Open the Time Profiler or `os_signpost` instrument in
Instruments and filter to that subsystem; nothing needs recompiling.

**Profile a launch from a renamed copy.** `xctrace record --launch` handed `Blitz Dev.app` profiles
whichever `Blitz Dev` LaunchServices has registered — typically Xcode's own DerivedData build — and
leaves that process running. Copy the app, rename its executable and `CFBundleExecutable`, give it a
bundle id of its own, re-sign it ad hoc (`codesign --force --deep --sign -`), check the process path
in `xctrace export --toc`, and pass preferences as `-key value` arguments. `AppCore.init` can begin
before the recorder does, so its interval sometimes arrives as an `End` alone; Time Profiler samples
miss time blocked in XPC, which only System Trace's `syscall` table shows.

**The palette benchmark** drives a real palette and needs no Accessibility grant, so it runs with the
screen locked. `Scripts/palette-benchmark/run.sh build <name>` keeps an optimized dev-channel build of
the checkout as `<name>`; `compare` injects `driver.m` into each named build, summons through the app
delegate's URL entry point, posts real key events into the panel and records how long the main run
loop stays awake per action, then prints the median of every run, interleaved across builds:

```sh
Scripts/palette-benchmark/run.sh build before      # on the base commit
Scripts/palette-benchmark/run.sh build after       # on the change
BLITZ_BENCH_ARGS="-compactMode NO -popToRootTimeout 0" \
    Scripts/palette-benchmark/run.sh compare launcher 3 before after
```

`launcher` types, deletes, steps and closes; `modes` summons Clipboard History and the emoji picker;
`scroll` runs the selection 30–40 rows down each. `extension` opens the two commands of
`Scripts/palette-benchmark/extension/` — 600 GitLab-shaped rows, one filtered by the extension through
a throttled `onSearchTextChange`, one by Blitz — then types, deletes, steps, scrolls and opens ⌘K,
and ends with ⌘K in the launcher for comparison; `run.sh` installs it into the dev channel first,
and it needs `-extensionsEnabled YES` in `BLITZ_BENCH_ARGS`. An extension's keys get a 1.5 s window,
since its answer arrives after `throttle` and its own thread. `BLITZ_BENCH_ARGS` reaches the app's argument domain,
which overrides the dev channel's own preferences for the run without writing them. Every action also
emits a `palette-benchmark` Points of Interest interval, so a Time Profiler recording attached to the
process (`xctrace record --attach <pid>`) can be cut down to one kind of action. Another process
already holding ktrace — a second recording, say — leaves the trace with no samples.

None of the benchmarks below join the suite, so each is registered in `run-tests.sh` as `run index`
instead: `--index` hands it editor flags without queueing it, and without that entry nothing in the
file resolves. Keep the entry's source list matching the command beside it.

Run the real Spotlight-backed file-search benchmark separately from the deterministic harnesses:

```sh
swiftc -O -swift-version 6 Blitz/Platform/Signposts.swift \
    Blitz/Features/Launcher/Model/SearchRelevance.swift \
    Blitz/Features/FileSearch/Model/*.swift \
    Blitz/Features/FileSearch/Service/FileSearchService.swift \
    Tests/file-search-performance.swift -o /tmp/file-search-performance
/tmp/file-search-performance
```

Every query runs twice: once on the shipped rules and once with five extra user patterns, so the output
says what the ignore list itself costs rather than only what Spotlight does.

The calculator benchmark is deterministic — an injected clock, calendar and rate table — so it is a
timing harness rather than an assertion one, and stays out of `run-tests.sh` for that reason:

```sh
swiftc -O -swift-version 6 Blitz/Features/Calculator/Model/*.swift \
    Tests/calc-performance.swift -o /tmp/calc-performance
/tmp/calc-performance          # µs per query, by grammar
/tmp/calc-performance --probe  # every answer as JSON, to diff two builds
/tmp/calc-performance --cold "10kg to lb"   # first query, including catalog decode
```

`Tests/text-diff-performance.swift` is the same shape for `TextDiffEngine`: build it with `-O`
against the engine, pass a token count, a workload (`dense`, `sparse`, `equal`, `empty`) and an
iteration count for timings, or `--probe` to diff every chunk between two builds.

`Tests/clipboard-file-performance.swift` measures file capture with private pasteboards and temporary
fixtures. It reports wall and process CPU time as JSON for modern and legacy formats, including
32/1,000/10,000 durable files, rejected-input controls and an uncapped-reader control that guards
the attachment path against the bounded reader it delegates to. Compare three fresh processes
per build with identical `-O` settings:

```sh
swiftc -O -swift-version 6 Blitz/Platform/{PasteboardFiles,PasteboardSensitivity}.swift \
    Blitz/Features/Clipboard/Model/{ClipboardStore,ClipboardRichFormat,ClipboardFilter,ClipboardFileKind,ColorValue,ColorFormat,ColorSpaces}.swift \
    Blitz/Platform/Images/ImageDerivative.swift \
    Blitz/Features/Clipboard/Service/ClipboardManager.swift \
    Tests/clipboard-file-performance.swift -o /tmp/clipboard-file-performance
/tmp/clipboard-file-performance
```

`Tests/clipboard-thumbnail-performance.swift` draws 10 image rows at once, then 10 previews one by
one, as Clipboard History does, and prints the times with the footprint and its peak as JSON.
`--fixtures` writes 10 seeded synthetic Display P3 screenshots up to 3456 × 2234, so no real
clipboard is needed. `--original` decodes the blobs as before the copies existed; `--copies` makes
and reads the `ImageDerivative` copies, so its first run measures a first view and later runs every
other one. The helper must sit at `Contents/Helpers` beside the benchmark:

```sh
D=/tmp/clipboard-thumbnail-performance; mkdir -p $D/Contents/Helpers
swiftc -O -swift-version 6 -parse-as-library \
    Blitz/Features/Clipboard/Service/{ClipboardTextExtractor,ClipboardTextHelper}.swift \
    -o $D/Contents/Helpers/ClipboardTextHelper
swiftc -O -swift-version 6 Blitz/Platform/ProcessExit.swift \
    Blitz/Platform/Images/{ImageThumbnail,ImageDerivative,ThumbnailCache}.swift \
    Tests/clipboard-thumbnail-performance.swift -o $D/clipboard-thumbnail-performance
$D/clipboard-thumbnail-performance /tmp/ctp --fixtures
$D/clipboard-thumbnail-performance /tmp/ctp --original
$D/clipboard-thumbnail-performance /tmp/ctp --copies
```

`Tests/emoji-search-performance.swift` times uncached queries, typing prefixes and memo hits against
the loaded catalog, with process RSS and footprint as JSON; `--names` also lists every catalog name
missing from its own top five results, and `--languages fr,ja` loads those keyword packs first (run it
from the repo root):

```sh
swiftc -O -swift-version 6 Blitz/Features/Emoji/Model/{EmojiCatalog,EmojiData.generated}.swift \
    Blitz/Features/Emoji/Service/{EmojiIndex,FrequentEmojiStore}.swift \
    Blitz/Features/Launcher/Model/SearchRelevance.swift Blitz/Platform/{AppPaths,Memo}.swift \
    Tests/emoji-search-performance.swift -o /tmp/emoji-search-performance
/tmp/emoji-search-performance --names
/tmp/emoji-search-performance --languages fr,ja
```

`Tests/notes-editor-performance.swift` installs a 100,000-character note in a real rendered editor and
prints, as JSON, the median over 30 runs of the install with its full restyle, one typed character at
the end, middle and start, and a caret move between distant lines. The budget is 150 ms, 8 ms (end and
middle) and 4 ms:

```sh
N=Blitz/Features/Notes
swiftc -O -swift-version 6 Blitz/Platform/{Signposts,Appearance,NotificationToken}.swift \
    Blitz/DesignSystem/{Theme,InterfaceMetrics}.swift \
    Blitz/Features/TextInjection/Service/InjectableTextView.swift \
    $N/Model/{NoteDocument,NoteMarkdown,NoteMarkdownParser,NoteInlineScanner}.swift \
    $N/Model/{NoteEditPlan,NoteEditAction,NoteFormatting,NoteMarkdownEditing,NoteRevealPolicy}.swift \
    $N/UI/{NoteMarkdownTypography,NoteBlockDecoration,NoteMarkdownStyler,NoteMarkdownRenderer}.swift \
    $N/UI/{NoteCheckboxGeometry,NoteBlockLayoutFragment,NoteLayoutFragmentProvider}.swift \
    $N/UI/{NoteTextViewEditing,NoteTextView,NoteEditorView}.swift \
    Tests/notes-editor-performance.swift -o /tmp/notes-editor-performance
/tmp/notes-editor-performance
```

`Tests/ext-performance.swift` times the extension engine where a large list strains it: booting a
fresh runtime, a one-row update of a 1,000-row list (the JS commit, the hop to the main actor, and the
decode of a whole commit against a delta), local filtering per keystroke with and without the
per-tree search index, and the main-actor share of a 1 MB and a 5 MB storage flush. It compiles the
engine sources `ext-test` does — `X` in `run-tests.sh`, read from there so the list stays single —
and `EXT_PERF_ROWS` changes the list size. Timings swing with machine load, so compare two builds
back to back rather than against numbers quoted elsewhere:

```sh
E=Blitz/Features/Extensions L=Blitz/Features/Launcher/Model
eval "$(sed -n '/^X="/,/"$/p' Scripts/run-tests.sh)"
swiftc -O -swift-version 6 -parse-as-library $X Tests/ext-performance.swift -o /tmp/ext-performance
codesign -f -s - -o runtime --entitlements Blitz/Blitz.entitlements /tmp/ext-performance
/tmp/ext-performance
```

The `codesign` line matters: JavaScriptCore compiles nothing without `allow-jit`, and JS then runs
about 15× slower than in the app. The same goes for timing a real extension through `ext-test`.

`Tests/chat-markdown-performance.swift` streams a 20 KB reply from `Tests/chat-markdown-fixture.swift`
— headings, lists, code in five languages, inline and display math, tables and quotes — in
16-character updates, about what `AIChatState` flushes every 40 ms, and prints the mean cost of an
update at a quarter, half, three quarters and all of it, split into parse, render and layout. `full`
parses, renders and lays out the whole reply at every update, as the text view did before
`MarkdownStream` and `ChatMarkdownRenderCache`; `cached` runs the same three steps through them;
`view` drives the shipped `ChatSelectableTextView`, its Copy stubbed off the shared pasteboard,
handed the raw reply as the transcript hands it, so its `render` holds the choices split and the
parse. `--chunk` and `--sections` change the reply, and `--incremental-only` skips the two-minute
`full` pass:

```sh
A=Blitz/Features/AI
swiftc -O -swift-version 6 Blitz/Platform/Appearance.swift Blitz/DesignSystem/{Theme,InterfaceMetrics}.swift \
    Blitz/Features/Settings/InterfaceSize.swift $A/Model/*.swift \
    $A/UI/{ChatTextHighlight,ChatMarkdownRenderer,ChatMarkdownRenderCache,ChatMarkdownText}.swift \
    $A/UI/{MathAttachmentCell,MathBox,MathFont,MathLayoutEngine}.swift \
    Tests/chat-markdown-fixture.swift Tests/chat-markdown-performance.swift -o /tmp/chat-markdown-performance
/tmp/chat-markdown-performance
```

`Signposts.interval` owns an explicit `defer` around the wrapped work on purpose. The obvious spelling
leaks the interval when the work throws, because the `.end` emit is skipped on the throw path and the
instrument then shows an interval that never closes.

Measure before optimising, and measure the same way twice. For cold launch: quit fully, relaunch, time
it three times, take the median.

### Recorded baselines

Measured on `main`. Useful as orders of magnitude, not as contracts.

| | Value |
| --- | --- |
| Resident memory | 40–80 MB in normal use; the hard ceiling is 100 MB |
| `SettingsPaneScanner` warm scan | 0.014 ms (16.5 ms cold), 52 panes |
| The harness suite | ~15 s wall clock, 11-way parallel; ~98 s serial |
| `palette-selection-test` | 111,684 assertions — a tripwire: a change in this count means the row-order model moved |
| `SnippetKeywordPolicy` match | 7 µs/keystroke at 50 keywords, 59 µs at 1,000 — the `lowercased()` is 0.09 µs of it |
| `ClipboardStore.pinnedItems` | 27–127 µs per uncached search, 1,000-row window — no cache earns its invalidation yet |
| A streaming reply's update, at 20 KB | 0.5 ms through `MarkdownStream` and `ChatMarkdownRenderCache`, 64–89 ms whole; 0.95 ms in the view, its `ChatChoicesStream` split 0.04 ms (3.3 ms whole). At 78 KB the split and parse are unchanged, the render and layout reach 1.6 and 0.65 ms |
| Rendered Notes editor, 100,000 characters | 30 ms install and full restyle; 7.5, 5.9 and 3.3 ms per character typed at the end, middle and start (5.2, 3.1 and 0.6 ms with rendering off); 0.6 ms per caret move |
| `count items of trash` | 5,000 ms against a cold Finder on an *empty* Trash, 110 ms warm — why AppleScript is detached |
| Palette summon, main thread busy (`palette-benchmark`, compact off, Pop to Root immediate) | 60 ms the first after launch; then 23 ms launcher, 52 ms clipboard, 52 ms emoji (a screen swap mounts the list); a close 17 ms untouched, 26 ms after moving, 38–42 ms from clipboard or emoji, which Pop to Root swaps back to the launcher off screen |
| Palette keystroke, main thread busy (same) | 25 ms the first letter, 20 ms each one after, 21 ms a backspace; 32 ms the first letter in compact mode, which grows the panel; an arrow step 13–14 ms in the launcher, 16–17 ms in clipboard and emoji |
| Launch, main thread (Debug channel at `-O`, AI on, 33 MB chat history half past retention, 5,000 clips) | `AppCore.init` 13–16 ms; main thread on-CPU ~210 ms over the first 12 s, no SQLite on main |

Allocation counts are not recorded. The signposts are in place, so they can be taken from `main`
whenever a change makes it worth knowing.

## Manual regression sweep

There is no UI test suite, so this is it. Run the core sweep for any change that touches the palette;
run the scoped section for whatever feature you touched. Budget about five minutes plus three per
section.

Run against the **Debug channel** (`Blitz Dev.app`, `de.fa-krug.blitz.dev`). It has its own prefs,
caches, TCC grants and login item, so this cannot disturb an installed copy.

### Core

- Palette hotkey opens the launcher; pressing it again closes it; Escape clears a non-empty query,
  then hides on a second press; clicking away closes it
- Search a mode command (Clipboard History, Search Emoji, Search Quicklinks, Search Files, Quick AI)
  and run it: Escape returns to the launcher **with the query still typed and the row still
  selected**, and the next press clears it. The same screen from its own global hotkey hides the
  palette instead, and shows its own header icon rather than a back chevron
- ⌘⎋ from any depth lands on an empty root search with the window still open — **must be checked on
  a real keyboard**: macOS claims the chord, so `CommandEscapeTap` is the only thing that delivers it
  and it needs Accessibility granted to the running build. With the palette closed, ⌘⎋ still does
  whatever macOS does with it. With a menu or dialog open over the palette, ⌘⎋ passes through;
  once it is dismissed, the palette chord works again
- A bare ⌫ in an empty field walks the same path Escape does
- General ▸ Escape Key Behavior set to `Close window and pop to root`: Escape on any screen closes
  the window, and reopening lands on the root search whatever Pop to Root Search says
- Compact mode: Escape at the expanded launcher root clears the text, then collapses, then closes,
  under both Escape preferences
- Reopening focuses the search field with an empty query, in the same position and at the same size
- Compact mode: typing expands it, and the search bar does **not** shift vertically during the swap
- Compact mode: a round button per enabled configured shortcut beads out of the capsule on summon;
  ←/→ walk Search and the buttons without wrapping, ↓ expands Search or opens the selected button, ↵
  opens only a button, and typing, pasting or clicking Search returns to Search. Show Notes opens its
  own window
- Compact mode: with an argument field focused on an expanded row, ←/→ at the text's ends still walk
  the Tab ring, and ← / → with text typed move the caret
- Appearance ▸ Compact Shortcuts: add, replace, remove and reorder zero to four shortcuts, in Light
  and Dark; the section disappears while Expanded is the window mode. Turning a feature off hides
  its button without losing its position, and Settings marks it Off in the list and lists it under
  Off in both menus
- A fresh install opens compact, with Clipboard History and Search Emoji & Symbols on the bar
- With a CJK IME: the placeholder clears as soon as composition starts and the composing text never
  overlaps it; cancelling composition brings the placeholder back, and the list filters only once the
  candidate is committed — check on a second summon too, where first responder never moved
- Typing filters instantly; ↑/↓ move the highlight and scroll it into view without yanking the list
- ⌃N/⌃P move the highlight as ↓/↑ do; ⌃F/⌃B step compact shortcuts or the emoji grid's selection,
  and the caret elsewhere
- The highlight always sits on the row the footer pill describes
- With a calculation typed, the calculator card is first and is selected first
- ⌘↵ on a number, unit or money card puts the answer in the search bar with the caret after it, so
  ` * 2` typed straight away extends it — from ⌘K too; a date or time card offers neither
- With macOS set to a decimal-comma region (Italian), `2,3 + 1,5` answers `3,8`, `max(2,5; 3)`
  answers `3`, and ↵ pastes `3,8`; General ▸ Calculator ▸ Number format `English` restores `2.3 + 1.5`
  and re-renders past Calculator History in the chosen format
- Section headers appear in order: Favorites, Applications, System Settings, Quicklinks, Snippets,
  System Actions, Window Management, Custom Commands, Commands
- `snippets` lists the whole Snippets section; `window` lists its ranked matches under Results with
  the best on ↵, then the rest of Window Management and Window Layouts under their headers; ⌘↓
  jumps from Results to the first of those sections
- With a non-ASCII input source active, ⌘K opens Actions; ↑/↓ move it, ↵ activates, Escape closes it
- In either ⌘K Actions panel, typing filters immediately in the bottom search band without changing
  the palette query; sections survive filtering, **No Results** is centred, and no dissolve covers the
  last row. The native caret blinks; mouse drag and ⌘A select text; ←/→ move through it; ↑/↓ still
  move the menu highlight. Escape clears a non-empty query, then closes the menu on the next press
- The bottom-left app menu also searches from its bottom band; every header menu — including Emoji
  categories, File Search filters and extension dropdowns — searches from its top band
- A long menu opens with unchanged row insets; while scrolling, rows can reach the panel edges
- A click in the palette but outside its menu closes only the menu; a click outside the palette
  closes both, regardless of the menu query; the next summon accepts typing immediately
- Click the menu's search field, pause, then dismiss by clicking the other footer control: the next
  click opens that control's menu once and leaves it open, even when the clicks form a double click.
  A right click on a row while a menu is open closes the menu without opening one on the row
- Footer menus are about 30pt wider; their row hover keeps the shared 10pt menu-row corner
- Tab toggles launcher ↔ clipboard; bare Backspace on an empty query backs out of a sub-screen
- Launching an app focuses it; escaping the palette returns focus to the app you came from
- Paste from clipboard history lands in that app, not in Blitz
- No flash, flicker or reflow on open, and row metrics unchanged

### Clipboard

- A copy appears at the top within about a second; an image copy records a thumbnail
- After a minute untouched, a copy summoned straight away is already at the top of the history
- Search is correct both under and over three characters
- The type filter searches from its top band, retains its active checkmark when matched, and shows
  centred **No Results** without changing the clipboard query; its native field supports selection
- ⌘. pins and the highlight follows the row into Pinned; ⌘⌫ deletes
- With enough pins to fill the list, opening it — the first show after launch too — highlights the
  newest clip, centred with pins above; clearing a query or the filter lands there again
- ⌃X deletes the selected entry and ⌃⇧X clears the history, from the list and from an open ⌘K menu
- ⌃⇧X asks first, through Blitz's own dialog; Cancel and Esc both leave every entry in place
- ↵ pastes as plain text into the previous app: a text entry as typed, a file entry as its path
  rather than the file; ⌘↵ pastes with formatting, ⌃⌘↵ copies, ⌥↵ pastes without closing the palette
- An image entry's ↵ still pastes the image and its ⌘K menu has no plain row
- Default action ▸ Paste: ↵ pastes, ⌘↵ copies, ⌃⌘↵ pastes plain
- ⇧⌘T on an image row and on an image-file row copies the recognized text, and the ⌘K menu carries
  the same Copy Text row
- The "Reading text…" progress pill appears while the helper runs and is replaced by the outcome:
  **Copied text**, or **No text found** when nothing was recognized
- Copy Text on a vanished row reports by kind — "That file has moved or been deleted." for a
  referenced file, "That image is no longer available." for a pruned blob
- Copy Text works with clipboard text search off: the helper is bundled either way
- Copying something else while "Reading text…" shows leaves that copy on the pasteboard, and the
  pill says **Clipboard changed, text not copied**
- A tall phone screenshot and a full-width Retina screenshot copy each line once, whole, in order
- A copy from an excluded app (Settings ▸ Clipboard ▸ Disabled Applications) is **not** recorded,
  even when ⌘Tab follows the ⌘C at once
- Password-manager copies are still not recorded
- Off (Settings ▸ Clipboard ▸ Enable Clipboard History): nothing new is recorded, the launcher rows
  and their shortcuts are gone, the menu-bar row is gone, and Tab rings straight past the screen
- Off then on again: existing clips come back; Clear history erases them while it is still off
- Paste Sequentially, bound to a shortcut: copy A, B, C, and three presses paste C, B, A into
  the field in front; a fourth says **Nothing left to paste**; a new copy or a minute's pause
  starts over from the newest; the history's order is unchanged afterwards; holding the shortcut
  or double-pressing it fast never pastes one entry twice
- A text, link, image and file row each drag into another app; a click still selects, a double
  click still pastes, and a right click still opens ⌘K
- With Read Clipboard History on Ask, a chat asking what you copied lists text, images by size and
  files by path, newest first; nothing copied in an app on the ignore list appears

### Launcher and icons

- Every installed app appears; Settings panes appear under System Settings; running apps show the dot
- Icons render with no placeholder flash on reopen, and Settings ▸ Applications scrolls without hitching,
  even with the scrollbar thumb dragged from end to end in under a second
- A row in Settings ▸ Applications, System Settings, System Actions, Commands, Apple Shortcuts or
  Quicklinks opens its page; an alias or shortcut set there shows as a badge on the row, a hidden or
  disabled item dims its row, and Back scrolls the list to the row again
- Configure Command (⇧⌘,) on any of those items opens its page directly
- An app removed since the last open drops out after a reopen
- Learned ranking still surfaces your habitual result for a short query
- ↑ in an empty field (compact bar included) recalls the last search acted on, a further ↑ steps
  older, ↓ steps back newer to an empty field, and ↑ after editing the recalled query moves through
  the list instead
- Quit and relaunch: ↑ still recalls; a query run through Run Shell Command never appears; with
  Remember search history off, `launcher-history.json` is gone and a relaunch recalls nothing
- ⌘↓/⌘↑ jump section heads and ⌥↓/⌥↑ move a page in the launcher, clipboard, emoji grid and an
  extension list
- An application row drags onto the Dock and into a Finder window as a copy, never a move, and a
  landed drop hides the palette; a click still launches; no other kind of row drags

### Hotkeys

- The palette, clipboard, emoji, File Search, and all three Notes shortcuts fire; a per-app shortcut
  toggles that app
- Recording captures a shortcut, and the old binding does not fire while recording
- A conflicting binding is rejected and names its current owner
- A double-tap binding fires; Hyper Key remaps and its status dot is green
- With another `hidutil` key mapping set, switching the Hyper Key to Caps Lock and back, then
  quitting, leaves that mapping in `hidutil property --get UserKeyMapping`; a Caps Lock mapping
  Hyper displaced comes back
- With a right-side modifier as Hyper, hold it across a fast user switch and back, then release:
  plain typing afterwards carries no chord
- With Secure Input held, record Hyper+J with Caps Lock and with a right-side modifier as Hyper:
  both save ✦J, never F18 or ⌃J, and a quick Hyper+J leaves Caps Lock off
- Every binding survives quit and relaunch
- `Enable Commands` off leaves every pane-owned command listed, searchable and firing — Notes,
  Clipboard, Emoji, File Search, Snippets, Quicklinks, Calendar, Live Transcript, AI and the two
  layout commands
- With Spotlight on ⌘Space, onboarding's **Use ⌘Space** opens the guide; turning off "Show Spotlight
  search" in System Settings and clicking back binds ⌘Space with a checkmark, no recording needed.
  With Spotlight already off, the button binds at once
- With the launcher on ⌘Space and Spotlight turned back on, Settings ▸ General shows the orange
  warning under App Launcher; **Fix…** opens the guide, and freeing the chord clears the row

### Onboarding

- Delete the `onboarded` marker in Application Support and relaunch: the tour opens once, five
  dots, with the Tips page before Done
- Tips shows ⌘K, ⇧⌘, and ⇥ as keycaps; with AI on the Tab card says Quick AI, with AI off it says
  Clipboard and links to Settings ▸ AI
- Show Welcome Tour from the launcher and Settings ▸ General ▸ Welcome Tour both reopen it, and a
  second open raises the window rather than stacking one

### Uninstall

- The launcher's Uninstall action opens the scan screen; the bundle is first, leftovers sorted by path
- Rows appear with no loading copy at any point; folder sizes fill in behind them and totals climb
- Locked rows cannot be checked; filtering by name works
- Confirming moves items to the Trash and they are **recoverable from it**
- A running app exits before any files move, including a menu-bar app
- An app that refuses to quit leaves every item in place after the grace period and says so
- No `Containers`, `Group Containers`, `Cookies` or recent-documents rows appear, even for an
  App Store app, and nothing asks for Full Disk Access; `/usr/local/bin` rows stay locked
- Escaping mid-scan cancels promptly with no spinner left behind
- Hiding and immediately restoring the screen never strands an in-flight file icon as a placeholder

### Quicklinks

- A quicklink opens its destination; `{argument}` prompts in order and Backspace steps back
- `{selection}` falls back per the Settings choice
- Pin, duplicate, delete and Open with Default all behave; import and export round-trip
- Display order is pinned first by pin time, then by name
- With **Focus an open tab** on, a website quicklink switches to a matching tab in Safari and in Chrome
  (first use raises the Automation prompt); with no matching tab, or the browser quit, it opens
  normally; denying Automation opens the link and then offers System Settings
- Create Quicklink over Safari or Chrome opens the editor filled from the front tab; **Use Current
  Browser Tab** fills it from whichever browser window is frontmost
- Tags show as chips, match in the search field, and ⌘P filters by one; the ⌘K Open With section
  opens once in the chosen app without changing the saved one
- With Read Snippets and Quicklinks on Ask, a chat listing your quicklinks shows each template with
  its placeholders unfilled and opens nothing; with Quicklinks off it is not offered

### Apple Shortcuts

- Off out of the box: the pane lists nothing and no shortcut reaches the launcher
- Switching on lists every shortcut with the Shortcuts app's icon; ↵ on a row runs it
- A shortcut added in Shortcuts appears on the next launcher open
- A row's hotkey runs it with the palette closed; switching the feature off silences it
- Unchecking a row hides it from search, and its hotkey still fires
- Deleting a shortcut in Shortcuts frees its alias and hotkey on the next launcher open
- A shortcut that fails shows Blitz's dialog with the tool's error
- With Run Shortcuts on Ask, a chat running a shortcut with text asks, showing the input, and reads
  back what it returned; Stop while it runs ends the `shortcuts` tool

### File Search

- With File Search **off**: Search Files is absent, its shortcut no-ops, and no permission appears
- Enabling in Settings exposes Search Files immediately; it persists across relaunch and backup import
- Disabling during a query cancels it and returns the open screen to the launcher
- File Search and Quicklinks remain independently visible in all four enabled/disabled combinations
- An empty query performs no search; a filename query returns only files and folders beneath the scopes
- Library internals, generated trees, application bundles and hidden paths do not appear
- Visible custom top-level home folders and cloud-drive files remain searchable
- Return opens, Command-Return reveals in Finder, and Copy Path keeps the palette open with a HUD
- A file and a folder drag into Finder as copies and into a browser's upload field; a cancelled drag
  flies back and leaves the palette up, a landed one hides it
- Replacing a query quickly never lets an older result list overwrite the current query
- A broad `.` search can be scrolled end to end; leaving it releases its fitted icons, and repeating the
  cycle does not raise the post-close memory floor
- Removing home and adding one folder narrows results to it; restoring the default brings them back
- A cleared scope list returns nothing rather than falling back to home, and never hangs
- A missing scope shows the warning triangle without failing the rest of the search
- Adding `*.log` takes effect on the next query with no relaunch; removing it restores those results
- Built-in ignore rows carry no remove button; user rows do, and a duplicate or blank is refused
- Recording a shortcut opens the palette straight into File Search, hidden from the launcher or not
- Search Files is absent from Settings ▸ Commands, and `Enable Commands` off leaves its shortcut live
- Export, clear both lists and the shortcut, re-import: all three return, defaults undo not duplicated
- ⌘K → Add to Favorites on a folder and ⇧⌘F on a file: with an empty launcher query both sit among
  the app favorites in the order added, after a relaunch too; ↵ opens, ⌘↵ reveals, ⌥⌘↑/↓ and the menu's
  Move rows reorder across apps and files, and held ⌘ shows each one's slot, which opens it
- Trash a favorited file from its launcher row: the row leaves at once and Undo brings it back; delete
  one in Finder and it is gone on the next summon. Disable File Search: file favorites disappear and
  return in place when it is re-enabled; a backup import restores the mixed order

### Screenshots

- Off by default: Search Screenshots is absent and nothing reads the capture folder; switching it on
  in Settings ▸ File Search lists recent captures newest first under **Recent Screenshots**
- A filename query narrows the list; with text search off, a word visible only inside a capture
  finds nothing, and with it on, the same word finds that capture once it has been read
- ⇧⌘T copies the capture's text and reports **Copied text** or **No text found**; Move to Trash
  drops the row and its banner's **Undo** brings the file back
- Switching the feature off while the screen is open returns it to the launcher

### Notes

- With Notes **off**: all three commands are absent, their shortcuts no-op, and the Notes directory is
  not created
- Enabling in Settings projects Show Notes, Create Note, and Search Notes immediately; the pane's
  visibility checkboxes and recorders are the only ones — Settings > Commands lists none of the three
- Show Notes opens the last active note and focuses an already visible window without hiding it
- Create Note makes one unique Untitled file, including as the first action in an empty channel
- Command-P and the Browse button focus search, arrows move selection, Return opens, and Command-N
  creates
- Empty switcher search reads the complete recent list; title and body searches rank correctly and a
  superseded query never publishes
- An Untitled note titles itself from its first line as it is typed, in the title bar and — after the
  autosave — in the browse list; naming it replaces that, and clearing the name brings it back
- Inline rename updates the Markdown filename without changing source, and starts from that filename
  even where the row shows a derived title; collisions receive a suffix
- Delete confirms through Blitz, moves the file to Trash, and selecting another note never loses an
  unsaved edit
- An existing `Floating Note.md` appears as an ordinary note without conversion
- A note using every construct renders in Dark and Light: sized headings, emphasis, strikethrough,
  inline code, coloured links, bullets, numbers, checkboxes with space between tasks, lists nested at
  two and four spaces, quote bars, a code band with its language label, and a rule
- The caret's line shows raw Markdown in the tertiary colour and re-renders when the caret leaves; a
  multi-line selection reveals every selected line, and Select All shows the whole source
- Dragging a selection across rendered lines does not jump under the pointer; the lines reveal on
  mouse-up
- Clicking another app renders the whole note; clicking back reveals the caret line again
- Inside a code block both fences show and Markdown inside it stays literal
- A table shows as its literal source in the code font, with no styling inside it; adding the `| --- |`
  row under existing rows turns them all into the table at once
- Bullets, numbers and checkboxes are a neutral gray, bullet, numbered and task items are evenly spaced,
  and revealing a bullet or numbered line leaves its text where it was
- A checkbox click toggles without moving the caret, autosaves, and Command-Z restores it; the file on
  disk shows `[x]`
- A link click opens the browser, a click at the label's edge places the caret, a `file:` link does
  nothing, and a link on the caret's line is editable text
- Return continues and leaves lists and quotes, Tab and Shift-Tab nest, ordered lists renumber, `[] `
  becomes a task, and every formatting shortcut works and undoes in one step
- Pasting a URL over selected text makes a link; pasting anything else is plain text
- Copy from a rendered line pastes raw Markdown into another app; a snippet keyword expands inside a
  rendered note and is styled at once
- With Add to the Note on Ask, a chat adding a line to the open note asks with the text, lands it
  on a new line at the end with the caret left alone, and ⌘Z takes it back out
- The derived title of an Untitled note shows no Markdown markers
- A narrow window wraps list items under their text, not under the marker
- A bullet, task or numbered item whose first word is wider than the window keeps a whole marker on
  its first line of text, and its checkbox toggles where it is drawn
- With Render Markdown **off**, the note is fully literal (markers visible, links inert, task syntax
  plain) and Return, Tab, Delete, and formatting-looking shortcuts keep native plain-text behavior;
  flipping it back re-renders without dirtying the note or touching undo
- Edit one note, switch to a shorter note, then Undo and Redo: the new note remains intact and the app
  does not terminate
- With rendering on and off, ⌘Z undoes and ⇧⌘Z redoes typing, deletion and paste while another app's
  menu bar is visible; both update the footer counts and autosave the restored source. Editing after
  an undo discards redo
- Marked-text input, emoji, combining marks, Copy, Cut, Paste, Select All, Undo, and Redo preserve
  exact source; ⌘F finds occurrences in the active note with rendering on and off, and Escape closes
  the find bar before hiding Notes
- An empty note shows `Start writing…`; ⌘F moves it below the find bar without overlap, and closing Find
  restores its position. The footer's word and character counts are right after typing, pasting and
  undoing, and after switching notes
- With Render Markdown and Show Formatting Bar on, the band under a note holds the word and character
  counts on the left and the round formatting button on the right; with either setting off, the
  centred counts footer shows instead and nothing else moved
- The bar starts collapsed, ⌥⌘T and the round button both expand and collapse it, the buttons slide out
  from behind that button, and the state survives switching notes, hiding the window and a relaunch
- Every bar button applies its formatting, undoes in one step with ⌘Z, and autosaves; clicking keeps the
  caret where it was and the caret's line stays revealed
- Buttons light for the selection: inside bold, on a list, quote, heading or code line; clicking a lit
  button removes that formatting and the button goes dark
- Hovering a button shows its name and shortcut above it, fully visible and not clipped by the capsule;
  the heading button's tooltip does not show while its menu is open
- The heading menu opens above the capsule, aligned to its left edge, shows the current level checked,
  and applies a level on click; it closes on Escape, on a click anywhere in the note window (including
  the heading button itself, which must not reopen it), on typing, on ⌘P, and when another app is clicked
- At the smallest window size all eleven controls show and the counts are hidden, the note's text keeps
  its inset in both states, the heading menu still opens in full above the capsule, and widening the
  window brings the counts back
- ⌥⌘C and ⇧⌘B toggle a code block and a quote; with Render Markdown off they do nothing special
- Settings > Notes > Show Formatting Bar is disabled while Render Markdown is off, Settings search for
  "formatting" lands on it, and a backup round trip restores it
- With Show in Menu Bar on, the Notes icon appears at once; a click shows Notes and a second click
  hides it, and right-, Control- and Option-click open Create Note and Search Notes. Turning the
  setting or Notes off removes the icon, and a ⌘-dragged position survives a relaunch
- With VoiceOver, the bar reads as "Formatting" with each button named, lit ones as selected, the round
  button announcing Expanded or Collapsed, and the heading button its level; menu rows read their titles
  and the current one as selected
- Traffic lights sit top-left, the title is centred **on the window**, and the capsule is top-right, all
  on one line; the yellow light is disabled and green zooms
- Each capsule button shows a hover capsule and a native tooltip, and fires its action
- Dragging the title bar moves the window and dragging an edge resizes it; both survive relaunch
- Clicking another app leaves the panel visible; Escape, Command-W, and the red light hide it
- Command-Q does nothing anywhere; with Settings in front, Command-W closes Settings
- Hiding restores the previous external app or Blitz window
- Open Notes Folder opens Finder with the active Markdown file selected, or the folder with no note
- Deleting every note closes the browse list and leaves one clean empty state with no counts;
  Command-N from there creates and selects one note
- The browse list fades only at its bottom edge and rests opaque once it reaches the end
- Quitting inside the debounce window saves the last edit
- Over a light desktop, the corner matches the palette's, the shadow follows it, and no dark edge shows
  around the glass controls

### Snippets

- With snippets **off**: no launcher entries, no keyword expansion, and no permission prompt at launch
- Enabling shows the consent dialog **before** the Accessibility prompt
- Declining leaves the feature off and prompts for nothing
- After enabling, a keyword expands in a text field; an argument-bearing snippet prompts then delivers
- A snippet's shortcut pressed with Settings key, right after recording it, shows **Click into a text
  field first** rather than doing nothing
- Editing a snippet file externally reloads it
- In Search Snippets, ⌘. pins a snippet under **Pinned** and the highlight follows it; editing it in
  Settings keeps the pin. ⌘↵ copies (asking for arguments first) and the copy lands in clipboard
  history; with **Default action** on Copy, ↵ copies and ⌘↵ pastes. ⌘F shows the file in Finder
- `{browser-tab}` expands to the front tab's URL in Safari and in Chrome, Automation prompt included;
  denied, the expansion is abandoned and the dialog offers System Settings; no browser running
  expands to nothing
- `{calculator expression="2 * 21"}` expands to `42`, in the calculator's number format
- With Read Snippets and Quicklinks on Ask, a chat reading a snippet gets its template with
  `{clipboard}` unfilled; a disabled snippet is never listed

### Calculator and currency

- `2+2` shows a card; ↵ copies and records to history; unit and date conversions work
- In Calculator History, ⌃X deletes a row and ⌃⇧X clears the history behind a confirmation
- A currency query answers from the cached snapshot; with the cache cleared and no network it reports
  rates unavailable rather than guessing
- A bare amount (`1 usd`) answers in the Mac's region currency, and follows a change to
  System Settings ▸ General ▸ Language & Region without a relaunch — and nothing prompts for location
- A crypto query (`1 btc`, `0.5 sol to eur`) answers, and `1 usd to btc` stays in plain notation
- `1000 usd in eur/12` converts and then divides; copying preserves the euro amount and code.
  `100km/h in m/s / 2` retains the compound target, and `1000 usd in eur / 0` stays silent

### Emoji

- Search Emoji opens the grid with Pinned, then Frequently Used, then the categories; arrows move the
  selection and ↵ pastes into the app you came from
- A tone-capable emoji's ⌘K menu offers **Paste with Skin Tone**; a one-off tone leaves Settings ▸
  Emoji's default unchanged
- Edit Keywords… (⌘E) saves a custom term that then finds the emoji; pinning appends to Pinned and
  ⌥⌘↑/↓ reorders it there
- ⌘+ and ⌘- change the column count and ⌘0 restores it, without moving the preference in Settings

### Dictionary

- Define Word opens an empty screen; typing a word shows its entry with headword, part of speech and
  numbered senses, and a nonsense word reads **No definition found**
- ↵ copies the whole definition and closes the palette; ⌘↵ opens the word in Dictionary.app
- An unmatched launcher query offers the Define Word fallback; hiding the command in Settings ▸
  Commands removes the fallback too

### Calendar and meetings

- With Calendar **off**: no launcher entries, no card, no permission prompt at launch
- Enabling shows the consent dialog **before** the macOS prompt; declining prompts for nothing
- After Calendar permission is reset, Settings ▸ Calendar offers `Allow Calendar Access…` and asks
  again; after denial it offers System Settings instead
- With a meeting four minutes out, an empty palette shows the card on top, provider glyph and all
- The countdown steps on the minute boundary rather than on a keystroke
- ↵ joins: a Zoom link opens the Zoom app, and the browser where no app claims the scheme
- Typing a character swaps the card for the calculator's; ↑/↓ never lands on a phantom row
- Unchecking a calendar drops its events from the launcher and My Schedule, and survives a relaunch
- `Show in launcher` off drops the meeting entries from the launcher, yet typing `My Schedule`
  still finds the command, and it still lists the meetings
- Adding or deleting an event in Calendar.app updates an open palette without a reopen
- A meeting with no link is listed and searchable, and answers Open in Calendar rather than Join
- A calendar set to Outlook reads `Open in Outlook` everywhere, ⌘O opens Outlook on the meeting's
  day — or Calendar.app with Outlook missing — and Outlook on the web opens that day in the browser
- Import a backup taken with Calendar on: it comes back **off**, and no calendar toggle travels
- Calendar in Menu Bar on Disabled: the calendar item is gone and Blitz's own item is unaffected;
  turning `Show in menu bar` off leaves an enabled calendar item in place, and both off leaves neither
- On Meeting Title with Show Upcoming Events at 5 minutes, the title and countdown appear at T-5 and
  step on the minute boundary, not on a keystroke
- `Only show events with meetings` hides a linkless event and shows it again when unchecked
- `Hide when there are no upcoming events` removes the item whenever it would show only the glyph or
  `No upcoming events`: on Today after the last event, on 5 minutes between meetings too. It returns
  with the next event and never moves the `Calendar in Menu Bar` picker off its choice
- Hide Current Event on Automatically clears the entry at the start and hands the space to the next
  event inside its lead time; on 5 minutes it lingers counting up, then clears
- Clicking the calendar item opens `Join <title>`, `Open in Calendar...`, `My Schedule` and
  `Calendar Settings...` and nothing else; the second opens that event where its calendar opens,
  while a bare click never joins
- Camera Preview on: ↵ on the join card opens the panel **already showing live video** — no black
  frame, no blank mid-preview; ↵ joins, Esc drops the join; the camera light goes out with the
  panel, and the first run prompts once, before any panel appears
- A meeting that ends leaves the launcher results and `My Schedule` on the same minute boundary it
  leaves the menu bar, with the palette open or closed over the end
- Auto Join on: the meeting opens itself at its start, **once** — dismiss it and it does not return.
  With confirm on and camera preview off, the dialog asks first
- Arming Auto Join during a meeting already under way joins nothing
- `Only join known meeting services` on: an event whose only link is a booking page or document
  neither asks nor opens at its start, while a Zoom or Meet event beside it still joins; the join
  card still offers both
- Sleeping over a meeting's start and waking past it reloads the events; one still inside the window
  joins, one long past does not
- Create Event writes to the default calendar and shows up on the card, the schedule and the launcher
  without a relaunch; a blank title leaves the dialog up on ↵ and on a click
- Create Event writes to the calendar chosen in New Events Go To; a chat asked for an event without
  naming a calendar asks which, and one asked for "the Family calendar" writes there
- Arrow keys move the caret in the New Event title field, and still step the Set Volume slider
- Type a New Event title, click another app: the dialog closes, and Create Event reopens on that
  title; Escape or Cancel instead, and it reopens blank. Editing one reminder or contact, clicking
  away, then editing a different one opens the other's own values
- Every command row of Settings ▸ Calendar has Add Alias, Record Hotkey and a checkbox, and none of
  the five appears in Settings ▸ Commands
- Export with auto join and camera preview on, import onto a clean profile: both come back **off**,
  while the menu-bar settings carry over

### Camera

- Open Camera shows the panel already live, mirrored; the camera light goes out the moment the panel
  closes, by Escape, click-away or a photo
- With Open Camera or the join card up, changing a video effect in Control Center leaves the preview
  live; the next click outside both the panel and system UI closes it, and running Open Camera again
  hands Esc and ↵ back to it
- The first run asks for camera access once, before any panel appears; after a denial the stage
  offers **Open Privacy Settings**
- Taking a photo closes the panel and puts a PNG on the clipboard that pastes as the mirrored frame
- With two cameras attached, Switch Camera swaps without the stage going black, and the next open
  starts on the camera switched to
- Scan QR Code shows the hint until a code is in frame; a URL code offers Open on ↵ and Copy beside
  it, a plain-text or `WIFI:` code offers only Copy, and either action closes the panel
- Aiming at a second code replaces the first; closing a scan and opening Open Camera inside the close
  animation leaves no camera light behind once both panels are gone

### Live Transcript

- Turning Live Transcript on asks with Blitz's dialog first, then for the microphone if it was never
  decided; dismissing either leaves it off. With it off, neither command is in the launcher and both
  shortcuts do nothing
- The launcher lists Start Live Transcript while nothing runs and Stop Live Transcript while one
  does, never both; `meeting` and `transcribe` find whichever is listed. Each one's shortcut works
  at any time, and Stop with nothing running says so in the HUD
- The first Start raises the System Audio Recording prompt. Granted, a video playing in a browser is
  transcribed under Speaker 1; denied, only You appears and no error is shown
- During a recording the other side of a call still hears the user, with headphones and on speakers
- In a call on speakers, the far side appears as Speaker lines and not again as You; a quick "yes"
  from the user right after the far side's "yes, …" may still be dropped
- On a MacBook's own speakers at normal call volume, talking over the other side still transcribes
  the user's words, with no invented words in other languages under You; with headphones the user's
  lines are unchanged. Switching output to Bluetooth mid-call is followed within a few seconds
- In a call with two or three remote participants, each gets their own Speaker label and colour,
  numbered in the order they first speak; a speaker change inside one sentence splits it into two
  blocks
- With the panel up over another app, typing still goes to that app, and Escape and ⌘S do nothing
  to the panel; after a click on the panel, Escape closes it and ⌘S opens the save panel
- With a Dictation language whose model is not downloaded, Start shows the download pill, and its
  cancel leaves nothing running
- With Speech model set to a model that is not downloaded, Start says to download it in Settings
  and records nothing; a stopped transcript stays in the panel
- With Speech model set to Parakeet, dimmed words appear within a couple of seconds of speech and
  settle at each pause; a silent system side sends nothing (no `SpeechModelHelper` CPU while only
  You speaks), and a call with two remote voices still splits them by word
- With Speech model set to Qwen, no dimmed words appear; each passage arrives whole after a pause,
  under one speaker, and Stop transcribes the tail before the panel reads Stopped
- Stop finalizes the dimmed words and leaves the panel open on Stopped with the clock frozen; Copy
  puts `[hh:mm:ss] You: …` lines in clipboard history; Save writes `Transcript <date> <time>.md`
- Closing with unsaved text, or Start with unsaved text, asks first; after a Copy or Save it does not,
  until new words arrive. Turning the feature off mid-recording closes the panel without asking
- Scrolling up stops the list following new words; scrolling back to the end resumes it
- Quitting mid-recording turns the microphone indicator off with the app
- Export with Live Transcript on, import onto a clean profile: it comes back **off**
- With AI off, the panel has no Clean Up button. With AI on and Clean up while recording off, Clean
  Up after Stop dims each chunk with a spinner by its label as the model reads it, the status reads
  Cleaning up…, and the text comes back punctuated and without fillers; the rendition switch then
  shows Original and back, and Copy and Save write whichever is shown
- With Clean up while recording on, a finished turn is cleaned a few seconds after the other side
  speaks or after a pause, a long monologue in passes, and Stop cleans the tail on its own
- Clean Up mid-recording cleans everything final at once, then live cleanup carries on; turning
  the setting or AI off mid-recording stops it, and AI off removes the button
- A failing model (a removed API key, an offline endpoint) reports once in the HUD, leaves the text
  raw and stops live cleanup for that recording; Clean Up retries and reports each failure
- Closing while a cleanup pass runs cancels it and still asks about unsaved text; a Copy of either
  rendition counts as saved
- With the Voice Model downloaded, a call with three remote voices keeps each its own Speaker label,
  including two of the same gender, with fewer stray one-line speakers than without it; a speaker
  who only says "yes" now and then does not become a voice of their own
- With the Echo Model downloaded, on a MacBook's own speakers at high volume, no far-side words
  appear under You, and the user's own words still do while the far side talks
- Plugging in or connecting headphones mid-call: within a second or two the user's lines stop being
  dropped as echoes when they repeat the far side, and nothing is lost or doubled at the switch;
  unplugging brings echo handling back
- In a one-to-one call with a calendar invitation, the other side is named after the invitee as soon
  as they speak; in a three-person invitation, no voice is named by elimination until only one is
  left unnamed
- With Accessibility granted and the participant list open in Zoom, Teams and Meet (Chrome) in turn,
  the names are picked up within about 20 s of the list settling, and the user's own row is left
  out; with the list closed or Accessibility off, nothing is read
- With AI cleanup on, a speaker who says "Hi, it's Ana" gets "Maybe Ana?" beside their label;
  **Use "Ana"** renames them everywhere, **Not Them** removes the hint for good
- With Remember voices on, naming a speaker and closing the transcript, then a new call with that
  person, names them on their own; Forget All… asks, and the next call does not. A suggestion
  never accepted is never remembered. Export and import onto a clean profile: Remember voices
  comes back off and no voices come with it

### Speech models

- In Settings › Dictation and › Live Transcript, choosing a Parakeet or Qwen model shows its size and
  Download; the download shows bytes and a bar, Cancel leaves nothing behind, and a finished one says
  Installed with Remove, which asks first. Choosing another model while one downloads keeps it going
- Live Transcript's Speakers & Echo section downloads and removes the Voice Model and the Echo Model;
  neither appears in either Speech model picker
- Each of the four models transcribes a short and a long dictation; Activity Monitor shows one
  `SpeechModelHelper` per model in use, gone a minute after the last request
- Dictation on one model and Live Transcript on another run side by side, each on its own helper
- A chosen model that is not downloaded is reported when the feature starts, and nothing records
- Debug and Release both embed `Contents/Helpers/SpeechModelHelper`, signed, with both slices in
  Release

### Reminders

- Turning Reminders on asks with Blitz's dialog first, then macOS; dismissing either leaves it off
- My Reminders lists open reminders under Overdue, Today, Tomorrow, Upcoming and No Due Date; a
  reminder ticked off on a phone leaves the open list without a relaunch
- ↵ edits: changing only the title keeps an alarm set in Reminders.app; changing the time moves it
- ⌘↵ and a click on the circle complete; ⌘⌫ asks before deleting; ⌘O opens the reminder itself
- Smart Reminder with `Greg wants tomorrow a cake` writes `Give Greg a cake` due tomorrow and shows
  the banner; its **Open** shows the reminder in Reminders, hovering holds it, and it fades after 5s.
  Its shortcut opens root search on the row with the caret in the field; Esc creates nothing. `call mum friday 5pm` lands on the coming Friday at 17:00
  with an alarm; `ask Anna about the slides` lands with no due date
- Smart Reminder's ✕ on the progress pill stops it and creates nothing; a model failure offers
  `Write It Myself` with the sentence as the title
- With AI off, Smart Reminder leaves the launcher and its shortcut does nothing; My Reminders and
  Create Reminder are unaffected
- Export with Reminders on, import onto a clean profile: it comes back **off**

### Contacts

- Turning Contacts on asks with Blitz's dialog first, then macOS; dismissing either leaves it off
- Search Contacts lists every card under its letter; a card edited in Contacts.app or on a phone
  follows without a relaunch
- Typing a name, a company, part of an address or a number in any formatting narrows the list;
  `0151…` finds a card stored as `+49 151…`
- ↵ edits: changing only the name keeps every number's label; clearing a number removes it; a value
  typed into the blank row is added
- ⌘↵ hands the first number to the phone handler, ⌃⌘↵ opens a message to the first address, ⌘O
  opens the card itself in Contacts; a card with no number reports it in the HUD
- `Use “…” with… Search Contacts` opens the list already narrowed to the query
- Show in Launcher Search puts the card in root search under Contacts, where ↵ opens it in Search
  Contacts and ⌘↵ calls; Remove from Launcher Search, or its checkbox in Settings ▸ Contacts, takes
  it out again
- Export with Contacts on, import onto a clean profile: it comes back **off**, with nothing marked
- With Read Contacts on Ask, a chat searching for a name asks with the query, and the answer has
  the card's numbers, addresses and birthday but never its note

### Navigation

- With Settings ▸ Navigation off, Switch Windows, Switch Windows Backwards and Search Menu Bar
  Items are absent and their shortcuts do nothing
- Switch Windows lists every open window of every running app, most recent app first and minimized
  windows last; ↵ raises the chosen window — un-minimizing it, or pulling its Space forward
- Pressing the Switch Windows shortcut again steps down the list, and releasing its modifiers
  switches, as ⌘Tab does; a single press then typing still searches
- With Switch Windows Backwards on ⌥⇧⇥, holding ⌥ and pressing ⇥ or ⇧⇥ walks either way, the first
  backward step wraps to the last window, and letting go of ⇧ alone switches nothing
- In Switch Windows, ⌃⇧M minimizes the selected window and ⌃⇧H hides its app, each without opening
  ⌘K; quitting a listed app elsewhere drops its rows while the list stays open
- Search Menu Bar Items lists the front app's menu items by path; ↵ presses one, ⌘K offers Copy Menu
  Path and Turn Off Menu Search for that app, and an app turned off reads as excluded on next open

### Undo banners

- Hide from Search (⇧⌘H) on a launcher row hides it without asking, keeps the palette open on the
  same query, and the banner's **Undo** brings the row back; on a quicklink or custom command it
  reads Hide from Root Search, and the row's editor shows **Show in root search** off until Undo
- Move to Trash in File Search moves the file without asking; **Undo** restores it to where it was
- Complete Reminder (⌘↵) ticks the reminder off; **Undo** unticks it in Reminders.app too
- Hovering a banner holds it past its five seconds; leaving lets it fade

### System actions and window management

- A confirmation-gated action (Restart, Quit All) confirms, showing the subject's own glyph
- Empty Trash confirms while Finder's "Show warning before emptying the Trash" is on, and runs
  without a dialog once it is off
- Volume actions show the volume HUD; everything else shows the message pill
- Toggle Microphone Mute, from the launcher and from a global hotkey with the palette closed, reports
  Microphone Muted / Unmuted, silences and restores captured input, and leaves input gain and output
  untouched; switch the default input and repeat
- Holding a bound hotkey does **not** stack dialogs
- A chat asked to empty the Trash, restart or turn Bluetooth off says it cannot, with no dialog;
  with Run System Actions on Ask, Lock Screen asks first and locks, and Quick AI's palette stays up
  for a volume change
- Lock Screen locks from a global hotkey with the palette closed, including a Hyper-key binding
- Window commands move the window you were last in; cycle-on-repeat steps ½ → ⅓ → ⅔
- "Top Half" lands flush with the top of the visible frame, on a secondary display too
- A command with the Notes window focused places Notes, not the app behind it
- Cycling, Restore, custom sizes and display moves all work on Notes and on Settings
- Fullscreen on Settings toggles it; on the Notes window it shows *This window can't go full screen*
- A command with no window focused, or on a natively fullscreen window, shows a neutral pill saying
  why; a press that changes nothing (Make Larger at full size) shows none
- With the note switcher open a command places Notes; the switcher and HUDs are never placed
- Rooms: create one from Switch Room; ⇥ glides the preview through its layouts; ↵ lands its windows
  with the gap, hides other apps and parks their extra windows; quitting, `kill -9` then relaunching, and
  turning Window Management off each bring every window back.
  Repeat on two displays and with Reduce Motion on
- Every window command, custom size, layout and room row in Settings ▸ Window Management has Add
  Alias; an alias set there finds its entry from the launcher and shows the chip. Unticking the row,
  or its section's Show in launcher switch, dims the field

### Quick AI and Quick Actions

- With AI off, Quick AI and AI Agent are absent and Tab rings past Quick AI; with it on, Tab from a
  typed query asks it and the answer streams in place
- ⌘J hands the conversation to the AI Agent window with its reply intact, and Quick AI then starts
  fresh
- A chat left waiting on an Ask shows no dialog; its sidebar row shows the raised hand, the menu bar
  icon a dot, and clicking the notification brings the window up on it with the dialog; the full
  list is in [agent.md](features/agent.md#manual-sweep)
- A sentence the agent was allowed to remember is in Settings → AI → Memory and in the next chat's
  context card; Forget All… asks first
- Quick Actions are off out of the box; enabling asks with Blitz's dialog, then Accessibility
- Fix Grammar on a selection in another app replaces it, with the `Fixing Grammar…` pill while the
  model works; the full list is in [quick-actions.md](features/quick-actions.md#manual-sweep)
- Settings → Quick Actions lists read-only rows; one opens the action's page with its alias,
  shortcut, Replace / Preview and Show in launcher, and Back returns to the row

### MCP

- With MCP off, no server process runs and no tool is offered in a chat
- A stdio server reaches ready from Test Connection, and its process is gone on Quit
- A chat question answered by a tool shows the tool row inline and asks first; Allow This Chat does
  not ask again in that conversation
- The full list is in [mcp.md](features/mcp.md#manual-sweep)

### Extensions

- Open a view-command deeplink with `fallbackText=beta`, with the palette hidden and already open:
  the field shows `beta`; a locally filtered List/Grid shows matching rows, and a command using
  `onSearchTextChange` receives the query when it mounts. Repeat without fallback text: the field
  starts empty. A no-view command receives the prop without prefilling the search field.
- Every command under Settings ▸ Extensions has Add Alias, and Record Hotkey when the mode is
  supported; an alias set there finds the command from its start and shows the chip
- Hiding the extension from the launcher, or turning off Show in launcher, dims its alias fields

### Settings and backup

- Every pane renders and the sidebar switches without flicker
- Appearance › Show animations off: the palette, its ⌘K menu, a dialog, a HUD, Notes and a Settings
  editor appear and leave at once, with no row or expansion animation; back on, they animate again
  without a relaunch, and spinners keep turning either way
- Closing and reopening Settings lands on the pane it was on, with Back disabled and the sidebar
  search empty;
  an editor panel open at close is gone; a pane that reads on appear (Permissions after a grant)
  shows the new state; General's Calculator and Search sections, AI's sections from
  Conversations down appear a frame later and Agent's groups from Mac down one per frame, and a
  search result into one of them still scrolls to and lights its row
- With Settings open on Permissions, granting Accessibility in System Settings flips the row to
  Granted within a second; closed, `sample` on the process shows no `PermissionsSettingsView` frames
- Settings › AI › Providers: each row opens its route's page and Back returns to the list on that
  row; the Overview / Models / Advanced tab stays put from one provider to the next; adding a
  connection opens its page, and removing it from there confirms, then lands on the list. The AI
  pane's Providers row opens the pane, and AI Chat's MCP Settings… opens MCP Servers
- Settings › AI › Rules: each rule's row opens its page and Back returns to the list on that row;
  Move Up and Move Down renumber the list, Delete… asks first and then lands on the list, and Add
  Shell Rule opens a new rule's page with its pattern field focused. The AI Agent window's Agent
  Settings… opens Settings › AI › Agent
- A feature switch takes effect in the launcher immediately; every setting survives relaunch
- Export produces a `.blitz`; import applies it and reports a per-category summary
- Untick a category on export, and the import picker greys that row out rather than offering it
- Untick a category on **import** and confirm it did not arrive, while the ticked ones did
- An image clip round-trips and still renders; the archive can then be deleted without breaking it
- A file whose `manifest.json` `format` was hand-edited is refused **with a message naming it**
- Cancelling the save panel leaves nothing in `~/Library/Caches/de.fa-krug.blitz.dev/backup-staging/`
- **`snippetsEnabled` is not in the exported file**, and importing does not enable snippets
- General ▸ Automatically check for updates, on a stable build: off survives relaunch, no update
  window appears on its own, and Check for Updates still answers; back on, checking resumes. A
  backup round trip and a settings.json edit both carry the choice
- Nothing in the extracted tree names a Keychain item, an extension, or an AI conversation

### Clean install

The realistic storage failure is a store that crashes on an absent file rather than starting empty.
Wipe the Dev channel and check that path directly:

```sh
rm -rf ~/Library/Caches/de.fa-krug.blitz.dev
rm -rf "$HOME/Library/Application Support/de.fa-krug.blitz.dev"
rm -rf ~/.config/blitz-dev
defaults delete de.fa-krug.blitz.dev 2>/dev/null || true
tccutil reset Accessibility de.fa-krug.blitz.dev 2>/dev/null || true
```

- Launches with every store directory absent — no crash, no hang; onboarding runs
- Palette opens and lists apps; clipboard, quicklinks, snippets and calculator history are all empty
  and all accept a first entry
- Notes creates no directory until Show, Create, or Search is first used, then accepts its first edit
- **Every setting shows its intended default.** Walk the panes: this is what catches a broken
  absence-versus-`false` read
- Quit and relaunch: everything created above persisted
- Nothing was written outside `de.fa-krug.blitz.dev/`. Channel isolation is not negotiable — a Dev build
  writing into the stable app's directory is a defect even though the data is disposable

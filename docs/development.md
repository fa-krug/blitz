# Development

The local loop: set up, build, run, regenerate. Shipping a build is [release.md](release.md);
verifying a change is [testing.md](testing.md).

## Requirements

- macOS 26 or later (Liquid Glass).
- Xcode 26 — it provides the SwiftUI macro plugin and the SDK. The first build needs the network
  once, to fetch SwiftTerm.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), and for linting:
  `brew install swiftlint`.
- Node, for the data generators, the extension runtime build (with `pnpm`), the settings-search
  check in `lint.sh`, and the stub servers in `Tests/ai-fixtures/` and `Tests/ext-fixtures/` that
  `run-tests.sh` drives. It is the only scripting runtime here — building the app needs none of it.

## First-time setup

Create the `Blitz Self-Signed` code-signing identity once — builds sign with it, which is what keeps
macOS from forgetting the Accessibility grant on every rebuild. Follow **[signing.md](signing.md) §1**,
a few `openssl`/`security` commands.

That is the whole required setup. Editor configuration is personal and the repo does not prescribe it;
the section below is a note for anyone who wants it, not a step.

## Build & run

```sh
open Blitz.xcodeproj    # then ⌘R
```

Or from the command line:

```sh
xcodebuild -project Blitz.xcodeproj -scheme Blitz -configuration Debug \
    -skipPackagePluginValidation build
```

**`-skipPackagePluginValidation` goes on every `xcodebuild`.** SwiftTerm applies a build-tool plugin,
which Xcode runs only once someone has trusted it; the IDE asks once to **Trust & Enable** it, and a
command-line build has nobody to ask, so it refuses the build without the flag. No Metal Toolchain
is needed.

`xcodebuild` uses whatever `xcode-select` points at; if that's the Command Line Tools rather than
Xcode, prefix with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (the SwiftUI
`@State`/`@FocusState` macros need Xcode's macOS platform).

`Blitz.xcodeproj` is committed and generated from `project.yml` via XcodeGen — after changing
project settings in `project.yml`, run `xcodegen generate` and commit the result. Blitz itself has no
`Package.swift`.

**SwiftTerm is the one SwiftPM package**, declared under `packages:` in `project.yml`, and
`Blitz.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` is committed so every
build resolves the same source. It is pinned to a revision on SwiftTerm's `main`
(`15fed4fd7ca7b0a8c77dd380412b18a5ce8600b5`) rather than a tag: the first version that
compiles its Metal shader from Swift source at run time — instead of needing Xcode's optional Metal
Toolchain at build time — is not tagged yet. Move to the next tagged release once there is one.
`Package.resolved` also pins the packages SwiftTerm's own manifest names (`swift-argument-parser`,
`swift-png`, `h`) for its tools and other platforms; the app target links only the `SwiftTerm`
product.
Why it is allowed at all is in [standards.md](standards.md#posture).

The app target builds and embeds `ClipboardTextHelper` and `SpeechModelHelper` under
`Contents/Helpers`, signing them on copy. Build the app scheme to include them; copying only the main
executable omits OCR and the downloaded speech models. The helpers' executable names stay fixed even
when release builds override the app's product name for a channel. `SpeechModelHelper` is built `-O`
in Debug too, since its decoding loop is unusably slow unoptimized.

### The dev channel

Debug builds are a separate channel: **`Blitz Dev.app`**, bundle id `de.fa-krug.blitz.dev`. Every
persisted thing is keyed by bundle id — `~/Library/Preferences/<id>.plist` (settings and hotkey
bindings), `~/Library/Application Support/<id>/` (the onboarding marker, Notes, snippets, quicklinks,
clipboard history, calculator history, launch ranking and frequent emoji; Notes and snippets unless
a folder is chosen),
`~/Library/Caches/<id>/` (exchange rates, the update check, staged downloads), the opt-in
`~/.config/blitz-dev/settings.json` (`blitz` on stable), the `SMAppService`
login item, and the TCC grants — Accessibility, Automation, Calendars, Reminders, Contacts, Camera
and Bluetooth — so a local build can neither read nor clobber an installed app's state, and both run
side by side.

**What earns a place in Caches is refetchable, and nothing else.** Anything the user would notice the
loss of goes in Application Support: `~/Library/Caches` is excluded from Time Machine and the system
reclaims it under disk pressure without saying so.

Consequences worth knowing:

- The dev build asks for Accessibility on its own the first time, and starts with **no** hotkeys bound
  and onboarding unseen. Grant and bind once; it persists across rebuilds, because the fixed build path
  and the `Blitz Self-Signed` identity keep the TCC grant alive.
- Don't bind the same global hotkey in both — whichever registered first wins.
- The Hyper Key's Caps Lock remap is `hidutil` state, which is **system-wide, not per-bundle**: both
  builds add the same Caps Lock → F18 pair, so quitting one clears it for the other, which then needs
  a rebind or a relaunch to restore it. Every other `UserKeyMapping` entry survives either build.

## Editor

Xcode works out of the box and needs nothing here. Everything below is optional, and which editor you
use is your business — the repo prescribes none of it.

VS Code gets code intelligence from SourceKit-LSP, which needs a `buildServer.json` because there is no
`Package.swift`. Build once, then hand the log to the sync script — that writes both `buildServer.json`
and the flag database:

```sh
brew install xcode-build-server
xcodebuild -project Blitz.xcodeproj -scheme Blitz -configuration Debug \
    -skipPackagePluginValidation -derivedDataPath build/DerivedData build 2>&1 \
    | tee /tmp/blitz-build.log
./Scripts/sync-lsp.sh /tmp/blitz-build.log
```

Both files are git-ignored because they embed absolute paths, and `sourcekit-lsp` looks for
`buildServer.json` at the workspace root by name, so it cannot live in a subfolder. After this the
**Build Blitz.app (debug)** task (⌘⇧B) and **F5** re-run the script on every build, so new and
renamed files keep resolving.

**Do not run `xcode-build-server config`.** It writes `kind: xcode`, and in that mode the server ignores
`.compile` entirely — it serves flags from a cache it scrapes out of `.xcactivitylog` instead. That
cache is only refreshed when `LogStoreManifest.plist` advances, and when the manifest stops updating
(it does) the editor silently pins itself to the source list from some older build: every reference to a
file added since reads *cannot find type X in scope*, in every file, until you restart the server. It
also mixes Release entries in with Debug and lets them win. `Scripts/sync-lsp.sh` keeps the mode
`manual`, where `.compile` is the single source of truth.

### Symbols in `Tests/`

`xcodebuild` never compiles the harnesses — they are not in the Xcode project — so nothing emits a
compile command for them, and without one an open harness reports every shipped type it uses as *cannot
find in scope*. Measured on `fuzz-test.swift`: 60 errors with no entry, 0 with one.

```sh
./Scripts/run-tests.sh --index    # merge the harness compile commands into .compile
```

It reads the source lists from `run-tests.sh` itself, so they cannot drift from what the suite actually
compiles. `Scripts/sync-lsp.sh` runs it too. Three things it has to get right, all of which fail
silently otherwise: every path is absolute, because `sourcekit-lsp` resolves the command itself and does
not apply `directory` to relative arguments; the command carries an explicit `-sdk`; and each entry
claims **only files under `Tests/`** — its harness plus any helper compiled beside it. The command
still lists every shipped source it compiles, so symbols resolve inside the harness, but claiming a
shipped source too would hand it this three-file command instead of the app's, and `.compile` is
last-wins.

A benchmark that stays out of the suite still needs flags, so `run-tests.sh` registers it as
`run index <name> <source...>`: `--index` emits its compile command and the runner never queues it.
`--index` shares `.build/harness` with a full run, so it leaves the queue and the failure markers
alone: an editor sync during a suite can no longer make it skip harnesses and report a pass.

Re-run it after adding a harness, then **Swift: Restart LSP Server** from the Command Palette — an
already-running server does not re-read `.compile`.

## Linting

```sh
./Scripts/lint.sh          # lint the whole project, then check the settings-search catalog
./Scripts/lint.sh --fix    # auto-correct the mechanical subset first
```

[SwiftLint](https://github.com/realm/SwiftLint) with `.swiftlint.yml` at the repo root, which excludes
the generated files and the two off-limits files in `DesignSystem/Scrolling/`. The config sticks to
rules that catch defects and stays quiet about style, which is the formatter's business. It does not
lint comments: the comment policy in [standards.md](standards.md#comments) is deliberately not among
its rules. Three choices worth knowing:

- `empty_count` is **disabled**. `PaletteRowIndex` has a `count` but no `isEmpty`, so the rule's
  rewrite of `count == 0` to `isEmpty` does not compile on it.
- `force_try` and `force_cast` are errors. The AX bridges cast a `CFTypeRef` to `AXUIElement` or
  `AXValue` after checking its `CFGetTypeID` with `unsafeDowncast`, since `as?` on a CF type does
  not compile.
- `optional_data_string_conversion` is **disabled**. `String(decoding:as:)` is the deliberate choice
  for process output, byte-truncated text and fetched pages: one invalid byte becomes U+FFFD
  instead of losing the whole string.

`line_length` warns at 130 characters, a backstop above the formatter's 110-character code line; a
comment's own cap is 100. Errors block, warnings do not. No workflow runs this script;
CodeRabbit runs SwiftLint on each PR but not the settings-search check, so run it locally before you
open one.

## Formatting

```sh
./Scripts/format.sh            # format Blitz/ and Tests/ in place
./Scripts/format.sh --check    # report what would change, write nothing (exit 1 if any)
```

`swift-format` from the Xcode toolchain — the same binary sourcekit-lsp formats with, so ⌘S in VS Code
and this script cannot disagree. `.swift-format` at the repo root tunes it to this tree — 4-space
indent, a 110-character line for code, existing line breaks respected; without it the stock config
defaults to 2-space indent and rewrites every file.

Every `*.generated.swift` file is excluded: formatting one is hand-editing it, and the next
`node Scripts/gen-emoji.js` would revert it. swift-format also refuses any file that does not parse, so
a failure from either command is a syntax error rather than a tooling problem — and it is why ⌘S looks
like it does nothing while a file is mid-edit with unbalanced braces.

**It restructures code, not only whitespace**, so it is not part of the bar in
[testing.md](testing.md#definition-of-done). Run it on the files you touched and read the diff, rather
than over the whole tree in a change about something else.

## Generated data

These files are emitted by scripts and must never be hand-edited. The three data generators download
their sources, so run them online; commit every result:

```sh
node Scripts/gen-emoji.js            # -> Blitz/Features/Emoji/Model/EmojiData.generated.swift
                                     #    + Blitz/Resources/EmojiKeywords/<language>.txt
node Scripts/gen-currencies.js       # -> Blitz/Features/Calculator/Model/CurrencyData.generated.swift
node Scripts/gen-countries.js        # -> Blitz/Features/Calculator/Model/CountryZoneData.generated.swift

cd Scripts/raycast-runtime && pnpm install
node gen-enums.mjs                   # -> Scripts/raycast-runtime/src/api/enums.generated.js
node build.mjs                       # -> Blitz/Resources/RaycastRuntime.generated.js
```

`gen-enums.mjs` reads the `@raycast/api` type definitions, so it needs re-running only after that
devDependency moves; `build.mjs` bundles the runtime and runs after any change under
`Scripts/raycast-runtime/src/`. The runtime is committed so building the app never needs Node — see
[extensions.md](features/extensions.md#working-on-the-runtime).

`gen-emoji.js` also writes one CLDR keyword pack per language in its `KEYWORD_LOCALES`; adding a
language is one line there. Pass a directory to keep the downloads between runs:
`node Scripts/gen-emoji.js /tmp/emoji-sources`.

`gen-countries.js` joins IANA's `zone.tab` with CLDR's `en` territory names on the ISO 3166 code. Re-run
it when IANA adds or moves a country's zone; see [calculator.md](features/calculator.md#time-zones).

`gen-currencies.js` joins three sources on the ISO code: the **fiat rate feed**'s own quote list — the
same feed `CurrencyRateStore` fetches rates from, so the table and the rate source cannot drift apart
— **Unicode CLDR**'s `en` currency data, which supplies display names, signs and the singular/plural
noun, and **CLDR's supplemental currency data**, which says which codes are still spent anywhere. That
last one is not optional: the feed carries no retirement metadata and quotes codes their countries
abandoned years ago. Both CLDR files are read from the pinned `cldr-json` checkout rather than the
host's `Intl`, whose output shifts with the local ICU version and would make the file unreproducible.

Only unambiguous data is emitted. Anything two currencies claim — `dollars`, `pounds`, `krona` — is
left out and decided by hand in `CalcCurrency.contested`. The crypto tickers aren't generated at all:
they have no external source of truth, so `CalcCurrency.crypto` is hand-written, and that same list is
the set of symbols the fetch asks for. Re-run the script when a currency is added or retired; nothing
breaks in the meantime, since an unquoted code just reports "no exchange rate".

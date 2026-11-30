# App launcher & root search

`AppIndex.scan()` runs off-main, enumerates the user's search scopes, and keeps every distinct
installation: an entry's id is its symlink-resolved path, so a bundle two scopes (or a symlink) reach
is indexed once. Copies that share a bundle ID all stay in launcher search; `AppIndex.apps`, which
Settings, the app pickers and the chat tools read, keeps one **primary installation** per bundle ID
(the earliest scope wins; within one folder, the newest `CFBundleShortVersionString` does).

Copies share everything keyed by bundle ID — alias, visibility, ranking, favorite and global
shortcut — and each copy's `primaryInstallationID` names the primary. Favorites and Suggestions show
the primary while the other copies stay in the rest of the list. `AppIndex.matches`, behind the app
picker, maps a matched copy back to its primary, and so does a copy's Configure Command. When names
collide, the subtitle carries the version, plus the folder when the versions match or one is missing;
an app alone keeps none. ↵ opens
the selected path with `allowsRunningApplicationSubstitution` off, so a different running version
can't stand in for it, and Restart reopens that same path; bundle-ID launches such as Window Layouts
keep the system's substitution. Uninstall is not offered while copies share a bundle ID, since their
support files and preferences are shared too.

`./Scripts/run-tests.sh app-installation-test` covers the index and the app-wide preferences.
`BLITZ_TEST_APP_LAUNCH=1` (or `--launch`) adds native fixture apps that check launch, quit and restart
per path; checks that need workspace notifications report as skipped when the session gets none.

## Invariants

- **`AppEntry.Kind` is the only thing that says what an entry is.** One case per launcher section, per
  `VisibilityStore` category and per Settings pane — never re-derive a category by sniffing an entry ID.
  A new category means a new case, a slice in `AppIndex.publishEntries()`, and the matching filter in
  `LauncherList.rows`, in that order.
- **A category's switch is a master switch, not a list filter.** `VisibilityStore.isKindEnabled` gates
  `orderedResults` *and* `HotKeyManager.perform`, so `Enable Applications` off stops the per-app chords
  as well as the rows. Its Settings switch stays available while the application
  list disables beneath it — the guard sits in the one dispatch funnel, the way each feature switch
  already guards its own. The per-item "Show in launcher" switch on the item's page is the narrow
  tool: it hides one row and leaves that row's shortcut firing, and **Hide from Search** in the ⌘K
  menu turns it off for the kinds whose pane can turn it back on — **Hide from Root Search** for the
  two whose editor carries its own switch instead. A new category must be wired into
  `VisibilityStore.allowsHotKey`, or its chords keep running while its pane reads off.
- **One command, one pane, one switch.** `SettingsTab.ownedCommands` is the whole table of which pane
  lists a command's shortcut, alias and launcher checkbox. A feature that names its commands there
  already decides whether they exist, so `Enable Commands` neither lists nor gates them — two switches
  over one row is how somebody ends up with Notes on and its shortcut dead. Everything the table does
  not name belongs to Settings › Commands and answers to that switch.
- **The ranking lives in pure files.** `Model/LauncherMatch.swift` (the scorer),
  `Model/LauncherOrder.swift` (the comparator) and `Model/LauncherSuggestions.swift` read nothing
  but their arguments, so `fuzz-test` compiles the shipped code. Changing a rule means changing
  [Ranking](#ranking), never adding a tuning constant.
- **`Model/EntryNaming.swift` is the only place a name is decided, for every kind alike.** A producer
  fills `EntryNaming.Sources` — title, alternate titles, subtitle, keywords — and `profile(for:)`
  lowers it to the `SearchProfile` the comparator reads. A new naming criterion picks one of those four
  fields; needing a fifth means the criterion was modelled wrong.
- **`EntryNaming.profile` runs over every kind, once per index change**, so a naming rule can never
  apply to applications and quietly skip snippets — and nothing is built per keystroke. `AppIndex.scan`
  names the app slice on its own, off-main: transliterating a CJK index is ICU work, and
  `publishEntries` runs on the main actor whenever any unrelated slice changes.
- **The fields stay separate.** Which field matched is half of what the comparator reads — an exact
  subtitle, an exact alternate title and a keyword hit are three different rules.
- **The stores take their environment as parameters.** `Model/LauncherRankingStore.swift` takes its
  clock via `now`, and it and `Model/LauncherQueryHistoryStore.swift` their path via `fileURL`, so
  `ranking-test` and `query-history-test` never touch the real files; `scopes-test` covers
  `Model/SearchScopes.swift`.

## Search scopes

`SearchScopes` (`Launcher/Model/SearchScopes.swift`) owns the paths; the list is user-editable in
Settings → Applications → Search Scopes and persisted as `AppSettings.searchScopes`.
A scope is either a directory or a single `.app`
bundle, stored tilde-abbreviated so the UI reads cleanly and a settings backup stays portable.

Enumeration descends **one subfolder deep** — a scope's own `.app` children, plus any inside an
immediate subfolder, are indexed. That catches vendor-folder installs like
`/Applications/Blackmagic Design/DaVinci Resolve.app` without the folder needing its own scope.
The walk stays bounded rather than fully recursive: an `.app` bundle is a leaf except for
its `Contents/Applications` and `Contents/Developer/Applications` folders, where Xcode ships
Instruments, Icon Composer and Simulator, and a subfolder nested deeper than one level still needs
its own scope.

Directory symlinks work as scopes, subfolders, and embedded-app folders. App paths stay under the
configured scope, not the resolved target. The scan skips links back to an ancestor directory to
prevent cycles.

Within one folder, bundles are listed newest `CFBundleShortVersionString` first, compared as numbers
so `26.6` outranks `9.4`. A tie or an unreadable version falls back to Finder's name order. Because
a bundle ID's first copy is its primary, the newest of two Xcodes in `/Applications` represents the
app in Settings and Favorites, every scan, and the embedded apps follow their parent. Scope order
still comes first: listing an older copy as its own earlier scope pins it. Search keeps every copy.

The defaults cover `/Applications` and `/System/Applications` plus their `Utilities` folders,
`/System/Library/CoreServices/Applications`, the cryptex apps under
`/System/Volumes/Preboot/Cryptexes/App/System/Applications` (this is the only place Safari really
lives — `/Applications/Safari.app` is a symlink flagged hidden, so `.skipsHiddenFiles` never sees it),
`~/Applications`, and `/System/Library/CoreServices/Finder.app`.

Finder ships as an individual bundle scope rather than by adding `/System/Library/CoreServices`, which
holds ~120 background-agent bundles. There is no reliable way to filter those: `LSUIElement`,
`LSBackgroundOnly` and "declares no icon" each also exclude legitimately launchable apps — Raycast,
Stats, Blitz itself, Mission Control, Siri, Time Machine, Screenshot, System Information, Font
Book. Don't reintroduce such a heuristic.

`AppIndex.start(settings:)` observes `$searchScopes`, so an edit re-indexes immediately; overlapping
refreshes collapse into a single trailing scan.

## Search fields

| Field | What lands in it | Compared against | Ranks |
| --- | --- | --- | --- |
| title | the display name | the query read into Latin | yes |
| alternate titles | the bundle's names in the user's other languages and English, a renamed bundle's file name, `CFBundleAlternateNames`, a snippet's keyword | the query as typed | yes |
| subtitle | an extension's title, or a row's own subtitle in its place | the query read into Latin | yes |
| keywords | the declared Info.plist name, an extension command's `keywords`, a built-in command's `CommandID.keywords`, a meeting's calendar, and the title and subtitle joined both ways | the query read into Latin | no — they only make an entry appear |

An entry appears when the user's alias is an exact or prefix hit, or when any field passes the
sensitivity — an alias that is neither counts as one more alternate title. Bundle identifiers and
executable names are not matched.

## Ranking

`fuzz-test` pins the scorer's values and every rule of the comparator.

### The scorer

`LauncherMatch.match` finds the best alignment of the query over one field's text:

| Matched character | Points |
| --- | ---: |
| the query's first, on the text's first | 4 |
| on a word start — just after a separator | 3 |
| anywhere else, a separator on the same separator included | 2 |
| a separator on a different one, like a space on `-` | 1 |
| not adjacent to the previous match | −1 |

Separators are space, tab, newline and `- . / ( ) [ ]`. In an ASCII name a word also starts at a capital
after a lowercase letter (`OrbStack`), at a letter after a digit (`1Password`), and at the last capital
of a run that a lowercase letter follows (`BBEdit`), so `stack` finds OrbStack while `code` stays
mid-word in Xcode. A query separator with nothing to land on is skipped. An equal text is `exact`, above
every score. The alignment keeps a running maximum, so a row costs O(text).

### Sensitivity

**Search sensitivity** in Settings › General › Search decides how loose a hit may be. *L* is the query
length less its skipped separators:

| Setting | A hit shows when |
| --- | --- |
| Low | it aligns at all |
| Medium, the default | `score ≥ 1.5·(L−2)+4` |
| High | `score > 2·L` |

Medium is the default: a run inside a word (`code` for Xcode, `pec` for Accessibility Inspector) shows,
and so does a gapped hit that starts on a word (`pec` for Previous Track), each ranked below the
stronger hits. High keeps both out while initials (`vsc`) and later words (`chrome`) still land; Low
shows anything that aligns.

### The comparator

The first rule that separates two entries decides:

1. An exact alias.
2. A boosted term — `ai` for Quick AI, `chat` and `agent` for AI Agent — unless the other entry is
   used more.
3. Past three characters, an exact title or alternate title.
4. An exact past search term.
5. An exact subtitle, so typing an extension's title lists its commands.
6. An alias prefix.
7. A past search term that starts with the query.
8. A past search term of three or more characters that the query runs at most three past.
9. The best score over the title, alternate titles and subtitle.
10. Frecency.
11. The title's own score.
12. A title or alternate title that starts with the query, so `ap` puts App Store above AirPort
    Utility, which reaches the same score by skipping to `Port`.
13. Kind priority.
14. The name, compared numerically.

Two entries that both meet rule 3 go by search-term strength, then frecency; both meeting rule 4 go by
frecency; both meeting rule 5 go by frecency, then the title's own score. The tiebreak settles the rest —
what the empty list sorts by too — and is frecency, then having an alias, then kind priority, then the
name. Rule 5 applies at any length, which is why `zed` lists the Zed extension's commands above
the Zed app: rule 3 only protects an exact title past three characters.

### Kind priority and boosts

- **Apps win the ties.** `KindDescriptor.rankPriority` puts applications (4) above command-like kinds
  (3), quicklinks and marked contacts (2), and System Settings panes and meetings (1), so a
  first-party app is never shadowed by the Blitz command named after it: Calculator over
  Calculator History.
- **Two boosted commands.** Only Quick AI and AI Agent carry boosted terms (`CommandID.boostedTerms`);
  boosting Show Notes would shadow Apple's Notes.
- **Two entries with the same alias** fall through to the next rule.

`settings` is the case these were measured against. Apple declares `Settings` in System Settings'
`CFBundleAlternateNames`, so it is an exact alternate title and wins rule 3; the command is named
`Blitz Settings`, like About and Quit, so nothing ties it there.

## One fold, everywhere

`FuzzyMatch.normalized` is the only text fold in the launcher: NFC precomposition, format scalars
stripped, then `[.caseInsensitive, .diacriticInsensitive, .widthInsensitive]` with `locale: nil`.
`SearchText` applies it once per field and once per query, learned search terms are stored in it, and
alternate-name dedup, category lookup and rename dedup all call it. A full-width IME query therefore
matches, and is learned, under the same key. ASCII text skips ICU entirely on a fast scalar check.

## Names in the user's language

`BundleLocalization` reads both `InfoPlist.loctable` and `<code>.lproj/InfoPlist.strings` for
`Locale.preferredLanguages` plus English. This matters because `CFBundle` resolves only
`InfoPlist.strings`, and every app under `/System/Applications` translates in the loctable alone — so
all 65 of them read English on every Mac, whatever language it is set to.

A tag carrying a script is read under more codes, because no one folder name covers it: a
`zh-Hans-US` Mac also reads `zh-Hans`, the folder most third-party apps ship, then its own region
`zh_US`, then `zh_CN`, the script's home region and the key Apple's own loctables use. A script-only
`zh-Hans` maximizes to reach the same home region. A region is read only when it writes the tag's
script, so `zh-Hans-HK` skips the Traditional `zh_HK`, and `zh-Hant-HK` reads `zh_HK` before `zh_TW`.
A tag without a script otherwise keeps its exact, underscore and bare-language forms. Bokmål (`nb`)
additionally reads `no` after `nb`, because Apple's Norwegian loctables use that key; an explicit
`nb.lproj` still wins. Other languages, including Nynorsk (`nn`), gain no alias.

The user's own language wins the **display name**, so a row reads the way Finder reads it. The rest,
English included, ride along as alternate titles, matched as typed and never transliterated.

**A bundle ships no table for the language it is already written in, so `CFBundleDevelopmentRegion`
places its untranslated name — an app's file name, a pane's `Info.plist` — in the walk at that
language's own position.** Apple omits a loctable's `en` key exactly when the base name already says
it in English: `Tips.app`, `Calculator.app` and `AppleIDSettings.appex` all do, and without this the
walk fell straight past English into whatever *second* language the Mac listed, so an English Mac
with Russian under it labelled them `Советы` and `Аккаунт Apple`. A real table for that same language
replaces the base name outright — `VoiceMemos.app` does ship `en`, so `Voice Memos` is its English
name, and a pane's `TrackpadExtension` is never indexed for `text` to find. The app scan still adds
every file name as an alternate title. Reading the `en_GB` those bundles *do* carry is the wrong
repair: it relabels `Print Center` as `Print Centre`. Below the development region the walk carries on,
so every language under it stays indexed as an alternate title. The region is canonicalized before it is
matched, because `CFBundleDevelopmentRegion` still ships its pre-BCP-47 spelling — Safari's and
Terminal's read `English`. Norwegian development regions resolve as Bokmål, and both `nb` and `no`
translations are checked before falling back to the untranslated name. `AppDisplayName.inInfo` reads
the `-macos` variant of each key before the bare one, the way `CFBundle` does: Image Playground's
loctable spells the bare `CFBundleDisplayName` `Playground` and only the suffixed key
`Image Playground`. A non-English user finds their app by the name they see *and* by the English
name the vendor advertises.

### Non-Latin names

A title, subtitle or keyword in another script is matched through its Latin reading, and the query is
read the same way, so a name typed in its own script is still an exact hit. `ScriptRomanization.latin`
routes per script and keeps one space between words, which is what lets both `wx` and `weixin` reach
`微信` (`wei xin`) through word starts: no initials are minted.

| Script | Rule | Example |
| --- | --- | --- |
| Han | ICU `.mandarinToLatin` | `微信` → `wei xin` |
| Japanese | the kana only — ICU would read the kanji as Mandarin | `メモ帳` → `memo` |
| Cyrillic | an explicit BGN table — ICU is scientific, and users are not | `Телеграм` → `telegram` |
| everything else | ICU `.toLatin` | `Ελληνικά` → `ellenika` |

It fires only when transliteration actually changes the letters: `Adobe — Creative Cloud` and
`Café Noir` are Latin already. **Kanji readings are not solved, only routed** — a Japanese app whose
name is pure kanji gets a Mandarin reading, which is why the English localization is indexed too.

**Only what an entry is called in the user's languages is indexed.** Spotlight's
`kMDItemAlternateNames` merges every language a bundle ships — Safari's lists `浏览器` and `사파리` — so
romanizing them would let `ll` and `sap` find Safari on an English Mac. Nothing reads Spotlight:
localized names come from `BundleLocalization`, which walks the same loctables Spotlight indexes
(every `kMDItemDisplayName` in the default scopes is among its names), and an app's other names come
from its own Info.plist.

A renamed bundle is the other half. A Finder rename never touches `CFBundleDisplayName`, so the
on-disk basename is indexed as an alternate title — rename `Slack.app` to `Work Chat.app` and both find
it. Each installed copy keeps its own names and URL, so a renamed copy never lends its name to a
different installation.

### Subtitles

An extension's title is the subtitle of every command it ships; a command's own manifest subtitle takes
its place, and the title then rides as a keyword. A subtitle ranks like a title in rule 9, and an exact
one is rule 5: `brew` lists Brew's commands above any title that merely starts with it, by usage, then
by the title's own score, then by name. The subtitle does not name the entry, so a title scoring the same wins rule 11.

### Category search

A query that *equals* a category's own name lists that whole category under its section header, in the
order the section shows when the field is empty. Both words a kind already carries work — the section
title and the singular label, `Snippets`/`Snippet`, `Window Management`/`Window Command` — read straight
off `KindDescriptor` by `AppEntry.Kind.named(by:)`, so no category name is written a second time and a
new `Kind` case gets its category word for free. `System Settings` names both a category and an
installed application; an entry whose display name equals the query joins the listing, so the app
appears under Applications above the panes.

**A started category name only appends.** At three characters or more, a prefix at the start of
either name or one of its words also takes the category in: `win` and `window` reach Window
Management and Window Layouts, `window man` and `manage` Window Management alone.
`LauncherOrder.CategoryQuery` reads the query through the shared fold and collapses its whitespace,
so case, accents, full-width text and pasted whitespace behave alike; a mid-word substring or a fuzzy
subsequence never expands a category, and shorter queries rank as usual. Such a query never reorders
the ordinary search: its ranked matches, aliases included, lead under Results in relevance order, so
↵ still opens the best one, and the started categories' remaining entries follow under their own
section headers in usage order. `AppIndex.Results.matchCount` marks where the ranked rows end — every
row for an ordinary search, none for an exact category name — which is the one fact `LauncherList`
and `LauncherScreen.sectionStarts` need to draw and jump through the same layout for every query.

Since slice order is section order (`publishEntries`), `categoryListing` and `categoryRemainder` filter
and then sort within each kind's run, as the empty list does, and the sectioned view stays 1:1 with
the flat selection. Visibility still applies downstream. Only the ranked rows are capped: the
launcher shows the first `AppIndex.searchResultLimit` (50) visible matches, cut after visibility so a
hidden entry never takes a slot, because the results list lays out every row on each keystroke. A
category, whole or appended, stays uncapped, matching the empty query. `matches(_:)` itself keeps its
wider limit, since Settings filters its own lists through it, and so also lists a started category's
remaining entries after the real matches; the match memo is keyed on that limit too.

Only the empty query pins favorites and hands out the ⌘-digit slots (`pinsFavorites`); a category
query shows its headers without them. Opening a row records the visit, but the query is learned only
when it did not name or start that row's category — a category word is not a search for the row that
ran, and learning it would teach every window command the same term.

### Contextual commands

A **query-driven** command is one the typed text is the input for, so it is built where it is
offered and never sits in the index. `CommandID.isQueryDriven` names four — **Open in Browser**,
**Create Quicklink** (`createQuicklinkFromURL`), **Run Shell Command** and **Search Web** —
`CommandCatalog.all` filters them out, and `CommandCatalog.isQueryDriven(_:)` is how the
launcher asks it of a row. The last two are [fallbacks](#fallbacks); the first two are the
**contextual** pair, which `CommandCatalog.urlCommands(for:)` builds and `LauncherScreen` offers per
keystroke ahead of the ranked matches, because nothing the index holds answers a typed address
better. Typing a web address or a bare host puts both on top: Open in Browser hands the URL to the
system's default handler through `AppLauncher.open`, and Create Quicklink opens the Quicklinks
editor on it (see [quicklinks.md](quicklinks.md#creating-from-a-typed-address)). Create Quicklink
also needs `quicklinksEnabled`, and is a separate case from the catalog's own Create Quicklink so
the two rows never share an id.

The shape a query has to have is `QuicklinkDestination.detect` returning `.web`, reused rather than
re-written so `github.com` and `https://…` mean the same thing here as they do in a quicklink. The
entry is an ordinary `.command`, so `VisibilityStore` still gates it — Commands off hides the row —
and its `url` carries the destination instead of the catalog's `blitz://` placeholder. Nothing
learns from it and nothing pins it: `LauncherCoordinator.launch` records no visit for a query-driven
row, since a pasted URL is not a term any row should rank under; and ⇧⌘F and ⇧⌘H are both refused,
because a favorite — or a hidden-item key — the empty query can never resolve is dead state a backup
would then carry.

The row prints `AppEntry.subtitle` beside its name — the one field for an entry whose name alone
can't say what it acts on.

### Fallbacks

A **fallback** is the other half of the query-driven idea: a command the query is the input for,
offered under a `Use “…” with…` header **below every result**, whatever the query says. A contextual
row leads because it recognised the query; a fallback trails because nothing did.

`Fallback` (`Launcher/Model/`) is the whole vocabulary — `.builtin(Builtin)` for the seven shipped
destinations and `.quicklink(UUID)` for a user's own. `Builtin` exists rather than a bare `CommandID`
so `FallbackCoordinator.run` is **exhaustive**: another built-in cannot compile without saying where
its query goes. `Fallback.id` is deliberately the row's own `AppEntry.id`, which is what lets a stored
order name a live row across a rename or a reinstall.

| Fallback | Where the query goes | Offered when |
| --- | --- | --- |
| Quick AI | a fresh Quick AI chat, question already sent (`QuickAICoordinator.ask`) | `aiEnabled` |
| Search the Web | the default browser, on the engine chosen in Settings › Fallbacks | always |
| Search Files | the file-search screen, already narrowed | `fileSearchEnabled` |
| Run Shell Command | `/bin/zsh`, in a Blitz terminal window of its own (see [custom-commands.md](custom-commands.md#the-ad-hoc-run)) | always |
| Define Word | the dictionary screen, already showing the entry (see [dictionary.md](dictionary.md)) | the Define Word command is visible in Settings › Commands |
| Search Contacts | the contacts screen, already narrowed (see [contacts.md](contacts.md)) | `contactsEnabled` |
| Search Extension Store | the Store screen, already searching (see [extensions.md](extensions.md#the-store-screen)) | `extensionsEnabled` |
| a quicklink | its first `{argument}` | `quicklinksEnabled`, and the link has a placeholder |

**A quicklink earns a fallback row by declaring a placeholder**, nothing else —
`QuicklinkDestination.containsPlaceholder`. `openQuicklink(id:filling:)` assigns the query to the
first declared argument and opens at once when that was the only one owed; anything still missing
sends the row to Search Quicklinks with its header fields pre-filled (see
[quicklinks.md](quicklinks.md#arguments)). The seed never fills the **selection** field: that one is
not an `{argument}` and is resolved by replacing the context, so seeding it through `userArguments`
would silently do nothing.

**Run Shell Command carries its own switch, not the custom-command library's.** Turning off Custom
Commands hides a library of saved commands; it says nothing about a shell line someone types
deliberately. The fallback's checkbox is the switch. The run is an ad-hoc `CustomCommand` that is
never stored, and it always opens a terminal window — the same window and Stop button a command with
**Open in terminal** gets — whose Run Again re-runs the same line, since there is no library entry to
look up. It sources the shell config (`ll` should mean the reader's own alias) and takes the
runner's default home directory. It has no setting beyond its checkbox: nothing sends a typed line
to an external terminal app any more. See
[custom-commands.md](custom-commands.md#the-ad-hoc-run).

**Search the Web is offered on every install**, so a query no entry matched has somewhere to go
the way Raycast's Search Google gives it. It is query-driven like Run
Shell Command — `CommandID.searchWeb` is never indexed and binds no chord — and `WebSearchEngine`
(pure, covered by `fallback-test`) owns each engine's endpoint. The query fills that engine's one
parameter and nothing else, with `+` encoded, because `URLComponents` leaves it bare and every engine
reads a bare `+` back as a space. The row prints the engine as its subtitle. The choice
(`webSearchEngine`) rides a backup and the settings file: it picks a destination and grants nothing.

**The order and the checkboxes are not in a settings backup.** The fallback list is where an import
could arm shell execution from the launcher, which is the line `snippetsEnabled` already draws:
a flag that grants a capability is never carried by a backup.

`FallbackStore` is a thin persistence shell over `Fallback.ordered(_:by:)`, which is pure and covered
by `fallback-test`: stored ids first, then anything the order has never seen, and a stored id with
nothing behind it — a deleted quicklink — is skipped rather than resurrected. Settings ▸ Fallbacks
lists exactly `FallbackCoordinator.available`, so a fallback whose feature is off is absent from the
pane as well as from the launcher, and reorders through ↑/↓ buttons like a favorite rather than
introducing this codebase's first drag-reorder.

**A fallback row is not a result, and `LauncherScreen.Row` says so.** `.fallback` is its own case
with a `fallback-` prefixed id, because Quick AI can be a ranked hit *and* a fallback in the same
list, and two rows sharing one id would collapse in `ForEach`. That is also why `LauncherList` takes
a `selectedRowID` rather than an entry id. Nothing about a fallback row is learned, pinned or
revealed: `activate` routes to `FallbackCoordinator.run` instead of `LauncherCoordinator.launch`, and
`FallbackActionsMenu` offers only running it and opening the pane.

### User aliases

`AliasStore` (`Launcher/Service/`) keeps one user-chosen alias per entry, keyed by `preferenceKey`
like favorites and learned ranking, so every entry kind — apps, commands, quicklinks, snippets —
can carry one. An alias is deliberate in a way no vendor field is, so an exact hit is rule 1 and a
prefix hit rule 6. Only a hit **from its start** earns those rules; anywhere else the alias ranks as
an alternate title by score, so `dark` finds an alias `toggle light / dark`, while `term` inside
`iterm` never beats Terminal's own prefix. `AppIndex` reads the alias at rank time, keying its
memos on the store's revision.

A launcher row shows its entry's alias as a small chip after the name, so what a badge-bearing
result will answer to is visible without opening anything.

An alias also enters its row: typing it and then a space selects the row and moves the caret into
its first inline field, the way ⇥ does, so `gh blitz` fills a GitHub search without the Tab. An
extension command with a view of its own and no fields opens instead, and what is typed next searches
inside it. Only an exact alias on one of those rows claims the space; anything else types it as
usual (see [palette.md](palette.md#inline-row-arguments)).

Editing lives in Settings only — an alias is one-time configuration like a shortcut, not a
per-invocation action, so the ⌘K menu stays out of it. Visibility is the one exception, and only in
one direction: an unwanted result is noticed while searching, so ⌘K can hide a row, but putting it
back is still the pane's checkbox. Every pane built
on `LauncherItemsSection` puts an `AliasField` on each row, dressed like the `ShortcutRecorder`
beside it; edits store as typed and trim when the field loses focus, and a blank means none. That
list filters by **membership only**, keeping the index's name order — re-ranking it per keystroke
would move the row being edited out from under its own field editor. A pane with a hand-written row
hands `AliasField` the key itself: Settings ▸ Quicklinks passes `Quicklink.entryID`, Settings ▸
Commands passes `CustomCommand.entryID`, Settings ▸ Extensions passes `extension:<name>/<command>`,
Settings ▸ Window Management passes each window command, custom size, layout and room's `AppEntry`
(the same one `AppIndex` publishes), and each dims the field when the entry is hidden from launcher
search, whose entry the ranker never sees.

Aliases ride along in a settings backup (`launcherAliases`), and deleting what an alias points at —
uninstalling an app, deleting a quicklink or custom command, uninstalling an extension — removes it
with the entry's other per-entry preferences.

### Alternate names

`CFBundleAlternateNames` is how Apple names an app's other names: `iCal` for Calendar, `Address Book`
for Contacts, `System Preferences` and `Settings` for System Settings, `iBooks` for Books. They index as
alternate titles, read from the **raw** `infoDictionary`: `object(forInfoDictionaryKey:)` consults
`InfoPlist.strings`, and Calendar's replaces its `iCal` array with the string `Calendar`.
`EntryNaming.usable` (pure, covered by the harness) drops whatever repeats a name the entry already
carries and the untranslated `ALTERNATE_NAME_1` placeholders several ship.

**A row is labelled the way Finder labels it: the localized name if the bundle ships one, and
otherwise the file name.** `CFBundleDisplayName` is deliberately *not* the label — LaunchServices
ignores one that disagrees with the file name, so an app cannot present itself under a name its
folder does not carry, and neither should a launcher row. Visual Studio Code is the case that shows
it: `Code.app` would be labelled `Code`, but the folder, Finder, the Dock and the user all say
`Visual Studio Code`. Over the 83 bundles in the default scopes this rule matches
`FileManager.displayName` exactly; labelling by `CFBundleDisplayName` misses on that one.

The declared name is not thrown away — it rides along as a keyword, so `code` still finds Visual
Studio Code. Leave `Bundle.installedAppName` on
`object(forInfoDictionaryKey:)` where it is still read: forcing an English name out of `infoDictionary`
looks equivalent and is not, because FindMy's raw `Info.plist` names it `FindMy` while `Find My` lives
only in the loctable.

A loctable read costs ~0.2 ms per bundle and the scan reruns on every launcher open, so
`BundleNameCache` memoizes the names per bundle path and re-reads only when the bundle's modification
date moves. Each pass is seeded from the last and keeps only what it looked at, so uninstalled apps
fall out instead of accumulating; a changed system language drops the whole table, because the names
in it are in the old one. `SettingsPaneScanner` runs the same `BundleLocalization` walk for the
`.appex` panes, and retires its cache when either the extensions folder or the language list moves.
Headphones and Battery are named junk or nothing in every table, so their `nameOverrides` entry
replaces the walk.

## Learned ranking

`LauncherRankingStore` keeps one `LauncherVisit` per entry, keyed by `preferenceKey`: a frecency anchor,
when the entry was last opened, and its three most recent distinct search terms.

```
score(t) = max(1, e^(λ·(anchor − t)))          λ = ln 2 per 10 days
a visit: anchor = t + ln(score(t) + 100) / λ   so the score rises by 100
```

The anchor is stored rather than the score because a later anchor is always the higher score, so the
order holds as time passes and nothing is rewritten on a clock tick. An entry whose anchor has passed
scores 1, exactly like one never opened, and is pruned on load. Its search terms steer the comparator
only while the score is above 1 and the entry was opened in the last 17 days, which is what lets a
stale habit stop overriding the alignment.

Every pick through `LauncherCoordinator.launch` is a visit, with the query as it was typed: a list
click, a result, a favorite by ⌘-digit, the ⌘K Open row. A global shortcut
is not a visit, and neither is a fallback or a query-driven row. A category listing records the visit
and not the word. `rank` reads the store once per pass through `snapshot()` — one clock read, not one
per candidate — and the memos key on the ranking, alias, visibility, favorites and shortcut revisions
and the sensitivity, so a launch or a reset invalidates them.

Learned data stays on device in `launcher-ranking.json`; a result that has learned ranking offers a
per-item reset in its Actions menu, and users can clear all learned ranking in General Settings.

## Search history

↑ at the top of the list puts the last search back in the field, as Raycast's root search does, and
each further ↑ steps one search older while the field still reads the entry it recalled. ↓ walks back
the other way, one search newer, and from the newest it empties the field again. ↓ answers only while
`PaletteState.recalledQueryIndex` is set, so a plain ↓ down the list is never taken from it. Editing
the query ends the walk, so from then on both arrows move through the list again. ↑ at the oldest
entry, or with the highlight below the first row, also moves through the list. The check runs ahead
of the compact bar's guard, because an empty field is exactly where a recall starts, and a recalled
query expands the bar like any typed one.

A search is recorded when `LauncherScreen` acts on a row with ↵ or a click: a result, a fallback or
a card. That is wider than a visit, because a fallback and a copied calculation are exactly the
searches worth typing again. A row a shortcut opened root search onto records nothing, because its
name was never typed. **A query run through the Run Shell Command fallback is never recorded**,
because a shell line is where a token or a password ends up. `LauncherScreen` passes the row's `LauncherQueryHistory.Origin`, and the pure model
drops a `.shellCommand` search before it touches the list.

`LauncherQueryHistory` is the pure half: newest first, a repeat moved to the front, trimmed, at most
20 searches of at most 256 characters. `LauncherQueryHistoryStore` owns it on `AppCore`, and
`LauncherCoordinator.queryHistory` is that store. It persists to `launcher-history.json` in
Application Support with the ranking store's shape: detached, chained writes, and `flush()` for
whoever reads the file back. **Remember search history** in General settings
(`launcherSavesSearchHistory`, `search.savesHistory` in `settings.json`, carried by a settings
backup) is on by default. Off keeps searches in memory for the session only, and deletes the
file at once; a store opened with it off deletes a file left behind too. **Search history — Clear…**
beside Learned ranking empties the list and the file. The history travels with a backup's Launcher
Learning as `learning/queries.json`, but only while it is being saved: a history kept in memory must
not leave through a backup either.

## The empty list

Favorites, then Meetings, then Suggestions, then one section per kind. Meetings sit above
Suggestions because a meeting is worth opening only until it ends. Each kind section is sorted by
the tiebreak, so what the user opens comes first and never-used entries still read alphabetically
below it. Meetings are the exception: they keep the agenda's soonest-first order, so the next one
always leads. The sort runs within each contiguous kind run of the publication order,
so the sectioned view stays 1:1 with the flat selection.

### Suggestions

`LauncherSuggestions.select` chooses at most five from every visible entry that is not a favorite, a
meeting, an AI command or Blitz itself. AI is the lowest priority, so Quick AI and AI Agent are
never suggested, however often they are opened:

1. up to two apps or extensions installed in the last five minutes and never opened —
   `AppEntry.installedAt` is the bundle's added-to-directory date;
2. entries with a score above 1 and no bound shortcut, in empty-list order — a shortcut is already the
   faster way in;
3. while fewer than five, built-in commands with no alias or shortcut, by
   `CommandID.suggestionPriority`: Clipboard History, Search Files, My Schedule, Search Emoji &
   Symbols, then Create Quicklink and Create Snippet. A command whose feature is off is absent from the
   index, so it is never offered.

A suggested entry leaves its kind section below, so no row appears twice. `AppIndex.Results` carries
`favoriteCount`, `meetingCount`, `suggestionCount` and, for a typed query, `matchCount`, which
`LauncherScreen` hands to `LauncherList` for its leading headers — the favorites prefix as
`pinnedFavorites`, merged with file favorites (see [Favorites](#favorites)). **Show suggestions** in Settings › General › Search turns the section
off (`launcherShowsSuggestions`, carried by a settings backup). `HotKeyManager.revision` is part of
`AppIndex`'s results key, because binding a shortcut takes an entry out of the section.

## System actions

Their catalog, funnel, confirmations and feedback are in [system-actions.md](system-actions.md).

## Window commands

`WindowCommandCatalog` supplies the 32 window actions as a static slice, published as a whole by
`AppIndex.setWindowCommandsVisible(_:)` and shown under a "Window Management" section. Like system
actions they carry dedicated global hotkeys (`AppEntry.hotKeyAction` returns `.windowCommand(id:)`),
so launcher rows render keycaps for them. Their per-command shortcut and visibility controls live in
Settings › Window Management rather than a launcher-category pane of their own — the same call already
made for snippets. The feature ships off. User-defined custom sizes join the same section as their
own slice, `AppIndex.setCustomWindowSizes(_:)`, published right after the catalog. See
[window-management.md](window-management.md#custom-sizes).

## Window layouts

`WindowLayoutStore` supplies its slice the way custom commands do, sorted by name, published
immediately **before** the window commands so the two read as one family. Their per-layout shortcut
and launcher checkbox live in Settings › Window Management beside the commands', and
`windowLayoutsShowInLauncher` takes the section and its two commands out together. See
[window-layouts.md](window-layouts.md).

## Rooms

`RoomStore` supplies the `.windowRoom` slice the same way, sorted by name and published between the
window layouts and the window commands; `LauncherList.rows` mirrors that position. ↵ on a room
enters it through `RoomCoordinator.enterRoom(id:)`, which hides the palette itself. The section and
the two room commands leave together with `windowRoomsShowInLauncher`. See
[window-rooms.md](window-rooms.md).

## Quicklinks

`QuicklinkStore` supplies its slice the same way custom commands do, sorted pinned-first then
alphabetically by `Quicklink.precedes`. Only the name is indexed — a URL is a subsequence of nearly
any query — and a per-item "show in root search" flag filters the slice before it is published. The
four Quicklinks commands are dropped from the built-in slice in the same publish while the feature is
off, so a toggle can't leave the section and its commands out of step. See
[quicklinks.md](quicklinks.md).

## Apple Shortcuts

`AppleShortcutCoordinator` reads the Shortcuts app's library through `/usr/bin/shortcuts` and supplies
it as its own slice right after Quicklinks, re-reading on every launcher open. Only the name is indexed,
and the entry id is keyed on the shortcut's UUID, so an alias or binding survives a rename in
Shortcuts. See [apple-shortcuts.md](apple-shortcuts.md).

## Custom commands

`CustomCommandStore` supplies user-authored entries to `AppIndex` without joining the off-main
application scan. Custom commands are their own alphabetized section ahead of the built-in Commands
section, and reuse fuzzy ranking, favorites, visibility, keycap rendering and the launcher's flat
selection.

Only the display name is indexed. Activation resolves the stable UUID through the store and dispatches
to `ShellCommandRunner`; see [custom-commands.md](custom-commands.md) for persistence, hotkeys and
execution semantics.

## Quick Actions

`AppEntry.Kind.quickAction` is one section holding both halves. `CommandID.fixGrammar`, `.rewrite`,
`.translate` and `.summarize` publish the shipped four while `quickActionsEnabled` is on, each
carrying the action's own title and glyph so the launcher row and the settings row can never drift.
`CommandID.init(_ action: BuiltInQuickAction)` is exhaustive, so a fifth cannot reach the launcher
without one. They report `CommandID.entryKind`, the one place a catalog command claims a section other
than Commands.

Custom actions arrive through `AppIndex.setCustomQuickActions` as `quick-action:<uuid>` entries,
sorted by when they were made, and bind `HotKeyAction.quickAction(id:)`.

Quick Actions are one of the panes in `SettingsTab.ownedCommands`, so `Enable Commands` does not reach
them. **There is deliberately no `Enable Quick Actions` category toggle** either: a
`LauncherItemsSection(kind: .quickAction)` would be a second switch over rows the pane already lists.

Activation hands the action to `QuickActionCoordinator.run(_:)` **without** hiding the palette first:
the coordinator reads the displaced app and then hides, because after the hide the frontmost app is
Blitz. See [quick-actions.md](quick-actions.md).

## Notes commands

`CommandID.showNotes`, `.createNote`, and `.searchNotes` publish the three Notes entry points while the
feature is enabled. Activation hides the palette without restoring focus and calls the matching
`NotesCoordinator` action; each `HotKeyAction` reaches that same boundary and rechecks enablement.

`AppIndex` projects the three commands together from `notesEnabled`, independently of File Search and
Quicklinks. They represent collection actions rather than individual notes, so Notes adds no
`AppEntry.Kind` or launcher section — it owns them through `SettingsTab.ownedCommands` instead, which
is what keeps them out of Settings › Commands while they stay in the launcher's Commands section. See
[notes.md](notes.md).

## Live Transcript commands

`CommandID.startLiveTranscript` and `.stopLiveTranscript` are projected together from
`liveTranscriptEnabled` through `setCommandsVisible`, and then **listed one at a time** through
`setCommandsListed`, following the session's phase, so the launcher never offers the one that would
do nothing. Unlisting leaves a command enabled, so both global shortcuts keep working. They are the
first built-in commands with `CommandID.keywords` — record, recording, transcribe, meeting, call —
which `CommandCatalog` hands to `AppEntry` like an extension command's. See
[live-transcript.md](live-transcript.md).

## Pane-owned commands

`SettingsTab.ownedCommands` names, per pane, the commands that pane lists itself. `CommandID.owner`
inverts it once into a lookup, `CommandCatalog.makeEntry` stamps the answer onto `AppEntry.settingsOwner`,
and three places read it: `FeatureCommandsSection` draws the pane's rows from it,
`LauncherItemsSection` filters an owned row out of Settings › Commands, and `VisibilityStore` skips the
category gate for it in both `isVisible` and `allowsHotKey`. Stamping the entry rather than sniffing its
id is what keeps "which pane owns this" out of the entry-ID namespace.

Fifteen panes own commands today — AI, Quick Actions, File Search, Notes, Snippets, Navigation,
Window Management, Clipboard, Emoji, Calendar, Reminders, Contacts, Live Transcript, Quicklinks and
Extensions. What
is left in Settings › Commands is the set no feature switch governs: Calculator History, Open Camera,
Scan QR Code, the three backup commands, Check for Updates, Show Welcome Tour, Blitz Settings, About and
Quit.

A pane's list is also its display order, so `CommandID`'s declaration order is grouped by owner.
Nothing keys on that order — `CommandCatalog.all` sorts by name and every preference keys on the raw
value — so a command may be moved between owners without migrating anything.

## Navigation commands

`CommandID.switchWindows` opens every running app's windows as a palette screen,
`CommandID.switchWindowsBackwards` opens the same screen and steps it the other way, and
`CommandID.searchMenuItems` does the same for the front app's menu bar. All three are plain command
entries — no new `AppEntry.Kind` and no `VisibilityStore` category — owned by Settings › Navigation
through `SettingsTab.ownedCommands`, so `navigationEnabled` is their switch. Their invariants and
internals live in [navigation.md](navigation.md) and [menu-search.md](menu-search.md).

> **Invariant:** `Tests/fuzz-test.swift` compiles the real `Launcher/Model/LauncherMatch.swift` and
> `LauncherOrder.swift`, so both must stay Foundation-only and pure. There is no copy of the ranking
> to keep in sync.

The ranking harness covers the frecency curve, search-term retention and its 17-day gate, pruning,
persistence and both reset paths; see the command in `development.md`.

Launcher rows ask for the point size they actually draw at, scaled by the
view's `displayScale`: 24/26/29pt becomes 48/52/58px at 2×. `IconCache` still rasterizes through its
96px canvas first — AppKit picks the representation and the drop shadow from that size — and then
keeps only the row-sized bitmap, in a 6 MB cost-capped row cache separate from the 12 MB one.

That cache holds **one size per path and stamp**: switching interface size replaces each entry
rather than accumulating all three. A lookup carrying a different size is a miss, so a row can never
paint a bitmap meant for another layout. Everything else — settings, symbols, artwork — keeps the
96px path and the persistent 12 MB cache, about 340 icons at 36 KB each. Fitted file-row icons keep
their own transient 8 MB cache, purged when its palette list disappears.

Every image cache in the app fits one budget: 28 MB survives a palette close (these two, the
clipboard's two 4 MB row-tile caches and 2 MB of extension icons) and 40 MB more lives only while
the palette is up (fitted icons, the 8 MB image and 16 MB file previews, 8 MB of extension images).
At most 68 MB in all, so a full set still leaves the app under its 100 MB.

A file-icon key carries a `FileIconStamp` as well as the path — the bundle's own modification and
attribute dates plus its `Icon\r` — because pasting a custom icon in Finder leaves the bundle's
contents alone, so a path-only key served the bitmap decoded first for the rest of the session.
`AppIndex.scan` reads the stamp off-main into `AppEntry.iconStamp`, `EntryIcon.file` carries it, and
because it is part of `iconKey` the re-scan on the next palette open re-decodes exactly the apps
whose icon moved.

## Opening a row

**The ⌘K menu's Open row is the palette's ↵.** `AppActionsMenu` takes the screen's
`activateSelection` as its primary action rather than calling `LauncherCoordinator.launch` itself,
so the row carries the typed argument values, records the query in search history, and stops at an
unfilled argument field exactly as the key does.

**A refused open says so.** The palette hides before an open, so a refusal that went unreported
would look like nothing happened. `AppLauncher.launch` throws what Launch Services refused, and
`AppLauncher.open` and `openSettingsPane(bundleID:)` return whether macOS took the URL; on a
refusal `LauncherCoordinator` — an application, a System Settings pane, Open in Browser — and
`FallbackCoordinator`'s Search the Web call `AppCore.reportOpenFailure`, which raises a
**Couldn’t Open “…”** failure dialog with the row's glyph and the system's reason where there is one.
Clipboard and Apple Shortcuts report through the same call.

**The agent opens through here too.** `mac_open` names an app against the `.application` entries
of the index (`LauncherCoordinator.openToolApps`) and opens it, a path or a link through
`openForAgent`, which leaves the palette where it is and returns the refusal to the model rather
than raising the dialog. See [Agent](agent.md#opening).

## Favorites

`FavoritesStore.keys` is the order — the array *is* the ranking, and it only shows while the query is
empty. It holds entries' `preferenceKey`s and, interleaved with them, files and folders favorited
from [Search Files](file-search.md#favorites): their key is a `file:///` URL, which no bundle ID or
entry ID can spell, with a trailing slash for a folder. The one `favoriteApps` preference and the
settings backup's `favoriteApps` field carry the whole mixed list.

`AppIndex.orderedResults` pins the entry favorites as a prefix of the results and counts it in
`Results.favoriteCount`; a file is not an `AppEntry`, so the index never sees one. `LauncherScreen`
splits that prefix off in `init` and merges it with `FileSearchCoordinator.favoriteFiles` through
`FavoritesStore.orderedItems`, in key order, into `pinnedFavorites: [FavoritesStore.Item]`. The
list, the reorder rows, the chord guards and the ⌘-digit slots all read that one array, so the
visible section and what a move acts on can't disagree. A file row is `LauncherScreen.Row.file`,
id-prefixed `file-` because an application's entry ID is its bundle path, drawn by the Search Files
`FileSearchRow` with its location, and answered by Search Files' own actions (see
[file-search.md](file-search.md#favorites)).

The ⌘K menu carries **Add / Remove from Favorites** (⇧⌘F) plus **Move Favorite Up / Down** (⌥⌘↑ /
⌥⌘↓). A move row is only built in a direction that exists, so the first favorite has no Up row and
the last has no Down.

**Every one of those rows runs the same call its chord does** — the menu is handed a
`FavoriteActions` built by `LauncherScreen` and never touches `FavoritesStore` itself. A row that
mutates the store directly looks identical on screen and then behaves differently from its chord,
because the store knows nothing about where the highlight should land. `FavoriteActions.items`
builds the rows for both `AppActionsMenu` and `FileSearchActionsMenu`.

`FavoritesStore.exchange` swaps two stored positions rather than removing and re-inserting. `keys`
retains entries that `VisibilityStore` hides or that aren't currently indexed, and files that are
missing or whose feature is off — `orderedItems` drops them with `compactMap` and never prunes them,
which is how a favorite survives an unmounted volume — so exchanging the two *visible* keys leaves
every such key on its own slot.

Both actions re-ask `orderedResults` afterwards and restate `vm.selection` against it; the mutation
already invalidated the memo, so that call warms the exact key the next render reads. Where the
highlight lands differs on purpose: a **move** follows the row, since the point of the action is
where that row now sits, while a **toggle** stays with the section rather than chasing a row
across the list — the top of Favorites on add, the neighbour above the one that left on remove.

### ⌘-digit slots

`FavoriteSlots` (`Launcher/Model/FavoriteSlots.swift`) defines ten local palette slots: **⌘1…⌘9 then
⌘0**. They match the physical number row, not the character produced by the current keyboard layout,
so the same positions work on QWERTY and AZERTY. The same slots address pinned Clipboard entries in
that screen; the eleventh favorite is still listed and reorderable, and simply has no slot.

Both palette sizes serve the chords from the same prefix, because `paletteIsCollapsed` already
requires an empty query: **compact implies empty implies `pinnedFavorites` is the visible section**. That
is why `LauncherScreen.pinnedFavorites` feeds the chords and the numbered rows alike, rather than
the compact bar re-deriving an empty-query order of its own. The compact bar draws no favorites, yet
every slot still launches one.

Holding ⌘ swaps each numbered row's kind label for its chord. `PalettePanel` publishes the modifier
into `PaletteState.commandHeld` from `.flagsChanged` and clears it in `resignKey` — not in `prepare`,
which a re-show that preserves state skips entirely. The flag flips **400 ms after** the press, not
on it: every ⌘ chord in the palette starts as a ⌘ press, so revealing on the down edge flashed the
numbering under ⌘↵ and ⌘K. `noteCommandHeld` schedules the reveal and any release cancels it, so a
chord's own tap never outlives its keystroke while a deliberate hold still lights every row. **`AppRow` (and a file favorite's `FileSearchRow`) observes that flag itself**: reading
it any higher would attach it to `RootPaletteView`'s body and rebuild the whole palette on every ⌘
press, where a row-level read re-runs only the handful of rows the `LazyVStack` has realized. The
digit each row shows is carried on its `Row` case from the section build, so no row searches for its
own position.

## Hiding one result

**Hide from Search**, on a result's ⌘K menu and on **⇧⌘H**, writes exactly what the checkbox in
Settings writes — `VisibilityStore.setItemVisible(false,…)` against the entry's `preferenceKey` — so
the row leaves
every search until that checkbox is ticked again. Nothing else moves: the app stays installed, its
favorite, alias and learned ranking survive the round trip, and its shortcut keeps firing, because
`allowsHotKey` gates by category and never by item.

The row is offered only where Settings can undo it, and `KindDescriptor.canHideFromSearch` is that
rule — per kind, and a new `Kind` case has to answer it to compile. Applications, System Settings,
Commands, Quick Actions, System Actions, Window Commands, Window Layouts, Rooms and extension commands each
draw a per-row checkbox in their pane, so they carry it. Snippets do not: their pane lists a record
with its own switches, not a launcher checkbox — a hide nothing in Settings can visibly undo is a
trap, not a shortcut. Quicklinks and custom commands differ: each editor has its own **Show in root
search** switch, so `AppEntry.hidesThroughRootSearchSwitch` offers **Hide from Root Search** on
them, and `hideFromSearch(at:)` clears that `showsInRootSearch` flag through the feature's
coordinator instead of writing `VisibilityStore`; the banner's Undo sets it back.
`AppActionsMenu` adds the query-driven guard the favorites row already uses: a typed URL lives only
for its query and has no preference to write.

Hiding shrinks the list under the action that ran it, so `LauncherScreen.hideFromSearch(at:)`
re-reads the order and drops the highlight into the index the row vacated, clamped to what is left —
the move `selectFavorite` already makes. The palette stays open on the same query, with focus
untouched, and a banner names the hidden row with **Undo**, which makes it visible again — the
action asks nothing first, so the banner is its way back. One function answers both the menu row
and the chord, and it re-tests eligibility rather than trusting the caller, so ⇧⌘H falls through to
whatever else wants the press on a row that offers no such menu item.

## Reveal in Finder

Application and System Settings results expose **Show in Finder** in their ⌘K Actions menu and on
**⌘↵**. Synthetic command results have no filesystem location, so neither the menu row nor the
shortcut is available for them. On the calculator card ⌘↵ instead puts the answer in the search bar
([calculator.md](calculator.md#result-and-rendering)). `AppEntry.canRevealInFinder` is the one rule both the menu row and
the key handler read, so the advertised chord can't drift from the behavior.

`AppLauncher.showInFinder` is every feature's reveal. `activateFileViewerSelecting` leaves the file
viewer to bring itself forward, and macOS refuses that request while Blitz is `.regular` (an open
Settings or About window) yet inactive, which the non-activating palette makes common. Only in that
state does the reveal also open the viewer named by the global `NSFileViewer` default, Finder when it
is unset, so every other reveal is exactly the one system call.

## Copy Deeplink

**Copy Deeplink** on a result's ⌘K menu and **⇧⌘C** put a link on the clipboard that runs the row from
anywhere a URL opens — a browser, a Shortcut, a script, a Stream Deck. Every link but an extension
command's is `blitz://run/<token>`, and the token is the entry's `HotKeyAction.defaultsKey` without
its `hotkey.` prefix: `blitz://run/command:clipboard-history`, `blitz://run/app.com.apple.Safari`,
`blitz://run/quicklink.<uuid>`. Reusing that spelling means a link and a binding can never name an
action two ways, and `HotKeyActionDeepLink.swift` (pure, covered by `deeplink-test`) is only the
inverse. The token is one path segment, percent-encoded with `/` included, since a snippet's id is
a file path. Extension commands keep Raycast's own form; see
[extensions.md](extensions.md#deeplinks).

**A link runs exactly what the row's global shortcut runs.** `AppCore.handleOpenURL` hands the parsed
action to `HotKeyManager.perform`, the same funnel a chord fires, so `VisibilityStore.allowsHotKey`
and every feature's own switch and confirmation gate it identically. That is also why no link can
reach Quit or a query-driven command: `CommandID.hotKeyAction` withholds them from chords, so the
inverse never produces them. An app link toggles the app, as its shortcut does. The row is offered —
and the chord answers — only where `AppEntry.deepLink` is non-nil: never on a meeting, a contact,
a contextual URL row or a fallback.
The link is copied unmarked, so it enters clipboard history; it is
copied in order to be pasted somewhere else.

**A link can carry values**, in Raycast's own `arguments` query parameter — URL-encoded JSON, read
by `ExtensionDeepLink.parseArguments`, so a number or a boolean arrives as text exactly as an
extension link's does. `HotKeyManager.perform(_:arguments:)` hands them on, and only three kinds
read them: a quicklink and a custom Quick Action by `{argument}` name, a custom command by `$n` or
by its argument's name.
Smart Reminder's field is typed, never linked. `blitz://run/quicklink.<uuid>?arguments={"query":"swift"}` opens at once; a value
still missing lands on the same fields its shortcut would, with the supplied ones filled. A chord
passes none. Copy Deeplink hands out the bare link, since the row has no values to put in it.

## Configure Command

**Configure Command** (⇧⌘,) closes the palette and opens Settings on the entry's own page, which
holds its alias, shortcut and launcher switch (`AppEntry.settingsPage`), for every kind a pane lists
as read-only rows — quick actions too, the four Quick Actions owns among them. Any other entry lands on its row instead, scrolled into view and pulsed the way a
Settings search result is. `AppEntry.settingsTarget` is the whole mapping: a pane-owned command lands in that pane's
command section (`SettingsAnchor.commands(ownedBy:)`, exhaustive over `SettingsTab`), every other
kind in its category's list, and window commands in their catalog group's section. An extension
command answers with **Configure Extension** instead, onto its own page. Meetings and contacts have no
row, so neither the menu item nor the chord is offered.

Every list built on `LauncherItemsSection`, and Apple Shortcuts, also types the entry's name into
its filter field through `settingsFilterSeed`, so a long list shows the row rather than burying it.
That field filters through `AppIndex.entries(matching:where:)`: the launcher's own match test
(`LauncherOrder.matching`) over the pane's slice alone, in list order, with neither the ranked
pass's 200-row cap nor its category words.
A lazy row may not be built yet, so that is the only sure way in: the reveal lands on the section
first, and the row's title, once the filter has narrowed the list onto it, carries the pulse. The
seed checks that the list really holds the name, so a search result for the category switch, which
shares the section's anchor, never filters it. Quicklinks and custom commands seed their own lists
the same way, filtering by name and link or command text.

## Dragging an application out

An application row drags its bundle onto the Dock, into a System Settings privacy list, or anywhere
else that takes an app. `AppEntry.canDragOut` — `KindDescriptor.canDragOut`, true for `.application`
alone — is the one rule: a Settings pane or a shortcut dropped on another app opens nothing there,
and every new kind has to say so to build.

The row uses `onRowTap(drag:)` from `DesignSystem/Interaction/RowClick.swift`, the tap-shaped sibling
of the clipboard's and File Search's `onRowClick(drag:)`. A launcher click launches rather than
selects, so the press **activates on the release** — the one moment a press is known not to have
become a drag. A row that cannot drag gets plain `onTapGesture`, so every other kind, the fallbacks
and the lead card keep SwiftUI's own gesture. The operation is **copy only**, as
[clipboard.md](clipboard.md#dragging-out) explains: on the boot volume a file-URL drag would default
to a move, and moving an app out of `/Applications` is never what a launcher should do. The image is
the shared icon bitmap when it is warm and `NSWorkspace`'s otherwise, never a decode, and a landed
drop hides the palette through `PaletteCoordinator.dragLanded()`.

## Quitting and restarting apps

`RunningAppsMonitor` (live from `NSWorkspace` launch/terminate notifications) drives both the row's
running dot and the availability of the running-only actions:

- **Quit Application** — a row of an app's ⌘K Actions menu, shown only while that app is
  running, also bound to **⌃⇧Q** on the selected row. The chord guard mirrors the menu row's
  condition (an `.application` entry that `RunningAppsMonitor` reports running) so the key never
  swallows a press it won't act on, and it's skipped in the compact bar, which shows no row selection.
  `AppLauncher.quit(bundleID:url:)` terminates the instances running from the selected path (a nil
  `url`, which Switch Windows passes, means every instance) and reports whether anything was
  running; the palette only dismisses when something was, and it restores focus unless the app it
  just quit _was_ `previousApp`. `RunningAppsMonitor.isRunning` is per path too, so a second copy of
  a running app shows no dot.
- **Force Quit Application** — the row below it and **⌃⌥⇧Q**, on the same guard and
  the same dismissal. `AppLauncher.quit(bundleID:url:force:)` sends `forceTerminate()` instead, so the
  app gets no chance to save or refuse.
- **Restart Application** — the row above Quit and **⌘R**, on the same guard: all three chords resolve
  their target through `LauncherScreen.runningApplication(at:)`, the single place that condition
  lives. `AppLauncher.restart(bundleID:url:)` snapshots the instances at the selected path,
  terminates them, then reopens that path once every one reads `isTerminated`, polled every 50 ms:
  workspace exit notifications skip background and menu-bar apps. Uninstall waits on the same poll
  through `quitAwaitingExit(bundleID:url:)`. The wait is bounded by a five-second grace: a quit an app refuses, or one sitting behind a save sheet the
  user leaves standing, relaunches nothing and leaves that app running. The palette dismisses the
  moment the quit is asked for and never restores focus — either the relaunch takes it, or the app
  that refused the quit is the one asking for it.
- **Quit All Applications** — a system action. `AppLauncher.quitAllTargets()` is the
  policy (every `.regular` app except Finder — `terminate()` only relaunches it — and Blitz,
  excluded by PID because About/Settings temporarily flips it to `.regular`). `SystemActionCoordinator.quitAllApps()`
  resolves that list **once**, confirms it through `DialogController` (`AppCore.confirm`), then
  terminates exactly what was confirmed. The palette hides before the dialog — it is a floating
  panel and would sit above it.

Every quit but Force Quit is a graceful `NSRunningApplication.terminate()`, so an app with unsaved
work still puts up its own save sheet.

The ⌘K menu samples `isRunning` **once, when it opens** (`RootPaletteView.openActions()`), so an app
launching or quitting elsewhere can't add or drop those rows while the menu is up — the same freeze
the rest of the menu already has ([palette.md](palette.md)). Only `LauncherList` observes
`RunningAppsMonitor` live, for the running dot.

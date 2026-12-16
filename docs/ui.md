# UI & Design System

The design system for Blitz's UI, written so an agent restyling or extending it stays consistent
with what's already there. This documents **Blitz as built** — every rule here maps to code in
`Blitz/`. `DesignSystem/Theme.swift` is the single design-token source.

Read this before touching any view body, `Theme` value, or the panel chrome.

---

## The look, in one paragraph

Blitz is a **command palette**: a borderless floating panel whose surface is just the
OS behind-window blur under a 40% black scrim — there is no gray chrome. Everything on that surface is
white at a fixed alpha ramp. The header and bottom bar **float over the list as fully transparent
overlays**; there are no hard-edged bars, strips, or dividers. Rows don't clip under the bars, they
**dissolve**: a scroll-driven gradient mask ghosts them as they pass beneath. Floating controls (the
action pill, the menu circle, popover menus) are **Liquid Glass**.

That paragraph describes **Dark**, which is the design. Light is the same design with the ink
inverted: a white scrim over the same blur, and a black-alpha ramp at matched stops. Nothing about
geometry, type, motion or state changes between them.

Five load-bearing ideas, in priority order:

1. **Surface = scrim over behind-window blur.** No solid backgrounds. Depth comes from the desktop showing through.
2. **One alpha ramp, never grays.** Ink at fixed stops — white over the dark surface, black over the light one.
3. **Floating bars, not chrome.** Header/footer are transparent overlays; the list fills the whole panel.
4. **Edges dissolve, they don't clip.** Scroll-driven mask, no separators between list and bars.
5. **Glass only on floating controls.** The main surface is never glass; pills/menus/circles are.

---

## Non-negotiable invariants

These are the things that quietly break the look if changed. Preserve them unless the task is explicitly to change them.

- **Dark is the baseline and its values are frozen.** Every `Theme.Colors` token resolves per appearance, and its **dark branch is the literal the forced-dark build shipped** — restated, never recomputed. Retune a light branch freely; touch a dark one only when the task is to change Dark. `AppCore.applyAppearance()` is the only place an appearance is assigned, from `AppSettings.appearance`; `.system` assigns `nil` so AppKit follows macOS.
- **New colors go through `Theme.Colors.ramp(dark:light:)`** (an alpha that inverts) or `adaptive(dark:light:)` (two explicit `NSColor`s, for anything that isn't a plain inversion — `panelScrim`, `layoutPreviewGround`). Never a bare `Color.white.opacity(…)` in a view: it disappears in Light.
- **No grays, no opaque fills on the surface.** Reach for `Theme.Colors.*` instead of `.gray`, `NSColor.windowBackground`, etc.
- **Some things stay fixed in both appearances, on purpose.** The `EdgeDissolve`/`OverflowFade` gradients are **mask luminance, not color** — inverting them breaks the dissolve everywhere. An `ExtensionTint` tile and a tinted `IconCache` tile keep white ink, because a saturated tile carries its own contrast. The selected compact shortcut glyph (`compactShortcutSelectedInk`) also stays white over its contrasting fill. And `IconCache` cannot use a dynamic `NSColor` at all: it rasterizes off-main, so the surface is carried explicitly and is part of the cache key.
- **An icon is drawn for a surface *and* a system icon style, and both move under you.** macOS restyles the icons `NSWorkspace` hands out when System Settings → Appearance → **Icon & widget style** changes, so `IconStyleMonitor` and Blitz's own appearance both call `IconCache.invalidateStyled()`. **The monitor may not invalidate on the notification itself.** AppKit posts `NSWorkspaceIconAppearanceConfigurationDidChange` before IconServices has swapped what `NSWorkspace` vends — measured at 25–120ms behind, jittering run to run — and the images it hands back are live objects macOS restyles in place, so flattening one on the signal freezes the *outgoing* style into a bitmap nothing ever invalidates again. `IconStyleMonitor` therefore polls `IconCache.styleFingerprint()` until the pixels actually move, and only then invalidates. Waiting also sidesteps the cost: re-flattening every icon the instant a restyle begins forces a cold IconServices regeneration, measured at 160× the settled draw cost. That drops the cached bitmaps, bumps every cache key so an in-flight decode cannot repopulate a stale one, and moves `IconCache.style.generation`. **Any view that draws an icon must key its fetch on that generation** — wrap the view's own key in `IconRequest`, or call `IconCache.observeStyle()` where the icon is resolved synchronously in a `body`. It is reached through `IconCache` rather than injected precisely because icons are drawn in menus, popovers and every list, where a missed injection would be a silent staleness bug.
- **No hard dividers between the list and the bars.** The header and bottom bar are `safeAreaInset` overlays with no background; separation comes from `edgeDissolve()`, nothing else. (One deliberate exception: the vertical hairline between a list and its preview pane, as the clipboard and file search screens draw.)
- **The panel corner is clipped once, at the root.** `RootPaletteView.body` ends with `.background(panelScrim) → .background(GlassEffectView()) → .clipShape(RoundedRectangle(26, .continuous))`. Keep that order; the scrim goes _over_ the glass, and the clip is last. While compact the scrim is `.clear` and the `GlassEffectView` is hidden (opacity 0, never unmounted, so expanding never shows a frame without glass): the compact bar's own glass shapes are the surface. Compact also uses a zero root corner radius and a `paletteGlassOutset` drawing margin around the whole root, so its native glass shapes own their contours without touching the window boundary. The window keeps its system shadow in both modes, so the bar stays distinct over a light desktop.
- **Don't use the native scroll edge effect.** Inside a transparent panel it renders a hard-bounded rectangle. Use `edgeDissolve()`, or a gradient `mask` where a surface owns its own fade — `scrollEdgeEffectStyle` draws a *material* where a scroll view meets a safe area, so over a panel that already has `panelScrim` + `GlassEffectView` it composites to nothing, with or without `safeAreaBar`; `QuickActionResultView`'s own gradient mask is the shape to copy. This is a rule about the borderless panels; the Settings window is a titled `NSWindow` whose system titlebar draws the band itself (see "Settings").
- **Test over a light desktop.** Transparency and corner masking bugs only show over bright wallpaper. Dark wallpaper hides them.
- **No `NSAlert`, and no system popover on the palette's surfaces.** Every confirmation, failure report, value prompt and transient readout is Blitz's own SwiftUI surface (see "Dialogs & HUD"), and every palette menu is Blitz's own `PopoverMenu` (see "Liquid Glass") — never `NSMenu`, `NSPopover`, `.contextMenu` or SwiftUI `.popover`. An Aqua alert on an alpha-over-vibrancy app reads as a different product, and its `runModal` run loop keeps Carbon hotkeys firing underneath. Two scoped exceptions: the system share picker (`Platform/SharePicker.swift`), since AirDrop, Mail and Messages are the system's to draw; and Settings and the AI Agent window, stock titled windows whose pickers and menus are SwiftUI `.popover`, `Menu` and context menus by design (see "Settings").
- **Animations follow one switch.** Appearance → **Show animations**
  (`AppSettings.animationsEnabled`, on by default) reaches `Motion.isEnabled` through
  `AppCore.applyMotion()`. It is global for the reason `IconCache` is: a missed injection would animate
  silently. Every `NSHostingView` and `NSHostingController` root applies `motionScope()` — the palette
  and Settings through `paletteEnvironment` and `settingsEnvironment` — which strips the animation
  from every transaction beneath it; a typed host applies it at the end of its view's `body`. A
  `.documentWindow` panel is an `AnimatedPanel` and sets its behaviour with `followMotion()`, and an
  `NSAnimationContext` group takes its duration from `Motion.duration(_:)`. So no animation site
  checks the setting itself, and Reduce Motion keeps trimming movement where it did while animations
  are on. Activity indicators — spinners and `symbolEffect` loaders — keep running, because they
  report work rather than move between states. `Motion.swift` lives in `DesignSystem/`.
- **A dialog has three independent axes; never let one infer another.** The **icon** (`DialogRequest.symbol`, required) is always the *subject's* own glyph — a command being confirmed uses its `SystemAction.sfSymbol`, so the Restart dialog shows the same icon as the Restart row. Tone never picks an icon. The **tone** (`DialogTone`: `.neutral` / `.success` / `.danger`) tints only that glyph. The **button** takes its color from `DialogAction.Role` (`.standard` white / `.destructive` red / `.cancel` secondary), so a red-glyph security warning can still carry a plain white button — as "Import executable commands?" does.
- **Resolve every glyph through `SymbolImage`, not `Image(systemName:)`.** Some catalog symbols are bundled assets in `Assets.xcassets` (`toggleBluetooth`), and `Image(systemName:)` silently renders nothing for those.
- **↵ runs the primary action, Escape cancels, and Cancel always renders leading** (the left button), matching macOS convention. A button never prints its key cap; a deliberate hover reveals its outlined `KeyCapChip` in a `Tooltip`.
- **In the palette, a hover label is Blitz's `tooltip`, never `.help()`**: an AppKit tooltip never appears while the app sits inactive behind the non-activating panel. A Settings window activates the app, so `.help()` shows there and stays the label to use. The tooltip hangs above its control by default; a control in the palette header passes `edge: .bottom`, since above it is off the window, and a label may run to several lines — the chat's attachment pill lists every staged name.
- **A transient readout is a HUD, not a dialog.** `VolumeHUDController`'s box is output volume and mute only, since that one needs an actual level and number; every other success or info confirmation goes through `MessageHUDController`'s pill, whose leading glyph *is* its `DialogTone`, unless it previews something just made with a way back to it, or offers **Undo** for a one-keystroke destructive action that ran without asking — that is `BannerHUDController`'s banner. A pill has no subject to name, so the icon rule above does not apply to it — and that mapping stays file-scoped so nothing can reach for it when building a `DialogRequest`. A new HUD means a new presenter, not a second shape bolted onto an existing controller.
- **Glass is for floating controls, with dialogs as the deliberate modal exception.** The action capsule, menu circle and `PopoverMenu` use it inside the palette; dialogs apply one system `.glassEffect(.regular)` to their root surface. Dialog buttons stay matte so their roles remain legible. Every HUD keeps the lighter `panelScrim` → `GlassEffectView()` → `clipShape` recipe.

---

## Tokens

Source: `Blitz/DesignSystem/Theme.swift`.

`Theme` is the single source of truth. **Never hardcode a spacing/radius/size/color that has a token.**
Add a token rather than a magic number when introducing a new value.

### Interface Size (`InterfaceMetrics`)

`AppSettings.interfaceSize` scales the palette and the surfaces that float with it — the ⌘K menu, the
extension list panel, Quick Actions, dialogs and HUDs. Settings, Onboarding,
Update, About, Notes and the live transcript panel never scale.

`DesignSystem/InterfaceMetrics.swift` stores **only a scale** and derives every value from the `Theme`
literal, so `Theme` stays the one place a number is written down. **In any view a scaled surface can
reach, read `@Environment(\.metrics)` rather than `Theme.Spacing/Radius/Size/Typography`** — the key
defaults to `.standard`, so a shared `DesignSystem/` component renders unscaled in Settings without
being forked. An AppKit site reads `settings.interfaceSize.metrics` where it computes its frame.

A length measured against the **screen** does not scale; a length measured against **our own content**
does. So `hairline`, `paletteTopMarginFraction`, `paletteSnapDistance`, `paletteMinimumVisible`, the
drop-guide dashes, `hudEdgeOffset` and every row *count* stay on `Theme`, as does every chrome token.

Scaling rounds to whole points, once, at the leaf accessor. A **derived** token composes already
scaled parts (`compactHeight`, `menuRowHeight`) rather than scaling the derived result, so an AppKit
frame can never disagree with the SwiftUI view inside it by a point. `interface-size-test` pins all of
this, member by member, including that `.standard` is `Theme` verbatim.

### Spacing (`Theme.Spacing`)

`xxs 2` · `xs 4` · `sm 6` · `md 8` · `lg 10` · `xl 12` · `dialogInset 18` · `xxl 20`

`xxs` is the tight gap between adjacent keycap chips (used everywhere keycaps sit side by side).

Row content insets are `md`; list horizontal inset is `md`; the search icon aligns with rows via
`md * 2`; the `xl` gap after it starts the query on the row titles' column.

Section-header rhythm has two dedicated tokens: `sectionHeaderBottom` (header → first row) and
`sectionSpacing` (gap above every header **except the list's first**, which reads as the previous
section's closing padding). The emoji grid uses the roomier `emojiSectionSpacing` between its tile
groups. See "Section headers" below.

### Radius (`Theme.Radius`)

`panel 26` · `row 10` · `card 10` · `codeBlock 14` · `dialog 20` · `dialogSymbol 16` · `menuPanel 16` · `menu 6` · `menuRow 10` · `barControl 8` · `thumbnail 6` · `keyCap 6` · `recorderKeyCap 4`

`barControl` dresses the header pop-ups (type filter, AI model), which state a value and drop a menu
the way a native pop-up button does — a rectangle, not a pill.

**The footer action group stays a `Capsule`, and so do the buttons inside it.** It is the primary
action, and the pill is the affordance saying so; squaring it off reads as a toolbar. The capsule
also keeps the pair concentric for free — a capsule's radius is half its height, so the inner
buttons land exactly `Spacing.xs` inside the wrapper without either radius being written down.

Notes has no corner of its own: it clips to `panel`, so the two floating surfaces read as siblings.

`dialog` sits between `menuPanel` and `panel` so a dialog reads as a smaller sibling of the palette, not a second palette.

`menu` is the shared small-control corner (sidebar tiles, About link pills); `menuRow` is the slightly rounder hover highlight behind popover-menu rows.

Always `RoundedRectangle(cornerRadius:, style: .continuous)` — continuous corners everywhere, never `.circular`.

#### Concentric corners

**Where two rounded corners sit adjacent and are seen together, the inner radius is the outer radius
minus the gap between them.** Miss it and the curves stop being parallel: the inner corner reads
tight or slack against the one behind it, which is visible long before anyone can name it.

Inside a menu the rule holds exactly, and `menuRow` exists to keep it holding:

| Outer | Gap | Inner |
| --- | --- | --- |
| `menuPanel 16` | `Spacing.sm 6` | `menuRow 10` |

**Alignment to a control outranks it.** Every palette menu hangs off a button, and its edge lines up
with that button's — `MenuPanel.inset` is `Spacing.md`, which is `bottomBar`'s own horizontal padding,
and the header menus use `Spacing.md * 2` to meet the header button in its wider gutter. The buttons
sit directly under the menus, so a 2pt disagreement there reads as broken padding, while the same 2pt
against the panel's corner reads as almost nothing. Anchor to the control, then let the corner fall
where it does: `panel 26` against an 8pt gap would want `menuPanel 18`, and it stays 16.

**It applies only where corners actually meet.** A list row sits mid-panel with the header above and
the bottom bar below, so it shares no corner with `panel` and has nothing to be concentric with —
`row 10` is chosen for the row's own size and stays on the shared scale. Forcing the rule there would
round every row to 18 for no reason.

If a pair ever does need closing, **move the gap, not the curve** — but only once you have checked
what else is anchored to that gap. A radius is shared by surfaces across several features, a
placement constant is not: `Radius.menuPanel` alone dresses the ⌘K menu, the extensions actions
panel, the shortcut-recorder callout and the Notes switcher, and `menuRow` is deliberately equal to
`row` so a row pill is one shape everywhere.

### Size (`Theme.Size`)

`panelWidth 750` · `panelHeight 475` · `headerHeight 36` · `headerPadding 10` · `compactHeight 56` ·
`bottomBarHeight 52` · `barButtonHeight 28` ·
`rowIcon 24` · `resultRowIcon 26` · `keyCap 18` · `recorderKeyCap 16` · `menuButton 36` ·
`clipboardListWidth 290` ·
`menuWidth 276` · `clipboardFilterMenuWidth 200` · `fileSearchFilterMenuWidth 200` ·
`emojiCategoryMenuWidth 220` · `menuIcon 20` ·
`emojiGridInset 16` ·
`settingsSidebar 215` · `settingsRowIcon 20` · `settingsRowButton 24` · `dialogCompactWidth 290` · `paletteGlassOutset 4` ·
`dialogWidth 360` · `dialogButtonHeight 34` · `dialogSymbol 28` · `dialogSymbolContainer 52` ·
`dialogHeaderSymbol 15` · `dialogIcon 32` · `dialogMessageMaxHeight 240` · `bannerWidth 360` ·
`hudWidth 200` · `hudHeight 100` · `volumeTrackHeight 6` · `volumeReadout 38`

Notes adds `noteWindow 520×420` (opening size on a first run only), `noteWindowMinimum 320×220`,
`noteTitlebar 44`, `noteTitleInset 120`, `noteEditorInset 16`, `noteSearchHeight 34`,
`noteFooterHeight 28`, `noteGlyph 16`, `noteEmptyGlyph 28`, and `noteHeadingMenu 220×159`.

The live transcript panel adds `liveTranscriptWindow 420×520` (opening size on a first run only) and
`liveTranscriptWindowMinimum 400×240`, below which the centred status meets the traffic lights and
the action capsule, and `liveTranscriptScrollFade 32`, its list's edge ramp; everything else it draws
with Notes' tokens.

The AI Agent window adds `aiChatWindow 960×660` (opening size), `aiChatWindowMinimum 680×440`, a
sidebar of `aiChatSidebarMinimum 240`–`aiChatSidebarMaximum 340`, `aiChatDetailMinimum 440`,
`aiChatReadingWidth 960` for the transcript and composer column, `aiChatComposerMaxHeight 180`, and
`chatContextGauge 14` for the composer's context ring, `chatContextCard 300` for the card it raises
on hover, and `chatPlanEditor 280` for a plan's editor, past which its Markdown scrolls.

AI › Providers adds `aiUsageBar 110` and `aiVariableName 170`. `segmentLabelInset 13` is what the
system leaves either side of a segment's label once a segmented control has settled.

`keyCap` sizes the palette's keycap chips; `recorderKeyCap` (both size and radius) is the intentionally-smaller Settings shortcut-recorder chip.

### Typography (`Theme.Typography`)

System text styles only — **no fixed point sizes in views**. Two named exceptions are explicit:
`searchField` (20pt Regular) and the optical SF Symbol treatment `menuSymbol` (14pt Medium). Use
`rowTitle` (`.body`), `sectionHeader` (`.subheadline.medium`),
`rowTrailing`/`bar`/`menuRow`/`keyCap` etc. as named.

`InterfaceMetrics.Typography` scales a style by rebuilding its `NSFont` **from that font's own
descriptor** at the scaled point size. Never reconstruct one as `.system(size:weight:)` from a
hand-written weight table: on macOS `.headline` is Bold and `.caption2` is Medium, so a table
*lightens* them the moment the user leaves the default size. `menuSymbol` is the deliberate exception:
it is an explicitly-sized glyph treatment, not a system text style, so scaling preserves Medium.

### Colors (`Theme.Colors`) — the alpha ramp

The **Dark column is the design and is frozen**; each value is the literal the forced-dark build
shipped. Light is the same stop with the ink inverted, and is the only column open to retuning.

| Token             | Dark           | Light          | Use                                              |
| ----------------- | -------------- | -------------- | ------------------------------------------------ |
| `panelScrim`      | black **0.40** | white **0.55** | the panel scrim over the glass                   |
| `selection`       | white 0.10     | black 0.09     | selected row fill (keyboard/active selection)    |
| `rowHover`        | white 0.05     | black 0.045    | mouse-hover fill (always fainter than selection) |
| `menuHover`       | white 0.10     | black 0.09     | popover-menu row hover                           |
| `separator`       | white 0.10     | black 0.12     | a list↔preview hairline (clipboard, file search) |
| `controlSurface`  | white 0.10     | black 0.08     | filled keycaps, glyph tiles                      |
| `border`          | white 0.20     | black 0.18     | outlined keycap borders                          |
| `textPrimary`     | white 1.00     | black 1.00     | search text and caret, volume fill and knob      |
| `textSecondary`   | white 0.60     | black 0.60     | secondary labels                                 |
| `textTertiary`    | white 0.40     | black 0.42     | placeholders, trailing kind labels               |
| `menuSymbol`      | white 0.70     | black 0.70     | native popover-menu symbols                      |
| `iconPlaceholder` | white 0.06     | black 0.06     | the empty tile a row paints while an icon decodes |
| `sheen`           | white 0.04     | black 0.04     | the wash behind the Onboarding header            |
| `cardFill`        | white 0.05     | black 0.04     | settings/calc card fill                          |
| `cardStroke`      | white 0.10     | black 0.10     | settings/calc card border + inset dividers       |
| `noteText`        | white 0.90     | black 0.85     | Notes body text                                  |
| `dropGuide`       | white 0.35     | black 0.35     | the palette's drop guides while dragging         |

`panelScrim` is the ramp's inverse — it darkens the dark surface and lightens the light one — so it
is an `adaptive` pair, not a `ramp`.
The compact bar's selected button adds `compactShortcutSelectionTint` (an opaque 0.55 gray / black
0.40), which tints its own glass, and `compactShortcutSelectedInk`, white in both.
`brand`, `primaryAction`, `destructive`, `success` and `dropGuideArmed` are fixed hues and adapt on
their own.
`Theme.Colors.Syntax` holds the code-colouring palette AI Chat paints into a fenced block — `keyword`,
`string`, `number`, `comment`, `type`, `function`, `constant`, `attribute`, `property`, `inserted`
and `deleted`. Each is an `adaptive` pair, a bright hue on the dark surface and a deeper one on the
light, and it is the only place a syntax colour is chosen.

Beyond these, `.secondary`/`.tertiary` foreground styles are fine for SF Symbols (they resolve against
the environment's appearance). **Selection always beats hover** when a row is both.

An extension's own surfaces live in `ExtensionColors` (`Features/Extensions/UI/`), not here — the
`ramp` mechanism is shared, the values are the feature's. See the Extensions non-negotiable in
[`AGENTS.md`](../AGENTS.md).

---

## Panel structure

Source: `Palette/PalettePanel.swift`, `Palette/RootPaletteView.swift`.

- **`PalettePanel`** is a borderless `NSPanel`: `isOpaque = false`, `backgroundColor = .clear`, `.palette` level (one above `.modalPanel`, so other apps' open panels never cover it), `hasShadow`, and an `AnimatedPanel`, so it opens with `.documentWindow`. It hosts SwiftUI via `NSHostingView`. `PaletteWindowController` centers it slightly above screen center (`+8%`) and dismisses it on `windowDidResignKey`.
- **The results layer fills the whole panel.** The header and bottom bar attach via `.safeAreaInset(edge: .top/.bottom)` as transparent overlays that float _over_ the list. The list underlaps them and dissolves at the edges.
- **Header** (`headerHeight 36`, padded `headerPadding 10` above, and below too while compact): a back-chevron _or_ mode glyph, then the plain `TextField` (no border/background). Sub-screens (Clipboard, Calculator History) show the back chevron; the launcher shows a magnifying glass. The search icon aligns horizontally with row content, and the query with the row titles.
- **Compact bar** (`compactHeight 56`, a full capsule; the expanded panel keeps `panel 26`): the window itself is bare and the shapes are glass. `CompactBar` draws them behind the header row: a `.regular` glass `Capsule`, then one round button per enabled configured shortcut (zero to four) — Clipboard History, Search Emoji & Symbols, Search Files and Search Quicklinks by default — so the capsule takes whatever width they leave, and the row is narrowed to match. On every summon the capsule starts at full width and pulls back with an undershoot while each button, parked small inside its end, beads out a beat after the last; its glyph blurs in once the glass has formed. A `panelScrim` lies over the glass through a mask of the same animated shapes, so the bar matches the expanded panel's surface; the selected button stays out of the mask, so its tint reads undimmed. Keyboard selection tints that button's existing glass circle and uses a white monochrome glyph; the system material draws the face and contour together, without an overlaid fill or stroke. Activation runs its command synchronously with animations disabled, so no shortcut shapes animate beneath the expanded panel. Leaving fades the bar whole; it parks again after the window has gone. The glass shapes share one `GlassEffectContainer`, and `Theme.CompactBarMotion` holds every value. With **Show animations** off the bar lands at rest: `motionScope()` strips its springs, and the park wait runs through `Motion.duration(_:)`; Reduce Motion drops the springs too. The glyphs sit above the container, never inside it, where a morph would smear them — and the header row sits outside it, because a container paints its merged glass over any loose content within. The window keeps its system shadow, which follows the window's alpha, and on macOS 26 the glass casts a soft shadow of its own, reaching about 44 points below the bar; left alone, the window would trace it as a hairline ring and, where the window's edge cuts it off, a pale rectangle. So while `Theme.glassCastsShadow` holds, the container is masked to the same animated shapes as the scrim, leaving the window's shadow only the capsule and its buttons to trace, and the bar calls `invalidateShadow()` once its springs settle (`CompactBarMotion.settle`), because the window cuts its shadow from the shapes it first drew, before the buttons beaded out. Otherwise the container stays unmasked: any mask, even one filling its frame, also clips the contour glass draws past its shape, flattening the bar's ends.
- **Compact keyboard entry:** `↓` on Search expands the results and selects the first row without replacing or defocusing the shared search field; `←`/`→` select a shortcut, which `↓` or `↵` then opens.
- **Bottom bar** (`bottomBarHeight 52`): a menu circle on the left, the action group on the right — both floating glass, no bar background. The action group is one glass `Capsule` holding the primary-action pill (label + `↵`) and the Actions toggle (`⌘K`). It always keeps its full size; the leading slot fills only the width left beside it, so whatever takes the menu circle's place truncates rather than squeezing the group.
- **`BarButton`** is the shared bar control: bare label at rest, a `rowHover` capsule on hover, `barButtonHeight 28`. Set `isSelected` and it fills with `selection` instead, which beats hover; the Notes formatting bar lights its buttons this way. Set `isCompact` for `sm` padding instead of `md`: around a 16-point glyph frame that makes a 28-point square. It carries the footer's two buttons and the clipboard header's type filter, so those hover identically. Hover state lives inside it, so sweeping one never re-renders the palette body.

---

## Notes panel

Source: `Features/Notes/UI/`.

Notes is a sibling surface, not a palette mode. `NotesPanel` is a **titled**, resizable,
non-activating panel — AppKit draws the traffic lights, the drag and the resize — but it keeps the
palette's transparent recipe and deliberately does not dismiss on resign-key. `NotesView`'s root
applies `panelScrim` → `GlassEffectView()` → one continuous **`panel`** corner clip, so
Notes and the palette round identically. The clip is larger than the theme frame's own corner, so it
is what shows; `invalidateShadow()` on every show recuts the shadow to match.

The title bar is a 44-point band, and both halves of it are deliberate. `titleVisibility` is
`.hidden` and `NotesView` draws the title itself, centred on the **window**: a titlebar accessory
drops `NSThemeFrame` off its centred-title layout, so the native title would sit beside the traffic
lights. The drawn title is not hit-testable, so clicks fall through to the real title bar and drag
the window. The three actions cannot do that, so they live in an `NSTitlebarAccessoryViewController`
at `.trailing` — `NoteTitlebarActions`, the launcher's footer capsule (`BarButton` in a
`frosted(in: Capsule())`) with glyphs in place of pills. Its 44-point height is what sizes the band.

`NotesWindowController` preserves the user-owned size and AppKit autosaves the frame under
`"Notes Window"`; only a title-bar double-click computes a top-right target. The window shows exactly
one surface at a time — editor, switcher, or the "No Notes" empty state — and the character count is
part of the editor surface, so it never appears without a note.

The header keeps a fixed slot for status so Saving, Saved, failure, and conflict symbols cannot move
the controls. Failure and conflict symbols can be clicked to reopen their recovery report after a
dismissal. A title click opens the in-window note switcher; dragging the title, note icon, or otherwise
empty header moves the panel after a three-point threshold. Create, Reveal, Hide, and actionable status
remain click-only controls. Escape closes the switcher before hiding, while Command-W and the hide
control order the panel out. Show Notes only shows or focuses; focus loss leaves the panel visible.

The editor is one native TextKit 2 surface. Its string is the canonical Markdown source, and Render
Markdown styles it in place with no new tokens. Notes type sits one system text style above the rest
of the app, because a note is for reading: body text is the title3 size in `noteText`, and headings 1
to 3 use the largeTitle, title1 and title2 sizes (bold, bold, semibold). Interface Size does not scale
it. Inline code is monospaced on `controlSurface`, and links use the system link colour. Quotes and
checked tasks dim to `textSecondary`, and a checked task is struck through. Most markers show in
`textTertiary` on the caret's line and are hidden elsewhere. Bullets keep their rendered dot even under
the caret; revealed list markers stay `textSecondary`. Revealed non-bullet list and quote markers hang
left of their text, so the text does not move when the caret arrives, unless the marker is wider than
the slot. Empty list items keep body-sized invisible markers so their rows match filled items' height.

A layout fragment draws the block chrome. A code band fills `cardFill` with `menu` corners at its ends
and a `textTertiary` language label, inset by `lg`. A quote bar is `markdownQuoteBar` wide in `border`,
stepping `markdownQuoteBar + lg` per depth. A rule is a `hairline` of `separator`. List markers sit in
a slot per level, `markdownListMarker` grown in proportion to the body size. Bullets, numbers and
checkboxes are `textSecondary`; a done box is filled with the check cut out. Headings 1 and 2 get `xl`
space above, the rest `md`, and `xs` below; every list item gets `md` below. A table stays literal
source in the code-block font, and a wrapped row hangs `lg` under its first line. AppKit owns editing,
undo, selection, Find, and marked text.

Under the editor, the formatting bar takes a `bottomBarHeight` band while Render Markdown and Show
Formatting Bar are on, in place of the 28-point count footer. It is one row, not a capsule hugging the
window: the count is plain text at the leading edge and the buttons sit in glass at the trailing edge,
the same split as the palette's own bottom bar. The capsule is the title bar's recipe (`BarButton`s in
`frosted(in: Capsule())`), inset `md` from the trailing edge as the title capsule is, with `xxs`
between buttons and `sm` between groups. Each button is a compact 28-point square
around a `noteGlyph` frame, so the capsule is 36 points wide collapsed and 397 expanded, and the count
gives way from 524 points down. Collapsing and expanding grows the buttons out of the round button on
`MenuMotion.chevronAnimation`, wrapped in an explicit `withAnimation` in the coordinator because the
chord changes that state outside any view's transaction, and skips the animation under Reduce Motion. The band takes only the width it is offered, so the bar can never widen the note; past that,
only the capsule's leading end clips. Lit buttons
use `BarButton.isSelected`; hovering shows a `Tooltip` with the name and shortcut, because an AppKit
tooltip does not appear while the app is inactive behind this non-activating panel. The glass is a
`background`, never a wrapper, and nothing clips the row, because either one swallows that tooltip. The
round button aligns its tooltip trailing and the heading button leading, so neither runs past the
window edge. The heading menu is a borderless child window like the switcher, `noteHeadingMenu` in
size, hung off the heading button's own reported frame and `xs` above it, drawn with
`PopoverMenuRow`'s metrics on `menuPanel` glass.

The switcher is its own glass panel over the editor, sized to its list up to a 240-point ceiling and
never resizing the note window. Its plain search field and
keyboard-navigable rows use the shared selection/hover ramp; rename and Trash remain row actions rather
than adding another toolbar or window.

The switcher exposes activation, Rename, and Move to Trash as VoiceOver actions with the actual note
title. Its hover buttons are hidden from accessibility so those actions are announced once. See
[features/notes.md](features/notes.md).

---

## Live transcript panel

Source: `Features/LiveTranscript/UI/`.

A sibling of Notes, built from its parts. `LiveTranscriptPanel` is titled, resizable and
non-activating, with the title hidden and the title bar transparent and without a separator, since
`.automatic` draws a hairline the moment the transcript scrolls under it. The root is Notes' recipe —
`panelScrim` → `GlassEffectView()` → the `panel` corner clip, the shadow recut on every show — and the
traffic lights sit at `noteTrafficLightInset`, centred in the `noteTitlebar` band, zoom disabled.

Unlike Notes, SwiftUI draws the whole band and it floats over the transcript: a drag region, the
status centred on the window within `noteTitleInset`, and at the trailing edge the launcher's footer
capsule (`BarButton`s, `isCompact`, around `noteGlyph` frames in `frosted(in: Capsule())`) holding
Stop, Clean Up (`wand.and.sparkles`, only while AI is on, a `progress` `Spinner` in its frame while
cleanup runs), the rendition switch (`text.badge.checkmark` while showing Cleaned, `text.quote`
while showing Original, once anything is cleaned), Copy and Save. Hover labels are Blitz's `tooltip`, hung below, since an AppKit tooltip never
shows while the app sits inactive behind the panel. The status reads in `Typography.bar`: a
`colorDot` in `destructive` that pulses while recording (steady under Reduce Motion), the phase in
`textPrimary`, the clock in monospaced `textSecondary`, and the language under them in `rowTrailing`
`textTertiary`.

The transcript starts below the band through `contentMargins`, ignores the safe area and fades
under it through its own `TranscriptScrollFade`. The blocks are a `LazyVStack`, and each block takes
its block, suggestion and in-flight pieces as values behind `.equatable()`, so a new line during a
long call builds and redraws only the blocks it changed; the follow target sits outside the lazy
stack. Each speaker's run is one block, `Spacing.xl` apart: the label
in `sectionHeader` — `primaryAction` for You, `textSecondary` for System, and
`transcriptParticipants` by participant number for each Speaker — beside its timestamp in
`rowTrailing` `textTertiary`, then the text in `rowTitle` with `chatLine` spacing, settled words in
`noteText` and volatile ones — and a chunk the model is still reading — in `textSecondary`, that
block with a `rowTrailing` `progress` `Spinner` after its timestamp. Text is selectable. The label
is a plain button with the link pointer; it opens the speaker editor between label and text: a
`cardFill` card with a `cardStroke` border and `card` corners, holding the name in a plain
`rowTitle` field on `controlSurface` at `barControl` corners, a **Said by** row of `BarButton`s in
`chip` type naming everyone else, and Rename All, This Block Only and a `destructive` Remove, each
with a `tooltip` below it and `textTertiary` while disabled. With
nothing transcribed the body is a `noteEmptyGlyph` waveform over the phase's message. See
[features/live-transcript.md](features/live-transcript.md).

---

## AI Agent window

Source: `Features/AI/UI/AIChatSplitViewController.swift`, `AIChatDetailView.swift`.

AI Agent is a titled window built the way Settings is, not a palette sibling like Notes: a real
`NSSplitViewController` whose sidebar item takes the system sidebar material, a unified toolbar with
an inline title, and native `List`, `Menu` and context menus. Nothing about it scales with Interface
Size. The composer is untinted Liquid Glass at `Radius.dialog`, stacked under the transcript so
nothing scrolls behind it, with `.glass` capsules for its model and mode menus, and its glass on a
background layer rather than the box. The mode pill alone changes shape with its value: in Auto,
`modePill(isTinted:)` makes it `.glassProminent` tinted `Colors.warning`, since its calls run with
no dialog. The title bar keeps the system's own toolbar band, as any document window's does. The
context card the gauge raises on hover is glass over a solid `windowBackgroundColor`, because it
rises over transcript text, and sits in the transcript's own frame at its bottom edge, so no window
size can push it off screen. A reply's choices are frosted capsules in leading-aligned rows that
rise out of the composer's top edge, each a `ChatChoiceChip` — a glyph then the option — which a
waiting question's options use too. The capsule is `chatChoiceSurface()`: `frosted(in: Capsule())`
padded `spacing.xl` either side. A source chip under a cited reply is the same capsule laid flat in
`controlSurface` (`chatSourceSurface()`), led by a `chatSourceBadge 18` number disc pulled in to
`spacing.sm`: every finished reply keeps its sources, and SwiftUI re-resolves each live glass
effect on every scrolled frame, which doubled a long chat's scrolling cost. Glass stays on what a
transcript shows once. Jump to Latest is a `chatJumpToLatest 30` arrow disc at the transcript's bottom
edge. A sidebar row whose chat waits on the reader trades its spinner for the wait's symbol in
`Colors.warning`. While anything is archived, the sidebar's foot is an **Archived** row under a
divider — `archivebox`, the title and the count in secondary, hover in `Colors.rowHover` at
`Radius.row` as the rows have — and choosing it swaps the list for `AIChatArchiveList` under a back
chevron and an "Archived" headline, the search field kept between them; archived rows show the day
they were last active in secondary caption type. `ChatQuestionCard` and `ChatPlanCard` are cards in
the transcript, `cardFill` under a `cardStroke` at `Radius.row`: the question with its chips, then
its answer as plain capsules; the plan as rendered Markdown with **Edit** and `.glass` **Execute in
Auto** beside the `.glassProminent` **Execute**, a replaced plan folded behind a chevron. Find marks
words in `Colors.findMatch` / `findCurrent`, the system yellow, with `findCurrentInk` black on the
solid one in both appearances. Transcript lines sit `spacing.chatLine 4` apart on both surfaces. The
transcript itself is the palette's `ChatTranscriptView` with `surface: .window`, which leaves out
`edgeDissolve` and `thinScrollbar` — both are measured against the palette's bars — and caps the
column at `aiChatReadingWidth`, centred. Its gutter sits outside that cap, as the composer's does,
so a reply, its code blocks and the composer share both edges; a window reply takes no inset of its
own, while the palette keeps `spacing.sm` to line up with its header's chevron.

---

## The edge dissolve

Source: `DesignSystem/Scrolling/EdgeDissolve.swift`.

The signature effect. A scroll-driven `LinearGradient` mask on each list so rows soften as they approach
a floating bar, ghost beneath it, and vanish only at the window edge. Attach with `.edgeDissolve()` on
the `ScrollView`, **before `.thinScrollbar()`** (so the scrollbar overlay stays unmasked).

- Fade bands: top = `headerHeight + headerPadding + 32`, bottom = `bottomBarHeight + 28` — each overshoots its bar into the visible list, so the ramp finishes ~32/28px _past_ the bar rather than cliffing at its edge.
- Alpha floors mid-scroll (not to 0): **top 0.15, bottom 0.25**, eased by how much content is hidden past the edge (`1 − (1 − floor)·clamp(dist/band, 0, 1)`).
- Only masks when the list is scrollable; the edge stop stays transparent so rubber-band bounces still dissolve. A list that fits gets no mask.
- The mask spans the scroll view's **full** frame (`.ignoresSafeArea()`) — otherwise the bars' safe-area insets shift the gradient onto at-rest rows.

**Only under the palette's floating bars.** Its call sites are the palette's screens; the bands
above are measured against those bars. The live transcript panel has a title band but no bottom
bar, so its list draws its own mask: the same ghosting under the title, and a bottom ramp of
`liveTranscriptScrollFade` only while the reader has scrolled back from the newest words. A Settings list underlaps nothing, so it uses
`.overflowFade()` instead — and so does the Notes switcher, whose search row is a sibling in a
`VStack`, not a floating bar.

---

## The overflow fade

Source: `DesignSystem/Scrolling/OverflowFade.swift`.

The counterpart for any list with no bars over it — the Settings lists and the Notes switcher — and
deliberately a separate type: sharing one modifier would tie such a list to geometry that only means
something under a bar. Attach with `.overflowFade()` on the `ScrollView`, before `.thinScrollbar()`,
or pass `includingTop: true` for a bounded popup whose title and rows scroll together.

- **Bottom by default.** Settings and Notes have nothing above their lists; popups opt into the top
  edge because their content, including the title, can scroll past it.
- Fade band: **24px** with the original single-stop curve by default; popups opt into the progressive
  top-and-bottom curve and their own 30pt band.
- **No alpha floor.** Each enabled edge eases with how much content is hidden there and clears
  completely once the list rests against it.
- No `.ignoresSafeArea()`: a Settings list carries no bar insets to correct for.

---

## Rows, selection, hover

Source: `Launcher/UI/LauncherList.swift`, `Clipboard/UI/ClipboardView.swift`,
`FileSearch/UI/FileSearchList.swift`, `Uninstall/UI/UninstallView.swift`.

All lists share one row grammar so launcher and clipboard look identical:

- `HStack(spacing: lg)`: leading 26pt icon/thumbnail, title (`.body`, `lineLimit(1)`), optional trailing keycaps/kind label, `Spacer`. Insets: `.horizontal md`, `.vertical sm`.
- **The palette result slot is always `Theme.Size.resultRowIcon`, whatever fills it.** A glyph smaller than an app icon — the uninstall list's 16pt checkbox — is centred _inside_ that 26pt slot rather than sizing the slot to itself. Every list then starts its title at the same x, so switching palette modes doesn't jog the column sideways. The slot doubles as the hit target. Settings and compact favorites keep the existing 24pt `rowIcon`.
- Clipboard thumbnails use `IconCache.appIconExtent` within that slot; synthetic row symbols use the same app-icon-shaped tile as the launcher.
- Background is a `RoundedRectangle(row, .continuous)` filled by `fill`: **selection → hover → clear**, in that precedence. This `fill` computed property is copy-identical across `AppRow`, `ClipboardRow` and `UninstallRow` — keep them in sync. The launcher's lead cards don't restate it: `.leadCard(selected:)` (`Features/Launcher/UI/LeadCard.swift`) owns their fill and hover, so a card can't answer a selection differently from its siblings.
- **Hover state lives on the row**, not the list, so a mouse sweep repaints only the rows entering/leaving (a list-level hover rebuilds every row per move — don't do that).
- **Hover is armed by pointer movement, not by the pointer's position** (`armedHover`, `Palette/HoverArming.swift`). A palette shown under a resting pointer lights nothing, and keys or a scroll drop the highlight until the pointer moves clear of the slop radius around where it stood — a row must never light up because it *slid under* a still pointer. Two measured facts the rule rests on: SwiftUI fires hover phases for rows arriving under a stationary pointer, but **not** for a lit row that merely shifts, so `PaletteState.hoverDisarmToken` clears what is already lit; and a wheel gesture ends with a mouse-moved event carrying no displacement, so *event type is not evidence the pointer moved*. `Tests/hover-arming-test.swift` pins both halves.
- **Scroll moves only on keyboard nav/reset**, driven by a `ScrollIntent` (`DesignSystem/Scrolling/ScrollIntent.swift`) — mouse selection targets a visible row and never yanks scroll. `.top` scrolls to the origin anchor that `scrollOriginAnchor()` installs — a zero-height overlay applied to the scrolled content _after_ its padding, so it marks offset 0 without joining the layout and the restored origin is exact (targeting the first row instead leaves the top padding hidden under the header); it is restated when the header's inset settles after mount, which moves the resting offset. A `.top` that finds the list already resting at the origin does nothing: `scrollTo` reaches the overlay only after walking every lazy row's id, which cost the emoji grid about 40 ms on every open. A `.follow` that lands on flat index 0 restores the origin instead, so that row's section header comes back into view. A reset lands on the screen's `landingSelection` through `RootPaletteView.land()`: row 0 takes `.top`; a later row takes `.center`, which brings a row the lazy stack has not built in by id, centres it once its frame is measured and then lets go — restated, like `.top`, when the inset settles. One intent state serves every mode — they never coexist.
- **`.follow` is an invariant, not a command** (`scrollFollowsSelection`, `DesignSystem/Scrolling/`). Each list marks its selected row with `selectionFrame(_:)`, and the modifier keeps that row inside the band between the floating bars, re-checking as the geometry and the row's frame settle, then **stops watching the moment the row is inside**. That self-release is what keeps it safe: once a keystroke has landed nothing is observing, so a wheel scroll — or a scrollbar-thumb drag, which `onScrollPhaseChange` cannot see at all — is never pulled back. Two measured facts it rests on: `frame(in: .scrollView)` reports the *inset-excluded* space, so the band is simply `0…containerSize.height`; and SwiftUI's minimal scroll-to-visible counts the strip behind the bottom bar as visible while its *destination* math respects the insets. Hence the split — Blitz decides **whether** to scroll (`SelectionReveal`, pure, pinned by `Tests/scroll-reveal-test.swift`) and SwiftUI performs the move with an explicit `.top`/`.bottom` anchor. Scroll far by hand and the lazy stack drops the selected row, so there is no frame to measure at all: the fallback brings it back by id and the invariant, still standing, re-checks the moment it reports — which is why arrowing after a long mouse scroll lands the selection on screen rather than moving it out of sight. A one-shot `scrollTo` here would strand the highlight under the pill whenever the target row's layout is not yet known, with nothing looking again until the next key press. **The id passed to `scrollFollowsSelection` must be the lazy container's own `ForEach` identity** — an `.id()` applied inside a row registers only once that row has been realized, which is exactly when scrolling to it is unnecessary, and the fallback that brings a dropped row back by id then has nothing to aim at.
- **Keycaps** use `KeyCapChip`: `.outline` (white-0.20 border) for hotkey hints on rows, `.filled` (white-0.10 fill) for footer shortcuts.
- **An empty list is `EmptyResults`** (`Palette/EmptyResults.swift`): a `dialogIcon` glyph through
  `SymbolImage` in `textTertiary`, the reason in `rowTitle`, an optional `rowTrailing` hint naming
  the next step ("Press ⌘N to create one"), and an optional `.modalAction(.standard)` button when one
  click fixes it — a denied permission offers **Open Privacy Settings**, never a dead end.

### Section headers

All six palette lists (App Launcher, Clipboard, Emoji, File Search, Calculator History, Uninstall) render category labels
through one shared **`SectionHeader`** (`.subheadline.medium`, secondary — `Features/Launcher/UI/SectionHeader.swift`).
The launcher shows a single "Results" header over search matches, and per-kind sections
(Favorites / Applications / System Settings / Commands) for the empty query; clipboard/history use
date buckets (Today / Yesterday / …), and the clipboard adds a "Pinned" section above them holding
every pinned entry (filtered searches included).

Spacing lives in `Theme.Spacing`: `sectionHeaderBottom` (header → first row) and `sectionSpacing`
(gap above every header **except the list's first**, which reads as the previous section's closing
padding). Each list passes `isFirst: row.id == <rows>.first?.id` so only the very first row skips the
leading gap. Headers are non-selectable display rows, so selection (keyed by id) is unaffected.

---

## Liquid Glass

Source: `Theme.frosted(in:)`, `DesignSystem/PopoverMenu.swift`.

Glass is normally for floating controls. The dialog root is the one modal-surface exception.

- `View.frosted(in:)` = `glassEffect(.regular.interactive(), in:)` — regular, interactive glass, so it follows the system Liquid Glass (clear ↔ tinted) setting; `.clear` ignores that setting. Used on the action-group capsule and the menu circle. Dialogs intentionally use untinted, non-interactive `.glassEffect(.regular)` on their root instead; HUDs retain the panel recipe (see "Dialogs & HUD"). Retune it in `frosted(in:)`, not per call site.
- **The dictation capsule** is a floating control, not a readout: one system
  `.glassEffect(.regular, in: .capsule)` at `dictationPanel` size, so it reads like the
  system's own dictation pill rather than a HUD. Its bars are `textPrimary` at a ramped opacity.
  It shows at the press with the bars dimmed, and fades them up once the microphone is live.
- **Menus are Blitz's own, not system popovers.** `.contextMenu`/`NSMenu` stall clicks for seconds inside a `LazyVStack` and draw nothing like the palette. A `PopoverMenu` is hosted in its own borderless `MenuPanel` (`Palette/MenuPanel.swift`), so its glass renders against the desktop and nothing clips it; `MenuPanelController` seats that window at one of the palette's `MenuPanelCorner`s, inset `Spacing.md` so the menu's edge lines up with the control it hangs off — the header menus take twice that, to meet the header button in its wider gutter.
- **A menu's `width` is fixed, never intrinsic**, so it can't jitter as its rows change. Every header menu states its own at its `RootPaletteView.menuContent` case — `menuWidth 276`, or a token of its own where that reads too wide (`clipboardFilterMenuWidth`, `fileSearchFilterMenuWidth`, `emojiCategoryMenuWidth`) — so retuning one never moves another. Native footer menus add 30pt without changing those header widths; extension Actions states its own width inside the feature.
- **`PopoverMenu`** uses `glassEffect(.regular)` with `menuPanel 16` corners and **no hand-tuned shadow** — Tahoe glass carries its own elevation; adding a drop shadow reads heavy and non-native. A footer menu raises only its attached bottom corner to the controls' 18-point radius, so the two silhouettes meet exactly.
- Its native search field is a row-height sibling of the scroller, above header menus or below footer menus. It uses an 18pt horizontal inset to align with the visible row glyphs. The top field stays vertically symmetric; the bottom field keeps its 1pt optical lift. Menus omit the adjacent edge dissolve and centre **No Results** in one row when their filtered rows are empty. The 8pt resting list inset belongs to the scroll content, so rows can reach the surface edges without shifting their initial position; hover fills keep the dedicated `menuRow 10` corner.
- `PopoverMenuRow`: leading glyph, label, trailing shortcut glyph and `menuHover` fill on hover. Menus open and close with AppKit's native `.documentWindow` animation, through `AnimatedPanel`.
- The glyph is a `PopoverMenuIcon`: `.symbol` (SF Symbol, `monochrome`, `menuSymbol` — or **red** when `isDestructive`) `.file` (a real app icon via `IconCache`, used by the paste rows to show the paste target) or `.thumbnail` (a picture's own preview, cropped to the slot, used by the chat's staged-file rows) or `.glyph` (a character drawn in the slot, used by the emoji skin-tone rows). `PopoverMenuItem` keeps a `systemImage:` convenience init, so symbol rows read exactly as before.
- **Every glyph kind shares one square `menuIcon` (20) slot**, which pins one row height. A native SF Symbol uses the dedicated 14pt Medium `menuSymbol` font; file and brand icons keep their own artwork sizing inside the same slot, and a thumbnail fills it.
- Menu rows use the `md` icon→label gap; the fixed slot adds the remaining optical slack.
- **A menu's rows are a `LazyVStack`**, so opening one builds only the rows in view: the model menu runs to hundreds, and laying all of them out took seconds. The viewport's height is worked out from the row count, never measured, so nothing needs the rest. The rows hold no AppKit control, which is what keeps a lazy stack safe here (see Settings lists below).

---

## Dialogs & HUD

Source: `Windows/Dialog/`, `Windows/HUD/`.

Blitz owns its dialogs; `NSAlert` is never used. `DialogController` is owned by `AppCore` (the
sole owner rule) and is the only presenter, so every confirmation in the app looks and behaves alike.

- **Three independent axes.** The **icon** says _what_, the **tone** says _how serious_, the **button
  role** says _what happens if you click_. None of them derives another — that separation is the
  whole point of the design, and collapsing any two of them back together is a regression.
- **Icon.** `DialogRequest.symbol` is required and is always the subject's own glyph: a system
  command passes its `SystemAction.sfSymbol`, so the Restart dialog shows `arrow.clockwise` and
  Empty Trash shows `trash.slash` — the same glyph as the launcher row the user just activated.
  Custom commands use `terminal`, the backup flows `square.and.arrow.up` / `.down`. Symbols render
  through `SymbolImage` (`DesignSystem/SymbolImage.swift`), never raw `Image(systemName:)`, because some
  catalog symbols are bundled template assets rather than SF Symbols — `toggleBluetooth` ships its
  own artwork since the logo is a SIG trademark, and a raw `Image(systemName:)` draws nothing for it.
  A subject with a picture of its own passes `DialogRequest.artwork`, a file path drawn in place of
  the symbol on the same tile — a quicklink's favicon. It stays untinted; the tone shows on the tile.
- **Tone.** `DialogTone` is `.neutral` (secondary gray), `.success` (green) or `.danger` (red), and
  it tints the leading glyph and nothing else. The dialog tile lifts a neutral glyph to
  `textSecondary` for the same legibility as a key-cap symbol; semantic colours stay unchanged.
  `.neutral` stays gray rather than system blue on purpose, since a hue here should mark a state the
  way the other two do, not decorate an otherwise neutral message. There is no separate
  warning-vs-error case: both read equally severe, and telling them apart by the icon's shape would
  take the icon away from the subject it names.
  `MessageHUDController.show(message:tone:)` (the pill; see below) takes the same `DialogTone` for its
  status dot, so the pill and the dialogs speak one tint vocabulary even though they render it
  differently. `AppCore` derives a system action's tone from `SystemActionFeedback.isNoOp`, so
  "Trash Emptied" reads `.success` and "Trash Is Already Empty" reads `.neutral`, rather than every
  pill defaulting to the same green dot regardless of whether anything happened.
- **Button role.** `DialogAction.Role` colors the label: a default `.standard` action uses
  `primaryAction`, another `.standard` uses `Color.primary`, `.destructive` uses
  `Theme.Colors.destructive`, and `.cancel` uses `textSecondary`. Because role is independent of tone, a
  red-glyph security warning can carry a plain white button — "Import executable commands?" does,
  since importing a file destroys nothing — and running a shell command the user wrote themselves is
  `.neutral` + `.standard` rather than a red alarm.
- **Surface.** A dialog applies one system `.glassEffect(.regular)` to a
  `RoundedRectangle(panel 26)`. Confirmations and notices use `dialogCompactWidth 290`, including the
  volume slider; form dialogs use `dialogWidth 360`. `panelScrim` sits beneath the glass so the dialog
  keeps the launcher's darker density without losing the system material. `DialogPanel` clips its
  `NSHostingView` layer to the same continuous radius, then lets AppKit draw the native window shadow;
  this avoids both the rectangular outline of an unshaped panel and the hard bounds of a SwiftUI blur.
  The launcher's root gains a `dialogDimming` overlay only when it remains visible behind the panel;
  actions that hide the launcher first do no dimming work. Its fade follows `dialogEnter` / `dialogExit`.
  Matte button fills come from `controlSurface` / `selection`, while a destructive action uses the
  destructive tint. The **volume HUD** and **message pill** keep the non-glass panel recipe.
- **Layout.** Subject glyph in a low-opacity rounded tile, then title (`panelTitle`) + wrapped
  secondary message (scrolling past `dialogMessageMaxHeight 240`, so a long command never outgrows
  the screen), optional accessory and full-width actions. **A form is a quick add**, so
  `DialogAccessory.isForm` swaps the tile for a `dialogHeaderSymbol 15` glyph on the title's own line
  and tightens the gaps; its fields carry the dialog, and none of the quick-add forms passes a
  message. Content uses a 22-point inset while
  the actions keep the tighter `dialogInset 18`. One action spans the row; two sit side by side with
  **Cancel rendered leading** only while both labels fit on one line, then `ViewThatFits` stacks them.
  Three or more always stack in the caller's semantic order. `DialogView.visualOrder` reorders only
  horizontal display;
  `onChoose(index)` still dispatches against `DialogRequest.actions`' original order, so a caller
  never has to think about layout position when it builds a request. Every role uses the regular
  callout face; semantic roles change colour, never weight. `dialogButtonHeight 34` is shared by the
  actions, dialog text fields and `DialogChoiceRow`, the segmented choice New Event and the reminder
  prompt share. The fields and segmented choices use the non-pill `row 10` radius.
- **Keys.** `DialogPanel.sendEvent` intercepts Esc and ↵ directly instead of relying on SwiftUI
  `onKeyPress`, so the keys work without anything inside the dialog holding focus. Buttons don't print
  a key cap; after `tooltipDelay` of deliberate hover, `.tooltip(keyCap:)` fades in the shared
  `Tooltip` tile holding an outlined `KeyCapChip` for the key the panel actually handles (`↵`, `⎋`).
  Only those two keys are ever advertised, so a shown cap cannot drift from dialog behavior.
  **↵ runs the dialog's primary action; Escape cancels**, on every dialog including destructive ones.
  Arrow keys walk the volume slider along the same 5% grid the volume commands use (`DialogPanel`
  reports `.increment` / `.decrement` and `DialogController` applies `VolumeLevel.stepped`, so the
  panel never learns what a volume step is); click-away resolves as a dismissal (see below). ↵ that
  commits an input method's marked text goes to the field and never confirms.
- **Click-away dismisses, but a form keeps what was typed.** `windowDidResignKey` resolves the dialog
  as its cancel rather than leaving it up: the panel floats at `.dialog` on every Space, so a dialog
  kept open after the user moved to another app would cover that app, keep the palette dimmed, and
  refuse every other prompt while it waited. Losing an edit to a stray click is the cost, so New Event
  and the reminder prompt each keep a `FormDraftMemory`: a click-away that changed
  something keeps that edit, and the next time the form opens **on the same opening draft** it starts
  from the edit instead. The opening draft is the subject — a blank `EventDraft()` for New Event, the
  record's own values for an edit, the prefill for a new reminder — so a kept edit never opens on a
  different record or prefill, and a record changed elsewhere since opens on its new values. New and
  Edit Reminder keep separate memories. Only click-away keeps: ↵, Escape and Cancel are deliberate,
  and end that subject's kept edit. One edit is kept per form, so a second click-away with changes on
  another subject replaces it. The memory lives on `DialogController` for the session and is never
  written to disk. The other dialogs keep plain click-away dismissal.
- **Async, not modal.** Presentation is `async` (`withCheckedContinuation`), so there is no nested run
  loop. A held hotkey can't stack dialogs: while one is up, a second request resolves immediately as a
  dismissal, so no re-entrancy flag is needed. The guard is keyed on the live continuation, not on the
  panel, so a dialog still animating out can't swallow the next one.
- **A form opens focused.** `DialogController` lays the panel's content out before the panel goes
  key, so a form's first field takes focus as the dialog appears and typing starts there.
- **Entrance and exit.** `DialogPanel` is an `AnimatedPanel` on `.documentWindow`, so a dialog opens
  and closes with the same native bounce as Settings and the launcher. AppKit scales the whole window,
  shadow included; a SwiftUI scale of the content inside the full-size shadow produced a transient rim.
  The continuation resumes **before** `orderOut`, so confirming Restart is never held up by animation.
  The HUDs and room previews keep `PanelTransition`'s fades over `Theme.Duration.enter` /
  `Theme.Duration.exit`.
- **Non-activating**, like the palette: the dialog takes key focus for its own keys without pulling app
  focus off whatever the user was in. It sits at `.dialog`, above the palette's `.palette`, and is
  centred on the **cursor's** display with the same slight optical lift the palette uses.
- **`VolumeSlider`** uses SwiftUI's native `Slider`, paired with a monospaced-digit percentage in the
  same `volumeReadout 38` slot the HUD uses, so the row does not resize between `0%` and `100%`.
  Pointer interaction stays native; the arrows still walk the 5% grid through `DialogPanel`.
- **`VolumeHUDController`'s box** is the readout for the output volume/mute commands, since macOS only
  draws its own HUD for real media keys and a CoreAudio change would otherwise be silent. It exists
  because a level needs an actual bar and number, not a one-line message: speaker glyph
  (`dialogIcon 32`, neutral `Color.primary` — a level isn't a success/warning statement), the bar, then
  the level as monospaced text beside it, in a fixed `volumeReadout 38` slot so the track can't resize
  as the number runs 0% → 100% — the same trick `VolumeSlider` uses, since the two read as one
  control in two places. That slot is measured, not guessed: 38 is the widest string it ever holds
  ("Muted", 36pt in `rowTrailing`) plus a hair, because every point of slack is subtracted straight off
  the track. Fixed `hudWidth 200 × hudHeight 100`, with **asymmetric padding** — `xxl` 20 vertical,
  `xl` 12 horizontal — since 20pt of side padding costs a fifth of a 200pt box where the same token on
  a 420pt dialog costs a twentieth, and the bar is the content here.
  Muted prints `Muted`, not `0%`: the bar is already empty, so a
  number would either contradict it or hide the level the user comes back to. Auto-dismisses after
  `Duration.volumeHUD` (1.6s); a repeat command updates the shared `VolumeState` and calls
  `HUDPresenter.extend()`, so the bar slides to its new value in place instead of replaying the
  entrance.
- **`MessageHUDController`'s pill** is every _other_ transient
  confirmation: Custom Commands and Snippets confirming a run, and every system action whose effect
  is invisible (`Trash Emptied`, `Hidden Files Shown`, `Bluetooth Off`). One capsule shape, sized to
  its message (`hudMaxWidth 420` ceiling), clipped to a `Capsule()`, with a plain glyph leading the
  message: `checkmark` green for `.success`, `exclamationmark` red for `.danger`,
  `info` secondary for `.neutral`. The glyph's tone also lights the glass — a faint radial glow from
  behind it and a hairline rim that fades across the message, the same treatment an extension toast
  restates in its own feature. **Here the glyph is the tone** — the
  one place that's true, because a pill has no subject to name the way a dialog does; the message
  already says what happened ("Trash Emptied"), so the icon only has to say how it went. The mapping is
  `fileprivate` in `MessageHUDView.swift` precisely so nobody can reach for it when building a
  `DialogRequest`, where the icon rule is the opposite. It leads, as an extension toast's does, so the
  outcome lands at a glance before the sentence is read. Auto-dismisses after
  `Duration.messageHUD` (2.4s) — longer than the volume box, since a sentence needs reading time and a
  level only needs a glance — and a repeat call replaces rather than stacks.
- **The same pill reports work still running**, through `showProgress(message:onCancel:)`: a Quick Action set to
  replace has no panel to watch the answer arrive in, so the pill says `Fixing Grammar…` in its place
  and the result message replaces it when the model is done. Its leading mark is a spinner rather
  than a tone, which is why `MessageHUDView.Accessory` exists — a tone says how something *went*, and
  nothing has gone anywhere yet. When `onCancel` is provided, hovering over the pill lights it up,
  turns the spinner into an `xmark`, and clicking anywhere on the pill cancels the in-flight task.
  The spinner is **`Spinner`, never a `ProgressView`**: AppKit draws that one itself and ignores
  every tint given to it, so a blue spinner is only reachable as a symbol. `Spinner` steps a
  half-lit `progress.indicator` round by rotation rather than animating it with a symbol effect: an
  animated `.symbolEffect` is redrawn in software every frame, and each redraw blocks the main thread
  until the window server has shown the last one — half its time, measured under a loading
  extension list. Extension screens and toasts use the same `Spinner`. Progress has no natural
  dwell, so it is shown with `dwells: false` and stays up until something replaces it or
  `HUDPresenter.dismiss()` runs — the caller owns that, and `QuickActionCoordinator.produce` pairs the
  two with a `defer` so a throw or a cancellation cannot strand it.
- **`BannerHUDController`'s banner** offers one action on something that just happened, before it
  fades. Either it previews something just made with a way back to it — Smart Reminder writes the
  reminder straight away, then shows its title and due day with **Open** — or it is the way back
  from a one-keystroke destructive action that runs without a confirmation, with **Undo**: Hide from
  Search, Move to Trash and Complete Reminder each name what they acted on. Undo is what lets those
  three skip the dialog; a destructive action with no way back confirms instead. A fixed
  `bannerWidth 360` capsule in the pill's place — the two replace each other through `AppCore` —
  with the subject glyph tinted `.success`, since either way the action went through, two
  truncating lines and a `.modalAction(.standard)` button. It dwells `Duration.bannerHUD` (5s) so
  the button is reachable, and a pointer over it holds the dwell through `HUDPresenter.hold()`;
  leaving re-arms it.
- **`HUDPresenter`** is what keeps those controllers from duplicating each other: one panel at a
  time, replace rather than stack, fade in, sit out its dwell, fade away, centred horizontally on
  a screen. The HUDs differ only in their content, their anchor (`edgeInset(hudEdgeOffset 48)` for
  the pill and banner, `heightFraction(0.12)` for the box) and how long they dwell — so those are the presenter's
  three arguments. **It sizes its window from a local, never from `host.frame` after attaching the
  content view**: assigning a content view resizes it to the window's current content rect, which is
  zero on a fresh panel, and a zero-width window "centers" with its leading edge on the screen's
  midline — visible only on the session's first HUD, which is what makes it easy to miss. Add a
  new HUD by constructing another presenter, not by teaching an existing controller a second shape.

## Scrollbars

Source: `DesignSystem/Scrolling/ThinScrollbar.swift`.

Custom thin overlay scrollbar (the native one flashes and reserves a gutter inside a transparent panel).
`.hideNativeScrollers()` on the scroll _content_ forces the backing `NSScrollView` to a hidden `.overlay`
style; `.thinScrollbar()` on the scroll view draws a hairline thumb (`Color.primary` alpha 0.30 rest →
0.42 hover → 0.5 drag) that fattens on hover, with a faint rail revealed only while hovering/dragging.

Routing: the palette lists (App Launcher, Clipboard history, Emoji, File Search, Calculator history) use
`.thinScrollbar()` + `.hideNativeScrollers()`; the Clipboard preview (right pane), every Settings
pane and the update window take the native scroller as-is. Don't reintroduce native scrollers on the palette lists.

**Native scrollers are overlay app-wide, set once.** `AppDelegate.applicationWillFinishLaunching`
writes `AppleShowScrollBars = WhenScrolling` into Blitz's own defaults domain, which outranks the
global one. Under the system's "Automatic" setting AppKit otherwise switches every scroll view to
thick legacy scrollers the moment it sees a mouse — a scroll view is born overlay and flips ~half a
second later, which read as a thick bar flashing at the right edge of each pane. There is no
per-scroll-view shim: chasing that flip after the fact is what caused the flash.

---

## The room preview

The one full-screen surface besides the drop guides, and like them a readout: one click-through,
never-key panel per display at `.paletteDropGuide`, under the palette. It is the exception to "glass
only on floating controls" in the other direction — the whole desk is `NSVisualEffectView`
`.fullScreenUI` blurred behind the window and dimmed by `roomPreviewDim`, so only the cards read.

A card is a solid window-to-be, not a row: `Theme.Radius.roomCard` (16), `roomCardFill` in both
appearances so the desk never shows through it, a `roomCardStroke` accent border, and one shadow.
Its title bar carries three quiet dots, the app name (`.headline`) and the window title. The icon
grows to `roomCardIconLarge` on a card larger than 320 pt both ways, hides on one shorter than 160,
and moves out from under the palette.

Motion is `Theme.RoomMotion.glide` for a card that changes place, a fade for one that arrives or
leaves, and `fadeIn`/`fadeOut` for the panels; Reduce Motion, or **Show animations** off, removes
all of it. See
[features/window-rooms.md](features/window-rooms.md#the-preview).

## The camera preview panel

`CameraPanel` is a borderless surface beside the dialog, shared by Open Camera, Scan QR Code and
the calendar's join preview. It takes the same recipe — `panelScrim`, then `GlassEffectView`, then the clip — and the same optical lift a
dialog takes, but sits at `.floating` rather than `.dialog` so a failure report still lands on
top of it.

`AVCaptureVideoPreviewLayer` is hosted in one `NSViewRepresentable` and nothing else; the title,
countdown and buttons around it are Blitz's own. Its buttons are a **deliberate copy** of
`DialogButton` rather than a share: the dialog owns its button, and a preview that had to move with
it would couple two unrelated surfaces.

## Dialog accessories

A dialog carries at most one control beyond its buttons, and `DialogAccessory` makes that structural
rather than a convention — `.volume` for the Set Volume prompt, `.eventDraft` for New Event,
`.snippetArguments` for a snippet's `{argument}` values, and `.text` / `.multilineText` for a
rename, an edit or an emoji's custom keywords through `DialogTextInput`. Text fields take
`dialogTextField()`; New Event groups its fixed start and duration values into two local segmented
bars, while a snippet's inline enumerated arguments remain `DialogChip`s. Two things follow from the enum:

- **Arrow keys belong to the accessory, not the panel.** `DialogPanel.handlesArrowKeys` is set from
  `DialogAccessory.claimsArrowKeys`, so the slider still steps on ←/→ while the New Event title field
  keeps its caret.
- **Return belongs to a multi-line box.** `.multilineText` sets `DialogPanel.returnNeedsCommand`
  from `DialogAccessory.confirmsWithCommandReturn`, so Return types a newline, ⌘↵ saves, and the
  default button's keycap says ⌘↵.
- **An accessory can refuse its own primary action.** An invalid draft leaves the dialog up on ↵ and
  on a click alike, which is what a greyed-out button would say if `DialogAction` could carry one.
- **A draft form survives a click-away.** `.eventDraft` and `.reminderDraft` reopen
  on the edit a click-away left behind, for the same subject only; see
  [Dialogs & HUD](#dialogs--hud).

## Settings

Source: `DesignSystem/SettingsComponents.swift`.

Settings runs in its own resizable `NSWindow` (the SwiftUI `Settings` scene is unreliable for accessory
apps) with real traffic lights and a lifecycle wholly its own. It does not share the palette's look: **every pane is a stock
`Form` with `.formStyle(.grouped)`**, so the cards, headers, row insets and hairlines are all
system-drawn and a pane reads exactly as macOS System Settings does.

- **A row is a stock control.** `LabeledContent`, `Toggle` or `Picker`, each with a two-view label —
  the first view is the title, the rest become the secondary subtitle. Never a hand-built `HStack`
  with its own padding.
- **A row with a custom trailing control uses `SettingsRow`, not `LabeledContent`.** `LabeledContent`
  wraps its value in a selectable text field, which swallows the taps a `ShortcutRecorder` needs —
  the recorder renders but never starts recording. Stock `Toggle`/`Picker`/`Button` trailing content
  is unaffected.
- **`.settingsEnabled(_:)`, never a bare `.disabled(_:)`.** It dims as well as disables, so a
  switched-off row reads as unavailable rather than merely unresponsive.
- **A segmented control that opens in a panel is a `SteadySegmentedPicker`.** The system control
  opens tight around its labels and widens the first time its selection changes, under the pointer,
  and its own idea of its width shifts a few points with it. The wrapper pins each segment to its
  label plus `segmentLabelInset` and reports its size from those widths. A segmented `Picker` that is
  redrawn right after it appears, like a Providers page's tab control, settles before it is seen.
- **A control placed directly on an editor panel's glass loses its accent colour.** Inside a grouped
  `Form` row it keeps it, so a panel's accent-coloured controls belong in its `Form`.
- **A secret is a `RevealableSecureField`, never a bare `SecureField`.** One eye, one place, so an API
  key, a header value and a passphrase all offer the same way to check a pasted value before saving.
  It re-hides on its own once the field is cleared, and its eye is disabled while it is empty.
  A password field an extension declares, in a form or a preference, is left as it was.
- **A `TextEditor` ignores `.disabled(_:)` on macOS** — its own and an ancestor's alike. The backing
  `NSTextView` keeps its caret, its keyboard and its selection, so a "disabled" prompt box still takes
  typing and still gives up its text to ⌘A ⌘C. Swap the editor for a `Text` when it must be read-only,
  the way `SystemPromptEditor` does; dimming an editor that still accepts input is the bug, not the fix.
- **A group is a `Section`**, with `header:` for its name and `footer:` for a caption under its last
  row.
- **Interface size and Emoji Skin Tone use `settingsOptionSegment`** for the same square selection
  shape, while keeping their own content sizes.
- **A pane scans as section → setting → control, so its words are rationed.** A subtitle is a short
  phrase, and only where the title leaves out a consequence or a limit ("Shortcuts still work when
  hidden."); a footer carries a caveat, such as privacy or cost, never a restatement of its header. A
  fact every list would repeat lives once, in a tooltip — `launcherVisibilityHelp()` on each launcher
  checkbox.
- **Settings is one SwiftUI `NavigationSplitView`** (`SettingsRootView`), hosted with
  `sceneBridgingOptions = [.toolbars, .title]` so its toolbar, title and search field reach the AppKit
  window. Not an `NSSplitViewController`: in that sidebar every search bar draws a hard scroll edge
  with a hairline, which no `scrollEdgeEffectStyle` or accessory style can soften.
  `.toolbar(removing: .sidebarToggle)` goes *before* `navigationSplitViewColumnWidth`, or the column
  shrinks to AppKit's default thickness.
- **The pane's own title is not in the pane.** `.navigationTitle` puts it in the titlebar beside the
  Back/Forward chevrons. `SettingsWindowChrome` installs *before* the content mounts: the bridged toolbar
  restores the title flags it mounted over, so a later `titleVisibility = .visible` is undone on the
  first navigation.
- **Settings and AI Agent are the windows that keep the system titlebar.** `AppWindowController` builds
  every window with `titlebarAppearsTransparent = true`, which opts the titlebar out of the system's
  glass band; `SettingsWindowChrome.install(in:)` and `AIChatWindowChrome.install(in:)` set it back to
  `false`, so the band and its scroll edge effect are drawn by AppKit as a pane's `Form` or the
  transcript scrolls under it. `.fullSizeContentView` and `titlebarSeparatorStyle = .none` stay — the
  content still runs under the bar, and a hairline would split the surface the band unifies. Both also
  clear `isMovableByWindowBackground`: stock Settings isn't dragged by its content, and a drag across a
  transcript selects text. Onboarding, Updates and the custom-command terminal windows keep
  the transparent titlebar they were tuned for. Never hand-draw a header band; a main surface takes the system's
  material, not `glassEffect`.
- `SettingsComponents.swift` holds only what more than one pane or editor needs: **`SettingsRow`**,
  **`SettingsTabIcon`** (the sidebar tile reused by feature switches),
  **`SettingsFeatureToggleLabel`** (the icon, title and subtitle of a feature's master switch),
  **`FeatureSwitchSection`** (a feature's master switch plus its launcher-visibility companion),
  **`SettingsFilterField`** (the filter row above a long list), **`launcherVisibilityHelp()`**, and the
  Settings editor header, fields and surface. `ModalActionButtonStyle.swift` keeps every borderless surface's actions on one
  implementation — dialogs, Settings editors, the camera footers and the Quick Action panel. `Onboarding/UI/OnboardingCard.swift` is the onboarding window's own
  hand-drawn card.
- **A Settings editor borrows the dialog language, not its job.** `SettingsEditorPresenter` hosts the
  existing form in an activating, transparent child `NSPanel`, with the same `panel 26` Liquid Glass
  surface, native `.documentWindow` entrance and matte action buttons. AppKit gives this activating
  panel no close animation, so it leaves at once. A blocking child covers and dims the whole parent,
  including its titlebar, so a press on it drags the parent; nested editors form one stack owned by the
  Settings-window session. As with a sheet, a drag on an editor's empty space moves the Settings window:
  the surface puts `WindowDragBackground` behind its content, and the panel hands `performDrag(with:)`
  up to its parent. The
  presenting binding remains the dismissal source of truth, while launcher handoffs are consumed into
  pane-local state so opening an editor does not repaint the split view. A list inside an editor is
  bounded rather than open-ended — Custom Commands caps its arguments at `CustomCommandArgument.limit`
  — so a panel's height stays a property of the editor, not of what has been typed into it. Extension
  editor visuals stay inside `Features/Extensions/`; the shared presenter treats them as opaque content.
- **The sidebar searches every pane *and* its rows.** `.searchable(placement: .sidebar)` sits above the list and
  swaps it for a flat, ranked result list; each result carries the pane's `systemImage`, the row's
  title and a `Pane › Section` breadcrumb, and arrowing through them moves the pane, as System
  Settings does. Selection runs through `SettingsNavigationState.select`, so a result is an ordinary
  navigation the Back/Forward chevrons can walk. **A row result also reveals its section**: the pane
  scrolls the matched setting to centre and pulses its own name once (`Colors.searchFlash`) before
  settling; a result no single row answers pulses the section's header instead.
  It is a **second `List`**, keyed by
  `SettingsSearchEntry.ID`, so result identities never share a selection namespace with `SettingsTab`.
  ⌘F focuses the field, Escape clears it.
- **A pane may have pages of its own.** `SettingsLocation` is a pane plus an optional `page` string
  only that pane interprets, and `SettingsHistory` records locations, so Back and Forward walk a page
  as they walk a pane. Choosing a pane in the sidebar lands on its root. Extensions (keyed by
  manifest name), the launcher-item panes, Quicklinks, custom commands and AI › Providers (keyed
  by route: `apple-intelligence`, `installed:<kind>`, `api:<uuid>`) have pages.
- **`SettingsSearchCatalog` is hand-written, and that is the only option.** A `Form` cannot be asked
  what rows it holds, so a new row is searchable only once it is listed there — with its anchor, its
  title and the keywords the title doesn't contain ("caps lock" for Hyper Key).
  Matching reuses `FuzzyMatch` (`Launcher/Model/SearchRelevance.swift`), multi-term like `NoteSearch`:
  every term must hit the title, the breadcrumb or a keyword, a title hit outranks the rest, and a
  pane outranks its own rows so a bare "clipboard" lands on the pane. `Tests/settings-history-test.swift`
  pins that every pane is covered and that identities are unique; row-level drift is caught in review.
  **Match ranges are deliberately not highlighted** — `FuzzyMatch` returns tier and score only.
- **`SettingsAnchor` names a section once, so the catalog and the pane cannot disagree.** An entry
  takes its pane *from* the anchor, so a row filed under the wrong pane won't compile.
  `SettingsSectionHeader(_:)` in a section's `header:` supplies the name and the id a group result
  scrolls to; `SettingsRowTitle(_:_:)` stands in for the `Text` of a row's own label and does the
  same for one setting. A section with no header of its own takes `.settingsAnchor(_:)`, an id and
  nothing else. **A catalog entry is `.init(anchor, title)` for one row and `.init(group:_:)` when
  no single row answers it** — a list, a section's master switch, a button that lives in another
  row's trailing edge. The half the compiler can't reach — a target nothing declares, which
  navigates and then sits there — is caught by `Scripts/check-settings-search.js`, run from
  `Scripts/lint.sh`. **Add the entry and its marker together, or lint will say so.**
- **The reveal lives in two modifiers, never in a pane** (`SettingsScrollTarget.swift`).
  `.settingsScrollTarget()` on a pane's `Form` holds the `ScrollViewReader` and one `.task(id:)` keyed
  on the request, so a second jump cancels the first mid-pulse and the pane releases the request when
  it settles; `.settingsAnchor(_:)` on a `Section` supplies the `.id` and paints the wash, reading
  which anchor is lit from `\.settingsFlash` rather than having it threaded down.
  `SettingsScrollRequest` carries a token because picking the same result twice has to scroll again
  rather than compare equal and do nothing.
- **The pulse is a pill on the name, and nothing around it is touched.** A grouped `Form` applies a
  `.background` to a row's whole *content* box, so lighting a section — or a row — paints ragged
  blocks at the width of every label, button and footer paragraph in it. (`.listRowBackground` is a
  no-op here, at section and at row level, and `.overlay` strokes every row separately.) Putting the
  pill on the label instead is one fixed shape nothing can render badly, it leaves each row's
  subtitle and control alone, and it marks exactly the words the result row showed.
- **The light is the window's, not the pane's** (`SettingsNavigationState.flashing`). Both panes are
  briefly alive across a swap, so a pane-local `@State` pulse dies with the pane that lit it, and an
  `@Environment` value doesn't reliably repaint an already-realized `Form` row. Two rules fall out:
  a cancelled reveal returns *without* ending the pulse, since cancellation means a later jump owns
  the light now; and `scrollRequest` is released only once the pulse is over, because it keys the
  pane's `.task(id:)` and clearing it early cancels the very task doing the revealing.
- **The sidebar's field is the system's, not `SettingsFilterField`.** That one is borderless because
  it lives inside a `Form` row; the sidebar's is `.searchable`, which AppKit seats as a split-item
  accessory with a soft scroll edge — the list blurs out under it, as in System Settings.
- **A `Form` realizes every row it is handed, and a lazy stack rebuilds a row's AppKit controls.**
  Handed 400 apps directly, a `Form` took 750 ms and 2040 views; a `LazyVStack` in one Form row
  fixed that, but tears a row's `TextField` and checkbox — both `NSView`s — down when the row scrolls
  off and builds them again when one scrolls on, about 7 ms and 4 ms on macOS 27. A fast scrollbar
  drag replaces a screenful of rows per update, so the list froze for 100–400 ms at a time.
  So **a long Settings list holds no AppKit control.** Every launcher-item list
  (`LauncherItemsList`, which Apple Shortcuts shares), Quicklinks and custom commands list read-only
  rows through `SettingsPageRows` (`Features/Settings/SettingsPages.swift`) — a `LazyVStack` in one
  Form row — and a row opens the item's own page, where its alias field, shortcut recorder and
  switches live, as an extension's row does. Quick Actions' short list and the agent's shell and
  path rules (AI › Rules) draw the same read-only rows as native Form rows, since they never grow
  long enough to need the lazy stack; a rule's row was a pattern field, two pop-ups and three
  buttons, about 16 ms each to build. `navigation.page` names the item by its entry ID, and
  `SettingsPagedPane` shows the pane's list or that page and scrolls the list back to the row on
  Back; Configure Command opens the page directly (`AppEntry.settingsPage`). A row shows what its
  page sets as badges (`SettingsEntryBadges`): the alias as a chip, the shortcut as key caps, an
  eye-slash when hidden, a dimmed label when off, then a chevron. An `NSTableView` reusing hosted
  rows with their controls is no answer: each hosted row is its own hosting view, about twice a Form
  row's cost, so 51 System Settings rows take 200 ms to open and a scroll step misses frames.
  Read-only lazy rows open that pane in about 85 ms.
  Rows are a fixed height, matching the native Form row they stand in for: 45 pt for a one-line
  launcher row, 52 pt for a title over a `.caption` subtitle; the stack hangs 11 pt into the Form
  row's padding at the top (including the filter's divider) and 10 pt at the bottom. A lazy row may
  not be built yet, so a pane that lists one marks its section with `.settingsFilterSeed`, and a
  search result naming a row narrows the filter onto it; the row's title then carries the pulse.
  `SettingsListMetrics` keeps row icons at one size, and `SettingsScopeRow` renders folder and
  application scope icons consistently across pages.
- **A pane taller than a screenful may hold its lower sections back a frame.** General mounts
  Calculator and Search from a `.task` after `await Task.yield()` — a task body runs synchronously up
  to its first suspension, so without the yield they land in the first frame anyway. AI does the
  same below Default Model. Agent builds three tool groups with the pane, then one more per frame
  through a `.task(id:)` keyed on the count, so each step waits for the last one's commit: its
  Allow/Ask/Deny pop-ups stalled one frame for 100–150 ms, and staged no frame passes ~55. The MCP
  servers' pickers, Tool call rounds and Notify come with the last group. A pending search reveal
  into either pane mounts everything at once, so the jump has its row to scroll to.
- **The sidebar's highlight moves before the pane builds.** `SettingsDetailView` keeps showing the
  previous pane until a `.task(id: navigation.tab)` past `Task.yield()` catches it up, so a click is
  answered in ~10 ms and the pane follows on the next frame, as in System Settings; a pane that
  paints in one update took the highlight down with it for 100–280 ms.
- **A pane never asks TCC on the main actor.** A status read is a round trip to TCC — Contacts costs
  ~17 ms every time, Accessibility and Calendars ~45 ms on the first — so the Permissions pane reads
  all four together in a `Task.detached`, polls that each second while open (nothing announces a
  grant made in System Settings), and opens on the last read in ~65 ms rather than ~280.

### The window-layout editor

`Theme.Size.layoutEditorSheet` is **900 × 660, both stated**. The width less
`layoutInspectorColumn` (300) leaves the preview two thirds of the panel, and the canvas is greedy
inside it — a fixed preview box would spend that third on margin. **The height is stated because the
inspector grows**: picking an app reveals Argument, Size, Offset and Position, and an intrinsic
panel would jump out from under the pointer mid-click. The inspector scrolls if it ever overflows.

Every inspector control — text field, dropdown, add button — is one `layoutFieldChrome`: a
`Radius.barControl` rounded rect at `layoutControlHeight`, `cardFill` on `cardStroke`, accent-stroked
while focused. A numeric field fills its half of the row rather than sizing to a stated width, so a
value can never be cropped, and `layoutFieldUnit` keeps "%" and "pt" on one x.

**The entry dropdown is a button and a popover, not a `Menu`**: a menu label stretches an `NSImage`
out of aspect, which is what made the app icon smear. The rest of the app already picks apps this
way (`AppPickerPopover`).

In the position grid the **glyph floats in a wider cell** carrying the `contentShape`, so a click
anywhere in the cell lands — a bare stroke is hittable only on the line itself. Each anchor's block
takes half a pinned axis and all of a spanned one, which is what makes nine cells nine silhouettes
rather than nine identical rectangles.

`layoutPreviewGround` is **`adaptive`, never `ramp`**: a drawn display is dark in both appearances,
and a ramp would invert it in Light. `layoutPreviewWindow` is white in both for the same reason — it
sits on that always-dark plate. `Radius.glyph` (2) exists because `thumbnail` rounds a 10 pt square
into a circle.

The Save button draws a `⌘ ↵` cap, which the no-caps-on-buttons rule above otherwise forbids. That
rule guards against a printed cap drifting from what `DialogPanel.sendEvent` handles separately; here
the cap and the behaviour come from one `.keyboardShortcut`, so the drift is structurally impossible.
See [features/window-layouts.md](features/window-layouts.md#the-editor).

### The shortcut recorder callout

`ShortcutRecorder` is a `shortcutRecorder` (**120pt**) field showing only the binding — one cap per
modifier and one for the key (`HotKeyBinding.keycaps`), with a Hyper chord's modifiers collapsed into
the single ✦ cap. A sided modifier, which only Dictation records, is one cap whose glyph carries a
small `L` or `R` prefix (`KeyCapChip`'s `prefix`, `KeyCapChip.Label` in the field), and VoiceOver
hears it as "Right Option". Recording is narrated by
`ShortcutRecorderPopover`, a small **132 × 82** callout above it: caps, one label line, an `esc` cap in
the top-left corner. Its fixed frame shows the prompt (`⌥ A` at half opacity, "Type a
shortcut"), live held keys, a pending second Globe tap, Dictation's held or tapped sided modifier
("Release to record", "Tap again to double"), or a conflict (rejected caps + owner, orange).

- **An ancestor draws it.** The open recorder publishes its bounds via `ShortcutRecorderAnchorKey`;
  `.shortcutRecorderPopoverHost()` sits on `SettingsDetailView` — one host above every pane's
  `Form`, and on `OnboardingView`. An overlay on the row would be clipped by the scroll view.
- **`shortcutPopover.width` is load-bearing.** The callout centres on the recorder only while it
  fits either side of it; wider than that and the clamp kicks in and skews the caret.
  `Tests/callout-test.swift` pins this.
- **One glass shape.** `CalloutShape` (`HotKeys/UI/`) draws body and caret as a single path so `glassEffect`
  lenses them together. The caret is two straight edges meeting at an arc — a rounded-tip triangle,
  not a dome. Stock `.regular` glass, no hand-tuned shadow, as in `PopoverMenu`.
- **Placement is pure.** `CalloutPlacement` (`HotKeys/UI/`) picks above-vs-below, clamps, and walks the caret;
  the harness compiles it against the real `Theme` so a retuned token can't outdate the assertions.
- **`KeyCapChip.Scale`** is `compact` / `standard` / `hero` — three tokenised sizes, no stray frames.
- `allowsHitTesting(false)`: clicks reach the capture session's mouse monitor; a click on the active
  recorder toggles it off, and a click elsewhere closes it.

The calculator's inline `CalculatorCard` reuses this card language (`cardFill` + `cardStroke`) rather than the row language, since it's a highlighted answer, not a list item. A value answer is a **two-column** layout: a source column (input echo) and a target column (result), separated by a centered `arrow.right` glyph (no divider line). `LeadCardColumn` is that column, pill included, so the colour card is built from the same part rather than a copy of it. Each column optionally carries a word-name **badge pill** beneath its value (`keyCap` font, `controlSurface` fill, `keyCap` radius) — `Expression`→`Result` for scalar arithmetic, unit or currency names for typed results (`Expression`→`Kilograms`), and moment labels for a date/time calc (`12:18 AM`→`9:00 AM`, `Friday, 24 July`→`Friday, 9 April, 2027`). A trailing operator keeps the last complete result and its badge visible while the next operand is being typed.

---

## The palette search field

Its placeholder is drawn by Blitz, not by the field's `prompt` — an `NSTextField` renders a prompt
through either its cell or its (one point taller) field editor, so a real prompt steps vertically when
focus moves. Don't reintroduce `prompt:` on that field. Drawing it costs one thing the real prompt
gets free: it must be gated on `PaletteState.isComposing` as well as an empty query, or it sits under
an IME's marked text. See
[features/palette.md](features/palette.md#the-placeholder-is-blitzs-not-the-fields).

## The app icon

Source: `Blitz/blitz.icon` (Icon Composer), `Assets.xcassets/MenuBarIcon.imageset`.

The mark is a **disc split by a lightning bolt**: the bolt is cut out of the disc as negative space,
running clean through it, so the disc falls into two halves.

- **One white layer on transparency, `glass: true`.** `Assets/Bolt.svg` has no colour of its own, so
  Icon Composer derives Default, Dark, Tinted and Clear from it. The violet is the `icon.json` fill's
  `automatic-gradient`, the same `#863BFF` as `Theme.Colors.brand`. Retune the colour there, not in
  the SVG. It is the same recipe as Yana's owl.
- **The cut is the bolt grown by 22 units with mitred corners**, and it runs past the disc at both
  ends. Each half is therefore one closed path: a single arc of the r=372 disc plus straight edges.
- **The menu-bar template is the same mark with the cut grown by 30**, cropped to the disc. At 16pt
  the wider cut is what keeps the bolt from closing up into a plain circle.
- Keep the two files' paths in step when editing either.
- **The menu-bar item carries one piece of feature state: the agent's waiting dot.** While any chat
  waits on the reader (`AIChatSurfacesState.isAnyWaiting`), `MenuBarLabel` swaps the template for
  `MenuBarIcon.waiting`: the same image with a 5 pt dot in its top-right corner, parted from the
  mark by a 1.5 pt ring cleared out of it, and still a template, so the bar tints mark and dot
  alike. Nothing else may hide or reshape the item. See
  [features/agent.md](features/agent.md#the-badge-and-the-dot).

---

## Rules for agents working on the UI

- **Restyle from rendered screenshots, not guessed values.** Compare rendered screenshots over a light desktop. There's no screen-recording from the shell here — verify AppKit rendering with a `swiftc` harness that prints layer state, and let the user do visual sign-off.
- **Don't add behavior that wasn't requested.** A restyle changes appearance, not interaction — keep selection/scroll/dismiss/focus flows exactly as they are unless the task is about them.
- **New tokens go in `Theme`**, referenced everywhere. No magic numbers in views.
- **Keep the shared grammar shared.** If you change row insets, the `fill` precedence, section-header style, or keycap style, change it for _all_ lists — divergence is the bug, not the feature.
- **Build & verify** with the real toolchain (see [`development.md`](development.md)); a design change that doesn't compile under Swift 6 mode isn't done.

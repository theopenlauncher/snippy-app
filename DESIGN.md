# Snippy Design System

This document defines how Snippy looks, moves and behaves. It is the source of truth for every
screen: the capture overlay, the editor, toasts, pinned images, the menu-bar menu and Settings.
The tokens described here are implemented in code in
[`Packages/SnippyKit/Sources/SnippyDesign`](Packages/SnippyKit/Sources/SnippyDesign) — if the code
and this document disagree, fix one of them in the same change.

> Branding note: Snippy's mascot and final brand artwork are **deliberately out of scope** for now.
> The app icon and menu-bar glyph in the repository are interim, drawn from simple geometric
> shapes, and will be replaced when the brand work lands.

---

## 1. Design philosophy

1. **Content first.** A screenshot tool's UI exists to get out of the way. Chrome is quiet,
   neutral and compact; the captured image is the loudest thing on screen.
2. **Native before novel.** Use standard macOS controls, menus, window behaviour, keyboard
   conventions and system materials. Custom UI is reserved for surfaces macOS has no equivalent
   for (capture overlay, canvas, readouts, toasts).
3. **Fast hands, visible depth.** Keep Shottr-style single-key power, but never make it the *only*
   way in. Every shortcut is discoverable from a tooltip, a menu item, a key-hint bar or the
   shortcut sheet.
4. **Calm voice.** Plain, short, friendly copy. No nags, no jokes at the user's expense, no
   exclamation marks in errors. Say what happened and what to do next.
5. **Honest UI.** A control only exists if it works. Disabled controls explain *why* inline,
   not behind a "?" button.
6. **Safe by default.** Destructive or privacy-sensitive actions (redaction, uploads, deleting
   history) default to the safe choice and say so.

---

## 2. Colour system

Snippy uses **semantic tokens**. Views never hard-code hex values; they use the tokens below,
each of which has a light and a dark value.

### 2.1 Brand accent — "Snippy Tangerine"

| Token | Light | Dark | Use |
|---|---|---|---|
| `accent` | `#F2611D` | `#FF7A33` | Active tool, selection marquee, focus in custom surfaces, primary custom buttons |
| `accentSoft` | accent @ 14 % | accent @ 22 % | Active-tool pill background, hover tint |
| `onAccent` | `#FFFFFF` | `#1A0B02` | Text/icons on an accent fill |

The brand accent is used on **Snippy-owned surfaces** (overlay, editor, toasts, readouts). Standard
AppKit/SwiftUI controls in Settings keep the **user's system accent colour**, so Settings feels
like every other Mac app.

Why tangerine: it reads clearly on both light and dark UI screenshots, is distinct from the
red/purple defaults commonly used for annotations, and is not the blue of system selection, so
"Snippy's marquee" is never confused with a selection inside the screenshot.

### 2.2 Neutrals

| Token | Light | Dark | Use |
|---|---|---|---|
| `canvasBackground` | `#E9E9EC` | `#1B1B1F` | Area around the image in the editor |
| `canvasChecker` | `#DCDCE0` | `#232328` | Transparency checkerboard (alternate square) |
| `chromeBackground` | system window background | system window background | Toolbars, panels |
| `hudBackground` | `NSVisualEffectView.Material.hudWindow` | same | Toasts, overlay badges, pinned-image controls |
| `textPrimary` | `labelColor` | `labelColor` | |
| `textSecondary` | `secondaryLabelColor` | `secondaryLabelColor` | Captions under readouts |
| `textTertiary` | `tertiaryLabelColor` | `tertiaryLabelColor` | Hints, placeholders |
| `separator` | `separatorColor` | `separatorColor` | Hairlines between toolbar groups |
| `overlayDim` | black @ 40 % | black @ 45 % | Dimmed area outside a capture selection |

### 2.3 Status

| Token | Value (both modes, slightly brighter in dark) | Use |
|---|---|---|
| `success` | system green | "Granted", "Saved" |
| `warning` | system orange | "Needs relaunch", location warnings |
| `danger` | system red | "Not granted", errors |

Status is **never conveyed by colour alone**: every status badge pairs colour with an SF Symbol and
a word.

### 2.4 Annotation palette

Eight defaults, chosen for contrast on both light and dark UI. Users can add custom colours.

| Name | Hex |
|---|---|
| Signal Red | `#FF3B30` |
| Tangerine | `#FF8A00` |
| Sun | `#FFCC00` |
| Leaf | `#34C759` |
| Lagoon | `#00B7C3` |
| Sky | `#0A84FF` |
| Iris | `#7D5CFF` |
| Ink | `#1C1C1E` |
| Paper | `#FFFFFF` |

(Nine swatches: a 3 × 3 grid. Default annotation colour: Signal Red.)

---

## 3. Typography

All text uses the system font (SF Pro) via semantic SwiftUI styles so Dynamic Type-like scaling
and accessibility settings work.

| Token | SwiftUI | Size / weight | Use |
|---|---|---|---|
| `title` | `.title3.weight(.semibold)` | 15 / semibold | Window and sheet titles, onboarding headings |
| `headline` | `.headline` | 13 / semibold | Section headers, toast titles |
| `body` | `.body` | 13 / regular | Default |
| `callout` | `.callout` | 12 / regular | Helper text under settings |
| `caption` | `.caption` | 10–11 / regular | Readout captions, key-hint labels |
| `readout` | `.system(.body, design: .monospaced).weight(.semibold)` + `monospacedDigit()` | 13 / semibold | Size, zoom, colour values — numbers must not jitter |
| `keycap` | `.system(size: 11, weight: .medium, design: .rounded)` | 11 / medium | Keycap glyphs |

Rules: sentence case everywhere ("Save to folder", not "Save To Folder") except menu items,
which follow Apple's title-case menu convention. Numbers that change live always use
monospaced digits.

---

## 4. Spacing

A **4-point grid**.

| Token | Value | Use |
|---|---|---|
| `xxs` | 2 | Icon-to-badge gaps |
| `xs` | 4 | Tight groups (keycaps in a combo) |
| `s` | 8 | Default gap between related controls |
| `m` | 12 | Padding inside panels and toasts |
| `l` | 16 | Gap between groups; window content margins |
| `xl` | 24 | Section spacing in onboarding |
| `xxl` | 32 | Hero spacing (empty states) |

Settings use the native grouped `Form` style, which provides its own spacing; custom spacing is
only applied inside custom components.

---

## 5. Corner radii

| Token | Value | Use |
|---|---|---|
| `small` | 4 | Keycaps, swatches, checkerboard tiles |
| `control` | 6 | Toolbar buttons, segmented style pickers, active-tool pill |
| `panel` | 10 | Floating properties panel, popovers' inner cards, thumbnails |
| `hud` | 14 | Toasts, overlay badges, pinned-image hover bar |
| `window` | system | Windows keep macOS's own corner radius |

Use `RoundedRectangle(cornerRadius:style: .continuous)` everywhere.

---

## 6. Components

### 6.1 Buttons
- **Standard actions** use native `Button` with `.bordered` / `.borderedProminent` styles.
- **Toolbar icon button** (`SnippyToolbarButton`): 28 × 28 pt hit area, 16 pt SF Symbol, `control`
  radius. States: rest (secondary label colour), hover (`accentSoft` @ 50 % background), pressed
  (`accentSoft`), **active/selected tool** (`accentSoft` background + `accent` glyph), disabled
  (tertiary). Every toolbar button has a tooltip of the form *"Arrow (A)"* and an accessibility label.
- **Destructive** actions use `role: .destructive` and always confirm if not undoable.

### 6.2 Toolbars
- The editor toolbar lives in the window's unified title bar (`NSToolbar`, `.unified` style).
- Order, left → right: **Output** (Copy, Save, Pin, Share) · **Tools** · flexible space ·
  **Readouts** (colour, size, zoom).
- Groups are separated by 12 pt space and a hairline `separator`.
- When the window is too narrow, tools collapse into an overflow menu that keeps the last-used
  overflow tool visible.

### 6.3 Readouts
Two-line stat blocks: value in `readout` style, caption in `caption`/`textSecondary`. Each
readout is a button that opens a **teaching popover** (formats, presets, and the shortcuts that
relate to it).

### 6.4 Panels
- **Properties panel**: floating `hud`-material card under the toolbar, `panel` radius, `m` padding,
  shows colour swatch, size slider and style segments for the selected object. A setting allows
  docking it as a sidebar inspector instead.
- **Toast** (`ToastView`): top-centre of the active screen, `hud` material, `hud` radius, app glyph +
  bold title + optional 2–3 line preview + at most **one** follow-up action. Auto-dismiss after
  2.5 s (6 s if it has an action), pauses while hovered, dismiss by click or upward drag.

### 6.5 Menus
- The **menu-bar menu** is a native `NSMenu`: capture actions first (with their shortcuts shown as
  key equivalents), then tools (OCR, history), then app items (Settings…, Quit).
- Menu items use title case and an ellipsis when they open a window that needs further input.

### 6.6 Dialogs & sheets
- Use `NSAlert` for confirmations; use sheets attached to the relevant window when possible.
- Errors: title says what failed ("Couldn't save the screenshot"); body says why and what to do;
  a primary action that fixes it if possible ("Choose Folder…").

### 6.7 Settings
- Native `NSTabViewController` with toolbar-style tabs (SF Symbol + label), each hosting a SwiftUI
  `Form` with `.formStyle(.grouped)`.
- Tabs are grouped by intent: **General · Capture · Output · Shortcuts · Permissions · About**
  (more tabs, e.g. *Text Recognition* and *Integrations*, appear as their features ship).
- Dependent settings are indented under their parent and explained with helper text when disabled.

### 6.8 Keycaps
`KeycapView`: rounded-rect (`small` radius), 1 pt `separator` stroke, subtle fill, `keycap` type.
Used in shortcut sheets, hint bars and tooltips' long forms.

### 6.9 Status badges
`StatusBadge`: SF Symbol + short word, tinted with a status colour (`checkmark.circle.fill`
Granted, `exclamationmark.triangle.fill` Needs attention, `xmark.circle.fill` Not granted).

---

## 7. Iconography

- **SF Symbols** for all UI glyphs, `.regular` weight in toolbars, `.medium` in HUDs, rendered
  `hierarchical` where a symbol has layers.
- One symbol per concept, used consistently everywhere (menu, toolbar, Settings tab):

| Concept | Symbol |
|---|---|
| Fullscreen capture | `display` |
| Area capture | `rectangle.dashed` |
| Window capture | `macwindow` |
| Scrolling capture | `arrow.up.and.down.text.horizontal` |
| Text recognition | `text.viewfinder` |
| Copy | `doc.on.doc` |
| Save | `square.and.arrow.down` |
| Pin | `pin` |
| Settings | `gearshape` |
| Shortcuts | `command` |
| Permissions | `lock.shield` |
| Output | `tray.and.arrow.down` |
| History | `clock.arrow.circlepath` |

- The **menu-bar glyph** is a custom template image (four viewfinder corners around a dot), drawn
  in code so it renders crisply at any scale and adapts to light/dark menu bars. It briefly pulses
  after a capture, copy or save.
- No Shottr icons, artwork or mascot are used or imitated.

---

## 8. Motion

| Token | Duration | Curve | Use |
|---|---|---|---|
| `quick` | 0.12 s | ease-out | Hover, press, tool switch |
| `standard` | 0.20 s | ease-in-out | Panels appearing, toolbar morphing |
| `toast` | spring (response 0.35, damping 0.8) | — | Toast in/out |
| `emphasis` | 0.45 s | ease-in-out | Menu-bar glyph pulse |

Principles:
- Motion explains **where something came from or went** (toast drops from the top, pin lifts from
  the editor). No decorative motion.
- Capture must **never wait on animation**: overlays appear instantly; animations run alongside.
- **Reduce Motion**: replace movement with cross-fades and skip the menu-bar pulse.

---

## 9. Light and dark appearance

- Every Snippy surface follows the system appearance by default.
- The editor offers an **Editor appearance** setting (System / Light / Dark) because many people
  prefer a dark canvas for screenshots regardless of system theme.
- HUD surfaces (toasts, overlay badges) use the `hudWindow` material, which is dark in both modes
  for legibility over arbitrary screen content.
- Colours are defined as dynamic `NSColor`s, so they update live when the appearance changes.

---

## 10. Interaction states

Every interactive element defines: **rest, hover, pressed, focused (keyboard), selected/active,
disabled**. Keyboard focus uses the system focus ring on native controls and a 2 pt `accent` ring
on custom ones. Disabled elements remain readable (tertiary label colour, never below 3:1 contrast)
and carry an explanation in helper text or the tooltip.

---

## 11. Accessibility

- **VoiceOver**: every control has an `accessibilityLabel`; toolbar tools announce their name and
  shortcut; readouts announce value and caption ("520 by 584 pixels, image size").
- **Keyboard**: everything reachable without a mouse. Tab cycles controls in Settings; in the
  editor, Tab cycles annotation objects, arrows move them, ⌫ deletes.
- **Contrast**: text meets WCAG AA (4.5:1, 3:1 for large text). Increase Contrast swaps hairlines
  to `separatorColor` at full opacity and thickens marquee strokes.
- **Reduce Motion / Reduce Transparency**: respected (materials fall back to solid colours).
- **Colour independence**: status and tool state never rely on colour alone.
- **Text size**: SwiftUI views use semantic fonts so they scale with the user's preferences.

---

## 12. Copy guidelines

| Do | Don't |
|---|---|
| "Screenshot copied" | "Image successfully copied to the clipboard!" |
| "Snippy needs Screen Recording permission to capture your screen." | "Error: TCC denied." |
| "Saved to Pictures/Snippy" | "Done!" |
| "Couldn't save — the folder is missing. Choose another folder." | "Save failed." |

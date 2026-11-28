# Multi-monitor test checklist (Milestone 2 — capture experience)

The capture overlay needs Screen Recording permission and real displays, so it can't run in CI.
Run this checklist by hand before marking any M2 item ✅ in [ROADMAP.md](../ROADMAP.md), and
record the date, macOS version and setup you used.

Selection maths, snapping and the point ↔ pixel conversions behind every step here are covered by
unit tests (`swift test --package-path Packages/SnippyKit`: `SelectionTests`,
`DisplayLayoutTests`, `CaptureOptionsTests`). This list checks what tests can't: windows, Spaces,
the window server and the pixels that actually land in the file.

## Setup

Build with a stable signature (README → Signing), run from `/Applications`, grant Screen
Recording. For pixel checks, open captures in Preview (Tools → Show Inspector shows pixel size and
DPI) or Snippy's viewer (size readout).

| ID | Display setup | Notes |
|---|---|---|
| S1 | Built-in Retina only | Baseline |
| S2 | Retina laptop + 1× external, external to the **right** | Mixed scale |
| S3 | Same as S2 with the external **above** the laptop | Negative Quartz y |
| S4 | Same as S2 with the external **left of / below** the laptop | Negative Cocoa x/y |
| S5 | Built-in display set to a *scaled* resolution ("More Space") | Non-integer backing |
| S6 | Two externals + laptop, laptop closed (clamshell) if possible | Primary not built-in |
| S7 | System Settings → Desktop & Dock → "Displays have separate Spaces" **off** | One Space across displays |

Run every section on S1 and S2; run the ★ rows on S3–S7 as well.

## 1. Frozen overlay

| # | Step | Expected |
|---|---|---|
| 1.1 ★ | Play a video on one display, press ⇧⌘2 | Every display freezes at once (the video stops in the overlay); one overlay per display |
| 1.2 ★ | Look at each display's overlay | Frozen image lines up exactly with what was there (no offset, no blur, no gap under the menu bar or notch) |
| 1.3 | Press Esc | Overlay closes on every display; nothing opens, no toast, nothing on the clipboard |
| 1.4 | Right-click | Same as Esc |
| 1.5 ★ | Open a fullscreen app (e.g. Safari ⌃⌘F) and press ⇧⌘2 | Overlay appears over the fullscreen app without switching Spaces |
| 1.6 | Switch to another Space (⌃→) and press ⇧⌘2 | Overlay appears on the current Space |
| 1.7 | While the overlay is up, check the app underneath | Its title bar stays active (Snippy doesn't steal focus); ⌘Q/⌘W don't reach any app |
| 1.8 ★ | Connect or disconnect a display while the overlay is up | Overlay closes without capturing |

## 2. Area selection

| # | Step | Expected |
|---|---|---|
| 2.1 | Drag a rectangle | Outside dims, selection is bright with an orange/white border; size badge shows live pixel size |
| 2.2 | Release | Capture is the exact rectangle; viewer (or thumbnail) shows the same pixel size as the badge |
| 2.3 | Hold ⇧ while dragging, in all four directions | Selection stays square; badge says "⇧ square"; releasing ⇧ mid-drag returns to free size |
| 2.4 | Click without dragging | Nothing is captured; overlay stays for another try |
| 2.5 | Press L | Magnifier toggles; the choice is remembered the next time |
| 2.6 | Hold Z | Large 10× lens with crisp pixels and a centre-pixel outline; released Z → back to normal |
| 2.7 | Arrow keys and W/A/S/D, before and during a drag | Pointer (and the dragged corner) moves by exactly one physical pixel; ⇧+arrow moves 10 |
| 2.8 | Hold ⌘ and move the mouse | Pointer moves at about a quarter speed; badge says "⌘ precise"; no snapping |
| 2.9 | Drag near a window's edge (without ⌘) | Edge snaps to the window frame within ~8 pt; turning off *Snap to window edges* stops it |
| 2.10 | Look at the hint bar | Lists the keys for the current mode; moves to the top when the pointer or selection is near the bottom; hidden when turned off in Settings |
| 2.11 ★ | On S2: drag a selection **across** the two displays | One image; its scale is the Retina one (2×); the 1× part is enlarged with sharp pixel doubling; nothing is missing at the seam |
| 2.12 ★ | On S3/S4: drag across displays, including the gap where they don't overlap | Gap areas are transparent in PNG; the rest lines up |
| 2.13 ★ | On S5: capture a small area with fine text | Pixel size = points × backing scale; text sharp |
| 2.14 | Capture a 1×1 pt area on Retina using nudging | 2×2 px image |

## 3. Window capture

| # | Step | Expected |
|---|---|---|
| 3.1 | ⇧⌘2 then Space | Window mode: the window under the pointer is highlighted with its name and size; Space again → back to area |
| 3.2 | Click a window that is partly covered by another | The whole window is captured, including the covered part |
| 3.3 | ⌥⇧⌘4 (Any window) | Overlay opens directly in window mode |
| 3.4 | ⌥⇧⌘3 (Active window) in a normal app | Front window of the frontmost app is captured without any overlay |
| 3.5 | ⌥⇧⌘3 with only the desktop (Finder, no windows) focused | "No active window" toast, then window picking |
| 3.6 | Background **Wallpaper** | Window with shadow on the current desktop picture, even margin all round |
| 3.7 | Background **Transparent** | PNG has alpha; soft shadow visible when placed on a coloured background in Preview/Keynote |
| 3.8 | Background **Solid colour** (pick a colour) | Window and shadow on exactly that colour |
| 3.9 | Background **Trim shadow** | No shadow, no margin; image size = window size × scale |
| 3.10 ★ | On S2: capture a window on the 1× display, then on the Retina display | 1× and 2× images respectively |
| 3.11 ★ | Window straddling two displays | Captured whole (window capture doesn't depend on display bounds) |

## 4. More capture modes

| # | Step | Expected |
|---|---|---|
| 4.1 | Capture an area, then ⌥⇧⌘2 (Repeat last area) | Same rectangle captured again immediately, no overlay; works after relaunch |
| 4.2 | Repeat last area before any area capture | Falls back to the area overlay |
| 4.3 ★ | Capture an area on the external display, unplug it, Repeat | Falls back to the area overlay (no error) |
| 4.4 | ⌥⇧⌘5 (Delayed) with 3, 5 and 10 s chosen (Settings or menu → Delay) | Countdown HUD on the pointer's display counts down; overlay appears frozen at zero |
| 4.5 | Open a menu in another app during the countdown | The frozen image includes the open menu |
| 4.6 | Click the countdown, or press ⌥⇧⌘5 again | Countdown cancels; nothing captured |
| 4.7 | Pointer **Always** / **Never** / **Automatic** with fullscreen, area, window and delayed captures | Always: pointer in every capture. Never: none. Automatic: only in delayed captures |
| 4.8 ★ | Fullscreen with *Combine all displays* on (S2–S4) | One image laid out like System Settings → Displays; empty corners transparent; menu item reads *Capture All Displays* |

## 5. Thumbnail

| # | Step | Expected |
|---|---|---|
| 5.1 | Turn on *Show a thumbnail instead after an area capture*; capture an area | Thumbnail slides in bottom-right of the display the capture came from; no viewer window opens |
| 5.2 | Hover | Copy, Save, Open and Close appear; the auto-hide timer pauses |
| 5.3 | Copy / Save / Open / Close | Copy → clipboard + toast; Save → file in the screenshots folder + toast; Open → viewer; Close → gone |
| 5.4 | Click the thumbnail | Opens the viewer |
| 5.5 | Drag the thumbnail into Finder, Mail and Slack | A PNG (or the chosen format) named by the filename template is dropped; thumbnail hides after the drop |
| 5.6 | Auto-hide 5 s / 10 s / 30 s / Never | Hides after that time (Never: stays) |
| 5.7 | Window and fullscreen captures | Still open the viewer (thumbnail is for area captures) |

## 6. Shortcuts and menus

| # | Step | Expected |
|---|---|---|
| 6.1 | Settings → Shortcuts | Fullscreen, Area, Repeat last area, Active window, Any window, Delayed — each recordable and clearable |
| 6.2 | Menu-bar menu | Same actions with their shortcuts; Delayed shows the current delay; Delay submenu ticks the chosen value |
| 6.3 | Record a combination used by another app | Inline error next to the recorder |
| 6.4 | File menu (with a Snippy window open) | Lists every capture action |

## Results log

| Date | macOS | Setup | Sections passed | Issues |
|---|---|---|---|---|
| | | | | |

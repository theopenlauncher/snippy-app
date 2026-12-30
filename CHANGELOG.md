# Changelog

All notable changes to Snippy are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.3.8] — 2026-12-30

### Fixed
- Automatic scrolling capture stops by itself at the end of the page. A video, animation or hover
  effect there used to look like a frame that had scrolled too far, so Snippy scrolled back up and
  tried again, often until Return was pressed. Frames whose content is still in place now count as
  not scrolled, and Snippy never scrolls back up to recover.
- The empty space seen when a trackpad overshoots the end of a page is no longer in the image.
- Long scrolling captures use less memory.

### Changed
- Automatic scrolling is one continuous motion instead of jumps with pauses.
- Scrolling by hand also ends by itself: keep scrolling at the end of the page (or let it bounce) and
  the capture finishes about a second later. Pausing halfway doesn't end it.

## [0.3.7] — 2026-12-22

### Added
- **Search with Google Lens** in the capture window: a Search button next to Copy, Save and Drag
  uploads the screenshot (with any cut-outs) to Google Lens and shows the results in a Google Lens
  window. Links in the results open in your default browser. The capture window stays open, so you
  can still copy or save the screenshot.

## [0.3.6] — 2026-12-21

### Added
- **Color picker** in the capture window: hover over the screenshot and the toolbar shows the color
  under the pointer, as a swatch and its sRGB hex code. Press Tab to copy the hex code (for example
  `#1E90FF`). The window stays open, so you can pick more colors.

### Changed
- The screenshot is dragged into other apps only with the toolbar's Drag button, so the pointer
  stays an arrow over the image.
- When the window is too narrow for all the toolbar readouts, the ones that fit stay (the color
  first) and a small chevron at the end steps through the rest, a page at a time, then back. Click
  anywhere else, or press Esc, to go back. The glass around the readouts fits them and resizes
  smoothly. Nothing moves into the toolbar's overflow menu any more.

## [0.3.5] — 2026-12-19

### Fixed
- The Cut Out and Freeform Cut Out buttons work again; in 0.3.4 clicking them did nothing. They are
  regular toolbar buttons matching Copy, Save and Drag, and the active tool's icon is drawn in the
  accent color, with no selection box around it.

## [0.3.4] — 2026-12-19

### Fixed
- The Cut Out and Freeform Cut Out buttons in the capture window are one toggle control that matches
  the other toolbar buttons. The active tool no longer gets an extra selection box around it.

## [0.3.3] — 2026-12-18

### Added
- **Cut out** in the capture window: two toolbar tools next to Copy, Save and Drag, Rectangle (hold
  ⇧ for a square) and Freeform lasso. Select a part of the screenshot and press Return. The selected
  band is removed across the full width, and what was above it is joined to what was below. Along
  curved edges the leftover space is transparent. After a cut, drag either piece to pull them apart
  and make the image taller. Cuts and moves can be undone and redone (⌘Z / ⇧⌘Z). Copy, Save and Drag
  export the edited image.

## [0.3.2] — 2026-12-17

### Added
- In-app updates with [Sparkle](https://sparkle-project.org), read from the latest GitHub release.
  **Check for Updates…** is in the menu-bar and app menus. Snippy asks before it checks
  automatically, and Settings → General → Updates changes it later. Updates found in the background
  are announced by a message and in the menu-bar menu. Nothing is installed without confirmation.
- `scripts/release.sh` builds the release zip and its signed `appcast.xml`.

## [0.3.1] — 2026-12-15

### Fixed
- Automatic scrolling capture keeps going to the end of the content. It now scrolls from the middle
  of the selection (trying other spots if nothing moves there) instead of its right edge, no longer
  turns around when the first scroll is slow to register, and recovers from frames it can't line up.
- Scrolling capture keeps everything it scrolled past on pages with translucent or changing headers,
  animations, videos or hover effects, which used to leave only the selected area.
- Scrolling by hand is followed more closely, so faster scrolling no longer loses track.

## [0.3.0] — 2026-12-08

### Fixed
- Scrolling capture now stitches the scrolled content instead of returning only the selected area.
  Frames were compared pixel for pixel, but captures of the same content are rarely bit-identical
  once it has moved, so no frame ever lined up. Rows are now compared with a small tolerance.
- A sidebar or window edge inside the selection no longer stops scrolling capture from lining up
  frames.
- Scrolling capture no longer reverses direction after a single frame it couldn't line up; it only
  flips when the content actually moved the wrong way.

## [0.2.6] — 2026-12-06

### Changed
- Snippy now notices Screen Recording (and Accessibility) being switched on in System Settings while
  it runs, without a relaunch in most cases. It keeps checking in the background until the permission
  is allowed — not only while the setup window is open — and checks again whenever you switch back
  to it. When access arrives, the setup window comes back to the front showing you're ready, or a
  toast confirms it if the window is closed. **Relaunch Snippy** now only appears after you've been
  asked for permission, as a fallback.

### Documentation
- Rewrote the README: full feature overview, default shortcuts, installation, permissions and
  privacy, and screenshots of the app in light and dark appearance (`docs/images/`).

## [0.2.5] — 2026-12-06

### Added
- **Scrolling capture** (⌥⇧⌘6, menu-bar menu, File menu): select an area or window, and Snippy
  scrolls it and stitches everything into one tall screenshot. With Accessibility allowed, Snippy
  scrolls by itself and stops at the end; without it, you scroll and Snippy follows along. Sticky
  headers and footers appear once. Return, Esc, Done or the shortcut again finish; Cancel discards.
  Settings → Capture → Scrolling capture sets automatic scrolling and the maximum length.
- Settings → Permissions shows Accessibility as an optional permission.

## [0.2.4] — 2026-12-05

### Changed
- Every Settings tab now scrolls when its content doesn't fit, and the Settings window can be
  resized vertically. Tabs open at their natural height, or smaller on screens without room for
  it, instead of cutting content off.

## [0.2.3] — 2026-12-05

### Changed
- Opening Snippy again (Finder, Spotlight, Dock) within an hour of your last screenshot — taken, or
  its window closed by copying, saving, dragging out or closing — shows that screenshot again
  instead of Settings. After an hour, or with no screenshot since launch, it opens Settings as
  before.

## [0.2.2] — 2026-12-04

### Changed
- Dragging a screenshot out of the capture window into another app now closes the window once the
  drop lands, like Copy and Save already do. A cancelled drag leaves the window open.

## [0.2.1] — 2026-12-04

### Changed
- Delayed capture now asks for the area (or window, with Space) first, then runs the countdown and
  captures that area or window live when it reaches zero — so you can open menus or hover states
  during the countdown. Previously the countdown ran first and the area was chosen afterwards on a
  frozen image.

### Fixed
- Cancelling a delayed capture by clicking the countdown HUD no longer blocks further captures.

## [0.2.0] — 2026-12-03

First tagged release. Covers Milestones 1 and 2 plus Instant Text/QR Recognition; there was no
separate 0.1.0 release.

### Added — Milestone 2 (Capture experience)
- Frozen area selection: every display is captured at once and shown frozen in one non-activating
  overlay panel per display (works across Spaces, over fullscreen apps and on mixed Retina/1×
  setups). Live pixel-size badge, ⇧ for a square, Esc/right-click to cancel.
- Precision aids: magnifier lens (L), 10× zoom while Z is held, one-pixel nudging with arrows or
  WASD (⇧ for 10), ⌘ to slow the pointer, snapping to window edges, and a key-hint bar.
- Window capture: Space in the overlay picks a window; *Capture Active Window* and *Capture Any
  Window* shortcuts. Windows are captured whole even when covered. Backgrounds: Wallpaper,
  Transparent (keeps shadow), Solid colour, Trim shadow.
- Repeat last area, delayed capture (3/5/10 s with countdown HUD), pointer Always/Never/Automatic,
  and an option to capture all displays combined into one image.
- After-capture thumbnail for area captures with Copy, Save, Open, Close, drag-out and a chosen
  auto-hide delay.
- Drag-out from the viewer window: drag the screenshot itself, or the hand handle in the toolbar,
  into any app to drop it as an image file — no need to copy or save first. Uses the export
  format and filename template from Settings; temporary drag files are cleared at launch.
- Default shortcuts: Area ⇧⌘2, Repeat ⌥⇧⌘2, Active window ⌥⇧⌘3, Any window ⌥⇧⌘4, Delayed ⌥⇧⌘5;
  all actions listed in Settings → Shortcuts, the menu-bar menu and the File menu.
- `SnippyCore`: `SelectionMath`, `DisplayLayout`/`RegionCompositor` (stitching across mixed-scale
  displays), `WindowBackgroundComposer`, capture options; 91 unit tests in total.
- `docs/MULTI_MONITOR_TEST_CHECKLIST.md`.

### Added — Instant Text/QR Recognition (from Milestone 4)
- *Copy Text or QR Code…* (default ⌥⇧⌘O, also in the menu-bar and File menus): select an area on
  the frozen screen (or press Space to pick a window) and Snippy copies the QR code's contents or
  the recognised text instead of the image. Runs on-device with Vision; nothing is saved.
- The toast offers **Open Link** for a single web-link QR code and **Join Lines** for multi-line text.
- The text and QR models load in the background at launch, so the first recognition doesn't wait for them.
- `SnippyCore.TextRecognizer` with unit tests (QR decode, text recognition, line joining).

### Changed — Milestone 2
- Settings → Capture reorganised (after-capture, area selection, window capture, pointer and
  timing, fullscreen); it now scrolls. The M1 "include pointer" switch migrates to the new
  Always/Never setting.

### Added — Milestone 1 (Foundation)
- Project documentation: `DESIGN.md` (design system), `ARCHITECTURE.md` (modules and decisions),
  `ROADMAP.md` (milestones mapped to the research feature inventory), `README.md`.
- Xcode project `Snippy.xcodeproj` (macOS 14+, Swift 6, Hardened Runtime, not sandboxed) with an
  optional git-ignored `Config/Local.xcconfig` for signing.
- `SnippyKit` Swift package:
  - `SnippyCore`: display/coordinate geometry, `KeyCombo`, filename templates with a sortable
    `%t` timecode, ImageIO encoding (PNG/JPEG/HEIC with DPI), Retina downscaling, preferences,
    unique file naming. 48 unit tests.
  - `SnippyDesign`: colour/spacing/radius/type/motion tokens, status badges, keycaps, readouts,
    toasts, interim brand glyph.
- Menu-bar app with an AppKit lifecycle: single instance, Dock icon only while windows are open
  (or always, if chosen), reopen-to-Settings, full main menu.
- Fullscreen capture of the display under the pointer with ScreenCaptureKit, excluding Snippy's own
  windows; optional pointer.
- After-capture actions (show / copy / save), clipboard as PNG + TIFF, saving with templates and
  format options, Save As that honours the typed extension.
- Capture viewer window with zoom, nearest-neighbour rendering when zoomed in, copy and save.
- Global shortcuts via Carbon with a shortcut recorder and conflict messages.
- Screen Recording onboarding with live status, relaunch helper and app-location warning.
- Launch at login (`SMAppService`), confirmation toasts, menu-bar glyph pulse.
- Interim app icon (generated by `scripts/generate-app-icon.swift`).
- Debug-only `--render-snapshots` flag for offscreen UI snapshots.
- GitHub Actions CI: unit tests and app build.

### Changed
- `LICENSE` replaced with the GNU GPL v3.0 text (was GPL v2.0).
- Template Xcode project `snippy-app.xcodeproj` replaced by `Snippy.xcodeproj`; bundle identifier is
  now `xyz.elipseday.snippy` and the product name `Snippy`.

[Unreleased]: https://github.com/theopenlauncher/snippy-app/compare/v0.3.5...HEAD
[0.3.5]: https://github.com/theopenlauncher/snippy-app/compare/v0.3.4...v0.3.5
[0.3.4]: https://github.com/theopenlauncher/snippy-app/compare/v0.3.3...v0.3.4
[0.3.3]: https://github.com/theopenlauncher/snippy-app/compare/v0.3.2...v0.3.3
[0.3.2]: https://github.com/theopenlauncher/snippy-app/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/theopenlauncher/snippy-app/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/theopenlauncher/snippy-app/compare/v0.2.6...v0.3.0
[0.2.6]: https://github.com/theopenlauncher/snippy-app/compare/v0.2.0...v0.2.6
[0.2.0]: https://github.com/theopenlauncher/snippy-app/releases/tag/v0.2.0

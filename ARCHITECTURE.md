# Snippy Architecture

This document describes how Snippy is structured, why, and the technical decisions that would be
expensive to reverse. Update it whenever a module, boundary or decision changes.

Product scope comes from [`research/FEATURES.md`](research/FEATURES.md); the visual system from
[DESIGN.md](DESIGN.md); progress from [ROADMAP.md](ROADMAP.md).

---

## 1. High-level shape

```
┌──────────────────────────── Snippy.app (AppKit lifecycle, Swift 6) ────────────────────────────┐
│                                                                                                 │
│  App/            AppDelegate · AppEnvironment (service container) · MainMenu · ActivationPolicy │
│     │                                                                                           │
│     ├── MenuBar/       StatusItemController (NSStatusItem + NSMenu, glyph pulse)                │
│     ├── Hotkeys/       HotkeyCenter (Carbon RegisterEventHotKey) · ShortcutRecorder (SwiftUI)    │
│     ├── Permissions/   PermissionsService · PermissionsWindow (onboarding, live status)          │
│     ├── Capture/       ScreenCaptureService · CaptureCoordinator · WindowList · CountdownHUD     │
│     ├── Overlay/       OverlayController (selection session) · OverlayPanel (per-display panel)  │
│     ├── Thumbnail/     ThumbnailController (after-capture preview, drag-out)                     │
│     ├── Output/        ClipboardService · SaveService · ImageExportPipeline                      │
│     ├── Viewer/        CaptureWindowController (M1 viewer → becomes Editor/ in M3)               │
│     ├── ScrollCapture/ ScrollCaptureSession (frames + CGEvent scrolling) · ScrollCaptureHUD     │
│     ├── Feedback/      ToastCenter (non-activating HUD panels)                                   │
│     └── Settings/      SettingsWindowController (NSTabViewController) + SwiftUI tabs             │
│                                                                                                 │
│  ─────────────────────────────── depends on ───────────────────────────────                     │
│                                                                                                 │
│  Packages/SnippyKit (Swift package, macOS 14+, Swift 6 language mode)                           │
│     ├── SnippyCore    pure logic, no UI: geometry & coordinate transforms, KeyCombo, filename   │
│     │                 templates & timecodes, preferences keys/defaults, capture configuration,  │
│     │                 image encoding (ImageIO), image scaling, scroll stitching. Unit-tested.   │
│     └── SnippyDesign  design tokens (colour, type, spacing, radius, motion) and reusable        │
│                       SwiftUI components (StatusBadge, KeycapView, Readout, ToastView, …)       │
└─────────────────────────────────────────────────────────────────────────────────────────────────┘
```

Planned modules (added in later milestones, same pattern — pure logic in `SnippyCore` or a new
package target, OS integration in the app):

| Module | Milestone | Responsibility |
|---|---|---|
| `SnippyEditorModel` (package) | M3 | Document, annotation model (Codable), undo stack, hit-testing, geometry |
| `SnippyRender` (package) | M3 | Core Graphics renderer for annotations and export; effects (pixelate, blur, erase) |
| `Editor/` (app) | M3 | Editor window, canvas NSView, tools, properties panel |
| `SnippyVision` (package) | M4 | OCR (Vision text), QR decoding, text masks for Blur/Erase Text |
| `Pin/`, `History/`, `Automation/` (app) | M5 | Pinned windows, history store/browser, URL scheme & App Intents |

### Dependency rules

1. `SnippyCore` imports only Foundation, CoreGraphics, ImageIO, UniformTypeIdentifiers (and later
   Accelerate/Vision). **No AppKit, no SwiftUI** — so it is deterministic and testable with
   `swift test`.
2. `SnippyDesign` imports SwiftUI/AppKit for tokens and components but contains **no app logic**.
3. App modules may depend on both packages; packages never depend on the app.
4. App modules talk to each other through the services in `AppEnvironment`, not through global
   singletons. Views receive the services they need explicitly.

---

## 2. Application lifecycle

- **Entry point:** `main.swift` creates `NSApplication`, installs `AppDelegate`, and runs. We use the
  AppKit lifecycle (not the SwiftUI `App` protocol) because Snippy is mostly windowless, needs
  precise control of windows/panels and activation policy, and SwiftUI's `Settings` scene cannot be
  opened reliably from AppKit code (`openSettings` exists only inside SwiftUI views).
- **Startup:** `AppDelegate.applicationDidFinishLaunching` builds `AppEnvironment`, registers
  default preferences, installs the main menu, the status item and global hotkeys, then shows the
  permissions onboarding on first launch (or whenever Screen Recording is missing).
- **Single instance:** if another copy with the same bundle identifier is already running, the new
  instance activates it and terminates.
- **Activation policy:** Snippy is a menu-bar app (`LSUIElement = YES`). `ActivationPolicyController`
  switches to `.regular` (Dock icon + main menu) while any Snippy window (viewer/editor, Settings,
  onboarding) is open, or permanently if *Show in Dock* is on, and back to `.accessory` otherwise.
  This gives editor windows a real menu bar (File/Edit/…) without a permanent Dock icon.
- **Reopen:** launching Snippy again (Finder/Spotlight/Dock) while it runs opens Settings — the
  escape hatch when the menu-bar icon is hidden.

---

## 3. Capture pipeline

```
Hotkey / menu / (URL, App Intent in M5)
        │  CaptureRequest { kind, display selection, options }
        ▼
CaptureCoordinator ── checks PermissionsService ──► onboarding if missing
        │
        ▼
ScreenCaptureService (ScreenCaptureKit)
   SCShareableContent → pick SCDisplay under pointer → SCContentFilter(display, excluding Snippy windows)
   SCStreamConfiguration: width/height in *pixels*, showsCursor per setting, sRGB/P3 colour space
   SCScreenshotManager.captureImage → CGImage
        │  CapturedImage { cgImage, scale, displayID, captureRect(points), date, frontmostAppName }
        ▼
AfterCaptureActions (preferences): show · copy · save   (+ pin/thumbnail in later milestones)
        ├─ ClipboardService  (PNG + TIFF on the pasteboard)
        ├─ SaveService       (folder + filename template + format → ImageEncoder)
        ├─ CaptureWindowController / Editor
        └─ ToastCenter       (confirmation)
```

Key points:
- **Pixels vs points.** Every captured image carries its `scale` (backing scale factor of the
  source display). Sizes shown to the user default to points; DPI metadata written on export is
  `72 × scale` (144 for Retina). Downscaling to 1× is an export option.
- **Coordinate spaces.** Three spaces exist: Cocoa global (points, origin bottom-left of the
  primary display), Quartz/ScreenCaptureKit global (points, origin top-left of the primary display),
  and image pixels (origin top-left). All conversions live in `SnippyCore.ScreenGeometry` and are
  unit-tested, including mixed-scale multi-display layouts and displays above/left of the primary.
- **Own windows** (toasts, overlays, viewer) are excluded from captures via `SCContentFilter`'s
  `excludingWindows`, matched by our process ID.
- **Latency.** The process stays resident; shareable content is fetched per capture (fast, and
  always correct after display changes).

### 3.1 Frozen overlay (M2)

```
Hotkey ─► WindowList (CGWindowList, front→back, Cocoa points)   ─┐
       └► ScreenCaptureService.snapshotDisplays (all displays,   │
          captures started together, then awaited)               ├─► OverlayController
                                                                 ┘     one OverlayPanel per display
OverlayResult ─► .area(rect)    → RegionCompositor crops/stitches the frozen images
              ├► .window(info)  → live SCContentFilter(desktopIndependentWindow:) + WindowBackgroundComposer
              └► .cancelled     → nothing
```

- **Panels**: borderless `NSPanel`s, `.nonactivatingPanel`, level `.screenSaver`, collection
  behaviour `.canJoinAllSpaces + .fullScreenAuxiliary + .stationary`. They become key (to get
  Esc/Space/arrows) **without activating Snippy**, so the captured app keeps its active title bar
  and fullscreen Spaces don't switch. Mouse-move tracking uses `.activeAlways` areas.
- **One model, many views**: selection, pointer and mode live in `OverlayController` in global
  Cocoa points; each panel's canvas draws only what falls on its display. The frozen image is a
  `CALayer`'s contents (GPU-composited); dimming, selection, lens and hint bar are drawn above it.
- **Precision and nudging** move a logical pointer and warp the system cursor onto it
  (`CGWarpMouseCursorPosition` + `CGAssociateMouseAndMouseCursorPosition`), so the visible cursor
  is always where the selection corner goes.
- **Mixed scales**: `DisplayLayout` splits a region into per-display pieces; the output uses the
  largest scale touched and enlarges 1× pieces with nearest-neighbour sampling. Pure and tested.
- **Window snapping/picking** uses the window list read before the overlay appears, so it matches
  the frozen picture.

### 3.2 Scrolling capture (M4)

```
Hotkey ─► frozen overlay (area or window) ─► ScrollCaptureSession(region on one display)
            ├─ ScrollCaptureHUD: accent frame just outside the region (click-through) + controls
            ├─ RegionFrameSource: SCScreenshotManager with sourceRect, Snippy's app excluded, no cursor
            ├─ automatic (Accessibility): pointer parked mid-region (other spots are tried if nothing
            │     scrolls there), small CGEvent pixel scrolls every ~8 ms while frames are captured
            │     and stitched; AutoScrollPacer (SnippyCore, pure) sets speed, distance and the end
            └─ manual: capture up to 40×/s while the user scrolls; ManualScrollEndDetector ends it
                  │
                  ▼
        ScrollStitcher (SnippyCore, pure): RowSignature (mean brightness of ≤64 vertical strips
        per pixel row, scroll-bar columns ignored, ±4 levels tolerance) → ScrollOffsetFinder (only
        strips that changed in place count; the shift explaining most of their edges wins, if it
        explains ≥55 %; expected distance breaks ties; upward shifts are `reversed`) → the frame
        replaces the image from a seam in the middle of the matching rows down, so the header comes
        from the first frame and the footer from the last
```

- **One display.** The region is clipped to the display holding most of it.
- **Snippy never activates.** Return / Esc / keypad Enter are grabbed with temporary Carbon
  hotkeys for the session (`HotkeyCenter.registerTemporary`), so the captured app stays frontmost.
- **Pacing:** scrolling runs at most 35 % of the region's height ahead of the last frame that showed
  progress, so frames always overlap and nothing has to be undone: it never scrolls back up to
  recover. The same limit stops it at the end of the content.
- **Ending automatically:** no progress for 3 × 0.4 s despite small nudges (end of content), or the
  maximum length (`ScrollCaptureLimit`). Frames where ≥60 % of the edges are still in place, and no
  shift has strong evidence, are `disturbed` (a video or animation), which counts as no progress.
- **Inverted scrolling:** the direction flips once if the first scroll moves content up. If nothing
  moves at any spot, a 24 pt probe the other way is tried, and put back if the content was simply at
  its end.
- **Ending by hand:** scroll events over the region (global `NSEvent` monitor, no permission needed)
  tell the end from a pause: it's the end if the user keeps scrolling down, or the content bounces
  back, and it then rests for 1.2 s. Overscrolled empty space is trimmed.
- **Static strips:** a non-scrolling sidebar or window edge *beside* the scrolling content is
  ignored when lining frames up, but it is kept in the image, so it repeats down the result.

---

## 4. Permissions

`PermissionsService` is the single source of truth:

| Permission | Check | Request | Needed for |
|---|---|---|---|
| Screen Recording | `CGPreflightScreenCaptureAccess()`, then a live `SCShareableContent` probe | `CGRequestScreenCaptureAccess()` then deep link to System Settings | Every capture |
| Accessibility (optional) | `AXIsProcessTrusted()` | `AXIsProcessTrustedWithOptions(prompt: true)` | Automatic scrolling in scrolling capture (posting scroll events); without it the user scrolls |

- `CGPreflightScreenCaptureAccess()` caches its answer for the life of the process, so on its own it
  keeps reporting "not granted" after the user allows access. Once macOS has shown its prompt,
  `refresh()` also asks ScreenCaptureKit (`SCShareableContent`), which reflects a grant made while
  Snippy runs; a success counts as granted for the session (captures use ScreenCaptureKit too). A
  capture that fails with a TCC error clears it again.
- From launch, `startWatching()` re-checks every 2 s, and whenever Snippy becomes active, until
  Screen Recording (and Accessibility, once requested) is allowed, then stops. Permission panels
  also poll once per second while visible. When the grant arrives, the onboarding window is brought
  back to the front, or a toast confirms it.
- If macOS still won't apply the grant until relaunch, the panel offers **Relaunch Snippy** (after
  the user has been asked), which starts a new instance once this one has quit.
- **Location check:** if the app runs from outside `/Applications` or `~/Applications` (e.g. a DMG,
  Downloads or DerivedData), onboarding warns that permissions and login items may attach to the
  wrong copy — the most common cause of permissions that seem to reset.

---

## 5. Global hotkeys

- `HotkeyCenter` wraps Carbon `RegisterEventHotKey`. It needs **no permission**, swallows the key
  combination, and works while Snippy is in the background. One `EventHandlerRef` on the
  application event target dispatches `kEventHotKeyPressed` to the registered action.
- Shortcuts are stored per action as `KeyCombo` (`keyCode` + Carbon modifier mask) in
  `UserDefaults`. `KeyCombo` lives in `SnippyCore` with its display formatting (⌃⌥⇧⌘ order) and is
  unit-tested; the current keyboard layout's key labels come from `UCKeyTranslate` in the app.
- Registration failures (combo taken by another app → `eventHotKeyExistsErr`) are surfaced in the
  Shortcuts tab next to the offending recorder.
- While a recorder is active, all hotkeys are temporarily unregistered so the user can re-record an
  existing combo.
- **Decision: no third-party hotkey library.** `KeyboardShortcuts` (MIT) is excellent, but the
  Carbon surface we need is ~150 lines, and avoiding the dependency keeps the attack
  surface small.

---

## 6. Output

- **Clipboard:** `ClipboardService` writes PNG **and** TIFF representations (PNG for modern apps and
  clipboard managers, TIFF for legacy apps). Text (OCR, colours) is written as plain strings.
- **Encoding:** `SnippyCore.ImageEncoder` uses ImageIO (`CGImageDestination`) for PNG, JPEG and HEIC
  with DPI metadata and an optional 1× downscale (`ImageScaler`, Core Graphics high-quality
  interpolation). Encoding happens off the main actor.
- **Saving:** `SaveService` resolves the folder (default `~/Pictures/Snippy`, created on demand),
  renders the filename from the template (`FilenameTemplate`, tokens such as `%Y %m %d %H %M %S %t
  %n`), avoids overwriting by appending ` 2`, ` 3`, …, and reports errors with actionable messages.
  Filename templates are a free, built-in feature.

---

## 7. Preferences

- Keys and defaults are declared once in `SnippyCore.PreferenceKey` / `PreferenceDefaults` and
  registered with `UserDefaults.register(defaults:)` at launch.
- SwiftUI settings views bind with `@AppStorage` using those keys; services read the same keys
  through the typed `Preferences` accessor. This keeps one storage location and no sync code.
- Secrets (future S3 credentials) go to the **Keychain**, never `UserDefaults`.

---

## 8. Concurrency model

- App target: Swift 6 language mode with **MainActor default isolation**. UI, services and
  coordinators run on the main actor.
- Heavy work (encoding, scaling, future OCR and stitching) runs in `nonisolated` functions /
  detached tasks on `Sendable` values (`CGImage` is immutable and sendable).
- ScreenCaptureKit's async APIs are awaited from the main actor; they suspend without blocking.

---

## 9. Testing strategy

| Layer | How |
|---|---|
| `SnippyCore` | XCTest via `swift test` in `Packages/SnippyKit`: geometry, KeyCombo formatting, filename templates, timecodes, encoders (round-trip decode, DPI metadata), scaling, preferences defaults |
| Future model/render/stitch packages | Same, with image fixtures (golden images with tolerance) |
| UI snapshots | Debug builds accept `--render-snapshots <dir>` (`App/SnapshotRenderer.swift`) and render Settings/onboarding offscreen in light and dark — no permissions needed, so it works in CI and automation |
| App integration | `xcodebuild build`; manual and scripted workflow checks recorded in ROADMAP.md (permission flows, multi-display, Retina) |
| UI tests | XCUITest target for Settings and editor flows once the editor exists (M3+). The capture overlay needs Screen Recording, so it is tested manually per release checklist |

---

## 10. Key decisions (ADR log)

| # | Decision | Why | Reversibility |
|---|---|---|---|
| D1 | **Minimum macOS 14 Sonoma** | `SCScreenshotManager` (14.0) for one-shot capture; avoids deprecated/removed `CGWindowListCreateImage`; Observation, modern SwiftUI | Medium — raising later is easy, lowering is hard |
| D2 | **Not sandboxed; Hardened Runtime on** | GitHub distribution doesn't need the sandbox; avoids security-scoped bookmark friction for the save folder and future integrations. GPL-3.0 is widely considered incompatible with Mac App Store terms anyway. Code avoids private APIs so sandboxing remains possible | Medium |
| D3 | **AppKit lifecycle + SwiftUI views** | Precise control over panels, levels, Spaces and activation policy; SwiftUI for Settings and panels | Low cost to keep |
| D4 | **Sparkle is the only third-party dependency** | Small attack surface. Hotkeys via Carbon; launch-at-login via `SMAppService`. Safe self-updating is the one thing not worth writing ourselves; Sparkle is MIT-licensed, fetched with SwiftPM and pinned in `Package.resolved` | Easy |
| D5 | **Local Swift package for testable logic** | `swift test` runs fast without the app host; enforces the UI/logic boundary | Easy |
| D6 | **Bundle identifier `xyz.elipseday.snippy`, product name `Snippy`** | Screen Recording grants are tied to the identifier + signature, so it is fixed before the first release | Hard after release |
| D7 | **Signing configured via optional `Config/Local.xcconfig`** (git-ignored) | Contributors build ad-hoc signed with no Apple account; maintainers sign with their Developer ID locally/CI. Ad-hoc builds lose Screen Recording permission on every rebuild — documented in README | Easy |
| D8 | **Frozen-screen overlay as the only area selector (M2)** | One good selector that handles Spaces and fullscreen apps, instead of separate advanced and legacy selectors | Medium |
| D9 | **No hosted cloud** | Uploads (M5+) will be S3-compatible only; no Snippy servers, accounts or telemetry | — |
| D10 | **Overlay panels never activate Snippy** | Keeps the target app's appearance (active title bar, open menus) in the frozen image and avoids Space switches over fullscreen apps. Cost: cursor can't be hidden, so precision mode warps the real cursor instead of drawing a custom one; the overlay's crosshair cursor (`OverlayCursor`) only shows because Snippy opts into the `SetsCursorInBackground` window-server property | Easy |
| D11 | **Delayed capture chooses the area/window first, then counts down and captures it live** | You pick exactly what to keep up front, then have the countdown to open menus/hover states inside it | Easy |
| D12 | **Updates come from GitHub Releases through a signed appcast** | `System/UpdateService` reads `releases/latest/download/appcast.xml`, so there is no server to run. The feed and the zip are signed with an EdDSA key (private half in the maintainer's Keychain, public half in `Config/Info.plist`), which is what proves an update is genuine while builds are ad-hoc signed. Losing that key strands installed copies. Silent installs are off because an ad-hoc update can reset Screen Recording permission. Ad-hoc signing also needs the `disable-library-validation` entitlement to load Sparkle under the Hardened Runtime; drop it with a Developer ID | Hard after release |

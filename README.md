# Snippy

**Snippy** is a free, open-source screenshot and annotation app for macOS, built natively in Swift
with SwiftUI and AppKit. It aims to be an everyday replacement for [Shottr](https://shottr.cc/) —
the same fast, keyboard-first *capture → tweak → copy* workflow — with its own design, no paid
tiers, no nag screens and no telemetry.

> **Status: early development (Milestone 2 — Capture experience).** Snippy can capture an area
> on a frozen screen, a window, or the full screen, and copy, save or view the result. Scrolling
> capture, the annotation editor, OCR and the rest of the feature set are being built milestone by
> milestone. See [ROADMAP.md](ROADMAP.md)
> for exactly what works today and what's next.

Snippy is not affiliated with Shottr or Electric Endeavors LLC.

## What works now

- **Area capture on a frozen screen** (default **⇧⌘2**): every display freezes at once; drag a
  selection with a live size readout. ⇧ square · L magnifier · hold Z for 10× · arrows/WASD nudge
  one pixel · hold ⌘ for a slow, precise pointer · Esc cancels. A hint bar shows the keys. Works
  across Spaces, over fullscreen apps and on mixed Retina/non-Retina monitors.
- **Window capture** — Space in the overlay, or **Active window** (⌥⇧⌘3) / **Any window** (⌥⇧⌘4).
  Covered windows are captured whole, on Wallpaper, Transparent (with shadow), a Solid colour, or
  trimmed.
- **Repeat last area** (⌥⇧⌘2), **Delayed capture** (⌥⇧⌘5; 3/5/10 s countdown), pointer
  Always/Never/Automatic.
- **Scrolling capture** (**⌥⇧⌘6**): select an area or window and get the whole scrolled content
  as one tall image. Snippy scrolls for you if Accessibility is allowed; otherwise you scroll and
  it follows. Sticky headers and footers appear once. Return or Esc finishes.
- **Copy text or QR code** (**⌥⇧⌘O**, or *Copy Text or QR Code…* in the menu bar): select an area
  and the QR code's link — or the text in it — goes straight to the clipboard. On-device (Vision).
- **Fullscreen capture** of the display under the pointer, or all displays combined (**⇧⌘1**).
- **After-capture thumbnail** for area captures: copy, save, open, close or drag it into any app.
- **After-capture actions** — any combination of: open in a viewer window, copy to the clipboard
  (PNG + TIFF), save to a folder.
- **Drag and drop**: drag a capture straight from the viewer window (the image or the toolbar
  handle) or the thumbnail into Finder, Mail, Slack, a browser… — no copy or save needed.
- **Viewer window** with zoom (pinch, ⌘+ / ⌘− / ⌘0 / ⌘1), crisp pixels when zoomed in,
  Copy (⌘C), Save (⌘S) and Save As (⇧⌘S).
- **Saving**: PNG, JPEG (with quality) or HEIC; optional Retina → 1× downscale; correct DPI metadata;
  free **filename templates** (`%Y %m %d %H %M %S %t %n …`); never overwrites existing files.
- **Configurable global shortcuts** (no extra permission needed).
- **Permissions onboarding** with live status, a relaunch helper and a warning when Snippy runs from
  outside the Applications folder.
- **Launch at login**, optional Dock icon, confirmation toasts.

## Requirements

- macOS 14 Sonoma or later (Apple silicon or Intel).
- Xcode 16 or later to build (developed with Xcode 26).

## Installing

Signed, notarised builds will be published on GitHub Releases once the app reaches its first
release (Milestone 6). Until then, build from source.

## Building from source

```bash
git clone <this repository>
cd snippy-app
```

Open `Snippy.xcodeproj` in Xcode and run the **Snippy** scheme, or build from the command line:

```bash
xcodebuild -project Snippy.xcodeproj -scheme Snippy -configuration Debug -derivedDataPath build/DerivedData build
```

```bash
open build/DerivedData/Build/Products/Debug/Snippy.app
```

### Signing (important for permissions)

By default the project builds **ad-hoc signed**, so anyone can build without an Apple account.
macOS ties Screen Recording permission to an app's code signature, and an ad-hoc signature changes
on every build — so you'd have to re-grant permission after each rebuild. To avoid that, sign with
your own identity:

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

Then edit `Config/Local.xcconfig` with your identity and team ID (the `OU` of your certificate).
This file is git-ignored.

### Running the tests

The app's logic (coordinate maths, shortcuts, filename templates, image encoding, preferences) lives
in the `SnippyKit` Swift package and is covered by unit tests:

```bash
swift test --package-path Packages/SnippyKit
```

Debug builds can also render the Settings and onboarding screens to PNGs (light and dark) without
any permissions, which is useful for reviewing UI changes:

```bash
build/DerivedData/Build/Products/Debug/Snippy.app/Contents/MacOS/Snippy --render-snapshots /tmp/snippy-snapshots
```

## Permissions

| Permission | Why | When |
|---|---|---|
| **Screen Recording** | To capture the screen. Screenshots never leave your Mac. | First capture |
| Accessibility | To scroll other apps during *scrolling capture* (not built yet). | Only when that feature ships |

Snippy notices when you switch it on in **System Settings → Privacy & Security → Screen & System
Audio Recording**, usually without a relaunch. If it still says permission is missing, use
**Relaunch Snippy** in the onboarding window — some macOS versions apply the grant only to a newly
started app. If it keeps happening, make
sure you're running the copy in `/Applications` and remove stale Snippy entries from that list.

### Using ⇧⌘3 / ⇧⌘4 / ⇧⌘5

macOS reserves these for its own Screenshot app. To give one to Snippy, turn it off in **System
Settings → Keyboard → Keyboard Shortcuts → Screenshots**, then record it in **Snippy → Settings →
Shortcuts**.

## Project layout

```
Snippy/                 App target (AppKit lifecycle, SwiftUI views) — see ARCHITECTURE.md
Packages/SnippyKit/     SnippyCore (pure, tested logic) and SnippyDesign (design system)
Config/                 Build settings and optional local signing config
scripts/                Asset generation
research/               Product research (local only; git-ignored)
```

Key documents: [ARCHITECTURE.md](ARCHITECTURE.md) · [DESIGN.md](DESIGN.md) ·
[ROADMAP.md](ROADMAP.md) · [CHANGELOG.md](CHANGELOG.md)

## Contributing

Contributions are welcome. Before opening a pull request:

1. Read [ARCHITECTURE.md](ARCHITECTURE.md) and [DESIGN.md](DESIGN.md); keep logic in `SnippyCore`
   with tests, and UI consistent with the design tokens.
2. Run `swift test --package-path Packages/SnippyKit` and build the app with no warnings.
3. Only mark features done in ROADMAP.md when they actually work, and note how you verified them.
4. Don't add dependencies without discussion, and never add telemetry.
5. Snippy is a clean-room project: don't copy Shottr's code, icons, artwork, wording or assets.

## Licence

Snippy is free software, licensed under the **GNU General Public License v3.0** — see
[LICENSE](LICENSE).

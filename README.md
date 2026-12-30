<div align="center">

<img src="docs/images/app-icon.png" width="128" height="128" alt="Snippy app icon">

# Snippy

**A fast, keyboard-first screenshot tool for macOS. Free, open source and private.**

Capture an area, a window, a whole screen or a long scrolling page, then copy it, save it or drag it
straight into another app. Snippy is built natively in Swift with AppKit and SwiftUI. It has no
accounts, no paid tiers and no telemetry.

[![CI](https://github.com/theopenlauncher/snippy-app/actions/workflows/ci.yml/badge.svg)](https://github.com/theopenlauncher/snippy-app/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/theopenlauncher/snippy-app?include_prereleases&sort=semver)](https://github.com/theopenlauncher/snippy-app/releases)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
![Swift 6](https://img.shields.io/badge/Swift-6-orange)
[![License: GPL v3](https://img.shields.io/badge/license-GPLv3-green)](LICENSE)

</div>

> [!NOTE]
> Snippy is in **early development** (v0.2.x). Capture, scrolling capture and text/QR recognition
> work today; the annotation editor, history and pinning are next. See [ROADMAP.md](ROADMAP.md) for
> exactly what is done and what is planned.

## Contents

- [Features](#features)
- [Screenshots](#screenshots)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Installation](#installation)
- [Permissions and privacy](#permissions-and-privacy)
- [Building from source](#building-from-source)
- [Project layout](#project-layout)
- [Contributing](#contributing)
- [License](#license)

## Features

### Capture

- **Area capture on a frozen screen.** Every display freezes at the moment you press the shortcut,
  so menus, hover states and tooltips stay put while you select. A live readout shows the size in
  pixels as you drag.
- **Precision tools.** Hold <kbd>⇧</kbd> for a square, press <kbd>L</kbd> for a magnifier, hold
  <kbd>Z</kbd> to zoom 10×, nudge one pixel at a time with the arrow keys or <kbd>W</kbd><kbd>A</kbd><kbd>S</kbd><kbd>D</kbd>,
  and hold <kbd>⌘</kbd> to slow the pointer down. Selections snap to window edges. A hint bar at the
  bottom of the screen lists the keys, and you can turn it off.
- **Window capture.** Press <kbd>Space</kbd> during a selection to pick a window, or use the
  *active window* and *any window* shortcuts. Windows are captured whole even when other windows
  cover them. Choose a background: your wallpaper, transparent (with the shadow), a solid colour,
  or trimmed with no shadow.
- **Scrolling capture.** Select an area or a window and Snippy scrolls it and stitches the result
  into one tall image. If you allow Accessibility, Snippy scrolls for you; otherwise you
  scroll and it follows along. Either way it finishes by itself at the end. Sticky headers and
  footers appear only once.
- **Fullscreen capture** of the display under the pointer, or of all displays stitched into one
  image.
- **Repeat last area**, which remembers the area across relaunches, and **delayed capture** with a
  3, 5 or 10 second countdown. You choose the area first, then the countdown runs and Snippy
  captures that area live, so you can open a menu in the meantime.
- **Include the pointer** always, never, or only in delayed captures.
- Works across Spaces, over fullscreen apps and on setups that mix Retina and standard displays.

### Copy text or a QR code

Select any part of the screen and Snippy copies the **text** in it, or the **contents of a QR
code**, instead of an image. A single web link from a QR code can be opened straight from the
confirmation message, and multi-line text can be joined into one line. Recognition runs on your Mac
using Apple's Vision framework. Nothing is uploaded.

### After a capture

- Any combination of **open in a viewer window**, **copy to the clipboard** and **save to a folder**,
  or a small **thumbnail** in the corner with Copy, Save and Open buttons.
- **Drag and drop** a screenshot from the viewer or the thumbnail into Finder, Mail, Slack, a
  browser or any other app. You don't need to copy or save it first.
- The **viewer window** zooms with pinch or <kbd>⌘</kbd><kbd>+</kbd> / <kbd>⌘</kbd><kbd>−</kbd> /
  <kbd>⌘</kbd><kbd>0</kbd> / <kbd>⌘</kbd><kbd>1</kbd>, keeps pixels crisp when zoomed in, and offers
  Copy (<kbd>⌘</kbd><kbd>C</kbd>), Save (<kbd>⌘</kbd><kbd>S</kbd>) and Save As
  (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>S</kbd>).

### Saving

- **PNG, JPEG** (with a quality setting) or **HEIC**, with correct DPI metadata.
- Optional **Retina → 1× downscaling** when saving. Copying always keeps full resolution.
- **Filename templates** such as `Snippy %Y-%m-%d at %H.%M.%S`, with date, time and counter tokens.
  Snippy never overwrites an existing file; it adds ` 2`, ` 3` and so on instead.

### Everyday comfort

- Lives in the **menu bar**, with an optional Dock icon.
- **Global shortcuts** for every action, all of which you can change. They need no extra permission.
- **Open at login**, short confirmation messages, and a guided permissions setup that notices when
  you grant access without needing a relaunch.
- Opening Snippy again within an hour of your last screenshot brings that screenshot back.

## Screenshots

These images are rendered by Snippy itself from its real interface code, and follow your GitHub
light or dark theme.

<table>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-shortcuts-dark.png">
        <img src="docs/images/settings-shortcuts-light.png" alt="Shortcuts settings listing a global shortcut for every capture mode">
      </picture>
      <p align="center"><sub><b>Shortcuts.</b> Every capture mode has a global shortcut you can change.</sub></p>
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-capture-dark.png">
        <img src="docs/images/settings-capture-light.png" alt="Capture settings: after-capture actions, area selection aids and window backgrounds">
      </picture>
      <p align="center"><sub><b>Capture.</b> Choose what happens after a capture and how selection behaves.</sub></p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-output-dark.png">
        <img src="docs/images/settings-output-light.png" alt="Output settings: screenshots folder, image format and filename template">
      </picture>
      <p align="center"><sub><b>Output.</b> Folder, format and a filename template with a live example.</sub></p>
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/scroll-capture-controls-dark.png">
        <img src="docs/images/scroll-capture-controls-light.png" alt="Scrolling capture controls showing the stitched image size">
      </picture>
      <p align="center"><sub><b>Scrolling capture.</b> The image grows as you scroll and finishes at the end of the page.</sub></p>
      <br>
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-general-dark.png">
        <img src="docs/images/settings-general-light.png" alt="General settings: open at login, Dock icon and confirmation messages">
      </picture>
      <p align="center"><sub><b>General.</b> Login item, Dock icon and confirmation messages.</sub></p>
    </td>
  </tr>
</table>

## Keyboard shortcuts

### Global shortcuts

| Action | Default shortcut |
|---|---|
| Capture fullscreen | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>1</kbd> |
| Capture area | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>2</kbd> |
| Repeat last area | <kbd>⌥</kbd><kbd>⇧</kbd><kbd>⌘</kbd><kbd>2</kbd> |
| Capture active window | <kbd>⌥</kbd><kbd>⇧</kbd><kbd>⌘</kbd><kbd>3</kbd> |
| Capture any window | <kbd>⌥</kbd><kbd>⇧</kbd><kbd>⌘</kbd><kbd>4</kbd> |
| Delayed capture | <kbd>⌥</kbd><kbd>⇧</kbd><kbd>⌘</kbd><kbd>5</kbd> |
| Scrolling capture | <kbd>⌥</kbd><kbd>⇧</kbd><kbd>⌘</kbd><kbd>6</kbd> |
| Copy text or QR code | <kbd>⌥</kbd><kbd>⇧</kbd><kbd>⌘</kbd><kbd>O</kbd> |

Change any of them in **Snippy → Settings → Shortcuts**. Every action is also available from the
menu-bar menu.

### While selecting an area

| Key | What it does |
|---|---|
| <kbd>Space</kbd> | Switch to picking a window |
| <kbd>⇧</kbd> (hold) | Keep the selection square |
| <kbd>L</kbd> | Show or hide the magnifier |
| <kbd>Z</kbd> (hold) | Zoom in 10× |
| Arrows / <kbd>W</kbd><kbd>A</kbd><kbd>S</kbd><kbd>D</kbd> | Nudge by one pixel (add <kbd>⇧</kbd> for 10) |
| <kbd>⌘</kbd> (hold) | Move the pointer slowly and turn off snapping |
| <kbd>Esc</kbd> or right-click | Cancel |

### Using ⇧⌘3, ⇧⌘4 or ⇧⌘5

macOS reserves these for its own Screenshot app. To give one to Snippy, turn it off in **System
Settings → Keyboard → Keyboard Shortcuts → Screenshots**, then record it in **Snippy → Settings →
Shortcuts**.

## Installation

### Requirements

- macOS 14 Sonoma or later, on Apple silicon or Intel.

### Download

Builds are published on the [Releases page](https://github.com/theopenlauncher/snippy-app/releases).
Signed and notarised builds are planned for the 1.0 release; until then, the most reliable way to
run Snippy is to [build it from source](#building-from-source).

After installing, move **Snippy.app** to your **Applications** folder and open it from there.
macOS ties permissions and login items to the copy of the app you run, so running it from
Downloads or a disk image causes permissions to reset.

### Updates

From version 0.3.2, **Check for Updates…** in the menu-bar menu installs new versions from the
Releases page. Snippy asks before it starts checking automatically; change that in **Settings →
General → Updates**. Until builds are signed with a Developer ID, macOS may ask you to allow Screen
Recording again after an update.

## Permissions and privacy

| Permission | Why Snippy needs it | Required? |
|---|---|---|
| **Screen Recording** | To capture what is on your screen. | Yes, asked on first capture |
| **Accessibility** | To scroll other apps for you during scrolling capture. Without it, you scroll and Snippy follows. | Optional |

When you allow a permission in **System Settings → Privacy & Security**, Snippy notices within a
moment, usually without a relaunch. If it still reports the permission as missing, use **Relaunch
Snippy** in the setup window; some macOS versions apply the change only to a newly started app. If
the problem persists, make sure you are running the copy in `/Applications` and remove any old
Snippy entries from the list in System Settings.

**Privacy.** Snippy works entirely on your Mac. It has no accounts, sends no analytics and never
uploads screenshots. Text and QR recognition run on-device. Its only network requests are update
checks and downloads from GitHub, made when you ask for them or after you allow automatic checks.

## Building from source

You need **Xcode 16 or later** (Snippy is developed with Xcode 26).

```bash
git clone https://github.com/theopenlauncher/snippy-app.git
cd snippy-app
```

Open `Snippy.xcodeproj` in Xcode and run the **Snippy** scheme, or build from the command line:

```bash
xcodebuild -project Snippy.xcodeproj -scheme Snippy -configuration Debug -derivedDataPath build/DerivedData build
```

```bash
open build/DerivedData/Build/Products/Debug/Snippy.app
```

### Code signing

The project builds **ad-hoc signed** by default, so anyone can build it without an Apple account.
macOS ties Screen Recording permission to an app's code signature, and an ad-hoc signature changes
with every build, so you would have to grant permission again after each rebuild. To avoid that,
sign with your own identity:

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

Then set your signing identity and team ID (the `OU` field of your certificate) in
`Config/Local.xcconfig`. The file is ignored by git.

### Running the tests

Snippy's core logic (coordinate maths across displays, selection, scroll stitching, shortcuts,
filename templates, image encoding, text recognition and preferences) lives in the `SnippyKit`
Swift package and is covered by unit tests:

```bash
swift test --package-path Packages/SnippyKit
```

Debug builds can render the Settings screens to PNG files in light and dark appearance without any
permissions, which is useful for reviewing UI changes. The screenshots in this README were made
this way:

```bash
build/DerivedData/Build/Products/Debug/Snippy.app/Contents/MacOS/Snippy --render-snapshots /tmp/snippy-snapshots
```

### Releasing

Maintainers only: this needs Snippy's private update key in the login Keychain.

1. Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `Config/Snippy.xcconfig`. Sparkle
   compares the second one, so it must go up every time.
2. Write `docs/releases/v<version>.md`. It is also shown in the update window, so use plain Markdown.
3. Run the script, which builds, signs and checks everything but uploads nothing:

```bash
scripts/release.sh
```

4. Publish a GitHub release with the zip **and** `appcast.xml` attached. Installed copies read
   `releases/latest/download/appcast.xml`, so every latest release needs that file, and
   pre-releases are never offered.

## Project layout

```
Snippy/                 App target: AppKit lifecycle and SwiftUI views (see ARCHITECTURE.md)
  Capture/              ScreenCaptureKit capture, window list, countdown
  Overlay/              Frozen-screen selection overlay
  ScrollCapture/        Scrolling capture session and controls
  Viewer/, Thumbnail/   Viewer window and after-capture thumbnail
  Output/               Clipboard, saving and drag-out
  Settings/, Permissions/, Hotkeys/, MenuBar/
Packages/SnippyKit/     SnippyCore (pure, tested logic) and SnippyDesign (design system)
Config/                 Build settings and optional local signing config
docs/                   Test checklists, release notes and README images
scripts/                Release build and asset generation
```

Further reading: [ARCHITECTURE.md](ARCHITECTURE.md) · [DESIGN.md](DESIGN.md) ·
[ROADMAP.md](ROADMAP.md) · [CHANGELOG.md](CHANGELOG.md)

## Contributing

Contributions are welcome. Before opening a pull request:

1. Read [ARCHITECTURE.md](ARCHITECTURE.md) and [DESIGN.md](DESIGN.md). Keep logic in `SnippyCore`
   with tests, and keep the UI consistent with the design tokens.
2. Run `swift test --package-path Packages/SnippyKit` and make sure the app builds with no warnings.
3. Only mark a feature as done in [ROADMAP.md](ROADMAP.md) once it actually works, and note how you
   verified it.
4. Discuss new dependencies before adding them. Telemetry will not be accepted.
5. Contribute only original work: don't copy code, icons, artwork, wording or other assets from
   other screenshot apps.

## License

Snippy is free software, released under the **GNU General Public License v3.0**. See
[LICENSE](LICENSE) for the full text.

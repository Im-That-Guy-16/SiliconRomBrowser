<p align="center">
  <img src="https://im-that-guy-16.github.io/app-artwork/assets/SiliconRomBrowser/brand/banner.png" alt="Silicon ROM Browser" width="100%">
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/Platform-macOS-111827?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-F05138?style=for-the-badge&logo=swift&logoColor=white">
  <img alt="Metadata" src="https://img.shields.io/badge/Metadata-ScreenScraper%20%2B%20IGDB-9147FF?style=for-the-badge">
  <img alt="Input" src="https://img.shields.io/badge/Input-Controller%20Ready-22C55E?style=for-the-badge">
</p>

---

## Overview

A console-style game launcher for macOS. It began as a fork of
[SwitchLoader](https://github.com/Im-That-Guy-16/SwitchLoader), keeping only the library
view and metadata logic — everything Switch-specific is gone.

## Features

### Console view (default)

Styled after EmulationStation themes, with keyboard and game controller navigation.

- **Platform chooser** — a rail of platform logos. The selected platform shows big,
  with its game count, maker, years, media type, time played, last played game, a
  description and a shelf of box art. On the right, the console's photo and
  controller sit over its fanart.
- **Game screen** — a dot per game down the left edge and the selected game filling
  the rest: faded full-screen fanart, clear logo, facts, description, Play, and a
  looping video snap with box art in the corner.

### Classic view

A sidebar with a poster grid or showcase (View → Switch to Classic View, ⇧⌘L).

### Launching

| Kind | How it launches |
|---|---|
| **Emulated platforms** | ROMs through a terminal command, e.g. DuckStation for PS1 |
| **Mac games** | Scans folders for `.app` bundles that look like games, or link them one by one |
| **Command platforms** | Named games with no files, each launched by a command |
| **Per-game overrides** | A game's own command overrides the platform's |

### Metadata

Two sources, with the second filling in what the first misses:

| Source | Provides |
|---|---|
| **ScreenScraper** | Box art, 3D box, logo, fanart, screenshots, gameplay clip, manual |
| **IGDB** | Covers, artwork, screenshots and trailers, with strong PC, Mac and modern coverage |

Platform info adds console photo, logo, manufacturer, years and media type, plus a
Wikipedia summary.

### Offline drives

Games on an unplugged drive stay in the library, greyed out, until the drive returns.

## Requirements

| | |
|---|---|
| macOS | 13 or later |
| Xcode | 15 or later |

## Build and run

**Xcode** — open `GameBrowser.xcodeproj` and run the **GameBrowser** scheme (⌘R).
⌘U runs the tests. The project uses folder-synced groups, so new files are picked up
without editing the project. Signing is "Sign to Run Locally", and the app is not
sandboxed because it launches emulators and reads external drives.

**Terminal**

```sh
swift run GameBrowser              # quick run
./scripts/build-app.sh             # builds "build/Game Browser.app"
./scripts/build-app.sh --install   # …and copies it to /Applications
```

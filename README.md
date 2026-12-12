<p align="center">
  <img src="brand/readme-banner.svg" alt="SiliconRomBrowser banner" width="100%">
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/Platform-macOS%2014%2B-111827?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6-F05138?style=for-the-badge&logo=swift&logoColor=white">
  <img alt="UI" src="https://img.shields.io/badge/UI-SwiftUI-2563EB?style=for-the-badge">
</p>

# SiliconRomBrowser

A native SwiftUI game launcher and ROM browser for macOS. Point it at your ROM folders, Mac games and emulators,
and it builds a scraped, artwork-rich library. You can browse it with a mouse at your desk, or from the couch
with a controller in its full-screen console view.

The app bundle is called **Game Browser** (`com.itsyourguy.GameBrowser`).

## Screenshots

### Console view

A full-screen, controller-first interface. Pick a system from the rail and see its hardware, history and
recent games.

<p align="center">
  <img src="docs/screenshots/console-playstation.jpg" alt="Console view: PlayStation" width="100%">
</p>

<p align="center">
  <img src="docs/screenshots/console-nintendo64.jpg" alt="Console view: Nintendo 64" width="49%">
  <img src="docs/screenshots/console-nintendo-ds.jpg" alt="Console view: Nintendo DS" width="49%">
</p>

Open a system to scroll its games. The game's logo, synopsis and box art sit in front of a gameplay video snap.

<p align="center">
  <img src="docs/screenshots/console-game-list.jpg" alt="Console view: Nintendo 64 game list" width="100%">
</p>

### Library view

The desktop view: a sidebar of platforms, a hero panel for the selected game with credits, local files and
media, and a cover-flow strip along the bottom.

<p align="center">
  <img src="docs/screenshots/library-game-detail.jpg" alt="Library view: game detail" width="100%">
</p>

## Features

### Library
- **Three platform types**
  - **Emulated**: folders of ROMs/ISOs, each launched through a terminal command (usually an emulator).
  - **Mac Apps**: native `.app` bundles, with an optional filter that keeps only apps in a games category.
  - **Command games**: named entries with no file behind them, for example a multi-game app that picks the
    game from an environment variable.
- **Platform presets** for PlayStation 1/2, PSP, Switch, Wii U, Wii, GameCube, N64, SNES, NES, 3DS, DS, GBA,
  GBC, Game Boy, Mega Drive, Master System, Game Gear, Saturn, Dreamcast, Xbox, PC Engine, Atari 2600, arcade
  (MAME) and more. Each sets file extensions, a launch command and scraper system IDs, and every field stays
  editable.
- **Multi-disc games** are grouped under one title. Play launches disc 1, or the app writes an `.m3u` playlist of
  every disc for the emulator.
- **Offline-aware scanning**: games on unplugged drives stay in the library and are marked *Offline*.
- **Favourites, Recently Played, play time**, search, sorting, hiding files and linking files from outside a
  scanned folder.

### Metadata & artwork
- **ScreenScraper** (developer and member accounts) and **IGDB** (Twitch client ID/secret) as metadata
  providers. Matches from one fill the gaps left by the other.
- Small files are hashed for exact ScreenScraper matches. Large discs are matched by a cleaned file name.
- Downloads box art, logos, backdrops, screenshots, scanned manuals (opened as PDFs) and **gameplay video snaps**.
- **Fix Match** to pick the right game by hand. A full re-scrape or a media-only refresh can be run at any time.
- Per-platform facts (maker, years, media) come from ScreenScraper's system list and a Wikipedia summary,
  along with console artwork and logos.
- Preferred region order for artwork and titles.

### Launching
- Launch commands with placeholders:

  | Token | Meaning |
  | --- | --- |
  | `{file}` | Full path to the game file (or the generated `.m3u`) |
  | `{dir}` | Folder containing the file |
  | `{name}` | File name without extension |
  | `{filename}` | File name with extension |
  | `{ext}` | File extension |
  | `{title}` | Game title |
  | `{value}` | Command games: the game's value, e.g. `gold` |

- A per-game command override on command platforms.
- **Full-screen switching**: the app knows the command-line switches for RetroArch, DuckStation, PCSX2, PPSSPP,
  Dolphin, Cemu, melonDS, Flycast and Mupen64Plus, and writes them into the command for you.

### Console / big-screen mode
- Controller and keyboard navigation (`Tab` menu, `⏎` select, `R` random, letter jump, favourite, details).
- A **big-screen launch panel** can run a platform's games inside a bezel, using a PNG bezel matched by name or
  a drawn neon frame with a glow colour for each platform.
- **Hold to quit**: holding Create + Options (View + Menu on Xbox pads) or the home button closes the running
  game, whichever app is in front. A small progress pill shows on screen while you hold.
- **Controller automation**: an optional login agent opens Game Browser when a controller connects, and Game
  Browser can disconnect Bluetooth controllers on quit (a DualSense then turns itself off).
- A built-in controller test screen.

## Requirements

- macOS 14 Sonoma or later
- Xcode 16 / Swift 6 toolchain
- The emulators you want to launch, installed separately
- Optional: a [ScreenScraper](https://www.screenscraper.fr) account and/or an
  [IGDB](https://api-docs.igdb.com) (Twitch) developer app for metadata

## Build & run

```bash
# Debug build
swift build

# Release .app bundle in ./build ("Game Browser.app")
scripts/build-app.sh

# ...and copy it to /Applications
scripts/build-app.sh --install

# Tests
swift test
```

`scripts/setup-signing.sh` creates a local code-signing identity. With it, macOS keeps Accessibility and
Bluetooth permissions across rebuilds, which controller automation needs. Without it, the build script signs
ad hoc.

You can also open `GameBrowser.xcodeproj` in Xcode.

## Getting started

1. Open **Settings** and add your ScreenScraper and/or IGDB credentials.
2. Choose **Add Platform**, pick a preset (or *Custom*), add one or more ROM folders, and check the launch
   command points at your emulator.
3. Let the scraper fill in metadata, then press Play, or switch to the console view and pick up a controller.

## Project layout

| Path | What's there |
| --- | --- |
| `Sources/GameBrowser/App` | App entry point, window and command setup |
| `Sources/GameBrowser/Models` | Platforms, presets, library items, settings |
| `Sources/GameBrowser/Services` | Scanner, launcher, ScreenScraper/IGDB clients, metadata scraper, bezels, controller automation |
| `Sources/GameBrowser/Stores` | `LibraryStore`, the app's single source of truth |
| `Sources/GameBrowser/Views` | Library, console (big-screen) and game-stage UI, settings and sheets |
| `Tests/GameBrowserTests` | Unit tests with recorded API fixtures |
| `scripts/` | App bundle build, signing setup, icon generation |
| `brand/`, `Resources/` | App icon, banner and Info.plist |

## Notes

- Game Browser doesn't include any ROMs, BIOS files or emulators. Use it only with games you own.
- Scraped metadata and media come from ScreenScraper and IGDB and are subject to their terms.
- Credentials are stored locally and are stripped from saved media URLs.

<p align="center">
  <img src="Assets/AppIcon-1024.png" width="128" alt="Sumbul app icon">
</p>

<h1 align="center">Sumbul</h1>

<p align="center">
  A dynamic notch dashboard for macOS — music, calendar, notes, clipboard, timers and system stats,<br>
  tucked behind your MacBook's notch and one hover away.
</p>

<p align="center">
  <a href="https://github.com/sayevvv/sumbul_notch/releases/latest/download/Sumbul.dmg"><b>⬇️ Download Sumbul for macOS</b></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/sayevvv/sumbul_notch/releases">All releases</a>
</p>

<p align="center">
  <img src="docs/screenshot-home.png" width="660" alt="Sumbul's Home tab expanded from the notch: companion, now playing, calendar, timer and note cards">
</p>

---

## Contents

- [Download & install](#download--install)
- [Features](#features)
- [How to use](#how-to-use)
- [Permissions](#permissions)
- [Privacy](#privacy)
- [Build from source](#build-from-source)
- [Releasing](#releasing)
- [Project structure](#project-structure)
- [Uninstall](#uninstall)
- [Credits](#credits)

## Download & install

**Requirements:** macOS 26 (Tahoe) or later on an Apple Silicon Mac (M1 or newer). A MacBook with a notch gives the best experience; on other displays Sumbul shows a floating pill at the top of the screen instead.

1. [Download **Sumbul.dmg**](https://github.com/sayevvv/sumbul_notch/releases/latest/download/Sumbul.dmg) from the latest release.
2. Open the DMG and drag **Sumbul** into **Applications**.
3. Launch Sumbul from Applications. It lives in the menu bar and the notch — there is no Dock icon.
4. Move your cursor onto the notch to open it.

> **"Sumbul can't be opened because Apple cannot check it"?**
> Releases are meant to be signed and notarized by Apple. If you got a build that is not, right-click Sumbul in Applications → **Open** → **Open**, or go to **System Settings → Privacy & Security** and click **Open Anyway**. You only need to do this once.

## Features

Every tab can be turned off in Settings; a disabled tab stops its timers and releases its memory.

| Tab | What it does |
|---|---|
| **Home** | At-a-glance cards: now playing, today's date, the running timer and your latest note, plus a pixel-art companion that watches your cursor. Click **Follow** and it walks along with your pointer (and types along with you, if Accessibility is allowed). |
| **Music** | Controls **Spotify** and **Apple Music** — play/pause, next, previous, seek — with album art and **synced lyrics**. Nothing playing? Use the built-in ambient Focus Synth or open a local audio file. |
| **Calendar** | Month grid with your **macOS Calendar** events, plus quick local reminders you can add, tick off and delete. |
| **Notes** | Searchable notes with pins, color tags, one-click copy and delete with undo. **Drag a note out of the notch** to turn it into a floating sticky note; pin it to stay on top across Spaces, or dock it back. Positions are restored on the next launch. |
| **Clips** | Clipboard history (last 25 text items) sorted into URLs, code and text, with search, pinning and one-click re-copy. Passwords copied from password managers are never recorded. |
| **Timer** | Countdown with presets (1, 5, 15 and 25-minute Pomodoro) and fine adjustments, plus a millisecond stopwatch with laps. A running timer shows a live indicator beside the closed notch. |
| **Monitor** | Live CPU (per core, efficiency vs. performance), GPU, memory and swap, power draw, temperature, battery, network and disk. |
| **Settings** | Choose tabs, glass material, corner radius, notch or pill mode, hover zone size and online lyrics. |

## How to use

| Action | How |
|---|---|
| Open the notch | Hover over the notch (or the area just below it) |
| Close it | Move the cursor away |
| Keep it open | Click the pin icon in the notch, or **Pin / Unpin** in the menu bar icon |
| Switch tabs | Click a tab icon, or swipe left/right with two fingers on the trackpad |
| Open/close from the menu bar | Menu bar icon → **Toggle Notch** |
| Make a sticky note | Drag a note out of the Notes tab, or use **Pop Out** |
| Quit | Menu bar icon → **Quit Sumbul**, or the Quit button in Settings |

## Permissions

macOS asks for each permission the first time the feature that needs it is used. Everything else works without them.

| Permission | Used for | Without it |
|---|---|---|
| **Automation** (Spotify, Music) | Reading the current track and controlling playback | The Music tab falls back to the Focus Synth and local files |
| **Calendars** | Showing your calendar events | Only Sumbul's own reminders are shown |
| **Accessibility** *(optional)* | Letting the following companion react to typing in other apps | The companion still follows your cursor |

You can change these at any time in **System Settings → Privacy & Security**.

## Privacy

- Notes, clipboard history and settings stay on your Mac. Sumbul has no account, analytics or tracking.
- **Clipboard:** items that password managers mark as secret (`org.nspasteboard.ConcealedType`, `TransientType`, `AutoGeneratedType`, 1Password) are never recorded.
- **Online lyrics:** to find lyrics, the song title and artist are sent to [LRCLIB](https://lrclib.net), NetEase Cloud Music and LRC.cx. Turn this off in **Settings → Online Lyrics**.
- **Album art** for Spotify tracks is downloaded from Spotify's image servers.

## Build from source

Requires macOS 26 and Xcode 26 (Swift 6.2 toolchain).

```bash
git clone https://github.com/sayevvv/sumbul_notch.git
cd sumbul_notch
./build-app.sh
open Sumbul.app
```

`build-app.sh` builds a release binary with Swift Package Manager, wraps it into `Sumbul.app`, and signs it with hardened runtime and [`Sumbul.entitlements`](Sumbul.entitlements).

Ad-hoc signed builds lose the Accessibility permission on every rebuild. To keep it, create a self-signed **Code Signing** certificate named `Sumbul Dev` in Keychain Access (or point `SUMBUL_SIGN_IDENTITY` at another identity) and rebuild.

## Releasing

Public releases need a paid Apple Developer account so that Gatekeeper accepts the app.

```bash
# One-time: store notarization credentials in the keychain
xcrun notarytool store-credentials sumbul-notary --apple-id <apple-id> --team-id <TEAMID>

# Build, sign with Developer ID, package, notarize and staple
SUMBUL_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./notarize.sh
```

This produces `Sumbul.dmg`. Upload it to a new [GitHub release](https://github.com/sayevvv/sumbul_notch/releases/new) under exactly that name, so the download link at the top of this README keeps pointing to the newest version. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `build-app.sh` for each release.

## Project structure

```
Sources/MyNotch/
├── MyNotchApp.swift          App entry, menu bar item
├── Window/                   Notch panel, hover tracking, floating sticky notes
├── Services/                 Music, calendar, notes, clipboard, timer, system monitor, device/notch detection
├── Views/                    One view per tab, plus shared components (glass, cards, companion)
└── Resources/                Companion sprites, Pixelify Sans font
build-app.sh                  Build + bundle + sign
notarize.sh                   Developer ID release: DMG, notarization, stapling
```

Notes are stored as JSON in `~/Library/Application Support/Sumbul/notes.json` with atomic, debounced writes. A file that cannot be read is moved aside as `notes.corrupt-<time>.json` instead of being overwritten.

## Uninstall

1. Quit Sumbul from the menu bar icon.
2. Delete **Sumbul** from Applications.
3. Optionally remove its data:

```bash
rm -rf ~/Library/Application\ Support/Sumbul
```

```bash
defaults delete com.limraymond.sumbul
```

## Credits

- [Pixelify Sans](https://github.com/eifetx/Pixelify-Sans) by The Pixelify Sans Project Authors, under the [SIL Open Font License 1.1](Sources/MyNotch/Resources/Fonts/OFL.txt).
- Lyrics from [LRCLIB](https://lrclib.net), NetEase Cloud Music and LRC.cx.

<p align="center">
  <img src="Assets/AppIcon-1024.png" width="128" alt="Sumbul app icon">
</p>

<h1 align="center">Sumbul</h1>

<p align="center">
  A retro <strong>Ember Glass</strong> dynamic notch dashboard for macOS — music, file shelf, offline file converter,<br>
  calendar, sticky notes, rich clipboard, timers, system stats, AI coding agents, and a pixel-art cat companion,<br>
  tucked behind your MacBook's notch and one hover away.
</p>

<p align="center">
  <a href="https://github.com/sayevvv/sumbul/releases/latest/download/Sumbul.dmg"><b>⬇️ Download Sumbul for macOS</b></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/sayevvv/sumbul/releases">All releases</a>
</p>

<p align="center">
  <img src="docs/screenshot-home.png" width="660" alt="Sumbul's Home tab expanded from the notch: pixel companion, now playing, calendar, timer and note cards">
</p>

<p align="center">
  <img src="docs/slides/sumbul-slide-1.png" width="49%" alt="Sumbul feature overview — Slide 1: Home, Pixel Companion, Music, Calendar, Timer, Notes, Rich Clips">
  <img src="docs/slides/sumbul-slide-2.png" width="49%" alt="Sumbul feature overview — Slide 2: File Shelf, Offline Converter, System Monitor, AI Coding Agents, Settings & Privacy">
</p>

---

## Contents

- [Download & install](#download--install)
- [Features](#features)
- [Built-in Notch File Converter (100% Offline)](#built-in-notch-file-converter-100-offline)
- [Settings Island & Display Controls](#settings-island--display-controls)
- [How to use & shortcuts](#how-to-use--shortcuts)
- [AI agents](#ai-agents)
- [Permissions](#permissions)
- [Privacy & security](#privacy--security)
- [Build from source](#build-from-source)
- [Releasing](#releasing)
- [Project structure](#project-structure)
- [Uninstall](#uninstall)
- [Credits](#credits)

## Download & install

**Requirements:** macOS 26 (Tahoe) or later on an Apple Silicon Mac (M1 or newer). A MacBook with a physical notch gives the best experience; on external or non-notch displays Sumbul automatically adapts to a floating notch-style pill at the top of the screen.

1. [Download **Sumbul.dmg**](https://github.com/sayevvv/sumbul/releases/latest/download/Sumbul.dmg) from the latest release.
2. Open the DMG and drag **Sumbul** into **Applications** *(if launched from Downloads or a DMG, Sumbul also offers a one-click **Move to Applications** prompt)*.
3. Launch Sumbul from Applications. It lives in the macOS menu bar (with a crisp 11×10 Retina pixel-art cat icon) and the notch — there is no Dock icon.
4. Walk through the quick **Welcome & Setup** island on first launch, then hover over the notch to peek and click to open (or switch to instant **Hover** mode in Settings).

> **"Sumbul can't be opened because Apple cannot check it"?**
> Public releases are signed and notarized with Apple (with stapled tickets on both `Sumbul.app` and `Sumbul.dmg`). If you run an unsigned local build, right-click Sumbul in Applications → **Open** → **Open**, or go to **System Settings → Privacy & Security** and click **Open Anyway**. You only need to do this once.

## Features

Every module can be toggled on or off in **Settings** (`⌘,`); a disabled tab stops its timers and releases its memory.

| Tab | What it does |
|---|---|
| **Home** | At-a-glance Ember Glass cards: now playing, today's date, the running timer, and your latest note, plus a rigged **pixel-art cat companion** that tracks your cursor live. Click **Follow** and the cat walks along with your pointer in a 6-frame pixel walk cycle. |
| **Shelf** | Temporary **File Shelf / Drop Tray** & offline File Converter right inside the notch: drag any file toward the notch to drop onto **SHELF**, **CONVERT**, or **AIRDROP**. Default mode works one-by-one; click **Select** (or press `⌘A`) to multi-select files and batch-drag, **AirDrop**, **Zip**, **Copy** (`⌘C`), or remove (`Delete`) them together. Bookmark-aware, non-destructive, and persists across launches. |
| **Music** | **Universal Now Playing & Dynamic Island Music Pill**: controls **Spotify**, **Apple Music**, **Safari**, **Chrome**, **Brave**, **Arc**, **Helium**, **YouTube**, **YouTube Music**, **VLC**, **QuickTime**, and other audio-playing apps — with album art, optional **synced lyrics**, a pitch-black collapsed **Music Pill** (mini album art left + animated waveform right of the notch), and **Contextual Music Peek** inline transport controls on hover. Nothing playing? Use the built-in ambient **Focus Synth** or open a local audio file. |
| **Calendar** | Month grid synced with your **macOS Calendar** events (never auto-prompts for permission passively), plus quick local reminders you can add, tick off, and delete right from the notch. |
| **Notes** | Searchable notes with pins, color tags, one-click copy, and delete with undo. **Drag a note out of the notch** (or click **Pop Out**) to turn it into a floating sticky note; pin it to stay on top across Spaces, or dock it back. Window positions are restored on the next launch. |
| **Clips** | **Rich clipboard history** (last 30 items) supporting **screenshots & images** (disk-backed PNGs with SHA-256 deduplication, instant thumbnail previews, one-click **Convert** into Sumbul's Notch Converter, and **`+ Shelf`** parking) plus URLs, code, and text — with `All / Img / Text` filters, search, pinning, and one-click re-copy. Password managers (and optionally terminal apps) are excluded automatically. |
| **Timer** | Countdown with **Pomodoro** presets (`1`, `5`, `15`, and `25` minutes) and fine adjustments, plus a millisecond **stopwatch** with laps. A running timer displays a live pill beside the closed notch. |
| **Monitor** | Live **CPU** (per-core efficiency vs. performance), **GPU**, **memory & swap**, power draw (W), thermals, battery, network throughput, and disk activity. |
| **Agents** | Auto-tracks every **AI coding agent** running on your Mac (**Claude Code**, **Codex**, **Gemini CLI**, **Antigravity**, **Copilot**, **Cursor**, and 15+ more) — showing what it is doing, in which project and app. A closed-notch pill shows live working / waiting / done indicators. See [AI agents](#ai-agents). |

### Built-in Notch File Converter (100% Offline)

Drag any file onto the top notch and drop it on the **CONVERT** pad — or click **Menu Bar → Convert File… (`⌘K`)** — to open Sumbul's native Ember Glass converter right inside the notch. Output folder and compression quality (JPG, HEIC, AVIF, WebP) are configurable in **Settings → General**, and collision-safe naming guarantees existing files are never overwritten.

- **Convert:** Instant offline format conversion with one-click **`+ Shelf`**, **Reveal**, and **Copy**:
  - **Images:** `JPG`, `PNG`, `WEBP` (built-in pure-Swift native VP8L encoder + automatic `cwebp`), `HEIC`, `TIFF`, `AVIF`, `BMP`, `PDF`, `DOCX`
  - **PDF:** `PNG`, `JPG`, `HEIC`, `WEBP`, `TIFF` (multi-page), `TXT`, `RTF`, `HTML`
  - **Documents & Data:** `PDF`, `DOCX`, `RTF`, `HTML`, `TXT`, `ODT`, `DOC`, `Markdown`, `JSON` ↔ `CSV` ↔ `PLIST`
  - **Audio & Video:** `M4A`, `WAV`, `FLAC`, `AIFF`, `ALAC`, `AAC`, `CAF`, `MP4`, `MOV`, `HEVC`, `GIF`, `PNG` poster
  - **Archives & Utilities:** `ZIP`, `TAR.GZ`, `TAR` (option-safe archive args), `EXTRACT`, `SHA256`, `BASE64`
- **Tools:** Compress, 50% resize, square crop, strip EXIF, rotate 90°, B&W, `.icns` app icon, PDF split/merge/compress, video 720p/1080p/mute.

## Settings Island & Display Controls

Settings live in a standalone floating **Settings Island** opened from the menu bar icon (**Settings…**, `⌘,`) or the notch header gear icon, organized into 4 sections (`⌘1`–`⌘4`):

- **General (`⌘1`):** Toggle active tabs & modules, choose **Notch Activation** (**Click**: hover to peek left & right with delayed ~80% peeking cat head, then click to open; or **Hover**: open dashboard immediately), **Open Sumbul at Login** (`SMAppService`), **File Converter** default output folder & image quality, and **Cursor Companion** toggle.
- **Appearance (`⌘2`):** 5 surface materials (**Liquid Glass / Ember Glass**, **Adaptive Glass**, **Frosted**, **Smoked**, **Matte**), **Display Mode** (`Auto`, `Notch`, `Pill`), **Multi-Monitor Behavior** (`Follow Cursor` across displays or `Built-in Only` locked to your MacBook notch), **Hide in Fullscreen**, **Hide from Screen Recording** (`NSWindow.sharingType = .none`), corner radius, and hover trigger distance.
- **Privacy (`⌘3`):** Inspect live clipboard storage count & disk usage, exclude terminal apps, clear clipboard history & cached screenshots, inspect or remove `~/.sumbul` local hook files, and toggle opt-in **Online Lyrics** (off by default).
- **Permissions (`⌘4`):** Review or grant optional macOS Calendar & Automation permissions, move Sumbul to `/Applications`, or replay the **Welcome Guide**.

## How to use & shortcuts

| Action | How |
|---|---|
| Open the notch | **Click mode (default):** hover to peek sideways (cat peeks out), then click to expand. **Hover mode:** hover to expand immediately |
| Close it | Move the cursor away, or press `Esc` |
| Keep it open | Click the pin icon in the notch, or **Menu Bar → Pin Notch Open** (`⌘P`) |
| Switch tabs | Click a tab icon, or swipe left/right with two fingers on the trackpad |
| Park, Convert, or AirDrop a file | Drag any file toward the top notch and drop onto **SHELF**, **CONVERT**, or **AIRDROP** |
| Batch-manage Shelf files | Click **Select** (or `⌘A`), then drag, `⌘C` to Copy, `Delete` to remove, Zip, or AirDrop (`Done` / `Esc` exits) |
| Pick a file to convert | Menu bar icon → **Convert File…** (`⌘K`) |
| Open Settings Island | Menu bar icon → **Settings…** (`⌘,`) — press `⌘1`–`⌘4` to switch sections |
| Toggle Notch from menu bar | Menu bar icon → **Toggle Notch** (`⌘N`) |
| Make a floating sticky note | Drag a note out of the Notes tab, or use **Pop Out** |
| Check on your AI agents | Hover the pill left of the notch or click an agent to bring its app forward |
| Quit | Menu bar icon → **Quit Sumbul** (`⌘Q`), or the Quit button in the Settings Island |

## AI agents

Sumbul watches for AI coding agents on its own; nothing needs to be installed in the agents. The pill left of the closed notch shows ✨ while an agent works (or `"2 agents"`), ✋ when one waits for your input (a permission prompt or question), and ✓ briefly when one finishes.

| Agent | Where it runs | How Sumbul knows what it is doing |
|---|---|---|
| **Claude Code** | Terminal, VS Code / JetBrains extension, Claude app | Claude Code's own session status (`~/.claude/sessions`): exact busy / idle, session name, project |
| **Codex** | CLI, Codex app | Process, plus writes to its rollout log (`~/.codex/sessions`) |
| **Gemini CLI** | Terminal | Process, plus writes to its chat log (`~/.gemini/tmp`) |
| **Antigravity** | Antigravity IDE, Antigravity in VS Code | One agent per workspace window, plus writes to its conversations (`~/.gemini/antigravity`) |
| **Copilot Chat / agent mode** | VS Code, VS Code Insiders, VSCodium (and Cursor, Windsurf, Kiro, Trae chats stored the same way) | Writes to the editor's chat sessions |
| **Copilot CLI, Cursor Agent, OpenCode, Aider, Goose, Amp, Qwen Code, Cline, Kiro CLI, Droid, Crush, Auggie, Kimi, Continue, OpenHands, Plandex** | Any terminal or app | Process and the CPU use of its process tree (tool calls, streaming) |
| **Anything else** | — | Hooks, below |

CPU alone cannot tell "thinking" from "idle", so for agents in the last rows a long silent model call can read as idle. Hooks make any agent exact.

### Connect any tool with hooks

On first run Sumbul installs `~/.sumbul/bin/sumbul-agent`, a small shell script that any tool's hooks can call. It writes a status file to `~/.sumbul/agents/` that Sumbul reads; it never stores prompts and never blocks the tool for more than a second.

```bash
~/.sumbul/bin/sumbul-agent <working|waiting|idle|end|auto> [--agent NAME] [--title TEXT] [--session ID] [--pid PID]
```

`auto` reads the hook event from the JSON the tool passes on stdin or as the last argument (`UserPromptSubmit`, `PreToolUse`, `Notification`, `Stop`, `agent-turn-complete`, `beforeSubmitPrompt`, `stop` and others). Use the full path (`/Users/<you>/.sumbul/bin/sumbul-agent`) if a tool does not run hooks through a shell.

**Codex**: report each finished turn as well, in `~/.codex/config.toml`:

```toml
notify = ["/Users/<you>/.sumbul/bin/sumbul-agent", "auto", "--agent", "codex"]
```

**Cursor** (IDE agent): in `~/.cursor/hooks.json`:

```json
{
  "version": 1,
  "hooks": {
    "beforeSubmitPrompt": [{ "command": "/Users/<you>/.sumbul/bin/sumbul-agent working --agent cursor" }],
    "stop": [{ "command": "/Users/<you>/.sumbul/bin/sumbul-agent idle --agent cursor" }]
  }
}
```

**Any other agent** with prompt, tool and stop hooks (Gemini CLI, Windsurf, Kiro, Cline, Copilot CLI …): run `sumbul-agent auto --agent <name>` from each of them. A tool without hooks can call `sumbul-agent working --agent <name>` and `sumbul-agent idle --agent <name>` around its work.

`Sumbul.app/Contents/MacOS/Sumbul --dump-agents` prints what Sumbul sees right now, which helps when an agent is missing.

## Permissions

On first launch, Sumbul opens a **Welcome & Setup** island so you can grant optional Calendar access up front (Calendar never auto-prompts passively when browsing tabs). You can review or grant permissions at any time in **Menu Bar → Settings… → Permissions (`⌘4`)**.

| Permission | Used for | Without it |
|---|---|---|
| **Calendars** *(optional)* | Showing your macOS Calendar events | Only Sumbul's own local reminders are shown |
| **Automation** *(Spotify, Music, browsers)* | Reading the current track and controlling playback | The Music tab falls back to the Focus Synth and local audio files |

You can change these at any time in **System Settings → Privacy & Security** or via **Settings → Permissions**.

## Privacy & security

- **100% local by default:** Notes, File Shelf metadata, clipboard history, and settings stay on your Mac. Sumbul has no account, analytics, or telemetry.
- **Clipboard privacy:** Items marked as secret by password managers (`org.nspasteboard.ConcealedType`, `TransientType`, `AutoGeneratedType`, 1Password, etc.) are never recorded. You can also exclude terminal apps or clear all stored clips & cached images in **Settings → Privacy**.
- **Online lyrics are opt-in (off by default):** Only when explicitly enabled in **Settings → Privacy → Music Network Privacy** are the song title and artist sent to [LRCLIB](https://lrclib.net), NetEase Cloud Music, or LRC.cx — and never for local audio files or the Focus Synth.
- **Safe remote artwork:** Remote album art URLs are strictly validated to public HTTPS hosts only (blocking local/SSRF targets).
- **Screen sharing & fullscreen:** Enable **Hide from Screen Recording** or **Hide in Fullscreen** in **Settings → Appearance** to keep demos and videos clean.
- **AI agents:** Sumbul reads your local process list and status files in your home folder only. It reads session names and project folders, never conversations or prompts. You can remove `~/.sumbul` directly from **Settings → Privacy**.

## Build from source

Requires macOS 26 and Xcode 26 (Swift 6.2 toolchain) or Swift Command Line Tools.

```bash
git clone https://github.com/sayevvv/sumbul.git
cd sumbul
./build-app.sh
open Sumbul.app
```

Run the test suite (85 tests across 13 suites — works even with only Command Line Tools installed):

```bash
./run-tests.sh
```

`build-app.sh` builds a release binary with Swift Package Manager, wraps it into `Sumbul.app`, and signs it with hardened runtime and [`Sumbul.entitlements`](Sumbul.entitlements).

Ad-hoc signed builds may lose macOS permissions (Calendars / Automation) on every rebuild. To keep them, create a self-signed **Code Signing** certificate named `Sumbul Dev` in Keychain Access (or point `SUMBUL_SIGN_IDENTITY` at another identity) and rebuild.

## Releasing

Public releases need a paid Apple Developer account so Gatekeeper accepts the app offline and online.

```bash
# One-time: store notarization credentials in the keychain
xcrun notarytool store-credentials sumbul-notary --apple-id <apple-id> --team-id <TEAMID>

# Build, sign with Developer ID, notarize & staple both Sumbul.app and Sumbul.dmg
SUMBUL_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./notarize.sh
```

This produces a notarized, stapled `Sumbul.dmg`. Upload it to a new [GitHub release](https://github.com/sayevvv/sumbul/releases/new) under that exact filename so the download link at the top of this README stays pointed at the latest release. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `build-app.sh` for each release.

## Project structure

```text
Sources/MyNotch/
├── MyNotchApp.swift          App entry, pixel-cat menu bar item, global & panel shortcuts
├── Window/                   Notch panel (3-stage peek/expand), floating sticky notes, Settings & Onboarding islands
├── Services/                 Universal music bridge, File Shelf & offline Converter (+ native VP8L WebP & DOCX exporter),
│                             calendar, notes, rich clipboard, timer, system monitor, AI agent scanner/catalog,
│                             companion motion state, Launch at Login, permissions, and app location helper
├── Views/                    One view per tab (Home, Shelf, Music, Calendar, Notes, Clips, Timer, Monitor, Agents),
│                             Settings & Onboarding islands, and shared Ember Glass components
└── Resources/                Rigged pixel companion & walk sprites, Pixelify Sans font
Tests/MyNotchTests/           85 Swift Testing unit & render tests across 13 suites (agents, shelf, converter,
                              universal music pill, rich clipboard, onboarding/settings, security/privacy/HIG)
docs/                         Home screenshot and code-generated 4:3 feature showcase slides
build-app.sh                  Build + bundle + hardened-runtime sign
run-tests.sh                  Swift Testing runner (works without full Xcode)
notarize.sh                   Developer ID release: app & DMG notarization + stapling
```

Notes are stored as JSON in `~/Library/Application Support/Sumbul/notes.json` with atomic, debounced writes. A file that cannot be read is moved aside as `notes.corrupt-<time>.json` instead of being overwritten.

## Uninstall

1. Quit Sumbul from the menu bar icon (`⌘Q`).
2. Delete **Sumbul** from Applications.
3. Optionally remove its local data:

```bash
rm -rf ~/Library/Application\ Support/Sumbul ~/.sumbul
```

```bash
defaults delete com.limraymond.sumbul
```

## Credits

- [Pixelify Sans](https://github.com/eifetx/Pixelify-Sans) by The Pixelify Sans Project Authors, under the [SIL Open Font License 1.1](Sources/MyNotch/Resources/Fonts/OFL.txt).
- Optional lyrics from [LRCLIB](https://lrclib.net), NetEase Cloud Music, and LRC.cx.

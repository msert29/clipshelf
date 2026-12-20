<p align="center">
  <img src="docs/icon.png" width="112" height="112" alt="Clipshelf icon">
</p>

<h1 align="center">Clipshelf</h1>

<p align="center">
  A visual, local-first clipboard history app for macOS 14 Sonoma and newer (Apple Silicon + Intel).
</p>

<p align="center">
  <a href="https://github.com/msert29/clipshelf/releases/latest">Download v1.0.0</a> ·
  <a href="#quick-start">Quick Start</a> ·
  <a href="#features">Features</a> ·
  <a href="#keyboard-shortcuts">Shortcuts</a> ·
  <a href="#building-from-source">Build from Source</a>
</p>

---

<p align="center">
  <img src="docs/screenshots/notch-shelf.png" alt="Clipshelf Notch Shelf and Detail Pane" width="100%">
</p>

<p align="center">
  <img src="docs/screenshots/quick-paste.png" alt="Clipshelf Quick Paste Popover" width="90%">
</p>

## Quick Start

### Option 1: Download the prebuilt app (no Xcode needed)

1. Download **`Clipshelf-v1.0.0-macOS-universal.zip`** from the [Latest Release](https://github.com/msert29/clipshelf/releases/latest).
2. Unzip it and drag **`Clipshelf.app`** into your **`/Applications`** folder.
3. Because this release is not notarized with an Apple Developer ID yet, run this once in Terminal before opening (or right-click `Clipshelf.app` > **Open**):

```bash
xattr -cr /Applications/Clipshelf.app
open -a /Applications/Clipshelf.app
```

4. Walk through the 3-step onboarding to optionally grant **Accessibility** (needed for synthetic paste and `;inline` shortcuts) and **Screen Recording** (for region OCR).

### Option 2: Build and install from source

Requires macOS 14+ and Xcode 16+.

```bash
git clone https://github.com/msert29/clipshelf.git
cd clipshelf
chmod +x scripts/install.sh
./scripts/install.sh
```

This runs the unit test suite, builds a universal (`arm64` + `x86_64`) Release bundle, signs it, installs `/Applications/Clipshelf.app`, and launches it.

### Option 3: Open in Xcode

```bash
open Clipshelf.xcodeproj
```

Select the **Clipshelf** scheme and press `Cmd+R`.

---

## Features

- **Notch shelf**: Pure-black panel that grows smoothly out of the MacBook notch (or top-center menu bar on non-notch Macs) on hover or `Opt+Cmd+V`, with concave top corners, live search, filter chips, and a sliding detail pane (`Space`) for colors (HEX/RGB/HSL/CMYK), SVGs, images, links, files, and text.
- **Quick Paste popover (`Ctrl+Cmd+V`)**: Opens directly at your focused text caret with a 3-column visual card grid. Arrow keys navigate, `Return` pastes into the active app, `Shift+Return` pastes plain text.
- **Library window (`Shift+Cmd+L`)**: Full-window browser with native translucent sidebar, collections, source-app grouping, card grid / list toggle, multi-select bulk actions, and paper-sheet reading pane.
- **Visual cards for every type**: Text, rich text, links (with `LinkPresentation` previews), code snippets, hex/RGB/HSL colors, rendered SVGs, images, screenshots, files, videos, audio, and multi-clip bundles.
- **OCR and screenshot capture**: Watches your macOS screenshot folder via FSEvents and indexes text inside images and screenshots with Vision (`VNRecognizeTextRequest`) so screenshots are searchable within seconds.
- **Image tools right from the context menu**: Resize (50% / 1x / 2x / custom), convert (PNG / JPEG / HEIC / WebP), and on-device background removal (`VNGenerateForegroundInstanceMaskRequest`).
- **Inline text expansion and templates**: Type triggers like `;welcome ` in any app to expand saved clips, with support for `{name}`, `{your_name}`, `{date}`, and `{clipboard}` variables. Automatically disabled in secure password fields.
- **Reminders**: Time-based notifications or "When I return to `<App>`" triggers that fire the next time you switch to that app.
- **Privacy first**: 100% local SQLite + FTS5 storage in `~/Library/Application Support/Clipshelf/`. Zero telemetry, zero accounts, zero external SwiftPM dependencies. Built-in sensitive-content detection skips credit cards (Luhn-checked), AWS/GCP/Stripe/GitHub/OpenAI keys, JWTs, private keys, `.env` secrets, and copies from password managers (1Password, Bitwarden, Keychain Access).

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| `Opt+Cmd+V` | Toggle Notch Shelf |
| `Ctrl+Cmd+V` | Open Quick Paste popover at text caret |
| `Shift+Cmd+L` | Open Library window |
| `Ctrl+Cmd+0` – `9` | Paste clip slot 0–9 directly with no UI |
| `Space` (in shelf) | Toggle Detail Pane |
| `Return` / `Shift+Return` | Paste / Paste as plain text |
| `Cmd+D` / `Cmd+P` / `Cmd+Delete` | Favorite / Pin / Delete selected clip |

All global shortcuts can be customized in **Settings > Shortcuts**.

## Performance

Measured on Apple Silicon with 10,000 indexed clips (`swift test`):
- Notch shelf initial load (250 cards + collections + slots 0–9): **`3.24 ms`**
- Live FTS5 text search across 10,000 clips: **`0.25 ms`**
- Live FTS5 OCR prefix search across 10,000 clips: **`0.12 ms`**

## Permissions

| Permission | Why it's used |
|---|---|
| **Accessibility** | Synthesizes `Cmd+V` paste into the active app, reads caret position for Quick Paste, and listens for `;inline` triggers (disabled in secure password inputs). |
| **Screen Recording** | Optional. Used only for interactive region Text Capture (OCR). |
| **Desktop / Documents folder** | Optional. Watches your screenshot folder so `Shift+Cmd+4` captures appear automatically. |

## Building from source and tests

```bash
# Run all unit tests + 10k-clip benchmark
swift test

# On Apple Silicon if your shell runs under Rosetta
arch -arm64 swift test --filter ClipshelfTests
```

### Architecture

- `Sources/ClipshelfCore`: Data models, classifier (color/SVG/link/code), Luhn + regex sensitive-content detector, SQLite3 + FTS5 store, file-backed `BlobStore`, `PasteboardMonitor`, FSEvents `ScreenshotWatcher`, Vision OCR + background removal, `PasteEngine`, `InlineTriggerMatcher`, and `TemplateProcessor`.
- `Sources/ClipshelfApp`: Pure-black Notch Shelf, Detail Pane, Copy/Skip Toast, Inline Sheets, `#1C1C1E` Quick Paste popover, Library window, native `NSStatusItem` menu, tabbed SwiftUI Settings, and Onboarding.
- `Tests/ClipshelfTests`: Unit tests for classification, sensitive detection, deduplication, retention protection, inline triggers, templates, and the 10k-clip benchmark.

## License

MIT — see [LICENSE](LICENSE).

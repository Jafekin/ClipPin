<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/hero-en-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/hero-en-dark.webp">
    <img src="assets/readme/hero-en-light.webp" width="100%" alt="ClipPin: Clipboard history, screenshot annotation, and floating desktop pins under one macOS menu bar icon">
  </picture>
</p>

<p align="center">
  <a href="#quick-start"><b>Quick Start</b></a> ·
  <a href="#evidence">Evidence</a> ·
  <a href="#features">Features</a> ·
  <a href="#how-it-works">How It Works</a> ·
  <a href="docs/shortcuts.en.md">Shortcuts</a> ·
  <a href="README.md">简体中文</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-1.0.0-005FCC" alt="Version 1.0.0">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-111C33" alt="Requires macOS 14.0 or later">
  <img src="https://img.shields.io/badge/build-Command_Line_Tools-3D4B66" alt="Builds with Swift Command Line Tools without full Xcode">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT--NC-C22B12" alt="MIT-NC Non-Commercial License"></a>
</p>

<h3 align="center">A native macOS menu bar app combining clipboard history, screenshot annotation, and floating desktop pins.</h3>

<p align="center">
  Built purely with Swift and system frameworks—<code>~10.3 MB</code> idle physical memory footprint, zero network requests.<br>
  Requires macOS 14.0+; does not include video/GIF screen recording or cloud sync.
</p>

## Evidence

Press `⇧⌘C` to open the dual-pane clipboard: search text, source app names, and offline Chinese/English OCR text inside images on the left, while inspecting decoded JWT claims, formatted JSON, Unix timestamps, color cards, or syntax-highlighted code on the right.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/clipboard-dark.webp">
    <img src="assets/readme/clipboard-light.webp" width="100%" alt="Dual-pane clipboard window listing Swift code, Retina image, hex color, URL, files, and Unix epoch on the left, with offline ES256 JWT decoding on the right">
  </picture>
</p>

Replacing two separate background utilities (clipboard manager + screenshot/pin tool) with one native binary cuts the macOS Activity Monitor memory footprint dramatically:

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/memory-en-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/memory-en-dark.webp">
    <img src="assets/readme/memory-en-light.webp" width="100%" alt="Activity Monitor memory comparison: ClipPin 1.0 uses 10.3 MB vs. 797 MB for PixPin 3.7.4 and 950 MB for Maccy 2.8.0">
  </picture>
</p>

Measurement setup: Apple M3, 2026-12-27, reporting kernel `TASK_VM_INFO.phys_footprint` (the exact metric shown in macOS Activity Monitor's "Memory" column). `Maccy 2.8.0` and `PixPin 3.7.4.8` were measured after 56 hours of continuous daily use; 93%–96% of their reported footprint sits in macOS compressed VM pages (`~35 MB` and `~25 MB` active dirty RAM respectively). `ClipPin 1.0.0` avoids multi-hundred-MB compressed page buildup by storing deduplicated compressed PNGs on disk and purging preview caches immediately on window close, staying around `23.5 MB` even with its four-tab SwiftUI Preferences window open.

## Features

### Offline Semantic Clipboard & Drag-Out Export

Beyond plain text and images, the preview pane natively recognizes seven developer payload types offline: syntax-highlighted code with line numbers, lossless JSON pretty-print / minify, second and millisecond Unix timestamp conversion, JWT header/payload inspection with expiration status, HEX / RGB color cards, URL cards, and Finder file previews. Drag any row directly into Finder, WeChat, Slack, Keynote, or your editor. Retains `200` unpinned records by default (configurable up to `5,000`), while pinned items stay on top permanently.

### Window-Snap Capture, Pixel Loupe & Scrolling Long-Shots

Multi-display screen freeze automatically respects MacBook camera notch, menu bar, and Dock safe areas. Hovering highlights application windows with an `11pt` continuous squircle border and a title/dimensions pill. The `11×11` pixel magnifier supports `1px` arrow-key cursor nudging, `Shift` `HEX`/`RGB` toggling, and `C` color copying, alongside vertical scrolling screenshot stitching powered purely by Apple's Accelerate framework (no OpenCV or FFmpeg).

<p align="center">
  <img src="assets/readme/capture-snap.webp" width="100%" alt="Window-snap highlight displaying Safari window title and 1480×800 pill above an 11×11 pixel magnifier sampling #F5F7FC">
</p>

### 16 Vector Annotation Tools & Smart Magnetic Guides

Includes Select, Rectangle, Ellipse, rounded Spotlight cutout, tapered Arrow, Line / Polyline, Brush, Highlighter, optical Magnifier Loupe, zero-jump IME Text editor, incrementing Serial Badges, tiled diagonal Watermark, Rectangle / Brush Mosaic, idempotent Vision Auto-Mosaic text redaction (`≥85%` coverage deduplication), and Eraser. Every drawn vector remains re-selectable, resizable, and restylable with single-key shortcuts and unlimited undo, snapping within `4pt` to canvas centers and sibling edges via dual-contrast cyan guides.

<p align="center">
  <img src="assets/readme/annotation-guides.webp" width="100%" alt="Vector annotation canvas showing 4pt cyan dashed magnetic alignment guides snapping to canvas center and sibling top edge">
</p>

### Trackpad Floating Pins & Reversible Archive Stack

Float any capture or clipboard item above all spaces via `⌘T` or `⌃⇧D`: supports smooth MacBook trackpad two-finger pinch-to-zoom (`10%–500%`), `⌥ + Scroll` translucent opacity overlay, lossless `⌘R` 90° rotation (co-rotating live vector annotations), double-click collapse into a `34pt` mini capsule, and `⌘L` click-through lock. Pressing `ESC` archives up to `20` closed pins with their editable vector layers intact for selective restoration from the menu bar.

<details>
<summary>More Screenshots: Floating Pin Live-Text OCR &amp; Hotkey Conflict Detection</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/pin-ocr-dark.webp">
    <img src="assets/readme/pin-ocr-light.webp" width="72%" alt="Floating desktop pin highlighting recognized text lines via offline Vision OCR for one-click segment copying">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/settings-dark.webp">
    <img src="assets/readme/settings-light.webp" width="88%" alt="Native macOS NSToolbar Preferences window flagging live shortcut conflicts with running PixPin and Maccy processes">
  </picture>
</p>

</details>

## Quick Start

Requires **macOS 14.0+** and **Swift 5.10+ Command Line Tools** (no multi-gigabyte full Xcode installation needed; run `xcode-select --install` first if command line tools are not installed).

```bash
git clone https://github.com/Jafekin/ClipPin.git && cd ClipPin
bash scripts/build_app.sh
open ~/Applications/ClipPin.app
```

ClipPin runs docklessly (`LSUIElement`) and adds a clipboard-crosshair icon to your right menu bar. Grant **Screen Recording** permission when prompted on your first capture, then use the default global hotkeys below (all rebindable under **Menu Bar → Settings… → Hotkeys**):

| Action | Key | Effect |
| --- | --- | --- |
| Clipboard History | `⇧⌘C` | Open or dismiss the dual-pane search and semantic inspector |
| Capture & Annotate | `⌃⇧A` | Freeze displays with window snapping and the 16-tool vector bar |
| Capture & Copy | `⌃⇧S` | Drag a region or click a window to copy a 144 DPI `@2x` PNG |
| Pin from Clipboard | `⌃⇧D` | Float the current clipboard image or text onto the desktop |
| Toggle All Pins | `⌃⇧H` | Temporarily hide or restore all floating desktop pins |

See the full single-key and trackpad reference in [Keyboard Shortcuts & Gestures](docs/shortcuts.en.md).

## More Usage

Pass the runtime flags below to `~/Applications/ClipPin.app/Contents/MacOS/ClipPin`:

| Goal | Flag or Action |
| --- | --- |
| Try demo data without touching your DB or hotkeys | `--demo-preview` |
| Print JSON telemetry (`physFootprintMB`, permissions) | `--self-test` |
| Exit automatically after printing self-test JSON | `--self-test-exit-after 3.5` |
| Export all 78 Light & Dark `@2x` UI snapshots | `--snapshot-suite /tmp/shots` |
| Coexist with running Maccy / PixPin processes | Rebind flagged hotkeys via the amber menu bar badge and add `+ PixPin Metadata` in Settings |

## How It Works

`ClipPin` polls `NSPasteboard.general.changeCount` every `0.35s` (with a `0.1s` timer coalescing tolerance) and drops items marked by password managers or `ConcealedType` / `TransientType` / `AutoGeneratedType`. Captured images are never held in heap memory or written back to the pasteboard as multi-megabyte uncompressed TIFFs; `ImageIO` encodes them once as 144 DPI `@2x` compressed PNGs deduplicated by SHA-256 on disk, while SQLite stores only text and metadata indexes. Scrolling the list reads lightweight `360px` JPEG thumbnails, and closing the panel immediately purges `NSCache` and preview bitmaps. Offline OCR, QR detection, and Auto-Mosaic call macOS's built-in `Vision` framework on demand without a resident ML runtime pool, and app termination runs a SQLite `WAL TRUNCATE` checkpoint and `PRAGMA optimize`.

## Data & Boundaries

- **Local Paths**: Database and images live in `~/Library/Application Support/ClipPin/` (`db.sqlite3`, `Images/`, `Thumbs/`), settings in `~/Library/Preferences/com.jafekin.ClipPin.plist`, and the app bundle at `~/Applications/ClipPin.app`.
- **Zero Network & Privacy Filtering**: Makes zero network connections and collects zero telemetry. Ignores `1Password`, `Bitwarden`, Apple Keychain Access, and Apple Passwords out of the box, with a visual app picker for custom exclusions.
- **Permissions**: **Screen Recording** is required for region capture, window snapping, pixel color picking, and scrolling long-shots. **Accessibility** is optional—when granted, pressing `↩` in the clipboard panel sends `⌘V` to your previous app; otherwise it degrades gracefully to copying to the pasteboard.
- **Clean Uninstall**: Quit ClipPin from the menu bar and remove `~/Applications/ClipPin.app`, `~/Library/Application Support/ClipPin`, and `~/Library/Preferences/com.jafekin.ClipPin.plist`.
- **Known Limits**: Supports `macOS 14.0` and newer only; excludes video/GIF screen recording, browser web-clipper extensions, and multi-device cloud sync.

## Contributing & License

Running `swift test` from the repository root executes all `44` storage, codec, and vector-geometry unit tests in an isolated temporary directory without touching your personal clipboard database.

Released under the [MIT Non-Commercial License (MIT-NC)](LICENSE): free for personal, academic, and non-commercial use, modification, and distribution; any commercial use requires prior written permission from the author.

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/hero-en-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/hero-en-dark.webp">
    <img src="assets/readme/hero-en-light.webp" width="100%" alt="ClipPin. Lightweight Mac screenshots + clipboard">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/Jafekin/ClipPin/releases"><b>Download</b></a> ·
  <a href="#capture-and-annotate">Capture</a> ·
  <a href="#clipboard-history">Clipboard</a> ·
  <a href="#pins-and-text-recognition">Pins</a> ·
  <a href="#install">Install</a> ·
  <a href="docs/shortcuts.en.md">Shortcuts</a> ·
  <a href="README.md">中文</a>
</p>

<p align="center">
  <a href="https://github.com/Jafekin/ClipPin/releases"><img src="https://img.shields.io/badge/build-Universal-235ADF" alt="Download for Apple silicon and Intel"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-24334E" alt="Requires macOS 14 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT--NC-235ADF" alt="MIT-NC non-commercial license"></a>
</p>

<p align="center">
  ClipPin is a native macOS menu bar app for screenshots, scrolling captures, markup and floating pins.<br>
  Search the text inside clipboard images. Recognition and history stay on your Mac.
</p>

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/memory-en-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/memory-en-dark.webp">
    <img src="assets/readme/memory-en-light.webp" width="100%" alt="ClipPin 1.1.0 reported 189.2 MB of memory in its About panel. After 56 hours, PixPin 3.7.4 used 797 MB and Maccy 2.8.0 used 950 MB, totaling 1,747 MB.">
  </picture>
</p>

These readings come from different workloads and uptimes. ClipPin’s **Settings → About** panel showed **189.2 MB** of memory in use and **48.2 MB** of local data on disk.

## Capture and annotate

Press `⌃⇧A` to **capture and edit**. Drag over an area or click a highlighted window. Use the toolbar to draw arrows, add text, mask details or extract words from the image. ClipPin’s interface is in Simplified Chinese.

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/capture-edit-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/capture-edit-dark.webp">
    <img src="assets/readme/capture-edit-light.webp" width="100%" alt="Screenshot editor with blue resize handles, a red box around the screening time and an arrow. The toolbar shows the color and line width controls.">
  </picture>
</p>

To mark up the poster, press `R` and drag a box around the time, then press `A` to draw an arrow. Press `↩` to copy, `⌘S` to save a PNG or `⌘T` to pin the result.

- **Copy immediately** with `⌃⇧S`. Select an area or window to send the image straight to the clipboard.
- **[Capture a scrolling page](assets/readme/capture-scroll.webp)** by selecting the area, clicking 滚动长截图 in the toolbar and scrolling down. Click 完成 when you reach the end.
- **[Pick a color](assets/readme/capture-hover.webp)** before selecting an area. Move the pointer to sample a pixel, press `Shift` to switch between HEX and RGB, then press `C` to copy the value and exit.

## Clipboard history

Press `⇧⌘C` to open the clipboard and `⌘\` to show the preview. In this example, searching for 海边 (“seaside”) finds both a film poster and a note about the screening.

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/clipboard-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/clipboard-dark.webp">
    <img src="assets/readme/clipboard-light.webp" width="100%" alt="Searching for 海边 returns a poster, a note and files. The preview shows text recognized in the poster.">
  </picture>
</p>

Select an image and press `↩` to paste it or `⌥↩` to paste the recognized text. To copy just the words, click 复制图中文字 in the preview.

## Pins and text recognition

Press `⌃⇧D` to pin what you just copied or `⌥D` to pin a selected image or note from history. Press `⌘E` to keep annotating a pinned image. Choose 提取文字/二维码 to select words, copy an individual highlighted block or copy all the text.

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/pin-ocr-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/pin-ocr-dark.webp">
    <img src="assets/readme/pin-ocr-light.webp" width="100%" alt="A pinned poster with Saturday at 19:30 and the location marked. The text recognition panel lets you select words, hide highlights or copy the full text.">
  </picture>
</p>

## Install

ClipPin runs on macOS 14 or later. The same download works on Apple silicon and Intel Macs.

1. Go to [Releases](https://github.com/Jafekin/ClipPin/releases) and download the file ending in `macOS-universal.zip`.
2. Quit any running copy. Unzip the archive, drag `ClipPin.app` to Applications and open it.

Starting with 1.2.0, releases use a consistent self-signed ClipPin certificate and have no Apple notarization. macOS may block it from opening. You can also [build from source](docs/development.en.md#build-from-source).

Once the paper clip appears in the menu bar, copy two snippets. Press `⇧⌘C`, select the first and press `↩`. With Accessibility permission, ClipPin pastes it into the previous app. Otherwise, press `⌘V` to paste it yourself.

Screen capture requires Screen Recording permission. Open **设置 → 截图与通用 → 系统权限** and click **系统设置…**. When you switch from an ad hoc build or change signing identities, macOS may ask you to grant Screen Recording and Accessibility again and reopen ClipPin.

When you paste images or files copied from apps such as QQ or WeChat, macOS may not let ClipPin read those apps' folders. ClipPin then explains how to allow it. From macOS 27.3, you can allow only the folders you need under Files & Folders. Earlier versions require Full Disk Access, which lets ClipPin read all your files. Everything else works without it, but the history cannot show previews of these images.

### Automatic updates

If you use 1.1.0 or earlier, install 1.2.0 or later manually once. ClipPin then checks the [latest stable GitHub release](https://github.com/Jafekin/ClipPin/releases/latest) every six hours and downloads and verifies updates automatically. Once you finish capturing, close all pins (including hidden pins) and close ClipPin windows, ClipPin restarts after about 30 seconds of computer inactivity. You can also quit normally once an update is ready. The next launch uses the new version.

Choose **检查更新…** in the menu bar to check now. Under **设置 → 关于**, select **仅自动检查** for notifications only or **手动检查** for manual checks. Update requests do not include your clipboard, screenshots or pins.

## Settings

Click the paper clip in the menu bar and choose **设置…**.

- **Choose where the panel opens** under 剪贴板与存储. Turn on 输入时在文字光标旁打开剪贴板 to place it next to the text cursor when editing. This takes priority over 在鼠标指针旁打开剪贴板. Without Accessibility permission or a usable cursor location, the panel opens beside the pointer if enabled, or near the top center of its display.
- **Customize shortcuts** under 快捷键. Pick the global, clipboard, capture or pin group. Clicking a [shortcut summary](docs/shortcuts.en.md) under 关于 also opens that group.
- **Set the history limit** under 剪贴板与存储. The default is 200 entries, adjustable from 50 to 1,000. Items pinned to the list with `⌥P` are exempt.
- **Choose an app icon** under 截图与通用. The three options are blue on porcelain, white on graphite and ink on ivory. Color in the menu bar is optional. Changes take effect in the app immediately. Finder shows blue on porcelain for downloads and uses your last choice for local builds.
- **Resolve shortcut conflicts** under 快捷键 when an orange dot appears beside the menu bar icon. Click a shortcut to reassign it.

## Data and removal

By default, ClipPin skips items marked as sensitive, transient or automatically generated. It also ignores 1Password, Bitwarden, Keychain Access and Passwords. Unmarked secrets can still enter your history. Add other apps to the exclusion list under 剪贴板与存储.

Quit ClipPin and delete `ClipPin.app` from where you installed it. To delete history, images and preferences too, remove both paths below. Screenshots saved separately stay in their destination folder.

- `~/Library/Application Support/ClipPin/`
- `~/Library/Preferences/com.jafekin.ClipPin.plist`

## Development and license

Run `swift test` at the repository root. The [development guide](docs/development.en.md) covers demo mode, UI snapshots and diagnostics.

The [MIT-NC license](LICENSE) permits personal, educational and non-commercial research use. Commercial use requires prior written permission from the copyright holder.

# ClipPin Keyboard Shortcuts & Gestures

[Back to English README](../README.en.md) · [简体中文](shortcuts.md)

All global hotkeys can be rebound or disabled individually under **Menu Bar → Settings… → Hotkeys**.

## Global Shortcuts

| Action | Default | Behavior |
| --- | --- | --- |
| Toggle Clipboard History | `⇧⌘C` | Open or dismiss the dual-pane clipboard panel at the upper center of the active display |
| Capture & Annotate | `⌃⇧A` | Freeze displays, enable window snapping, and open the 16-tool vector annotation bar |
| Capture & Copy Immediately | `⌃⇧S` | Drag a region or click a snapped window to copy a 144 DPI `@2x` PNG straight to the clipboard |
| Pin from Clipboard | `⌃⇧D` | Float the current image or text on the system pasteboard as an always-on-top desktop pin |
| Show / Hide All Pins | `⌃⇧H` | Temporarily hide or restore all active floating desktop pins |

## Clipboard Panel

| Key / Gesture | Behavior |
| --- | --- |
| `↑` / `↓` | Move selection up or down (updates the right semantic preview pane live) |
| `↩` (or single click) | Write item to pasteboard; automatically sends `⌘V` to the previous frontmost app when Accessibility is granted |
| `⌥↩` (or `⌥ + Click`) | Paste as plain text (for image items, pastes the offline-recognized OCR text) |
| `⌘↩` | Run contextual semantic action (pretty-print / minify JSON, copy local timestamp, copy decoded JWT JSON, copy color value, open URL, or reveal file in Finder) |
| `⇧⌘1` – `⇧⌘9` | Quick-paste items 1 through 9 from the current list |
| `⌘C` / `⌥⌘C` | Copy to pasteboard without pasting into the previous app (`⌥⌘C` copies plain / OCR text) |
| `⌥D` | Turn the selected record into a floating desktop pin |
| `⌥P` | Pin or unpin an item (pinned items stay on top and are exempt from history pruning) |
| `⌘S` | Save the selected item to disk with automatic file extension inference (`.png`, `.json`, `.txt`) |
| `⌥⌫` (or `⌘⌫` when search is empty) | Delete the selected record |
| `⌘\` | Expand or collapse the right-hand preview inspector |
| `⌃1` – `⌃5` / `Tab` | Switch between All / Text / Images / Files / Pinned filters |
| `⌘,` | Open Preferences window |
| Drag row | Drag text, files, or `@2x` PNG images directly into Finder, WeChat, Slack, Keynote, or editors |
| `ESC` | Clear search query first when non-empty; close the panel when search is empty |

## Screen Capture & Vector Annotation

| Stage | Key / Gesture | Behavior |
| --- | --- | --- |
| Hover & Color Pick | `↑` `↓` `←` `→` (`+⇧` for 10px) | Nudge cursor by 1px with live `11×11` pixel magnifier sampling |
| Hover & Color Pick | `Shift` / `C` | Toggle `HEX` vs. `RGB` color readout / copy sampled color and exit |
| Hover & Color Pick | Click or `Space` | Snap selection to the highlighted application window |
| Selection Geometry | `Shift + Drag` / `Option + Drag` | Constrain selection to 1:1 square (or aspect ratio) / expand symmetrically from center |
| Selection Geometry | `Space + Drag` / `⌘A` | Pan selection rectangle rigidly / select the entire active screen |
| Tool Switching | `V` `R` `O` `S` `A` | Select, Rectangle, Ellipse, Spotlight cutout, Tapered Arrow |
| Tool Switching | `L` / `⇧L` | Line / Multi-segment Polyline (`↩` finishes polyline; hold `Shift` for 45° angle snap) |
| Tool Switching | `B` `H` `M` `T` `N` | Brush, Highlighter, Magnifier Loupe, In-place Text, Serial Counter Badge |
| Tool Switching | `X` `W` `E` | Mosaic & Auto-Mosaic text redaction, Tiled Diagonal Watermark, Eraser |
| Styling & Editing | `[` / `]` | Decrease or increase stroke width, font size, badge radius, or mosaic strength |
| Styling & Editing | Drag item (hold `⌃` to bypass) | Snap within `4pt` to canvas center and sibling edges with live cyan alignment guides |
| Styling & Editing | `⌘D` or `⌥ + Drag` | Duplicate selected vector annotation item |
| Styling & Editing | `Tab` / `⇧Tab` | Cycle forward or backward through vector items on the canvas |
| Styling & Editing | `↑` `↓` `←` `→` (`+⇧` for 10px) | Nudge selected item by exact native pixels (rapid nudges coalesce into one undo step) |
| Styling & Editing | `⌘[` `⌘]` / `⌥⌘[` `⌥⌘]` | Send backward, bring forward / send to back, bring to front |
| Styling & Editing | Double-click text item | Re-open in-place text editor (`↩` or `⌘↩` commits; `⇧↩` / `⌥↩` inserts newline) |
| Styling & Editing | `⌫` / `⌘Z` / `⇧⌘Z` | Delete selected item / Undo / Redo |
| Finish & Exit | Double-click selection, `↩`, or `⌘C` | Render `@2x` composite PNG and copy to system pasteboard |
| Finish & Exit | `⌘T` / `⌘S` | Convert selection with live vector layer into a floating desktop pin / save PNG file |
| Finish & Exit | Right-click or `ESC` | Step back progressively (commit/exit text → deselect → Select tool → clear selection → cancel) |

## Floating Desktop Pins

| Key / Gesture | Behavior |
| --- | --- |
| Trackpad pinch / Scroll / `⌘+` `⌘-` | Smoothly zoom pin between `10%` and `500%` (smart double-tap toggles `100%` ↔ `200%`) |
| `⌘0` / `⌥⌘0` | Reset zoom to `100%` / reset opacity to `100%` |
| `⌥ + Scroll` | Adjust window opacity continuously for translucent overlay comparison |
| Drag pin (hold `⌃` to bypass) | Magnetically snap to screen safe margins and sibling pin edges or `8pt` gaps |
| `↑` `↓` `←` `→` (`+⇧` for 10pt) | Nudge focused pin window position by `1pt` or `10pt` |
| `⌘R` / `⇧⌘R` | Rotate image pin 90° clockwise / counter-clockwise losslessly (vector annotations co-rotate) |
| Double-click or `Space` | Collapse into a `34pt` floating mini capsule or expand back |
| `⌘E` | Re-enter vector annotation mode on an existing image pin |
| `⌘L` | Enable click-through mouse lock (unlock anytime from Menu Bar → Unlock All Click-Through Pins) |
| `⌘ + Drag` | Drag pinned image or text straight out as a PNG file / snippet into WeChat, Slack, Finder, or Keynote |
| `⌘C` / `⌘S` | Copy pin content to pasteboard / save as PNG |
| `ESC` | Close pin into the closed-pin archive stack (keeps last 20 pins with full vector layers for selective restore) |

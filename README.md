<img src="assets/icon.svg" width="64" height="64" alt="">

# PowerToys (macOS)

A lightweight, native macOS 27 (Apple Silicon) menu-bar suite of focused power-user utilities — inspired by Windows PowerToys, built with zero bloat and great defaults.

## Included Tools

### Screenshot (`⌘⇧7`)
Fast, native screen capture, annotation, offline OCR, and sticky pinning (inspired by Lightshot, Flameshot, and Shottr):
- **Global hotkey**: `⌘⇧7` (works with both `7` and `è` on French AZERTY via hardware keycode)
- **Instant frozen overlay**: zero zoom animation, auto-closes when swiping between Desktops, `+` crosshair cursor, live `W × H` pixel badge, drag-to-move & resize handles, and `←↑↓→` 1pt nudging (`Shift + Arrows` for 1pt resizing)
- **Liquid Glass floating toolbar** (`NSGlassEffectView`, no tool selected by default):
  - **Pen** (`P`), **Arrow** (`A`), **Line** (`L`), **Rectangle** (`R`), **Pixelate / Redact** (`B`), **Text** (`T`)
  - **Colors**: Red (`1`, default), Green (`2`), Blue (`3`), Black (`4`) — works on French AZERTY with or without Shift
  - **Hold `Shift`** while drawing Line/Arrow to snap to `0° / 45° / 90°`, or while drawing Rectangle/Pixelate for a square
  - **Scroll wheel / trackpad** adjusts stroke width (or pixelate block size) on the fly
  - **Interactive Text boxes**: starts at default size (`Arial 12pt`), hover for hand cursor to drag anywhere, resize handles dynamically fit font size & linebreaks, double-click to re-edit
  - **`⌘Z` / `⌘⇧Z`** Undo & Redo
- **Hold `⌘` to peek** export shortcuts (`⌘C Copy · ⌘S Save · ⌘O OCR · ⌘P Pin`):
  - **`⌘S`** → saves full-Retina PNG to `~/Downloads` and closes
  - **`⌘C`** → copies full-Retina PNG to clipboard and closes
  - **`⌘O`** (or `O`) → offline Apple Vision OCR (auto language detection) straight to clipboard and closes
  - **`⌘P`** → pins the cropped screenshot as an always-on-top floating window (drag to move, scroll to zoom, `⌘C`/`⌘S`, right-click for opacity, `Esc` or double-click to close)
- **Clean `Esc` hierarchy**:
  1. Typing in text box → commits text
  2. Tool selected → deselects tool
  3. Selection active → clears selection & annotations (back to full grey)
  4. Full grey → closes overlay

## First-Time Setup

1. **Create a local self-signed code signing certificate** (one-time, so macOS keeps permissions across rebuilds):
   ```bash
   ./scripts/setup-cert.sh
   ```
2. **Build, sign, install to `/Applications/PowerToys.app`, and launch**:
   ```bash
   ./scripts/build-and-install.sh --launch
   ```
3. Grant **Screen Recording** permission for **PowerToys** in **System Settings → Privacy & Security → Screen & System Audio Recording** when prompted on first capture, then quit and reopen PowerToys.

## Configuration

Auto-generated on first launch at `~/.config/powertoys/config.json` (migrates automatically from `~/.config/screenshot/config.json` if present):

```json
{
  "screenshot" : {
    "colors" : {
      "black" : "#000000",
      "blue" : "#007AFF",
      "green" : "#34C759",
      "red" : "#FF3B30"
    },
    "defaultColor" : "red",
    "dimOpacity" : 0.38,
    "filenamePrefix" : "Screenshot",
    "fontName" : "Arial",
    "fontSize" : 12,
    "pixelateBlockSize" : 12,
    "saveDirectory" : "~/Downloads",
    "shortcut" : {
      "key" : "7",
      "modifiers" : [
        "command",
        "shift"
      ]
    },
    "strokeWidth" : 3
  }
}
```

Changes reload automatically on next trigger (or immediately via **Reload Config** in the menu bar).

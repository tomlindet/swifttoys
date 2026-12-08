<img src="assets/icon.svg" width="64" height="64" alt="">

# SwiftToys

A lightweight, native macOS 27 (Apple Silicon) menu-bar suite of focused power-user utilities — inspired by Windows PowerToys, built in pure Swift / AppKit with Liquid Glass (`NSGlassEffectView`), zero bloat, and great defaults.

> [!NOTE]
> This is a personal project built with LLM-assisted development and shared as-is. No promises or guarantees are made regarding bug fixes, support, issues, or pull requests — feel free to fork and adapt it to your needs.

## Included Tools

### 1. Screenshot (`⌘⇧7`)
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

### 2. Clipboard Manager (`⌥⌘V`)
Fast, Spotlight-inspired Liquid Glass clipboard history that adapts automatically to macOS Light and Dark mode:
- Captures everything copied (text + screenshots/images) up to **50 items** (configurable), automatically ignoring password manager concealed entries
- **Unmodified `⌘C` / `⌘V`**: zero interference with standard copy/paste
- **Spotlight-style two-piece Liquid Glass UI (`⌥⌘V`)**:
  - Opens centered on the active display with a settle-in animation, **draggable anywhere**, remembers its last position across openings, and shows a subtle **`↺` reset-position button** in the footer whenever moved
  - **Floating Search Pill** with immediate type-to-filter and a compact **History / Pinned** switcher (`Tab` to toggle)
  - **`↑` / `↓`** to navigate, **`Enter`** or click to paste and bump back to the top of the stack
  - **Trims whitespace & pastes plain text by default**; hold **`⌥`** (`⌥Enter` / `⌥Click`) to paste raw untrimmed text
  - **Hover actions** on each row: **Pin** (*Permanent* / *1 Hour* / *Until Reboot* / *Unpin*) and **Delete** (`⌘⌫`)
  - Only permanent pins persist across reboots; unpinned history stays cleanly in memory
  - Displays a live **color swatch dot** on detected hex color entries (`#2563EB`)

### 3. Color Picker (`⌥⌘C`)
Instant frozen-screen pipette with sRGB color-managed accuracy on Display P3 screens:
- **`⌥⌘C`** freezes the screen (zero zoom) with a crisp **11×11 zoomed pixel-grid loupe** and live **HEX / RGB / HSL** readout (`← ↑ ↓ →` nudges by 1 exact pixel)
- **Click** (or `Enter`/`Space`) locks the color into a compact, adaptive Liquid Glass card
- **`⌘C`** (or `Enter`) copies **HEX** and closes; click any row (HEX / RGB / HSL) to copy that format; press **`P`** to re-pick; **`Esc`** or Desktop swipe closes

### 4. Password Helpers (customizable shortcuts)
Touch ID–gated encrypted password snippets with zero plaintext in `config.json`:
- **AES-256-GCM encrypted vault** at `~/.config/swifttoys/secrets.vault` (`0600`) with a single 256-bit master key stored in your **macOS Login Keychain**
- **Touch ID gate** with a configurable **30-second grace window** (automatically cleared on screen lock/sleep) and macOS password fallback
- **Concealed paste + clipboard auto-restore** (`currentHostOnly` blocks Universal Clipboard sync, privacy markers keep Clipboard History clean, restores previous clipboard ~350 ms later); optional **Direct Keystrokes** mode per password
- **Password Helpers…** menu bar window lets you add entries, record shortcuts (e.g. `F11`, `F12`, or modifier combos), set/update masked secrets, and delete entries — starts empty by default so no keys are grabbed until you configure one

### 5. Window Snap (`⌥⌘←`, `⌥⌘→`, `⌥⌘↑`, `⌥⌘F`, `⌃⌥⌘←/→`)
Lightweight Accessibility-based window snapping across single and multi-monitor setups:
- **`⌥⌘←`** / **`⌥⌘→`** → Snap Left / Right; repeat-press cycles **50% → 66% → 33%**
- **`⌥⌘↑`** & **`⌥⌘F`** → Maximize (respects menu bar & Dock)
- **`⌃⌥⌘→`** / **`⌃⌥⌘←`** → Throw focused window to the next / previous display (or next / previous macOS Desktop Space when using a single display)

### 6. Instant Text Extractor (`⌥⌘T`)
Zero-friction offline OCR straight to your clipboard (100% in-memory, never writes screenshots to disk):
- **`⌥⌘T`** freezes the active screen — drag any region and release to queue Apple Vision OCR (`en-US` + `fr-FR` by default, configurable, pre-warmed on the Neural Engine)
- Shows a spinning Liquid Glass HUD + live menu-bar active job badge while running, and supports queueing multiple extractions back-to-back (all results also land in Clipboard History)

### 7. Awake (Keep-Awake)
Prevent display/system sleep directly from the menu bar via IOKit `IOPMAssertion`:
- Choose **Indefinitely**, **30 Minutes**, **1 Hour**, or **2 Hours** from the **Awake** submenu (menu bar icon switches to a coffee cup while active and displays remaining time)

## Requirements

- **macOS 27.0+** (Apple Silicon — uses native `NSGlassEffectView` / `NSGlassEffectContainerView`)
- **Xcode / Swift 6** toolchain *(only required when building from source)*

## Installation

### Option 1: Download `.dmg` (GitHub Releases)

> [!IMPORTANT]
> Releases are **ad-hoc signed** (not notarized with a paid Apple Developer account). Installing from the `.dmg` requires:
> 1. **Authorizing the app in System Settings** (Gatekeeper will block first launch until you allow it), and
> 2. **Accepting all requested macOS permissions** (**Screen & System Audio Recording** and **Accessibility**) in **System Settings → Privacy & Security**.

1. Download the latest `SwiftToys-*-arm64.dmg` from [Releases](https://github.com/tomlindet/swifttoys/releases).
2. Open the `.dmg` and drag **SwiftToys.app** into **Applications**.
3. Authorize first launch using either method:
   - **System Settings**: Double-click **SwiftToys**, click **Done** on the warning, then open **System Settings → Privacy & Security** → scroll to the bottom → click **Open Anyway**.
   - **Terminal (fastest)**:
     ```bash
     xattr -dr com.apple.quarantine /Applications/SwiftToys.app
     ```
4. Accept all required permissions in **System Settings → Privacy & Security** (quit & reopen SwiftToys if prompted after enabling Screen Recording):
   - **Screen & System Audio Recording** → required for Screenshot, Color Picker, and Instant Text Extractor
   - **Accessibility** → required for Clipboard Manager auto-paste, Window Snap, and Password Helpers

> [!NOTE]
> With ad-hoc signed builds, macOS identifies the binary by its hash, so you may need to re-toggle Screen Recording / Accessibility (and click *Always Allow* for Keychain if using Password Helpers) after upgrading to a new `.dmg`. Building locally with `./scripts/setup-cert.sh` avoids this.

### Option 2: Build from Source
1. **Create a local self-signed code signing certificate** (one-time, so macOS keeps permissions across rebuilds):
   ```bash
   ./scripts/setup-cert.sh
   ```
2. **Build, sign, install to `/Applications/SwiftToys.app`, and launch**:
   ```bash
   ./scripts/build-and-install.sh --launch
   ```
3. To build a distributable ad-hoc signed `.dmg` yourself:
   ```bash
   ./scripts/package-dmg.sh 0.0.1
   ```

## Configuration

Auto-generated at `~/.config/swifttoys/config.json` (open via **Open Config…** in the menu bar, apply changes via **Reload Config**).

Every global shortcut is customizable in JSON — set `"shortcut": null` on any tool (or `"enabled": false` under `"windowManager"`) to disable its global hotkey while keeping it accessible from the menu bar.

```json
{
  "awake" : {
    "defaultDurationMinutes" : 60,
    "keepDisplayAwake" : true,
    "shortcut" : null
  },
  "clipboard" : {
    "ignoreConcealed" : true,
    "maxItems" : 50,
    "shortcut" : {
      "key" : "v",
      "modifiers" : [
        "command",
        "option"
      ]
    },
    "trimOnPaste" : true
  },
  "colorPicker" : {
    "includeHashPrefix" : true,
    "shortcut" : {
      "key" : "c",
      "modifiers" : [
        "command",
        "option"
      ]
    },
    "uppercaseHex" : true
  },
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
  },
  "secrets" : {
    "allowPasswordFallback" : true,
    "entries" : [],
    "touchIdGraceSeconds" : 30
  },
  "textExtractor" : {
    "dimOpacity" : 0.35,
    "fastMode" : false,
    "languages" : [
      "en-US",
      "fr-FR"
    ],
    "shortcut" : {
      "key" : "t",
      "modifiers" : [
        "command",
        "option"
      ]
    }
  },
  "windowManager" : {
    "bindings" : [
      {
        "action" : "leftHalf",
        "shortcut" : {
          "key" : "left",
          "modifiers" : [
            "option",
            "command"
          ]
        }
      },
      {
        "action" : "rightHalf",
        "shortcut" : {
          "key" : "right",
          "modifiers" : [
            "option",
            "command"
          ]
        }
      },
      {
        "action" : "maximize",
        "shortcut" : {
          "key" : "up",
          "modifiers" : [
            "option",
            "command"
          ]
        }
      },
      {
        "action" : "maximize",
        "shortcut" : {
          "key" : "f",
          "modifiers" : [
            "option",
            "command"
          ]
        }
      },
      {
        "action" : "nextDisplay",
        "shortcut" : {
          "key" : "right",
          "modifiers" : [
            "control",
            "option",
            "command"
          ]
        }
      },
      {
        "action" : "previousDisplay",
        "shortcut" : {
          "key" : "left",
          "modifiers" : [
            "control",
            "option",
            "command"
          ]
        }
      }
    ],
    "cycleFractions" : true,
    "enabled" : true
  }
}
```

## License

MIT — see [LICENSE](LICENSE).

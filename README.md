# PadPilot

A background macOS menu-bar utility for navigating coding agent sessions, switching windows and browser/terminal tabs, and firing custom shortcuts from a game controller — without stealing focus.

> Note: The macOS settings/HUD UI is currently in Simplified Chinese.

## Why PadPilot

When running multiple AI coding sessions across terminals, editors, and browsers, leaning back with a controller shouldn't require giving up fast window switching or voice dictation. PadPilot runs quietly as an `LSUIElement` accessory app, listens to `GameController` events in the background, and maps short taps, holds, double-taps, analog sticks, and radial menus to macOS Accessibility and `CGEvent` actions.

## Key Features

- **Background Gamepad Input**: Works with macOS `GameController`-compatible controllers (e.g. Xbox Wireless Controllers and X-Input mode pads) while remaining completely unfocused (`GCController.shouldMonitorBackgroundEvents = true`).
- **Per-Button Multi-Gesture Bindings**: Bind independent `tap`, `hold`, and `doubleTap` actions to any button (`hotkey`, `holdKey` for push-to-talk, `doubleTapModifier`, `activateWindow`, `cycleWindow`, `backToPrevious`, `pushWindow`, `bindWindow`, `radial`, `quickSelect`, `gotoNotification`, `toggleHud`, `mouseClick`, `shell`). Buttons without a `doubleTap` binding fire with zero tap delay.
- **Sticky Radial Menus**: Hold a trigger to open a non-activating radial overlay, flick the stick to latch a slice (releasing the stick back to center keeps your selection), and release to execute — or press **B** to cancel.
- **Window, Tab & Optional Orca Session Switching**:
  - Three-level Accessibility targeting: whole app, specific window (`title` regex), or specific tab (`tab` regex) inside multi-tab apps like Ghostty and Chromium browsers.
  - Built-in **Quick Switcher** (hold **LB / L1**) for browsing running apps and — optionally — local [Orca](https://github.com/stablyai/orca) (an AI coding workspace/terminal manager) sessions grouped by recent visits and project/workspace hierarchy, with live 2-second catalog refresh and optional creation of new terminal/agent sessions.
  - Persistent position memory (`~/.local/state/padpilot/position.json`) keeps cycling (**LB / RB**), radial jumps, and **back-to-previous** (hold **B**) in sync across restarts.
  - One-press window queueing (tap **RT / R2** to append the frontmost window; hold **RT / R2** to overwrite any of the 8 slots).
- **Click-Through Session Status HUD**: Optional corner overlay (`ignoresMouseEvents = true`) that detects running (`◐◓◑◒` / Braille spinners), idle (`✳`), and just-finished terminal sessions directly from raw tab/window titles — no hooks required.
- **Optional Agent Completion Hook**: `scripts/padpilot-notify.sh` drops atomic JSON events into `~/.local/state/padpilot/inbox/` and updates the terminal tab title, triggering haptic feedback + toast and letting **Select** jump straight to waiting sessions.
- **Control Panel & Live Hot-Reload YAML**: Record gamepad-to-keyboard bindings (including standalone modifiers like `Fn` or `Control`), tune stick cursor/scroll curves live, and inspect target health in the SwiftUI Control Panel. Surgical YAML writers preserve your comments in `~/.config/padpilot/config.yaml`, and invalid edits keep the last good config running.

## Requirements

- macOS 14.0+ (Sonoma or later)
- Swift 5.9+ (Xcode or Swift toolchain)
- Accessibility permission (`System Settings → Privacy & Security → Accessibility`) for window/tab switching and `CGEvent` keyboard/mouse synthesis
- A macOS `GameController`-compatible gamepad (Xbox / X-Input mode)

## Build, Run & Test

```bash
# Build from source
swift build

# Run unit tests (PadPilotCore pure-logic test suite)
swift test

# Package into dist/PadPilot.app (ad-hoc signed by default)
./package-app.sh

# Package, install to /Applications (or ~/Applications), and launch
./package-app.sh --install --run
```

> **Tip on macOS Accessibility permissions**: TCC binds grants to the app's bundle ID and signing certificate. Ad-hoc signing (`CODESIGN_IDENTITY="-"`) changes the binary's `cdhash` on every rebuild, which resets the Accessibility grant. For persistent permissions across rebuilds, create a self-signed **Code Signing** certificate in Keychain Access (e.g. `PadPilot Dev`) and build with:
>
> ```bash
> CODESIGN_IDENTITY="PadPilot Dev" ./package-app.sh --install --run
> ```

### Validate Config Without Launching GUI

```bash
.build/debug/PadPilot --check-config
```

## Default Controls

| Control | Tap | Hold |
|---|---|---|
| **LB / L1** | Previous favorite target | Open Quick Switcher |
| **RB / R1** | Next favorite target | Open `actions` radial menu |
| **A** | Return (`↩`) | — |
| **B** | Escape (`⎋`) | Jump back to previous target |
| **X** | Voice input trigger (`Fn`) | — |
| **Y** | Copy (`⌘C`) | Paste (`⌘V`) |
| **LT / L2** | Submit (`⌘↩`) | — |
| **RT / R2** | Queue frontmost window | Open 8-slot `bind` radial menu |
| **D-Pad** | Arrow keys | — |
| **Left / Right Sticks** | Cursor movement & scrolling (swappable in Settings; left stick selects radial slices) | — |
| **L3 / R3** | Left / Right mouse click | — |
| **Menu (Start)** | Open Control Panel | Toggle Session Status HUD |
| **View (Select)** | Jump to most recently finished session | Open `waiting` radial menu |

## Configuration

On first launch, PadPilot creates `~/.config/padpilot/config.yaml` and hot-reloads it on every save:

```yaml
bindings:
  a: { action: hotkey, keys: "return" }
  x: { action: hotkey, keys: "fn" }              # toggle dictation
  l2:
    tap:  { action: hotkey, keys: "cmd+return" }
    hold: { action: holdKey, keys: "fn" }        # push-to-talk dictation

menus:
  windows:
    - { label: "Ghostty", app: "com.mitchellh.ghostty" }
    - { label: "Chrome",  app: "com.google.Chrome" }

hud:
  enabled: false
  corner: topRight      # topLeft | topRight | bottomLeft | bottomRight
  refreshMs: 2000
```

### Optional Agent Stop Hook

To notify PadPilot when a coding agent (such as Claude Code) finishes a turn, point your Stop hook at `scripts/padpilot-notify.sh`:

```json
{
  "hooks": {
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "/path/to/padpilot/scripts/padpilot-notify.sh"
          }
        ]
      }
    ]
  }
}
```

## Architecture

```text
Sources/PadPilotCore/   Pure Swift logic (Yams only, zero system frameworks)
  PadEvent.swift        Normalized controller events
  Action.swift          Action & target models
  Config.swift          Config schema and built-in bind menu generation
  ConfigLoader.swift    Strict YAML parser & validator
  Router.swift          Gesture routing, dwell selection & radial state machine
  SessionCatalog.swift  Grouped session catalog & recent-visit ordering
  SessionStatus.swift   Title spinner/idle detector & session tracker
  TitleNormalizer.swift Status-glyph stripping & Chromium tab-title cleanup
  *Writer.swift         Surgical comment-preserving YAML writers

Sources/PadPilot/       macOS AppKit / GameController / AX / SwiftUI layer
  InputSource.swift     GameController monitor, 120 Hz stick polling & gestures
  Actuator.swift        CGEvent synthesis, window switching & notifications
  WindowResolver.swift  AX window/tab discovery, verification & availability
  OrcaCLI.swift         Optional Orca CLI process bridge
  Overlay/              Control Panel, Quick Switcher, Radial Menu & HUD

Tests/PadPilotCoreTests/ Unit tests for PadPilotCore
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for detailed macOS platform notes (GameController background monitoring, modifier `flagsChanged` synthesis, AX tab addressing, and TCC signing).

## Diagnostics

Logs are written to `~/Library/Logs/PadPilot.log` (each line tagged with `#pid`). To test window targeting without a controller attached:

```bash
PADPILOT_TEST_TARGET="Ghostty" /Applications/PadPilot.app/Contents/MacOS/PadPilot
```

## License

MIT License — see [LICENSE](LICENSE).

# Architecture & macOS Platform Notes

## Layered Design

PadPilot is split into two SwiftPM targets so gesture routing, configuration parsing, and session state can be exhaustively unit-tested without macOS GUI or Accessibility permissions:

```text
Gamepad (GameController.framework)
  -> InputSource (Sources/PadPilot/InputSource.swift)
       deadzone, 120 Hz stick polling, tap/hold/doubleTap detection
  -> PadEvent (Sources/PadPilotCore/PadEvent.swift)
  -> Router (Sources/PadPilotCore/Router.swift)
       pure state machine for radial menus, dwell selection, gesture routing
  -> Action (Sources/PadPilotCore/Action.swift)
  -> Actuator (Sources/PadPilot/Actuator.swift)
       |- CGEvent: hotkeys, modifier flags, cursor motion, scroll, clicks
       |- Accessibility (AX): window & tab discovery, verification, raising
       |- OrcaCLI: optional terminal session discovery, switching, creation
       `- Writers (MenuWriter, BindingWriter, InputWriter, HUDWriter):
            surgical YAML edits that preserve comments and formatting
```

- **`PadPilotCore`** imports only `Foundation` and `Yams` — zero AppKit, CoreGraphics, or GameController dependencies.
- **`PadPilot`** binds the core state machine to macOS frameworks (`GameController`, `ApplicationServices`, `AppKit`, `SwiftUI`).

## External State

Runtime state lives outside the `.app` bundle so rebuilds never reset user configuration:

| Artifact | Location |
|---|---|
| Configuration (source of truth) | `~/.config/padpilot/config.yaml` |
| Position history (current / previous target) | `~/.local/state/padpilot/position.json` |
| Recent session visits | `~/.local/state/padpilot/recent-sessions.json` |
| Hook notification inbox | `~/.local/state/padpilot/inbox/` |
| Log file (with `#pid` tags) | `~/Library/Logs/PadPilot.log` |
| Single-instance lock | `~/Library/Caches/dev.evan.padpilot.lock` |

## Key macOS Platform Findings

### Background Gamepad Input (`GameController`)
- Setting `GCController.shouldMonitorBackgroundEvents = true` is required for an `LSUIElement` / `.accessory` app to receive controller events while unfocused. Without it, event delivery silently drops to zero.
- `GameController` seizes HID devices, so `IOHIDManager` callbacks cannot run reliably alongside it.
- Analog sticks are polled via a 120 Hz `Timer` scheduled in `.common` run-loop mode rather than relying solely on `valueChangedHandler`, because holding a stick steady produces no value-change callbacks.
- Tap-only buttons execute on `holdBegan` (and ignore `holdEnded`) so slightly longer presses above `holdMs` are never silently swallowed.

### Keyboard Synthesis (`CGEvent`)
- Standalone modifier keys (`Fn`, `Control`, `Option`, `Shift`, `Command`) must be synthesized as `.flagsChanged` events (with `.maskSecondaryFn` for `Fn`), not `.keyDown` / `.keyUp`.
- Push-to-talk dictation requires keeping the key held across the gamepad hold duration (`holdKey` split into `keyDownOnly` / `keyUpOnly`), whereas toggle dictation sends a single key press.

### Window & Tab Addressing (`Accessibility`)
- Multi-tab apps such as Ghostty and Chromium expose multiple tabs under a single `AXWindow` whose window title does not always match the active tab. PadPilot traverses `AXTabGroup` -> `AXRadioButton` / `AXTabButton` and falls back from `AXTitle` to `AXDescription` (required for Chromium tabs, stripping live memory-usage suffixes via `TitleNormalizer.chromiumTabTitle`).
- Windows are filtered with `AXStandardWindow` so invisible helper/overlay widgets are skipped. If an app is running with zero open windows, PadPilot triggers a reopen.
- Tab targets verify tab existence before raising the window, so a stale target never pulls focus onto an unrelated tab.
- Terminal titles emitted by coding agents often start with animated spinner glyphs (`◐◓◑◒`, Braille spinners) or idle markers (`✳`). `TitleNormalizer` strips known status glyphs before regex matching, while `SessionStatus` inspects the raw prefix to power the click-through Session HUD.

### Permissions, Signing & Single Instance
- PadPilot requires only **Accessibility** permission (used by AX window addressing and `CGEvent` synthesis); `GameController` does not require Input Monitoring.
- macOS TCC binds Accessibility grants to the bundle identifier + signing certificate identity. Ad-hoc signing (`CODESIGN_IDENTITY="-"`) changes `cdhash` on every rebuild, requiring re-authorization. For daily development, create a local self-signed Code Signing certificate and pass `CODESIGN_IDENTITY="<cert name>"` to `./package-app.sh`.
- `SingleInstance` uses an `flock` file lock in addition to `NSRunningApplication` bundle ID lookup so bare `.build/.../PadPilot` binaries cannot race with an installed `.app` bundle and duplicate gamepad events.

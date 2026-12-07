# TouchBridge — Project & Engineering Context

Concise reference of design decisions, hardware-verified macOS invariants, and development workflows so future iterations start with full context.

## Product Scope

- **Primary Target:** Rebelle 8 (`com.escapemotions.rebelle*`) on Apple Silicon macOS (deployment target macOS 15.0+, developed & verified on macOS 27.2.1 / Swift 6.4).
- **Hardware Target:** Apple Magic Trackpad (non-dominant hand, external `30×22` sensor) paired with a pen display (tested with Huion Kamvas 16 Gen 3). Works identically with a Kamvas Pro 19 paired with a Magic Trackpad.
- **Intentionally Scoped to Rebelle:** Native macOS Cocoa/Metal creative apps (e.g. Affinity) already have smooth built-in trackpad handling and remain in zero-overhead `PASS-THROUGH`.

## Module Architecture

- `Sources/CMultitouchBridge/` — Minimal C ABI header (`MTTouch`, `MTVector`, `MTPoint`, `MTTouchState`) guaranteeing exact C struct layout when dynamically loading `/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport`. Zero third-party Swift packages.
- `Sources/TouchBridgeCore/` — Pure Swift 6, `Sendable`, hardware-independent library (`Config.swift`, `TouchTypes.swift`, `GestureStateMachine.swift`). 100% unit-tested via Swift Testing (`Tests/TouchBridgeCoreTests/`).
- `Sources/TouchBridgeRuntime/` — Shared macOS runtime (`TrackpadDeviceManager`, `EventTapController`, `EventSynthesizer`, `KeyCodeMap`, `ConfigWatcher`, `BridgeEngine`) powering both the CLI and the Menu Bar app.
- `Sources/touchbridge/` — Headless CLI executable (`--debug`, `--dry-run`, `--no-suppress`, `--device`, `--list-devices`, `--check-permissions`, `--write-default-config`).
- `Sources/TouchBridgeApp/` — Native SwiftUI `MenuBarExtra` (`.window`) app (`LSUIElement = true`, no Dock icon) + `--render-screenshots <dir>` helper for generating 2× Retina README screenshots.

## Critical Hardware & macOS Invariants (Do Not Regress)

1. **Use `MTDeviceCreateList()` + `MTDeviceIsBuiltIn()`, never `MTDeviceCreateDefault()`:**
   On MacBooks with an external Magic Trackpad connected, `MTDeviceCreateDefault()` only attaches to the built-in trackpad and silently ignores the external Magic Trackpad.
2. **Track contacts by `touch.pathIndex`, never `touch.fingerID`:**
   External Magic Trackpad firmware (`family 129`) dynamically reclassifies `fingerID` mid-gesture and can swap IDs between fingers, causing instant 180° rotation jumps and spurious `finger-id-change` drops. `pathIndex` is the stable hardware contact slot ID. Keep the `>45°` single-frame angular spike guard in `GestureStateMachine`.
3. **Trackpad Y-up vs. Screen Y-down:**
   `MultitouchSupport` normalized `y` increases bottom-to-top (`0` = bottom, `1` = top), while CoreGraphics screen `y` increases top-to-bottom. Pan negates `dy` (`signY = invertPanY ? 1.0 : -1.0`).
4. **Rotate Default is `horizontal`:**
   Horizontal `R + drag` (`rotateStyle: .horizontal`) paired with `pathIndex` tracking feels significantly smoother and more responsive in Rebelle 8 than circular orbital dragging (retained as an optional setting in `Advanced`).
5. **Stylus Hover Suppression vs. Stylus Click Safety:**
   - While 2-finger Pan/Zoom/Rotate or 1-finger Edge Sliders are active, `EventTapController` suppresses **all** `mouseMoved` (including 200Hz Huion `tabletPoint` hover packets) and `tabletPointer` events so the hovering stylus does not yank the synthetic drag back to the pen coordinate.
   - Real stylus clicks (`leftMouseDown`/`rightMouseDown`/`otherMouseDown`) are **never** suppressed—they immediately abort 2-finger drags so strokes are never interrupted.
   - **Exception — 3-Finger Hold Modifier:** While holding 3 fingers for a temporary keyboard modifier (`⌥` Eyedropper, `⇧` Shift, `E` Eraser), `shouldSuppressNativeEvents` stays `false` and `notifyPenConflict()` does **not** cancel the hold so the artist can tap/draw with the stylus simultaneously.
6. **Synthetic Event Tagging & Stuck-Key Safety:**
   Every synthesized `CGEvent` sets `.eventSourceUserData = SyntheticEventTag.magic` (`0x5442_5247_5442_0001`), and `EventTapController` passes tagged events straight through to avoid feedback loops. `EventSynthesizer.emergencyReleaseAll()` releases held mouse buttons, `Space`/`Z`/`R`, and held 3F modifier keys on finger lift, focus loss, `SIGINT`/`SIGTERM`, and watchdog timeout.
7. **macOS `MenuBarExtra` SwiftUI Layout:**
   A `ScrollView` inside `MenuBarExtra(.window)` collapses to `0px` if only given `maxHeight`; always give it an explicit `height` (currently `360`).
8. **macOS TCC & Ad-Hoc Signing (`codesign -s -`):**
   Every local rebuild changes the ad-hoc CDHash, which invalidates macOS Privacy entries (`Input Monitoring` + `Device Control and Data Access` / `Accessibility`) until the user removes (`−`) and re-adds (`+`) `/Applications/TouchBridge.app` and relaunches.

## Build, Test & Release Commands

```bash
# Run all Swift Testing unit tests (20 tests)
swift test

# Build & ad-hoc sign dist/TouchBridge.app and .build/release/touchbridge
./scripts/build-app.sh

# Install and launch Menu Bar app
pkill -x TouchBridge || true
rm -rf /Applications/TouchBridge.app && cp -R dist/TouchBridge.app /Applications/TouchBridge.app
open /Applications/TouchBridge.app

# Re-render crisp 2x Retina README screenshots from the live SwiftUI views
swift build --product TouchBridgeApp
.build/debug/TouchBridgeApp --render-screenshots assets
```

## Config Location

- User config: `~/.config/rebelle-touch/config.json` (watched via both file & parent-directory `DispatchSource` + `SIGUSR1` hot-reload).
- Launch at Login plist (optional): `~/Library/LaunchAgents/com.touchbridge.app.plist`.

## Potential Future Enhancements (Deferred)

- Direct USB HID touch parsing (`IOHIDManager` / `kHIDPage_Digitizer`) to feed third-party capacitive pen displays (such as Huion Kamvas Pro 19 glass) directly into `TouchBridgeCore`.
- Per-app profiles (e.g., native 2-finger pass-through + TouchBridge edge sliders/taps in Affinity).
- Optional local Keychain code-signing certificate support in `scripts/build-app.sh` so macOS TCC permissions persist across local rebuilds.

<p align="center">
  <img src="assets/AppIcon-1024.png" width="128" height="128" alt="TouchBridge Icon" />
</p>

<h1 align="center">TouchBridge</h1>

<p align="center">
  <strong>Low-latency multi-touch gesture &amp; tap shortcut bridge for Rebelle on macOS.</strong><br/>
  Pair an Apple Magic Trackpad (non-dominant hand) with a pen display (e.g. Huion Kamvas 16 Gen 3) for smooth, deterministic canvas Pan, Zoom, Rotate, and multi-finger tap shortcuts.
</p>

<p align="center">
  <img src="assets/screenshot-gestures.png" width="265" alt="TouchBridge Menu Bar UI — Gestures Tab" />
  &nbsp;
  <img src="assets/screenshot-taps.png" width="265" alt="TouchBridge Menu Bar UI — Taps Tab" />
  &nbsp;
  <img src="assets/screenshot-painting.png" width="265" alt="TouchBridge Menu Bar UI — Painting Tab" />
</p>

---

## Why TouchBridge Exists (Problems & How It Solves Them)

Painting in **Rebelle** on macOS with a pen display in your drawing hand and an **Apple Magic Trackpad** in your non-dominant hand should feel as fluid as Procreate on an iPad. Out of the box on macOS, it doesn't:

| Problem on macOS + Rebelle | How TouchBridge Solves It |
| --- | --- |
| **Choppy scroll-zoom instead of panning** — 2-finger scrolling triggers stepped zoom rather than smooth canvas panning. | Intercepts and swallows native `scrollWheel` events inside Rebelle via `CGEventTap`, then translates raw 2-finger centroid movement directly into deterministic `Space` + mouse drag. |
| **Laggy / conflicting native gestures** — macOS magnify & rotate events lag and fight Rebelle's touch handler. | Swallows raw macOS gesture events (`CGEventType` `29`/`30`) while 2 fingers touch the trackpad and synthesizes smooth continuous `Z` + drag (Zoom) and `R` + drag (Rotate) with configurable deadzones and dominant-axis locking. |
| **Pen-hover collisions on pen displays** — A hovering Huion Kamvas stylus streams ~200Hz `mouseMoved` (`tabletPoint`) packets that snap drags back to the hovering pen. | Temporarily suppresses `mouseMoved` and `tabletPointer` hover packets *only* while 2 fingers are actively gesturing on the trackpad—while never suppressing real stylus clicks (`leftMouseDown`), so touching your nib down immediately cancels the gesture and starts drawing. |
| **External Magic Trackpad ignored on MacBooks** — Standard `MTDeviceCreateDefault()` wrappers only attach to a MacBook's built-in trackpad. | Dynamically calls `MTDeviceCreateList()` + `MTDeviceIsBuiltIn()` in `MultitouchSupport.framework` so you can target your **external Magic Trackpad** (`external`), `all`, or `builtin`. |
| **No multi-finger tap shortcuts** — No native way to map Procreate-style taps on a Magic Trackpad. | Tracks full `0 → peak(2/3/4) → 0` tap lifecycles within configurable time/movement thresholds to fire single shortcuts (`⌘Z`, `⇧⌘Z`, `⌥⌘0`, etc.) or two-key toggles (`E ↔ B` Eraser/Brush, `E ↔ P` Eraser/Pencil). |
| **Risk of stuck modifier keys or leaking into other apps** — Synthesizing `Space`/`Z`/`R` can break typing in other apps if not strictly scoped. | Monitors `NSWorkspace` frontmost app (`com.escapemotions.rebelle*`), passes all events through untouched outside Rebelle, tags synthetic events to prevent feedback loops, and auto-releases held inputs on finger lift, focus loss, pen click, `Ctrl+C`, or Bluetooth disconnect timeout. |

---

## Requirements & Dependencies

- **macOS Version:**
  - Deployment target: **macOS 15.0+** (Sequoia and newer).
  - Developed and verified on **Apple Silicon running macOS 27.2.1** (Swift 6.4).
  - *Note on the Touch API:* Raw finger coordinates come from Apple's private `/System/Library/PrivateFrameworks/MultitouchSupport.framework` (present across macOS 10.6–27). Because it is a private system framework, **App Sandbox must remain disabled**, and future macOS releases could theoretically alter its internal symbols or `MTTouch` struct layout.
- **External Swift Package Dependencies:** **None (0 third-party packages).**
  - Originally prototyped with `OpenMultitouchSupport`, then replaced with a lightweight C ABI header ([`CMultitouchBridge.h`](Sources/CMultitouchBridge/include/CMultitouchBridge.h)) + `dlopen` loader in [`TrackpadDeviceManager.swift`](Sources/TouchBridgeRuntime/TrackpadDeviceManager.swift) to gain multi-device `MTDeviceCreateList()` support and stable `pathIndex` contact tracking.
- **Apple System Frameworks Used:**
  - `MultitouchSupport.framework` *(private, dynamically loaded at runtime via `dlopen`)*
  - `CoreGraphics` (`CGEventTap`, `CGEvent` synthesis, cursor warping)
  - `AppKit` (`NSWorkspace` frontmost app detection, `NSApplication`)
  - `SwiftUI` (`MenuBarExtra` popover UI)
  - `ApplicationServices` (`AXIsProcessTrusted` permission checks)
- **Hardware:** Apple Magic Trackpad (Bluetooth/USB) and/or built-in MacBook trackpad; optional pen display (tested with Huion Kamvas 16 Gen 3).
- **Build Toolchain:** Xcode / Swift 6.0+ toolchain (`swift build`, `codesign`).
- **macOS Permissions:** **Input Monitoring** and **Accessibility** *(listed as **Device Control and Data Access** on macOS 27)*.

---

## How It Works (Architecture & Engineering Process)

TouchBridge is written in **Swift 6** and split into four focused modules:

```text
Apple Magic Trackpad (raw 30×22 sensor frames)
        │
        ▼  MTDeviceCreateList() + MTRegisterContactFrameCallback()
[TouchBridgeRuntime] TrackpadDeviceManager   (stable `pathIndex` contact IDs)
        │
        ▼  TouchPoint frames
[TouchBridgeCore]    GestureStateMachine     (pure, unit-tested state machine)
        │              • Deadzones + dominant-axis locking (Pan / Zoom / Rotate)
        │              • ±180° angle unwrapping + >45° spike guard
        │              • Quick-Pinch Snap-to-Fit + 1F Edge Sliders (Brush Size)
        │              • Staggered 2F/3F/4F taps, 4 Corner Tap Pads, & 3F Hold Modifiers
        │              • Pen-conflict & focus-loss auto-release
        ▼  BridgeAction (.beginGesture / .drag / .triggerTap / .triggerStepKey / .beginHoldModifier)
[TouchBridgeRuntime] EventSynthesizer        (Space / Z / R + drag, key combos)
        │              • Subpixel accumulation + screen-edge re-anchor
        │              • Cursor restore on release + magic event tag
        ▼
[TouchBridgeRuntime] EventTapController      (dedicated .userInteractive CFRunLoop)
                       • Zero-overhead pass-through outside Rebelle
                       • Suppresses native scrollWheel, gesture(29/30), & hover jitter
                       • Never suppresses real stylus clicks (instant draw takeover)
```

### Real-World macOS Lessons Baked Into the Design

Building and testing this live on Apple Silicon (macOS 27) with a MacBook Pro + external Magic Trackpad + Huion Kamvas 16 (Gen 3) surfaced several subtle hardware/OS quirks that TouchBridge explicitly handles:

- **External Magic Trackpad vs. Built-in Trackpad (`MTDeviceCreateList`):** Wrappers that rely on `MTDeviceCreateDefault()` only attach to a MacBook's built-in trackpad and ignore an external Magic Trackpad. TouchBridge dynamically loads `MultitouchSupport.framework` (`CMultitouchBridge`) and calls `MTDeviceCreateList()` + `MTDeviceIsBuiltIn()` so you can target your **external Magic Trackpad** specifically (`external`), `all`, or `builtin`.
- **Stable Finger Tracking (`pathIndex` vs. `fingerID`):** External Magic Trackpad firmware dynamically reclassifies `touch.fingerID` (its thumb/index/middle guess) mid-gesture and can swap IDs between fingers, causing sudden 180° rotation jumps. TouchBridge tracks `touch.pathIndex` (the stable physical transducer slot ID) plus a >45° single-frame spike guard.
- **Hovering Stylus Coexistence:** While 2 fingers are actively gesturing on the Magic Trackpad, TouchBridge temporarily suppresses both trackpad `mouseMoved` jitter and ~200Hz hovering stylus `tabletPointer` / `mouseMoved` packets so Rebelle doesn't snap the drag back to the hovering pen. Real stylus clicks (`leftMouseDown`) are *never* suppressed—touching your nib to the screen immediately aborts the gesture and starts your stroke.
- **Feedback-Loop & Stuck-Key Safety:** Every synthesized `CGEvent` is tagged via `.eventSourceUserData` so our own `CGEventTap` passes it straight through. Held keys (`Space`, `Z`, `R`) and mouse states are automatically released on finger lift, app focus loss, pen click, `SIGINT`/`SIGTERM`, and a stale-frame watchdog (in case Bluetooth drops mid-gesture).

---

## Features

- **Native macOS Menu Bar App (`TouchBridge.app`)** — lightweight SwiftUI popover (`LSUIElement`, no Dock icon):
  - Live status badge (`Active in Rebelle`, `Standby`, `Paused`) + master Enable/Pause toggle.
  - **Gestures tab:** Live sliders for Pan, Zoom, and Rotate sensitivity & deadzones, plus Lock Single Gesture, Invert Zoom/Rotate, and Restore Cursor toggles.
  - **Taps tab:** Assign presets or custom shortcuts/toggles to **2-Finger Tap**, **3-Finger Tap**, **4-Finger Tap**, and **4 Trackpad Corner Tap Pads** (1-finger invisible ExpressKeys in the 4 corners of your Magic Trackpad):
    - Default **2-Finger Tap:** Toggle Eraser ↔ Brush (`E` ↔ `B`)
    - Default **3-Finger Tap:** Undo (`⌘Z`)
    - Default **4-Finger Tap:** Redo (`⇧⌘Z`)
    - Default **Corners:** Top-Left Flip Horizontal (`H`), Top-Right Hide Panels (`Tab`), Bottom-Left Reset Rotation (`⌥⌘0`), Bottom-Right Fit Screen (`⌘0`)
  - **Painting tab:**
    - **Trackpad Edge Sliders:** 1-finger vertical scrub along the left/right edges (Left default: **Brush Size `[` / `]`**; Right: customizable/disabled).
    - **Quick-Pinch Snap-to-Fit:** Fast Procreate-style inward 2-finger pinch flick triggers **Fit Screen (`⌘0`) + Reset Rotation (`⌥⌘0`)** without affecting normal slow zooming.
    - **3-Finger Hold Temporary Modifier:** Quick 3-finger tap still triggers Undo, while holding 3 fingers (`≥ 260ms`) holds **Eyedropper (`⌥ Option`)**, **Temporary Eraser (`E`)**, or **Straight-Line (`⇧ Shift`)** *while* you pick/draw with your Kamvas pen—releasing cleanly the instant you lift.
  - **Advanced tab:** Trackpad filter (`External Magic Trackpad` / `All` / `Built-in`), Rotate drag style, Pan axis inversion, detected trackpads list, and **Launch at Login**.
- **Headless CLI (`touchbridge`)** — shares the exact same `TouchBridgeRuntime` engine and `~/.config/rebelle-touch/config.json` (with automatic file-watch + `SIGUSR1` hot-reload and `--debug` telemetry).
- **Zero External Dependencies** — pure Swift 6 + macOS system frameworks (`AppKit`, `SwiftUI`, `CoreGraphics`, `ApplicationServices`, `MultitouchSupport`).

---

## Default Gesture Map (Rebelle 8)

All shortcuts, toggles, sensitivities, and deadzones are live-configurable from the Menu Bar UI or `~/.config/rebelle-touch/config.json`:

| Gesture | Default Action | Works With Pen Down? |
| --- | --- | --- |
| **2-Finger Drag** | Pan Canvas (`Space` + drag) | Yields while nib is pressed *(stroke safety)* |
| **2-Finger Pinch / Spread** | Continuous Zoom (`Z` + drag) | Yields while nib is pressed *(stroke safety)* |
| **2-Finger Twist** | Rotate Canvas (`R` + drag) | Yields while nib is pressed *(stroke safety)* |
| **Fast 2-Finger Pinch Flick** | Quick-Pinch Snap (`⌘0` + `⌥⌘0`) | Yields while nib is pressed |
| **Left Edge 1-Finger Vertical Slide** | Brush Size (`]` up / `[` down) | Yields while nib is pressed |
| **2-Finger Tap** | Toggle Eraser ↔ Brush (`E` ↔ `B`) | Yields while nib is pressed |
| **3-Finger Tap** (`< 240ms`) | Undo (`⌘Z`) | Yields while nib is pressed |
| **4-Finger Tap** (`< 240ms`) | Redo (`⇧⌘Z`) | Yields while nib is pressed |
| **3-Finger Hold** (`≥ 260ms`) | Temporary Eyedropper (Hold `⌥ Option`) | **Yes — pick/draw simultaneously with stylus** |
| **4 Corner Tap Pads** *(1-Finger)* | TL `H` Flip · TR `Tab` Panels · BL `⌥⌘0` Reset Rot · BR `⌘0` Fit | Yields while nib is pressed |

> **Pen + Trackpad Coexistence Note:** Because macOS shares a single system pointer, mouse-drag gestures (Pan/Zoom/Rotate) intentionally pause whenever your stylus nib is actively pressing down so a brush stroke is never interrupted. Keyboard-only hold modifiers (**3-Finger Hold** for `⌥` Eyedropper, `⇧` Straight Line, or `E` Temporary Eraser) work *simultaneously* while tapping or drawing with your pen!

---

## Installation & Setup

### 1. Build & Package

Requires macOS 15+ and Xcode / Swift 6 toolchain.

```bash
git clone https://github.com/childreth/touchbridge.git
cd touchbridge

# Build & ad-hoc sign both TouchBridge.app and the CLI binary
./scripts/build-app.sh

# Install to /Applications and launch
cp -R dist/TouchBridge.app /Applications/
open /Applications/TouchBridge.app
```

### 2. Grant macOS Permissions

Enable **TouchBridge** (`/Applications/TouchBridge.app`) — or your terminal app if running the headless CLI — in **both** panes under **System Settings → Privacy & Security**:

1. **Device Control and Data Access** *(labeled **Accessibility** on earlier macOS versions)*
2. **Input Monitoring**

> **Tip after rebuilding:** Because local builds are ad-hoc signed (`codesign -s -`), rebuilding changes the binary's signature hash. If System Settings already shows `TouchBridge` checked after a rebuild/move, select it, click **`−`** to remove the stale entry, click **`+`** to re-add `/Applications/TouchBridge.app`, and click **Relaunch** in the TouchBridge Menu Bar popover.

### 3. Recommended Rebelle Preferences

- **Rebelle → Preferences → Tablet:** **Uncheck `Enable touch`** so Rebelle's native trackpad handler never conflicts with TouchBridge.
- **Rebelle → Preferences → General → Canvas:** Check **`Zoom at cursor`** for natural pinch-to-zoom at your pen hover location.

---

## Tuning Guide: Deadzone vs. Sensitivity

All changes made in the Menu Bar popover or `~/.config/rebelle-touch/config.json` take effect **live** with no restart required:

- **Deadzone** = *how far your fingers must move before the gesture locks in.*
  - Raise a gesture's deadzone if it triggers by mistake (e.g., if Pan steals Rotate, raise `panDeadzone` or lower `rotateDeadzoneDegrees`).
- **Sensitivity** = *how fast/far the canvas moves once the gesture is active.*
  - Lower for finer precision; raise for faster travel across large canvases.

See [`config.example.json`](config.example.json) for all available configuration fields and defaults.

---

## CLI Usage

```bash
# List detected Apple multitouch trackpads (built-in vs. external Magic Trackpad)
.build/release/touchbridge --list-devices

# Check Accessibility / Input Monitoring permissions for your host terminal
.build/release/touchbridge --check-permissions

# Write default config to ~/.config/rebelle-touch/config.json
.build/release/touchbridge --write-default-config

# Run headless with live debug telemetry targeting the external Magic Trackpad
.build/release/touchbridge --debug --device external

# Safe dry-run (telemetry & native event suppression without synthesizing keys/drags)
.build/release/touchbridge --debug --dry-run
```

---

## Testing

Core gesture classification, angle unwrapping, deadzones, spike guards, pen-conflict safety, watchdog timeout, and multi-finger tap/toggle detection are covered by Swift Testing unit tests:

```bash
swift test
```

---

## Bonus Troubleshooting: Rebelle 8 Hanging on Startup with a Huion Display

If you previously used a Wacom tablet on the same Mac and Rebelle 8 hangs for ~45 seconds on startup or quit, check for leftover `/Library/Frameworks/WacomMultiTouch.framework` (Wacom's official uninstaller often leaves it behind, causing Rebelle to block inside `CFMessagePortSendRequest` waiting on a dead Wacom driver port). Removing `/Library/Frameworks/WacomMultiTouch.framework` and any leftover `/Library/LaunchAgents/com.wacom.*` / `/Library/LaunchDaemons/com.wacom.*` plists (then rebooting once) resolves the hang.

---

## Scope, Hardware Notes & Future Ideas

- **Focused on Rebelle:** TouchBridge intentionally targets Rebelle (`com.escapemotions.rebelle*`) and stays in `PASS-THROUGH` in every other app—native macOS Metal/Cocoa creative apps (like Affinity) already offer smooth built-in trackpad navigation.
- **Touch Pen Displays (e.g. Huion Kamvas Pro 19):** Works out of the box when paired with a Magic Trackpad (flip the display's side touch switch off if you want to avoid palm hits). Direct reading of third-party USB touchscreens isn't built in yet because `MultitouchSupport.framework` only exposes Apple trackpads, though `TouchBridgeCore` is hardware-agnostic and could accept a future `IOHIDManager` USB digitizer backend.
- **Developer Context:** See [`CONTEXT.md`](CONTEXT.md) for architecture notes, verified macOS/hardware invariants, and screenshot/build commands.


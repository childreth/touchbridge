<p align="center">
  <img src="assets/AppIcon-1024.png" width="128" height="128" alt="TouchBridge Icon" />
</p>

<h1 align="center">TouchBridge</h1>

<p align="center">
  <strong>Low-latency multi-touch gesture &amp; tap shortcut bridge for Rebelle on macOS.</strong><br/>
  Pair an Apple Magic Trackpad (non-dominant hand) with a pen display (e.g. Huion Kamvas 16 Gen 3) for smooth, deterministic canvas Pan, Zoom, Rotate, and multi-finger tap shortcuts.
</p>

---

## Why TouchBridge Exists (The Problem It Solves)

Painting in **Rebelle** on macOS with a pen display in your drawing hand and an **Apple Magic Trackpad** in your non-dominant hand should feel as fluid as Procreate on an iPad. Out of the box on macOS, it doesn't:

1. **Choppy scroll-zoom instead of smooth panning:** macOS two-finger scrolling in Rebelle triggers stepped zoom rather than smooth canvas panning.
2. **Laggy & conflicting native gestures:** macOS's system magnify/rotate gesture pipeline introduces latency and fights Rebelle's native touch handling.
3. **Pen-hover collisions on pen displays:** While your stylus hovers over a pen display (e.g. Huion Kamvas 16 at ~200Hz), those continuous `mouseMoved` (`tabletPoint`) packets pull active mouse drags back to the hovering pen's coordinates—breaking trackpad navigation whenever your drawing hand stays near the screen.
4. **No customizable multi-finger tap shortcuts:** Quick Procreate-style taps (like 2-finger tap to toggle Eraser ↔ Brush, 3-finger tap to Undo, 4-finger tap to Redo) aren't available natively on a Magic Trackpad.

**TouchBridge** solves all four cleanly in user space—zero kernel extensions, zero external Swift package dependencies, and completely dormant (`PASS-THROUGH`) in every app except Rebelle.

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
        │              • Deadzones + dominant-axis locking
        │              • ±180° angle unwrapping + >45° spike guard
        │              • Staggered 2F / 3F / 4F tap & toggle recognition
        │              • Pen-conflict & focus-loss auto-release
        ▼  BridgeAction (.beginGesture / .drag / .endGesture / .triggerTap)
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
  - **Tap Shortcuts tab:** Assign presets or custom shortcuts/toggles to **2-Finger Tap**, **3-Finger Tap**, and **4-Finger Tap**:
    - Default **2-Finger Tap:** Toggle Eraser ↔ Brush (`E` ↔ `B`)
    - Default **3-Finger Tap:** Undo (`⌘Z`)
    - Default **4-Finger Tap:** Redo (`⇧⌘Z`)
    - Presets include Eraser ↔ Pencil (`E` ↔ `P`), Reset Rotation (`⌥⌘0`), Flip Canvas (`H`), Hide Panels (`Tab`), plus custom single shortcuts and custom toggle pairs.
  - **Advanced tab:** Trackpad filter (`External Magic Trackpad` / `All` / `Built-in`), Rotate drag style, Pan axis inversion, detected trackpads list, and **Launch at Login**.
- **Headless CLI (`touchbridge`)** — shares the exact same `TouchBridgeRuntime` engine and `~/.config/rebelle-touch/config.json` (with automatic file-watch + `SIGUSR1` hot-reload and `--debug` telemetry).
- **Zero External Dependencies** — pure Swift 6 + macOS system frameworks (`AppKit`, `SwiftUI`, `CoreGraphics`, `ApplicationServices`, `MultitouchSupport`).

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

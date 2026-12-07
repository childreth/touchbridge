import SwiftUI
import TouchBridgeCore
import TouchBridgeRuntime

enum PopoverTab: String, CaseIterable, Identifiable {
    case gestures = "Gestures"
    case taps = "Taps"
    case painting = "Painting"
    case advanced = "Advanced"

    var id: String { rawValue }
}

struct MenuBarPopoverView: View {
    @Bindable var model: BridgeAppModel
    @State private var selectedTab: PopoverTab

    init(model: BridgeAppModel, initialTab: PopoverTab = .gestures) {
        self.model = model
        self._selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if !model.permissions.allGranted || !model.eventTapActive {
                permissionsBanner
            }

            trackpadBar

            Picker("", selection: $selectedTab) {
                ForEach(PopoverTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch selectedTab {
                    case .gestures:
                        gesturesTab
                    case .taps:
                        tapsTab
                    case .painting:
                        paintingTab
                    case .advanced:
                        advancedTab
                    }
                }
                .padding(.vertical, 4)
                .padding(.trailing, 4)
            }
            .frame(height: 360)

            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 368)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 2) {
                Text("TouchBridge")
                    .font(.headline)
                HStack(spacing: 6) {
                    Text(model.statusLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let last = model.lastEventDescription {
                        Text("• \(last)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            Toggle(
                "",
                isOn: Binding(
                    get: { !model.isPaused },
                    set: { model.togglePaused(!$0) }
                )
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
        }
    }

    private var statusColor: Color {
        if !model.permissions.allGranted || !model.eventTapActive {
            return .red
        }
        if model.isPaused {
            return .orange
        }
        return model.isRebelleFocused ? .green : .secondary
    }

    // MARK: - Permissions Banner

    private var permissionsBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("macOS Permissions Needed")
                    .font(.caption.weight(.semibold))
            }

            HStack(spacing: 10) {
                permissionPill("Accessibility", granted: model.permissions.accessibility)
                permissionPill("Input", granted: model.permissions.inputMonitoring)
                permissionPill("Tap", granted: model.eventTapActive)
            }

            Text("If TouchBridge is already checked after a rebuild, remove it with (−) and re-add /Applications/TouchBridge.app with (+), then click Relaunch.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Button("Accessibility") {
                    model.openAccessibilitySettings()
                }
                .controlSize(.small)

                Button("Input Monitoring") {
                    model.openInputMonitoringSettings()
                }
                .controlSize(.small)

                Spacer()

                Button("Relaunch") {
                    model.relaunchApp()
                }
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func permissionPill(_ label: String, granted: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(granted ? .green : .red)
            Text(label)
        }
        .font(.caption2.weight(.medium))
    }

    // MARK: - Trackpad Selector

    private var trackpadBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.and.hand.point.up.left")
                .foregroundStyle(.secondary)

            Picker(
                "Trackpad",
                selection: Binding(
                    get: { model.config.deviceMode },
                    set: { newMode in
                        var copy = model.config
                        copy.deviceMode = newMode
                        model.commitConfig(copy, immediate: true)
                    }
                )
            ) {
                Text("Magic Trackpad (External)").tag(TrackpadDeviceMode.external)
                Text("All Trackpads").tag(TrackpadDeviceMode.all)
                Text("Built-in Trackpad").tag(TrackpadDeviceMode.builtin)
            }
            .labelsHidden()
            .controlSize(.small)

            Button {
                model.reloadDevices()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Rescan connected trackpads (\(model.attachedDevices.count) attached)")
        }
    }

    // MARK: - Gestures Tab

    private var gesturesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox("Sensitivity") {
                VStack(spacing: 8) {
                    sliderRow(
                        title: "Pan",
                        value: Binding(
                            get: { model.config.panSensitivity },
                            set: { v in
                                var copy = model.config
                                copy.panSensitivity = v
                                model.commitConfig(copy)
                            }
                        ),
                        range: 400...3000,
                        step: 50,
                        format: "%.0f"
                    )

                    sliderRow(
                        title: "Zoom",
                        value: Binding(
                            get: { model.config.zoomSensitivity },
                            set: { v in
                                var copy = model.config
                                copy.zoomSensitivity = v
                                model.commitConfig(copy)
                            }
                        ),
                        range: 400...3000,
                        step: 50,
                        format: "%.0f"
                    )

                    sliderRow(
                        title: "Rotate",
                        value: Binding(
                            get: { model.config.rotateSensitivity },
                            set: { v in
                                var copy = model.config
                                copy.rotateSensitivity = v
                                model.commitConfig(copy)
                            }
                        ),
                        range: 1.0...15.0,
                        step: 0.5,
                        format: "%.1f"
                    )
                }
                .padding(.vertical, 4)
            }

            GroupBox("Deadzones") {
                VStack(spacing: 8) {
                    sliderRow(
                        title: "Pan",
                        value: Binding(
                            get: { model.config.panDeadzone },
                            set: { v in
                                var copy = model.config
                                copy.panDeadzone = v
                                model.commitConfig(copy)
                            }
                        ),
                        range: 0.004...0.030,
                        step: 0.001,
                        format: "%.3f"
                    )

                    sliderRow(
                        title: "Zoom",
                        value: Binding(
                            get: { model.config.zoomDeadzone },
                            set: { v in
                                var copy = model.config
                                copy.zoomDeadzone = v
                                model.commitConfig(copy)
                            }
                        ),
                        range: 0.005...0.040,
                        step: 0.001,
                        format: "%.3f"
                    )

                    sliderRow(
                        title: "Rotate",
                        value: Binding(
                            get: { model.config.rotateDeadzoneDegrees },
                            set: { v in
                                var copy = model.config
                                copy.rotateDeadzoneDegrees = v
                                model.commitConfig(copy)
                            }
                        ),
                        range: 1.5...10.0,
                        step: 0.5,
                        format: "%.1f°"
                    )
                }
                .padding(.vertical, 4)
            }

            GroupBox("Behavior") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Lock single gesture per touch", isOn: Binding(
                        get: { model.config.lockSingleGesturePerTouch },
                        set: { v in
                            var copy = model.config
                            copy.lockSingleGesturePerTouch = v
                            model.commitConfig(copy, immediate: true)
                        }
                    ))

                    HStack(spacing: 16) {
                        Toggle("Invert Zoom", isOn: Binding(
                            get: { model.config.invertZoom },
                            set: { v in
                                var copy = model.config
                                copy.invertZoom = v
                                model.commitConfig(copy, immediate: true)
                            }
                        ))

                        Toggle("Invert Rotate", isOn: Binding(
                            get: { model.config.invertRotate },
                            set: { v in
                                var copy = model.config
                                copy.invertRotate = v
                                model.commitConfig(copy, immediate: true)
                            }
                        ))
                    }

                    Toggle("Restore cursor position on release", isOn: Binding(
                        get: { model.config.restoreCursorOnRelease },
                        set: { v in
                            var copy = model.config
                            copy.restoreCursorOnRelease = v
                            model.commitConfig(copy, immediate: true)
                        }
                    ))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.callout)
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Taps Tab (Multi-Finger + Corner Zones)

    private var tapsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            TapBindingRow(
                title: "2-Finger Tap",
                binding: Binding(
                    get: { model.config.tapBindings.twoFingerTap },
                    set: { newVal in
                        var copy = model.config
                        copy.tapBindings.twoFingerTap = newVal
                        model.commitConfig(copy, immediate: true)
                    }
                )
            )

            TapBindingRow(
                title: "3-Finger Tap",
                binding: Binding(
                    get: { model.config.tapBindings.threeFingerTap },
                    set: { newVal in
                        var copy = model.config
                        copy.tapBindings.threeFingerTap = newVal
                        model.commitConfig(copy, immediate: true)
                    }
                )
            )

            TapBindingRow(
                title: "4-Finger Tap",
                binding: Binding(
                    get: { model.config.tapBindings.fourFingerTap },
                    set: { newVal in
                        var copy = model.config
                        copy.tapBindings.fourFingerTap = newVal
                        model.commitConfig(copy, immediate: true)
                    }
                )
            )

            GroupBox("Corner Tap Pads (1-Finger)") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Enable 4 trackpad corner tap zones", isOn: Binding(
                        get: { model.config.cornerTaps.enabled },
                        set: { v in
                            var copy = model.config
                            copy.cornerTaps.enabled = v
                            model.commitConfig(copy, immediate: true)
                        }
                    ))
                    .font(.callout)

                    if model.config.cornerTaps.enabled {
                        TapBindingRow(
                            title: "Top-Left Corner",
                            compact: true,
                            binding: Binding(
                                get: { model.config.cornerTaps.topLeft },
                                set: { v in
                                    var copy = model.config
                                    copy.cornerTaps.topLeft = v
                                    model.commitConfig(copy, immediate: true)
                                }
                            )
                        )

                        TapBindingRow(
                            title: "Top-Right Corner",
                            compact: true,
                            binding: Binding(
                                get: { model.config.cornerTaps.topRight },
                                set: { v in
                                    var copy = model.config
                                    copy.cornerTaps.topRight = v
                                    model.commitConfig(copy, immediate: true)
                                }
                            )
                        )

                        TapBindingRow(
                            title: "Bottom-Left Corner",
                            compact: true,
                            binding: Binding(
                                get: { model.config.cornerTaps.bottomLeft },
                                set: { v in
                                    var copy = model.config
                                    copy.cornerTaps.bottomLeft = v
                                    model.commitConfig(copy, immediate: true)
                                }
                            )
                        )

                        TapBindingRow(
                            title: "Bottom-Right Corner",
                            compact: true,
                            binding: Binding(
                                get: { model.config.cornerTaps.bottomRight },
                                set: { v in
                                    var copy = model.config
                                    copy.cornerTaps.bottomRight = v
                                    model.commitConfig(copy, immediate: true)
                                }
                            )
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }

            GroupBox("Tap Timing") {
                sliderRow(
                    title: "Max Tap",
                    value: Binding(
                        get: { Double(model.config.tapMaxDurationMs) },
                        set: { v in
                            var copy = model.config
                            copy.tapMaxDurationMs = Int(v.rounded())
                            model.commitConfig(copy)
                        }
                    ),
                    range: 120...400,
                    step: 10,
                    format: "%.0fms"
                )
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Painting Tab (Edge Sliders, Quick-Pinch, 3F Hold)

    private var paintingTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("Trackpad Edge Sliders (1-Finger Vertical)") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Left Edge")
                            .font(.caption)
                            .frame(width: 68, alignment: .leading)
                        Picker(
                            "",
                            selection: Binding(
                                get: { EdgeSliderPreset.matching(model.config.edgeSliders.left) },
                                set: { preset in
                                    var copy = model.config
                                    copy.edgeSliders.left = preset.config
                                    model.commitConfig(copy, immediate: true)
                                }
                            )
                        ) {
                            ForEach(EdgeSliderPreset.allCases) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    HStack {
                        Text("Right Edge")
                            .font(.caption)
                            .frame(width: 68, alignment: .leading)
                        Picker(
                            "",
                            selection: Binding(
                                get: { EdgeSliderPreset.matching(model.config.edgeSliders.right) },
                                set: { preset in
                                    var copy = model.config
                                    copy.edgeSliders.right = preset.config
                                    model.commitConfig(copy, immediate: true)
                                }
                            )
                        ) {
                            ForEach(EdgeSliderPreset.allCases) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    sliderRow(
                        title: "Step",
                        value: Binding(
                            get: { model.config.edgeSliders.stepDistance },
                            set: { v in
                                var copy = model.config
                                copy.edgeSliders.stepDistance = v
                                model.commitConfig(copy)
                            }
                        ),
                        range: 0.012...0.080,
                        step: 0.002,
                        format: "%.3f"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }

            GroupBox("Quick-Pinch Snap-to-Fit (Fast 2F Pinch)") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.config.quickPinch.action },
                            set: { action in
                                var copy = model.config
                                copy.quickPinch.action = action
                                model.commitConfig(copy, immediate: true)
                            }
                        )
                    ) {
                        ForEach(QuickPinchAction.allCases, id: \.self) { action in
                            Text(action.displayTitle).tag(action)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)

                    Text("A fast, sharp inward pinch flick snaps your canvas back without affecting normal slow zooming.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }

            GroupBox("3-Finger Hold (Temporary Modifier While Drawing)") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.config.holdModifier.threeFingerHold },
                            set: { action in
                                var copy = model.config
                                copy.holdModifier.threeFingerHold = action
                                model.commitConfig(copy, immediate: true)
                            }
                        )
                    ) {
                        ForEach(HoldModifierAction.allCases, id: \.self) { action in
                            Text(action.displayTitle).tag(action)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)

                    sliderRow(
                        title: "Hold",
                        value: Binding(
                            get: { Double(model.config.holdModifier.activationDelayMs) },
                            set: { v in
                                var copy = model.config
                                copy.holdModifier.activationDelayMs = Int(v.rounded())
                                model.commitConfig(copy)
                            }
                        ),
                        range: 200...500,
                        step: 20,
                        format: "%.0fms"
                    )

                    Text("Quick 3-finger tap still triggers your 3F Tap shortcut; holding 3 fingers engages this modifier while you tap or draw with your pen.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Advanced Tab

    private var advancedTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("Rotate Drag Mode") {
                Picker(
                    "Rotate Style",
                    selection: Binding(
                        get: { model.config.rotateStyle },
                        set: { style in
                            var copy = model.config
                            copy.rotateStyle = style
                            model.commitConfig(copy, immediate: true)
                        }
                    )
                ) {
                    Text("Horizontal (Recommended)").tag(RotateStyle.horizontal)
                    Text("Circular Orbit").tag(RotateStyle.circular)
                }
                .pickerStyle(.radioGroup)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }

            GroupBox("Pan Axis & Startup") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 16) {
                        Toggle("Invert Pan X", isOn: Binding(
                            get: { model.config.invertPanX },
                            set: { v in
                                var copy = model.config
                                copy.invertPanX = v
                                model.commitConfig(copy, immediate: true)
                            }
                        ))

                        Toggle("Invert Pan Y", isOn: Binding(
                            get: { model.config.invertPanY },
                            set: { v in
                                var copy = model.config
                                copy.invertPanY = v
                                model.commitConfig(copy, immediate: true)
                            }
                        ))
                    }

                    Divider()

                    Toggle("Launch TouchBridge at Login", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.callout)
                .padding(.vertical, 2)
            }

            GroupBox("Detected Trackpads") {
                VStack(alignment: .leading, spacing: 4) {
                    if model.allDetectedDevices.isEmpty {
                        Text("No Apple multitouch trackpads detected")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.allDetectedDevices) { dev in
                            HStack {
                                Image(systemName: model.attachedDevices.contains(dev) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(model.attachedDevices.contains(dev) ? .green : .secondary)
                                Text(dev.label)
                                    .font(.caption)
                                Spacer()
                                Text(String(format: "%.0f×%.0fmm", dev.widthMM, dev.heightMM))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }

            HStack {
                Spacer()
                Button("Reset All Defaults", role: .destructive) {
                    model.resetDefaults()
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            Button("Open config.json") {
                model.openConfigFile()
            }
            .buttonStyle(.link)
            .font(.caption)

            Spacer()

            Button("Quit") {
                model.quitApp()
            }
            .controlSize(.small)
        }
    }

    // MARK: - Helpers

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        format: String
    ) -> some View {
        let steppedBinding = Binding<Double>(
            get: { value.wrappedValue },
            set: { newVal in
                let snapped = (newVal / step).rounded() * step
                value.wrappedValue = min(max(snapped, range.lowerBound), range.upperBound)
            }
        )
        return HStack(spacing: 8) {
            Text(title)
                .font(.caption)
                .frame(width: 54, alignment: .leading)
            Slider(value: steppedBinding, in: range)
                .controlSize(.small)
            Text(String(format: format, value.wrappedValue))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
    }
}

// MARK: - Tap Binding Row

private struct TapBindingRow: View {
    let title: String
    var compact: Bool = false
    @Binding var binding: TapBinding
    @State private var selectedPreset: TapPreset = .disabled

    var body: some View {
        Group {
            if compact {
                content
                    .padding(.vertical, 2)
            } else {
                GroupBox {
                    content
                        .padding(.vertical, 2)
                }
            }
        }
        .onAppear {
            selectedPreset = TapPreset.matching(binding)
        }
        .onChange(of: binding) { _, newValue in
            let matched = TapPreset.matching(newValue)
            if selectedPreset != .customShortcut && selectedPreset != .customToggle {
                selectedPreset = matched
            } else if matched != selectedPreset && matched != .customShortcut && matched != .customToggle {
                selectedPreset = matched
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(compact ? .caption.weight(.medium) : .callout.weight(.medium))
                Spacer()
                Text(binding.displayString)
                    .font(.caption2.monospaced())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }

            Picker("", selection: $selectedPreset) {
                ForEach(TapPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .onChange(of: selectedPreset) { _, newPreset in
                if newPreset == .customShortcut {
                    if case .shortcut = binding { return }
                    binding = newPreset.defaultBinding
                } else if newPreset == .customToggle {
                    if case .toggle = binding { return }
                    binding = newPreset.defaultBinding
                } else {
                    binding = newPreset.defaultBinding
                }
            }

            if selectedPreset == .customShortcut, case .shortcut(let combo) = binding {
                KeyComboEditor(label: "Key", combo: Binding(
                    get: { combo },
                    set: { binding = .shortcut($0) }
                ))
            } else if selectedPreset == .customToggle, case .toggle(let first, let second) = binding {
                VStack(spacing: 6) {
                    KeyComboEditor(label: "1st", combo: Binding(
                        get: { first },
                        set: { binding = .toggle(first: $0, second: second) }
                    ))
                    KeyComboEditor(label: "2nd", combo: Binding(
                        get: { second },
                        set: { binding = .toggle(first: first, second: $0) }
                    ))
                }
            }
        }
    }
}

private struct KeyComboEditor: View {
    let label: String
    @Binding var combo: KeyCombo

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .leading)

            ForEach(KeyModifier.allCases, id: \.self) { mod in
                let active = combo.modifiers.contains(mod)
                Button(mod.symbol) {
                    var copy = combo
                    if let idx = copy.modifiers.firstIndex(of: mod) {
                        copy.modifiers.remove(at: idx)
                    } else {
                        copy.modifiers.append(mod)
                    }
                    combo = copy
                }
                .buttonStyle(.bordered)
                .tint(active ? .accentColor : .secondary)
                .controlSize(.mini)
            }

            TextField("Key", text: Binding(
                get: { combo.key },
                set: { newKey in
                    var copy = combo
                    copy.key = newKey.trimmingCharacters(in: .whitespaces).lowercased()
                    combo = copy
                }
            ))
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .frame(width: 64)
        }
    }
}

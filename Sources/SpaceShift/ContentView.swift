// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var controller: MotionController
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    @ObservedObject var keepAwake: KeepAwakeManager
    @ObservedObject private var light: KeyboardLightManager
    @ObservedObject private var showKeys: KeyOverlaySettings
    /// Written by the menu bar panel to open the window on a tool.
    @AppStorage("selectedTool") private var requestedTool = ""
    /// Raw values of the tools whose settings are open, comma-separated.
    @AppStorage("openTools") private var openTools = Tool.spaceSwitching.rawValue
    @State private var hovered: Tool?
    @State private var appeared = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(controller: MotionController, launchAtLogin: LaunchAtLoginManager, keepAwake: KeepAwakeManager) {
        self.controller = controller
        self.launchAtLogin = launchAtLogin
        self.keepAwake = keepAwake
        light = controller.keyboardLight
        showKeys = controller.showKeysSettings
    }

    private func isVisible(_ tool: Tool) -> Bool {
        switch tool {
        case .spaceSwitching: controller.showsSpaceSwitching
        case .smartZoom: controller.showsSmartZoom
        case .keepAwake: keepAwake.isAvailable
        case .inputLock: controller.showsInputLock
        case .keyboardLight: controller.showsKeyboardLight
        case .showKeys: controller.showsShowKeys
        }
    }

    private var visibleTools: [Tool] { controller.toolOrder.filter(isVisible) }

    private var open: Set<Tool> {
        Set(openTools.split(separator: ",").compactMap { Tool(rawValue: String($0)) })
    }

    private func setOpen(_ tools: Set<Tool>) {
        controller.stopRecording()
        withAnimation(reduceMotion ? nil : Theme.motion) {
            openTools = tools.map(\.rawValue).sorted().joined(separator: ",")
        }
    }

    private var allOpen: Bool { open.isSuperset(of: visibleTools) }

    private func openRequestedTool() {
        guard let tool = Tool(rawValue: requestedTool) else { return }
        requestedTool = ""
        setOpen(open.union([tool]))
    }

    private func isOn(_ tool: Tool) -> Bool {
        switch tool {
        case .spaceSwitching: controller.isEnabled
        case .smartZoom: controller.smartZoomShortcut != nil
        case .keepAwake: keepAwake.isActive
        case .inputLock: controller.isInputLocked
        case .keyboardLight: light.isSupported && !light.isSuppressed && light.brightness > 0
        case .showKeys: controller.showKeysEnabled
        }
    }

    /// The line under a tool's name: what it is doing now.
    private func status(_ tool: Tool) -> String {
        switch tool {
        case .spaceSwitching:
            return controller.spaceSwitchingStatus ?? (controller.isEnabled ? "\(controller.approximateMultiplier) faster than macOS" : "Off")
        case .smartZoom:
            return controller.smartZoomShortcut.map { "\($0.label) zooms in and out" } ?? "No shortcut yet"
        case .keepAwake:
            guard keepAwake.isActive else { return "Off" }
            return keepAwake.shortStatus.prefix(1).uppercased() + keepAwake.shortStatus.dropFirst()
        case .inputLock:
            if controller.isInputLocked { return "Locked" }
            return controller.primaryLock.map { "\($0.shortcut.label) locks and unlocks" } ?? "No shortcut yet"
        case .keyboardLight:
            return light.statusLine ?? light.percent
        case .showKeys:
            return controller.showKeysEnabled ? "Showing the shortcuts you press" : "Off"
        }
    }

    /// A recording prompt for the tool being recorded, shown in place of its status.
    private func prompt(_ tool: Tool) -> String? {
        switch (tool, controller.recordingTarget) {
        case (.smartZoom, .smartZoom), (.inputLock, .inputLock), (.keyboardLight, .keyboardLight):
            controller.recordingHint ?? "Press keys, double-tap one, press two in a row, or click a mouse button"
        default: nil
        }
    }

    private func toggle(_ tool: Tool) {
        setOpen(open.symmetricDifference([tool]))
    }

    /// Height of the fade at the top and bottom of the list.
    private static let fade: CGFloat = 14

    var body: some View {
        VStack(spacing: 0) {
            if !controller.hasAccessibilityPermission, controller.needsAccessibility {
                PermissionNotice(controller: controller)
            } else if visibleTools.contains(.spaceSwitching), let blocker = controller.keyboardBlocker {
                keyboardNotice(blocker)
            }
            ScrollView {
                VStack(spacing: Theme.Space.s) {
                    ForEach(Array(visibleTools.enumerated()), id: \.element) { index, tool in
                        section(tool)
                            .modifier(Entrance(shown: appeared, index: index))
                    }
                    if visibleTools.isEmpty {
                        Text("Every tool is switched off. Turn one on in Settings.")
                            .font(Theme.body)
                            .foregroundStyle(Theme.secondary)
                            .card()
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.vertical, Self.fade, for: .scrollContent)
            // Keeps scrolled rows out of the title bar and fades them at both edges.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade)
                }
            }
            footer
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.bottom, Theme.Space.m)
        .frame(width: 420, height: 544)
        .background { Backdrop().ignoresSafeArea() }
        .onAppear {
            launchAtLogin.refresh()
            light.refresh()
            openRequestedTool()
            appeared = true
        }
        .onChange(of: requestedTool) { openRequestedTool() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in light.refresh() }
        .onDisappear {
            controller.stopRecording()
            appeared = false
        }
    }

    /// A tool's row, which opens in place to show its settings.
    private func section(_ tool: Tool) -> some View {
        let isOpen = open.contains(tool)
        let prompt = prompt(tool)
        return VStack(spacing: 0) {
            HStack(spacing: Theme.Space.m) {
                Button {
                    toggle(tool)
                } label: {
                    HStack(spacing: Theme.Space.m) {
                        ToolIcon(tool: tool, active: isOn(tool), lifted: hovered == tool)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tool.title)
                                .font(Theme.bodyStrong)
                                .foregroundStyle(Theme.primary)
                            Text(prompt ?? status(tool))
                                .font(Theme.caption)
                                .foregroundStyle(prompt == nil ? Theme.secondary : tool.tint.color)
                                .lineLimit(1)
                                .contentTransition(.numericText())
                                .animation(Theme.motion, value: status(tool))
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint(isOpen ? "Hides the settings" : "Shows the settings")
                switch tool {
                case .spaceSwitching:
                    Toggle("Faster Space switching", isOn: $controller.isEnabled)
                        .toggleStyle(TintSwitchStyle(tint: .brand))
                        .help("Turn faster Space switching on or off")
                case .keepAwake:
                    Toggle("Keep Awake", isOn: $keepAwake.isActive)
                        .toggleStyle(TintSwitchStyle(tint: .awake))
                        .help("Stop the Mac and its display from sleeping")
                case .showKeys:
                    Toggle("Show Keys", isOn: $controller.showKeysEnabled)
                        .toggleStyle(TintSwitchStyle(tint: .keys))
                        .help("Show each shortcut you press on screen")
                default: EmptyView()
                }
                Button {
                    toggle(tool)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.tertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 16, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.Space.m)
            .frame(height: 54)
            if isOpen {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    controls(tool)
                }
                .padding([.horizontal, .bottom], Theme.Space.m)
                .padding(.top, Theme.Space.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(reduceMotion ? .opacity : .settle)
            }
        }
        .glass(raised: isOpen || hovered == tool)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovered = inside ? tool : (hovered == tool ? nil : hovered) }
        }
    }

    @ViewBuilder private func controls(_ tool: Tool) -> some View {
        switch tool {
        case .spaceSwitching: spaceSwitchingControls
        case .smartZoom: smartZoomControls
        case .keepAwake: KeepAwakeSettings(keepAwake: keepAwake)
        case .inputLock: inputLockControls
        case .keyboardLight: keyboardLightControls
        case .showKeys: showKeysControls
        }
    }

    private func row<Control: View>(_ title: String, help: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: Theme.Space.s) {
            Text(title)
                .font(Theme.body)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
            Spacer(minLength: Theme.Space.s)
            control()
        }
        .frame(minHeight: Theme.controlHeight)
        .help(help)
    }

    /// A slider under its name and current value.
    private func slider<Content: View>(_ title: String, value: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: Theme.Space.s) {
            HStack {
                Text(title)
                    .font(Theme.body)
                    .foregroundStyle(Theme.secondary)
                Spacer()
                Text(value)
                    .font(Theme.bodyStrong)
                    .monospacedDigit()
                    .foregroundStyle(Theme.primary)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.15), value: value)
            }
            content()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.caption)
            .foregroundStyle(Theme.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func keyboardNotice(_ blocker: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Key presses are hidden right now")
                .font(Theme.title)
                .foregroundStyle(Theme.primary)
            Text("\(blocker) has Secure Input switched on, so ⌃← and ⌃→ run at macOS speed. Swipes and mouse buttons still work.")
                .font(Theme.body)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    @ViewBuilder private var spaceSwitchingControls: some View {
        slider("Speed", value: controller.approximateMultiplier) {
            TintSlider(
                value: Binding(get: { controller.speed / 40 }, set: { controller.speed = $0 * 40 }),
                in: 1...2.5, step: 0.1, tint: .brand)
                .accessibilityLabel("Switching speed")
                .accessibilityValue(controller.approximateMultiplier)
                .help("How much faster than macOS the Space animation plays")
        }
        .disabled(!controller.isEnabled)
        .opacity(controller.isEnabled ? 1 : 0.4)
        note("Speeds up ⌃← and ⌃→ and three-finger swipes between Spaces.")
    }

    @ViewBuilder private var smartZoomControls: some View {
        row("Shortcut", help: "The shortcut that zooms in, and back out on the next press") {
            shortcutControls(.smartZoom, tint: .zoom, shortcut: $controller.smartZoomShortcut)
        }
        note("Zooms into the column or image under the pointer, like a two-finger double-tap on a trackpad. Works in apps that support Smart Zoom, such as Safari and Preview.")
    }

    @ViewBuilder private var inputLockControls: some View {
        VStack(spacing: Theme.Space.s) {
            lockRow(.both, "Keyboard and mouse", help: "Blocks typing, clicks, scrolling and gestures. Also releases a keyboard-only or mouse-only lock.")
            lockRow(.keyboard, "Keyboard only", help: "Blocks typing, shortcuts and media keys")
            lockRow(.mouse, "Mouse only", help: "Blocks clicks, scrolling and trackpad gestures. The pointer still moves.")
        }
        note("Blocks input until you press the shortcut again; locking the screen also releases it. The padlock beside a shortcut locks straight away.")
    }

    private func lockRow(_ scope: LockScope, _ title: String, help: String) -> some View {
        let shortcut = Binding(
            get: { controller.lockShortcuts[scope] },
            set: { controller.lockShortcuts[scope] = $0 })
        return row(title, help: help) {
            shortcutControls(.inputLock(scope), tint: .lock, shortcut: shortcut)
            if let label = shortcut.wrappedValue?.label, controller.recordingTarget != .inputLock(scope) {
                Button {
                    controller.lockInput(scope)
                } label: {
                    Image(systemName: "lock.fill")
                }
                .buttonStyle(CircleButtonStyle(prominent: true))
                .disabled(!controller.hasAccessibilityPermission)
                .help("Lock now. Press \(label) to unlock.")
                .accessibilityLabel("Lock \(title.lowercased()) now")
            }
        }
    }

    @ViewBuilder private var showKeysControls: some View {
        VStack(spacing: Theme.Space.s) {
            row("Show", help: "Which key presses appear on screen") {
                PillMenu(title: "Show", selection: $showKeys.keys, options: KeyOverlaySettings.Keys.allCases, label: \.title)
            }
            row("Size", help: "How large the keys are drawn") {
                PillMenu(title: "Size", selection: $showKeys.size, options: KeyOverlaySettings.Size.allCases, label: \.title)
            }
            row("Position", help: "Where along the bottom of the screen the keys appear") {
                PillMenu(title: "Position", selection: $showKeys.position, options: KeyOverlaySettings.Position.allCases, label: \.title)
            }
        }
        slider("Stay on screen for", value: showKeys.durationLabel) {
            TintSlider(value: $showKeys.duration, in: KeyOverlaySettings.durations, step: 0.5, tint: .keys)
                .accessibilityLabel("Time on screen")
                .accessibilityValue(showKeys.durationLabel)
                .help("How long the keys stay after the last press")
        }
        switch showKeys.keys {
        case .shortcuts:
            note("Shows key combinations with ⌘, ⌃ or ⌥ and function keys, for screen recordings and demos. Plain typing is never shown.")
        case .special:
            note("Also shows keys such as ↩, ⎋, ⇥ and the arrows. Letters and digits you type are never shown.")
        case .all:
            note("Shows everything you type as running text, including passwords. Switch back before typing anything private.")
        }
    }

    private var keyboardLightControls: some View {
        VStack(spacing: Theme.Space.m) {
            slider("Brightness", value: light.percent) {
                TintSlider(value: $light.brightness, in: 0...1, step: KeyboardLightManager.sliderStep, tint: .light)
                    .accessibilityLabel("Keyboard brightness")
                    .accessibilityValue(light.percent)
                    .help("Keyboard backlight brightness")
            }
            VStack(spacing: Theme.Space.s) {
                row("Adjust in low light", help: "Lets macOS raise and lower the backlight with the light in the room") {
                    Toggle("Adjust in low light", isOn: $light.adjustsAutomatically)
                        .toggleStyle(TintSwitchStyle(tint: .light))
                }
                row("Turn off when idle after", help: "How long after the last key press the backlight switches off") {
                    PillMenu(
                        title: "Turn off when idle after", selection: $light.idleOff,
                        options: (KeyboardLightManager.idleOptions + [light.idleOff]).reduce(into: []) { if !$0.contains($1) { $0.append($1) } },
                        label: KeyboardLightManager.idleLabel)
                }
                lightShortcutRow(.brighter, "Brighter")
                lightShortcutRow(.dimmer, "Dimmer")
            }
        }
        .disabled(!light.isSupported)
        .opacity(light.isSupported ? 1 : 0.4)
    }

    private func lightShortcutRow(_ step: LightStep, _ title: String) -> some View {
        row(title, help: "A shortcut that makes the backlight 5% \(title.lowercased()). Hold a key shortcut to keep going.") {
            shortcutControls(.keyboardLight(step), tint: .light, shortcut: Binding(
                get: { controller.lightShortcuts[step] },
                set: { controller.lightShortcuts[step] = $0 }))
        }
    }

    /// The shortcut as a pill that starts recording, with a button to clear it.
    private func shortcutControls(
        _ target: MotionController.RecordingTarget, tint: Tint, shortcut: Binding<SmartZoomShortcut?>
    ) -> some View {
        let isRecording = controller.recordingTarget == target
        return HStack(spacing: Theme.Space.s) {
            if shortcut.wrappedValue != nil, !isRecording {
                Button {
                    shortcut.wrappedValue = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(CircleButtonStyle())
                .help("Remove shortcut")
                .accessibilityLabel("Remove shortcut")
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
            Button(isRecording ? "Listening…" : (shortcut.wrappedValue?.label ?? "Record Shortcut")) {
                if isRecording {
                    controller.stopRecording()
                } else {
                    controller.stopRecording()
                    controller.startRecording(target)
                }
            }
            .buttonStyle(PillButtonStyle(tint: isRecording ? tint : nil))
            .modifier(Pulse(active: isRecording))
            .help(isRecording ? "Press Esc to cancel" : "Click, then press the shortcut you want: a key combination, a double-tap, two keys in a row, or a mouse button")
        }
        .animation(Theme.motion, value: shortcut.wrappedValue)
        .animation(Theme.motion, value: isRecording)
    }

    private var footer: some View {
        HStack(spacing: Theme.Space.l) {
            Button {
                setOpen(allOpen ? [] : Set(visibleTools))
            } label: {
                Label(allOpen ? "Collapse All" : "Expand All", systemImage: allOpen ? "chevron.up" : "chevron.down")
                    .contentTransition(.symbolEffect(.replace))
            }
            .help(allOpen ? "Close every tool's settings" : "Show every tool's settings")
            .disabled(visibleTools.isEmpty)
            Spacer()
            Button("Settings") { openWindow(id: "settings") }
                .help("Choose which tools appear, and open at login")
            Button("About") { openWindow(id: "about") }
                .help("Version, licence and source code")
        }
        .buttonStyle(.plain)
        .font(Theme.body)
        .foregroundStyle(Theme.secondary)
        .padding(.horizontal, Theme.Space.xs)
    }
}

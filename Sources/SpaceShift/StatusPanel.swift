// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import SwiftUI

/// The menu bar panel: a row per tool with its quickest control.
struct StatusPanel: View {
    @ObservedObject var controller: MotionController
    @ObservedObject var keepAwake: KeepAwakeManager
    @ObservedObject private var light: KeyboardLightManager
    @Environment(\.openWindow) private var openWindow
    @State private var appeared = false

    init(controller: MotionController, keepAwake: KeepAwakeManager) {
        self.controller = controller
        self.keepAwake = keepAwake
        light = controller.keyboardLight
    }

    private var tools: [Tool] {
        controller.toolOrder.filter { tool in
            switch tool {
            case .spaceSwitching: controller.showsSpaceSwitching
            case .smartZoom: controller.showsSmartZoom
            case .keepAwake: keepAwake.isAvailable
            case .inputLock: controller.showsInputLock
            case .keyboardLight: controller.showsKeyboardLight && light.isSupported
            case .showKeys: controller.showsShowKeys
            }
        }
    }

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            header
            if !controller.hasAccessibilityPermission, controller.needsAccessibility {
                Button("Allow Accessibility access…") { controller.openAccessibilitySettings() }
                    .buttonStyle(PillButtonStyle(prominent: true, fills: true))
                    .help("Dă-i needs it to see your shortcuts and swipes")
            }
            if tools.isEmpty {
                Text("Every tool is switched off.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.secondary)
                    .card()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(tools.enumerated()), id: \.element) { index, tool in
                        if index > 0 {
                            Rectangle()
                                .fill(Theme.hairline)
                                .frame(height: 1)
                                .padding(.leading, Theme.Space.m + 30 + Theme.Space.m)
                        }
                        row(tool)
                            .modifier(Entrance(shown: appeared, index: index))
                    }
                }
                .card(padding: 0)
            }
            if keepAwake.isAvailable, keepAwake.isActive, keepAwake.hasTimedSession {
                KeepAwakeTimeButtons(keepAwake: keepAwake, compact: true)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(Theme.Space.m)
        .frame(width: 300)
        .background { Backdrop(drifts: false) }
        .preferredColorScheme(.dark)
        .animation(Theme.motion, value: keepAwake.isActive)
        .animation(Theme.motion, value: keepAwake.hasTimedSession)
        .onAppear {
            light.refresh()
            appeared = true
        }
        .onDisappear { appeared = false }
    }

    private var header: some View {
        HStack(spacing: Theme.Space.s) {
            Text("Dă-i")
                .font(Theme.heading)
                .foregroundStyle(Theme.primary)
            Spacer(minLength: 0)
            iconButton("macwindow", "Open Dă-i") { open(nil) }
            iconButton("gearshape.fill", "Settings") {
                openWindow(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            iconButton("power", "Quit Dă-i") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(.horizontal, Theme.Space.xs)
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(CircleButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    /// Opens the main window, on the given tool when there is one.
    private func open(_ tool: Tool?) {
        if let tool { UserDefaults.standard.set(tool.rawValue, forKey: "selectedTool") }
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func isActive(_ tool: Tool) -> Bool {
        switch tool {
        case .spaceSwitching: controller.isEnabled
        case .keepAwake: keepAwake.isActive
        case .inputLock: controller.isInputLocked
        case .smartZoom: controller.smartZoomShortcut != nil
        case .keyboardLight: !light.isSuppressed && light.brightness > 0
        case .showKeys: controller.showKeysEnabled
        }
    }

    private func state(_ tool: Tool) -> String {
        switch tool {
        case .spaceSwitching: controller.isEnabled ? "\(controller.approximateMultiplier) faster" : "Off"
        case .keepAwake: keepAwake.isActive ? keepAwake.shortStatus.prefix(1).uppercased() + keepAwake.shortStatus.dropFirst() : "Off"
        case .inputLock: controller.primaryLock.map { "\($0.shortcut.label) unlocks" } ?? "No shortcut yet"
        case .smartZoom: controller.smartZoomShortcut?.label ?? "No shortcut yet"
        case .keyboardLight: light.isSuppressed ? "Off in bright light" : light.percent
        case .showKeys: controller.showKeysEnabled ? "On" : "Off"
        }
    }

    /// A tool's name and state, which open it in the window, beside its quickest control.
    private func row(_ tool: Tool) -> some View {
        VStack(spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.m) {
                Button {
                    open(tool)
                } label: {
                    HStack(spacing: Theme.Space.m) {
                        ToolIcon(tool: tool, active: isActive(tool))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tool.title)
                                .font(Theme.bodyStrong)
                                .foregroundStyle(Theme.primary)
                            Text(state(tool))
                                .font(Theme.caption)
                                .foregroundStyle(Theme.secondary)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .animation(Theme.motion, value: state(tool))
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .help("Open \(tool.title) in Dă-i")
                switch tool {
                case .spaceSwitching:
                    Toggle("Faster Space switching", isOn: $controller.isEnabled)
                        .toggleStyle(TintSwitchStyle(tint: .brand))
                        .help("Turn faster Space switching on or off")
                case .keepAwake:
                    Toggle("Keep Awake", isOn: $keepAwake.isActive)
                        .toggleStyle(TintSwitchStyle(tint: .awake))
                        .help("Stop the Mac and its display from sleeping")
                case .inputLock:
                    if let lock = controller.primaryLock {
                        Button {
                            controller.lockInput(lock.scope)
                        } label: {
                            Image(systemName: "lock.fill")
                        }
                        .buttonStyle(CircleButtonStyle(prominent: true))
                        .disabled(!controller.hasAccessibilityPermission)
                        .help("Lock now. Press \(lock.shortcut.label) to unlock.")
                        .accessibilityLabel("Lock now")
                    }
                case .showKeys:
                    Toggle("Show Keys", isOn: $controller.showKeysEnabled)
                        .toggleStyle(TintSwitchStyle(tint: .keys))
                        .help("Show each shortcut you press on screen")
                case .smartZoom, .keyboardLight: EmptyView()
                }
            }
            if tool == .keyboardLight {
                TintSlider(value: $light.brightness, in: 0...1, step: KeyboardLightManager.sliderStep, tint: .light)
                    .accessibilityLabel("Keyboard brightness")
                    .accessibilityValue(light.percent)
                    .help("Keyboard backlight brightness")
            }
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, 10)
    }
}

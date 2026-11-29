// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import SwiftUI

/// A tool's symbol on its colour, muted while the tool is off.
struct ToolIcon: View {
    let tool: Tool
    var active = true
    /// Grows it slightly, for the row under the pointer.
    var lifted = false

    var body: some View {
        Image(systemName: tool.symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(tool.tint.gradient, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            .saturation(active ? 1 : 0.55)
            .opacity(active ? 1 : 0.8)
            .shadow(color: tool.tint.end.opacity(active ? 0.55 : 0), radius: 8, y: 2)
            .scaleEffect(lifted ? 1.08 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: lifted)
            .symbolEffect(.bounce, value: active)
            .animation(Theme.motion, value: active)
            .accessibilityHidden(true)
    }
}

/// A thin track that fills with the tool's colour up to a round thumb.
struct TintSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let tint: Tint
    @Environment(\.isEnabled) private var isEnabled
    @State private var isDragging = false

    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double, tint: Tint) {
        _value = value
        self.range = range
        self.step = step
        self.tint = tint
    }

    private let thumb: CGFloat = 18
    private let track: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let travel = proxy.size.width - thumb
            let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.control)
                    .frame(height: track)
                Capsule()
                    .fill(tint.gradient)
                    .frame(width: thumb / 2 + travel * fraction, height: track)
                    .shadow(color: tint.end.opacity(isDragging ? 0.6 : 0), radius: 6)
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(width: thumb, height: thumb)
                    .scaleEffect(isDragging ? 1.15 : 1)
                    .offset(x: travel * fraction)
            }
            .frame(height: thumb)
            // A change from a shortcut glides; a drag follows the pointer exactly.
            .animation(isDragging ? nil : .snappy(duration: 0.2), value: value)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                isDragging = true
                let raw = (drag.location.x - thumb / 2) / max(travel, 1)
                set(range.lowerBound + min(max(raw, 0), 1) * (range.upperBound - range.lowerBound))
            }.onEnded { _ in isDragging = false })
        }
        .frame(height: thumb)
        .saturation(isEnabled ? 1 : 0)
        .animation(.spring(duration: 0.2, bounce: 0.4), value: isDragging)
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in
            set(value + (direction == .increment ? step : -step))
        }
    }

    private func set(_ raw: Double) {
        let stepped = (raw / step).rounded() * step
        let clamped = min(max(stepped, range.lowerBound), range.upperBound)
        if clamped != value { value = clamped }
    }
}

/// One chip per time step: minus takes that much off the session, plus adds it or starts one.
struct KeepAwakeTimeButtons: View {
    @ObservedObject var keepAwake: KeepAwakeManager
    /// Short labels ("15m") for the menu bar panel.
    var compact = false

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            ForEach(KeepAwakeManager.extensions, id: \.seconds) { option in
                HStack(spacing: 0) {
                    step("minus", "Take \(option.label) off the current session") { keepAwake.shorten(by: option.seconds) }
                        .disabled(!keepAwake.canShorten)
                    Text(compact ? option.label.replacingOccurrences(of: " min", with: "m").replacingOccurrences(of: " hr", with: "h") : option.label)
                        .font(Theme.bodyStrong)
                        .foregroundStyle(Theme.primary)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                    step("plus", keepAwake.isActive ? "Add \(option.label) to the current session" : "Keep awake for \(option.label)") { keepAwake.extend(by: option.seconds) }
                        .disabled(!keepAwake.canExtend)
                }
                .padding(.horizontal, compact ? 0 : Theme.Space.xs)
                .frame(maxWidth: .infinity, minHeight: Theme.controlHeight)
                .background(Theme.control, in: Capsule())
            }
        }
    }

    private func step(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: compact ? 20 : 24, height: Theme.controlHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(StepButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct StepButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? Theme.primary : Theme.tertiary.opacity(0.5))
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// A pill that opens a menu of choices and shows the current one.
struct PillMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(label(option)).tag(option)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: Theme.Space.xs) {
                Text(label(selection))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .opacity(0.5)
            }
            .font(Theme.bodyStrong)
            .padding(.horizontal, Theme.Space.m)
            .frame(minHeight: Theme.controlHeight)
            .foregroundStyle(Theme.primary)
            .background(Theme.control, in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title)
    }
}

/// Time chips, then the switch's default duration and the lid option as labelled rows.
struct KeepAwakeSettings: View {
    @ObservedObject var keepAwake: KeepAwakeManager

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            HStack {
                Text("The switch keeps it awake for")
                    .font(Theme.body)
                    .foregroundStyle(Theme.secondary)
                Spacer(minLength: Theme.Space.s)
                PillMenu(title: "Default duration", selection: $keepAwake.duration, options: KeepAwakeManager.Duration.allCases, label: \.label)
                    .help("How long Keep Awake runs when you turn the switch on")
            }
            if keepAwake.hasTimedSession {
                KeepAwakeTimeButtons(keepAwake: keepAwake, compact: true)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
            HStack {
                Text("Stay awake with the lid closed")
                    .font(Theme.body)
                    .foregroundStyle(Theme.secondary)
                Spacer(minLength: Theme.Space.s)
                Toggle("Stay awake with the lid closed", isOn: $keepAwake.worksWithLidClosed)
                    .toggleStyle(TintSwitchStyle(tint: .awake))
                    .help("Without this, closing the lid puts the Mac to sleep even while Keep Awake is on")
            }
        }
        .animation(.snappy(duration: 0.25), value: keepAwake.hasTimedSession)
    }
}

struct PermissionNotice: View {
    @ObservedObject var controller: MotionController

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("One thing first")
                    .font(Theme.title)
                    .foregroundStyle(Theme.primary)
                Text("Dă-i needs Accessibility access to see your shortcuts and swipes, and to block input while locked.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Open Settings…") { controller.openAccessibilitySettings() }
                .buttonStyle(PillButtonStyle(prominent: true))
        }
        .card()
    }
}

extension KeepAwakeManager {
    var shortStatus: String {
        endDate.map { "until \($0.formatted(date: .omitted, time: .shortened))" } ?? "until switched off"
    }

    var statusLine: String? {
        guard isActive else { return nil }
        guard let endDate else { return "Awake until you switch it off" }
        return "Awake until \(endDate.formatted(date: .omitted, time: .shortened))"
    }
}

extension MotionController {
    var spaceSwitchingStatus: String? {
        hasAccessibilityPermission ? nil : "Waiting for Accessibility access"
    }
}

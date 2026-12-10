// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

// The app's design system; see docs/DESIGN.md. Views take every colour, size
// and font from here.

/// A tool's two-stop colour.
struct Tint: Equatable {
    let start: Color
    let end: Color

    var gradient: LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// For text in the tool's colour.
    var color: Color { start }

    /// Matches the app icon.
    static let brand = Tint(start: Color(red: 1.0, green: 0.62, blue: 0.20), end: Color(red: 1.0, green: 0.28, blue: 0.45))
    static let zoom = Tint(start: Color(red: 0.36, green: 0.76, blue: 1.0), end: Color(red: 0.28, green: 0.47, blue: 1.0))
    static let awake = Tint(start: Color(red: 0.92, green: 0.68, blue: 0.40), end: Color(red: 0.55, green: 0.33, blue: 0.16))
    static let lock = Tint(start: Color(red: 0.78, green: 0.58, blue: 1.0), end: Color(red: 0.50, green: 0.33, blue: 0.93))
    static let keys = Tint(start: Color(red: 1.0, green: 0.52, blue: 0.72), end: Color(red: 0.86, green: 0.22, blue: 0.52))
    static let light = Tint(start: Color(red: 0.47, green: 0.88, blue: 0.68), end: Color(red: 0.22, green: 0.62, blue: 0.56))
}

enum Theme {
    /// Opaque, for panels that float over other apps.
    static let surface = Color(red: 0.13, green: 0.14, blue: 0.17)
    static let card = Color.white.opacity(0.08)
    static let cardRaised = Color.white.opacity(0.12)
    static let control = Color.white.opacity(0.14)
    static let hairline = Color.white.opacity(0.08)

    static let primary = Color.white.opacity(0.96)
    static let secondary = Color.white.opacity(0.74)
    static let tertiary = Color.white.opacity(0.50)
    /// Text and symbols on a white control.
    static let ink = Color.black.opacity(0.82)

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let small: CGFloat = 9
        static let large: CGFloat = 14
    }

    static let controlHeight: CGFloat = 26

    static let caption = Font.system(size: 11, weight: .medium)
    static let body = Font.system(size: 13)
    static let bodyStrong = Font.system(size: 13, weight: .semibold, design: .rounded)
    static let title = Font.system(size: 15, weight: .semibold, design: .rounded)
    static let heading = Font.system(size: 22, weight: .bold, design: .rounded)

    /// How a section opens, a switch flips and a value settles.
    static let motion = Animation.snappy(duration: 0.3)
}

extension View {
    func card(padding: CGFloat = Theme.Space.m) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass()
    }

    /// The translucent fill and light edge of a card; `raised` for one that is open or hovered.
    func glass(raised: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
        return self
            .background(raised ? Theme.cardRaised : Theme.card, in: shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
    }
}

/// A capsule button: grey by default, white for the main action, or filled with a tool's colour.
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    var tint: Tint?
    /// Stretches to share the row equally with its siblings.
    var fills = false

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, style: self)
    }

    private struct Pill: View {
        let configuration: Configuration
        let style: PillButtonStyle
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(Theme.bodyStrong)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Theme.Space.m)
                .frame(maxWidth: style.fills ? .infinity : nil, minHeight: Theme.controlHeight)
                .foregroundStyle(style.prominent ? Theme.ink : Theme.primary)
                .background {
                    if let tint = style.tint {
                        Capsule().fill(tint.gradient)
                    } else {
                        Capsule().fill(style.prominent ? Color.white.opacity(0.92) : Theme.control)
                    }
                }
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed ? 0.95 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)
        }
    }
}

/// A round button holding one symbol.
struct CircleButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Circled(configuration: configuration, prominent: prominent)
    }

    private struct Circled: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(prominent ? Theme.ink : Theme.primary)
                .frame(width: Theme.controlHeight, height: Theme.controlHeight)
                .background(prominent ? Color.white.opacity(0.92) : Theme.control, in: Circle())
                .contentShape(Circle())
                .scaleEffect(configuration.isPressed ? 0.9 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)
        }
    }
}

/// A switch that fills with the tool's colour when on; the knob stretches while pressed.
struct TintSwitchStyle: ToggleStyle {
    let tint: Tint

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            EmptyView()
        }
        .buttonStyle(Track(tint: tint, isOn: configuration.isOn))
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }

    private struct Track: ButtonStyle {
        let tint: Tint
        let isOn: Bool

        func makeBody(configuration: Configuration) -> some View {
            Capsule()
                .fill(Theme.control)
                .overlay { Capsule().fill(tint.gradient).opacity(isOn ? 1 : 0) }
                .frame(width: 36, height: 22)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                        .frame(width: configuration.isPressed ? 23 : 18, height: 18)
                        .padding(2)
                }
                .contentShape(Capsule())
                .animation(.spring(duration: 0.3, bounce: 0.35), value: isOn)
                .animation(.spring(duration: 0.2, bounce: 0.2), value: configuration.isPressed)
        }
    }
}

/// Dims and shrinks a whole row slightly while it is pressed.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1, anchor: .leading)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

extension AnyTransition {
    /// Comes into focus while dropping the last few points into place.
    static var settle: AnyTransition {
        .modifier(active: Settle(progress: 0), identity: Settle(progress: 1))
    }
}

private struct Settle: ViewModifier {
    let progress: Double

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .blur(radius: (1 - progress) * 6)
            .offset(y: (1 - progress) * -6)
    }
}

/// Fades and lifts a view into place, later for a higher `index`, each time `shown` turns true.
struct Entrance: ViewModifier {
    let shown: Bool
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 14)
            .animation(shown ? .spring(duration: 0.5, bounce: 0.25).delay(Double(index) * 0.05) : nil, value: shown)
    }
}

/// The graphite backdrop every window sits on, warmed by the app icon's colours.
struct Backdrop: View {
    var drifts = true
    @State private var drifted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.15, green: 0.16, blue: 0.20), Color(red: 0.09, green: 0.10, blue: 0.13), Color(red: 0.05, green: 0.055, blue: 0.075)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(
                colors: [Tint.brand.end.opacity(0.20), .clear],
                center: drifted ? UnitPoint(x: 0.75, y: 0.1) : .topTrailing, startRadius: 0, endRadius: 420)
            RadialGradient(
                colors: [Tint.brand.start.opacity(0.10), .clear],
                center: drifted ? UnitPoint(x: 0.25, y: 0.9) : .bottomLeading, startRadius: 0, endRadius: 380)
        }
        // Scoped to the glows: withAnimation here would slow every change made in the same update.
        .animation(.easeInOut(duration: 9).repeatForever(autoreverses: true), value: drifted)
        .onAppear {
            guard drifts, !reduceMotion else { return }
            drifted = true
        }
    }
}

/// Fades in and out while active, for a control that is waiting on the user.
struct Pulse: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if active, !reduceMotion {
            content.phaseAnimator([1.0, 0.55]) { view, opacity in
                view.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.7) }
        } else {
            content
        }
    }
}

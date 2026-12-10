// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import SwiftUI

/// How Show Keys looks and which key presses it shows.
@MainActor
final class KeyOverlaySettings: ObservableObject {
    enum Size: String, CaseIterable {
        case small, medium, large

        var title: String { rawValue.capitalized }
        var scale: CGFloat {
            switch self {
            case .small: 0.75
            case .medium: 1
            case .large: 1.35
            }
        }
    }

    enum Position: String, CaseIterable {
        case left, center, right

        var title: String { self == .center ? "Centre" : rawValue.capitalized }
        var alignment: Alignment {
            switch self {
            case .left: .bottomLeading
            case .center: .bottom
            case .right: .bottomTrailing
            }
        }
    }

    enum Keys: String, CaseIterable {
        /// Combinations with ⌘, ⌃ or ⌥, and function keys.
        case shortcuts
        /// Also keys such as ↩, ⎋, ⇥ and the arrows.
        case special
        /// Also letters, digits, Space and ⌫.
        case all

        var title: String {
            switch self {
            case .shortcuts: "Shortcuts"
            case .special: "Shortcuts and special keys"
            case .all: "Every key"
            }
        }
    }

    static let durations = 0.5...5.0

    @Published var size: Size { didSet { save(size.rawValue, "showKeysSize") } }
    @Published var position: Position { didSet { save(position.rawValue, "showKeysPosition") } }
    @Published var duration: Double { didSet { save(duration, "showKeysDuration") } }
    @Published var keys: Keys { didSet { UserDefaults.standard.set(keys.rawValue, forKey: "showKeysKeys") } }
    /// Called after a change to how the overlay looks.
    var onChange: (() -> Void)?

    init() {
        let defaults = UserDefaults.standard
        size = defaults.string(forKey: "showKeysSize").flatMap(Size.init) ?? .medium
        position = defaults.string(forKey: "showKeysPosition").flatMap(Position.init) ?? .center
        keys = defaults.string(forKey: "showKeysKeys").flatMap(Keys.init) ?? .shortcuts
        let saved = defaults.double(forKey: "showKeysDuration")
        duration = saved > 0 ? saved : 1.5
    }

    private func save(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        onChange?()
    }

    var durationLabel: String { "\(duration.formatted()) s" }
}

/// Shows the keys of each shortcut as it is pressed, for screen recordings and demos.
@MainActor
final class KeyOverlay {
    let settings = KeyOverlaySettings()
    private let panel: NSPanel
    private let model = KeyOverlayModel()
    private(set) var isActive = false
    private var token = 0
    private var last = (text: "", time: Date.distantPast)
    /// The text typed since the pill last faded, shown as one run in place of single keys.
    private var typed = ""
    private static let typedLimit = 28

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 150),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: KeyCaps(model: model, settings: settings))
        // Shows a sample, so a change to the size, place or duration can be seen.
        settings.onChange = { [weak self] in self?.show(["⌘", "K"]) }
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        guard !active else { return }
        token += 1
        typed = ""
        model.shown = false
        panel.orderOut(nil)
    }

    /// The caps for a key press, or nil when the setting leaves that key out.
    static func caps(for event: NSEvent, showing keys: KeyOverlaySettings.Keys) -> [String]? {
        guard let name = SmartZoomShortcut.keyName(event) else { return nil }
        let flags = event.modifierFlags.intersection(SmartZoomShortcut.modifierFlags)
        if !isShortcut(event) {
            switch keys {
            case .shortcuts: return nil
            case .special: guard !isTyping(event) else { return nil }
            case .all: break
            }
        }
        return SmartZoomShortcut.symbols(for: flags).map(String.init) + [name]
    }

    private static func isShortcut(_ event: NSEvent) -> Bool {
        SmartZoomShortcut.isFunctionKey(event.keyCode) || !event.modifierFlags.isDisjoint(with: [.command, .control, .option])
    }

    /// Letters, digits and punctuation, and Space and ⌫, which edit text.
    private static func isTyping(_ event: NSEvent) -> Bool {
        !isShortcut(event) && (!SmartZoomShortcut.isNamedKey(event.keyCode) || event.keyCode == 49 || event.keyCode == 51)
    }

    /// Key presses come from the event tap, which also sees other apps' global shortcuts.
    func show(_ event: NSEvent) {
        guard isActive else { return }
        if settings.keys == .all, Self.isTyping(event) {
            type(event)
            return
        }
        guard !event.isARepeat, let keys = Self.caps(for: event, showing: settings.keys) else { return }
        show(keys)
    }

    private func type(_ event: NSEvent) {
        if event.keyCode == 51 {
            guard !typed.isEmpty else { return show(["⌫"]) }
            typed.removeLast()
        } else {
            typed += (event.characters ?? "").filter { !$0.isNewline && $0.unicodeScalars.allSatisfy { $0.value >= 32 && !(0xF700...0xF8FF).contains($0.value) } }
        }
        guard !typed.isEmpty else { return }
        let tail = typed.count > Self.typedLimit ? "…" + typed.suffix(Self.typedLimit) : typed
        // A plain space at either end would not be drawn.
        present([tail.replacingOccurrences(of: " ", with: "\u{00A0}")], isText: true)
    }

    func show(_ keys: [String]) {
        guard isActive else { return }
        let text = keys.joined(separator: " ")
        // One of the app's own shortcuts arrives both as a key press and from its trigger.
        guard text != last.text || Date().timeIntervalSince(last.time) > 0.25 else { return }
        last = (text, Date())
        typed = ""
        present(keys, isText: false)
    }

    private func present(_ keys: [String], isText: Bool) {
        if let screen = NSScreen.main?.visibleFrame {
            let x = switch settings.position {
            case .left: screen.minX
            case .center: screen.midX - panel.frame.width / 2
            case .right: screen.maxX - panel.frame.width
            }
            panel.setFrameOrigin(NSPoint(x: x, y: screen.minY + 40))
        }
        panel.orderFrontRegardless()
        token += 1
        let token = token
        model.keys = keys
        model.isText = isText
        withAnimation(.spring(response: 0.26, dampingFraction: 0.7)) { model.shown = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.duration) { [self] in
            guard token == self.token else { return }
            typed = ""
            withAnimation(.easeOut(duration: 0.25)) { model.shown = false }
        }
    }
}

private extension Alignment {
    var unitPoint: UnitPoint {
        switch self {
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        default: .bottom
        }
    }
}

@MainActor
final class KeyOverlayModel: ObservableObject {
    @Published var keys: [String] = []
    @Published var shown = false
    /// One run of typed text, not a set of keys.
    @Published var isText = false
}

struct KeyCaps: View {
    @ObservedObject var model: KeyOverlayModel
    @ObservedObject var settings: KeyOverlaySettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 7) {
            ForEach(Array(model.keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: model.isText ? 22 : key.count > 1 ? 19 : 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, Theme.Space.m)
                    .frame(minWidth: 52, minHeight: 52)
                    .background(
                        LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.large - 2, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.large - 2, style: .continuous).strokeBorder(.white.opacity(0.25))
                    }
            }
        }
        .padding(10)
        .background(Theme.surface.opacity(0.9), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Tint.brand.gradient.opacity(0.7), lineWidth: 1.5)
        }
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        .scaleEffect(model.shown || reduceMotion ? 1 : 0.8)
        .opacity(model.shown ? 1 : 0)
        .scaleEffect(settings.size.scale, anchor: settings.position.alignment.unitPoint)
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: settings.position.alignment)
    }
}

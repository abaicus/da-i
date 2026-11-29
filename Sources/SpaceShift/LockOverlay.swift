// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import SwiftUI

/// A banner at the top of the screen while Input Lock is on, saying how to unlock.
@MainActor
final class LockOverlay {
    private var panel: NSPanel?
    private let state = LockBannerState()

    /// Shakes the banner to show that input was blocked.
    func nudge() {
        guard panel != nil else { return }
        state.nudges += 1
    }

    func show(locked: String, unlockWith shortcut: String) {
        hide()
        let host = NSHostingView(rootView: LockBanner(state: state, locked: locked, shortcut: shortcut))
        let size = host.fittingSize
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 16))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

@MainActor
final class LockBannerState: ObservableObject {
    @Published var nudges = 0
}

private struct Shake: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(animatableData * .pi * 6), y: 0))
    }
}

struct LockBanner: View {
    @ObservedObject var state = LockBannerState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var locked = "Keyboard and mouse"
    let shortcut: String

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "lock.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Tint.lock.gradient, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                .symbolEffect(.bounce, value: state.nudges)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(locked) locked")
                    .font(Theme.title)
                    .foregroundStyle(Theme.primary)
                Text("Press \(shortcut) to unlock")
                    .font(Theme.body)
                    .foregroundStyle(Theme.secondary)
            }
        }
        .padding(.vertical, Theme.Space.m)
        .padding(.leading, Theme.Space.m)
        .padding(.trailing, Theme.Space.xl)
        .background(Theme.surface, in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
        .modifier(Shake(animatableData: reduceMotion ? 0 : CGFloat(state.nudges)))
        .animation(.easeOut(duration: 0.4), value: state.nudges)
        .padding(Theme.Space.xl)
        .preferredColorScheme(.dark)
    }
}

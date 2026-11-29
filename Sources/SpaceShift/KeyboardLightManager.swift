// SPDX-License-Identifier: GPL-3.0-only

import AppKit

/// The methods used from CoreBrightness's private KeyboardBrightnessClient.
@MainActor @objc private protocol BacklightClient {
    @objc(brightnessForKeyboard:) func brightness(forKeyboard id: UInt64) -> Float
    @objc(setBrightness:forKeyboard:) func setBrightness(_ value: Float, forKeyboard id: UInt64) -> Bool
    @objc(isAutoBrightnessEnabledForKeyboard:) func isAutoBrightnessEnabled(forKeyboard id: UInt64) -> Bool
    @objc(enableAutoBrightness:forKeyboard:) func enableAutoBrightness(_ enabled: Bool, forKeyboard id: UInt64) -> Bool
    @objc(idleDimTimeForKeyboard:) func idleDimTime(forKeyboard id: UInt64) -> Double
    @objc(setIdleDimTime:forKeyboard:) func setIdleDimTime(_ seconds: Double, forKeyboard id: UInt64) -> Bool
    @objc(isBacklightSuppressedOnKeyboard:) func isBacklightSuppressed(onKeyboard id: UInt64) -> Bool
    @objc(isKeyboardBuiltIn:) func isKeyboardBuiltIn(_ id: UInt64) -> Bool
}

/// Reads and sets the built-in keyboard's backlight, the same settings as
/// System Settings › Keyboard.
@MainActor
final class KeyboardLightManager: ObservableObject {
    /// Seconds of inactivity offered before the backlight turns off; 0 is never.
    static let idleOptions: [Double] = [0, 5, 10, 30, 60, 300]
    static let sliderStep = 0.01
    static let shortcutStep = 0.05

    /// False on a Mac without a backlit built-in keyboard.
    let isSupported: Bool
    /// 0 to 1.
    @Published var brightness = 0.0 {
        didSet {
            guard !isSyncing, brightness != oldValue else { return }
            _ = client?.setBrightness(Float(brightness), forKeyboard: keyboard)
        }
    }
    @Published var adjustsAutomatically = false {
        didSet {
            guard !isSyncing, adjustsAutomatically != oldValue else { return }
            _ = client?.enableAutoBrightness(adjustsAutomatically, forKeyboard: keyboard)
        }
    }
    @Published var idleOff = 0.0 {
        didSet {
            guard !isSyncing, idleOff != oldValue else { return }
            _ = client?.setIdleDimTime(idleOff, forKeyboard: keyboard)
        }
    }
    /// macOS keeps the backlight off in a bright room, whatever the level.
    @Published private(set) var isSuppressed = false

    private let client: BacklightClient?
    private let keyboard: UInt64
    private var isSyncing = false

    init() {
        let connection = Self.connect()
        client = connection?.client
        keyboard = connection?.keyboard ?? 0
        isSupported = connection != nil
        refresh()
    }

    private static func connect() -> (client: BacklightClient, keyboard: UInt64)? {
        guard Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")?.load() == true,
              let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        let object = type.init()
        let selector = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard object.responds(to: selector),
              let ids = object.perform(selector)?.takeRetainedValue() as? [NSNumber] else { return nil }
        let client = unsafeBitCast(object, to: BacklightClient.self)
        for id in ids.map(\.uint64Value) where client.isKeyboardBuiltIn(id) {
            return (client, id)
        }
        return nil
    }

    /// Picks up changes made in System Settings or Control Centre.
    func refresh() {
        guard let client else { return }
        isSyncing = true
        defer { isSyncing = false }
        let suppressed = client.isBacklightSuppressed(onKeyboard: keyboard)
        if suppressed != isSuppressed { isSuppressed = suppressed }
        // A suppressed backlight reads as 0, which is not the level it returns to.
        if !suppressed {
            let level = Double(client.brightness(forKeyboard: keyboard))
            if abs(level - brightness) > 0.001 { brightness = level }
        }
        let automatic = client.isAutoBrightnessEnabled(forKeyboard: keyboard)
        if automatic != adjustsAutomatically { adjustsAutomatically = automatic }
        let idle = client.idleDimTime(forKeyboard: keyboard)
        if idle != idleOff { idleOff = idle }
    }

    func step(brighter: Bool) {
        refresh()
        brightness = min(max(brightness + (brighter ? Self.shortcutStep : -Self.shortcutStep), 0), 1)
    }

    var percent: String {
        "\(Int((brightness * 100).rounded()))%"
    }

    var statusLine: String? {
        if !isSupported { return "This Mac has no keyboard backlight" }
        return isSuppressed ? "Off while the room is bright" : nil
    }

    static func idleLabel(_ seconds: Double) -> String {
        switch seconds {
        case 0: "Never"
        case ..<60: "\(Int(seconds)) seconds"
        case 60: "1 minute"
        default: "\(Int(seconds / 60)) minutes"
        }
    }
}

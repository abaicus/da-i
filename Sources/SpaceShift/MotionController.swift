// SPDX-License-Identifier: GPL-3.0-only

import ApplicationServices
import Carbon.HIToolbox
import AppKit
import SwiftUI
import Foundation

@MainActor
final class MotionController: ObservableObject {
    @Published var speed: Double {
        didSet {
            engine.velocity = speed
            storage.set(speed, forKey: speedKey)
        }
    }
    @Published var isEnabled: Bool {
        didSet {
            storage.set(isEnabled, forKey: enabledKey)
            configureEngine()
        }
    }
    @Published var smartZoomShortcut: SmartZoomShortcut? {
        didSet {
            configureEngine()
            storage.set(smartZoomShortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: smartZoomKey)
        }
    }
    /// Tools switched off in Settings are stopped and hidden everywhere.
    @Published var showsSpaceSwitching: Bool {
        didSet {
            storage.set(showsSpaceSwitching, forKey: showsSpaceKey)
            configureEngine()
        }
    }
    @Published var showsSmartZoom: Bool {
        didSet {
            storage.set(showsSmartZoom, forKey: showsZoomKey)
            if !showsSmartZoom, recordingTarget == .smartZoom { stopRecording() }
            configureEngine()
        }
    }
    /// The order of the tools in the window, the menu bar panel and Settings.
    @Published var toolOrder: [Tool] {
        didSet { storage.set(toolOrder.map(\.rawValue), forKey: toolOrderKey) }
    }
    @Published var showsInputLock: Bool {
        didSet {
            storage.set(showsInputLock, forKey: showsLockKey)
            if !showsInputLock, case .inputLock = recordingTarget { stopRecording() }
            configureEngine()
        }
    }
    /// One optional shortcut per thing Input Lock can lock.
    @Published var lockShortcuts: [LockScope: SmartZoomShortcut] {
        didSet {
            configureEngine()
            for scope in LockScope.allCases {
                storage.set(lockShortcuts[scope].flatMap { try? JSONEncoder().encode($0) }, forKey: lockKey(scope))
            }
        }
    }
    @Published var showsKeyboardLight: Bool {
        didSet {
            storage.set(showsKeyboardLight, forKey: showsLightKey)
            if !showsKeyboardLight, case .keyboardLight = recordingTarget { stopRecording() }
            configureEngine()
        }
    }
    @Published var lightShortcuts: [LightStep: SmartZoomShortcut] {
        didSet {
            configureEngine()
            for step in LightStep.allCases {
                storage.set(lightShortcuts[step].flatMap { try? JSONEncoder().encode($0) }, forKey: lightKey(step))
            }
        }
    }
    @Published var showsShowKeys: Bool {
        didSet {
            storage.set(showsShowKeys, forKey: showsKeysKey)
            configureEngine()
        }
    }
    /// Show Keys is off until switched on, unlike the other tools.
    @Published var showKeysEnabled: Bool {
        didSet {
            storage.set(showKeysEnabled, forKey: keysEnabledKey)
            configureEngine()
        }
    }
    let keyboardLight = KeyboardLightManager()
    @Published private(set) var keyboardLocked = false
    @Published private(set) var mouseLocked = false
    var isInputLocked: Bool { keyboardLocked || mouseLocked }
    enum RecordingTarget: Equatable { case smartZoom, inputLock(LockScope), keyboardLight(LightStep) }
    @Published private(set) var recordingTarget: RecordingTarget?
    var isRecordingSmartZoom: Bool { recordingTarget == .smartZoom }
    var isRecordingInputLock: Bool {
        if case .inputLock = recordingTarget { return true }
        return false
    }
    var isRecordingKeyboardLight: Bool {
        if case .keyboardLight = recordingTarget { return true }
        return false
    }
    /// Space switching and every shortcut need the event tap, which needs Accessibility access.
    var needsAccessibility: Bool {
        showsSpaceSwitching || showsSmartZoom || showsInputLock || (showsKeyboardLight && !lightShortcuts.isEmpty)
            || (showsShowKeys && showKeysEnabled)
    }
    private var isTapRunning = false
    @Published private(set) var recordingHint: String?
    @Published private(set) var hasAccessibilityPermission = false
    @Published private(set) var isRunning = false
    @Published private(set) var message = "Starting…"
    /// Name of the app holding Secure Input, which hides all key presses from the app.
    @Published private(set) var keyboardBlocker: String?

    private let engine = HotkeyEngine()
    private let storage = UserDefaults.standard
    private let speedKey = "gestureVelocity"
    private let enabledKey = "acceleratorEnabled"
    private let smartZoomKey = "smartZoomShortcut"
    private let showsSpaceKey = "toolSpaceSwitching"
    private let showsZoomKey = "toolSmartZoom"
    private let showsLockKey = "toolInputLock"
    private let showsLightKey = "toolKeyboardLight"
    private let showsKeysKey = "toolShowKeys"
    private let keysEnabledKey = "showKeysEnabled"
    private let toolOrderKey = "toolOrder"
    private func lightKey(_ step: LightStep) -> String {
        step == .brighter ? "keyboardLightBrighterShortcut" : "keyboardLightDimmerShortcut"
    }
    private func lockKey(_ scope: LockScope) -> String {
        switch scope {
        case .both: "inputLockShortcut"
        case .keyboard: "inputLockKeyboardShortcut"
        case .mouse: "inputLockMouseShortcut"
        }
    }
    private let lockOverlay = LockOverlay()
    private let keyOverlay = KeyOverlay()
    var showKeysSettings: KeyOverlaySettings { keyOverlay.settings }
    private var permissionTimer: Timer?
    private var secureInputTimer: Timer?
    private var recordingMonitor: Any?
    private let permissionGuide = PermissionGuide()

    init() {
        let savedSpeed = storage.double(forKey: speedKey)
        speed = savedSpeed == 0 ? 60 : savedSpeed
        isEnabled = storage.object(forKey: enabledKey) as? Bool ?? true
        showsSpaceSwitching = storage.object(forKey: showsSpaceKey) as? Bool ?? true
        showsSmartZoom = storage.object(forKey: showsZoomKey) as? Bool ?? true
        showsInputLock = storage.object(forKey: showsLockKey) as? Bool ?? true
        showsKeyboardLight = storage.object(forKey: showsLightKey) as? Bool ?? true
        showsShowKeys = storage.object(forKey: showsKeysKey) as? Bool ?? true
        showKeysEnabled = storage.bool(forKey: keysEnabledKey)
        lightShortcuts = [:]
        let savedOrder = (storage.stringArray(forKey: toolOrderKey) ?? []).compactMap(Tool.init(rawValue:))
        toolOrder = savedOrder + Tool.allCases.filter { !savedOrder.contains($0) }
        lockShortcuts = [:]
        smartZoomShortcut = storage.data(forKey: smartZoomKey)
            .flatMap { try? JSONDecoder().decode(SmartZoomShortcut.self, from: $0) }
            .flatMap { $0.conflict == nil ? $0 : nil }
        engine.velocity = speed
        engine.smartZoomShortcut = showsSmartZoom ? smartZoomShortcut : nil
        for scope in LockScope.allCases {
            let saved = storage.data(forKey: lockKey(scope))
                .flatMap { try? JSONDecoder().decode(SmartZoomShortcut.self, from: $0) }
            if let saved, saved.conflict == nil { lockShortcuts[scope] = saved }
        }
        for step in LightStep.allCases {
            let saved = storage.data(forKey: lightKey(step))
                .flatMap { try? JSONDecoder().decode(SmartZoomShortcut.self, from: $0) }
            if let saved, saved.conflict == nil { lightShortcuts[step] = saved }
        }
        engine.onLightStep = { [weak self] step in
            MainActor.assumeIsolated { self?.keyboardLight.step(brighter: step == .brighter) }
        }
        engine.onKeys = { [weak self] keys in
            MainActor.assumeIsolated { self?.keyOverlay.show(keys) }
        }
        engine.onBlockedInput = { [weak self] in
            MainActor.assumeIsolated { self?.lockOverlay.nudge() }
        }
        engine.onLockChange = { [weak self] in
            MainActor.assumeIsolated { self?.inputLockChanged() }
        }
        // Locking the screen or sleeping releases Input Lock, so there is always a way out.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.unlockInput() }
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.unlockInput() }
        }
        refreshPermission()
        if !hasAccessibilityPermission { startPermissionPolling() }
        refreshSecureInput()
        secureInputTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSecureInput() }
        }
    }

    /// Carries settings over from the app's previous bundle identifier, once.
    static func migrateLegacySettings() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migratedLegacySettings") else { return }
        defaults.set(true, forKey: "migratedLegacySettings")
        let legacy = defaults.persistentDomain(forName: "local.spaceshift.app") ?? [:]
        for (key, value) in legacy where !key.hasPrefix("NSWindow") {
            defaults.set(value, forKey: key)
        }
    }

    var approximateMultiplier: String {
        String(format: "%.1f×", speed / 40)
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        )
        message = "Allow Dă-i in System Settings"
        permissionGuide.show()
        startPermissionPolling()
    }

    func refreshPermission() {
        hasAccessibilityPermission = AXIsProcessTrusted()
        if hasAccessibilityPermission { permissionGuide.close() }
        configureEngine()
    }

    func setPreset(_ velocity: Double) {
        speed = velocity
    }

    func smartZoom() {
        guard isRunning else { return }
        engine.smartZoom()
    }

    /// Captures the next shortcut, double-tap or extra mouse button pressed in one of the app's windows.
    func startRecording(_ target: RecordingTarget) {
        guard recordingMonitor == nil else { return }
        // Otherwise the event tap would swallow the current shortcut before it can be re-recorded.
        engine.smartZoomShortcut = nil
        engine.setLockShortcuts([:])
        engine.setLightShortcuts([:])
        recordingTarget = target
        recordingHint = nil
        // A menu bar app's window can be clicked without becoming key, and then sees no key presses.
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.isVisible && $0.canBecomeKey }?.makeKeyAndOrderFront(nil)
        let recorder = ShortcutRecorder()
        recordingMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .flagsChanged, .otherMouseDown]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch recorder.handle(event) {
                case .captured(let shortcut):
                    if let owner = self.owner(of: shortcut, except: target) {
                        self.recordingHint = "\(shortcut.label) is already used for \(owner)"
                        return
                    }
                    self.stopRecording()
                    switch target {
                    case .smartZoom: self.smartZoomShortcut = shortcut
                    case .inputLock(let scope): self.lockShortcuts[scope] = shortcut
                    case .keyboardLight(let step): self.lightShortcuts[step] = shortcut
                    }
                case .hint(let hint):
                    self.recordingHint = hint
                case .cancelled:
                    self.stopRecording()
                case .ignored:
                    break
                }
            }
            return event.type == .flagsChanged ? event : nil
        }
    }

    func stopRecordingSmartZoom() { stopRecording() }

    func stopRecording() {
        if let recordingMonitor { NSEvent.removeMonitor(recordingMonitor) }
        recordingMonitor = nil
        recordingTarget = nil
        recordingHint = nil
        configureEngine()
    }

    private func owner(of shortcut: SmartZoomShortcut, except target: RecordingTarget) -> String? {
        if target != .smartZoom, shortcut == smartZoomShortcut { return "Smart Zoom" }
        for scope in LockScope.allCases where target != .inputLock(scope) && shortcut == lockShortcuts[scope] {
            return "Input Lock"
        }
        for step in LightStep.allCases where target != .keyboardLight(step) && shortcut == lightShortcuts[step] {
            return "Keyboard Light"
        }
        return nil
    }

    /// Locks that input until one of the lock shortcuts releases it.
    func lockInput(_ scope: LockScope) {
        guard showsInputLock, lockShortcuts[scope] != nil, isTapRunning else { return }
        engine.setLock(keyboard: scope != .mouse, mouse: scope != .keyboard)
        inputLockChanged()
    }

    /// The first lock that has a shortcut, for the menu bar panel.
    var primaryLock: (scope: LockScope, shortcut: SmartZoomShortcut)? {
        LockScope.allCases.lazy.compactMap { scope in self.lockShortcuts[scope].map { (scope, $0) } }.first
    }

    /// The shortcut that releases the given lock state, or nil when none can.
    private func unlockLabel(keyboard: Bool, mouse: Bool) -> String? {
        if let both = lockShortcuts[.both] { return both.label }
        let needed = [(keyboard, LockScope.keyboard), (mouse, .mouse)].filter(\.0).map { lockShortcuts[$0.1]?.label }
        guard !needed.contains(nil) else { return nil }
        return needed.compactMap { $0 }.joined(separator: " and ")
    }

    func moveTool(_ tool: Tool, to index: Int) {
        guard let from = toolOrder.firstIndex(of: tool), toolOrder.indices.contains(index), from != index else { return }
        toolOrder.move(fromOffsets: IndexSet(integer: from), toOffset: index > from ? index + 1 : index)
    }

    func unlockInput() {
        guard isInputLocked else { return }
        engine.setLock(keyboard: false, mouse: false)
        inputLockChanged()
    }

    private func inputLockChanged() {
        // Never stay locked without a shortcut that can release it.
        if engine.isLocked, unlockLabel(keyboard: engine.keyboardLocked, mouse: engine.mouseLocked) == nil {
            engine.setLock(keyboard: false, mouse: false)
        }
        keyboardLocked = engine.keyboardLocked
        mouseLocked = engine.mouseLocked
        if let label = unlockLabel(keyboard: keyboardLocked, mouse: mouseLocked), isInputLocked {
            let name = keyboardLocked && mouseLocked ? "Keyboard and mouse" : keyboardLocked ? "Keyboard" : "Mouse"
            lockOverlay.show(locked: name, unlockWith: label)
        } else {
            lockOverlay.hide()
        }
    }

    private func refreshSecureInput() {
        var blocker: String?
        if IsSecureEventInputEnabled() {
            blocker = "another app"
            let root = IORegistryGetRootEntry(kIOMainPortDefault)
            defer { IOObjectRelease(root) }
            let users = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, nil, 0)?
                .takeRetainedValue() as? [[String: Any]]
            if let pid = users?.compactMap({ $0["kCGSSessionSecureInputPID"] as? Int32 }).first,
               let name = NSRunningApplication(processIdentifier: pid)?.localizedName {
                blocker = name
            }
        }
        if blocker != keyboardBlocker { keyboardBlocker = blocker }
    }

    private func configureEngine() {
        let showsKeys = hasAccessibilityPermission && showsShowKeys && showKeysEnabled
        keyOverlay.setActive(showsKeys)
        engine.onKeyDown = showsKeys ? { [weak self] event in
            MainActor.assumeIsolated { self?.keyOverlay.show(event) }
        } : nil
        guard hasAccessibilityPermission else {
            stopEngine()
            message = "Accessibility permission required"
            return
        }
        let accelerates = isEnabled && showsSpaceSwitching
        let zoomShortcut = showsSmartZoom ? smartZoomShortcut : nil
        let lockShortcuts = showsInputLock ? lockShortcuts : [:]
        let lightShortcuts = showsKeyboardLight && keyboardLight.isSupported ? lightShortcuts : [:]
        if recordingTarget == nil {
            engine.smartZoomShortcut = zoomShortcut
            engine.setLockShortcuts(lockShortcuts)
            engine.setLightShortcuts(lightShortcuts)
        }
        if !showsInputLock, engine.isLocked { engine.setLock(keyboard: false, mouse: false) }
        if engine.isLocked || isInputLocked { inputLockChanged() }
        // The shortcuts share the event tap, so it keeps running while Space switching is off.
        guard accelerates || showsKeys || zoomShortcut != nil || !lockShortcuts.isEmpty || !lightShortcuts.isEmpty else {
            stopEngine()
            message = "Paused"
            return
        }

        engine.velocity = speed
        engine.acceleratesSpaces = accelerates
        let tapRunning = engine.start()
        isTapRunning = tapRunning
        isRunning = tapRunning && accelerates
        message = tapRunning ? (accelerates ? "Active" : "Paused") : "Event interception failed"
    }

    private func stopEngine() {
        engine.stop()
        isRunning = false
        isTapRunning = false
        if isInputLocked { inputLockChanged() }
    }

    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard AXIsProcessTrusted() else { return }
            timer.invalidate()
            Task { @MainActor in
                self?.refreshPermission()
            }
        }
    }
}

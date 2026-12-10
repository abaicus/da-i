// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import ApplicationServices
import Foundation

/// What an Input Lock shortcut locks.
enum LockScope: String, CaseIterable, Identifiable {
    case both, keyboard, mouse

    var id: String { rawValue }
}

/// A keyboard backlight shortcut.
enum LightStep: String, CaseIterable, Identifiable {
    case brighter, dimmer

    var id: String { rawValue }
}

/// Replaces real keyboard/trackpad Space switches with a native Dock swipe
/// whose velocity is controlled by the user.
/// Technique adapted from jurplel/InstantSpaceSwitcher (MIT License).
/// macOS 27 IOHID payload based on joshuarli/iss (0BSD License).
final class HotkeyEngine: @unchecked Sendable {
    enum Direction { case left, right }

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var swipeTracking = false
    private var swipeFired = false
    private(set) var isRunning = false
    var velocity: Double = 60
    /// When false the tap only serves Smart Zoom and leaves Space switching to macOS.
    var acceleratesSpaces = true {
        didSet {
            swipeTracking = false
            swipeFired = false
        }
    }
    var smartZoomShortcut: SmartZoomShortcut? {
        get { zoomTrigger.shortcut }
        set { zoomTrigger.shortcut = newValue }
    }
    /// Locked input is swallowed, except the lock shortcuts.
    private(set) var keyboardLocked = false
    /// Clicks, drags, scrolling and trackpad gestures.
    private(set) var mouseLocked = false
    var isLocked: Bool { keyboardLocked || mouseLocked }
    /// Called on the main thread when a lock shortcut changes what is locked.
    var onLockChange: (() -> Void)?
    /// Called on the main thread when a press, click or scroll is swallowed by the lock.
    var onBlockedInput: (() -> Void)?
    /// Called on the main thread when a keyboard backlight shortcut is pressed.
    var onLightStep: ((LightStep) -> Void)?
    /// Called on the main thread with the key caps of one of the app's shortcuts when it fires.
    var onKeys: (([String]) -> Void)?
    /// Called on the main thread for every key press that is not blocked by the lock.
    var onKeyDown: ((NSEvent) -> Void)?
    private var lastBlockedTime: TimeInterval = 0
    private let zoomTrigger = ShortcutTrigger()
    private let lockTriggers: [LockScope: ShortcutTrigger] = [
        .both: ShortcutTrigger(), .keyboard: ShortcutTrigger(), .mouse: ShortcutTrigger(),
    ]

    private let lightTriggers: [LightStep: ShortcutTrigger] = [.brighter: ShortcutTrigger(), .dimmer: ShortcutTrigger()]

    init() {
        zoomTrigger.action = { [unowned self] in
            smartZoom()
            fired(zoomTrigger)
        }
        for (step, trigger) in lightTriggers {
            trigger.repeats = true
            trigger.action = { [unowned self] in
                onLightStep?(step)
                fired(trigger)
            }
        }
        for (scope, trigger) in lockTriggers {
            trigger.action = { [unowned self] in
                toggleLock(scope)
                onLockChange?()
                fired(trigger)
            }
        }
    }

    private func fired(_ trigger: ShortcutTrigger) {
        if let shortcut = trigger.shortcut { onKeys?(shortcut.caps) }
    }

    func setLockShortcuts(_ shortcuts: [LockScope: SmartZoomShortcut]) {
        for (scope, trigger) in lockTriggers where trigger.shortcut != shortcuts[scope] {
            trigger.shortcut = shortcuts[scope]
        }
    }

    func setLightShortcuts(_ shortcuts: [LightStep: SmartZoomShortcut]) {
        for (step, trigger) in lightTriggers where trigger.shortcut != shortcuts[step] {
            trigger.shortcut = shortcuts[step]
        }
    }

    func setLock(keyboard: Bool, mouse: Bool) {
        keyboardLocked = keyboard
        mouseLocked = mouse
    }

    /// The combined shortcut releases whatever is locked; the other two toggle their own half.
    private func toggleLock(_ scope: LockScope) {
        switch scope {
        case .both:
            let lock = !isLocked
            keyboardLocked = lock
            mouseLocked = lock
        case .keyboard:
            keyboardLocked.toggle()
        case .mouse:
            mouseLocked.toggle()
        }
    }

    private var requiresIOHIDPayload: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    }

    func start() -> Bool {
        guard !isRunning else { return true }
        let mask = CGEventMask(1) << CGEventType.keyDown.rawValue
            | CGEventMask(1) << CGEventType.keyUp.rawValue
            | CGEventMask(1) << CGEventType.flagsChanged.rawValue
            | CGEventMask(1) << CGEventType.leftMouseDown.rawValue
            | CGEventMask(1) << CGEventType.rightMouseDown.rawValue
            | CGEventMask(1) << CGEventType.otherMouseDown.rawValue
            | CGEventMask(1) << CGEventType.otherMouseUp.rawValue
            | CGEventMask(1) << CGEventType.leftMouseUp.rawValue
            | CGEventMask(1) << CGEventType.rightMouseUp.rawValue
            | CGEventMask(1) << CGEventType.leftMouseDragged.rawValue
            | CGEventMask(1) << CGEventType.rightMouseDragged.rawValue
            | CGEventMask(1) << CGEventType.otherMouseDragged.rawValue
            | CGEventMask(1) << CGEventType.scrollWheel.rawValue
            | CGEventMask(1) << 14
            | CGEventMask(1) << 29
            | CGEventMask(1) << 30
        let context = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let engine = Unmanaged<HotkeyEngine>.fromOpaque(context).takeUnretainedValue()
                return engine.handle(type: type, event: event)
            },
            userInfo: context
        ) else { return false }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
        return true
    }

    func stop() {
        swipeTracking = false
        swipeFired = false
        zoomTrigger.reset()
        lockTriggers.values.forEach { $0.reset() }
        lightTriggers.values.forEach { $0.reset() }
        setLock(keyboard: false, mouse: false)
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CFRunLoopSourceInvalidate(runLoopSource)
        }
        if let eventTap { CFMachPortInvalidate(eventTap) }
        runLoopSource = nil
        eventTap = nil
        isRunning = false
    }

    func switchSpace(_ direction: Direction) {
        if requiresIOHIDPayload {
            postAugmentedSwipe(direction)
            return
        }

        let sign = direction == .right ? 1.0 : -1.0
        postSwipe(phase: 1, sign: sign)
        postSwipe(phase: 2, sign: sign)
        postSwipe(phase: 4, sign: sign)
    }

    /// Toggles the same content-aware zoom as a two-finger double-tap,
    /// delivered to the window under the pointer.
    func smartZoom() {
        guard let event = CGEvent(source: nil) else { return }
        event.setIntegerValueField(Self.eventTypeField, value: 29)
        event.setIntegerValueField(Self.gestureHIDType, value: 22)
        event.post(tap: .cghidEventTap)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        // Every trigger sees the event, so each keeps its own double-tap state.
        let lockConsumed = lockTriggers.values.map { $0.consume(type: type, event: event) }
        if lockConsumed.contains(true) { return nil }
        let isKeyboard = type == .keyDown || type == .keyUp || type == .flagsChanged || type.rawValue == 14
        if isKeyboard ? keyboardLocked : mouseLocked {
            // A release that leaves no modifier held passes, so apps never see one stuck down.
            let heldModifiers = event.flags.rawValue & (SmartZoomShortcut.modifierMask | CGEventFlags.maskSecondaryFn.rawValue)
            let isAttempt = type == .keyDown || type == .scrollWheel
                || type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
            let now = ProcessInfo.processInfo.systemUptime
            if isAttempt, now - lastBlockedTime > 0.3 {
                lastBlockedTime = now
                onBlockedInput?()
            }
            return type == .flagsChanged && heldModifiers == 0 ? Unmanaged.passUnretained(event) : nil
        }
        if type == .keyDown, let onKeyDown, let pressed = NSEvent(cgEvent: event) { onKeyDown(pressed) }
        if zoomTrigger.consume(type: type, event: event) { return nil }
        let lightConsumed = lightTriggers.values.map { $0.consume(type: type, event: event) }
        if lightConsumed.contains(true) { return nil }
        guard acceleratesSpaces else { return Unmanaged.passUnretained(event) }

        if type == .keyDown || type == .keyUp {
            let flags = event.flags
            let hasControl = flags.contains(.maskControl)
            let hasOtherModifiers = flags.contains(.maskCommand)
                || flags.contains(.maskAlternate) || flags.contains(.maskShift)
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            guard hasControl, !hasOtherModifiers, keyCode == 123 || keyCode == 124 else {
                return Unmanaged.passUnretained(event)
            }
            if isLeftButtonHeld { return Unmanaged.passUnretained(event) }
            if type == .keyDown { switchSpace(keyCode == 123 ? .left : .right) }
            return nil
        }

        let internalType = event.getIntegerValueField(Self.eventTypeField)
        guard internalType == 29 || internalType == 30 else {
            return Unmanaged.passUnretained(event)
        }

        // Synthetic gestures have a process ID; physical HID gestures do not.
        if event.getIntegerValueField(.eventSourceUnixProcessID) != 0 {
            return Unmanaged.passUnretained(event)
        }

        if internalType == 30 {
            guard event.getIntegerValueField(Self.gestureHIDType) == 23,
                  event.getIntegerValueField(Self.swipeMotion) == 1 else {
                return Unmanaged.passUnretained(event)
            }
            switch event.getIntegerValueField(Self.gesturePhase) {
            case 1:
                if isLeftButtonHeld { return Unmanaged.passUnretained(event) }
                swipeTracking = true
                swipeFired = false
                return nil
            case 2:
                if swipeTracking && !swipeFired {
                    let progress = event.getDoubleValueField(Self.swipeProgress)
                    if progress != 0 {
                        swipeFired = true
                        switchSpace(physicalDirection(for: progress))
                    }
                }
                return swipeTracking ? nil : Unmanaged.passUnretained(event)
            case 4:
                let wasTracking = swipeTracking
                if !wasTracking { return Unmanaged.passUnretained(event) }
                if swipeTracking && !swipeFired {
                    let originalVelocity = event.getDoubleValueField(Self.swipeVelocityX)
                    if originalVelocity != 0 {
                        swipeFired = true
                        switchSpace(physicalDirection(for: originalVelocity))
                    }
                }
                swipeTracking = false
                swipeFired = false

                // macOS 27 needs the real terminal event to reach Dock so it
                // can close the physical gesture state after our replacement.
                if requiresIOHIDPayload && wasTracking {
                    event.setDoubleValueField(Self.swipeVelocityX, value: 0)
                    event.setDoubleValueField(Self.swipeVelocityY, value: 0)
                    event.setDoubleValueField(Self.swipeProgress, value: 0)
                    return Unmanaged.passUnretained(event)
                }
                return nil
            case 8:
                if !swipeTracking { return Unmanaged.passUnretained(event) }
                swipeTracking = false
                swipeFired = false
                return nil
            default:
                return swipeTracking ? nil : Unmanaged.passUnretained(event)
            }
        }

        return swipeTracking ? nil : Unmanaged.passUnretained(event)
    }

    // Only macOS's own switch carries a dragged window, so step aside during a drag.
    private var isLeftButtonHeld: Bool {
        CGEventSource.buttonState(.combinedSessionState, button: .left)
    }

    private func physicalDirection(for value: Double) -> Direction {
        return value > 0 ? .right : .left
    }

    private func postSwipe(phase: Int64, sign: Double) {
        guard let event = CGEvent(source: nil) else { return }
        event.setIntegerValueField(Self.eventTypeField, value: 30)
        event.setIntegerValueField(Self.gestureHIDType, value: 23)
        event.setIntegerValueField(Self.gesturePhase, value: phase)
        event.setDoubleValueField(Self.swipeProgress, value: sign * Double(Float.leastNonzeroMagnitude))
        event.setIntegerValueField(Self.swipeMotion, value: 1)
        event.setDoubleValueField(Self.swipeVelocityX, value: sign * velocity)
        event.setDoubleValueField(Self.swipeVelocityY, value: sign * velocity)
        event.post(tap: .cgSessionEventTap)
    }

    /// macOS 27 validates Dock swipes against the raw IOHID event embedded in
    /// serialized CGEvent field 4205. Build the complete sequence first so a
    /// serialization failure cannot leave Dock in a partial gesture state.
    private func postAugmentedSwipe(_ direction: Direction) {
        let phases: [Int64] = [1, 2, 4]
        var events: [CGEvent] = []

        for phase in phases {
            guard let event = makeAugmentedSwipeEvent(phase: phase, direction: direction),
                  let augmented = augmentWithIOHIDPayload(event) else { return }
            events.append(augmented)
        }

        for event in events {
            postPair(dockEvent: event)
        }
    }

    private func makeAugmentedSwipeEvent(phase: Int64, direction: Direction) -> CGEvent? {
        guard let event = CGEvent(source: nil) else { return nil }

        // Direction is reversed in the macOS 27 Dock gesture path.
        let sign = direction == .right ? -1.0 : 1.0
        event.setIntegerValueField(Self.eventTypeField, value: 30)
        event.setIntegerValueField(Self.gestureHIDType, value: 23)
        event.setIntegerValueField(Self.gesturePhase, value: phase)
        // Full travel makes Dock jump instantly; near-zero lets it animate from the release velocity.
        event.setDoubleValueField(Self.swipeProgress, value: sign * 0.0001)
        event.setIntegerValueField(Self.swipeMotion, value: 1)
        event.setIntegerValueField(Self.gesturePhaseAlias, value: phase)
        event.setDoubleValueField(Self.gestureZoomDeltaY, value: 3)
        event.setDoubleValueField(Self.sourceProcessAlias, value: Double(mach_absolute_time()))
        event.setDoubleValueField(Self.swipePositionX, value: 0.1)

        if phase == 4 {
            event.setDoubleValueField(Self.swipeVelocityX, value: sign * velocity)
        }
        return event
    }

    private func postPair(dockEvent: CGEvent) {
        guard let companion = CGEvent(source: nil) else { return }
        companion.setIntegerValueField(Self.eventTypeField, value: 29)
        dockEvent.post(tap: .cgSessionEventTap)
        companion.post(tap: .cgSessionEventTap)
    }

    private func augmentWithIOHIDPayload(_ event: CGEvent) -> CGEvent? {
        guard let serialized = event.data else { return nil }
        var bytes = serialized as Data

        // CGEvent's flattened representation currently uses format version 2.
        guard bytes.count >= 4,
              bytes[0] == 0, bytes[1] == 0, bytes[2] == 0, bytes[3] == 2 else {
            return nil
        }

        let payload = makeIOHIDPayload(for: event)
        guard payload.count <= Int(UInt16.max) else { return nil }

        bytes.append(UInt8((payload.count >> 8) & 0xff))
        bytes.append(UInt8(payload.count & 0xff))
        bytes.append(UInt8((Self.rawIOHIDPayload >> 8) & 0xff))
        bytes.append(UInt8(Self.rawIOHIDPayload & 0xff))
        bytes.append(payload)

        return CGEvent(withDataAllocator: nil, data: bytes as CFData)
    }

    private func makeIOHIDPayload(for event: CGEvent) -> Data {
        let phase = event.getIntegerValueField(Self.gesturePhase)
        let motion = event.getIntegerValueField(Self.swipeMotion)
        let progress = event.getDoubleValueField(Self.swipeProgress)
        let positionX = event.getDoubleValueField(Self.swipePositionX)
        let positionY = event.getDoubleValueField(Self.swipePositionY)
        let velocityX = event.getDoubleValueField(Self.swipeVelocityX)
        let velocityY = event.getDoubleValueField(Self.swipeVelocityY)
        let swipeMask = event.getIntegerValueField(Self.swipeMask)
        let includeVelocity = velocityX != 0 || velocityY != 0 || phase == 4

        var payload = Data()

        // IOHIDSystemQueueElementHeader (28 bytes).
        let timestamp = event.timestamp == 0 ? mach_absolute_time() : event.timestamp
        Self.appendLittleEndian(timestamp, to: &payload)
        Self.appendLittleEndian(UInt64(0), to: &payload) // sender ID
        Self.appendLittleEndian(UInt32(0), to: &payload) // options
        Self.appendLittleEndian(UInt32(0), to: &payload) // attribute length
        Self.appendLittleEndian(UInt32(includeVelocity ? 2 : 1), to: &payload)

        // IOHIDFluidTouchGestureData (40 bytes).
        Self.appendLittleEndian(UInt32(40), to: &payload)
        Self.appendLittleEndian(UInt32(23), to: &payload)
        Self.appendLittleEndian(UInt32(truncatingIfNeeded: phase) << 24, to: &payload)
        Self.appendLittleEndian(UInt32(0), to: &payload) // depth + reserved bytes
        Self.appendLittleEndian(Self.fixed1616(positionX), to: &payload)
        Self.appendLittleEndian(Self.fixed1616(positionY), to: &payload)
        Self.appendLittleEndian(Int32(0), to: &payload)
        Self.appendLittleEndian(UInt32(truncatingIfNeeded: swipeMask), to: &payload)
        Self.appendLittleEndian(UInt16(truncatingIfNeeded: motion), to: &payload)
        Self.appendLittleEndian(UInt16(3), to: &payload) // Dock-primary flavor
        Self.appendLittleEndian(Self.fixed1616(progress), to: &payload)

        if includeVelocity {
            // IOHIDVelocityEventData (28 bytes).
            Self.appendLittleEndian(UInt32(28), to: &payload)
            Self.appendLittleEndian(UInt32(9), to: &payload)
            Self.appendLittleEndian(UInt32(0), to: &payload)
            payload.append(1) // child-event depth
            payload.append(contentsOf: [0, 0, 0])
            Self.appendLittleEndian(Self.fixed1616(velocityX), to: &payload)
            Self.appendLittleEndian(Self.fixed1616(velocityY), to: &payload)
            Self.appendLittleEndian(Int32(0), to: &payload)
        }

        return payload
    }

    private static func fixed1616(_ value: Double) -> Int32 {
        let fixed = Int32(clamping: Int64(value * 65_536))
        if fixed == 0, value != 0 { return value > 0 ? 1 : -1 }
        return fixed
    }

    private static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    private static let eventTypeField = CGEventField(rawValue: 55)!
    private static let gestureHIDType = CGEventField(rawValue: 110)!
    private static let swipeMotion = CGEventField(rawValue: 123)!
    private static let swipeProgress = CGEventField(rawValue: 124)!
    private static let swipeVelocityX = CGEventField(rawValue: 129)!
    private static let swipeVelocityY = CGEventField(rawValue: 130)!
    private static let gesturePhase = CGEventField(rawValue: 132)!
    private static let swipeMask = CGEventField(rawValue: 115)!
    private static let swipePositionX = CGEventField(rawValue: 125)!
    private static let swipePositionY = CGEventField(rawValue: 126)!
    private static let gesturePhaseAlias = CGEventField(rawValue: 134)!
    private static let gestureZoomDeltaY = CGEventField(rawValue: 138)!
    private static let sourceProcessAlias = CGEventField(rawValue: 169)!
    private static let rawIOHIDPayload = 4205
}

/// Recognises one recorded shortcut in the event stream and runs its action.
final class ShortcutTrigger {
    var shortcut: SmartZoomShortcut? {
        didSet { reset() }
    }
    var action: () -> Void = {}
    /// Runs the action again on each key repeat while a key shortcut is held.
    var repeats = false
    private var held = false
    private var lastTapTime: TimeInterval = 0
    private var modifierDownTime: TimeInterval = 0
    private var previousModifiers: UInt64 = 0

    func reset() {
        held = false
        lastTapTime = 0
        modifierDownTime = 0
        previousModifiers = 0
    }

    private static func isClick(_ type: CGEventType) -> Bool {
        type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
    }

    /// Returns true when the event belongs to the shortcut and must not reach apps.
    func consume(type: CGEventType, event: CGEvent) -> Bool {
        guard let shortcut else { return false }
        let modifiers = event.flags.rawValue & SmartZoomShortcut.modifierMask

        switch shortcut.kind {
        case .key, .mouseButton:
            let code: Int64
            let isDown: Bool
            switch (type, shortcut.kind) {
            case (.keyDown, .key), (.keyUp, .key):
                code = event.getIntegerValueField(.keyboardEventKeycode)
                isDown = type == .keyDown
            case (.otherMouseDown, .mouseButton), (.otherMouseUp, .mouseButton):
                code = event.getIntegerValueField(.mouseEventButtonNumber)
                isDown = type == .otherMouseDown
            default:
                return false
            }
            guard code == shortcut.code else { return false }

            // Swallow the release even if the modifiers were let go first.
            if !isDown {
                defer { held = false }
                return held
            }
            guard modifiers == shortcut.modifiers else { return false }
            if !held || repeats { action() }
            held = true
            return true

        case .doubleKey, .keySequence:
            guard type == .keyDown || type == .keyUp else {
                if Self.isClick(type) { lastTapTime = 0 }
                return false
            }
            let second = shortcut.kind == .keySequence ? shortcut.secondCode ?? shortcut.code : shortcut.code
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if type == .keyUp {
                guard keyCode == second, held else { return false }
                held = false
                return true
            }
            guard modifiers == 0, keyCode == shortcut.code || keyCode == second else {
                lastTapTime = 0
                return false
            }
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return held && keyCode == second }

            // The first press still reaches the app; only the second is swallowed.
            let now = ProcessInfo.processInfo.systemUptime
            if keyCode == second, now - lastTapTime < SmartZoomShortcut.doubleTapInterval {
                lastTapTime = 0
                held = true
                action()
                return true
            }
            lastTapTime = keyCode == shortcut.code ? now : 0
            return false

        case .doubleModifier:
            guard type == .flagsChanged else {
                // Any key or click in between means the modifier was used, not tapped.
                if type == .keyDown || Self.isClick(type) {
                    modifierDownTime = 0
                    lastTapTime = 0
                }
                return false
            }
            defer { previousModifiers = modifiers }
            let now = ProcessInfo.processInfo.systemUptime

            if previousModifiers == 0, modifiers == shortcut.modifiers {
                modifierDownTime = now
            } else if modifiers == 0, previousModifiers == shortcut.modifiers,
                      now - modifierDownTime < SmartZoomShortcut.doubleTapInterval {
                modifierDownTime = 0
                if now - lastTapTime < SmartZoomShortcut.doubleTapInterval {
                    lastTapTime = 0
                    action()
                } else {
                    lastTapTime = now
                }
            } else {
                modifierDownTime = 0
                if modifiers != 0 { lastTapTime = 0 }
            }
            return false
        }
    }
}

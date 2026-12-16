import Foundation
import MomoCore
import AppKit
import ApplicationServices

/// Left-hand ergonomic triggers so right-handed users keep their right hand naturally on the trackpad.
public enum HotkeyChoice: String, Codable, CaseIterable, Sendable, Identifiable {
    case controlTilde = "control_tilde"
    case leftControl = "left_control"
    case leftOption = "left_option"
    case holdTilde = "hold_tilde"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .controlTilde: return "Control + ~"
        case .leftControl: return "Left Control"
        case .leftOption: return "Left Option"
        case .holdTilde: return "Hold ~"
        }
    }

    public var shortLabel: String {
        switch self {
        case .controlTilde: return "⌃~"
        case .leftControl: return "Left ⌃"
        case .leftOption: return "Left ⌥"
        case .holdTilde: return "Hold ~"
        }
    }

    public static func loadSaved() -> HotkeyChoice {
        MomoConfig.string(for: "hotkey").flatMap(Self.init(rawValue:)) ?? .controlTilde
    }

    public func save() {
        try? MomoConfig.update(["hotkey": rawValue])
    }
}

/// Global left-hand Push-to-Talk (`Control + ~` default), Double-Tap Menu/Presets trigger,
/// Hands-Free Lock (`Trigger + Space`), and active-only system trackpad gesture suppression.
public final class HotkeyAndGestureGuard: @unchecked Sendable {
    public enum TriggerEvent: Sendable {
        case pushToTalkDown
        case pushToTalkUp
        case openMenu
        case lockEngaged
        case lockReleased
        case escapePressed
    }

    public var onEvent: (@Sendable (TriggerEvent) -> Void)?

    private let lock = NSLock()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var suppressSystemGestures = false
    private var cursorLocked = false
    private var cursorHidden = false
    private var lockedCursorLocation: CGPoint? = nil
    private var hudWindowFrame: CGRect = .zero

    private var hotkey: HotkeyChoice = HotkeyChoice.loadSaved()
    private var isTriggerDown = false
    private var pushToTalkActivated = false
    private var isLocked = false
    private var lastQuickTapTime: TimeInterval = 0
    private var usedOtherKeyWhileHolding = false
    private var pendingHoldWork: DispatchWorkItem?

    // Keycodes: Grave/Tilde = 50, Left Control = 59, Left Option = 58, Space = 49, Escape = 53
    private let tildeKeyCode: Int64 = 50
    private let leftControlKeyCode: Int64 = 59
    private let leftOptionKeyCode: Int64 = 58

    public init() {}

    public static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func setHotkey(_ choice: HotkeyChoice) {
        lock.lock()
        hotkey = choice
        isTriggerDown = false
        pushToTalkActivated = false
        usedOtherKeyWhileHolding = false
        pendingHoldWork?.cancel()
        pendingHoldWork = nil
        lock.unlock()
        choice.save()
    }

    public func setSuppressingSystemGestures(_ enabled: Bool) {
        var shouldLockNow = false
        var shouldUnlockNow = false
        var restorePos: CGPoint? = nil

        lock.lock()
        suppressSystemGestures = enabled
        if enabled && !cursorLocked {
            cursorLocked = true
            cursorHidden = true
            lockedCursorLocation = CGEvent(source: nil)?.location
            shouldLockNow = true
        } else if !enabled && cursorLocked {
            cursorLocked = false
            cursorHidden = false
            restorePos = lockedCursorLocation
            lockedCursorLocation = nil
            shouldUnlockNow = true
        }
        lock.unlock()

        if shouldLockNow {
            CGAssociateMouseAndMouseCursorPosition(boolean_t(0))
            CGDisplayHideCursor(CGMainDisplayID())
            DispatchQueue.main.async {
                NSCursor.hide()
            }
        } else if shouldUnlockNow {
            if let pos = restorePos {
                CGWarpMouseCursorPosition(pos)
            }
            CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
            CGDisplayShowCursor(CGMainDisplayID())
            DispatchQueue.main.async {
                NSCursor.unhide()
            }
        }
    }

    private func releasePointerLockImmediately() {
        lock.lock()
        let wasLocked = cursorLocked
        let wasHidden = cursorHidden
        let restorePos = lockedCursorLocation
        cursorLocked = false
        cursorHidden = false
        lockedCursorLocation = nil
        lock.unlock()

        if wasLocked {
            if let pos = restorePos {
                CGWarpMouseCursorPosition(pos)
            }
            CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
        }
        if wasHidden {
            CGDisplayShowCursor(CGMainDisplayID())
            DispatchQueue.main.async {
                NSCursor.unhide()
            }
        }
    }

    public func setLocked(_ locked: Bool) {
        lock.lock()
        isLocked = locked
        lock.unlock()
    }

    public func updateHUDWindowFrame(_ frame: CGRect) {
        lock.lock()
        hudWindowFrame = frame
        lock.unlock()
    }

    @discardableResult
    public func start() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        if eventTap != nil { return true }

        var mask: CGEventMask = 0
        let standardEvents: [CGEventType] = [
            .flagsChanged,
            .keyDown,
            .keyUp,
            .mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged,
            .scrollWheel
        ]
        for ev in standardEvents {
            mask |= (1 << ev.rawValue)
        }
        let gestureRawValues: [UInt32] = [18, 19, 20, 29, 30, 31, 32, 34]
        for raw in gestureRawValues {
            mask |= (1 << UInt64(raw))
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let guardObj = Unmanaged<HotkeyAndGestureGuard>.fromOpaque(userInfo).takeUnretainedValue()
                return guardObj.handleCGEvent(type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source
        return true
    }

    public func stop() {
        lock.lock()
        pendingHoldWork?.cancel()
        pendingHoldWork = nil
        suppressSystemGestures = false
        lock.unlock()

        releasePointerLockImmediately()

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        let activeHotkey = hotkey
        lock.unlock()

        if type == .keyDown {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

            // Escape failsafe
            if keyCode == 53 {
                lock.lock()
                let wasActive = suppressSystemGestures || isLocked || pushToTalkActivated
                suppressSystemGestures = false
                isLocked = false
                pushToTalkActivated = false
                isTriggerDown = false
                pendingHoldWork?.cancel()
                pendingHoldWork = nil
                let cb = onEvent
                lock.unlock()
                releasePointerLockImmediately()
                if wasActive {
                    cb?(.escapePressed)
                    return nil
                }
            }

            // Space while holding trigger -> Hands-Free Lock
            if keyCode == 49 {
                lock.lock()
                let holding = isTriggerDown
                let locked = isLocked
                let cb = onEvent
                if holding && !locked {
                    isLocked = true
                    pushToTalkActivated = true
                    usedOtherKeyWhileHolding = true
                    pendingHoldWork?.cancel()
                    pendingHoldWork = nil
                    lock.unlock()
                    cb?(.lockEngaged)
                    return nil
                } else if locked {
                    isLocked = false
                    pushToTalkActivated = false
                    lock.unlock()
                    cb?(.lockReleased)
                    return nil
                }
                lock.unlock()
            }

            // Control + ~ (chord trigger — immediate on keyDown, absorbs tilde so no stray character is typed!)
            if activeHotkey == .controlTilde && keyCode == tildeKeyCode && event.flags.contains(.maskControl) {
                if !isRepeat {
                    handleChordDown()
                }
                return nil
            }

            // Hold ~ (solo tilde held > 200ms; quick tap still works normally)
            if activeHotkey == .holdTilde && keyCode == tildeKeyCode && !event.flags.contains(.maskCommand) && !event.flags.contains(.maskControl) {
                if !isRepeat {
                    handleModifierHoldChange(isDown: true, delay: 0.20)
                }
                lock.lock()
                let swallow = pushToTalkActivated || isLocked
                lock.unlock()
                return swallow ? nil : Unmanaged.passUnretained(event)
            }

            // Any normal typing key pressed while holding solo modifier -> cancel pending hold
            lock.lock()
            if isTriggerDown && !pushToTalkActivated {
                usedOtherKeyWhileHolding = true
                pendingHoldWork?.cancel()
                pendingHoldWork = nil
            }
            lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        if type == .keyUp {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if activeHotkey == .controlTilde && keyCode == tildeKeyCode {
                handleChordUp()
                return nil
            }
            if activeHotkey == .holdTilde && keyCode == tildeKeyCode {
                handleModifierHoldChange(isDown: false, delay: 0.20)
                return Unmanaged.passUnretained(event)
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .flagsChanged {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

            if activeHotkey == .controlTilde && !event.flags.contains(.maskControl) {
                // Releasing Control also ends Control + ~ hold cleanly
                lock.lock()
                let wasDown = isTriggerDown
                lock.unlock()
                if wasDown {
                    handleChordUp()
                }
            } else if activeHotkey == .leftControl && keyCode == leftControlKeyCode {
                handleModifierHoldChange(isDown: event.flags.contains(.maskControl), delay: 0.14)
            } else if activeHotkey == .leftOption && keyCode == leftOptionKeyCode {
                handleModifierHoldChange(isDown: event.flags.contains(.maskAlternate), delay: 0.14)
            }
            return Unmanaged.passUnretained(event)
        }

        // Suppress trackpad gestures / scroll / cursor drift ONLY while actively recording
        lock.lock()
        let shouldSuppress = suppressSystemGestures
        lock.unlock()

        if shouldSuppress {
            let rawType = type.rawValue
            let isGestureType = (rawType == 18 || rawType == 19 || rawType == 20 || rawType == 29 || rawType == 30 || rawType == 31 || rawType == 32 || rawType == 34 || type == .scrollWheel)
            if isGestureType {
                return nil
            }
            if type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged || type == .otherMouseDragged {
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Timed Chord Trigger (Control + ~): Hold (>= 180ms) Opens Draw, Quick Tap Toggles Presets

    private let holdThresholdSeconds: TimeInterval = 0.18

    private func handleChordDown() {
        var ev: TriggerEvent? = nil

        lock.lock()
        if isLocked {
            isLocked = false
            isTriggerDown = false
            pushToTalkActivated = false
            pendingHoldWork?.cancel()
            pendingHoldWork = nil
            ev = .lockReleased
        } else if !isTriggerDown {
            isTriggerDown = true
            pushToTalkActivated = false
            usedOtherKeyWhileHolding = false

            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let shouldFire = self.isTriggerDown && !self.usedOtherKeyWhileHolding && !self.isLocked && !self.pushToTalkActivated
                if shouldFire {
                    self.pushToTalkActivated = true
                }
                let cb = self.onEvent
                self.lock.unlock()
                if shouldFire {
                    cb?(.pushToTalkDown)
                }
            }
            pendingHoldWork?.cancel()
            pendingHoldWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + holdThresholdSeconds, execute: work)
        }
        let cb = onEvent
        lock.unlock()

        if let ev { cb?(ev) }
    }

    private func handleChordUp() {
        var ev: TriggerEvent? = nil
        lock.lock()
        let wasDown = isTriggerDown
        isTriggerDown = false
        pendingHoldWork?.cancel()
        pendingHoldWork = nil

        if wasDown && !isLocked {
            if pushToTalkActivated {
                pushToTalkActivated = false
                ev = .pushToTalkUp
            } else if !usedOtherKeyWhileHolding {
                // Released before hold threshold -> quick tap toggles Presets drawer!
                ev = .openMenu
            }
        }
        let cb = onEvent
        lock.unlock()

        if let ev { cb?(ev) }
    }

    // MARK: - Solo Modifier / Hold ~ Trigger (Hold Opens Draw, Quick Tap Toggles Presets)

    private func handleModifierHoldChange(isDown: Bool, delay: TimeInterval) {
        var immediateEvent: TriggerEvent? = nil

        lock.lock()
        let activeChoice = hotkey
        if isDown && !isTriggerDown {
            isTriggerDown = true
            usedOtherKeyWhileHolding = false
            pushToTalkActivated = false

            if isLocked {
                isLocked = false
                pendingHoldWork?.cancel()
                pendingHoldWork = nil
                immediateEvent = .lockReleased
            } else {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.lock.lock()
                    let shouldFire = self.isTriggerDown && !self.usedOtherKeyWhileHolding && !self.isLocked && !self.pushToTalkActivated
                    if shouldFire {
                        self.pushToTalkActivated = true
                    }
                    let cb = self.onEvent
                    self.lock.unlock()
                    if shouldFire {
                        cb?(.pushToTalkDown)
                    }
                }
                pendingHoldWork?.cancel()
                pendingHoldWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + max(delay, holdThresholdSeconds), execute: work)
            }
        } else if !isDown && isTriggerDown {
            isTriggerDown = false
            pendingHoldWork?.cancel()
            pendingHoldWork = nil

            if !isLocked {
                if pushToTalkActivated {
                    pushToTalkActivated = false
                    immediateEvent = .pushToTalkUp
                } else if !usedOtherKeyWhileHolding && activeChoice != .holdTilde {
                    // Quick clean tap of Left Control / Left Option toggles Presets (Hold ~ lets quick tap type `~` normally)
                    immediateEvent = .openMenu
                }
            }
        }
        let cb = onEvent
        lock.unlock()

        if let ev = immediateEvent { cb?(ev) }
    }

    deinit {
        releasePointerLockImmediately()
        stop()
    }
}

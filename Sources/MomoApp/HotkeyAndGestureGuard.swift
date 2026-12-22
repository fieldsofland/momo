import Foundation
import MomoCore
import AppKit
import ApplicationServices
import Carbon.HIToolbox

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

/// Global left-hand Push-to-Talk (`Control + ~` default), Quick-Tap Curves/Motion drawer trigger,
/// Hands-Free Lock (`Trigger + Space`), and active-only system trackpad gesture suppression.
///
/// Reliability architecture:
/// - Default `Control + ~` registers via Carbon `RegisterEventHotKey` (works without Accessibility,
///   survives display/dock hotplugs, sleep/wake, Secure Event Input, and runs at 0% idle CPU).
/// - Keyboard `CGEventTap` runs on its own dedicated background `CFRunLoop` thread and ONLY listens
///   to keyboard events (never `.mouseMoved` or `.scrollWheel`), so high-polling external mice and
///   main-thread display reconfigurations can never time out the hotkey tap.
/// - Recording-only mouse/gesture suppression uses a separate on-demand `CGEventTap` that is only
///   installed while actively drawing and immediately removed on completion.
public final class HotkeyAndGestureGuard: @unchecked Sendable {
    public enum TriggerEvent: Sendable {
        case pushToTalkDown
        case pushToTalkUp
        case openMenu
        case lockEngaged
        case lockReleased
        case escapePressed
    }

    private let lock = NSLock()
    private let pointerOpLock = NSLock()
    private var _onEvent: (@Sendable (TriggerEvent) -> Void)?
    public var onEvent: (@Sendable (TriggerEvent) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onEvent
        }
        set {
            lock.lock()
            _onEvent = newValue
            lock.unlock()
        }
    }

    // Dedicated background thread & CFRunLoop for CGEventTaps (never blocked by main-thread UI/display stalls)
    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?
    private var tapThreadShouldStop = false

    // Tap 1: Keyboard-only tap (flagsChanged, keyDown, keyUp) — 0% idle CPU even with 8kHz gaming mice
    private var keyEventTap: CFMachPort?
    private var keyRunLoopSource: CFRunLoopSource?

    // Tap 2: Recording-only mouse/scroll/gesture suppression tap — only exists while suppressSystemGestures == true
    private var gestureEventTap: CFMachPort?
    private var gestureRunLoopSource: CFRunLoopSource?

    // Carbon system hotkey for Control + ~ (works even without Accessibility & across monitor/dock hotplugs)
    private var carbonHotKeyRef: EventHotKeyRef?
    private var carbonEscapeHotKeyRef: EventHotKeyRef?
    private var carbonEventHandler: EventHandlerRef?
    private var carbonHotKeyActive = false
    private var carbonEscapeHotKeyActive = false
    private let carbonSignature: OSType = 0x4D4F4D4F // 'MOMO'
    private let carbonHotKeyIDValue: UInt32 = 1
    private let carbonEscapeHotKeyIDValue: UInt32 = 2

    private var suppressSystemGestures = false
    private var cursorLocked = false
    private var cursorHidden = false
    private var nsCursorHiddenOnMain = false
    private var pointerLockGeneration: UInt64 = 0
    private var lockedCursorLocation: CGPoint? = nil

    private var hotkey: HotkeyChoice = HotkeyChoice.loadSaved()
    private var isTriggerDown = false
    private var triggerDownTimestamp: TimeInterval = 0
    private var pushToTalkActivated = false
    private var isLocked = false
    private var usedOtherKeyWhileHolding = false
    private var pendingHoldWork: DispatchWorkItem?
    private var isStarted = false

    // Keycodes: Grave/Tilde = 50, Left Control = 59, Left Option = 58, Space = 49, Escape = 53
    private let tildeKeyCode: Int64 = 50
    private let leftControlKeyCode: Int64 = 59
    private let leftOptionKeyCode: Int64 = 58

    public init() {}

    public static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    public static func openAccessibilitySettings() {
        // Trigger macOS's native trust prompt first so Momo is automatically registered in
        // System Settings -> Privacy & Security -> Accessibility on clean machines.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func setHotkey(_ choice: HotkeyChoice) {
        lock.lock()
        hotkey = choice
        resetTriggerStateLocked()
        let started = isStarted
        lock.unlock()
        choice.save()

        if started {
            runOnMainSyncIfNeeded {
                self.syncCarbonHotKeyRegistration()
            }
        }
    }

    public func setSuppressingSystemGestures(_ enabled: Bool) {
        if enabled {
            lock.lock()
            suppressSystemGestures = true
            let generation = pointerLockGeneration
            let hasLiveKeyTap = keyEventTap.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false
            lock.unlock()

            let escapeReachable: Bool
            if hasLiveKeyTap {
                escapeReachable = true
            } else {
                // Without an active keyboard CGEventTap, register a temporary Carbon Escape hotkey
                // so Escape can always break out; if that fails, do not engage pointer lock.
                escapeReachable = runOnMainSyncResult {
                    self.lock.lock()
                    let stillActive = self.suppressSystemGestures && self.pointerLockGeneration == generation
                    self.lock.unlock()
                    guard stillActive else { return false }
                    return self.registerCarbonEscapeHotKeyFallback()
                }
            }

            if hasLiveKeyTap {
                lock.lock()
                let stillWanted = suppressSystemGestures && pointerLockGeneration == generation
                lock.unlock()
                if stillWanted {
                    installGestureSuppressionTapIfNeeded()
                    lock.lock()
                    let stillWantedAfter = suppressSystemGestures && pointerLockGeneration == generation
                    lock.unlock()
                    if !stillWantedAfter {
                        teardownGestureSuppressionTap()
                    }
                }
            }

            guard escapeReachable else { return }

            pointerOpLock.lock()
            lock.lock()
            let shouldLockNow = suppressSystemGestures && pointerLockGeneration == generation && !cursorLocked
            if shouldLockNow {
                cursorLocked = true
                cursorHidden = true
                lockedCursorLocation = CGEvent(source: nil)?.location
            }
            lock.unlock()

            if shouldLockNow {
                CGAssociateMouseAndMouseCursorPosition(boolean_t(0))
                CGDisplayHideCursor(CGMainDisplayID())
            }
            pointerOpLock.unlock()

            if shouldLockNow {
                let hideOnMain: @Sendable () -> Void = { [weak self] in
                    guard let self else { return }
                    self.lock.lock()
                    let stillLocked = self.cursorHidden && self.pointerLockGeneration == generation
                    self.lock.unlock()
                    if stillLocked && !self.nsCursorHiddenOnMain {
                        NSCursor.hide()
                        self.nsCursorHiddenOnMain = true
                    }
                }
                if Thread.isMainThread {
                    hideOnMain()
                } else {
                    DispatchQueue.main.async(execute: hideOnMain)
                }
            }
        } else {
            lock.lock()
            suppressSystemGestures = false
            isLocked = false
            pointerLockGeneration &+= 1
            lock.unlock()

            releasePointerLockImmediately()
        }
    }

    private func releasePointerLockImmediately() {
        pointerOpLock.lock()
        lock.lock()
        pointerLockGeneration &+= 1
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
        }
        pointerOpLock.unlock()

        unregisterCarbonEscapeHotKeyAsyncSafe()
        teardownGestureSuppressionTap()

        let unhideOnMain: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let shouldUnhide = !self.cursorHidden
            self.lock.unlock()
            if shouldUnhide && self.nsCursorHiddenOnMain {
                NSCursor.unhide()
                self.nsCursorHiddenOnMain = false
            }
        }
        if Thread.isMainThread {
            unhideOnMain()
        } else {
            DispatchQueue.main.async(execute: unhideOnMain)
        }
    }

    public func setLocked(_ locked: Bool) {
        lock.lock()
        isLocked = locked
        lock.unlock()
    }

    @discardableResult
    public func start() -> Bool {
        lock.lock()
        isStarted = true
        let activeChoice = hotkey
        lock.unlock()

        runOnMainSyncIfNeeded {
            self.syncCarbonHotKeyRegistration()
        }

        let trusted = AXIsProcessTrusted()
        let tapOK = trusted ? ensureKeyEventTapHealthy(forceRecreate: false) : false

        lock.lock()
        let carbonOK = carbonHotKeyActive
        lock.unlock()

        logStatus("start: accessibility=\(trusted) hotkey=\(activeChoice.rawValue) carbonHotKey=\(carbonOK) keyEventTap=\(tapOK)")
        return tapOK || (activeChoice == .controlTilde && carbonOK)
    }

    /// Periodic liveness check: re-enables or recreates the keyboard CGEventTap if macOS
    /// silently disabled or invalidated it, and ensures the Carbon hotkey is registered.
    @discardableResult
    public func ensureHealthy() -> Bool {
        lock.lock()
        let started = isStarted
        let activeChoice = hotkey
        lock.unlock()
        guard started else { return false }

        runOnMainSyncIfNeeded {
            self.syncCarbonHotKeyRegistration()
        }

        let trusted = AXIsProcessTrusted()
        let tapOK: Bool
        if trusted {
            tapOK = ensureKeyEventTapHealthy(forceRecreate: false)
        } else {
            teardownKeyEventTap()
            teardownGestureSuppressionTap()
            lock.lock()
            let engaged = suppressSystemGestures || cursorLocked
            lock.unlock()
            if engaged {
                let fallbackOK = runOnMainSyncResult {
                    self.lock.lock()
                    let stillEngaged = self.suppressSystemGestures || self.cursorLocked
                    self.lock.unlock()
                    guard stillEngaged else { return true }
                    return self.registerCarbonEscapeHotKeyFallback()
                }
                if !fallbackOK {
                    lock.lock()
                    suppressSystemGestures = false
                    isLocked = false
                    pointerLockGeneration &+= 1
                    lock.unlock()
                    releasePointerLockImmediately()
                }
            }
            tapOK = false
        }

        lock.lock()
        let carbonOK = carbonHotKeyActive
        lock.unlock()

        return tapOK || (activeChoice == .controlTilde && carbonOK)
    }

    /// Called after monitor connect/disconnect or system/display wake.
    /// Clears any stuck chord state (e.g. dropped keyUp across USB dock hotplug),
    /// releases pointer lock, and freshly re-registers Carbon + keyboard CGEventTap.
    public func recoverAfterSystemChange(reason: String) {
        lock.lock()
        let started = isStarted
        suppressSystemGestures = false
        isLocked = false
        resetTriggerStateLocked()
        lock.unlock()

        releasePointerLockImmediately()
        guard started else { return }

        runOnMainSyncIfNeeded {
            self.unregisterCarbonHotKey()
            self.syncCarbonHotKeyRegistration()
        }

        let trusted = AXIsProcessTrusted()
        let tapOK = trusted ? ensureKeyEventTapHealthy(forceRecreate: true) : false

        lock.lock()
        let carbonOK = carbonHotKeyActive
        lock.unlock()

        logStatus("recover(\(reason)): accessibility=\(trusted) carbonHotKey=\(carbonOK) keyEventTap=\(tapOK)")
    }

    public func stop() {
        lock.lock()
        isStarted = false
        isLocked = false
        resetTriggerStateLocked()
        suppressSystemGestures = false
        lock.unlock()

        releasePointerLockImmediately()

        runOnMainSyncIfNeeded {
            self.unregisterCarbonEscapeHotKey()
            self.unregisterCarbonHotKey()
            self.removeCarbonEventHandler()
        }

        teardownKeyEventTap()
        stopTapThread()
    }

    // MARK: - Carbon System HotKey (Control + ~)

    private func installCarbonEventHandlerIfNeeded() {
        guard carbonEventHandler == nil else { return }

        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var handlerRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
                let guardObj = Unmanaged<HotkeyAndGestureGuard>.fromOpaque(userData).takeUnretainedValue()
                return guardObj.handleCarbonHotKeyEvent(eventRef)
            },
            eventTypes.count,
            &eventTypes,
            selfPtr,
            &handlerRef
        )
        if status == noErr {
            carbonEventHandler = handlerRef
        } else {
            logStatus("carbon handler install failed: OSStatus \(status)")
        }
    }

    private func removeCarbonEventHandler() {
        if let handler = carbonEventHandler {
            RemoveEventHandler(handler)
            carbonEventHandler = nil
        }
    }

    private func syncCarbonHotKeyRegistration() {
        lock.lock()
        let choice = hotkey
        lock.unlock()

        guard choice == .controlTilde else {
            unregisterCarbonHotKey()
            return
        }

        installCarbonEventHandlerIfNeeded()
        guard carbonEventHandler != nil else {
            lock.lock()
            carbonHotKeyActive = false
            lock.unlock()
            return
        }

        if carbonHotKeyRef != nil {
            lock.lock()
            carbonHotKeyActive = true
            lock.unlock()
            return
        }

        let hotKeyID = EventHotKeyID(signature: carbonSignature, id: carbonHotKeyIDValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_Grave),
            UInt32(controlKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        lock.lock()
        if status == noErr, let ref {
            carbonHotKeyRef = ref
            carbonHotKeyActive = true
        } else {
            carbonHotKeyRef = nil
            carbonHotKeyActive = false
        }
        lock.unlock()

        if status != noErr {
            logStatus("carbon RegisterEventHotKey(Control+~) failed: OSStatus \(status) — falling back to CGEventTap")
        }
    }

    private func unregisterCarbonHotKey() {
        if let ref = carbonHotKeyRef {
            UnregisterEventHotKey(ref)
            carbonHotKeyRef = nil
        }
        lock.lock()
        carbonHotKeyActive = false
        lock.unlock()
    }

    @discardableResult
    private func registerCarbonEscapeHotKeyFallback() -> Bool {
        installCarbonEventHandlerIfNeeded()
        guard carbonEventHandler != nil else {
            lock.lock()
            carbonEscapeHotKeyActive = false
            lock.unlock()
            return false
        }
        if carbonEscapeHotKeyRef != nil {
            lock.lock()
            carbonEscapeHotKeyActive = true
            lock.unlock()
            return true
        }
        let hotKeyID = EventHotKeyID(signature: carbonSignature, id: carbonEscapeHotKeyIDValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_Escape),
            0,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        lock.lock()
        if status == noErr, let ref {
            carbonEscapeHotKeyRef = ref
            carbonEscapeHotKeyActive = true
            lock.unlock()
            return true
        } else {
            carbonEscapeHotKeyRef = nil
            carbonEscapeHotKeyActive = false
            lock.unlock()
            return false
        }
    }

    private func unregisterCarbonEscapeHotKey() {
        if let ref = carbonEscapeHotKeyRef {
            UnregisterEventHotKey(ref)
            carbonEscapeHotKeyRef = nil
        }
        lock.lock()
        carbonEscapeHotKeyActive = false
        lock.unlock()
    }

    private func unregisterCarbonEscapeHotKeyAsyncSafe() {
        if Thread.isMainThread {
            unregisterCarbonEscapeHotKey()
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let stillInactive = !self.suppressSystemGestures && !self.cursorLocked
                self.lock.unlock()
                if stillInactive {
                    self.unregisterCarbonEscapeHotKey()
                }
            }
        }
    }

    private func handleCarbonHotKeyEvent(_ eventRef: EventRef) -> OSStatus {
        var hotKeyID = EventHotKeyID()
        let err = GetEventParameter(
            eventRef,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard err == noErr, hotKeyID.signature == carbonSignature else {
            return OSStatus(eventNotHandledErr)
        }

        let kind = GetEventKind(eventRef)

        if hotKeyID.id == carbonEscapeHotKeyIDValue {
            if kind == UInt32(kEventHotKeyPressed) {
                lock.lock()
                let wasActive = suppressSystemGestures || isLocked || pushToTalkActivated || cursorLocked
                suppressSystemGestures = false
                isLocked = false
                resetTriggerStateLocked()
                let cb = _onEvent
                lock.unlock()
                releasePointerLockImmediately()
                if wasActive {
                    cb?(.escapePressed)
                }
            }
            return noErr
        }

        guard hotKeyID.id == carbonHotKeyIDValue else {
            return OSStatus(eventNotHandledErr)
        }

        lock.lock()
        let isControlTilde = (hotkey == .controlTilde)
        lock.unlock()
        guard isControlTilde else { return OSStatus(eventNotHandledErr) }

        if kind == UInt32(kEventHotKeyPressed) {
            handleChordDown()
            return noErr
        } else if kind == UInt32(kEventHotKeyReleased) {
            handleChordUp()
            return noErr
        }
        return OSStatus(eventNotHandledErr)
    }

    // MARK: - Dedicated Background CFRunLoop Thread for CGEventTaps

    private func ensureTapRunLoop() -> CFRunLoop? {
        lock.lock()
        if let existing = tapRunLoop {
            lock.unlock()
            return existing
        }
        tapThreadShouldStop = false
        lock.unlock()

        let ready = DispatchSemaphore(value: 0)
        final class RunLoopBox: @unchecked Sendable {
            var runLoop: CFRunLoop?
        }
        let box = RunLoopBox()

        let thread = Thread { [weak self] in
            let rl = CFRunLoopGetCurrent()
            box.runLoop = rl
            // Keep the run loop alive even while zero taps are attached
            var context = CFRunLoopSourceContext()
            context.version = 0
            let keepAliveSource = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context)
            CFRunLoopAddSource(rl, keepAliveSource, .commonModes)
            ready.signal()
            let shouldRun: Bool
            if let self {
                self.lock.lock()
                shouldRun = !self.tapThreadShouldStop
                self.lock.unlock()
            } else {
                shouldRun = false
            }
            if shouldRun {
                CFRunLoopRun()
            }
            if let keepAliveSource {
                CFRunLoopRemoveSource(rl, keepAliveSource, .commonModes)
            }
        }
        thread.name = "com.fieldsofland.momo.event-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()

        lock.lock()
        if tapThreadShouldStop {
            lock.unlock()
            if let rl = box.runLoop {
                CFRunLoopStop(rl)
            }
            return nil
        }
        tapThread = thread
        tapRunLoop = box.runLoop
        let result = tapRunLoop
        lock.unlock()
        return result
    }

    private func performOnTapRunLoop(_ work: @escaping @Sendable () -> Void) {
        lock.lock()
        let rl = tapRunLoop
        lock.unlock()
        guard let rl else { return }

        if CFRunLoopGetCurrent() === rl {
            work()
            return
        }

        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
            work()
            done.signal()
        }
        CFRunLoopWakeUp(rl)
        _ = done.wait(timeout: .now() + 1.0)
    }

    private func stopTapThread() {
        lock.lock()
        tapThreadShouldStop = true
        let rl = tapRunLoop
        tapRunLoop = nil
        tapThread = nil
        lock.unlock()

        if let rl {
            CFRunLoopStop(rl)
        }
    }

    // MARK: - Keyboard CGEventTap (Keyboard Events Only)

    @discardableResult
    private func ensureKeyEventTapHealthy(forceRecreate: Bool) -> Bool {
        guard AXIsProcessTrusted() else { return false }

        if !forceRecreate {
            lock.lock()
            let existingTap = keyEventTap
            lock.unlock()

            if let tap = existingTap {
                if CFMachPortIsValid(tap) {
                    if !CGEvent.tapIsEnabled(tap: tap) {
                        logStatus("keyEventTap was disabled; re-enabling")
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    if CGEvent.tapIsEnabled(tap: tap) {
                        return true
                    }
                }
                logStatus("keyEventTap invalid or failed re-enable; recreating")
            }
        }

        teardownKeyEventTap()

        guard ensureTapRunLoop() != nil else { return false }

        var mask: CGEventMask = 0
        for ev: CGEventType in [.flagsChanged, .keyDown, .keyUp] {
            mask |= (1 << ev.rawValue)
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
                return guardObj.handleKeyCGEvent(type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }

        lock.lock()
        keyEventTap = tap
        keyRunLoopSource = source
        lock.unlock()

        nonisolated(unsafe) let unsafeSource = source
        nonisolated(unsafe) let unsafeTap = tap
        performOnTapRunLoop {
            if let rl = CFRunLoopGetCurrent() {
                CFRunLoopAddSource(rl, unsafeSource, .commonModes)
            }
            CGEvent.tapEnable(tap: unsafeTap, enable: true)
        }

        return CGEvent.tapIsEnabled(tap: tap)
    }

    private func teardownKeyEventTap() {
        lock.lock()
        let tap = keyEventTap
        let source = keyRunLoopSource
        keyEventTap = nil
        keyRunLoopSource = nil
        lock.unlock()

        guard tap != nil || source != nil else { return }

        nonisolated(unsafe) let unsafeTap = tap
        nonisolated(unsafe) let unsafeSource = source
        performOnTapRunLoop {
            if let unsafeTap {
                CGEvent.tapEnable(tap: unsafeTap, enable: false)
                CFMachPortInvalidate(unsafeTap)
            }
            if let unsafeSource, let rl = CFRunLoopGetCurrent() {
                CFRunLoopRemoveSource(rl, unsafeSource, .commonModes)
            }
        }
    }

    // MARK: - On-Demand Gesture & Cursor Suppression CGEventTap (Recording Only)

    private func installGestureSuppressionTapIfNeeded() {
        guard AXIsProcessTrusted() else { return }

        lock.lock()
        if let existing = gestureEventTap, CFMachPortIsValid(existing) {
            lock.unlock()
            CGEvent.tapEnable(tap: existing, enable: true)
            return
        }
        lock.unlock()

        teardownGestureSuppressionTap()
        guard ensureTapRunLoop() != nil else { return }

        var mask: CGEventMask = 0
        let pointerEvents: [CGEventType] = [
            .mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged,
            .scrollWheel
        ]
        for ev in pointerEvents {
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
                return guardObj.handleGestureCGEvent(type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            return
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return
        }

        lock.lock()
        gestureEventTap = tap
        gestureRunLoopSource = source
        lock.unlock()

        nonisolated(unsafe) let unsafeSource = source
        nonisolated(unsafe) let unsafeTap = tap
        performOnTapRunLoop {
            if let rl = CFRunLoopGetCurrent() {
                CFRunLoopAddSource(rl, unsafeSource, .commonModes)
            }
            CGEvent.tapEnable(tap: unsafeTap, enable: true)
        }
    }

    private func teardownGestureSuppressionTap() {
        lock.lock()
        let tap = gestureEventTap
        let source = gestureRunLoopSource
        gestureEventTap = nil
        gestureRunLoopSource = nil
        lock.unlock()

        guard tap != nil || source != nil else { return }

        nonisolated(unsafe) let unsafeTap = tap
        nonisolated(unsafe) let unsafeSource = source
        performOnTapRunLoop {
            if let unsafeTap {
                CGEvent.tapEnable(tap: unsafeTap, enable: false)
                CFMachPortInvalidate(unsafeTap)
            }
            if let unsafeSource, let rl = CFRunLoopGetCurrent() {
                CFRunLoopRemoveSource(rl, unsafeSource, .commonModes)
            }
        }
    }

    // MARK: - Event Tap Callbacks

    private func handleKeyCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = keyEventTap
            lock.unlock()
            if let tap, CFMachPortIsValid(tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        let activeHotkey = hotkey
        let carbonActive = carbonHotKeyActive
        lock.unlock()

        if type == .keyDown {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

            // Escape failsafe
            if keyCode == 53 {
                lock.lock()
                let wasActive = suppressSystemGestures || isLocked || pushToTalkActivated || cursorLocked
                suppressSystemGestures = false
                isLocked = false
                resetTriggerStateLocked()
                let cb = _onEvent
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
                let cb = _onEvent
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

            // Control + ~ (fallback when Carbon RegisterEventHotKey is unavailable)
            if activeHotkey == .controlTilde && keyCode == tildeKeyCode && event.flags.contains(.maskControl) {
                if carbonActive {
                    // Let Carbon handle Control + ~ cleanly without double-firing
                    return Unmanaged.passUnretained(event)
                }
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
                if carbonActive {
                    return Unmanaged.passUnretained(event)
                }
                lock.lock()
                let wasDown = isTriggerDown
                lock.unlock()
                if wasDown {
                    handleChordUp()
                    return nil
                }
                return Unmanaged.passUnretained(event)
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

        return Unmanaged.passUnretained(event)
    }

    private func handleGestureCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = gestureEventTap
            let shouldSuppress = suppressSystemGestures
            lock.unlock()
            if shouldSuppress, let tap, CFMachPortIsValid(tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        let shouldSuppress = suppressSystemGestures
        lock.unlock()

        guard shouldSuppress else {
            return Unmanaged.passUnretained(event)
        }

        let rawType = type.rawValue
        let isGestureType = (rawType == 18 || rawType == 19 || rawType == 20 || rawType == 29 || rawType == 30 || rawType == 31 || rawType == 32 || rawType == 34 || type == .scrollWheel)
        if isGestureType {
            return nil
        }
        if type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged || type == .otherMouseDragged {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }

    // MARK: - Timed Chord Trigger (Control + ~): Hold (>= 180ms) Opens Draw, Quick Tap Toggles Curves

    private let holdThresholdSeconds: TimeInterval = 0.18
    private let staleTriggerTimeoutSeconds: TimeInterval = 10.0

    private func resetTriggerStateLocked() {
        isTriggerDown = false
        triggerDownTimestamp = 0
        pushToTalkActivated = false
        usedOtherKeyWhileHolding = false
        pendingHoldWork?.cancel()
        pendingHoldWork = nil
    }

    private func handleChordDown() {
        var ev: TriggerEvent? = nil
        let now = ProcessInfo.processInfo.systemUptime

        lock.lock()
        // Auto-recover if a previous keyUp was lost (e.g., USB dock / keyboard disconnect)
        if isTriggerDown && !isLocked && (now - triggerDownTimestamp) > staleTriggerTimeoutSeconds {
            resetTriggerStateLocked()
        }

        if isLocked {
            isLocked = false
            resetTriggerStateLocked()
            ev = .lockReleased
        } else if !isTriggerDown {
            isTriggerDown = true
            triggerDownTimestamp = now
            pushToTalkActivated = false
            usedOtherKeyWhileHolding = false

            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let shouldFire = self.isTriggerDown && !self.usedOtherKeyWhileHolding && !self.isLocked && !self.pushToTalkActivated
                if shouldFire {
                    self.pushToTalkActivated = true
                }
                let cb = self._onEvent
                self.lock.unlock()
                if shouldFire {
                    cb?(.pushToTalkDown)
                }
            }
            pendingHoldWork?.cancel()
            pendingHoldWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + holdThresholdSeconds, execute: work)
        }
        let cb = _onEvent
        lock.unlock()

        if let ev { cb?(ev) }
    }

    private func handleChordUp() {
        var ev: TriggerEvent? = nil
        lock.lock()
        let wasDown = isTriggerDown
        isTriggerDown = false
        triggerDownTimestamp = 0
        pendingHoldWork?.cancel()
        pendingHoldWork = nil

        if wasDown && !isLocked {
            if pushToTalkActivated {
                pushToTalkActivated = false
                ev = .pushToTalkUp
            } else if !usedOtherKeyWhileHolding {
                // Released before hold threshold -> quick tap toggles Curves drawer
                ev = .openMenu
            }
        }
        let cb = _onEvent
        lock.unlock()

        if let ev { cb?(ev) }
    }

    // MARK: - Solo Modifier / Hold ~ Trigger (Hold Opens Draw, Quick Tap Toggles Curves)

    private func handleModifierHoldChange(isDown: Bool, delay: TimeInterval) {
        var immediateEvent: TriggerEvent? = nil
        let now = ProcessInfo.processInfo.systemUptime

        lock.lock()
        let activeChoice = hotkey
        if isDown && isTriggerDown && !isLocked && (now - triggerDownTimestamp) > staleTriggerTimeoutSeconds {
            resetTriggerStateLocked()
        }

        if isDown && !isTriggerDown {
            if isLocked {
                isLocked = false
                resetTriggerStateLocked()
                immediateEvent = .lockReleased
            } else {
                isTriggerDown = true
                triggerDownTimestamp = now
                usedOtherKeyWhileHolding = false
                pushToTalkActivated = false

                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.lock.lock()
                    let shouldFire = self.isTriggerDown && !self.usedOtherKeyWhileHolding && !self.isLocked && !self.pushToTalkActivated
                    if shouldFire {
                        self.pushToTalkActivated = true
                    }
                    let cb = self._onEvent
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
            triggerDownTimestamp = 0
            pendingHoldWork?.cancel()
            pendingHoldWork = nil

            if !isLocked {
                if pushToTalkActivated {
                    pushToTalkActivated = false
                    immediateEvent = .pushToTalkUp
                } else if !usedOtherKeyWhileHolding && activeChoice != .holdTilde {
                    // Quick clean tap of Left Control / Left Option toggles Curves (Hold ~ lets quick tap type `~` normally)
                    immediateEvent = .openMenu
                }
            }
        }
        let cb = _onEvent
        lock.unlock()

        if let ev = immediateEvent { cb?(ev) }
    }

    // MARK: - Helpers

    private func runOnMainSyncIfNeeded(_ block: @escaping @Sendable () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.sync(execute: block)
        }
    }

    private func runOnMainSyncResult<T: Sendable>(_ block: @escaping @Sendable () -> T) -> T {
        if Thread.isMainThread {
            return block()
        } else {
            return DispatchQueue.main.sync(execute: block)
        }
    }

    private func logStatus(_ message: String) {
        let line = "[Momo Hotkey] \(message)\n"
        if let data = line.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }

    deinit {
        pendingHoldWork?.cancel()
        pendingHoldWork = nil

        let wasLocked = cursorLocked
        let wasHidden = cursorHidden
        let wasNSCursorHidden = nsCursorHiddenOnMain
        let restorePos = lockedCursorLocation
        cursorLocked = false
        cursorHidden = false
        nsCursorHiddenOnMain = false
        lockedCursorLocation = nil
        suppressSystemGestures = false
        tapThreadShouldStop = true

        if wasLocked {
            if let pos = restorePos {
                CGWarpMouseCursorPosition(pos)
            }
            CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
        }
        if wasHidden {
            CGDisplayShowCursor(CGMainDisplayID())
        }
        if wasNSCursorHidden {
            if Thread.isMainThread {
                NSCursor.unhide()
            } else {
                DispatchQueue.main.async {
                    NSCursor.unhide()
                }
            }
        }

        if let tap = gestureEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            gestureEventTap = nil
        }
        if let tap = keyEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            keyEventTap = nil
        }
        if let rl = tapRunLoop {
            CFRunLoopStop(rl)
            tapRunLoop = nil
        }

        nonisolated(unsafe) let mainRef = carbonHotKeyRef
        nonisolated(unsafe) let escRef = carbonEscapeHotKeyRef
        nonisolated(unsafe) let handlerRef = carbonEventHandler
        carbonHotKeyRef = nil
        carbonEscapeHotKeyRef = nil
        carbonEventHandler = nil

        if mainRef != nil || escRef != nil || handlerRef != nil {
            let cleanupCarbon: @Sendable () -> Void = {
                if let escRef { UnregisterEventHotKey(escRef) }
                if let mainRef { UnregisterEventHotKey(mainRef) }
                if let handlerRef { RemoveEventHandler(handlerRef) }
            }
            if Thread.isMainThread {
                cleanupCarbon()
            } else {
                DispatchQueue.main.async(execute: cleanupCarbon)
            }
        }
    }
}

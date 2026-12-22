import Foundation
import AppKit
import SwiftUI
import Combine
import MomoCore

private extension MotionCurves {
    static var deaseTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
    }
}

final class FloatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Allow the transparent shadow buffer to extend past screen.visibleFrame so the
        // visible card stays pinned cleanly at edgePadding with zero shadow clipping.
        frameRect
    }
}

/// Transparent click-through hosting view:
/// - Only intercepts hits inside the *actual visible morphed pill/card rect*
/// - Any transparent pixel outside the visible card passes mouse clicks straight through to apps behind it!
/// - Supports smooth drag-to-reposition along screen edges with spring-snap release!
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    var visibleRectProvider: (() -> CGRect)?
    var canStartWindowDrag: (() -> Bool)?
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: ((CGPoint) -> Void)?

    private var dragArmed = false
    private var isDraggingWindow = false
    private var dragStartMouseScreen: CGPoint = .zero
    private var dragStartWindowOrigin: CGPoint = .zero
    private var lastMouseScreen: CGPoint = .zero
    private var lastMouseTime: TimeInterval = 0
    private var dragVelocity: CGPoint = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let visibleRect = visibleRectProvider?() else {
            return super.hitTest(point)
        }
        // Slight 2pt forgiving hit cushion around the visible capsule/card
        if visibleRect.insetBy(dx: -2, dy: -2).contains(point) {
            return super.hitTest(point)
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let shouldAllowDrag = canStartWindowDrag?() ?? false
        if shouldAllowDrag, let win = window {
            dragArmed = true
            dragStartMouseScreen = NSEvent.mouseLocation
            dragStartWindowOrigin = win.frame.origin
            lastMouseScreen = dragStartMouseScreen
            lastMouseTime = ProcessInfo.processInfo.systemUptime
            dragVelocity = .zero
            isDraggingWindow = false
        } else {
            dragArmed = false
            isDraggingWindow = false
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        let shouldAllowDrag = dragArmed && (canStartWindowDrag?() ?? false)
        if shouldAllowDrag {
            let cur = NSEvent.mouseLocation
            let dx = cur.x - dragStartMouseScreen.x
            let dy = cur.y - dragStartMouseScreen.y
            if !isDraggingWindow && hypot(dx, dy) > 5.0 {
                isDraggingWindow = true
            }
            if isDraggingWindow {
                let now = ProcessInfo.processInfo.systemUptime
                let dt = max(0.004, now - lastMouseTime)
                dragVelocity = CGPoint(
                    x: (cur.x - lastMouseScreen.x) / dt,
                    y: (cur.y - lastMouseScreen.y) / dt
                )
                lastMouseScreen = cur
                lastMouseTime = now
                let nextOrigin = CGPoint(
                    x: dragStartWindowOrigin.x + dx,
                    y: dragStartWindowOrigin.y + dy
                )
                onDragMoved?(nextOrigin)
                return
            }
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        dragArmed = false
        if isDraggingWindow {
            isDraggingWindow = false
            onDragEnded?(dragVelocity)
            return
        }
        super.mouseUp(with: event)
    }
}

/// Manages the fixed transparent 120Hz morph panel, edge-snapping spring physics,
/// left-hand Push-to-Talk (`Control + ~`), Double-Tap Presets menu, and Wispr-style auto-paste.
@MainActor
public final class HUDController: NSObject {
    public let state: MomoState
    private let hotkeyGuard = HotkeyAndGestureGuard()
    private let springSnapper = WindowSpringSnapper()

    private let panelSize = CGSize(width: 540, height: 540)
    private let clipboard = ClipboardDelivery()
    private let shadowInset: CGFloat = 88
    private let edgePadding: CGFloat = 20

    private var panel: FloatingHUDPanel?
    private var hostingView: PassthroughHostingView<HUDRootView>?
    private enum SwipeAxis { case undecided, horizontal, vertical }
    nonisolated(unsafe) private var localKeyMonitor: Any?
    nonisolated(unsafe) private var localScrollMonitor: Any?
    private var swipeAxis: SwipeAxis = .undecided
    private var swipeStartProgress: Double = 0
    private var swipeAccumX: CGFloat = 0
    private var swipeAccumY: CGFloat = 0
    private var swipeVelocityPagesPerSec: Double = 0
    private var lastSwipeEventTime: TimeInterval = 0
    nonisolated(unsafe) private var stateCancellable: AnyCancellable?
    nonisolated(unsafe) private var editorCancellable: AnyCancellable?
    nonisolated(unsafe) private var lockCancellable: AnyCancellable?
    nonisolated(unsafe) private var accessCheckTimer: Timer?
    nonisolated(unsafe) private var screenFollowTimer: Timer?
    nonisolated(unsafe) private var hotkeyRecoveryWork: DispatchWorkItem?
    nonisolated(unsafe) private var workspaceObservers: [NSObjectProtocol] = []
    private var lastTrackedScreenNumber: NSNumber?
    private var lastTrackedVisibleFrame: CGRect = .zero
    private var isUserDraggingPanel = false
    private var previousApp: NSRunningApplication?

    public init(state: MomoState) {
        self.state = state
        super.init()
    }

    deinit {
        hotkeyRecoveryWork?.cancel()
        accessCheckTimer?.invalidate()
        screenFollowTimer?.invalidate()
        stateCancellable?.cancel()
        editorCancellable?.cancel()
        lockCancellable?.cancel()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
            NotificationCenter.default.removeObserver(obs)
        }
        if let mon = localKeyMonitor {
            NSEvent.removeMonitor(mon)
        }
        if let mon = localScrollMonitor {
            NSEvent.removeMonitor(mon)
        }
        hotkeyGuard.stop()
    }

    public func show() {
        if let existing = panel {
            existing.orderFrontRegardless()
            return
        }

        captureFrontmostAppIfExternal()

        let rootView = HUDRootView(state: state, panelSize: panelSize, shadowInset: shadowInset)
        let hosting = PassthroughHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false

        let initialScreen = activeTargetScreen()
        let visibleFrame = initialScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        lastTrackedScreenNumber = screenNumber(for: initialScreen)
        lastTrackedVisibleFrame = visibleFrame
        let origin = state.anchor.panelOrigin(
            panelSize: panelSize,
            shadowInset: shadowInset,
            edgePadding: edgePadding,
            in: visibleFrame
        )
        let frame = CGRect(origin: origin, size: panelSize)

        let panel = FloatingHUDPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = hosting

        self.panel = panel
        self.hostingView = hosting

        hosting.visibleRectProvider = { [weak self] in
            guard let self else { return .zero }
            return self.state.anchor.visibleRectInPanel(
                cardSize: self.state.visibleCardSize,
                panelSize: self.panelSize,
                shadowInset: self.shadowInset
            )
        }

        // Allow dragging the pill or menu smoothly along screen edges (don't fight trackpad pointer drags while armed/recording)
        hosting.canStartWindowDrag = { [weak self] in
            guard let self else { return false }
            return self.state.phase == .standby || self.state.phase == .menu || self.state.phase == .settings
        }

        hosting.onDragMoved = { [weak self] nextOrigin in
            guard let self, let panel = self.panel else { return }
            self.isUserDraggingPanel = true
            self.springSnapper.stop()
            panel.setFrameOrigin(nextOrigin)
        }

        hosting.onDragEnded = { [weak self] releaseVelocity in
            guard let self else { return }
            self.isUserDraggingPanel = false
            self.snapToNearestEdgeWithSpring(velocity: releaseVelocity)
        }

        panel.orderFrontRegardless()
        setupWiring()
        setupScreenFollowing()
        state.startHardwareCapture()

        _ = hotkeyGuard.start()
        // Continuous lightweight watchdog: picks up newly granted Accessibility AND self-heals
        // any CGEventTap disabled or invalidated by WindowServer across display/dock changes.
        let watchdog = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                self.state.refreshAccessibilityStatus()
                _ = self.hotkeyGuard.ensureHealthy()
            }
        }
        watchdog.tolerance = 0.5
        accessCheckTimer = watchdog
    }

    public func close() {
        springSnapper.stop()
        hotkeyRecoveryWork?.cancel()
        hotkeyRecoveryWork = nil
        accessCheckTimer?.invalidate()
        accessCheckTimer = nil
        screenFollowTimer?.invalidate()
        screenFollowTimer = nil
        stateCancellable?.cancel()
        stateCancellable = nil
        editorCancellable?.cancel()
        editorCancellable = nil
        lockCancellable?.cancel()
        lockCancellable = nil
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
            NotificationCenter.default.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        if let mon = localKeyMonitor {
            NSEvent.removeMonitor(mon)
            localKeyMonitor = nil
        }
        if let mon = localScrollMonitor {
            NSEvent.removeMonitor(mon)
            localScrollMonitor = nil
        }
        hotkeyGuard.stop()
        state.stopHardwareCapture()
        panel?.contentView = nil
        hostingView = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func setupWiring() {
        state.onSuppressionChanged = { [weak self] suppress in
            self?.hotkeyGuard.setSuppressingSystemGestures(suppress)
        }

        state.onHotkeyChanged = { [weak self] choice in
            self?.hotkeyGuard.setHotkey(choice)
        }

        state.onDeliverOutput = { [weak self] analysis, mode in
            guard let self else { return nil }
            let preset = self.state.presets.first(where: { $0.id == analysis.id })
            let payload = RichClipboardPayload.build(
                for: analysis,
                preset: preset,
                format: self.state.preferences.copyFormat,
                preferences: self.state.preferences
            )
            return self.clipboard.deliver(payload, mode: mode, previousApp: self.previousApp)
        }

        state.onDeliverRecipe = { [weak self] recipe, mode in
            guard let self else { return nil }
            let payload = RichClipboardPayload.build(
                for: recipe,
                format: self.state.preferences.copyFormat
            )
            return self.clipboard.deliver(payload, mode: mode, previousApp: self.previousApp)
        }

        hotkeyGuard.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch event {
                case .pushToTalkDown:
                    self.captureFrontmostAppIfExternal()
                    self.followActiveScreenIfNeeded(forceImmediate: true)
                    self.panel?.orderFrontRegardless()
                    self.state.beginPushToTalk()
                case .pushToTalkUp:
                    self.state.endPushToTalk()
                case .openMenu:
                    if self.state.phase == .menu || self.state.phase == .settings {
                        self.state.enterStandby()
                    } else {
                        self.captureFrontmostAppIfExternal()
                        self.followActiveScreenIfNeeded(forceImmediate: true)
                        self.panel?.orderFrontRegardless()
                        self.state.openMenu()
                    }
                case .lockEngaged:
                    self.captureFrontmostAppIfExternal()
                    self.followActiveScreenIfNeeded(forceImmediate: true)
                    self.panel?.orderFrontRegardless()
                    self.state.setHandsFreeLock(true)
                case .lockReleased:
                    self.state.setHandsFreeLock(false)
                case .escapePressed:
                    self.state.handleEscape()
                }
            }
        }

        stateCancellable = state.$phase
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateScreenFollowTimer()
            }

        lockCancellable = state.$isHandsFreeLocked
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] locked in
                self?.hotkeyGuard.setLocked(locked)
            }

        // Editors have text fields, so the panel has to become key for typing to land in them
        editorCancellable = state.$phase
            .removeDuplicates()
            .filter { $0 == .editor || $0 == .recipeEditor }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.captureFrontmostAppIfExternal()
                self.panel?.makeKey()
                NSApp.activate(ignoringOtherApps: true)
            }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalKey(event) ? nil : event
        }

        // Intercept two-finger horizontal trackpad swipes BEFORE SwiftUI's inner vertical NSScrollView consumes them.
        localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
            guard let self else { return event }
            return self.handleMenuSwipeEvent(event) ? nil : event
        }
    }

    // MARK: - Wispr-Style Multi-Screen & Space Following

    private func setupScreenFollowing() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.followActiveScreenIfNeeded(forceImmediate: false)
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.followActiveScreenIfNeeded(forceImmediate: false)
                    self?.panel?.orderFrontRegardless()
                }
            }
        )
        workspaceObservers.append(
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.followActiveScreenIfNeeded(forceImmediate: true)
                    self?.updateScreenFollowTimer()
                    self?.scheduleHotkeyRecovery(reason: "screenParametersChanged")
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.exitActiveCaptureForSystemEvent()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.exitActiveCaptureForSystemEvent()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.exitActiveCaptureForSystemEvent()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.followActiveScreenIfNeeded(forceImmediate: true)
                    self?.updateScreenFollowTimer()
                    self?.scheduleHotkeyRecovery(reason: "systemWake")
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.followActiveScreenIfNeeded(forceImmediate: true)
                    self?.updateScreenFollowTimer()
                    self?.scheduleHotkeyRecovery(reason: "screensWake")
                }
            }
        )

        updateScreenFollowTimer()
    }

    private func exitActiveCaptureForSystemEvent() {
        if state.phase == .armed || state.phase == .recording {
            state.handleEscape()
        } else if state.phase != .standby && !state.isOneShotCapture {
            state.enterStandby()
        }
        hotkeyGuard.setSuppressingSystemGestures(false)
    }

    private func updateScreenFollowTimer() {
        screenFollowTimer?.invalidate()
        screenFollowTimer = nil

        // Only poll for cross-display cursor movement in standby when multiple displays are attached.
        // Single-display Macs rely on app/space/screen-parameter notifications (~0% idle CPU).
        guard panel != nil, state.phase == .standby, NSScreen.screens.count > 1 else { return }

        let timer = Timer.scheduledTimer(withTimeInterval: 0.30, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                self.followActiveScreenIfNeeded(forceImmediate: false)
            }
        }
        timer.tolerance = 0.12
        screenFollowTimer = timer
    }

    private func scheduleHotkeyRecovery(reason: String) {
        hotkeyRecoveryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.state.refreshAccessibilityStatus()
                if self.state.phase == .armed || self.state.phase == .recording {
                    self.state.handleEscape()
                }
                self.hotkeyGuard.recoverAfterSystemChange(reason: reason)
                self.state.restartHardwareCaptureIfActive()
            }
        }
        hotkeyRecoveryWork = work
        // Wait 0.45s for multi-monitor Thunderbolt/DisplayPort EDID handshake to settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func screenNumber(for screen: NSScreen?) -> NSNumber? {
        screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }

    private func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    private func activeTargetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        if let underMouse = screen(containing: mouse) {
            return underMouse
        }
        return NSScreen.main ?? panel?.screen ?? NSScreen.screens.first
    }

    private func followActiveScreenIfNeeded(forceImmediate: Bool) {
        guard let panel, !isUserDraggingPanel else { return }
        // Don't yank the panel away mid-gesture or while inspecting a fresh take unless explicitly triggered
        if !forceImmediate && state.phase != .standby {
            return
        }
        guard let targetScreen = activeTargetScreen() else { return }
        let targetScreenNum = screenNumber(for: targetScreen)
        let targetVisibleFrame = targetScreen.visibleFrame
        let screenChanged = (targetScreenNum != lastTrackedScreenNumber)
        let frameChanged = !targetVisibleFrame.equalTo(lastTrackedVisibleFrame)

        guard screenChanged || frameChanged else { return }

        lastTrackedScreenNumber = targetScreenNum
        lastTrackedVisibleFrame = targetVisibleFrame

        let targetOrigin = state.anchor.panelOrigin(
            panelSize: panelSize,
            shadowInset: shadowInset,
            edgePadding: edgePadding,
            in: targetVisibleFrame
        )

        springSnapper.stop()

        if screenChanged || forceImmediate {
            if screenChanged && !forceImmediate {
                panel.alphaValue = 0.0
                panel.setFrameOrigin(targetOrigin)
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    ctx.timingFunction = MotionCurves.deaseTimingFunction
                    panel.animator().alphaValue = 1.0
                }
            } else {
                panel.alphaValue = 1.0
                panel.setFrameOrigin(targetOrigin)
                panel.orderFrontRegardless()
            }
        } else {
            // Same monitor, visibleFrame shifted (e.g. Dock auto-hide/show) -> smooth settle
            springSnapper.animate(
                from: panel.frame.origin,
                to: targetOrigin,
                initialVelocity: .zero,
                stiffness: 340,
                damping: 32,
                onUpdate: { [weak self] pt in
                    self?.panel?.setFrameOrigin(pt)
                }
            )
        }
    }

    // MARK: - Smooth Spring Edge Snapping

    private func snapToNearestEdgeWithSpring(velocity: CGPoint) {
        guard let panel else { return }

        // Find where the visible pill/card currently is on screen
        let currentVisibleLocal = state.anchor.visibleRectInPanel(
            cardSize: state.visibleCardSize,
            panelSize: panelSize,
            shadowInset: shadowInset
        )
        let cardScreenRect = CGRect(
            x: panel.frame.origin.x + currentVisibleLocal.origin.x,
            y: panel.frame.origin.y + currentVisibleLocal.origin.y,
            width: currentVisibleLocal.width,
            height: currentVisibleLocal.height
        )
        // Project slightly ahead using release velocity for natural flick-to-snap feel
        let projectedCenter = CGPoint(
            x: cardScreenRect.midX + velocity.x * 0.08,
            y: cardScreenRect.midY + velocity.y * 0.08
        )

        let targetScreen = screen(containing: projectedCenter) ?? activeTargetScreen()
        let visibleFrame = targetScreen?.visibleFrame ?? currentScreenVisibleFrame()
        lastTrackedScreenNumber = screenNumber(for: targetScreen)
        lastTrackedVisibleFrame = visibleFrame

        let targetAnchor = ScreenAnchor.nearest(to: projectedCenter, in: visibleFrame)

        // If anchor changed, keep the visible card at the EXACT same visual screen spot during the anchor swap
        // before springing to the new snapped edge!
        if targetAnchor != state.anchor {
            let newLocal = targetAnchor.visibleRectInPanel(
                cardSize: state.visibleCardSize,
                panelSize: panelSize,
                shadowInset: shadowInset
            )
            let compensatedOrigin = CGPoint(
                x: cardScreenRect.origin.x - newLocal.origin.x,
                y: cardScreenRect.origin.y - newLocal.origin.y
            )
            state.setAnchor(targetAnchor)
            panel.setFrameOrigin(compensatedOrigin)
        }

        let targetOrigin = targetAnchor.panelOrigin(
            panelSize: panelSize,
            shadowInset: shadowInset,
            edgePadding: edgePadding,
            in: visibleFrame
        )

        let clampedVel = CGPoint(
            x: max(-1800, min(1800, velocity.x * 0.45)),
            y: max(-1800, min(1800, velocity.y * 0.45))
        )

        springSnapper.animate(
            from: panel.frame.origin,
            to: targetOrigin,
            initialVelocity: clampedVel,
            stiffness: 340,
            damping: 30,
            onUpdate: { [weak self] pt in
                self?.panel?.setFrameOrigin(pt)
            }
        )
    }

    private func currentScreenVisibleFrame() -> CGRect {
        let screen = activeTargetScreen()
        return screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// Keys while the curve editor is open. Text fields receive everything except Escape.
    private func handleEditorKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 { // Escape
            state.closeEditor()
            return true
        }
        let isTyping = panel?.firstResponder is NSTextView

        if event.modifierFlags.contains(.command) {
            // An accessory app has no Edit menu, so nothing else routes the standard editing shortcuts
            let action: Selector
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "v": action = #selector(NSText.paste(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "x": action = #selector(NSText.cut(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            default: return false
            }
            if isTyping {
                return NSApp.sendAction(action, to: nil, from: nil)
            }
            if action == #selector(NSText.paste(_:)), let text = NSPasteboard.general.string(forType: .string) {
                return state.editor.applyPastedCurve(text)
            }
            return false
        }
        if isTyping { return false }

        switch event.keyCode {
        case 36, 76: // Return
            state.saveEditor()
            return true
        case 49: // Space
            state.editor.replay()
            return true
        default:
            return false
        }
    }

    private func handleRecipeEditorKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 { // Escape
            state.closeRecipeEditor()
            return true
        }
        let isTyping = panel?.firstResponder is NSTextView
        if event.modifierFlags.contains(.command), isTyping {
            let action: Selector
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "v": action = #selector(NSText.paste(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "x": action = #selector(NSText.cut(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            default: return false
            }
            return NSApp.sendAction(action, to: nil, from: nil)
        }
        if isTyping { return false }
        if event.keyCode == 36 || event.keyCode == 76 {
            state.saveRecipeEditor()
            return true
        }
        return false
    }

    /// Gesture-driven 1:1 interactive horizontal paging between Curves (0.0) and Motion (1.0).
    /// Tracks finger delta live with rubber-band edge resistance and velocity-projected snap on finger lift.
    private func handleMenuSwipeEvent(_ event: NSEvent) -> Bool {
        guard state.phase == .menu, let panel else {
            return false
        }
        // Keep routing active horizontal swipes through .ended/.cancelled even if the pointer drifts outside the card.
        if swipeAxis != .horizontal {
            let visibleLocal = state.anchor.visibleRectInPanel(
                cardSize: state.visibleCardSize,
                panelSize: panelSize,
                shadowInset: shadowInset
            )
            let visibleScreen = panel.convertToScreen(visibleLocal).insetBy(dx: -4, dy: -4)
            guard visibleScreen.contains(NSEvent.mouseLocation) else {
                return false
            }
        }
        state.touchMenuActivity()

        if event.type == .swipe {
            if abs(event.deltaX) > abs(event.deltaY), abs(event.deltaX) > 0 {
                let target: MenuPage = event.deltaX < 0 ? .motions : .curves
                state.finishInteractiveMenuSwipe(to: target, duration: 0.24)
                return true
            }
            return false
        }

        guard event.type == .scrollWheel else { return false }

        let pageWidth: Double = 258.0
        let now = ProcessInfo.processInfo.systemUptime
        let isStart = event.phase == .began || event.phase == .mayBegin
        let isEnd = event.phase == .ended || event.phase == .cancelled

        if isStart {
            swipeAxis = .undecided
            swipeStartProgress = state.menuPageProgress
            swipeAccumX = 0
            swipeAccumY = 0
            swipeVelocityPagesPerSec = 0
            lastSwipeEventTime = now
            return false
        }

        if isEnd {
            let wasHorizontal = (swipeAxis == .horizontal)
            let velocity = swipeVelocityPagesPerSec
            swipeAxis = .undecided
            swipeAccumX = 0
            swipeAccumY = 0
            swipeVelocityPagesPerSec = 0
            if wasHorizontal {
                // Velocity-projected settle (like native macOS/iOS paging)
                let projected = state.menuPageProgress + velocity * 0.14
                let target: MenuPage = projected >= 0.5 ? .motions : .curves
                let remaining = abs((target == .motions ? 1.0 : 0.0) - state.menuPageProgress)
                let settleDuration = max(0.14, min(0.28, 0.14 + remaining * 0.14))
                state.finishInteractiveMenuSwipe(to: target, duration: settleDuration)
                return true
            }
            return false
        }

        // Ignore macOS scroll inertia after a horizontal swipe settles; let vertical scroll inertia flow natively.
        if event.momentumPhase != [] {
            return swipeAxis == .horizontal || state.isSwipingMenuPage
        }

        // Handle discrete horizontal scroll devices without trackpad gesture phases.
        if event.phase == [] {
            if now - lastSwipeEventTime > 0.28 {
                swipeAxis = .undecided
                swipeStartProgress = state.menuPageProgress
                swipeAccumX = 0
                swipeAccumY = 0
            }
            lastSwipeEventTime = now
            let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.deltaX * 14.0
            let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY * 14.0
            guard abs(dx) > abs(dy) * 1.25, abs(dx) >= 2.0 else { return false }
            let target: MenuPage = dx < 0 ? .motions : .curves
            state.finishInteractiveMenuSwipe(to: target, duration: 0.24)
            return true
        }

        let dt = max(0.004, min(0.08, now - lastSwipeEventTime))
        lastSwipeEventTime = now

        let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.deltaX * 10.0
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY * 10.0
        swipeAccumX += dx
        swipeAccumY += dy

        if swipeAxis == .undecided {
            let travel = hypot(swipeAccumX, swipeAccumY)
            if travel < 3.5 {
                return false
            }
            if abs(swipeAccumX) > abs(swipeAccumY) * 1.15 {
                swipeAxis = .horizontal
            } else {
                swipeAxis = .vertical
                return false
            }
        }

        guard swipeAxis == .horizontal else {
            return false
        }

        // 1:1 finger tracking with tactile rubber-band resistance past the left/right page edges
        let rawProgress = swipeStartProgress - Double(swipeAccumX) / pageWidth
        let rubberProgress: Double
        if rawProgress < 0 {
            rubberProgress = rawProgress / (1.0 + abs(rawProgress) * 4.5)
        } else if rawProgress > 1 {
            let over = rawProgress - 1.0
            rubberProgress = 1.0 + over / (1.0 + over * 4.5)
        } else {
            rubberProgress = rawProgress
        }

        let instVelocity = -(Double(dx) / pageWidth) / dt
        swipeVelocityPagesPerSec = swipeVelocityPagesPerSec * 0.35 + instVelocity * 0.65
        state.updateInteractiveMenuSwipe(progress: rubberProgress)
        return true
    }

    private func handleLocalKey(_ event: NSEvent) -> Bool {
        if state.phase == .editor {
            return handleEditorKey(event)
        }
        if state.phase == .recipeEditor {
            return handleRecipeEditorKey(event)
        }
        if state.phase == .menu {
            if event.keyCode == 123 { // Left arrow -> Curves
                state.finishInteractiveMenuSwipe(to: .curves, duration: 0.24)
                return true
            }
            if event.keyCode == 124 { // Right arrow -> Motion
                state.finishInteractiveMenuSwipe(to: .motions, duration: 0.24)
                return true
            }
        }
        switch event.keyCode {
        case 53: // Escape
            state.handleEscape()
            return true
        case 36, 76: // Return
            if state.phase == .confirmed {
                state.commitTake()
                return true
            } else if state.phase == .recording {
                state.finalizeCurrentTake()
                return true
            }
        case 49: // Space -> Redo (with countdown from Review)
            if state.phase == .confirmed || state.phase == .menu {
                state.armWithCountdown()
                return true
            } else if state.phase == .recording {
                state.finalizeCurrentTake()
                return true
            }
        case 37: // L -> toggle hands-free lock
            if state.phase == .armed || state.phase == .recording || state.phase == .confirmed {
                state.setHandsFreeLock(!state.isHandsFreeLocked)
                return true
            }
        default:
            break
        }
        return false
    }

    private func captureFrontmostAppIfExternal() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return
        }
        previousApp = front
    }
}

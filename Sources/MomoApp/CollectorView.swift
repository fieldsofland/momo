import Foundation
import AppKit
import SwiftUI
import MomoCore

@MainActor
public final class CollectorState: ObservableObject {
    @Published public var isRapidFire: Bool = false
    @Published public var isRecording: Bool = false
    @Published public var activeTouches: [TouchSample] = []
    @Published public var liveTrails: [Int: [TouchSample]] = [:]
    @Published public var liveElapsedMs: Double = 0
    @Published public var totalCount: Int = 0
    @Published public var sessionCount: Int = 0
    @Published public var targetCount: Int = 300
    @Published public var justSavedFlash: Bool = false

    @Published public var recentCaptures: [LabeledCapture] = []
    @Published public var lastCapture: LabeledCapture? = nil
    @Published public var statusMessage: String = "Press Space to start Rapid-Fire capture (Esc to pause)."

    public let store: DatasetStore
    public var onSuppressionChanged: ((Bool) -> Void)?

    private let capture = TrackpadCapture()
    private var currentFrames: [TrackpadFrame] = []
    private var recordingStartMs: Double? = nil
    private var hadAnyTouches = false
    private var waitingForCleanLift = false
    private var finishTimer: Timer? = nil
    private var flashTask: Task<Void, Never>? = nil

    public init(directory: URL, targetCount: Int = 300) {
        self.store = DatasetStore(directory: directory)
        self.targetCount = targetCount
        refreshList()

        capture.onFrame = { [weak self] frame in
            Task { @MainActor [weak self] in
                self?.ingestFrame(frame)
            }
        }
    }

    public func refreshList() {
        let all = store.loadAll()
        totalCount = all.count
        recentCaptures = Array(all.suffix(12).reversed())
        lastCapture = all.last
    }

    public func toggleRapidFire() {
        if isRapidFire {
            pauseRapidFire()
        } else {
            startRapidFire()
        }
    }

    public func startRapidFire() {
        guard !isRapidFire else { return }
        finishTimer?.invalidate()
        finishTimer = nil
        currentFrames.removeAll(keepingCapacity: true)
        activeTouches = []
        liveTrails = [:]
        recordingStartMs = nil
        hadAnyTouches = false
        liveElapsedMs = 0
        waitingForCleanLift = false
        isRecording = false
        isRapidFire = true
        _ = capture.start()
        onSuppressionChanged?(true)
        statusMessage = "Rapid-Fire active — draw, lift, repeat (Space or Esc to pause, Backspace to undo)."
    }

    public func pauseRapidFire() {
        finishTimer?.invalidate()
        finishTimer = nil
        if isRecording && hadAnyTouches {
            finalizeTake(rearm: false)
        }
        isRapidFire = false
        isRecording = false
        activeTouches = []
        liveTrails = [:]
        currentFrames.removeAll(keepingCapacity: true)
        recordingStartMs = nil
        hadAnyTouches = false
        liveElapsedMs = 0
        capture.stop()
        onSuppressionChanged?(false)
        statusMessage = "Paused at \(totalCount) / \(targetCount). Press Space to resume Rapid-Fire."
    }

    public func discardLastCapture() {
        guard let last = lastCapture else { return }
        store.delete(last)
        if sessionCount > 0 { sessionCount -= 1 }
        refreshList()
        statusMessage = "Discarded \(last.id) (\(totalCount) / \(targetCount))."
    }

    public func stopAll() {
        flashTask?.cancel()
        finishTimer?.invalidate()
        finishTimer = nil
        isRapidFire = false
        isRecording = false
        capture.stop()
        onSuppressionChanged?(false)
    }

    private func ingestFrame(_ frame: TrackpadFrame) {
        guard isRapidFire else { return }

        if waitingForCleanLift {
            if frame.touches.isEmpty {
                waitingForCleanLift = false
            }
            return
        }

        if !frame.touches.isEmpty {
            finishTimer?.invalidate()
            finishTimer = nil
            if recordingStartMs == nil {
                recordingStartMs = frame.tMs
                isRecording = true
                liveTrails = [:]
                currentFrames.removeAll(keepingCapacity: true)
            }
            hadAnyTouches = true

            let t0 = recordingStartMs ?? frame.tMs
            let relMs = max(0.0, frame.tMs - t0)
            let relTouches = frame.touches.map { t in
                TouchSample(id: t.id, tMs: relMs, x: t.x, y: t.y, vx: t.vx, vy: t.vy, size: t.size, state: t.state)
            }
            currentFrames.append(TrackpadFrame(tMs: relMs, touches: relTouches, padAspectRatio: frame.padAspectRatio))
            activeTouches = relTouches
            liveElapsedMs = relMs

            var nextTrails = liveTrails
            for t in relTouches {
                var arr = nextTrails[t.id] ?? []
                arr.append(t)
                if arr.count > 450 { arr.removeFirst(arr.count - 450) }
                nextTrails[t.id] = arr
            }
            liveTrails = nextTrails
        } else {
            activeTouches = []
            if isRecording && hadAnyTouches {
                finishTimer?.invalidate()
                // 280 ms lift gap: crisp enough for rapid-fire swipes, forgiving enough for multi-finger staggers
                finishTimer = Timer.scheduledTimer(withTimeInterval: 0.28, repeats: false) { [weak self] timer in
                    guard let self else {
                        timer.invalidate()
                        return
                    }
                    MainActor.assumeIsolated {
                        self.finalizeTake(rearm: true)
                    }
                }
            }
        }
    }

    private func finalizeTake(rearm: Bool) {
        finishTimer?.invalidate()
        finishTimer = nil
        let frames = currentFrames
        currentFrames.removeAll(keepingCapacity: true)
        recordingStartMs = nil
        hadAnyTouches = false
        liveElapsedMs = 0
        isRecording = false
        activeTouches = []

        let maxFingers = frames.map(\.touches.count).max() ?? 0
        let tracks = SignalProcessor.extractTracks(from: frames)
        let maxTravel = tracks.map { tr -> Double in
            guard let a = tr.samples.first, let b = tr.samples.last else { return 0 }
            var total = 0.0
            for i in 1..<tr.samples.count {
                total += hypot(tr.samples[i].x - tr.samples[i - 1].x, tr.samples[i].y - tr.samples[i - 1].y)
            }
            return max(total, hypot(b.x - a.x, b.y - a.y))
        }.max() ?? 0.0

        let isValid = (frames.count >= 5 && maxTravel >= 0.018) || (maxFingers >= 2 && frames.count >= 5)

        if isValid {
            let item = LabeledCapture(label: .freeform, frames: frames)
            do {
                _ = try store.save(item)
                sessionCount += 1
                refreshList()
                let dur = Int(round((frames.last?.tMs ?? 0) - (frames.first?.tMs ?? 0)))
                let fingerStr = maxFingers <= 1 ? "1 finger" : "\(maxFingers) fingers"
                statusMessage = "Saved #\(totalCount) (\(item.id)) / \(fingerStr) / \(dur) ms / \(frames.count) frames"
                triggerSavedFlash()
            } catch {
                statusMessage = "Save failed: \(error.localizedDescription)"
            }
        } else {
            statusMessage = "Ignored tiny tap — keep drawing (Backspace to undo last)."
        }

        liveTrails = [:]
        if !rearm {
            isRapidFire = false
            capture.stop()
            onSuppressionChanged?(false)
        }
    }

    private func triggerSavedFlash() {
        flashTask?.cancel()
        justSavedFlash = true
        flashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 240_000_000)
            guard !Task.isCancelled else { return }
            self?.justSavedFlash = false
        }
    }
}

public struct CollectorRootView: View {
    @ObservedObject var state: CollectorState

    public init(state: CollectorState) {
        self.state = state
    }

    private var progressFraction: CGFloat {
        guard state.targetCount > 0 else { return 0 }
        return min(1.0, CGFloat(state.totalCount) / CGFloat(state.targetCount))
    }

    public var body: some View {
        VStack(spacing: 12) {
            // Header + Progress Toward 300
            VStack(spacing: 8) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rapid-Fire Motion Capture")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.94))
                        Text("Press Space once, then swipe, lift, repeat. Mix eases, springs, bounces, paths, corners, loops, pinches, and staggers.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.52))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 10)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(state.totalCount) / \(state.targetCount)")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(
                                state.justSavedFlash
                                    ? Color(red: 0.45, green: 0.96, blue: 0.72)
                                    : Color(red: 0.34, green: 0.85, blue: 0.64)
                            )
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Color(red: 0.34, green: 0.85, blue: 0.64).opacity(state.justSavedFlash ? 0.28 : 0.14),
                                in: Capsule()
                            )
                        if state.sessionCount > 0 {
                            Text("+\(state.sessionCount) This Session")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.45))
                        }
                    }
                }

                // Clean Progress Track
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(Color(red: 0.34, green: 0.85, blue: 0.64))
                            .frame(width: max(4, geo.size.width * progressFraction))
                            .animation(MotionCurves.dease(duration: 0.20), value: state.totalCount)
                    }
                }
                .frame(height: 4)
            }

            // Large Hero Raw Trackpad Surface
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(red: 0.14, green: 0.145, blue: 0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                state.isRecording
                                    ? Color(red: 0.96, green: 0.46, blue: 0.34)
                                    : (state.justSavedFlash
                                        ? Color(red: 0.34, green: 0.85, blue: 0.64)
                                        : (state.isRapidFire ? Color(red: 0.34, green: 0.85, blue: 0.64).opacity(0.55) : Color.white.opacity(0.12))),
                                lineWidth: (state.isRecording || state.justSavedFlash) ? 2.0 : 1.0
                            )
                    )
                    .animation(MotionCurves.dease(duration: 0.14), value: state.justSavedFlash)

                Canvas { ctx, size in
                    let trailsToDraw: [Int: [TouchSample]]
                    if state.isRecording || !state.liveTrails.isEmpty {
                        trailsToDraw = state.liveTrails
                    } else if let last = state.lastCapture {
                        var map: [Int: [TouchSample]] = [:]
                        for f in last.frames {
                            for t in f.touches {
                                map[t.id, default: []].append(t)
                            }
                        }
                        trailsToDraw = map
                    } else {
                        trailsToDraw = [:]
                    }

                    let sortedIds = trailsToDraw.keys.sorted()
                    for (cIdx, fid) in sortedIds.enumerated() {
                        guard let pts = trailsToDraw[fid], pts.count >= 2 else { continue }
                        let col = FingerPalette.color(for: cIdx)
                        var path = Path()
                        for (i, s) in pts.enumerated() {
                            let p = CGPoint(x: s.x * size.width, y: s.y * size.height)
                            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                        }
                        ctx.stroke(
                            path,
                            with: .color(col.opacity(state.isRecording ? 0.90 : 0.42)),
                            style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
                        )
                    }

                    for (idx, t) in state.activeTouches.enumerated() {
                        let cIdx = sortedIds.firstIndex(of: t.id) ?? idx
                        let col = FingerPalette.color(for: cIdx)
                        let p = CGPoint(x: t.x * size.width, y: t.y * size.height)
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(col))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                if !state.isRecording && !state.isRapidFire {
                    VStack(spacing: 5) {
                        Text("Press Space to Start Rapid-Fire")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.82))
                        Text("Cursor locks while active / Esc pauses anytime")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.42))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if state.isRapidFire && !state.isRecording && state.lastCapture == nil {
                    Text("Draw Any Gesture, Lift Off to Auto-Save")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 0.34, green: 0.85, blue: 0.64).opacity(0.85))
                }

                VStack {
                    HStack {
                        if state.isRapidFire {
                            Text(state.isRecording ? "Recording" : "Ready")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(state.isRecording ? Color(red: 0.96, green: 0.46, blue: 0.34) : Color(red: 0.34, green: 0.85, blue: 0.64))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.42), in: Capsule())
                        }
                        Spacer()
                        if state.justSavedFlash {
                            Text("Saved +1")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color(red: 0.34, green: 0.85, blue: 0.64))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color(red: 0.34, green: 0.85, blue: 0.64).opacity(0.18), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 10)

                    Spacer()

                    HStack {
                        if state.isRecording {
                            let count = max(1, state.activeTouches.count)
                            Text(count == 1 ? "1 Finger" : "\(count) Fingers")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.68))
                        } else if let last = state.lastCapture {
                            Text("Last: \(last.id)")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.44))
                        }
                        Spacer()
                        if state.isRecording {
                            Text("\(Int(round(state.liveElapsedMs))) ms")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.96, green: 0.46, blue: 0.34))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 9)
                }
            }
            .frame(height: 292)

            // Footer Controls
            HStack(spacing: 10) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(state.statusMessage)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()

                Button(state.isRapidFire ? "Pause (Space)" : "Start Rapid-Fire (Space)") {
                    state.toggleRapidFire()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(state.isRapidFire ? Color(red: 0.96, green: 0.46, blue: 0.34) : Color(red: 0.34, green: 0.85, blue: 0.64))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08), in: Capsule())

                Button("Undo Last (⌫)") {
                    state.discardLastCapture()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(state.lastCapture == nil ? 0.28 : 0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08), in: Capsule())
                .disabled(state.lastCapture == nil)
            }
        }
        .padding(16)
        .frame(width: 580, height: 446)
        .background(Color(red: 0.09, green: 0.095, blue: 0.105))
    }

    private var statusColor: Color {
        if state.isRecording { return Color(red: 0.96, green: 0.46, blue: 0.34) }
        if state.isRapidFire { return Color(red: 0.34, green: 0.85, blue: 0.64) }
        return Color.white.opacity(0.35)
    }
}

@MainActor
public final class CollectorController: NSObject, NSWindowDelegate {
    private let state: CollectorState
    private let gestureGuard = HotkeyAndGestureGuard()
    private var window: NSWindow?
    private var keyDownMonitor: Any?

    public init(directory: URL) {
        self.state = CollectorState(directory: directory)
        super.init()
    }

    public func show() {
        let root = CollectorRootView(state: state)
        let hosting = NSHostingView(rootView: root)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 446),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Momo Rapid-Fire Capture"
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = hosting
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win

        gestureGuard.onEvent = { [weak self] event in
            if case .escapePressed = event {
                Task { @MainActor [weak self] in
                    self?.state.pauseRapidFire()
                }
            }
        }

        _ = gestureGuard.start()
        state.onSuppressionChanged = { [weak self] suppress in
            self?.gestureGuard.setSuppressingSystemGestures(suppress)
        }

        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.isARepeat && event.keyCode == 49 { return nil }
            switch event.keyCode {
            case 49: // Space -> toggle Rapid-Fire ON/OFF
                self.state.toggleRapidFire()
                return nil
            case 53: // Escape -> pause immediately and unlock cursor
                if self.state.isRapidFire {
                    self.state.pauseRapidFire()
                    return nil
                }
                return event
            case 51, 6: // Backspace or Z -> undo last capture
                self.state.discardLastCapture()
                return nil
            default:
                return event
            }
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        // Never leave pointer lock engaged if the user switches windows
        if state.isRapidFire {
            state.pauseRapidFire()
        }
    }

    public func windowWillClose(_ notification: Notification) {
        if let m = keyDownMonitor {
            NSEvent.removeMonitor(m)
            keyDownMonitor = nil
        }
        gestureGuard.stop()
        state.stopAll()
        NSApp.stop(nil)
        if let event = NSEvent.otherEvent(
            with: .applicationDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            subtype: 0,
            data1: 0,
            data2: 0
        ) {
            NSApp.postEvent(event, atStart: true)
        }
    }
}

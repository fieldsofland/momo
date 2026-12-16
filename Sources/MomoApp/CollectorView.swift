import Foundation
import AppKit
import SwiftUI
import MomoCore

@MainActor
public final class CollectorState: ObservableObject {
    @Published public var isArmed: Bool = false
    @Published public var isRecording: Bool = false
    @Published public var isLockedHandsFree: Bool = false
    @Published public var activeTouches: [TouchSample] = []
    @Published public var liveTrails: [Int: [TouchSample]] = [:]
    @Published public var liveElapsedMs: Double = 0
    @Published public var totalCount: Int = 0

    @Published public var recentCaptures: [LabeledCapture] = []
    @Published public var lastCapture: LabeledCapture? = nil
    @Published public var statusMessage: String = "Hold Space and do whatever motion feels natural (or press L for 2 hands)."

    public let store: DatasetStore
    public var onSuppressionChanged: ((Bool) -> Void)?

    private let capture = TrackpadCapture()
    private var currentFrames: [TrackpadFrame] = []
    private var recordingStartMs: Double? = nil
    private var hadAnyTouches = false
    private var finishTimer: Timer? = nil

    public init(directory: URL) {
        self.store = DatasetStore(directory: directory)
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

    public func beginSpaceHold() {
        guard !isArmed && !isRecording else { return }
        startCaptureSession(locked: false)
    }

    public func endSpaceHold() {
        guard !isLockedHandsFree else { return }
        if isRecording && hadAnyTouches {
            finalizeTake()
        } else {
            cancelSession()
        }
    }

    public func toggleHandsFreeLock() {
        if isLockedHandsFree {
            if isRecording && hadAnyTouches {
                finalizeTake()
            } else {
                cancelSession()
            }
        } else {
            startCaptureSession(locked: true)
        }
    }

    public func discardLastCapture() {
        guard let last = lastCapture else { return }
        store.delete(last)
        refreshList()
        statusMessage = "Discarded \(last.id). Hold Space to record another."
    }

    public func stopAll() {
        finishTimer?.invalidate()
        finishTimer = nil
        capture.stop()
        onSuppressionChanged?(false)
    }

    private func startCaptureSession(locked: Bool) {
        finishTimer?.invalidate()
        finishTimer = nil
        currentFrames.removeAll(keepingCapacity: true)
        activeTouches = []
        liveTrails = [:]
        recordingStartMs = nil
        hadAnyTouches = false
        liveElapsedMs = 0
        isLockedHandsFree = locked
        isArmed = true
        isRecording = false
        _ = capture.start()
        onSuppressionChanged?(true)
        statusMessage = locked
            ? "2-hand lock active — perform freely on trackpad, lift off when finished."
            : "Capturing raw hardware frames — release Space to save."
    }

    private func cancelSession() {
        finishTimer?.invalidate()
        finishTimer = nil
        isArmed = false
        isRecording = false
        isLockedHandsFree = false
        activeTouches = []
        liveTrails = [:]
        capture.stop()
        onSuppressionChanged?(false)
        statusMessage = "Hold Space and do any motion (or L for 2 hands)."
    }

    private func ingestFrame(_ frame: TrackpadFrame) {
        guard isArmed || isRecording else { return }

        if !frame.touches.isEmpty {
            finishTimer?.invalidate()
            finishTimer = nil
            if recordingStartMs == nil {
                recordingStartMs = frame.tMs
                isRecording = true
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
                if arr.count > 300 { arr.removeFirst(arr.count - 300) }
                nextTrails[t.id] = arr
            }
            liveTrails = nextTrails
        } else {
            activeTouches = []
            if isLockedHandsFree && isRecording && hadAnyTouches {
                finishTimer?.invalidate()
                finishTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.finalizeTake()
                    }
                }
            }
        }
    }

    private func finalizeTake() {
        finishTimer?.invalidate()
        finishTimer = nil
        let frames = currentFrames
        isArmed = false
        isRecording = false
        isLockedHandsFree = false
        capture.stop()
        onSuppressionChanged?(false)

        guard frames.count >= 4 else {
            statusMessage = "Too short — hold Space and perform a gesture."
            return
        }

        let item = LabeledCapture(label: .freeform, frames: frames)
        do {
            _ = try store.save(item)
            refreshList()
            let dur = Int(round((frames.last?.tMs ?? 0) - (frames.first?.tMs ?? 0)))
            let maxFingers = frames.map(\.touches.count).max() ?? 1
            let fingerStr = maxFingers == 1 ? "1 finger" : "\(maxFingers) fingers"
            statusMessage = "Saved #\(totalCount) (\(item.id)) / \(fingerStr) / \(dur) ms / \(frames.count) frames"
        } catch {
            statusMessage = "Save failed: \(error.localizedDescription)"
        }
    }
}

public struct CollectorRootView: View {
    @ObservedObject var state: CollectorState

    public init(state: CollectorState) {
        self.state = state
    }

    public var body: some View {
        VStack(spacing: 14) {
            // Clean Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Freeform Trackpad Capture")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.94))
                    Text("Do whatever feels natural — no categories. AI will classify every take afterward.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                Spacer()
                Text("\(state.totalCount) Captured")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.34, green: 0.85, blue: 0.64))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.34, green: 0.85, blue: 0.64).opacity(0.14), in: Capsule())
            }

            // Large Hero Raw Trackpad Surface
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(red: 0.16, green: 0.165, blue: 0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                state.isRecording
                                    ? Color(red: 0.96, green: 0.46, blue: 0.34)
                                    : (state.isArmed ? Color(red: 0.34, green: 0.85, blue: 0.64).opacity(0.75) : Color.white.opacity(0.12)),
                                lineWidth: state.isRecording ? 1.8 : 1.0
                            )
                    )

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
                            with: .color(col.opacity(state.isRecording ? 0.85 : 0.45)),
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

                if !state.isRecording && state.lastCapture == nil {
                    VStack(spacing: 4) {
                        Text(state.isArmed ? "Move on Trackpad" : "Hold Space to Capture")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(state.isArmed ? 0.88 : 0.45))
                        Text("Press L for hands-free 2-hand capture")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.white.opacity(0.32))
                    }
                }

                VStack {
                    Spacer()
                    HStack {
                        if state.isRecording {
                            let count = max(1, state.activeTouches.count)
                            Text(count == 1 ? "1 Finger" : "\(count) Fingers")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.65))
                        } else if let last = state.lastCapture {
                            Text("Last: \(last.id)")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.42))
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
            .frame(height: 270)

            // Footer Bar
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

                Button("2-Hand Lock (L)") {
                    state.toggleHandsFreeLock()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(state.isLockedHandsFree ? Color(red: 0.96, green: 0.46, blue: 0.34) : Color.white.opacity(0.75))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08), in: Capsule())

                Button("Undo Last") {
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
        .frame(width: 540, height: 396)
        .background(Color(red: 0.09, green: 0.095, blue: 0.105))
    }

    private var statusColor: Color {
        if state.isRecording { return Color(red: 0.96, green: 0.46, blue: 0.34) }
        if state.isArmed { return Color(red: 0.34, green: 0.85, blue: 0.64) }
        return Color.white.opacity(0.35)
    }
}

@MainActor
public final class CollectorController: NSObject, NSWindowDelegate {
    private let state: CollectorState
    private let gestureGuard = HotkeyAndGestureGuard()
    private var window: NSWindow?
    private var keyDownMonitor: Any?
    private var keyUpMonitor: Any?

    public init(directory: URL) {
        self.state = CollectorState(directory: directory)
        super.init()
    }

    public func show() {
        let root = CollectorRootView(state: state)
        let hosting = NSHostingView(rootView: root)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 396),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Momo Freeform Capture"
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = hosting
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win

        _ = gestureGuard.start()
        state.onSuppressionChanged = { [weak self] suppress in
            self?.gestureGuard.setSuppressingSystemGestures(suppress)
        }

        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.isARepeat && event.keyCode == 49 { return nil }
            switch event.keyCode {
            case 49: // Space hold -> freeform raw capture
                self.state.beginSpaceHold()
                return nil
            case 37: // L -> 2-hand lock
                self.state.toggleHandsFreeLock()
                return nil
            case 51: // Backspace -> undo last
                self.state.discardLastCapture()
                return nil
            default:
                return event
            }
        }

        keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 49 {
                self.state.endSpaceHold()
                return nil
            }
            return event
        }
    }

    public func windowWillClose(_ notification: Notification) {
        if let m = keyDownMonitor { NSEvent.removeMonitor(m) }
        if let m = keyUpMonitor { NSEvent.removeMonitor(m) }
        gestureGuard.stop()
        state.stopAll()
        NSApp.stop(nil)
    }
}

import Foundation
import AppKit
import SwiftUI
import MotionPadCore

@MainActor
public final class CollectorState: ObservableObject {
    @Published public var selectedLabel: CaptureLabel = .easeOut
    @Published public var isArmed: Bool = false
    @Published public var isRecording: Bool = false
    @Published public var isLockedHandsFree: Bool = false
    @Published public var activeTouches: [TouchSample] = []
    @Published public var liveTrails: [Int: [TouchSample]] = [:]
    @Published public var liveElapsedMs: Double = 0
    @Published public var counts: [CaptureLabel: Int] = [:]
    @Published public var totalCount: Int = 0

    @Published public var lastCapture: LabeledCapture? = nil
    @Published public var lastAnalysis: MotionAnalysis? = nil
    @Published public var lastMatched: Bool? = nil
    @Published public var statusMessage: String = "Press 1–9 to pick a label, hold Space to record (or press L for 2-hand lock)."

    public let store: DatasetStore
    public var onSuppressionChanged: ((Bool) -> Void)?

    private let capture = TrackpadCapture()
    private var currentFrames: [TrackpadFrame] = []
    private var recordingStartMs: Double? = nil
    private var hadAnyTouches = false
    private var finishTimer: Timer? = nil

    public init(directory: URL) {
        self.store = DatasetStore(directory: directory)
        refreshCounts()

        capture.onFrame = { [weak self] frame in
            Task { @MainActor [weak self] in
                self?.ingestFrame(frame)
            }
        }
    }

    public func refreshCounts() {
        let all = store.loadAll()
        totalCount = all.count
        var map: [CaptureLabel: Int] = [:]
        for item in all {
            map[item.label, default: 0] += 1
        }
        counts = map
    }

    public func selectLabel(_ label: CaptureLabel) {
        selectedLabel = label
        statusMessage = "Label: \(label.displayTitle) — hold Space and perform on trackpad (or press L for 2 hands)."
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
        lastCapture = nil
        lastAnalysis = nil
        lastMatched = nil
        refreshCounts()
        statusMessage = "Discarded \(last.id). Hold Space to record again."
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
            ? "Hands-free locked (\(selectedLabel.displayTitle)) — perform with both hands, lift off when done."
            : "Recording \(selectedLabel.displayTitle) — perform on trackpad, release Space to save."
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
        statusMessage = "Ready — hold Space to record \(selectedLabel.displayTitle)."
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
            currentFrames.append(TrackpadFrame(tMs: relMs, touches: relTouches))
            activeTouches = relTouches
            liveElapsedMs = relMs

            var nextTrails = liveTrails
            for t in relTouches {
                var arr = nextTrails[t.id] ?? []
                arr.append(t)
                if arr.count > 240 { arr.removeFirst(arr.count - 240) }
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
            statusMessage = "Too short — hold Space and draw a full gesture."
            return
        }

        let item = LabeledCapture(label: selectedLabel, frames: frames)
        do {
            _ = try store.save(item)
            lastCapture = item
            refreshCounts()

            if let analysis = MotionAnalyzer.analyze(frames: frames, id: item.id) {
                lastAnalysis = analysis
                let kindMatch = analysis.detectedKind == selectedLabel.expectedKind
                let famMatch = selectedLabel.expectedBezierFamily.map { analysis.fits.bezier.family == $0 } ?? true
                let matched = kindMatch && famMatch
                lastMatched = matched
                let predName = analysis.detectedKind == .easing ? analysis.fits.bezier.family : analysis.detectedKind.displayTitle
                statusMessage = matched
                    ? "Saved \(item.id) — Match (\(predName), \(Int(round(analysis.timing.scaledDurationMs))) ms). Delete to discard."
                    : "Saved \(item.id) — Intended \(selectedLabel.displayTitle), Solver guessed \(predName). Great training sample!"
            } else {
                lastAnalysis = nil
                lastMatched = false
                statusMessage = "Saved raw \(item.id) (analyzer returned nil — great edge case!)."
            }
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
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MotionPad Dataset Collector")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.94))
                    Text("Hold Space to record (or press L for 2-hand lock) / Keys 1–9 switch label / Backspace discards last")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                Spacer()
                Text("\(state.totalCount) Saved")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.34, green: 0.85, blue: 0.64))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.34, green: 0.85, blue: 0.64).opacity(0.14), in: Capsule())
            }

            // Label Selector Grid (1–9)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 6)], spacing: 6) {
                ForEach(CaptureLabel.allCases) { label in
                    let active = state.selectedLabel == label
                    let count = state.counts[label] ?? 0
                    Button {
                        state.selectLabel(label)
                    } label: {
                        HStack(spacing: 6) {
                            Text(label.shortcutDigit)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(active ? Color.black.opacity(0.65) : Color.white.opacity(0.4))
                            Text(label.displayTitle)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? Color.black : Color.white.opacity(0.84))
                            Spacer()
                            Text("\(count)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(active ? Color.black.opacity(0.75) : Color.white.opacity(0.45))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(active ? Color.white : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Main Stage: Live Raw Trackpad + Last Capture Raw vs Solver Comparison
            HStack(spacing: 12) {
                liveTrackpadPanel
                lastDiagnosticPanel
            }
            .frame(height: 232)

            // Footer Status + Actions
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

                Button("Discard Last") {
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
        .frame(width: 720, height: 470)
        .background(Color(red: 0.09, green: 0.095, blue: 0.105))
    }

    private var liveTrackpadPanel: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(red: 0.15, green: 0.155, blue: 0.17))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(
                            state.isRecording
                                ? Color(red: 0.96, green: 0.46, blue: 0.34)
                                : (state.isArmed ? Color(red: 0.34, green: 0.85, blue: 0.64).opacity(0.7) : Color.white.opacity(0.11)),
                            lineWidth: state.isRecording ? 1.8 : 1.0
                        )
                )

            Canvas { ctx, size in
                let sortedIds = state.liveTrails.keys.sorted()
                for (cIdx, fid) in sortedIds.enumerated() {
                    guard let pts = state.liveTrails[fid], pts.count >= 2 else { continue }
                    let col = FingerPalette.color(for: cIdx)
                    var path = Path()
                    for (i, s) in pts.enumerated() {
                        let p = CGPoint(x: s.x * size.width, y: s.y * size.height)
                        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                    ctx.stroke(path, with: .color(col.opacity(0.8)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                }
                for (idx, t) in state.activeTouches.enumerated() {
                    let cIdx = sortedIds.firstIndex(of: t.id) ?? idx
                    let col = FingerPalette.color(for: cIdx)
                    let p = CGPoint(x: t.x * size.width, y: t.y * size.height)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11)), with: .color(col))
                }
            }

            if !state.isRecording {
                VStack(spacing: 4) {
                    Text(state.isArmed ? "Perform \(state.selectedLabel.displayTitle)" : "Hold Space to Record")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(state.isArmed ? 0.85 : 0.42))
                    Text("Raw hardware trackpad frames saved directly to ./dataset/")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.32))
                }
            }

            VStack {
                Spacer()
                HStack {
                    Text("Live Trackpad")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.38))
                    Spacer()
                    if state.isRecording {
                        Text("\(Int(round(state.liveElapsedMs))) ms")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.96, green: 0.46, blue: 0.34))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
        }
        .frame(width: 356)
    }

    private var lastDiagnosticPanel: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(red: 0.11, green: 0.115, blue: 0.128))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                )

            if let analysis = state.lastAnalysis, let cap = state.lastCapture {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Intended: \(cap.label.displayTitle)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.9))
                        Spacer()
                        let matched = state.lastMatched ?? false
                        Text(matched ? "Match" : "Mismatch")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(matched ? Color(red: 0.34, green: 0.85, blue: 0.64) : Color(red: 0.96, green: 0.46, blue: 0.34))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background((matched ? Color(red: 0.34, green: 0.85, blue: 0.64) : Color(red: 0.96, green: 0.46, blue: 0.34)).opacity(0.16), in: Capsule())
                    }

                    Text("Solver: \(analysis.detectedKind == .easing ? analysis.fits.bezier.family : analysis.detectedKind.displayTitle)  /  \(Int(round(analysis.timing.scaledDurationMs))) ms  /  \(cap.frames.count) frames")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.58))

                    // Raw vs Fitted visual plot
                    Canvas { ctx, size in
                        let pad: CGFloat = 12
                        let w = size.width - pad * 2
                        let h = size.height - pad * 2

                        if let path = analysis.fits.path, analysis.detectedKind == .path || cap.label == .path {
                            var rawP = Path()
                            for (i, kp) in path.rawPoints.enumerated() {
                                let p = CGPoint(x: pad + CGFloat(kp.x) * w, y: pad + CGFloat(kp.y) * h)
                                if i == 0 { rawP.move(to: p) } else { rawP.addLine(to: p) }
                            }
                            ctx.stroke(rawP, with: .color(Color.white.opacity(0.32)), style: StrokeStyle(lineWidth: 1.3, dash: [3, 2]))

                            var smP = Path()
                            for (i, kp) in path.sampledPoints.enumerated() {
                                let p = CGPoint(x: pad + CGFloat(kp.x) * w, y: pad + CGFloat(kp.y) * h)
                                if i == 0 { smP.move(to: p) } else { smP.addLine(to: p) }
                            }
                            ctx.stroke(smP, with: .color(Color(red: 0.96, green: 0.46, blue: 0.34)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        } else {
                            let rawVals = analysis.rawCurve.map(\.value)
                            let fitVals = analysis.rawCurve.map { pt -> Double in
                                switch analysis.recommendedModel {
                                case .bezier:
                                    let b = analysis.fits.bezier
                                    return CurveMath.evalCubicBezier(x: pt.t, x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
                                case .spring:
                                    let s = analysis.fits.spring
                                    return CurveMath.evalSpring(tSec: pt.t * (analysis.timing.scaledDurationMs / 1000.0), mass: s.mass, stiffness: s.stiffness, damping: s.damping, initialVelocity: s.initialVelocity)
                                default:
                                    return CurveMath.evalKeyframes1D(t: pt.t, keyframes: analysis.fits.bounce.keyframes)
                                }
                            }
                            let allV = rawVals + fitVals
                            let minV = min(-0.05, (allV.min() ?? 0) - 0.05)
                            let maxV = max(1.08, (allV.max() ?? 1) + 0.05)
                            let span = max(0.2, maxV - minV)

                            func pt(_ t: Double, _ v: Double) -> CGPoint {
                                CGPoint(x: pad + CGFloat(t) * w, y: pad + CGFloat(1.0 - (v - minV) / span) * h)
                            }
                            var rPath = Path()
                            var fPath = Path()
                            for i in 0..<analysis.rawCurve.count {
                                let rp = pt(analysis.rawCurve[i].t, rawVals[i])
                                let fp = pt(analysis.rawCurve[i].t, fitVals[i])
                                if i == 0 { rPath.move(to: rp); fPath.move(to: fp) }
                                else { rPath.addLine(to: rp); fPath.addLine(to: fp) }
                            }
                            ctx.stroke(rPath, with: .color(Color.white.opacity(0.32)), style: StrokeStyle(lineWidth: 1.3, dash: [3, 2]))
                            ctx.stroke(fPath, with: .color(Color(red: 0.96, green: 0.46, blue: 0.34)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        }
                    }
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Text(analysis.promptReference)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(12)
            } else {
                Text("Last Capture Raw vs. Solver")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.32))
            }
        }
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
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 470),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "MotionPad Dataset Collector"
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
            case 49: // Space hold -> arm & record!
                self.state.beginSpaceHold()
                return nil
            case 37: // L -> toggle 2-hand lock
                self.state.toggleHandsFreeLock()
                return nil
            case 51: // Backspace / Delete -> discard last take
                self.state.discardLastCapture()
                return nil
            case 18: self.state.selectLabel(.easeOut); return nil
            case 19: self.state.selectLabel(.easeInOut); return nil
            case 20: self.state.selectLabel(.easeIn); return nil
            case 21: self.state.selectLabel(.spring); return nil
            case 23: self.state.selectLabel(.bounce); return nil
            case 22: self.state.selectLabel(.path); return nil
            case 26: self.state.selectLabel(.scale); return nil
            case 28: self.state.selectLabel(.rotation); return nil
            case 25: self.state.selectLabel(.multi); return nil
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

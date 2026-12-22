import Foundation
import SwiftUI
import MomoCore

/// Working copy of the curve being edited, plus the clock that drives its motion preview.
@MainActor
public final class CurveEditorModel: ObservableObject {
    public enum Mode: String, CaseIterable, Sendable {
        case easing = "Easing"
        case spring = "Spring"
    }

    public enum Handle: Sendable {
        case p1, p2
    }

    // Ranges reachable from the editor. Imported values outside them are shown and kept until edited.
    static let handleYRange = -0.6...1.6
    static let durationRange = 40.0...10_000.0
    static let stiffnessRange = 40.0...1200.0
    static let dampingRange = 4.0...80.0
    static let massRange = 0.2...5.0
    static let velocityRange = -10.0...10.0

    @Published public var mode: Mode = .easing
    @Published public var points = BezierControlPoints(x1: 0.22, y1: 1, x2: 0.36, y2: 1)
    @Published public var easingDurationMs: Double = 320
    @Published public var spring = SpringPhysics(stiffness: 320, damping: 26) {
        didSet { if spring != oldValue { settleMs = spring.settleDurationMs() } }
    }
    @Published public private(set) var settleMs: Double = SpringPhysics(stiffness: 320, damping: 26).settleDurationMs()
    @Published public var name: String = "" {
        didSet { saveError = nil }
    }
    @Published public var activeHandle: Handle? = nil
    @Published public var saveError: String? = nil

    @Published public var isLooping: Bool = false
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var cycleStart: Date = .distantPast

    private struct SampleCacheKey: Equatable {
        let mode: Mode
        let points: BezierControlPoints
        let easingDurationMs: Double
        let spring: SpringPhysics
        let plotSpanMs: Double
    }

    struct SampledCurveData {
        let values: [Double]
        let minValue: Double
        let maxValue: Double
    }

    private var original: MotionPreset? = nil
    @Published private var existing: [MotionPreset] = []
    private var previewTask: Task<Void, Never>? = nil
    private var frozenProgress: Double? = nil
    private var cachedSamplesKey: SampleCacheKey? = nil
    private var cachedSamples: SampledCurveData? = nil

    // MARK: - Lifecycle

    func begin(editing preset: MotionPreset?, existing: [MotionPreset]) {
        load(preset, existing: existing)
        replay()
    }

    /// Show a preset at a fixed preview position without starting the clock.
    func configureForSnapshot(_ preset: MotionPreset, progress: Double, activeHandle: Handle? = nil) {
        load(preset, existing: [])
        self.activeHandle = activeHandle
        frozenProgress = progress
    }

    private func load(_ preset: MotionPreset?, existing: [MotionPreset]) {
        self.existing = existing
        original = preset
        activeHandle = nil
        points = preset?.bezier.map { BezierControlPoints(x1: $0.x1, y1: $0.y1, x2: $0.x2, y2: $0.y2) }
            ?? BezierControlPoints(x1: 0.22, y1: 1, x2: 0.36, y2: 1)
        spring = preset?.spring.map { SpringPhysics($0) } ?? SpringPhysics(stiffness: 320, damping: 26)
        let rawDuration = preset?.model == .spring ? 320 : (preset?.durationMs ?? 320)
        easingDurationMs = (rawDuration.isFinite && rawDuration > 0) ? max(1, rawDuration) : 320
        mode = preset?.model == .spring ? .spring : .easing
        name = preset?.name ?? PresetStore.uniqueName(base: mode.rawValue, existing: existing)
        saveError = nil
        cachedSamplesKey = nil
        cachedSamples = nil
    }

    func updateExistingPresets(_ presets: [MotionPreset]) {
        existing = presets
    }

    func selectMode(_ newMode: Mode) {
        guard newMode != mode else { return }
        // Keep an untouched default name in step with the mode
        if original == nil && name == PresetStore.uniqueName(base: mode.rawValue, existing: existing) {
            name = PresetStore.uniqueName(base: newMode.rawValue, existing: existing)
        }
        activeHandle = nil
        mode = newMode
        replay()
    }

    // MARK: - Saving

    var isNameInUse: Bool {
        let key = PresetStore.key(name)
        return existing.contains { !$0.isBuiltIn && $0.id != original?.id && PresetStore.key($0.name) == key }
    }

    var canSave: Bool {
        !PresetStore.key(name).isEmpty && !isNameInUse
    }

    func makePreset() -> MotionPreset {
        let id = original?.id ?? ""
        switch mode {
        case .easing:
            return .easing(id: id, name: name, points: points, durationMs: nil)
        case .spring:
            return .spring(id: id, name: name, physics: spring, durationMs: durationMs)
        }
    }

    // MARK: - Curve

    /// Duration that is previewed (and saved for springs). Easing curves stay modular / duration-free when saved.
    var durationMs: Double {
        guard mode == .spring else { return easingDurationMs }
        if let original, original.model == .spring, let saved = original.spring, SpringPhysics(saved) == spring,
           let savedDuration = original.durationMs {
            return savedDuration
        }
        return settleMs.rounded()
    }

    /// Time span of the plot's horizontal axis.
    var plotSpanMs: Double {
        let raw = mode == .easing ? max(1, easingDurationMs) : max(durationMs, settleMs) * 1.04
        return (raw.isFinite && raw > 0) ? max(1, raw) : 320
    }

    func value(atMs ms: Double) -> Double {
        switch mode {
        case .easing:
            let denom = (easingDurationMs.isFinite && easingDurationMs > 0) ? max(1, easingDurationMs) : 320
            return CurveMath.evalCubicBezier(x: ms / denom, x1: points.x1, y1: points.y1, x2: points.x2, y2: points.y2)
        case .spring:
            return spring.value(atSec: ms / 1000.0)
        }
    }

    /// Cached evenly spaced values + extrema across the plot, invalidated only when curve parameters change.
    func sampledCurveData() -> SampledCurveData {
        let span = plotSpanMs
        let key = SampleCacheKey(
            mode: mode,
            points: points,
            easingDurationMs: easingDurationMs,
            spring: spring,
            plotSpanMs: span
        )
        if cachedSamplesKey == key, let cached = cachedSamples {
            return cached
        }

        let cycles: Double
        if mode == .spring {
            let resp = spring.response
            let rawCycles = (span > 0 && resp.isFinite && resp > 1e-4) ? (span / 1000.0 / resp) : 0
            cycles = rawCycles.isFinite ? rawCycles : 0
        } else {
            cycles = 0
        }
        let count = cycles.isFinite ? max(160, min(900, Int(cycles * 28))) : 160
        let safeSpan = (span.isFinite && span > 0) ? span : 320
        var vals: [Double] = []
        vals.reserveCapacity(count + 1)
        var minV = Double.infinity
        var maxV = -Double.infinity
        for i in 0...count {
            let v = value(atMs: safeSpan * Double(i) / Double(count))
            let finiteV = v.isFinite ? v : 0
            vals.append(finiteV)
            if finiteV < minV { minV = finiteV }
            if finiteV > maxV { maxV = finiteV }
        }
        let data = SampledCurveData(
            values: vals,
            minValue: minV.isFinite ? minV : 0,
            maxValue: maxV.isFinite ? maxV : 1
        )
        cachedSamplesKey = key
        cachedSamples = data
        return data
    }

    /// Evenly spaced values across the plot, dense enough to resolve every oscillation.
    func sampledValues() -> [Double] {
        sampledCurveData().values
    }

    /// Accept a cubic-bezier pasted into any field. Returns false when the text is something else.
    @discardableResult
    func applyPastedCurve(_ text: String) -> Bool {
        guard let parsed = BezierControlPoints.parse(text) else { return false }
        selectMode(.easing)
        points = parsed
        replay()
        return true
    }

    // MARK: - Preview Clock

    private static let leadSec = 0.14
    private static let holdSec = 0.60
    private static let fadeSec = 0.14

    private var cycleSec: Double {
        Self.leadSec + durationMs / 1000.0 + Self.holdSec
    }

    func replay() {
        frozenProgress = nil
        cycleStart = Date()
        isPlaying = true
        previewTask?.cancel()
        previewTask = Task { @MainActor [weak self] in
            // Sleep exact remaining duration rather than polling at 33Hz
            while !Task.isCancelled, let self {
                let remaining = self.cycleSec - Date().timeIntervalSince(self.cycleStart)
                if remaining > 0.002 {
                    try? await Task.sleep(for: .seconds(remaining))
                    continue
                }
                guard !Task.isCancelled else { return }
                if self.isLooping {
                    self.cycleStart = Date()
                } else {
                    self.isPlaying = false
                    self.previewTask = nil
                    return
                }
            }
        }
    }

    func toggleLoop() {
        isLooping.toggle()
        if isLooping { replay() }
    }

    func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        isPlaying = false
    }

    /// Elapsed animation time and specimen opacity for a display frame.
    func previewFrame(at date: Date) -> (ms: Double, opacity: Double) {
        if let frozenProgress {
            return (frozenProgress * durationMs, 1)
        }
        let elapsed = date.timeIntervalSince(cycleStart)
        let ms = max(0, min(durationMs, (elapsed - Self.leadSec) * 1000.0))
        // Fade through the jump back to the start so the specimen never teleports
        let fadeIn = elapsed / Self.fadeSec
        let fadeOut = isLooping ? (cycleSec - elapsed) / Self.fadeSec : 1
        return (ms, max(0, min(1, min(fadeIn, fadeOut))))
    }
}

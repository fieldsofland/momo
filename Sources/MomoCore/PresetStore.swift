import Foundation

public struct MotionPreset: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let family: String
    public let model: FitModel
    /// Optional duration in milliseconds. `nil` for pure modular easing curves (duration chosen at use site);
    /// non-nil for physics-timed springs or explicitly duration-pinned curves.
    public let durationMs: Double?
    public let bezier: BezierFit?
    public let spring: SpringFit?
    public let isBuiltIn: Bool
    /// Where an imported preset came from (file path, token name, or repository).
    public let source: String?
    public let notes: String?

    public static let validDurationRange: ClosedRange<Double> = 1.0...60_000.0

    public static func clampedDurationMs(_ value: Double?) -> Double {
        guard let value, value.isFinite else { return 320.0 }
        return min(validDurationRange.upperBound, max(validDurationRange.lowerBound, value))
    }

    /// Duration used for preview playback and analytic sampling when the curve has no baked-in duration.
    public var previewDurationMs: Double {
        Self.clampedDurationMs(durationMs)
    }

    /// True when this preset is a pure timing curve without a baked-in duration.
    public var isDurationFree: Bool {
        model == .bezier && durationMs == nil
    }

    static func sanitizeBezier(_ b: BezierFit) -> BezierFit {
        let pts = BezierControlPoints(x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
        if pts.isValid, b.rmse.isFinite, b.rSquared.isFinite {
            return b
        }
        let x1 = b.x1.isFinite ? min(1.0, max(0.0, b.x1)) : 0.22
        let y1 = b.y1.isFinite ? min(BezierControlPoints.yRange.upperBound, max(BezierControlPoints.yRange.lowerBound, b.y1)) : 1.0
        let x2 = b.x2.isFinite ? min(1.0, max(0.0, b.x2)) : 0.36
        let y2 = b.y2.isFinite ? min(BezierControlPoints.yRange.upperBound, max(BezierControlPoints.yRange.lowerBound, b.y2)) : 1.0
        return BezierControlPoints(x1: x1, y1: y1, x2: x2, y2: y2).fit
    }

    static func sanitizeSpring(_ s: SpringFit) -> SpringFit {
        let physics = SpringPhysics(s)
        if physics.isValid,
           s.dampingRatio.isFinite, s.response.isFinite, s.bounce.isFinite,
           s.rmse.isFinite, s.rSquared.isFinite {
            return s
        }
        let mass = s.mass.isFinite ? min(100.0, max(0.05, s.mass)) : 1.0
        let stiffness = s.stiffness.isFinite ? min(20_000.0, max(1.0, s.stiffness)) : 360.0
        let damping = s.damping.isFinite ? min(2_000.0, max(0.1, s.damping)) : 28.0
        let velocity = s.initialVelocity.isFinite ? min(1_000.0, max(-1_000.0, s.initialVelocity)) : 0.0
        return SpringPhysics(mass: mass, stiffness: stiffness, damping: damping, initialVelocity: velocity).fit
    }

    var sanitizedBezier: BezierFit {
        bezier.map(Self.sanitizeBezier) ?? BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, rmse: 0, rSquared: 1.0)
    }

    var sanitizedSpring: SpringFit {
        spring.map(Self.sanitizeSpring) ?? SpringPhysics(mass: 1.0, stiffness: 360, damping: 28).fit
    }

    /// Human-readable 1-line prompt reference; pure easing presets omit duration.
    public var promptReference: String {
        if model == .spring {
            let s = sanitizedSpring
            let dur = MotionAnalysis.safeRoundedInt(previewDurationMs, fallback: 320)
            let detail = String(
                format: "Spring stiffness=%.2f damping=%.2f initialVelocity=%.2f",
                s.stiffness, s.damping, s.initialVelocity
            )
            return "[motion: \(detail) \(dur)ms | id:\(id)]"
        }
        let b = sanitizedBezier
        if isDurationFree {
            return "[motion: \(family) \(b.css) | id:\(id)]"
        }
        let dur = MotionAnalysis.safeRoundedInt(previewDurationMs, fallback: 320)
        return "[motion: \(b.family) \(b.css) \(dur)ms | id:\(id)]"
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, family, model, durationMs, bezier, spring, isBuiltIn, source, notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.family = try c.decode(String.self, forKey: .family)
        self.model = try c.decode(FitModel.self, forKey: .model)
        if let rawDuration = try c.decodeIfPresent(Double.self, forKey: .durationMs) {
            self.durationMs = Self.clampedDurationMs(rawDuration)
        } else {
            self.durationMs = nil
        }
        self.bezier = (try c.decodeIfPresent(BezierFit.self, forKey: .bezier)).map(Self.sanitizeBezier)
        self.spring = (try c.decodeIfPresent(SpringFit.self, forKey: .spring)).map(Self.sanitizeSpring)
        self.isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        self.source = try c.decodeIfPresent(String.self, forKey: .source)
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes)
    }

    public init(
        id: String,
        name: String,
        family: String,
        model: FitModel,
        durationMs: Double? = nil,
        bezier: BezierFit? = nil,
        spring: SpringFit? = nil,
        isBuiltIn: Bool = false,
        source: String? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.name = name
        self.family = family
        self.model = model
        self.durationMs = durationMs
        self.bezier = bezier
        self.spring = spring
        self.isBuiltIn = isBuiltIn
        self.source = source
        self.notes = notes
    }

    /// Copy for storage. Metadata left out of an update falls back to what was already saved.
    fileprivate func stored(id: String, replacing old: MotionPreset? = nil) -> MotionPreset {
        MotionPreset(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            family: family,
            model: model,
            durationMs: durationMs,
            bezier: bezier,
            spring: spring,
            isBuiltIn: false,
            source: source ?? old?.source,
            notes: notes ?? old?.notes
        )
    }

    /// Convert preset into a full MotionAnalysis so it previews, graphs, and pastes JSON identically to a captured take.
    public func toAnalysis(context: StageContext = .card) -> MotionAnalysis {
        let effectiveDurationMs = previewDurationMs
        let durSec = max(0.08, effectiveDurationMs / 1000.0)
        let bFit = sanitizedBezier
        let sFit = sanitizedSpring

        // Stiff, lightly damped springs oscillate many times before settling: keep at least 16 samples per cycle
        let rawCycles = model == .spring ? durSec / max(0.01, SpringPhysics(sFit).response) : 0
        let cycles = rawCycles.isFinite ? max(0.0, min(100.0, rawCycles)) : 0.0
        let steps = max(64, min(320, Int(cycles * 16.0) + 1))
        var points: [CurvePoint] = []
        points.reserveCapacity(steps)
        var vals = [Double](repeating: 0, count: steps)
        for i in 0..<steps {
            let t = Double(i) / Double(steps - 1)
            if model == .spring {
                vals[i] = CurveMath.evalSpring(tSec: t * durSec, mass: sFit.mass, stiffness: sFit.stiffness, damping: sFit.damping, initialVelocity: sFit.initialVelocity)
            } else {
                vals[i] = CurveMath.evalCubicBezier(x: t, x1: bFit.x1, y1: bFit.y1, x2: bFit.x2, y2: bFit.y2)
            }
        }
        let dt = 1.0 / Double(steps - 1)
        for i in 0..<steps {
            let t = Double(i) * dt
            let vel: Double
            if i == 0 {
                vel = (vals[1] - vals[0]) / dt
            } else if i == steps - 1 {
                vel = (vals[steps - 1] - vals[steps - 2]) / dt
            } else {
                vel = (vals[i + 1] - vals[i - 1]) / (2.0 * dt)
            }
            points.append(CurvePoint(t: t, value: vals[i], velocity: vel))
        }

        // The capture fitter snaps near-target extrema to a floor, which would flatten real spring overshoot,
        // so spring presets build keyframes straight from the analytic response.
        let bounceFit = model == .spring
            ? Self.springKeyframes(from: points, durationMs: effectiveDurationMs)
            : CurveFitters.fitBounceAndKeyframes(to: points, durationMs: effectiveDurationMs)
        let timing = TimingSummary(
            durationMs: effectiveDurationMs,
            rawDurationMs: effectiveDurationMs,
            scaledDurationMs: effectiveDurationMs,
            timeScale: 1.0,
            sampleRateHz: 120.0,
            frameCount: steps,
            trimmedLeadMs: 0,
            trimmedTailMs: 0
        )

        let maxVal = vals.max() ?? 1.0
        let overshootPct = max(0.0, (maxVal - 1.0) * 100.0)
        var peakVel = 0.0
        var peakAt = 0.0
        for p in points {
            if abs(p.velocity) > peakVel {
                peakVel = abs(p.velocity)
                peakAt = p.t
            }
        }

        let summary: String
        let roundedMs = MotionAnalysis.safeRoundedInt(effectiveDurationMs, fallback: 320)
        if model == .spring {
            let kInt = MotionAnalysis.safeRoundedInt(sFit.stiffness, fallback: 360)
            let cInt = MotionAnalysis.safeRoundedInt(sFit.damping, fallback: 28)
            summary = "\(name) (\(family)) / \(roundedMs) ms / stiffness \(kInt), damping \(cInt)"
        } else if isDurationFree {
            summary = "\(name) (\(family)) / \(bFit.css)"
        } else {
            summary = "\(name) (\(family)) / \(roundedMs) ms / \(bFit.css)"
        }

        let metrics = MotionMetrics(
            peakVelocity: peakVel,
            peakVelocityAt: peakAt,
            frontLoaded: peakAt < 0.42,
            overshootPercent: overshootPct,
            undershootPercent: max(0.0, -(vals.min() ?? 0.0) * 100.0),
            reversalCount: bounceFit.bounceCount,
            settleTimeMs: effectiveDurationMs,
            primaryAxis: "x",
            summary: summary
        )

        let fits = MotionFits(
            bezier: bFit,
            spring: sFit,
            bounce: bounceFit,
            keyframes: bounceFit.keyframes,
            path: nil,
            transform: nil,
            multi: nil
        )
        let kind: MotionKind = model == .spring ? .spring : .easing
        var snippets = CodeGenerator.generate(kind: kind, model: model, timing: timing, fits: fits)
        if isDurationFree {
            let outInfluence = max(0.1, min(100.0, bFit.x1 * 100.0))
            let inInfluence = max(0.1, min(100.0, (1.0 - bFit.x2) * 100.0))
            snippets = CodeSnippets(
                css: bFit.css,
                framerMotion: String(format: "ease: [%.3f, %.3f, %.3f, %.3f]", bFit.x1, bFit.y1, bFit.x2, bFit.y2),
                swiftUI: String(format: ".timingCurve(%.3f, %.3f, %.3f, %.3f)", bFit.x1, bFit.y1, bFit.x2, bFit.y2),
                reanimated: String(format: "Easing.bezier(%.3f, %.3f, %.3f, %.3f)", bFit.x1, bFit.y1, bFit.x2, bFit.y2),
                remotion: String(format: "Easing.bezier(%.3f, %.3f, %.3f, %.3f)", bFit.x1, bFit.y1, bFit.x2, bFit.y2),
                afterEffects: String(
                    format: """
                    // After Effects ExtendScript
                    var outEase = new KeyframeEase(0, %.1f);
                    var inEase = new KeyframeEase(0, %.1f);
                    prop.setTemporalEaseAtKey(1, [outEase], [outEase]);
                    prop.setTemporalEaseAtKey(2, [inEase], [inEase]);
                    """,
                    outInfluence, inInfluence
                )
            )
        }

        return MotionAnalysis(
            id: id,
            createdAt: MomoPaths.iso8601String(),
            detectedKind: kind,
            recommendedModel: model,
            selectedModel: model,
            context: context,
            timing: timing,
            metrics: metrics,
            rawCurve: points,
            fits: fits,
            snippets: snippets
        )
    }

    /// Simplify the sampled spring response into keyframes and a CSS `linear()` string that stay within
    /// 0.4% of the analytic curve.
    private static func springKeyframes(from points: [CurvePoint], durationMs: Double) -> BounceFit {
        var keep = Set([0, points.count - 1])
        var pending = [(0, points.count - 1)]
        while let (start, end) = pending.popLast() {
            guard end > start + 1 else { continue }
            let a = points[start]
            let b = points[end]
            var worst = 0.004
            var worstIndex: Int? = nil
            for i in (start + 1)..<end {
                let u = (points[i].t - a.t) / (b.t - a.t)
                let error = abs(points[i].value - (a.value + (b.value - a.value) * u))
                if error > worst {
                    worst = error
                    worstIndex = i
                }
            }
            if let split = worstIndex {
                keep.insert(split)
                pending.append((start, split))
                pending.append((split, end))
            }
        }

        let keyframes = keep.sorted().map { i in
            // A settled spring lands exactly on its target instead of a sub-pixel away from it
            let settled = i == points.count - 1 && abs(points[i].value - 1.0) < 0.02
            return Keyframe1D(
                t: points[i].t,
                tMs: points[i].t * durationMs,
                value: settled ? 1.0 : points[i].value,
                velocity: points[i].velocity
            )
        }
        let stops = keyframes.enumerated().map { i, kf in
            i == 0 || i == keyframes.count - 1
                ? String(format: "%.3f", kf.value)
                : String(format: "%.3f %.1f%%", kf.value, kf.t * 100.0)
        }

        let values = points.map(\.value)
        let predicted = points.map { CurveMath.evalKeyframes1D(t: $0.t, keyframes: keyframes) }
        let squaredError = zip(values, predicted).reduce(0.0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
        var reversals = 0
        for i in 1..<(values.count - 1)
        where (values[i] - values[i - 1]) * (values[i + 1] - values[i]) < 0 && abs(values[i] - 1.0) > 0.005 {
            reversals += 1
        }

        return BounceFit(
            bounceCount: reversals,
            peakOvershoot: max(0.0, (values.max() ?? 1.0) - 1.0),
            keyframes: keyframes,
            cssLinear: "linear(\(stops.joined(separator: ", ")))",
            rmse: sqrt(squaredError / Double(values.count)),
            rSquared: CurveMath.rSquared(actual: values, predicted: predicted),
            isFloorBounce: false
        )
    }
}

public enum PresetStoreError: LocalizedError, Equatable {
    case emptyName
    case notFound(String)
    case builtIn(String)
    case nameInUse(String)
    case ambiguousName(String, ids: [String])
    case unreadableFile(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            return "Preset name cannot be empty"
        case .notFound(let key):
            return "No custom preset matches \"\(key)\""
        case .builtIn(let key):
            return "\"\(key)\" is a built-in preset and cannot be changed or deleted"
        case .nameInUse(let name):
            return "Another custom preset is already named \"\(name)\""
        case .ambiguousName(let name, let ids):
            return "Several custom presets are named \"\(name)\". Use an id: \(ids.joined(separator: ", "))"
        case .unreadableFile(let path):
            return "\(path) exists but is not valid preset JSON. Fix or remove it first so no presets are lost"
        }
    }
}

public struct PresetStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let url = fileURL {
            self.fileURL = url
        } else {
            self.fileURL = MomoPaths.momoDirectory
                .appendingPathComponent("presets.json")
        }
    }

    public static let builtInPresets: [MotionPreset] = [
        MotionPreset(
            id: "preset_in_instant",
            name: "In Instant",
            family: "Ease Out",
            model: .bezier,
            bezier: BezierFit(x1: 0.09, y1: 0.70, x2: 0.33, y2: 1.00, family: "Ease Out", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_in_snappy",
            name: "In Snappy",
            family: "Ease Out",
            model: .bezier,
            bezier: BezierFit(x1: 0.10, y1: 0.00, x2: 0.00, y2: 1.00, family: "Ease Out", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_in_default",
            name: "In Default",
            family: "Ease Out",
            model: .bezier,
            bezier: BezierFit(x1: 0.40, y1: 0.00, x2: 0.00, y2: 1.00, family: "Ease Out", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_in_smooth",
            name: "In Smooth",
            family: "Ease Out",
            model: .bezier,
            bezier: BezierFit(x1: 0.60, y1: 0.00, x2: 0.00, y2: 1.00, family: "Ease Out", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_in_extreme",
            name: "In Extreme",
            family: "Ease Out",
            model: .bezier,
            bezier: BezierFit(x1: 0.04, y1: 0.74, x2: 0.00, y2: 1.00, family: "Ease Out", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_quad_75",
            name: "Quad 75",
            family: "Ease In-Out",
            model: .bezier,
            bezier: BezierFit(x1: 0.75, y1: 0.00, x2: 0.25, y2: 1.00, family: "Ease In-Out", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_quad_60",
            name: "Quad 60",
            family: "Ease In-Out",
            model: .bezier,
            bezier: BezierFit(x1: 0.60, y1: 0.00, x2: 0.30, y2: 1.00, family: "Ease In-Out", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_quad_90",
            name: "Quad 90",
            family: "Ease In-Out",
            model: .bezier,
            bezier: BezierFit(x1: 0.90, y1: 0.00, x2: 0.10, y2: 1.00, family: "Ease In-Out", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_out_instant",
            name: "Out Instant",
            family: "Ease In",
            model: .bezier,
            bezier: BezierFit(x1: 0.67, y1: 0.00, x2: 0.91, y2: 0.30, family: "Ease In", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_out_extreme",
            name: "Out Extreme",
            family: "Ease In",
            model: .bezier,
            bezier: BezierFit(x1: 1.00, y1: 0.00, x2: 0.96, y2: 0.26, family: "Ease In", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_slingshot",
            name: "Slingshot",
            family: "Fast-Slow-Fast",
            model: .bezier,
            bezier: BezierFit(x1: 0.00, y1: 0.70, x2: 1.00, y2: 0.30, family: "Fast-Slow-Fast", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_slingshot_strong",
            name: "Slingshot Strong",
            family: "Fast-Slow-Fast",
            model: .bezier,
            bezier: BezierFit(x1: 0.00, y1: 0.85, x2: 1.00, y2: 0.16, family: "Fast-Slow-Fast", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_slingshot_mild",
            name: "Slingshot Mild",
            family: "Fast-Slow-Fast",
            model: .bezier,
            bezier: BezierFit(x1: 0.18, y1: 0.56, x2: 0.82, y2: 0.43, family: "Fast-Slow-Fast", rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        )
    ]

    /// Custom presets, or an empty list when the file is missing or unreadable.
    public func loadUserPresets() -> [MotionPreset] {
        (try? readUserPresets()) ?? []
    }

    /// Custom presets. Throws when a file exists but cannot be decoded, so callers never mistake it for empty.
    public func readUserPresets() throws -> [MotionPreset] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        guard let data = try? Data(contentsOf: fileURL) else {
            throw PresetStoreError.unreadableFile(fileURL.path)
        }
        if data.isEmpty { return [] }
        guard let presets = try? JSONDecoder().decode([MotionPreset].self, from: data) else {
            throw PresetStoreError.unreadableFile(fileURL.path)
        }
        return presets
    }

    public func allPresets() -> [MotionPreset] {
        Self.builtInPresets + loadUserPresets()
    }

    /// Find any preset, built-in or custom, by exact id.
    public func preset(id: String) -> MotionPreset? {
        allPresets().first { $0.id == id }
    }

    /// Insert a custom preset, or update the existing one with the same `id` or case-insensitive `name`.
    /// Updates keep the stored id and list position. An empty `id` is filled in from the name.
    @discardableResult
    public func upsert(_ preset: MotionPreset) throws -> (preset: MotionPreset, created: Bool) {
        let nameKey = Self.key(preset.name)
        guard !nameKey.isEmpty else { throw PresetStoreError.emptyName }
        guard !Self.builtInPresets.contains(where: { $0.id == preset.id }) else {
            throw PresetStoreError.builtIn(preset.id)
        }

        return try mutate { presets in
            let byId = preset.id.isEmpty ? nil : presets.firstIndex { $0.id == preset.id }
            let byName = presets.firstIndex { Self.key($0.name) == nameKey }

            if let byId {
                if presets.enumerated().contains(where: { $0.offset != byId && Self.key($0.element.name) == nameKey }) {
                    throw PresetStoreError.nameInUse(preset.name)
                }
                presets[byId] = preset.stored(id: preset.id, replacing: presets[byId])
                return (presets[byId], false)
            }
            if let byName {
                presets[byName] = preset.stored(id: presets[byName].id, replacing: presets[byName])
                return (presets[byName], false)
            }
            let id = preset.id.isEmpty ? Self.newId(for: preset.name, taken: Set(presets.map(\.id))) : preset.id
            let saved = preset.stored(id: id)
            presets.insert(saved, at: 0)
            return (saved, true)
        }
    }

    /// Batch-insert or update multiple custom presets in a single locked atomic write,
    /// prepending newly created presets in the order supplied.
    @discardableResult
    public func upsertAll(_ incoming: [MotionPreset]) throws -> [MotionPreset] {
        guard !incoming.isEmpty else { return [] }
        for preset in incoming {
            let nameKey = Self.key(preset.name)
            guard !nameKey.isEmpty else { throw PresetStoreError.emptyName }
            guard !Self.builtInPresets.contains(where: { $0.id == preset.id }) else {
                throw PresetStoreError.builtIn(preset.id)
            }
        }

        return try mutate { presets in
            var toPrepend: [MotionPreset] = []
            var savedResults: [MotionPreset] = []
            savedResults.reserveCapacity(incoming.count)
            var takenIds = Set(presets.map(\.id))

            for preset in incoming {
                let nameKey = Self.key(preset.name)
                if !preset.id.isEmpty, let byId = presets.firstIndex(where: { $0.id == preset.id }) {
                    if presets.enumerated().contains(where: { $0.offset != byId && Self.key($0.element.name) == nameKey })
                        || toPrepend.contains(where: { Self.key($0.name) == nameKey }) {
                        throw PresetStoreError.nameInUse(preset.name)
                    }
                    let updated = preset.stored(id: preset.id, replacing: presets[byId])
                    presets[byId] = updated
                    savedResults.append(updated)
                } else if !preset.id.isEmpty, let byId = toPrepend.firstIndex(where: { $0.id == preset.id }) {
                    if presets.contains(where: { Self.key($0.name) == nameKey })
                        || toPrepend.enumerated().contains(where: { $0.offset != byId && Self.key($0.element.name) == nameKey }) {
                        throw PresetStoreError.nameInUse(preset.name)
                    }
                    let updated = preset.stored(id: preset.id, replacing: toPrepend[byId])
                    toPrepend[byId] = updated
                    savedResults.append(updated)
                } else if let byName = presets.firstIndex(where: { Self.key($0.name) == nameKey }) {
                    let updated = preset.stored(id: presets[byName].id, replacing: presets[byName])
                    presets[byName] = updated
                    savedResults.append(updated)
                } else if let byName = toPrepend.firstIndex(where: { Self.key($0.name) == nameKey }) {
                    let updated = preset.stored(id: toPrepend[byName].id, replacing: toPrepend[byName])
                    toPrepend[byName] = updated
                    savedResults.append(updated)
                } else {
                    let id = preset.id.isEmpty ? Self.newId(for: preset.name, taken: takenIds) : preset.id
                    takenIds.insert(id)
                    let saved = preset.stored(id: id)
                    toPrepend.append(saved)
                    savedResults.append(saved)
                }
            }

            if !toPrepend.isEmpty {
                presets.insert(contentsOf: toPrepend, at: 0)
            }
            return savedResults
        }
    }

    public func saveUserPreset(_ preset: MotionPreset) throws {
        try upsert(preset)
    }

    /// Delete a custom preset by id, or by case-insensitive name. Returns the removed preset.
    @discardableResult
    public func delete(idOrName: String) throws -> MotionPreset {
        let nameKey = Self.key(idOrName)
        return try mutate { presets in
            if let index = presets.firstIndex(where: { $0.id == idOrName }) {
                return presets.remove(at: index)
            }
            let matches = presets.indices.filter { Self.key(presets[$0].name) == nameKey }
            if matches.count > 1 {
                throw PresetStoreError.ambiguousName(idOrName, ids: matches.map { presets[$0].id })
            }
            if let index = matches.first {
                return presets.remove(at: index)
            }
            if Self.builtInPresets.contains(where: { $0.id == idOrName || Self.key($0.name) == nameKey }) {
                throw PresetStoreError.builtIn(idOrName)
            }
            throw PresetStoreError.notFound(idOrName)
        }
    }

    public func deleteUserPreset(id: String) throws {
        try mutate { $0.removeAll { $0.id == id } }
    }

    /// First unused "Base 1", "Base 2", ... across built-in and custom presets.
    public static func uniqueName(base: String, existing: [MotionPreset]) -> String {
        let taken = Set(existing.map { key($0.name) })
        var n = 1
        while taken.contains(key("\(base) \(n)")) { n += 1 }
        return "\(base) \(n)"
    }

    /// Case-insensitive, whitespace-trimmed form used to match names.
    public static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func newId(for name: String, taken: Set<String>) -> String {
        let slug = name.lowercased()
            .split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) })
            .joined(separator: "_")
        let base = "custom_" + (slug.isEmpty ? "preset" : slug)
        var id = base
        var n = 2
        while taken.contains(id) {
            id = "\(base)_\(n)"
            n += 1
        }
        return id
    }

    /// Read, change, and atomically rewrite the file while holding an advisory lock, because the HUD and any
    /// number of MCP server processes can save at the same moment.
    private func mutate<Result>(_ change: (inout [MotionPreset]) throws -> Result) throws -> Result {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let lockPath = directory.appendingPathComponent(".\(fileURL.lastPathComponent).lock").path
        let lock = open(lockPath, O_CREAT | O_RDWR, 0o644)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { close(lock) } }

        var presets = try readUserPresets()
        let result = try change(&presets)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(presets).write(to: fileURL, options: .atomic)
        return result
    }
}

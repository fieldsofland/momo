import Foundation

public struct TouchSample: Codable, Sendable, Equatable {
    public let id: Int
    public let tMs: Double
    public let x: Double
    public let y: Double
    public let vx: Double
    public let vy: Double
    public let size: Double
    public let state: Int

    public init(
        id: Int,
        tMs: Double,
        x: Double,
        y: Double,
        vx: Double = 0,
        vy: Double = 0,
        size: Double = 1.0,
        state: Int = 5
    ) {
        self.id = id
        self.tMs = tMs
        self.x = x
        self.y = y
        self.vx = vx
        self.vy = vy
        self.size = size
        self.state = state
    }
}

public struct TrackpadFrame: Codable, Sendable, Equatable {
    public let tMs: Double
    public let touches: [TouchSample]

    /// Width divided by height. Legacy and synthetic frames without a
    /// physical surface keep their original normalized, square coordinates.
    public let padAspectRatio: Double?

    public init(tMs: Double, touches: [TouchSample], padAspectRatio: Double? = nil) {
        self.tMs = tMs
        self.touches = touches
        self.padAspectRatio = padAspectRatio
    }
}

public enum MotionKind: String, Codable, Sendable, CaseIterable {
    case easing
    case spring
    case bounce
    case path
    case scale
    case rotation
    case transform
    case multi

    public var displayTitle: String {
        switch self {
        case .easing: return "Easing"
        case .spring: return "Spring"
        case .bounce: return "Bounce"
        case .path: return "Position Path"
        case .scale: return "Scale"
        case .rotation: return "Rotation"
        case .transform: return "Pinch & Rotate"
        case .multi: return "Multi-Object"
        }
    }
}

public enum FitModel: String, Codable, Sendable, CaseIterable {
    case bezier
    case spring
    case bounce
    case keyframes
    case raw

    public var displayTitle: String {
        switch self {
        case .bezier: return "Bezier"
        case .spring: return "Spring"
        case .bounce: return "Bounce"
        case .keyframes: return "Keyframes"
        case .raw: return "Raw"
        }
    }
}

public enum StageContext: String, Codable, Sendable, CaseIterable {
    case card
    case sheet
    case modal
    case list
    case canvas
    case path

    public var displayTitle: String {
        switch self {
        case .card: return "Slide"
        case .sheet: return "Sheet"
        case .modal: return "Scale"
        case .list: return "Stagger"
        case .canvas: return "Spin"
        case .path: return "Path"
        }
    }
}

public struct TimingSummary: Codable, Sendable, Equatable {
    public let durationMs: Double
    public let rawDurationMs: Double
    public let scaledDurationMs: Double
    public let timeScale: Double
    public let sampleRateHz: Double
    public let frameCount: Int
    public let trimmedLeadMs: Double
    public let trimmedTailMs: Double
    public let padAspectRatio: Double?

    public init(
        durationMs: Double,
        rawDurationMs: Double,
        scaledDurationMs: Double,
        timeScale: Double,
        sampleRateHz: Double,
        frameCount: Int,
        trimmedLeadMs: Double,
        trimmedTailMs: Double,
        padAspectRatio: Double? = nil
    ) {
        self.durationMs = durationMs
        self.rawDurationMs = rawDurationMs
        self.scaledDurationMs = scaledDurationMs
        self.timeScale = timeScale
        self.sampleRateHz = sampleRateHz
        self.frameCount = frameCount
        self.trimmedLeadMs = trimmedLeadMs
        self.trimmedTailMs = trimmedTailMs
        self.padAspectRatio = padAspectRatio
    }
}

public struct CurvePoint: Codable, Sendable, Equatable {
    public let t: Double
    public let value: Double
    public let velocity: Double

    public init(t: Double, value: Double, velocity: Double) {
        self.t = t
        self.value = value
        self.velocity = velocity
    }
}

public struct BezierFit: Codable, Sendable, Equatable {
    public let x1: Double
    public let y1: Double
    public let x2: Double
    public let y2: Double
    public let family: String
    public let rmse: Double
    public let rSquared: Double
    public let css: String

    var controlPoints: [Double] { [x1, y1, x2, y2] }

    public func value(at progress: Double) -> Double {
        CurveMath.evalCubicBezier(x: progress, x1: x1, y1: y1, x2: x2, y2: y2)
    }

    private static func formatCSSNumber(_ value: Double) -> String {
        let clean = (!value.isFinite || value == 0 || abs(value) < 0.005) ? 0.0 : value
        return String(format: "%.2f", clean)
    }

    public init(x1: Double, y1: Double, x2: Double, y2: Double, family: String = "Ease Out", rmse: Double, rSquared: Double, css: String? = nil) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
        self.family = family
        self.rmse = rmse
        self.rSquared = rSquared
        self.css = css ?? "cubic-bezier(\(Self.formatCSSNumber(x1)), \(Self.formatCSSNumber(y1)), \(Self.formatCSSNumber(x2)), \(Self.formatCSSNumber(y2)))"
    }
}

public struct SpringFit: Codable, Sendable, Equatable {
    public let mass: Double
    public let stiffness: Double
    public let damping: Double
    public let initialVelocity: Double
    public let dampingRatio: Double
    public let response: Double
    public let bounce: Double
    public let rmse: Double
    public let rSquared: Double

    public init(
        mass: Double,
        stiffness: Double,
        damping: Double,
        initialVelocity: Double,
        dampingRatio: Double,
        response: Double,
        bounce: Double,
        rmse: Double,
        rSquared: Double
    ) {
        self.mass = mass
        self.stiffness = stiffness
        self.damping = damping
        self.initialVelocity = initialVelocity
        self.dampingRatio = dampingRatio
        self.response = response
        self.bounce = bounce
        self.rmse = rmse
        self.rSquared = rSquared
    }
}

public struct Keyframe1D: Codable, Sendable, Equatable {
    public let t: Double
    public let tMs: Double
    public let value: Double
    public let velocity: Double

    public init(t: Double, tMs: Double, value: Double, velocity: Double) {
        self.t = t
        self.tMs = tMs
        self.value = value
        self.velocity = velocity
    }
}

public struct BounceFit: Codable, Sendable, Equatable {
    public let bounceCount: Int
    public let peakOvershoot: Double
    public let keyframes: [Keyframe1D]
    public let cssLinear: String
    public let rmse: Double
    public let rSquared: Double
    public let isFloorBounce: Bool

    public init(
        bounceCount: Int,
        peakOvershoot: Double,
        keyframes: [Keyframe1D],
        cssLinear: String,
        rmse: Double,
        rSquared: Double,
        isFloorBounce: Bool = true
    ) {
        self.bounceCount = bounceCount
        self.peakOvershoot = peakOvershoot
        self.keyframes = keyframes
        self.cssLinear = cssLinear
        self.rmse = rmse
        self.rSquared = rSquared
        self.isFloorBounce = isFloorBounce
    }
}

public struct CubicBezierSegment2D: Codable, Sendable, Equatable {
    public let p0x: Double
    public let p0y: Double
    public let c1x: Double
    public let c1y: Double
    public let c2x: Double
    public let c2y: Double
    public let p3x: Double
    public let p3y: Double
    public let startArc: Double
    public let endArc: Double

    public init(
        p0x: Double, p0y: Double,
        c1x: Double, c1y: Double,
        c2x: Double, c2y: Double,
        p3x: Double, p3y: Double,
        startArc: Double = 0,
        endArc: Double = 0
    ) {
        self.p0x = p0x; self.p0y = p0y
        self.c1x = c1x; self.c1y = c1y
        self.c2x = c2x; self.c2y = c2y
        self.p3x = p3x; self.p3y = p3y
        self.startArc = startArc
        self.endArc = endArc
    }
}

public struct PathTimingKnot: Codable, Sendable, Equatable {
    public let t: Double
    public let tMs: Double
    public let s: Double
    public let dsdt: Double
    public let isImpact: Bool

    public init(t: Double, tMs: Double, s: Double, dsdt: Double, isImpact: Bool = false) {
        self.t = t
        self.tMs = tMs
        self.s = s
        self.dsdt = dsdt
        self.isImpact = isImpact
    }
}

public struct PathKeyframe2D: Codable, Sendable, Equatable {
    public let t: Double
    public let tMs: Double
    public let x: Double
    public let y: Double
    public let dx: Double
    public let dy: Double
    public let speed: Double

    public init(t: Double, tMs: Double, x: Double, y: Double, dx: Double, dy: Double, speed: Double) {
        self.t = t
        self.tMs = tMs
        self.x = x
        self.y = y
        self.dx = dx
        self.dy = dy
        self.speed = speed
    }
}

public struct PathFit: Codable, Sendable, Equatable {
    /// Points and cubic controls are normalized by axis. Arc lengths,
    /// speeds, and standalone SVG coordinates use equal pad-height units.
    public let padAspectRatio: Double?
    public let arcLength: Double
    public let fittedArcLength: Double
    public let linearity: Double
    public let maxPerpDeviation: Double
    public let minorSpan: Double
    public let aspect2D: Double
    public let maxSpatialError: Double
    public let svgPath: String
    public let cubicSegments: [CubicBezierSegment2D]
    public let timingKnots: [PathTimingKnot]
    public let impactTimesMs: [Double]
    public let keyframes: [PathKeyframe2D]
    public let sampledPoints: [PathKeyframe2D]
    public let rawPoints: [PathKeyframe2D]
    /// True when a multi-pass closed loop (e.g. repeated circle or figure-8) was averaged into one seamless cycle.
    public let isLoop: Bool
    /// Duration of one seamless cycle in milliseconds when `isLoop` is true.
    public let cycleDurationMs: Double?
    /// Time-aligned XY scores. A legacy take without raw positions has no score.
    public private(set) var rmse: Double?
    public private(set) var rSquared: Double?

    public init(
        arcLength: Double,
        fittedArcLength: Double? = nil,
        linearity: Double,
        maxPerpDeviation: Double,
        minorSpan: Double = 0,
        aspect2D: Double = 0,
        maxSpatialError: Double = 0,
        svgPath: String = "",
        cubicSegments: [CubicBezierSegment2D] = [],
        timingKnots: [PathTimingKnot] = [],
        impactTimesMs: [Double] = [],
        keyframes: [PathKeyframe2D],
        sampledPoints: [PathKeyframe2D],
        rawPoints: [PathKeyframe2D] = [],
        padAspectRatio: Double? = nil,
        isLoop: Bool = false,
        cycleDurationMs: Double? = nil
    ) {
        self.padAspectRatio = padAspectRatio
        self.arcLength = arcLength
        self.fittedArcLength = fittedArcLength ?? arcLength
        self.linearity = linearity
        self.maxPerpDeviation = maxPerpDeviation
        self.minorSpan = minorSpan
        self.aspect2D = aspect2D
        self.maxSpatialError = maxSpatialError
        self.svgPath = svgPath
        self.cubicSegments = cubicSegments
        self.timingKnots = timingKnots
        self.impactTimesMs = impactTimesMs
        self.keyframes = keyframes
        self.sampledPoints = sampledPoints
        self.rawPoints = rawPoints
        self.isLoop = isLoop
        self.cycleDurationMs = cycleDurationMs
        measureFidelity()
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        padAspectRatio = try values.decodeIfPresent(Double.self, forKey: .padAspectRatio)
        arcLength = try values.decode(Double.self, forKey: .arcLength)
        fittedArcLength = try values.decodeIfPresent(Double.self, forKey: .fittedArcLength) ?? arcLength
        linearity = try values.decode(Double.self, forKey: .linearity)
        maxPerpDeviation = try values.decode(Double.self, forKey: .maxPerpDeviation)
        minorSpan = try values.decodeIfPresent(Double.self, forKey: .minorSpan) ?? 0
        aspect2D = try values.decodeIfPresent(Double.self, forKey: .aspect2D) ?? 0
        maxSpatialError = try values.decodeIfPresent(Double.self, forKey: .maxSpatialError) ?? 0
        svgPath = try values.decodeIfPresent(String.self, forKey: .svgPath) ?? ""
        cubicSegments = try values.decodeIfPresent([CubicBezierSegment2D].self, forKey: .cubicSegments) ?? []
        timingKnots = try values.decodeIfPresent([PathTimingKnot].self, forKey: .timingKnots) ?? []
        impactTimesMs = try values.decodeIfPresent([Double].self, forKey: .impactTimesMs) ?? []
        keyframes = try values.decode([PathKeyframe2D].self, forKey: .keyframes)
        sampledPoints = try values.decode([PathKeyframe2D].self, forKey: .sampledPoints)
        rawPoints = try values.decodeIfPresent([PathKeyframe2D].self, forKey: .rawPoints) ?? []
        isLoop = try values.decodeIfPresent(Bool.self, forKey: .isLoop) ?? false
        cycleDurationMs = try values.decodeIfPresent(Double.self, forKey: .cycleDurationMs)
        measureFidelity()
    }

    private mutating func measureFidelity() {
        let score = fidelity
        rmse = score?.rmse
        rSquared = score?.rSquared
    }

    public var evaluator: PathEvaluator { PathEvaluator(self) }

    /// Joint 2D fit against the saved raw positions at their normalized capture times.
    public var fidelity: PathFidelity? { evaluator.fidelity(against: rawPoints) }
}

public struct TransformKeyframe: Codable, Sendable, Equatable {
    public let t: Double
    public let tMs: Double
    public let x: Double
    public let y: Double
    public let scale: Double
    public let rotationDeg: Double

    public init(t: Double, tMs: Double, x: Double, y: Double, scale: Double, rotationDeg: Double) {
        self.t = t
        self.tMs = tMs
        self.x = x
        self.y = y
        self.scale = scale
        self.rotationDeg = rotationDeg
    }
}

public struct TransformFit: Codable, Sendable, Equatable {
    public let anchorX: Double
    public let anchorY: Double
    public let startScale: Double
    public let endScale: Double
    public let minScale: Double
    public let maxScale: Double
    public let totalRotationDeg: Double
    public let translationX: Double
    public let translationY: Double
    public let scaleCurve: BezierFit?
    public let rotationCurve: BezierFit?
    public let keyframes: [TransformKeyframe]
    public let sampled: [TransformKeyframe]

    public init(
        anchorX: Double,
        anchorY: Double,
        startScale: Double,
        endScale: Double,
        minScale: Double,
        maxScale: Double,
        totalRotationDeg: Double,
        translationX: Double,
        translationY: Double,
        scaleCurve: BezierFit?,
        rotationCurve: BezierFit?,
        keyframes: [TransformKeyframe],
        sampled: [TransformKeyframe]
    ) {
        self.anchorX = anchorX
        self.anchorY = anchorY
        self.startScale = startScale
        self.endScale = endScale
        self.minScale = minScale
        self.maxScale = maxScale
        self.totalRotationDeg = totalRotationDeg
        self.translationX = translationX
        self.translationY = translationY
        self.scaleCurve = scaleCurve
        self.rotationCurve = rotationCurve
        self.keyframes = keyframes
        self.sampled = sampled
    }

    /// A net angle of zero can be a full turn out and back. Describe
    /// the excursion when the finger reverses by more than sensor drift.
    var rotationDescription: String {
        let frames = sampled.isEmpty ? keyframes : sampled
        let peak = frames.map(\.rotationDeg).max { abs($0) < abs($1) } ?? totalRotationDeg
        let finish = abs(totalRotationDeg) < 0.05 ? 0 : totalRotationDeg
        let end = String(format: "%.1f deg", finish)
        if abs(peak) > abs(finish) + 3 {
            return String(format: "%+.1f deg back to ", peak) + end
        }
        return String(format: "%+.1f deg", finish)
    }

    var scaleDescription: String {
        let peak = maxScale - startScale > startScale - minScale ? maxScale : minScale
        if abs(peak - startScale) > abs(endScale - startScale) + 0.03 {
            return String(format: "%.2fx to %.2fx back to %.2fx", startScale, peak, endScale)
        }
        return String(format: "%.2fx to %.2fx", startScale, endScale)
    }

    /// The samples preserve reversals that an endpoint Bézier cannot represent.
    public func sample(at progress: Double) -> TransformKeyframe {
        let t = max(0, min(1, progress))
        let frames = sampled.isEmpty ? keyframes : sampled
        let first = frames.first
        let last = frames.last
        let startMs = first?.tMs ?? 0
        let spanMs = (last?.tMs ?? startMs) - startMs
        let timeMs = startMs + t * spanMs
        let upper = frames.firstIndex { spanMs > 0 ? $0.tMs >= timeMs : $0.t >= t }
        let a = upper.map { frames[max(0, $0 - 1)] } ?? last
        let b = upper.map { frames[$0] } ?? last
        let fraction: Double
        if let a, let b, spanMs > 0, a.tMs < b.tMs {
            fraction = (timeMs - a.tMs) / (b.tMs - a.tMs)
        } else if let a, let b, a.t < b.t {
            fraction = (t - a.t) / (b.t - a.t)
        } else {
            fraction = 0
        }

        func mix(_ a: Double, _ b: Double, _ fraction: Double) -> Double {
            a + (b - a) * fraction
        }

        let scale = (sampled.isEmpty ? scaleCurve : nil).map { mix(startScale, endScale, $0.value(at: t)) }
            ?? mix(a?.scale ?? startScale, b?.scale ?? endScale, frames.isEmpty ? t : fraction)
        let rotation = (sampled.isEmpty ? rotationCurve : nil).map { totalRotationDeg * $0.value(at: t) }
            ?? mix(a?.rotationDeg ?? 0, b?.rotationDeg ?? totalRotationDeg, frames.isEmpty ? t : fraction)
        return TransformKeyframe(
            t: t, tMs: timeMs,
            x: mix(a?.x ?? 0, b?.x ?? translationX, frames.isEmpty ? t : fraction),
            y: mix(a?.y ?? 0, b?.y ?? translationY, frames.isEmpty ? t : fraction),
            scale: scale, rotationDeg: rotation
        )
    }

}

public struct FingerTrackSummary: Codable, Sendable, Equatable {
    public let trackIndex: Int
    public let fingerId: Int
    public let onsetMs: Double
    public let durationMs: Double
    public let deltaX: Double
    public let deltaY: Double
    public let bezier: BezierFit
    public let keyframes: [PathKeyframe2D]
    public let sampled: [PathKeyframe2D]

    public init(
        trackIndex: Int,
        fingerId: Int,
        onsetMs: Double,
        durationMs: Double,
        deltaX: Double,
        deltaY: Double,
        bezier: BezierFit,
        keyframes: [PathKeyframe2D],
        sampled: [PathKeyframe2D]
    ) {
        self.trackIndex = trackIndex
        self.fingerId = fingerId
        self.onsetMs = onsetMs
        self.durationMs = durationMs
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.bezier = bezier
        self.keyframes = keyframes
        self.sampled = sampled
    }

    /// Project the recorded excursion onto the specimen's horizontal rail.
    /// A returning stroke's small endpoint drift is an unreliable direction.
    public func specimenProgress(at time: Double, padAspectRatio: Double? = nil) -> Double {
        let frames = sampled.isEmpty ? keyframes : sampled
        guard let first = frames.first, let last = frames.last else {
            return bezier.value(at: time)
        }
        // Work in pad heights, as the exported motion does. A circular
        // return on a wide surface otherwise has two apparent farthest
        // points and neighboring cards can choose opposite directions.
        let aspect = padAspectRatio.flatMap { (0.25...4).contains($0) ? $0 : nil } ?? 1
        func reach(_ point: PathKeyframe2D) -> Double {
            hypot((point.x - first.x) * aspect, point.y - first.y)
        }
        let farthest = frames.max { reach($0) < reach($1) } ?? first
        let extent = reach(farthest)
        guard extent > 1e-9 else { return 0 }
        let travel = hypot(deltaX * aspect, deltaY)
        let dx = travel >= extent * 0.5 ? deltaX * aspect / travel : (farthest.x - first.x) * aspect / extent
        let dy = travel >= extent * 0.5 ? deltaY / travel : (farthest.y - first.y) / extent
        let upper = frames.firstIndex { $0.t >= time }
        let a = upper.map { frames[max(0, $0 - 1)] } ?? last
        let b = upper.map { frames[$0] } ?? last
        let fraction = a.t < b.t ? (time - a.t) / (b.t - a.t) : 0
        let x = a.x + fraction * (b.x - a.x) - first.x
        let y = a.y + fraction * (b.y - a.y) - first.y
        return (x * aspect * dx + y * dy) / extent
    }
}

public struct MultiObjectFit: Codable, Sendable, Equatable {
    public let objectCount: Int
    public let staggerDelaysMs: [Double]
    public let averageStaggerMs: Double
    public let tracks: [FingerTrackSummary]

    public init(
        objectCount: Int,
        staggerDelaysMs: [Double],
        averageStaggerMs: Double,
        tracks: [FingerTrackSummary]
    ) {
        self.objectCount = objectCount
        self.staggerDelaysMs = staggerDelaysMs
        self.averageStaggerMs = averageStaggerMs
        self.tracks = tracks
    }
}

public struct MotionMetrics: Codable, Sendable, Equatable {
    public let peakVelocity: Double
    public let peakVelocityAt: Double
    public let frontLoaded: Bool
    public let overshootPercent: Double
    public let undershootPercent: Double
    public let reversalCount: Int
    public let settleTimeMs: Double
    public let primaryAxis: String
    public let summary: String

    public init(
        peakVelocity: Double,
        peakVelocityAt: Double,
        frontLoaded: Bool,
        overshootPercent: Double,
        undershootPercent: Double,
        reversalCount: Int,
        settleTimeMs: Double,
        primaryAxis: String,
        summary: String
    ) {
        self.peakVelocity = peakVelocity
        self.peakVelocityAt = peakVelocityAt
        self.frontLoaded = frontLoaded
        self.overshootPercent = overshootPercent
        self.undershootPercent = undershootPercent
        self.reversalCount = reversalCount
        self.settleTimeMs = settleTimeMs
        self.primaryAxis = primaryAxis
        self.summary = summary
    }
}

public struct CodeSnippets: Codable, Sendable, Equatable {
    public let css: String
    public let framerMotion: String
    public let swiftUI: String
    public let reanimated: String
    public let remotion: String
    public let afterEffects: String

    public init(
        css: String,
        framerMotion: String,
        swiftUI: String,
        reanimated: String,
        remotion: String,
        afterEffects: String
    ) {
        self.css = css
        self.framerMotion = framerMotion
        self.swiftUI = swiftUI
        self.reanimated = reanimated
        self.remotion = remotion
        self.afterEffects = afterEffects
    }
}

public struct MotionFits: Codable, Sendable, Equatable {
    public let bezier: BezierFit
    public let spring: SpringFit
    public let bounce: BounceFit
    public let keyframes: [Keyframe1D]
    public let path: PathFit?
    public let transform: TransformFit?
    public let multi: MultiObjectFit?

    public init(
        bezier: BezierFit,
        spring: SpringFit,
        bounce: BounceFit,
        keyframes: [Keyframe1D],
        path: PathFit?,
        transform: TransformFit?,
        multi: MultiObjectFit?
    ) {
        self.bezier = bezier
        self.spring = spring
        self.bounce = bounce
        self.keyframes = keyframes
        self.path = path
        self.transform = transform
        self.multi = multi
    }
}

public struct MotionAnalysis: Codable, Sendable, Equatable {
    public let id: String
    public let createdAt: String
    public let detectedKind: MotionKind
    public let recommendedModel: FitModel
    public var selectedModel: FitModel {
        didSet {
            if selectedModel != oldValue {
                snippets = CodeGenerator.generate(kind: detectedKind, model: selectedModel,
                                                  timing: timing, fits: fits, rawCurve: rawCurve)
            }
        }
    }
    public var context: StageContext
    public let timing: TimingSummary
    public let metrics: MotionMetrics
    public let rawCurve: [CurvePoint]
    public let fits: MotionFits
    public var snippets: CodeSnippets

    /// Safe Double-to-Int rounding that never traps on NaN, Infinity, or out-of-range values.
    static func safeRoundedInt(_ value: Double, fallback: Int = 0) -> Int {
        guard value.isFinite else { return fallback }
        let rounded = round(value)
        let limit = Double(Int32.max)
        return Int(max(-limit, min(limit, rounded)))
    }

    /// One line for a prompt. The take ID refers to the full capture.
    public var promptReference: String {
        let dur = Self.safeRoundedInt(timing.scaledDurationMs)
        let detail: String
        switch detectedKind {
        case .easing, .spring, .bounce:
            switch selectedModel {
            case .bezier:
                detail = "\(fits.bezier.family) \(fits.bezier.css)"
            case .spring:
                let spring = fits.spring
                detail = String(format: "Spring stiffness=%.2f damping=%.2f initialVelocity=%.2f",
                                spring.stiffness, spring.damping, spring.initialVelocity)
            case .bounce where detectedKind == .bounce && fits.bounce.isFloorBounce:
                detail = "Floor Bounce"
            case .bounce, .keyframes:
                detail = "Keyframe Motion"
            case .raw:
                detail = "Raw Motion"
            }
        case .path:
            detail = "Position Path \(fits.path?.keyframes.count ?? 0) keyframes"
        case .scale:
            detail = fits.transform.map { "Scale \($0.scaleDescription)" } ?? "Scale"
        case .rotation:
            detail = fits.transform.map { "Rotation \($0.rotationDescription)" } ?? "Rotation"
        case .transform:
            detail = fits.transform.map {
                "Scale \($0.scaleDescription), Rotate \($0.rotationDescription)"
            } ?? "Pinch & Rotate"
        case .multi:
            detail = fits.multi.map {
                "Multi-Object \($0.objectCount) tracks, \(Self.safeRoundedInt($0.averageStaggerMs))ms stagger"
            } ?? "Multi-Object"
        }
        return "[motion: \(detail) \(dur)ms | id:\(id)]"
    }

    /// Motion parameters for agent prompts. The stored take retains the full sample arrays.
    public var compactAgentJSON: String {
        func decimal(_ value: Double) -> Double {
            guard value.isFinite else { return 0 }
            let rounded = (value * 1_000).rounded() / 1_000
            return rounded == 0 ? 0 : rounded
        }

        func positionKeyframe(_ keyframe: PathKeyframe2D) -> [String: Double] {
            ["tMs": decimal(keyframe.tMs), "x": decimal(keyframe.x), "y": decimal(keyframe.y)]
        }

        var payload: [String: Any] = [
            "id": id,
            "kind": detectedKind.rawValue,
            "model": selectedModel.rawValue,
            "durationMs": Self.safeRoundedInt(timing.scaledDurationMs),
            "summary": metrics.summary
        ]

        if let aspect = timing.padAspectRatio, aspect.isFinite { payload["padAspectRatio"] = aspect }

        switch detectedKind {
        case .path:
            if let path = fits.path {
                payload["svgPath"] = path.svgPath
                payload["rSquared"] = path.rSquared
                payload["rmse"] = path.rmse
                payload["cubicSegments"] = path.cubicSegments.count
                payload["impactTimesMs"] = path.impactTimesMs.map { Self.safeRoundedInt($0) }
                payload["timingKnots"] = path.timingKnots.map {
                    ["t": decimal($0.t), "s": decimal($0.s), "dsdt": $0.dsdt.isFinite ? round($0.dsdt * 100) / 100 : 0]
                }
                payload["pathKeyframes"] = (path.keyframes.isEmpty ? path.sampledPoints : path.keyframes).map(positionKeyframe)
                if path.isLoop {
                    payload["loop"] = true
                    if let cycleMs = path.cycleDurationMs {
                        payload["cycleDurationMs"] = Self.safeRoundedInt(cycleMs)
                    }
                }
                if let rot = Self.circularSweep(for: path, aspect: timing.padAspectRatio ?? 1) {
                    payload["circularRotation"] = [
                        "sweepDeg": (rot.sweepDeg * 10).rounded() / 10,
                        "turns": decimal(abs(rot.sweepDeg) / 360.0),
                        "direction": rot.sweepDeg >= 0 ? "cw" : "ccw"
                    ]
                }
            }
        case .scale, .rotation, .transform:
            if let tf = fits.transform {
                var transform: [String: Any] = [
                    "anchor": [decimal(tf.anchorX), decimal(tf.anchorY)],
                    "scale": [decimal(tf.startScale), decimal(tf.endScale)],
                    "rotationDeg": decimal(tf.totalRotationDeg),
                    "translation": [decimal(tf.translationX), decimal(tf.translationY)],
                    "keyframes": (tf.keyframes.isEmpty ? tf.sampled : tf.keyframes).map {
                        ["tMs": decimal($0.tMs), "x": decimal($0.x), "y": decimal($0.y),
                         "scale": decimal($0.scale), "rotationDeg": decimal($0.rotationDeg)]
                    }
                ]
                transform["scaleBezier"] = tf.scaleCurve?.controlPoints
                transform["rotationBezier"] = tf.rotationCurve?.controlPoints
                payload["transform"] = transform
            }
        case .multi:
            if let multi = fits.multi {
                payload["multi"] = [
                    "objectCount": multi.objectCount,
                    "staggerDelaysMs": multi.staggerDelaysMs.map(decimal),
                    "averageStaggerMs": decimal(multi.averageStaggerMs),
                    "tracks": multi.tracks.map { track -> [String: Any] in
                        [
                            "trackIndex": track.trackIndex,
                            "onsetMs": decimal(track.onsetMs),
                            "durationMs": decimal(track.durationMs),
                            "delta": [decimal(track.deltaX), decimal(track.deltaY)],
                            "cubicBezier": track.bezier.controlPoints,
                            "keyframes": (track.keyframes.isEmpty ? track.sampled : track.keyframes).map(positionKeyframe)
                        ]
                    }
                ] as [String: Any]
            }
        case .easing, .spring, .bounce:
            if let path = fits.path, let first = path.rawPoints.first, let last = path.rawPoints.last {
                let aspect = timing.padAspectRatio ?? 1
                let dx = (last.x - first.x) * aspect
                let dy = last.y - first.y
                let dist = hypot(dx, dy)
                if dist >= 0.05 {
                    let angleDeg = atan2(dy, dx) * 180.0 / Double.pi
                    payload["direction"] = [
                        "angleDeg": (angleDeg * 10).rounded() / 10,
                        "vector": [decimal(dx / dist), decimal(dy / dist)]
                    ]
                }
            }
            switch selectedModel {
            case .bezier:
                payload["easing"] = [
                    "family": fits.bezier.family,
                    "cubicBezier": fits.bezier.controlPoints,
                    "css": fits.bezier.css
                ] as [String: Any]
            case .spring:
                let spring = fits.spring
                payload["playbackDurationMs"] = decimal(spring.playbackDurationMs(capturedMs: timing.scaledDurationMs))
                payload["spring"] = [
                    "mass": spring.mass,
                    "stiffness": spring.stiffness,
                    "damping": spring.damping,
                    "initialVelocity": spring.initialVelocity,
                    "response": decimal(spring.response),
                    "dampingRatio": decimal(spring.dampingRatio)
                ]
            case .bounce where detectedKind == .bounce && fits.bounce.isFloorBounce:
                payload["isFloorBounce"] = true
                payload["cssLinear"] = fits.bounce.cssLinear
                payload["keyframes"] = fits.bounce.keyframes.map {
                    ["t": decimal($0.t), "tMs": decimal($0.tMs), "value": decimal($0.value)]
                }
            case .bounce, .keyframes:
                payload["summary"] = nil
                payload["keyframes"] = fits.keyframes.map {
                    ["t": decimal($0.t), "tMs": decimal($0.tMs), "value": decimal($0.value)]
                }
            case .raw:
                payload["keyframes"] = rawCurve.map {
                    ["t": decimal($0.t), "tMs": decimal($0.t * timing.scaledDurationMs), "value": decimal($0.value)]
                }
            }
        }

        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return promptReference
    }

    /// Detect when a 2D path is a smooth circular sweep (1+ turns) so agents can apply it
    /// either as a circular orbit path OR as continuous rotation (e.g. "+420 deg").
    private static func circularSweep(for path: PathFit, aspect: Double) -> (sweepDeg: Double, meanRadius: Double)? {
        let pts = path.sampledPoints
        guard pts.count >= 16 else { return nil }
        let coords = pts.map { (x: $0.x * aspect, y: $0.y) }
        let cx = coords.reduce(0.0) { $0 + $1.x } / Double(coords.count)
        let cy = coords.reduce(0.0) { $0 + $1.y } / Double(coords.count)
        let radii = coords.map { hypot($0.x - cx, $0.y - cy) }
        let meanR = radii.reduce(0.0, +) / Double(radii.count)
        guard meanR >= 0.06 else { return nil }
        let variance = radii.reduce(0.0) { $0 + pow($1 - meanR, 2) } / Double(radii.count)
        guard sqrt(variance) / meanR <= 0.24 else { return nil }
        var sweep = 0.0
        var prevAngle = atan2(coords[0].y - cy, coords[0].x - cx)
        for p in coords.dropFirst() {
            let a = atan2(p.y - cy, p.x - cx)
            var d = a - prevAngle
            while d > Double.pi { d -= 2 * Double.pi }
            while d < -Double.pi { d += 2 * Double.pi }
            sweep += d
            prevAngle = a
        }
        let sweepDeg = sweep * 180.0 / Double.pi
        guard abs(sweepDeg) >= 240 else { return nil }
        return (sweepDeg, meanR)
    }

    public init(
        id: String,
        createdAt: String,
        detectedKind: MotionKind,
        recommendedModel: FitModel,
        selectedModel: FitModel,
        context: StageContext,
        timing: TimingSummary,
        metrics: MotionMetrics,
        rawCurve: [CurvePoint],
        fits: MotionFits,
        snippets: CodeSnippets
    ) {
        self.id = id
        self.createdAt = createdAt
        self.detectedKind = detectedKind
        self.recommendedModel = recommendedModel
        self.selectedModel = selectedModel
        self.context = context
        self.timing = timing
        self.metrics = metrics
        self.rawCurve = rawCurve
        self.fits = fits
        self.snippets = snippets
    }
}

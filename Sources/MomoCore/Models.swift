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

    public init(tMs: Double, touches: [TouchSample]) {
        self.tMs = tMs
        self.touches = touches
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

    public init(
        durationMs: Double,
        rawDurationMs: Double,
        scaledDurationMs: Double,
        timeScale: Double,
        sampleRateHz: Double,
        frameCount: Int,
        trimmedLeadMs: Double,
        trimmedTailMs: Double
    ) {
        self.durationMs = durationMs
        self.rawDurationMs = rawDurationMs
        self.scaledDurationMs = scaledDurationMs
        self.timeScale = timeScale
        self.sampleRateHz = sampleRateHz
        self.frameCount = frameCount
        self.trimmedLeadMs = trimmedLeadMs
        self.trimmedTailMs = trimmedTailMs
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

    public init(x1: Double, y1: Double, x2: Double, y2: Double, family: String = "Ease Out", rmse: Double, rSquared: Double, css: String? = nil) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
        self.family = family
        self.rmse = rmse
        self.rSquared = rSquared
        self.css = css ?? String(format: "cubic-bezier(%.2f, %.2f, %.2f, %.2f)", x1, y1, x2, y2)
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
        rawPoints: [PathKeyframe2D] = []
    ) {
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
        self.rawPoints = rawPoints.isEmpty ? sampledPoints : rawPoints
    }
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
    public var selectedModel: FitModel
    public var context: StageContext
    public let timing: TimingSummary
    public let metrics: MotionMetrics
    public let rawCurve: [CurvePoint]
    public let fits: MotionFits
    public var snippets: CodeSnippets

    /// Clean, human-readable 1-line motion chip pasted directly into prompts (Wispr Flow style).
    /// Readable in-line AND references the full local take ID for MCP `get_take`.
    public var promptReference: String {
        let dur = Int(round(timing.scaledDurationMs))
        switch detectedKind {
        case .easing:
            return "[motion: \(fits.bezier.family) \(fits.bezier.css) \(dur)ms | id:\(id)]"
        case .spring:
            return String(
                format: "[motion: Spring stiffness=%.0f damping=%.1f %dms | id:%@]",
                fits.spring.stiffness, fits.spring.damping, dur, id
            )
        case .bounce:
            return "[motion: Bounce \(fits.bounce.keyframes.count) keyframes \(dur)ms \(fits.bounce.cssLinear) | id:\(id)]"
        case .path:
            let kfCount = fits.path?.keyframes.count ?? 0
            return "[motion: Position Path \(kfCount) keyframes \(dur)ms | id:\(id)]"
        case .scale:
            if let tf = fits.transform {
                return String(format: "[motion: Scale %.2fx->%.2fx %dms | id:%@]", tf.startScale, tf.endScale, dur, id)
            }
            return "[motion: Scale \(dur)ms | id:\(id)]"
        case .rotation:
            if let tf = fits.transform {
                return String(format: "[motion: Rotation %+.0fdeg %dms | id:%@]", tf.totalRotationDeg, dur, id)
            }
            return "[motion: Rotation \(dur)ms | id:\(id)]"
        case .transform:
            if let tf = fits.transform {
                return String(format: "[motion: Scale %.2fx->%.2fx Rotate %+.0fdeg %dms | id:%@]", tf.startScale, tf.endScale, tf.totalRotationDeg, dur, id)
            }
            return "[motion: Pinch & Rotate \(dur)ms | id:\(id)]"
        case .multi:
            if let multi = fits.multi {
                return "[motion: Multi-Object \(multi.objectCount) tracks stagger \(Int(round(multi.averageStaggerMs)))ms \(dur)ms | id:\(id)]"
            }
            return "[motion: Multi-Object \(dur)ms | id:\(id)]"
        }
    }

    /// Clean, compact Motion JSON built specifically for pasting straight into an AI coding agent prompt (Wispr Flow style).
    public var compactAgentJSON: String {
        var payload: [String: Any] = [
            "id": id,
            "kind": detectedKind.rawValue,
            "model": selectedModel.rawValue,
            "durationMs": Int(round(timing.scaledDurationMs)),
            "summary": metrics.summary
        ]

        switch selectedModel {
        case .bezier:
            payload["easing"] = [
                "family": fits.bezier.family,
                "cubicBezier": [
                    round(fits.bezier.x1 * 100) / 100,
                    round(fits.bezier.y1 * 100) / 100,
                    round(fits.bezier.x2 * 100) / 100,
                    round(fits.bezier.y2 * 100) / 100
                ],
                "css": fits.bezier.css
            ]
        case .spring:
            payload["spring"] = [
                "mass": round(fits.spring.mass * 100) / 100,
                "stiffness": Int(round(fits.spring.stiffness)),
                "damping": round(fits.spring.damping * 10) / 10,
                "response": round(fits.spring.response * 1000) / 1000,
                "dampingRatio": round(fits.spring.dampingRatio * 1000) / 1000
            ]
        case .bounce, .keyframes, .raw:
            if detectedKind == .path, let path = fits.path {
                payload["svgPath"] = path.svgPath
                payload["cubicSegments"] = path.cubicSegments.count
                payload["impactTimesMs"] = path.impactTimesMs.map { Int(round($0)) }
                payload["timingKnots"] = path.timingKnots.map { k in
                    [
                        "t": round(k.t * 1000) / 1000,
                        "s": round(k.s * 1000) / 1000,
                        "dsdt": round(k.dsdt * 100) / 100
                    ]
                }
            } else {
                payload["cssLinear"] = fits.bounce.cssLinear
                payload["keyframes"] = fits.bounce.keyframes.map { kf in
                    [
                        "t": round(kf.t * 1000) / 1000,
                        "tMs": Int(round(kf.tMs)),
                        "value": round(kf.value * 1000) / 1000
                    ]
                }
            }
        }

        if detectedKind == .transform, let tf = fits.transform {
            payload["transform"] = [
                "anchor": [round(tf.anchorX * 1000) / 1000, round(tf.anchorY * 1000) / 1000],
                "scale": [round(tf.startScale * 100) / 100, round(tf.endScale * 100) / 100],
                "rotationDeg": round(tf.totalRotationDeg * 10) / 10
            ]
        } else if detectedKind == .multi, let multi = fits.multi {
            payload["multi"] = [
                "objectCount": multi.objectCount,
                "staggerDelaysMs": multi.staggerDelaysMs.map { Int(round($0)) },
                "averageStaggerMs": Int(round(multi.averageStaggerMs))
            ]
        } else if detectedKind == .path, let path = fits.path {
            payload["pathKeyframes"] = path.keyframes.map { kf in
                [
                    "tMs": Int(round(kf.tMs)),
                    "x": round(kf.x * 1000) / 1000,
                    "y": round(kf.y * 1000) / 1000
                ]
            }
        }

        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return promptReference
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

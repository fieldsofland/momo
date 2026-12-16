import Foundation

/// Position errors in normalized pad coordinates, measured against the raw stroke at the same times.
public struct PathFidelity: Sendable, Equatable {
    public let rmse: Double
    public let maxError: Double
    /// Joint 2D coefficient of determination. A stationary reference scores 1 for an exact fit and 0 otherwise.
    public let rSquared: Double
    public let sampleCount: Int
}

/// Reuse this value when evaluating a path for playback, scoring, or export.
public struct PathEvaluator: Sendable {
    private let segments: [CubicBezierSegment2D]
    private let arcs: [CubicArcLookup]
    private let timing: [PathTimingKnot]
    private let fallback: [PathKeyframe2D]
    private let length: Double
    private let durationMs: Double

    public init(_ path: PathFit) {
        self.init(
            segments: path.cubicSegments,
            timing: path.timingKnots,
            durationMs: path.timingKnots.last?.tMs ?? path.sampledPoints.last?.tMs ?? path.keyframes.last?.tMs ?? 0,
            fallback: path.sampledPoints.isEmpty ? path.keyframes : path.sampledPoints,
            arcs: path.cubicSegments.map { CubicArcLookup($0.scalingX(by: path.padAspectRatio ?? 1)) }
        )
    }

    init(
        segments: [CubicBezierSegment2D],
        timing: [PathTimingKnot],
        durationMs: Double,
        fallback: [PathKeyframe2D] = [],
        arcs: [CubicArcLookup]? = nil
    ) {
        self.segments = segments
        self.arcs = arcs ?? segments.map(CubicArcLookup.init)
        self.timing = timing
        self.durationMs = durationMs
        self.fallback = fallback
        length = segments.last?.endArc ?? 0
    }

    /// Normalized elapsed time is clamped to [0, 1]. Older paths can use their saved position samples.
    public func point(at normalizedTime: Double) -> PathKeyframe2D? {
        guard normalizedTime.isFinite else { return nil }
        let t = min(1, max(0, normalizedTime))
        guard let first = segments.first, let progress = timingValue(at: t) else {
            return interpolatedSample(at: t)
        }
        let arc = progress.s * length
        let index = pathLowerIndex(count: segments.count) { segments[$0].startArc <= arc }
        let segment = segments[index]
        let span = segment.endArc - segment.startArc
        let fraction = span > 0 ? (arc - segment.startArc) / span : 0
        let position = segment.position(at: arcs[index].parameter(atFraction: fraction))
        let speed = durationMs > 0 ? progress.derivative * length * 1_000 / durationMs : 0
        return PathKeyframe2D(
            t: t, tMs: t * durationMs, x: position.x, y: position.y,
            dx: position.x - first.p0x, dy: position.y - first.p0y, speed: speed
        )
    }

    /// Fraction of the fitted arc traversed at normalized elapsed time. Sample-only paths return nil.
    public func arcProgress(at normalizedTime: Double) -> Double? {
        guard normalizedTime.isFinite else { return nil }
        return timingValue(at: min(1, max(0, normalizedTime)))?.s
    }

    public func fidelity(against rawPoints: [PathKeyframe2D]) -> PathFidelity? {
        guard !rawPoints.isEmpty else { return nil }
        let count = Double(rawPoints.count)
        let meanX = rawPoints.reduce(0) { $0 + $1.x } / count
        let meanY = rawPoints.reduce(0) { $0 + $1.y } / count
        var sumSquaredError = 0.0
        var totalVariation = 0.0
        var maxError = 0.0
        for raw in rawPoints {
            guard let fit = point(at: raw.t) else { return nil }
            let error = hypot(fit.x - raw.x, fit.y - raw.y)
            let x = raw.x - meanX
            let y = raw.y - meanY
            sumSquaredError += error * error
            totalVariation += x * x + y * y
            maxError = max(maxError, error)
        }
        let rSquared = totalVariation > 1e-24 ? 1 - sumSquaredError / totalVariation : (maxError <= 1e-12 ? 1 : 0)
        return PathFidelity(
            rmse: sqrt(sumSquaredError / count), maxError: maxError,
            rSquared: rSquared, sampleCount: rawPoints.count
        )
    }

    private func timingValue(at t: Double) -> (s: Double, derivative: Double)? {
        guard timing.count >= 2 else { return nil }
        let i = min(timing.count - 2, pathLowerIndex(count: timing.count) { timing[$0].t <= t })
        let a = timing[i], b = timing[i + 1]
        let h = b.t - a.t
        guard h > 0 else { return (a.s, 0) }
        let u = min(1, max(0, (t - a.t) / h))
        let delta = b.s - a.s
        let m0 = h * a.dsdt, m1 = h * b.dsdt
        let c2 = 3 * delta - 2 * m0 - m1
        let c3 = m0 + m1 - 2 * delta
        let s = a.s + u * (m0 + u * (c2 + u * c3))
        let derivative = (m0 + u * (2 * c2 + 3 * u * c3)) / h
        return (min(b.s, max(a.s, s)), max(0, derivative))
    }

    private func interpolatedSample(at t: Double) -> PathKeyframe2D? {
        guard let first = fallback.first else { return nil }
        let i = pathLowerIndex(count: fallback.count) { fallback[$0].t <= t }
        let a = fallback[i], b = fallback[min(i + 1, fallback.count - 1)]
        let f = b.t > a.t ? min(1, max(0, (t - a.t) / (b.t - a.t))) : 0
        let x = a.x + (b.x - a.x) * f
        let y = a.y + (b.y - a.y) * f
        return PathKeyframe2D(
            t: t, tMs: t * durationMs, x: x, y: y,
            dx: x - first.x, dy: y - first.y, speed: a.speed + (b.speed - a.speed) * f
        )
    }
}

/// Index of the last element satisfying a true-prefix predicate, or zero if the prefix is empty.
func pathLowerIndex(count: Int, while predicate: (Int) -> Bool) -> Int {
    var low = 0
    var high = count
    while high - low > 1 {
        let mid = (low + high) / 2
        if predicate(mid) { low = mid } else { high = mid }
    }
    return low
}

func svgPathData(for segments: [CubicBezierSegment2D], scale: Double = 1) -> String {
    guard let first = segments.first else { return "" }
    let move = String(format: "M %.6f %.6f", first.p0x * scale, first.p0y * scale)
    let curves = segments.map { seg in
        String(format: "C %.6f %.6f %.6f %.6f %.6f %.6f",
               seg.c1x * scale, seg.c1y * scale, seg.c2x * scale, seg.c2y * scale,
               seg.p3x * scale, seg.p3y * scale)
    }
    return ([move] + curves).joined(separator: " ")
}

extension CubicBezierSegment2D {
    func scalingX(by scale: Double, from origin: (x: Double, y: Double) = (0, 0)) -> Self {
        Self(p0x: (p0x - origin.x) * scale, p0y: p0y - origin.y,
             c1x: (c1x - origin.x) * scale, c1y: c1y - origin.y,
             c2x: (c2x - origin.x) * scale, c2y: c2y - origin.y,
             p3x: (p3x - origin.x) * scale, p3y: p3y - origin.y,
             startArc: startArc, endArc: endArc)
    }

    func position(at u: Double) -> (x: Double, y: Double) {
        let v = 1 - u
        let a = v * v * v
        let b = 3 * v * v * u
        let c = 3 * v * u * u
        let d = u * u * u
        return (a * p0x + b * c1x + c * c2x + d * p3x, a * p0y + b * c1y + c * c2y + d * p3y)
    }

    func speed(at u: Double) -> Double {
        let v = 1 - u
        let a = 3 * v * v
        let b = 6 * v * u
        let c = 3 * u * u
        return hypot(a * (c1x - p0x) + b * (c2x - c1x) + c * (p3x - c2x),
                     a * (c1y - p0y) + b * (c2y - c1y) + c * (p3y - c2y))
    }
}

/// Integrate cubic speed with three-point Gauss-Legendre quadrature in each lookup cell.
struct CubicArcLookup: Sendable {
    private static let cells = 32
    private let segment: CubicBezierSegment2D
    private let distances: [Double]
    var length: Double { distances[Self.cells] }

    init(_ segment: CubicBezierSegment2D) {
        self.segment = segment
        var distances = [0.0]
        distances.reserveCapacity(Self.cells + 1)
        for i in 0..<Self.cells {
            let a = Double(i) / Double(Self.cells)
            let b = Double(i + 1) / Double(Self.cells)
            distances.append(distances[i] + Self.integral(segment, from: a, to: b))
        }
        self.distances = distances
    }

    func distance(at u: Double) -> Double {
        if u <= 0 { return 0 }
        if u >= 1 { return length }
        let i = min(Self.cells - 1, Int(u * Double(Self.cells)))
        return distances[i] + Self.integral(segment, from: Double(i) / Double(Self.cells), to: u)
    }

    func parameter(atFraction fraction: Double) -> Double {
        if fraction <= 0 || length <= 0 { return 0 }
        if fraction >= 1 { return 1 }
        let target = fraction * length
        let i = min(Self.cells - 1, pathLowerIndex(count: distances.count) { distances[$0] <= target })
        let a = Double(i) / Double(Self.cells)
        let b = Double(i + 1) / Double(Self.cells)
        let span = distances[i + 1] - distances[i]
        guard span > 0 else { return a }
        var u = a + (b - a) * (target - distances[i]) / span
        for _ in 0..<2 {
            let speed = segment.speed(at: u)
            guard speed > 1e-12 else { break }
            u = min(b, max(a, u - (distance(at: u) - target) / speed))
        }
        return u
    }

    private static func integral(_ segment: CubicBezierSegment2D, from a: Double, to b: Double) -> Double {
        let half = (b - a) / 2
        let mid = (a + b) / 2
        let x = 0.7745966692414834 * half
        return half * (5 * segment.speed(at: mid - x) + 8 * segment.speed(at: mid) + 5 * segment.speed(at: mid + x)) / 9
    }
}

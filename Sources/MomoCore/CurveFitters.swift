import Foundation

public enum CurveMath {
    /// Evaluate 1D cubic Bezier with endpoints (0,0) and (1,1) at normalized time x in [0,1].
    public static func evalCubicBezier(x: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        let clampedX = max(0.0, min(1.0, x))
        if clampedX <= 0 { return 0 }
        if clampedX >= 1 { return 1 }

        let u = bezierParameter(at: clampedX, x1: x1, x2: x2)
        return bezierCoord(u, p1: y1, p2: y2)
    }

    // The bracket also handles legacy CSS presets with crossed or coincident time handles.
    fileprivate static func bezierParameter(at x: Double, x1: Double, x2: Double) -> Double {
        var lo = 0.0
        var hi = 1.0
        var u = x
        for _ in 0..<48 {
            let error = bezierCoord(u, p1: x1, p2: x2) - x
            // Near a flat time handle, use a tighter residual to limit error in value.
            if error == 0 || hi - lo <= 1e-13 { break }
            if error < 0 { lo = u } else { hi = u }
            let derivative = bezierDeriv(u, p1: x1, p2: x2)
            if derivative > 1e-4, abs(error) <= derivative * 1e-13 { break }
            let next = u - error / derivative
            u = next > lo && next < hi ? next : (lo + hi) * 0.5
        }
        return u
    }

    fileprivate static func bezierCoord(_ u: Double, p1: Double, p2: Double) -> Double {
        let inv = 1.0 - u
        return 3.0 * inv * inv * u * p1 + 3.0 * inv * u * u * p2 + u * u * u
    }

    private static func bezierDeriv(_ u: Double, p1: Double, p2: Double) -> Double {
        let inv = 1.0 - u
        return 3.0 * inv * inv * p1 + 6.0 * inv * u * (p2 - p1) + 3.0 * u * u * (1.0 - p2)
    }

    /// Analytical damped harmonic oscillator from x(0) = 0 to target = 1 with initial velocity v0 (units/sec).
    public static func evalSpring(
        tSec: Double,
        mass: Double = 1.0,
        stiffness: Double,
        damping: Double,
        initialVelocity: Double = 0.0
    ) -> Double {
        let t = max(0.0, tSec)
        let m = max(0.05, mass)
        let k = max(1.0, stiffness)
        let c = max(0.1, damping)

        // With y = x - 1, the motion is y'' + 2 * decay * y' + (k / m) * y = 0 from y(0) = -1, y'(0) = v0.
        // One formula covers every damping ratio. Only the cosine and sine terms change with its sign.
        let decay = c / (2.0 * m)
        let discriminant = k / m - decay * decay
        let cosine: Double
        let sine: Double
        if abs(discriminant) * t * t < 1e-6 {
            let envelope = exp(-decay * t)
            cosine = envelope * (1.0 - 0.5 * discriminant * t * t)
            sine = envelope * t * (1.0 - discriminant * t * t / 6.0)
        } else if discriminant > 0 {
            let omegaD = sqrt(discriminant)
            let envelope = exp(-decay * t)
            cosine = envelope * cos(omegaD * t)
            sine = envelope * sin(omegaD * t) / omegaD
        } else {
            let root = sqrt(-discriminant)
            let slow = exp((root - decay) * t)
            let fast = exp(-(root + decay) * t)
            cosine = 0.5 * (slow + fast)
            sine = 0.5 * (slow - fast) / root
        }
        let y = -cosine + (initialVelocity - decay) * sine
        return 1.0 + y
    }

    /// Evaluate both zero-velocity (`still`) and unit-velocity (`push`) spring basis vectors in one pass,
    /// computing `exp`/`sin`/`cos`/`sqrt` once per sample with bit-for-bit identical output to calling `evalSpring` twice.
    static func evalSpringBasis(
        times: [Double],
        mass: Double = 1.0,
        stiffness: Double,
        damping: Double,
        still: inout [Double],
        push: inout [Double]
    ) {
        let m = max(0.05, mass)
        let k = max(1.0, stiffness)
        let c = max(0.1, damping)
        let decay = c / (2.0 * m)
        let discriminant = k / m - decay * decay
        let absDisc = abs(discriminant)
        let omegaD = discriminant > 0 ? sqrt(discriminant) : 0.0
        let root = discriminant < 0 ? sqrt(-discriminant) : 0.0

        for i in times.indices {
            let t = max(0.0, times[i])
            let cosine: Double
            let sine: Double
            if absDisc * t * t < 1e-6 {
                let envelope = exp(-decay * t)
                cosine = envelope * (1.0 - 0.5 * discriminant * t * t)
                sine = envelope * t * (1.0 - discriminant * t * t / 6.0)
            } else if discriminant > 0 {
                let envelope = exp(-decay * t)
                cosine = envelope * cos(omegaD * t)
                sine = envelope * sin(omegaD * t) / omegaD
            } else {
                let slow = exp((root - decay) * t)
                let fast = exp(-(root + decay) * t)
                cosine = 0.5 * (slow + fast)
                sine = 0.5 * (slow - fast) / root
            }
            let stillVal = 1.0 + (-cosine + (0.0 - decay) * sine)
            let withV1 = 1.0 + (-cosine + (1.0 - decay) * sine)
            still[i] = stillVal
            push[i] = withV1 - stillVal
        }
    }

    /// Evaluate piecewise linear keyframes at normalized time t in [0, 1]. Matches CSS `linear()` playback.
    public static func evalKeyframes1D(t: Double, keyframes: [Keyframe1D]) -> Double {
        guard let first = keyframes.first, let last = keyframes.last else { return t }
        if t <= first.t { return first.value }
        if t >= last.t { return last.value }

        var lo = 0
        var hi = keyframes.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if keyframes[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = keyframes[lo]
        let b = keyframes[hi]
        return a.value + (b.value - a.value) * (t - a.t) / max(1e-9, b.t - a.t)
    }

    /// Nelder-Mead derivative-free optimizer for small parameter spaces (2..4 dims).
    public static func nelderMead(
        initial: [Double],
        step: [Double],
        maxIterations: Int = 220,
        tolerance: Double = 1e-6,
        cost: ([Double]) -> Double
    ) -> (params: [Double], value: Double) {
        let n = initial.count
        var simplex: [[Double]] = [initial]
        for i in 0..<n {
            var p = initial
            p[i] += step[i]
            simplex.append(p)
        }
        var values = simplex.map(cost)

        let alpha = 1.0
        let gamma = 2.0
        let rho = 0.5
        let sigma = 0.5

        for _ in 0..<maxIterations {
            let order = values.indices.sorted { values[$0] < values[$1] }
            simplex = order.map { simplex[$0] }
            values = order.map { values[$0] }

            if abs(values[n] - values[0]) < tolerance {
                break
            }

            var centroid = [Double](repeating: 0, count: n)
            for i in 0..<n {
                for j in 0..<n {
                    centroid[j] += simplex[i][j]
                }
            }
            for j in 0..<n { centroid[j] /= Double(n) }

            let xr = (0..<n).map { centroid[$0] + alpha * (centroid[$0] - simplex[n][$0]) }
            let fr = cost(xr)

            if fr < values[0] {
                let xe = (0..<n).map { centroid[$0] + gamma * (xr[$0] - centroid[$0]) }
                let fe = cost(xe)
                if fe < fr {
                    simplex[n] = xe
                    values[n] = fe
                } else {
                    simplex[n] = xr
                    values[n] = fr
                }
            } else if fr < values[n - 1] {
                simplex[n] = xr
                values[n] = fr
            } else {
                let xc: [Double]
                if fr < values[n] {
                    xc = (0..<n).map { centroid[$0] + rho * (xr[$0] - centroid[$0]) }
                } else {
                    xc = (0..<n).map { centroid[$0] + rho * (simplex[n][$0] - centroid[$0]) }
                }
                let fc = cost(xc)
                if fc < min(fr, values[n]) {
                    simplex[n] = xc
                    values[n] = fc
                } else {
                    for i in 1...n {
                        simplex[i] = (0..<n).map { simplex[0][$0] + sigma * (simplex[i][$0] - simplex[0][$0]) }
                        values[i] = cost(simplex[i])
                    }
                }
            }
        }

        let bestIdx = values.indices.min { values[$0] < values[$1] } ?? 0
        return (simplex[bestIdx], values[bestIdx])
    }

    public static func rSquared(actual: [Double], predicted: [Double]) -> Double {
        guard actual.count == predicted.count, !actual.isEmpty else { return 0 }
        let mean = actual.reduce(0, +) / Double(actual.count)
        var ssTot = 0.0
        var ssRes = 0.0
        for i in 0..<actual.count {
            let d = actual[i] - mean
            ssTot += d * d
            let e = actual[i] - predicted[i]
            ssRes += e * e
        }
        if ssTot < 1e-9 { return ssRes < 1e-6 ? 1.0 : 0.0 }
        return max(0.0, min(1.0, 1.0 - ssRes / ssTot))
    }
}

public enum CurveFitters {
    // Measure over a fraction of the stroke so one fast or jittery sample
    // cannot masquerade as a sustained launch, acceleration or exit.
    fileprivate static func hasFastSegment(_ points: [CurvePoint]) -> Bool {
        guard points.count >= 8 else { return false }
        let levels = (0...8).map { progress(in: points, at: Double($0) / 8) }
        let speeds = zip(levels, levels.dropFirst()).map { ($1 - $0) * 8 }
        return (speeds.max() ?? 0) > 1.85 && speeds.allSatisfy { $0 >= -0.1 }
    }

    /// Fit normalized progress on the same hundredth grid used by the CSS export.
    public static func fitBezier(to curve: [CurvePoint]) -> BezierFit {
        let points = curve
            .filter { (0...1).contains($0.t) && $0.value.isFinite }
            .sorted { $0.t < $1.t }
        guard let first = points.first, let last = points.last, first.t < last.t else {
            return BezierFit(x1: 0.42, y1: 0, x2: 0.58, y2: 1, family: "Ease In-Out", rmse: 0, rSquared: 0)
        }

        // Weight by elapsed time so bursts of closely spaced samples cannot dominate the fit.
        let weights = points.indices.map { i in
            let before = points[max(0, i - 1)].t
            let after = points[min(points.count - 1, i + 1)].t
            return (after - before) / (2 * (last.t - first.t))
        }
        let values = points.map(\.value)

        let intervals = (0...16).map { progress(in: points, at: Double($0) / 16) }
        let peakSpeed = zip(intervals, intervals.dropFirst()).map { abs($1 - $0) * 16 }.max() ?? 1
        let startSlope = endpointSlope(in: points, atStart: true, peakSpeed: peakSpeed)
        let endSlope = endpointSlope(in: points, atStart: false, peakSpeed: peakSpeed)
        let anticipation = sustainedExcursion(in: points, range: 0...0.40, baseline: 0, direction: -1, threshold: 0.025)
        let overshoot = sustainedExcursion(in: points, range: 0.35...1, baseline: 1, direction: 1, threshold: 0.055)
        func slopeOptions(_ slope: Double, reversing: Bool) -> [Double] {
            guard slope > 0 || (slope < 0 && reversing) else { return [0] }
            // The first few samples can overstate speed after touch-down smoothing.
            return [0] + [0.55, 0.78, 1.0, 1.20].map { max(-12, min(12, $0 * slope)) }
        }
        let startSlopes = slopeOptions(startSlope, reversing: anticipation > 0)
        let endSlopes = slopeOptions(endSlope, reversing: overshoot > 0)
        let fast = hasFastSegment(points) && anticipation == 0 && overshoot == 0
        let steps = zip(intervals, intervals.dropFirst()).map { $1 - $0 }
        let peak = steps.indices.max { steps[$0] < steps[$1] } ?? 0
        let steep = fast && peak > 0 && peak < steps.count - 1
        // A gentle moving endpoint can be much slower than a snap at
        // the opposite end. Use signed progress over a longer interval
        // to distinguish that motion from one noisy landing sample.
        let startRate = (intervals[2] - intervals[0]) * 8
        let endRate = (intervals[16] - intervals[14]) * 8

        struct Candidate: Sendable {
            let x: (Int, Int)
            let y: (Double, Double)
            let score: Double
        }

        @Sendable
        func evaluatePair(_ left: Int, _ right: Int) -> Candidate? {
            let x1 = Double(left) / 100
            let x2 = Double(right) / 100
            // An interior speed peak can require overlapping time handles.
            // Bound dx/du at its exact quadratic minimum to avoid an almost
            // vertical jump, even after rounding the exported coordinates.
            let overlapping = left >= right
            if overlapping {
                guard steep else { return nil }
                let minimum = 3 * (x1 - pow(2 * x1 - x2, 2) / (1 + 3 * (x1 - x2)))
                guard minimum >= 0.22 else { return nil }
            }
            // Accumulate the weighted error as a quadratic in y1 and y2.
            // Each pair of time handles needs only one inversion per sample.
            var leftSquared = 0.0
            var rightSquared = 0.0
            var cross = 0.0
            var leftResidual = 0.0
            var rightResidual = 0.0
            var residualSquared = 0.0
            for i in points.indices {
                let u = CurveMath.bezierParameter(at: points[i].t, x1: x1, x2: x2)
                let v = 1 - u
                let a = 3 * v * v * u
                let b = 3 * v * u * u
                let residual = u * u * u - values[i]
                let weight = weights[i]
                leftSquared += weight * a * a
                rightSquared += weight * b * b
                cross += weight * a * b
                leftResidual += weight * a * residual
                rightResidual += weight * b * residual
                residualSquared += weight * residual * residual
            }
            func withOptimalSlope(_ optimal: Double, options: [Double]) -> [Double] {
                guard let fastest = options.last, fastest != 0, optimal.isFinite else { return options }
                let slowest = options[1]
                return options + [max(min(slowest, fastest), min(max(slowest, fastest), optimal))]
            }
            let bestStart = -(cross + leftResidual) / (leftSquared * x1)
            let bestEnd = (1 + rightResidual / rightSquared) / (1 - x2)
            var starts = withOptimalSlope(bestStart, options: startSlopes)
            var ends = withOptimalSlope(bestEnd, options: endSlopes)
            // For each time pair, solve the joint least-squares optimum
            // for both value handles as well as the fixed-tangent cases.
            let determinant = leftSquared * rightSquared - cross * cross
            if fast, determinant > 1e-10 {
                let y1 = (cross * rightResidual - rightSquared * leftResidual) / determinant
                let y2 = (cross * leftResidual - leftSquared * rightResidual) / determinant
                if startRate > 0.08, y1 > 0, y1 <= 1 {
                    starts.append(min(y1 / x1, max(3.0 * startRate, startSlope * 1.5)))
                }
                if endRate > 0.08, y2 >= 0, y2 < 1 {
                    ends.append(min((1 - y2) / (1 - x2), max(3.0 * endRate, endSlope * 1.5)))
                }
            }
            let u0 = CurveMath.bezierParameter(at: Double(peak) / 16, x1: x1, x2: x2)
            let u1 = CurveMath.bezierParameter(at: Double(peak + 1) / 16, x1: x1, x2: x2)
            var pairBest: Candidate?
            for start in starts {
                for end in ends {
                    let y1 = Double(Int((start * Double(left)).rounded())) / 100
                    let y2 = Double(100 - Int((end * Double(100 - right)).rounded())) / 100
                    // A cubic can describe one turn here. More complex gestures use keyframes.
                    let anticipates = y1 < 0
                    let overshoots = y1 > 1 || y2 > 1
                    guard !(anticipates && overshoots), y2 >= 0, !(y1 > 1 && y2 < 1) else { continue }
                    if overlapping {
                        guard !anticipates, !overshoots, y2 >= y1 else { continue }
                    } else if !anticipates && !overshoots {
                        guard y2 >= y1 else { continue }
                        let middleSlope = (y2 - y1) / (x2 - x1)
                        let outerSlope = min(y1 / x1, (1 - y2) / (1 - x2))
                        // Keep steady motion from acquiring an extra speed dip between the ends.
                        guard fast || middleSlope + 0.02 >= outerSlope else { continue }
                    }
                    if anticipates || overshoots {
                        let extent = anticipates ? anticipation : overshoot
                        guard extent > 0 else { continue }
                        var excursion = 0.0
                        for step in 1..<32 {
                            let value = CurveMath.bezierCoord(Double(step) / 32, p1: y1, p2: y2)
                            let delta = anticipates ? -value : value - 1
                            if delta > excursion { excursion = delta }
                        }
                        guard excursion >= extent * 0.5, excursion <= extent + 0.01 else { continue }
                    }
                    let sum = residualSquared + leftSquared * y1 * y1 + rightSquared * y2 * y2
                        + 2 * (cross * y1 * y2 + leftResidual * y1 + rightResidual * y2)
                    let error = sqrt(max(0, sum))
                    if overlapping && error > 0.05 { continue }
                    let movingEnds = (y1 == 0 ? 0.0 : 1.0) + (y2 == 1 ? 0.0 : 1.0)
                    // Preserve the fastest sustained interval, using the
                    // same rounded handles that playback will consume.
                    let delta = CurveMath.bezierCoord(u1, p1: y1, p2: y2) - CurveMath.bezierCoord(u0, p1: y1, p2: y2)
                    let speedError = fast ? 0.25 * abs(delta - steps[peak]) : 0
                    let score = hypot(error, speedError) + 0.003 * movingEnds + (overlapping ? 0.001 : 0)
                    if pairBest == nil || score < pairBest!.score {
                        pairBest = Candidate(x: (left, right), y: (y1, y2), score: score)
                    }
                }
            }
            return pairBest
        }

        var best = Candidate(x: (42, 58), y: (0, 1), score: .infinity)
        var visited: Set<Int> = []
        var coarsePairs: [(Int, Int)] = []
        func enqueueCoarse(_ left: Int, _ right: Int) {
            guard (1...99).contains(left), (1...99).contains(right),
                  visited.insert(left * 100 + right).inserted else { return }
            coarsePairs.append((left, right))
        }

        // Coarse search followed by local refinement, including the boundary where handles nearly meet.
        enqueueCoarse(42, 58)
        let grid = [1] + Array(stride(from: 8, through: 92, by: 7)) + [99]
        coarsePairs.reserveCapacity(grid.count * grid.count)
        for left in grid {
            enqueueCoarse(left, left + 1)
            for right in grid where right > left || steep {
                enqueueCoarse(left, right)
            }
        }

        if coarsePairs.count >= 16 {
            let pairs = coarsePairs
            let chunkSize = 12
            let chunkCount = (pairs.count + chunkSize - 1) / chunkSize
            let slots = ParallelSlotStorage<Candidate?>(repeating: nil, count: pairs.count)
            DispatchQueue.concurrentPerform(iterations: chunkCount) { chunk in
                let start = chunk * chunkSize
                let end = min(pairs.count, start + chunkSize)
                for idx in start..<end {
                    let pair = pairs[idx]
                    slots[idx] = evaluatePair(pair.0, pair.1)
                }
            }
            for idx in 0..<pairs.count {
                if let candidate = slots[idx], candidate.score < best.score {
                    best = candidate
                }
            }
        } else {
            for pair in coarsePairs {
                if let candidate = evaluatePair(pair.0, pair.1), candidate.score < best.score {
                    best = candidate
                }
            }
        }

        func consider(_ left: Int, _ right: Int) {
            guard (1...99).contains(left), (1...99).contains(right),
                  visited.insert(left * 100 + right).inserted else { return }
            if let candidate = evaluatePair(left, right), candidate.score < best.score {
                best = candidate
            }
        }
        for step in [3, 1] {
            for _ in 0..<6 {
                let (left, right) = best.x
                for dx in [-step, 0, step] {
                    for dy in [-step, 0, step] {
                        consider(left + dx, right + dy)
                    }
                }
                if best.x == (left, right) { break }
            }
        }

        let x1 = Double(best.x.0) / 100
        let x2 = Double(best.x.1) / 100
        let (y1, y2) = best.y
        let predictions = points.map { CurveMath.evalCubicBezier(x: $0.t, x1: x1, y1: y1, x2: x2, y2: y2) }
        let family: String
        if y1 < 0 {
            family = "Anticipation"
        } else if y1 > 1 || y2 > 1 {
            family = "Overshoot Out"
        } else if steep && max(y1 / x1, (1 - y2) / (1 - x2)) < 0.4 * peakSpeed {
            family = "Ease In-Out"
        } else if y1 > 0 && y2 == 1 {
            family = "Ease Out"
        } else if y1 == 0 && y2 < 1 {
            family = "Ease In"
        } else if y1 > 0 && y2 < 1 {
            family = abs(y1 - x1) <= 0.01 && abs(y2 - x2) <= 0.01 ? "Linear" : "Ease"
        } else {
            family = "Ease In-Out"
        }

        let meanSquaredError = zip(values, predictions).reduce(0.0) { sum, pair in
            let error = pair.0 - pair.1
            return sum + error * error
        } / Double(points.count)
        let rSquared = CurveMath.rSquared(actual: values, predicted: predictions)
        return BezierFit(x1: x1, y1: y1, x2: x2, y2: y2, family: family,
                         rmse: sqrt(meanSquaredError), rSquared: rSquared)
    }

    private static func progress(in points: [CurvePoint], at time: Double) -> Double {
        guard let upper = points.firstIndex(where: { $0.t >= time }) else { return points.last!.value }
        guard upper > 0 else { return points[0].value }
        let a = points[upper - 1]
        let b = points[upper]
        return a.value + (b.value - a.value) * ((time - a.t) / (b.t - a.t))
    }

    private static func endpointSlope(in points: [CurvePoint], atStart: Bool, peakSpeed: Double) -> Double {
        let time = atStart ? 0.0 : 1.0
        let direction = atStart ? 1.0 : -1.0
        guard points.contains(where: { abs($0.t - time) < 1e-8 }),
              points.contains(where: { abs($0.t - time) > 1e-8 && abs($0.t - time) <= 0.07 }) else { return 0 }

        let endpoint = progress(in: points, at: time)
        func secant(_ span: Double) -> Double {
            direction * (progress(in: points, at: time + direction * span) - endpoint) / span
        }
        let near = secant(0.035)
        let farther = secant(0.07)
        // Extrapolate two short secants back to the endpoint. Require a sustained signed launch.
        let slope = 2 * near - farther
        guard near * farther > 0, slope * near > 0, abs(near) >= 0.64 * abs(farther),
              abs(slope) >= max(0.32, 0.23 * peakSpeed) else { return 0 }
        return max(-12, min(12, slope))
    }

    private static func sustainedExcursion(
        in points: [CurvePoint], range: ClosedRange<Double>, baseline: Double, direction: Double, threshold: Double
    ) -> Double {
        var start: Double?
        var peak = 0.0
        var sustainedPeak = 0.0
        for point in points where range.contains(point.t) {
            let excursion = direction * (point.value - baseline)
            if excursion >= threshold {
                if start == nil { start = point.t }
                peak = max(peak, excursion)
                if let start, point.t - start >= 0.045 { sustainedPeak = max(sustainedPeak, peak) }
            } else {
                start = nil
                peak = 0
            }
        }
        return sustainedPeak
    }

    /// Fit an analytical damped spring to a normalized 1D curve over its real duration in ms.
    /// Parameters are rounded to the precision the exporters print, and quality is measured after rounding.
    public static func fitSpring(to curve: [CurvePoint], durationMs: Double) -> SpringFit {
        let durationSec = max(0.016, durationMs / 1000.0)
        let ts = curve.map { $0.t * durationSec }
        let ys = curve.map(\.value)

        let solved = ScalarPhysics.solveSpring(times: ts, values: ys, durationSec: durationSec)
        let stiffness = max(1.0, (solved.stiffness * 100).rounded() / 100)
        let damping = max(0.1, (solved.damping * 100).rounded() / 100)
        let velocity = (solved.velocity * 100).rounded() / 100

        let preds = ts.map {
            CurveMath.evalSpring(tSec: $0, stiffness: stiffness, damping: damping, initialVelocity: velocity)
        }
        let omega0 = sqrt(stiffness)
        let zeta = damping / (2.0 * omega0)
        return SpringFit(
            mass: 1.0,
            stiffness: stiffness,
            damping: damping,
            initialVelocity: velocity,
            dampingRatio: zeta,
            response: (2.0 * Double.pi) / omega0,
            bounce: max(-0.5, min(0.85, 1.0 - zeta)),
            rmse: rootMeanSquareError(ys, preds),
            rSquared: CurveMath.rSquared(actual: ys, predicted: preds)
        )
    }

    /// Turn a 1D curve into keyframes and a CSS `linear()` string that play the same motion.
    ///
    /// `isFloorBounce` is true only when the curve reads as a body bouncing on a floor at 1.0. Contacts then sit
    /// exactly on 1.0 at their performed times, joined by constant-acceleration arcs. Any other motion is traced
    /// to within `tolerance` of its range, with every reversal and hold kept.
    ///
    /// `rmse`, `rSquared`, `bounceCount` and `peakOvershoot` describe the returned keyframes. `bounceCount` is the
    /// number of direction changes, so each contact and each apex counts once. A keyframe's `velocity` is in value
    /// units per normalized time, and at a contact it is the outgoing velocity.
    public static func fitBounceAndKeyframes(to curve: [CurvePoint], durationMs: Double, tolerance: Double = 0.018) -> BounceFit {
        guard curve.count >= 2 else {
            let kfs = [
                Keyframe1D(t: 0, tMs: 0, value: 0, velocity: 1),
                Keyframe1D(t: 1, tMs: durationMs, value: 1, velocity: 1)
            ]
            return BounceFit(
                bounceCount: 0, peakOvershoot: 0, keyframes: kfs, cssLinear: "linear(0, 1)",
                rmse: 0, rSquared: 1, isFloorBounce: false
            )
        }

        let ts = curve.map(\.t)
        let ys = curve.map(\.value)
        let bounce = ScalarPhysics.solveFloorBounce(times: ts, values: ys)
        let keyframes = ScalarPhysics.finalize(
            bounce ?? ScalarPhysics.followFreeform(times: ts, values: ys, tolerance: tolerance),
            durationMs: durationMs
        )
        let played = keyframes.map(\.value)
        let preds = ts.map { CurveMath.evalKeyframes1D(t: $0, keyframes: keyframes) }

        return BounceFit(
            bounceCount: ScalarPhysics.turningPoints(played).count,
            peakOvershoot: max(0.0, (played.max() ?? 1.0) - 1.0),
            keyframes: keyframes,
            cssLinear: ScalarPhysics.cssLinear(keyframes),
            rmse: rootMeanSquareError(ys, preds),
            rSquared: CurveMath.rSquared(actual: ys, predicted: preds),
            isFloorBounce: bounce != nil
        )
    }

    private static func rootMeanSquareError(_ actual: [Double], _ predicted: [Double]) -> Double {
        let sum = zip(actual, predicted).reduce(0.0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
        return sqrt(sum / Double(max(1, actual.count)))
    }

    private struct Vec2 {
        var x: Double
        var y: Double
        static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(x: a.x + b.x, y: a.y + b.y) }
        static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(x: a.x - b.x, y: a.y - b.y) }
        static func * (a: Vec2, s: Double) -> Vec2 { Vec2(x: a.x * s, y: a.y * s) }
        var length: Double { hypot(x, y) }
        func dot(_ o: Vec2) -> Double { x * o.x + y * o.y }
        func normalized() -> Vec2 {
            let l = length
            return l > 1e-9 ? Vec2(x: x / l, y: y / l) : Vec2(x: 1, y: 0)
        }
    }

    private struct FittedCubicInternal {
        var p0: Vec2
        var c1: Vec2
        var c2: Vec2
        var p3: Vec2
        var startIdx: Int
        var endIdx: Int
        var uParams: [Double] // length == endIdx - startIdx + 1
        var maxError: Double

        func exported(startArc: Double, endArc: Double) -> CubicBezierSegment2D {
            CubicBezierSegment2D(
                p0x: p0.x, p0y: p0.y, c1x: c1.x, c1y: c1.y,
                c2x: c2.x, c2y: c2.y, p3x: p3.x, p3y: p3.y,
                startArc: startArc, endArc: endArc
            )
        }
    }

    /// Use pad height as the length unit for geometry and projection.
    /// Keep the original 0...1 coordinates for capture and edge checks.
    static func metricSamples(_ points: [TouchSample], width: Double) -> [TouchSample] {
        guard width != 1 else { return points }
        return points.map {
            TouchSample(id: $0.id, tMs: $0.tMs, x: $0.x * width, y: $0.y, vx: $0.vx * width,
                        vy: $0.vy, size: $0.size, state: $0.state)
        }
    }

    /// Fit tangent-continuous cubic runs and a monotone clock over their arc length.
    public static func fitPath2D(
        samples: [TouchSample],
        rawSamples: [TouchSample]? = nil,
        timeScale: Double = 1.0,
        padAspectRatio: Double? = nil
    ) -> PathFit {
        let aspect = padAspectRatio.flatMap { (0.25...4).contains($0) ? $0 : nil }
        let width = aspect ?? 1
        let samples = metricSamples(samples, width: width)
        let rawSamples = rawSamples.map { metricSamples($0, width: width) }
        guard let first = samples.first, let last = samples.last, samples.count >= 2 else {
            let p = PathKeyframe2D(t: 0, tMs: 0, x: (samples.first?.x ?? 0.5 * width) / width, y: samples.first?.y ?? 0.5, dx: 0, dy: 0, speed: 0)
            return PathFit(arcLength: 0, linearity: 1, maxPerpDeviation: 0, minorSpan: 0, aspect2D: 0, keyframes: [p], sampledPoints: [p], rawPoints: [p], padAspectRatio: aspect)
        }

        // These summary statistics describe the smoothed track in physical units.
        var smoothArcLength = 0.0
        for i in 1..<samples.count {
            smoothArcLength += hypot(samples[i].x - samples[i - 1].x, samples[i].y - samples[i - 1].y)
        }
        let chord = hypot(last.x - first.x, last.y - first.y)
        let linearity = smoothArcLength > 1e-6 ? min(1.0, chord / smoothArcLength) : 1.0

        let nSmooth = Double(samples.count)
        let meanX = samples.reduce(0.0) { $0 + $1.x } / nSmooth
        let meanY = samples.reduce(0.0) { $0 + $1.y } / nSmooth
        var cxx = 0.0, cyy = 0.0, cxy = 0.0
        for s in samples {
            let dx = s.x - meanX
            let dy = s.y - meanY
            cxx += dx * dx
            cyy += dy * dy
            cxy += dx * dy
        }
        let theta = 0.5 * atan2(2.0 * cxy, cxx - cyy)
        let ux = cos(theta), uy = sin(theta)
        let vx = -uy, vy = ux

        var minU = Double.infinity, maxU = -Double.infinity
        var minV = Double.infinity, maxV = -Double.infinity
        for s in samples {
            let dx = s.x - meanX
            let dy = s.y - meanY
            let pu = dx * ux + dy * uy
            let pv = dx * vx + dy * vy
            if pu < minU { minU = pu }
            if pu > maxU { maxU = pu }
            if pv < minV { minV = pv }
            if pv > maxV { maxV = pv }
        }
        let span1 = max(0, maxU - minU)
        let span2 = max(0, maxV - minV)
        let majorSpan = max(span1, span2)
        let minorSpan = min(span1, span2)
        let aspect2D = majorSpan > 1e-5 ? (minorSpan / majorSpan) : 0.0

        var maxPerp = minorSpan * 0.5
        let dxChord = last.x - first.x
        let dyChord = last.y - first.y
        if chord > 1e-5 {
            var chordPerp = 0.0
            for s in samples {
                let perp = abs(dyChord * (s.x - first.x) - dxChord * (s.y - first.y)) / chord
                if perp > chordPerp { chordPerp = perp }
            }
            maxPerp = max(maxPerp, chordPerp)
        }

        let input = rawSamples.flatMap { $0.count >= 2 ? $0 : nil } ?? samples
        let durationScale = timeScale.isFinite ? max(0, timeScale) : 1
        // Keep one position per timestamp. A stalled or duplicate clock cannot carry two positions.
        var sourceSamples: [TouchSample] = []
        for sample in input {
            if let previous = sourceSamples.last {
                if sample.tMs < previous.tMs { continue }
                if sample.tMs == previous.tMs {
                    sourceSamples[sourceSamples.count - 1] = sample
                    continue
                }
            }
            sourceSamples.append(sample)
        }
        let startT = sourceSamples[0].tMs
        let rawPts = sourceSamples.map { Vec2(x: $0.x, y: $0.y) }
        let rawTimesMs = sourceSamples.map { $0.tMs - startT }
        let rawSpanMs = max(1, rawTimesMs.last!)
        let durationMs = rawSpanMs * durationScale
        let mCount = rawPts.count
        guard mCount >= 2 else {
            let p = PathKeyframe2D(t: 0, tMs: 0, x: rawPts[0].x / width, y: rawPts[0].y, dx: 0, dy: 0, speed: 0)
            return PathFit(arcLength: 0, linearity: linearity, maxPerpDeviation: maxPerp,
                           minorSpan: minorSpan, aspect2D: aspect2D, keyframes: [p], sampledPoints: [p], rawPoints: [p], padAspectRatio: aspect)
        }

        var trace = rawPts
        let glide = SignalProcessor.steadyGlide(sourceSamples)
        if let glide {
            // Keep the raw positions for scoring. Use the estimated glide
            // for both geometry and timing so tremor cannot create stops.
            trace = rawTimesMs.map { Vec2(x: glide.x + glide.vx * $0, y: glide.y + glide.vy * $0) }
        }
        let tail = sourceSamples[mCount - 1]
        let beforeTail = sourceSamples[mCount - 2]
        // Keep the timestamp and raw observation when contact collapses on lift-off.
        if tail.state == 6, tail.size < beforeTail.size * 0.35 { trace[mCount - 1] = trace[mCount - 2] }

        var cumArc = [Double](repeating: 0, count: mCount)
        for i in 1..<mCount {
            cumArc[i] = cumArc[i - 1] + (trace[i] - trace[i - 1]).length
        }
        let traceLength = cumArc[mCount - 1]
        let rawArcLength = traceLength + (rawPts[mCount - 1] - trace[mCount - 1]).length

        func pointAtRawArc(_ target: Double) -> Vec2 {
            if target <= 0 { return trace[0] }
            if target >= traceLength { return trace[mCount - 1] }
            var lo = 0
            var hi = mCount - 1
            while hi - lo > 1 {
                let mid = (lo + hi) >> 1
                if cumArc[mid] <= target { lo = mid } else { hi = mid }
            }
            let seg = max(1e-9, cumArc[hi] - cumArc[lo])
            let f = (target - cumArc[lo]) / seg
            return trace[lo] + (trace[hi] - trace[lo]) * f
        }

        func turnAngleDeg(atArc s: Double, radius r: Double) -> Double {
            let pPrev = pointAtRawArc(max(0, s - r))
            let pCur = pointAtRawArc(s)
            let pNext = pointAtRawArc(min(traceLength, s + r))
            let v1 = pCur - pPrev
            let v2 = pNext - pCur
            let l1 = v1.length
            let l2 = v2.length
            guard l1 > 1e-5 && l2 > 1e-5 else { return 0 }
            let cosA = max(-1.0, min(1.0, v1.dot(v2) / (l1 * l2)))
            return acos(cosA) * 180.0 / Double.pi
        }

        // Estimate turns at two spatial scales. A smooth bend grows with the probe radius;
        // a corner has a strong turn even at the smaller scale.
        var impactIndices: [Int] = []
        let near = min(0.024, max(0.007, traceLength * 0.035))
        let far = near * 2.7
        if traceLength > 2 * far && mCount >= 3 {
            var bestIndex: Int?
            var bestScore = 0.0
            var lastCandidateArc = -Double.infinity
            for i in 1..<(mCount - 1) {
                let s = cumArc[i]
                guard s >= near, traceLength - s >= near else { continue }
                let p = trace[i]
                let before = min(far, s)
                let after = min(far, traceLength - s)
                let pIn = pointAtRawArc(s - before), pOut = pointAtRawArc(s + after)
                guard (p - pIn).length >= before * 0.79, (pOut - p).length >= after * 0.79 else { continue }
                let nearTurn = turnAngleDeg(atArc: s, radius: near)
                let farTurn = turnAngleDeg(atArc: s, radius: far)
                let sharpCusp = nearTurn >= 58 && farTurn >= 62 && nearTurn >= 0.76 * farTurn
                // Also recognize intentional 2D L/Z corners where two straight legs meet at a crisp bend
                let straightLegs = aspect2D >= 0.14 && (p - pIn).length >= before * 0.94 && (pOut - p).length >= after * 0.94
                let crispCorner = straightLegs && farTurn >= 65 && farTurn <= 150 && nearTurn >= 38
                guard sharpCusp || crispCorner else { continue }

                if s - lastCandidateArc > near * 1.5 {
                    if let bestIndex { impactIndices.append(bestIndex) }
                    bestIndex = nil
                    bestScore = 0
                }
                // The wider probes qualify the corner. A smaller probe distinguishes its
                // apex from neighboring samples that also see a near-180-degree reversal.
                let tipTurn = turnAngleDeg(atArc: s, radius: near / 3)
                // A retraced line gives several samples the same 180° score.
                // The tip is the sample farthest from both probe points.
                let reach = (p - pIn).length / before + (pOut - p).length / after
                let score = tipTurn * 2 + nearTurn + farTurn + reach
                if score > bestScore {
                    bestScore = score
                    bestIndex = i
                }
                lastCandidateArc = s
            }
            if let bestIndex { impactIndices.append(bestIndex) }
        }
        // A geometric reversal can be either an impact or a smooth stop.
        // Compare speed across the tip with speed over a wider interval. Both
        // types anchor the geometry, but only a stop gets a zero time tangent.
        func arcAtTime(_ ms: Double) -> Double {
            let i = min(mCount - 2, pathLowerIndex(count: mCount) { rawTimesMs[$0] <= ms })
            let f = (ms - rawTimesMs[i]) / (rawTimesMs[i + 1] - rawTimesMs[i])
            return cumArc[i] + (cumArc[i + 1] - cumArc[i]) * f
        }
        let stops = Set(impactIndices.compactMap { i -> Double? in
            let t = rawTimesMs[i]
            let span = min(56, t, rawSpanMs - t)
            guard span >= 32 else { return nil }
            let nearSpeed = (arcAtTime(t + 16) - arcAtTime(t - 16)) / 32
            let wideSpeed = (arcAtTime(t + span) - arcAtTime(t - span)) / (2 * span)
            return nearSpeed < 0.6 * wideSpeed ? t / rawSpanMs : nil
        })
        let runBounds = [0] + impactIndices + [mCount - 1]

        // A hold occupies a small region for long enough to distinguish it from a slow sample.
        // Use its center for both ends so geometry and timing share the same stationary interval.
        // A very slow drag can remain inside the hold radius for several
        // frames at a time. Look for a continuing drift over multiple tremor
        // cycles before flattening it into a succession of tiny pauses.
        func stationaryRange(_ i: Int, _ j: Int, from start: Int, through end: Int, tentative: Bool) -> ClosedRange<Int>? {
            let candidate = tentative ? nil : i...j
            let duration = rawTimesMs[j] - rawTimesMs[i]
            guard duration < 320 else { return candidate }
            var lo = i, hi = j
            while lo > start, rawTimesMs[i] - rawTimesMs[lo] < 180 { lo -= 1 }
            while hi < end, rawTimesMs[hi] - rawTimesMs[j] < 180 { hi += 1 }
            let count = Double(hi - lo + 1)
            var meanTime = 0.0, mean = Vec2(x: 0, y: 0)
            for k in lo...hi {
                meanTime += rawTimesMs[k] / count
                mean = mean + trace[k] * (1 / count)
            }
            var variance = 0.0, spread = 0.0, moment = Vec2(x: 0, y: 0)
            for k in lo...hi {
                let t = rawTimesMs[k] - meanTime
                let point = trace[k] - mean
                variance += t * t
                spread += point.dot(point)
                moment = moment + point * t
            }
            guard variance > 0 else { return candidate }
            let error = spread - moment.dot(moment) / variance
            let speed = moment.length / variance
            guard speed * duration >= 0.0006, speed * (rawTimesMs[hi] - rawTimesMs[lo]) >= 0.002 else { return candidate }
            // Test whether stopping the clock across the candidate better
            // explains both neighboring runs. A real pause delays all later
            // positions. An oscillation only changes the local tangent.
            if min(rawTimesMs[i] - rawTimesMs[lo], rawTimesMs[hi] - rawTimesMs[j]) >= 72 {
                func residual(_ a: Int, _ b: Int) -> Double {
                    var sum = 0.0, squares = 0.0, pausedMoment = Vec2(x: 0, y: 0)
                    let pause = rawTimesMs[b] - rawTimesMs[a]
                    for k in lo...hi {
                        let t = rawTimesMs[k] - rawTimesMs[a]
                        let elapsed = t - min(pause, max(0, t))
                        sum += elapsed
                        squares += elapsed * elapsed
                        pausedMoment = pausedMoment + (trace[k] - mean) * elapsed
                    }
                    return spread - pausedMoment.dot(pausedMoment) / (squares - sum * sum / count)
                }
                var best = residual(i, j)
                // At high speeds a single sample straddling the boundary
                // contributes more error than the entire noise band. Keep
                // the observed quiet interval when the pause is unambiguous.
                if speed * duration > 0.035 && best < 0.30 * error {
                    return i...j
                }
                // Adjust boundaries only for a locally straight glide. A
                // corner or a change of pace needs its measured boundaries.
                if best < 0.65 * error && best <= count * 0.002 * 0.002 {
                    // The hold radius includes part of a slow approach.
                    // Locate both boundaries at sensor cadence, keeping the
                    // search close to the observed stationary interval.
                    var first = i, last = j
                    for _ in 0..<2 {
                        for a in i..<last where rawTimesMs[a] - rawTimesMs[i] <= 48 && rawTimesMs[last] - rawTimesMs[a] >= 60 {
                            let cost = residual(a, last)
                            if cost < best { first = a; best = cost }
                        }
                        for b in (first + 1)..<hi where abs(rawTimesMs[b] - rawTimesMs[j]) <= 48 && rawTimesMs[b] - rawTimesMs[first] >= 60 {
                            let cost = residual(first, b)
                            if cost < best { last = b; best = cost }
                        }
                    }
                    return first...last
                }
            }
            if tentative { return nil }
            if error <= count * 0.00085 * 0.00085 { return nil }
            // For a louder tremor, compare residuals half a cycle apart.
            // A wobble reverses, whereas sustained hesitation or a corner
            // produces a persistent deviation from the local tangent.
            guard error <= count * 0.003 * 0.003 else { return candidate }
            var opposite = 0.0, pairs = 0.0, k = lo
            for h in lo...hi where rawTimesMs[h] - rawTimesMs[lo] >= 60 {
                while k < h && rawTimesMs[h] - rawTimesMs[k + 1] >= 60 { k += 1 }
                let dt = rawTimesMs[h] - rawTimesMs[k]
                let residual = trace[h] - trace[k] - moment * (dt / variance)
                opposite += residual.dot(residual)
                pairs += 1
            }
            return opposite * count > 1.6 * pairs * error ? nil : candidate
        }
        let cuspSet = Set(impactIndices)
        var holds: [ClosedRange<Int>] = []
        var fairPts = trace
        for (a, b) in zip(runBounds, runBounds.dropFirst()) where glide == nil {
            var i = a
            while i < b {
                var j = i
                while j < b && (trace[j + 1] - trace[i]).length <= 0.002 {
                    j += 1
                }
                // A brief hold sampled near a tremor peak can span more
                // than the radius. A larger cluster must also pass the
                // delayed motion test, never the radius test alone.
                let tentative = rawTimesMs[j] - rawTimesMs[i] < 65
                if tentative {
                    while j < b && (trace[j + 1] - trace[i]).length <= 0.0035 { j += 1 }
                }
                if rawTimesMs[j] - rawTimesMs[i] >= 65,
                   let range = stationaryRange(i, j, from: a, through: b, tentative: tentative) {
                    i = range.lowerBound
                    j = range.upperBound
                    let center = i == a ? trace[i] : j == b ? trace[j]
                        : range.reduce(Vec2(x: 0, y: 0)) { $0 + trace[$1] } * (1 / Double(range.count))
                    for k in range { fairPts[k] = center }
                    holds.append(range)
                    i = j + 1
                } else {
                    i += 1
                }
            }
        }

        // Fit a local quadratic in capture time. This preserves constant velocity and acceleration
        // while damping short-period wobble, independent of event rate. Endpoints, cusps and holds
        // bound the filter, and the correction limit preserves fast features.
        let anchors = Set(runBounds + holds.flatMap { [$0.lowerBound, $0.upperBound] }).sorted()
        let observations = fairPts
        let holdRanges = Set(holds)
        for (a, b) in zip(anchors, anchors.dropFirst()) {
            guard b > a + 1, !holdRanges.contains(a...b) else { continue }
            fairPathRun(points: &fairPts, observations: observations, times: rawTimesMs, from: a, to: b, width: width)
        }

        var fairCumArc = [Double](repeating: 0, count: mCount)
        for i in 1..<mCount {
            fairCumArc[i] = fairCumArc[i - 1] + (fairPts[i] - fairPts[i - 1]).length
        }
        let totalFairArc = max(1e-6, fairCumArc.last ?? 1e-6)

        func pointAtFairArc(_ target: Double) -> Vec2 {
            if target <= 0 { return fairPts[0] }
            if target >= totalFairArc { return fairPts[mCount - 1] }
            var lo = 0
            var hi = mCount - 1
            while hi - lo > 1 {
                let mid = (lo + hi) >> 1
                if fairCumArc[mid] <= target { lo = mid } else { hi = mid }
            }
            let seg = max(1e-9, fairCumArc[hi] - fairCumArc[lo])
            let f = (target - fairCumArc[lo]) / seg
            return fairPts[lo] + (fairPts[hi] - fairPts[lo]) * f
        }

        // Split until each cubic fits its run within tolerance, with shared tangents at smooth joins.
        let errorTol = min(0.007, max(0.0015, totalFairArc * 0.014))
        let rTan = min(0.04, totalFairArc * 0.10)

        func estimateTangent(at idx: Int, runStart: Int, runEnd: Int) -> Vec2 {
            let s = fairCumArc[idx]
            let sMin = fairCumArc[runStart]
            let sMax = fairCumArc[runEnd]
            let pA: Vec2
            let pB: Vec2
            if idx == runStart {
                pA = fairPts[runStart]
                pB = pointAtFairArc(min(sMax, s + rTan))
            } else if idx == runEnd {
                pA = pointAtFairArc(max(sMin, s - rTan))
                pB = fairPts[runEnd]
            } else {
                pA = pointAtFairArc(max(sMin, s - rTan))
                pB = pointAtFairArc(min(sMax, s + rTan))
            }
            let diff = pB - pA
            if diff.length > 1e-6 { return diff.normalized() }
            let fallback = fairPts[min(runEnd, idx + 1)] - fairPts[max(runStart, idx - 1)]
            return fallback.normalized()
        }

        func evalCubic(_ p0: Vec2, _ c1: Vec2, _ c2: Vec2, _ p3: Vec2, _ u: Double) -> Vec2 {
            let inv = 1.0 - u
            let b0 = inv * inv * inv
            let b1 = 3.0 * inv * inv * u
            let b2 = 3.0 * inv * u * u
            let b3 = u * u * u
            return Vec2(
                x: b0 * p0.x + b1 * c1.x + b2 * c2.x + b3 * p3.x,
                y: b0 * p0.y + b1 * c1.y + b2 * c2.y + b3 * p3.y
            )
        }

        func evalCubicD1(_ p0: Vec2, _ c1: Vec2, _ c2: Vec2, _ p3: Vec2, _ u: Double) -> Vec2 {
            let inv = 1.0 - u
            return ((c1 - p0) * (3.0 * inv * inv))
                + ((c2 - c1) * (6.0 * inv * u))
                + ((p3 - c2) * (3.0 * u * u))
        }

        func evalCubicD2(_ p0: Vec2, _ c1: Vec2, _ c2: Vec2, _ p3: Vec2, _ u: Double) -> Vec2 {
            let inv = 1.0 - u
            return ((c2 - c1 * 2.0 + p0) * (6.0 * inv))
                + ((p3 - c2 * 2.0 + c1) * (6.0 * u))
        }

        func clampRayToPad(origin: Vec2, dir: Vec2, alpha: Double) -> Double {
            var a = alpha
            let eps = 1e-9
            if dir.x > eps { a = min(a, max(0, (width - origin.x) / dir.x)) }
            else if dir.x < -eps { a = min(a, max(0, (0.0 - origin.x) / dir.x)) }
            if dir.y > eps { a = min(a, max(0, (1.0 - origin.y) / dir.y)) }
            else if dir.y < -eps { a = min(a, max(0, (0.0 - origin.y) / dir.y)) }
            return max(0, a)
        }

        func subdivideCubic(_ p0: Vec2, _ c1: Vec2, _ c2: Vec2, _ p3: Vec2, from ua: Double, to ub: Double) -> (Vec2, Vec2, Vec2, Vec2) {
            func splitLeft(_ q0: Vec2, _ q1: Vec2, _ q2: Vec2, _ q3: Vec2, _ t: Double) -> (Vec2, Vec2, Vec2, Vec2) {
                let m01 = q0 + (q1 - q0) * t
                let m12 = q1 + (q2 - q1) * t
                let m23 = q2 + (q3 - q2) * t
                let m012 = m01 + (m12 - m01) * t
                let m123 = m12 + (m23 - m12) * t
                let m0123 = m012 + (m123 - m012) * t
                return (q0, m01, m012, m0123)
            }
            func splitRight(_ q0: Vec2, _ q1: Vec2, _ q2: Vec2, _ q3: Vec2, _ t: Double) -> (Vec2, Vec2, Vec2, Vec2) {
                let m01 = q0 + (q1 - q0) * t
                let m12 = q1 + (q2 - q1) * t
                let m23 = q2 + (q3 - q2) * t
                let m012 = m01 + (m12 - m01) * t
                let m123 = m12 + (m23 - m12) * t
                let m0123 = m012 + (m123 - m012) * t
                return (m0123, m123, m23, q3)
            }
            let r = splitRight(p0, c1, c2, p3, ua)
            let localT = ub > ua + 1e-9 ? min(1.0, max(0.0, (ub - ua) / max(1e-9, 1.0 - ua))) : 0.0
            return splitLeft(r.0, r.1, r.2, r.3, localT)
        }

        func computeConvexHullError(
            p0: Vec2, c1: Vec2, c2: Vec2, p3: Vec2,
            i0: Int, i1: Int, uParams: [Double]
        ) -> (maxErr: Double, worstIdx: Int) {
            var maxErr = 0.0
            var worstIdx = (i0 + i1) / 2
            let count = i1 - i0 + 1
            for k in 0..<count {
                let ptErr = (evalCubic(p0, c1, c2, p3, uParams[k]) - fairPts[i0 + k]).length
                if ptErr > maxErr {
                    maxErr = ptErr
                    worstIdx = i0 + k
                }
            }
            // Continuous ordered convex-hull discrepancy on each recorded chord interval [u_k, u_{k+1}]
            for k in 0..<(count - 1) {
                let ua = uParams[k]
                let ub = uParams[k + 1]
                let a = fairPts[i0 + k]
                let b = fairPts[i0 + k + 1]
                let l1 = a + (b - a) * (1.0 / 3.0)
                let l2 = a + (b - a) * (2.0 / 3.0)
                let sub = subdivideCubic(p0, c1, c2, p3, from: ua, to: ub)
                let d0 = (sub.0 - a).length
                let d1 = (sub.1 - l1).length
                let d2 = (sub.2 - l2).length
                let d3 = (sub.3 - b).length
                let hullErr = max(max(d0, d1), max(d2, d3))
                if hullErr > maxErr {
                    maxErr = hullErr
                    worstIdx = (d0 + d1 >= d2 + d3) ? (i0 + k) : (i0 + k + 1)
                }
            }
            if worstIdx <= i0 { worstIdx = min(i1 - 1, i0 + 1) }
            if worstIdx >= i1 { worstIdx = max(i0 + 1, i1 - 1) }
            return (maxErr, worstIdx)
        }

        func solveHandles(i0: Int, i1: Int, tLeft: Vec2, tRight: Vec2, uParams: [Double]) -> (Vec2, Vec2) {
            let p0 = fairPts[i0]
            let p3 = fairPts[i1]
            let segArc = max(1e-5, fairCumArc[i1] - fairCumArc[i0])
            let count = i1 - i0 + 1
            if fairCumArc[i1] == fairCumArc[i0] { return (p0, p3) }
            if count <= 2 {
                let d = (p3 - p0).length / 3.0
                let a1 = clampRayToPad(origin: p0, dir: tLeft, alpha: d)
                let a2 = clampRayToPad(origin: p3, dir: Vec2(x: -tRight.x, y: -tRight.y), alpha: d)
                return (p0 + tLeft * a1, p3 - tRight * a2)
            }

            var c00 = 0.0, c01 = 0.0, c11 = 0.0
            var x0 = 0.0, x1 = 0.0
            for k in 0..<count {
                let u = uParams[k]
                let inv = 1.0 - u
                let b0 = inv * inv * inv
                let b1 = 3.0 * inv * inv * u
                let b2 = 3.0 * inv * u * u
                let b3 = u * u * u
                let a1 = tLeft * b1
                let a2 = tRight * (-b2)
                let base = p0 * (b0 + b1) + p3 * (b2 + b3)
                let rhs = fairPts[i0 + k] - base
                c00 += a1.dot(a1)
                c01 += a1.dot(a2)
                c11 += a2.dot(a2)
                x0 += a1.dot(rhs)
                x1 += a2.dot(rhs)
            }

            let det = c00 * c11 - c01 * c01
            let defaultAlpha = max(1e-4, segArc / 3.0)
            var alphaL = defaultAlpha
            var alphaR = defaultAlpha
            if abs(det) > 1e-10 {
                let solL = (x0 * c11 - c01 * x1) / det
                let solR = (c00 * x1 - x0 * c01) / det
                if solL > 1e-5 && solR > 1e-5 {
                    alphaL = solL
                    alphaR = solR
                }
            }
            let maxHandle = max(1e-4, segArc * 0.72)
            alphaL = clampRayToPad(origin: p0, dir: tLeft, alpha: min(maxHandle, max(1e-5, alphaL)))
            alphaR = clampRayToPad(origin: p3, dir: Vec2(x: -tRight.x, y: -tRight.y), alpha: min(maxHandle, max(1e-5, alphaR)))
            return (p0 + tLeft * alphaL, p3 - tRight * alphaR)
        }

        func fitSingleCubic(i0: Int, i1: Int, tLeft: Vec2, tRight: Vec2) -> (seg: FittedCubicInternal, worstIdx: Int) {
            let p0 = fairPts[i0]
            let p3 = fairPts[i1]
            let count = i1 - i0 + 1
            let spanArc = max(1e-7, fairCumArc[i1] - fairCumArc[i0])
            var u = [Double](repeating: 0, count: count)
            for k in 0..<count {
                u[k] = (fairCumArc[i0 + k] - fairCumArc[i0]) / spanArc
            }
            u[0] = 0.0
            u[count - 1] = 1.0

            let (c1, c2) = solveHandles(i0: i0, i1: i1, tLeft: tLeft, tRight: tRight, uParams: u)
            var bestErr = computeConvexHullError(p0: p0, c1: c1, c2: c2, p3: p3, i0: i0, i1: i1, uParams: u)
            var bestC1 = c1, bestC2 = c2, bestU = u

            // Up to 4 safeguarded Newton reparameterization passes preserving strict sample ordering
            if count > 3 {
                for _ in 0..<4 {
                    var nextU = bestU
                    for k in 1..<(count - 1) {
                        let uk = bestU[k]
                        let q = evalCubic(p0, bestC1, bestC2, p3, uk)
                        let q1 = evalCubicD1(p0, bestC1, bestC2, p3, uk)
                        let q2 = evalCubicD2(p0, bestC1, bestC2, p3, uk)
                        let diff = q - fairPts[i0 + k]
                        let num = diff.dot(q1)
                        let den = q1.dot(q1) + diff.dot(q2)
                        if abs(den) > 1e-9 {
                            let step = max(-0.08, min(0.08, num / den))
                            nextU[k] = uk - step
                        }
                    }
                    // Enforce monotone ordering in [0, 1]
                    nextU[0] = 0.0
                    nextU[count - 1] = 1.0
                    for k in 1..<(count - 1) {
                        nextU[k] = max(nextU[k - 1], min(1, nextU[k]))
                    }
                    let (nc1, nc2) = solveHandles(i0: i0, i1: i1, tLeft: tLeft, tRight: tRight, uParams: nextU)
                    let nextErr = computeConvexHullError(p0: p0, c1: nc1, c2: nc2, p3: p3, i0: i0, i1: i1, uParams: nextU)
                    if nextErr.maxErr < bestErr.maxErr - 1e-5 {
                        bestErr = nextErr
                        bestC1 = nc1
                        bestC2 = nc2
                        bestU = nextU
                    } else {
                        break
                    }
                }
            }

            let seg = FittedCubicInternal(
                p0: p0, c1: bestC1, c2: bestC2, p3: p3,
                startIdx: i0, endIdx: i1,
                uParams: bestU, maxError: bestErr.maxErr
            )
            return (seg, bestErr.worstIdx)
        }

        func fitRunRecursive(i0: Int, i1: Int, tLeft: Vec2, tRight: Vec2, runStart: Int, runEnd: Int, depth: Int) -> [FittedCubicInternal] {
            let res = fitSingleCubic(i0: i0, i1: i1, tLeft: tLeft, tRight: tRight)
            if res.seg.maxError <= errorTol || i1 - i0 <= 1 || depth >= 10 {
                return [res.seg]
            }
            let splitIdx = max(i0 + 1, min(i1 - 1, res.worstIdx))
            let tMid = estimateTangent(at: splitIdx, runStart: runStart, runEnd: runEnd)
            let leftSegs = fitRunRecursive(i0: i0, i1: splitIdx, tLeft: tLeft, tRight: tMid, runStart: runStart, runEnd: runEnd, depth: depth + 1)
            let rightSegs = fitRunRecursive(i0: splitIdx, i1: i1, tLeft: tMid, tRight: tRight, runStart: runStart, runEnd: runEnd, depth: depth + 1)
            return leftSegs + rightSegs
        }

        var allCubics: [FittedCubicInternal] = []
        for rIdx in 0..<(runBounds.count - 1) {
            let a = runBounds[rIdx]
            let b = runBounds[rIdx + 1]
            let p0 = fairPts[a], p3 = fairPts[b]
            let chord = p3 - p0
            let chordSquared = chord.dot(chord)
            if chordSquared > 1e-12 {
                // A straight run needs straight handles. Small endpoint tangent errors on a long
                // swipe would otherwise amplify into a visible bow across the whole path.
                var u: [Double] = []
                var error = 0.0
                var errorSquared = 0.0
                for i in a...b {
                    let t = max(u.last ?? 0, min(1, (fairPts[i] - p0).dot(chord) / chordSquared))
                    u.append(t)
                    let delta = p0 + chord * t - fairPts[i]
                    error = max(error, delta.length)
                    errorSquared += delta.dot(delta)
                }
                let rms = sqrt(errorSquared / Double(u.count))
                if error <= errorTol || (error <= 1.5 * errorTol && rms < 0.6 * errorTol) {
                    allCubics.append(FittedCubicInternal(
                        p0: p0, c1: p0 + chord * (1.0 / 3), c2: p3 - chord * (1.0 / 3), p3: p3,
                        startIdx: a, endIdx: b, uParams: u, maxError: error
                    ))
                    continue
                }
            }
            let tStart = estimateTangent(at: a, runStart: a, runEnd: b)
            let tEnd = estimateTangent(at: b, runStart: a, runEnd: b)
            var runSegs = fitRunRecursive(i0: a, i1: b, tLeft: tStart, tRight: tEnd, runStart: a, runEnd: b, depth: 0)

            // Adjacent merge cleanup inside this smooth run (never merges across confirmed cusps!)
            var merged = true
            while merged && runSegs.count >= 2 {
                merged = false
                var j = 0
                while j + 1 < runSegs.count {
                    let sA = runSegs[j]
                    let sB = runSegs[j + 1]
                    let tL = estimateTangent(at: sA.startIdx, runStart: a, runEnd: b)
                    let tR = estimateTangent(at: sB.endIdx, runStart: a, runEnd: b)
                    let candidate = fitSingleCubic(i0: sA.startIdx, i1: sB.endIdx, tLeft: tL, tRight: tR)
                    if candidate.seg.maxError <= errorTol {
                        runSegs.replaceSubrange(j...(j + 1), with: [candidate.seg])
                        merged = true
                    } else {
                        j += 1
                    }
                }
            }
            allCubics.append(contentsOf: runSegs)
        }

        var totalFittedArc = 0.0
        var exportedCubics: [CubicBezierSegment2D] = []
        var arcTables: [CubicArcLookup] = []
        var sampleArc = [Double](repeating: 0, count: mCount)
        for seg in allCubics {
            let base = totalFittedArc
            let arc = CubicArcLookup(seg.exported(startArc: 0, endArc: 0))
            totalFittedArc += arc.length
            arcTables.append(arc)
            exportedCubics.append(seg.exported(startArc: base, endArc: totalFittedArc))
            for (offset, u) in seg.uParams.enumerated() {
                sampleArc[seg.startIdx + offset] = base + arc.distance(at: u)
            }
        }

        var timingAnchors: [Int: Double] = [:]
        for i in runBounds { timingAnchors[i] = sampleArc[i] }
        for hold in holds {
            let lower = hold.lowerBound
            let upper = hold.upperBound
            let arc = lower == 0 || cuspSet.contains(lower) ? sampleArc[lower]
                : upper == mCount - 1 || cuspSet.contains(upper) ? sampleArc[upper]
                : (sampleArc[lower] + sampleArc[upper]) * 0.5
            for i in hold { sampleArc[i] = arc }
            timingAnchors[lower] = arc
            timingAnchors[upper] = arc
        }
        // The fit parameters establish the ordered correspondence, including at self-crossings.
        // Keep events exact and add detail where a single interval would smear a speed change.
        var knotTimes = [0.0]
        var knotArcs = [0.0]
        var knotImpacts = [false]
        func addTimingInterval(
            from a: (ms: Double, arc: Double), to b: (ms: Double, arc: Double),
            impact: Bool, depth: Int = 0
        ) {
            var worst: Int?
            var error = 0.007
            if depth < 8, b.arc - a.arc > error {
                var i = pathLowerIndex(count: mCount) { rawTimesMs[$0] <= a.ms } + 1
                while i < mCount && rawTimesMs[i] < b.ms {
                    let f = (rawTimesMs[i] - a.ms) / (b.ms - a.ms)
                    let expected = a.arc + (b.arc - a.arc) * f
                    let deviation = abs(sampleArc[i] - expected)
                    if deviation > error {
                        error = deviation
                        worst = i
                    }
                    i += 1
                }
            }
            if let worst {
                let middle = (ms: rawTimesMs[worst], arc: max(a.arc, min(b.arc, sampleArc[worst])))
                addTimingInterval(from: a, to: middle, impact: false, depth: depth + 1)
                addTimingInterval(from: middle, to: b, impact: impact, depth: depth + 1)
            } else {
                knotTimes.append(b.ms / rawSpanMs)
                knotArcs.append(b.arc)
                knotImpacts.append(impact)
            }
        }
        for (a, b) in zip(anchors, anchors.dropFirst()) {
            let span = rawTimesMs[b] - rawTimesMs[a]
            let startArc = timingAnchors[a]!, endArc = timingAnchors[b]!
            let steps = endArc > startArc ? Int(min(Double(b - a), ceil(span / 52))) : 1
            var previous = (ms: rawTimesMs[a], arc: startArc)
            for step in 1...steps {
                let atEnd = step == steps
                let ms = atEnd ? rawTimesMs[b] : rawTimesMs[a] + span * Double(step) / Double(steps)
                let k = min(b - 1, pathLowerIndex(count: mCount) { rawTimesMs[$0] <= ms })
                let f = (ms - rawTimesMs[k]) / (rawTimesMs[k + 1] - rawTimesMs[k])
                let arc = atEnd ? endArc : sampleArc[k] + (sampleArc[k + 1] - sampleArc[k]) * f
                let current = (ms: ms, arc: max(previous.arc, min(endArc, arc)))
                addTimingInterval(from: previous, to: current, impact: atEnd && cuspSet.contains(b))
                previous = current
            }
        }
        if knotTimes.last! < 1 {
            knotTimes.append(1)
            knotArcs.append(totalFittedArc)
            knotImpacts.append(false)
        }
        let timingKnots = pathTimingKnots(
            times: knotTimes, progress: knotArcs.map { totalFittedArc > 0 ? $0 / totalFittedArc : 0 },
            impacts: knotImpacts, stops: stops, durationMs: durationMs
        )
        let evaluator = PathEvaluator(
            segments: exportedCubics, timing: timingKnots, durationMs: durationMs, arcs: arcTables
        )

        // Keep the paired, uniform sample arrays for older consumers. Include exact events
        // and a denser timing grid when reducing the animation's linear position keyframes.
        let sampleCount = 64
        let sampledPoints = (0..<sampleCount).map { evaluator.point(at: Double($0) / Double(sampleCount - 1))! }
        let rawPositions = sampledPoints.map { interpolateSample(sourceSamples, atMs: startT + $0.t * rawSpanMs) }
        let gridSeconds = durationMs / (1_000 * Double(sampleCount - 1))
        let rawPoints = sampledPoints.enumerated().map { i, fit in
            let p = rawPositions[i]
            let a = rawPositions[max(0, i - 1)], b = rawPositions[min(sampleCount - 1, i + 1)]
            let distance = hypot(p.x - a.x, p.y - a.y) + hypot(b.x - p.x, b.y - p.y)
            let steps = i == 0 || i == sampleCount - 1 ? 1.0 : 2.0
            return PathKeyframe2D(
                t: fit.t, tMs: fit.tMs, x: p.x, y: p.y,
                dx: p.x - rawPts[0].x, dy: p.y - rawPts[0].y,
                speed: gridSeconds > 0 ? distance / (steps * gridSeconds) : 0
            )
        }

        let eventTimes = Set(anchors.map { rawTimesMs[$0] / rawSpanMs } + [1])
        var denseTimes = eventTimes
        for (a, b) in zip(timingKnots, timingKnots.dropFirst()) {
            for i in 0..<4 { denseTimes.insert(a.t + (b.t - a.t) * Double(i) / 4) }
        }
        let dense = denseTimes.sorted().map { evaluator.point(at: $0)! }
        let events = dense.indices.filter { eventTimes.contains(dense[$0].t) }
        var keyframes = [dense[0]]
        for (start, end) in zip(events, events.dropFirst()) {
            let selected = rdpTimePosition2D(points: dense, start: start, end: end, epsilon: 0.002)
            keyframes.append(contentsOf: selected.dropFirst().map { dense[$0] })
        }

        func normalized(_ points: [PathKeyframe2D]) -> [PathKeyframe2D] {
            guard width != 1 else { return points }
            return points.map {
                PathKeyframe2D(t: $0.t, tMs: $0.tMs, x: $0.x / width, y: $0.y,
                                dx: $0.dx / width, dy: $0.dy, speed: $0.speed)
            }
        }
        // If the user traced a closed loop (circle, oval, figure-8) multiple times, average all passes
        // into one silky, round periodic Fourier cycle so playback loops cleanly without polygon faceting.
        if rawSpanMs >= 800, traceLength >= 1.25,
           let loopFit = tryFitSeamlessLoop(
               trace: trace, rawTimesMs: rawTimesMs, rawSpanMs: rawSpanMs,
               timeScale: timeScale, width: width, aspect: aspect,
               rawArcLength: rawArcLength, linearity: linearity, maxPerp: maxPerp,
               minorSpan: minorSpan, aspect2D: aspect2D, rawPoints: normalized(rawPoints)
           ) {
            return loopFit
        }
        return PathFit(
            arcLength: rawArcLength, fittedArcLength: totalFittedArc,
            linearity: linearity, maxPerpDeviation: maxPerp, minorSpan: minorSpan, aspect2D: aspect2D,
            maxSpatialError: allCubics.map(\.maxError).max() ?? 0,
            svgPath: svgPathData(for: exportedCubics),
            cubicSegments: exportedCubics.map { $0.scalingX(by: 1 / width) }, timingKnots: timingKnots,
            impactTimesMs: timingKnots.filter(\.isImpact).map(\.tMs),
            keyframes: normalized(keyframes), sampledPoints: normalized(sampledPoints), rawPoints: normalized(rawPoints),
            padAspectRatio: aspect
        )
    }

    /// Detect a multi-pass closed loop (>= 1.6 cycles) and average all passes into one smooth, round
    /// 4-harmonic periodic cycle represented as 8 C1 cubic Bézier segments.
    private static func tryFitSeamlessLoop(
        trace: [Vec2], rawTimesMs: [Double], rawSpanMs: Double,
        timeScale: Double, width: Double, aspect: Double?,
        rawArcLength: Double, linearity: Double, maxPerp: Double,
        minorSpan: Double, aspect2D: Double, rawPoints: [PathKeyframe2D]
    ) -> PathFit? {
        guard trace.count >= 24, rawSpanMs > 0 else { return nil }
        let xs = trace.map(\.x), ys = trace.map(\.y)
        let bboxDiag = hypot((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
        guard bboxDiag >= 0.20, aspect2D >= 0.22 else { return nil }

        // Resample uniformly in time onto N = 128 points
        let n = 128
        var uniform: [Vec2] = []
        uniform.reserveCapacity(n)
        var cursor = 0
        for i in 0..<n {
            let t = rawSpanMs * Double(i) / Double(n - 1)
            while cursor + 1 < rawTimesMs.count - 1 && rawTimesMs[cursor + 1] < t { cursor += 1 }
            let t0 = rawTimesMs[cursor], t1 = rawTimesMs[min(rawTimesMs.count - 1, cursor + 1)]
            let f = t1 > t0 ? max(0, min(1, (t - t0) / (t1 - t0))) : 0
            let a = trace[cursor], b = trace[min(trace.count - 1, cursor + 1)]
            uniform.append(a + (b - a) * f)
        }

        // Autocorrelation lag search for 1.6 .. 5.0 cycles
        let minLag = max(18, Int(Double(n) * 0.18))
        let maxLag = min(n - 20, Int(Double(n) * 0.62))
        guard minLag < maxLag else { return nil }

        func lagError(_ lag: Int) -> Double {
            let pairs = n - lag
            var sum = 0.0
            for i in 0..<pairs {
                sum += (uniform[i] - uniform[i + lag]).length
            }
            return (sum / Double(pairs)) / bboxDiag
        }

        var bestLag = minLag
        var bestErr = Double.infinity
        for lag in minLag...maxLag {
            let e = lagError(lag)
            if e < bestErr {
                bestErr = e
                bestLag = lag
            }
        }
        guard bestErr <= 0.18 else { return nil }
        // Confirm real periodicity (half-cycle is far away, not a stationary cluster)
        let halfErr = lagError(max(4, bestLag / 2))
        guard halfErr >= max(0.28, bestErr * 2.0) else { return nil }

        // Fit a smooth periodic Fourier series to all passes folded modulo bestLag.
        // Harmonics 1 and 2 capture circles, ovals, and figure-8 lemniscates cleanly;
        // gently damping harmonic 3 removes hand-drawn corneriness so lobes feel round and full.
        let period = Double(bestLag)
        let harmonics = 3
        var a0x = 0.0, a0y = 0.0
        for p in uniform { a0x += p.x; a0y += p.y }
        a0x /= Double(n); a0y /= Double(n)

        var ax = [Double](repeating: 0, count: harmonics + 1)
        var bx = [Double](repeating: 0, count: harmonics + 1)
        var ay = [Double](repeating: 0, count: harmonics + 1)
        var by = [Double](repeating: 0, count: harmonics + 1)
        for k in 1...harmonics {
            let damp = k <= 2 ? 1.0 : 0.30
            var cc = 0.0, ss = 0.0, cx = 0.0, sx = 0.0, cy = 0.0, sy = 0.0
            for i in 0..<n {
                let phi = 2.0 * Double.pi * Double(i) / period
                let c = cos(Double(k) * phi), s = sin(Double(k) * phi)
                cc += c * c; ss += s * s
                cx += (uniform[i].x - a0x) * c
                sx += (uniform[i].x - a0x) * s
                cy += (uniform[i].y - a0y) * c
                sy += (uniform[i].y - a0y) * s
            }
            ax[k] = (cc > 1e-9 ? cx / cc : 0) * damp
            bx[k] = (ss > 1e-9 ? sx / ss : 0) * damp
            ay[k] = (cc > 1e-9 ? cy / cc : 0) * damp
            by[k] = (ss > 1e-9 ? sy / ss : 0) * damp
        }

        func eval(_ phi: Double) -> Vec2 {
            var x = a0x, y = a0y
            for k in 1...harmonics {
                let c = cos(Double(k) * phi), s = sin(Double(k) * phi)
                x += ax[k] * c + bx[k] * s
                y += ay[k] * c + by[k] * s
            }
            return Vec2(x: x, y: y)
        }
        func deriv(_ phi: Double) -> Vec2 {
            var dx = 0.0, dy = 0.0
            for k in 1...harmonics {
                let kf = Double(k)
                let c = cos(kf * phi), s = sin(kf * phi)
                dx += kf * (-ax[k] * s + bx[k] * c)
                dy += kf * (-ay[k] * s + by[k] * c)
            }
            return Vec2(x: dx, y: dy)
        }

        // Convert the smooth periodic cycle into 8 C1 cubic Bézier segments
        let segCount = 8
        let dPhi = 2.0 * Double.pi / Double(segCount)
        var cubics: [CubicBezierSegment2D] = []
        var arcTables: [CubicArcLookup] = []
        var totalArc = 0.0
        for s in 0..<segCount {
            let pA = Double(s) * dPhi
            let pB = Double(s + 1) * dPhi
            let p0 = eval(pA), p3 = eval(pB)
            let d0 = deriv(pA), d3 = deriv(pB)
            let c1 = p0 + d0 * (dPhi / 3.0)
            let c2 = p3 - d3 * (dPhi / 3.0)
            let seg = CubicBezierSegment2D(
                p0x: p0.x, p0y: p0.y, c1x: c1.x, c1y: c1.y,
                c2x: c2.x, c2y: c2.y, p3x: p3.x, p3y: p3.y,
                startArc: totalArc, endArc: totalArc
            )
            let table = CubicArcLookup(seg)
            let updated = CubicBezierSegment2D(
                p0x: p0.x, p0y: p0.y, c1x: c1.x, c1y: c1.y,
                c2x: c2.x, c2y: c2.y, p3x: p3.x, p3y: p3.y,
                startArc: totalArc, endArc: totalArc + table.length
            )
            totalArc += table.length
            cubics.append(updated)
            arcTables.append(table)
        }
        guard totalArc >= 0.40 else { return nil }

        let cycleMs = (rawSpanMs * period / Double(n - 1)) * timeScale
        let knotCount = 17
        var timingKnots: [PathTimingKnot] = []
        for i in 0..<knotCount {
            let t = Double(i) / Double(knotCount - 1)
            timingKnots.append(PathTimingKnot(t: t, tMs: t * cycleMs, s: t, dsdt: 1.0, isImpact: false))
        }
        let evaluator = PathEvaluator(segments: cubics, timing: timingKnots, durationMs: cycleMs, arcs: arcTables)
        let sampled = (0..<64).compactMap { evaluator.point(at: Double($0) / 63.0) }
        let kfs = (0..<25).compactMap { evaluator.point(at: Double($0) / 24.0) }

        func norm(_ pts: [PathKeyframe2D]) -> [PathKeyframe2D] {
            guard width != 1 else { return pts }
            return pts.map {
                PathKeyframe2D(t: $0.t, tMs: $0.tMs, x: $0.x / width, y: $0.y,
                                dx: $0.dx / width, dy: $0.dy, speed: $0.speed)
            }
        }

        return PathFit(
            arcLength: rawArcLength, fittedArcLength: totalArc,
            linearity: linearity, maxPerpDeviation: maxPerp, minorSpan: minorSpan, aspect2D: aspect2D,
            maxSpatialError: bestErr * bboxDiag,
            svgPath: svgPathData(for: cubics),
            cubicSegments: cubics.map { $0.scalingX(by: 1 / width) },
            timingKnots: timingKnots,
            impactTimesMs: [],
            keyframes: norm(kfs),
            sampledPoints: norm(sampled),
            rawPoints: rawPoints,
            padAspectRatio: aspect,
            isLoop: true,
            cycleDurationMs: cycleMs
        )
    }

    private static func fairPathRun(
        points: inout [Vec2], observations: [Vec2], times: [Double], from a: Int, to b: Int, width: Double
    ) {
        let sigma = 54.0
        let radius = sigma * 3
        var left = a
        var right = a
        for i in (a + 1)..<b {
            while times[i] - times[left] > radius { left += 1 }
            while right < b && times[right + 1] - times[i] <= radius { right += 1 }
            var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0, s4 = 0.0
            let zero = Vec2(x: 0, y: 0)
            var y0 = zero, y1 = zero, y2 = zero
            for j in left...right {
                let u = (times[j] - times[i]) / sigma
                let dt = times[min(b, j + 1)] - times[max(a, j - 1)]
                let w = exp(-0.5 * u * u) * dt
                let wu = w * u
                let wuu = wu * u
                s0 += w
                s1 += wu
                s2 += wuu
                s3 += wuu * u
                s4 += wuu * u * u
                let delta = observations[j] - observations[i]
                y0 = y0 + delta * w
                y1 = y1 + delta * wu
                y2 = y2 + delta * wuu
            }
            let c0 = s2 * s4 - s3 * s3
            let c1 = s2 * s3 - s1 * s4
            let c2 = s1 * s3 - s2 * s2
            let det = s0 * c0 + s1 * c1 + s2 * c2
            guard det > 1e-9 else { continue }
            let delta = (y0 * c0 + y1 * c1 + y2 * c2) * (1 / det)
            let p = observations[i] + delta * min(1, 0.012 / max(1e-12, delta.length))
            points[i] = Vec2(x: min(width, max(0, p.x)), y: min(1, max(0, p.y)))
        }
    }

    private static func pathTimingKnots(
        times: [Double], progress: [Double], impacts: [Bool], stops: Set<Double>, durationMs: Double
    ) -> [PathTimingKnot] {
        let n = times.count
        let steps = (0..<(n - 1)).map { times[$0 + 1] - times[$0] }
        let slopes = steps.indices.map { (progress[$0 + 1] - progress[$0]) / steps[$0] }
        var derivatives = [Double](repeating: 0, count: n)
        derivatives[0] = slopes[0]
        derivatives[n - 1] = slopes[n - 2]
        for i in 1..<(n - 1) {
            let left = slopes[i - 1], right = slopes[i]
            if left > 0, right > 0 {
                let w1 = 2 * steps[i] + steps[i - 1]
                let w2 = steps[i] + 2 * steps[i - 1]
                derivatives[i] = (w1 + w2) / (w1 / left + w2 / right)
            }
        }
        return times.indices.map { i in
            // A corner bordering a stationary interval changes direction
            // at rest. The geometry remains sharp without a ballistic impact.
            let besideHold = (i > 0 && slopes[i - 1] == 0) || (i < slopes.count && slopes[i] == 0)
            let stopped = stops.contains(times[i]) || besideHold
            return PathTimingKnot(t: times[i], tMs: times[i] * durationMs, s: progress[i],
                                  dsdt: stopped ? 0 : derivatives[i], isImpact: !stopped && impacts[i])
        }
    }

    /// Compare the interpolated position at each timestamp, so a straight line can retain a pause.
    static func rdpTimePosition2D(points: [PathKeyframe2D], start: Int, end: Int, epsilon: Double) -> [Int] {
        reduceTimedSamples(start: start, end: end) { a, i, b in
            let f = (points[i].t - points[a].t) / max(1e-7, points[b].t - points[a].t)
            let x = points[a].x + (points[b].x - points[a].x) * f
            let y = points[a].y + (points[b].y - points[a].y) * f
            return hypot(points[i].x - x, points[i].y - y) / epsilon
        }
    }

    /// Split where playback would exceed one unit of the supplied error budget.
    private static func reduceTimedSamples(
        start: Int, end: Int, error: (Int, Int, Int) -> Double
    ) -> [Int] {
        var indices = [start]
        func appendSegment(_ a: Int, _ b: Int) {
            var worst = 1.0
            var split = a
            for i in (a + 1)..<b {
                let value = error(a, i, b)
                if value > worst {
                    split = i
                    worst = value
                }
            }
            if split == a {
                indices.append(b)
            } else {
                appendSegment(a, split)
                appendSegment(split, b)
            }
        }
        if end > start { appendSegment(start, end) }
        return indices
    }

    /// Extract a transform on the shared contact clock, around the initial midpoint.
    public static func fitTransform2Finger(
        trackA: [TouchSample], trackB: [TouchSample], timeScale: Double = 1.0, padAspectRatio: Double = 1
    ) -> TransformFit? {
        guard (0.25...4).contains(padAspectRatio) else { return nil }
        guard let aStart = trackA.first?.tMs, let aEnd = trackA.last?.tMs,
              let bStart = trackB.first?.tMs, let bEnd = trackB.last?.tMs else { return nil }

        let start = max(aStart, bStart)
        let end = min(aEnd, bEnd)
        let duration = end - start
        guard duration > 25 else { return nil }

        // Resolve the angle on the observed clock before resampling for playback.
        let times = Set((trackA + trackB).map(\.tMs).filter { $0 >= start && $0 <= end }).sorted()
        let pairs = times.map { time in
            let pa = MultiGesture.filteredPosition(in: trackA, at: time, start: start, end: end)
            let pb = MultiGesture.filteredPosition(in: trackB, at: time, start: start, end: end)
            let a = Vec2(x: pa.x, y: pa.y)
            let b = Vec2(x: pb.x, y: pb.y)
            return (midpoint: (a + b) * 0.5, separation: Vec2(x: (b.x - a.x) * padAspectRatio, y: b.y - a.y))
        }
        let origin = pairs[0].midpoint
        let baseline = pairs[0].separation.length
        let observedScales = pairs.map { pair in
            // Preserve Momo's screen-scale mapping and start every gesture at exactly 1x.
            max(0.35, 1 + 0.95 * log((pair.separation.length + 0.10) / (baseline + 0.10)))
        }
        let observedAngles = rotationAngles(pairs.map(\.separation), at: times)
        let normTimes = times.map { ($0 - start) / duration }
        let count = min(240, max(48, Int(ceil(duration / (1000.0 / 60))) + 1))
        let scale = SignalProcessor.resample1D(timesNorm: normTimes, values: observedScales, count: count)
        let rotation = SignalProcessor.resample1D(timesNorm: normTimes, values: observedAngles, count: count)
        let midpoints = pairs.map { $0.midpoint - origin }
        let suppressWobble = midpoints.allSatisfy { hypot($0.x * padAspectRatio, $0.y) < 0.025 }
        let x = SignalProcessor.resample1D(timesNorm: normTimes, values: midpoints.map(\.x), count: count)
        let y = SignalProcessor.resample1D(timesNorm: normTimes, values: midpoints.map(\.y), count: count)

        let sampled = scale.indices.map { i in
            let t = scale[i].t
            return TransformKeyframe(
                t: t, tMs: t * duration * timeScale,
                x: suppressWobble ? 0 : x[i].value, y: suppressWobble ? 0 : y[i].value,
                scale: scale[i].value, rotationDeg: rotation[i].value
            )
        }
        // Keep the same instants for all channels. Bound position to 0.2% of the pad,
        // relative scale to 0.5% and unwrapped rotation to half a degree.
        let indices = reduceTimedSamples(start: 0, end: sampled.count - 1) { a, i, b in
            let f = Double(i - a) / Double(b - a)
            func residual(_ channel: KeyPath<TransformKeyframe, Double>) -> Double {
                let start = sampled[a][keyPath: channel]
                let end = sampled[b][keyPath: channel]
                return abs(sampled[i][keyPath: channel] - (start + (end - start) * f))
            }
            return max(hypot(residual(\.x) * padAspectRatio, residual(\.y)) / 0.002,
                       residual(\.scale) / (0.005 * sampled[i].scale),
                       residual(\.rotationDeg) / 0.5)
        }
        let keyframes = indices.map { sampled[$0] }
        let last = sampled[sampled.count - 1]
        return TransformFit(
            anchorX: origin.x, anchorY: origin.y,
            startScale: 1, endScale: last.scale,
            minScale: sampled.map(\.scale).min() ?? 1, maxScale: sampled.map(\.scale).max() ?? 1,
            totalRotationDeg: last.rotationDeg, translationX: last.x, translationY: last.y,
            scaleCurve: transformBezier(scale, change: last.scale - 1, minimumChange: 0.06),
            rotationCurve: transformBezier(rotation, change: last.rotationDeg, minimumChange: 6),
            keyframes: keyframes, sampled: sampled
        )
    }

    private static func rotationAngles(_ separation: [Vec2], at times: [Double]) -> [Double] {
        var known: [(time: Double, degrees: Double)] = []
        var previous: (index: Int, angle: Double)?
        var rotation = 0.0

        for i in separation.indices where separation[i].length >= 0.02 {
            let angle = atan2(separation[i].y, separation[i].x)
            if let previous {
                var delta = (angle - previous.angle).remainder(dividingBy: 2 * .pi)
                if i > previous.index + 1 {
                    // The angle is undefined at contact collapse. Rejoining on the other
                    // side of the same axis should not insert a half turn.
                    delta = delta.remainder(dividingBy: .pi)
                }
                rotation += delta * 180 / .pi
            }
            previous = (i, angle)
            known.append((times[i], rotation))
        }

        guard !known.isEmpty else { return Array(repeating: 0, count: times.count) }
        var cursor = 0
        return times.map { time in
            while cursor + 1 < known.count && known[cursor + 1].time <= time { cursor += 1 }
            let a = known[cursor]
            guard time > a.time, cursor + 1 < known.count else { return a.degrees }
            let b = known[cursor + 1]
            return a.degrees + (b.degrees - a.degrees) * (time - a.time) / (b.time - a.time)
        }
    }

    private static func transformBezier(
        _ curve: [CurvePoint], change: Double, minimumChange: Double
    ) -> BezierFit? {
        guard abs(change) > minimumChange, let first = curve.first else { return nil }
        let normalized = curve.map { CurvePoint(t: $0.t, value: ($0.value - first.value) / change, velocity: $0.velocity / change) }
        return fitBezier(to: normalized)
    }

    private static func interpolateSample(_ samples: [TouchSample], atMs: Double) -> (x: Double, y: Double) {
        if atMs <= samples.first!.tMs { return (samples.first!.x, samples.first!.y) }
        if atMs >= samples.last!.tMs { return (samples.last!.x, samples.last!.y) }
        for i in 0..<(samples.count - 1) {
            let a = samples[i]
            let b = samples[i + 1]
            if atMs >= a.tMs && atMs <= b.tMs {
                let span = max(1e-6, b.tMs - a.tMs)
                let f = (atMs - a.tMs) / span
                return (a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f)
            }
        }
        return (samples.last!.x, samples.last!.y)
    }
}

public enum MotionAnalyzer {
    // Playback and exported keyframe clocks must fit millisecond timestamps.
    static let maximumTimeScale = Double(Int32.max)

    public static func generateShortTakeId() -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        let suffix = (0..<6).map { _ in chars[Int.random(in: 0..<chars.count)] }
        return "mo_" + String(suffix)
    }

    /// Analyze a recorded multi-frame trackpad capture into accurate timing, curves, springs, bounce, path, transforms, and multi-object tracks.
    public static func analyze(
        frames: [TrackpadFrame],
        preferredContext: StageContext? = nil,
        timeScale: Double = 1.0,
        id: String = MotionAnalyzer.generateShortTakeId()
    ) -> MotionAnalysis? {
        let allTimestamps = frames.map(\.tMs)
        guard timeScale > 0, timeScale <= maximumTimeScale,
              allTimestamps.allSatisfy(\.isFinite),
              let globalStartMs = allTimestamps.min(), let globalEndMs = allTimestamps.max() else { return nil }
        // Imported frames may arrive out of order or contain independently
        // timestamped touches. Bound both clocks before integer export.
        var earliest = globalStartMs, latest = globalEndMs
        var aspect: Double?
        for frame in frames {
            if let value = frame.padAspectRatio {
                guard (0.25...4).contains(value), aspect == nil || aspect == value else { return nil }
                aspect = value
            }
            for sample in frame.touches {
                // Imported coordinates may extend beyond the pad, but must
                // still fit the native sensor's floating-point range.
                guard sample.tMs.isFinite, Float(sample.x).isFinite, Float(sample.y).isFinite else { return nil }
                earliest = min(earliest, sample.tMs)
                latest = max(latest, sample.tMs)
            }
        }
        guard (latest - earliest) * max(1, timeScale) <= Double(Int32.max) else { return nil }
        let rawTracks = SignalProcessor.extractTracks(from: frames)
        guard !rawTracks.isEmpty else { return nil }

        let measuredHz = SignalProcessor.sampleRateHz(from: allTimestamps)

        if let multi = MultiGesture.fit(rawTracks, timeScale: timeScale, padAspectRatio: aspect ?? 1) {
            return analyzeMulti(
                multi, captureStart: globalStartMs, captureEnd: globalEndMs,
                sampleRate: measuredHz, frameCount: frames.count, timeScale: timeScale,
                preferredContext: preferredContext, id: id, padAspectRatio: aspect
            )
        }

        // Discard transient contacts in the single-finger fallback when a sustained track exists.
        let sustainedTracks = rawTracks.filter {
            $0.samples.count >= 4 && $0.samples.last!.tMs - $0.samples[0].tMs >= 25
        }
        // A separate resting contact must not extend a swipe or create
        // apparent movement between two stationary taps.
        let usableTracks = (sustainedTracks.isEmpty ? rawTracks : sustainedTracks).filter { track in
            let origin = track.samples[0]
            return track.samples.contains { hypot($0.x - origin.x, $0.y - origin.y) >= 0.01 }
        }
        guard !usableTracks.isEmpty else { return nil }
        let trackedIDs = Set(usableTracks.map(\.fingerId))
        let maxSimulFingers = frames.map { frame in frame.touches.filter { trackedIDs.contains($0.id) }.count }.max() ?? 1

        // Use the same continuity rule as the multi-contact classifier.
        var effectiveRawTracks = usableTracks.sorted { ($0.samples.first?.tMs ?? 0) < ($1.samples.first?.tMs ?? 0) }
        if maxSimulFingers == 1 && effectiveRawTracks.count >= 2 {
            var stitched: [ExtractedTrack] = [effectiveRawTracks[0]]
            for nextTr in effectiveRawTracks.dropFirst() {
                if let prevLast = stitched.last?.samples.last,
                   let nextFirst = nextTr.samples.first {
                    if SignalProcessor.canStitch(stitched[stitched.count - 1].samples, nextTr.samples) {
                        var merged = stitched[stitched.count - 1].samples
                        // Insert crisp wall-contact midpoint if near an edge
                        let midT = 0.5 * (prevLast.tMs + nextFirst.tMs)
                        var mx = 0.5 * (prevLast.x + nextFirst.x)
                        var my = 0.5 * (prevLast.y + nextFirst.y)
                        if min(prevLast.x, nextFirst.x) <= 0.02 { mx = 0.0 }
                        else if max(prevLast.x, nextFirst.x) >= 0.98 { mx = 1.0 }
                        if min(prevLast.y, nextFirst.y) <= 0.02 { my = 0.0 }
                        else if max(prevLast.y, nextFirst.y) >= 0.98 { my = 1.0 }
                        merged.append(TouchSample(
                            id: prevLast.id,
                            tMs: midT,
                            x: mx,
                            y: my,
                            vx: 0,
                            vy: 0,
                            size: prevLast.size,
                            state: prevLast.state
                        ))
                        merged.append(contentsOf: nextTr.samples)
                        stitched[stitched.count - 1] = ExtractedTrack(fingerId: stitched.last!.fingerId, samples: merged)
                        continue
                    }
                }
                stitched.append(nextTr)
            }
            effectiveRawTracks = stitched
        }

        let rawDurationMs = max(16.0, globalEndMs - globalStartMs)

        // Select the actual run, never a lookup by its reusable hardware ID.
        let primary = effectiveRawTracks.max { a, b in
            trackTravel(a.samples) < trackTravel(b.samples)
        } ?? effectiveRawTracks[0]
        let rawPrimaryTrack = primary.samples
        let trimmedResult = SignalProcessor.trimActiveMotion(rawPrimaryTrack)
        // Smoothing across a stationary contact flattens the tangent of a
        // moving launch or exit, so smooth only the retained interval.
        let activeSamples = SignalProcessor.smoothTrack(trimmedResult.trimmed)
        // A stationary touch with sensor noise has no travel to normalize.
        guard activeSamples.count >= 2, let origin = activeSamples.first,
              activeSamples.contains(where: { hypot($0.x - origin.x, $0.y - origin.y) >= 0.01 })
        else { return nil }

        let activeStartMs = activeSamples.first!.tMs
        let activeEndMs = activeSamples.last!.tMs
        let activeDurationMs = max(30.0, activeEndMs - activeStartMs)
        let scaledDurationMs = activeDurationMs * timeScale

        // Smoothing rounds short reversals. Measure impact width and height on the
        // contact-cleaned samples and let the gravity fit reject spurious turns.
        let rawActiveSamples = CurveFitters.metricSamples(trimmedResult.trimmed, width: aspect ?? 1)
        let metricSamples = CurveFitters.metricSamples(activeSamples, width: aspect ?? 1)
        let drawn = maxSimulFingers == 1 && isDrawnBounce(rawActiveSamples)
            ? drawnBounceCurve(rawActiveSamples) : nil
        let gravity = drawn.map { CurveFitters.fitBounceAndKeyframes(to: $0, durationMs: scaledDurationMs) }
        let drawnSpring = (drawn == nil && maxSimulFingers == 1 && isDrawnSpringWave(rawActiveSamples))
            ? drawnSpringCurve(rawActiveSamples) : nil
        let rawCurve: [CurvePoint]
        let primaryAxis: String
        let overshootPct: Double
        let undershootPct: Double
        let bounceFit: BounceFit
        let isGraphBounce: Bool
        let isGraphSpring: Bool
        if let drawn, let gravity, hasCredibleImpacts(gravity, curve: drawn) {
            isGraphBounce = true
            isGraphSpring = false
            rawCurve = drawn
            bounceFit = gravity
            primaryAxis = "y"
            overshootPct = 0
            undershootPct = 0
        } else if let drawnSpring {
            isGraphBounce = false
            isGraphSpring = true
            rawCurve = drawnSpring
            bounceFit = CurveFitters.fitBounceAndKeyframes(to: drawnSpring, durationMs: scaledDurationMs)
            primaryAxis = "y"
            overshootPct = max(0, ((drawnSpring.map(\.value).max() ?? 1.0) - 1.0) * 100.0)
            undershootPct = max(0, -(drawnSpring.map(\.value).min() ?? 0.0) * 100.0)
        } else {
            isGraphBounce = false
            isGraphSpring = false
            // A second pass of low-pass filtering can erase an entire short rebound,
            // or attenuate the first peak of a spring. Fit these to measured extrema.
            let measured = projectTo1DCurve(rawActiveSamples)
            if let glide = SignalProcessor.steadyGlide(rawActiveSamples) {
                // A single noisy endpoint can cross the overshoot cutoff.
                // Use the trend to estimate only the two endpoints, retaining
                // the measured interior for fitting and scoring.
                var measuredGlide = metricSamples
                for i in [0, measuredGlide.count - 1] {
                    let p = metricSamples[i]
                    let t = p.tMs - activeStartMs
                    measuredGlide[i] = TouchSample(id: p.id, tMs: p.tMs, x: glide.x + glide.vx * t, y: glide.y + glide.vy * t)
                }
                (rawCurve, primaryAxis, overshootPct, undershootPct) = projectTo1DCurve(measuredGlide)
            } else {
                let useMeasured = measured.overshootPct >= 4.5 || isFloorBounceCurve(measured.curve)
                    || CurveFitters.hasFastSegment(measured.curve)
                (rawCurve, primaryAxis, overshootPct, undershootPct) = useMeasured ? measured : projectTo1DCurve(metricSamples)
            }
            bounceFit = CurveFitters.fitBounceAndKeyframes(to: rawCurve, durationMs: scaledDurationMs)
        }

        // Run all 1D analytical fitters
        let bezierFit = CurveFitters.fitBezier(to: rawCurve)
        let springFit = CurveFitters.fitSpring(to: rawCurve, durationMs: scaledDurationMs)
        let pathFit = CurveFitters.fitPath2D(
            samples: activeSamples,
            rawSamples: trimmedResult.trimmed,
            timeScale: timeScale, padAspectRatio: aspect
        )

        // Use the denoised trajectory for intent. Independent adaptive filters
        // on X and Y can attenuate the same bow differently after rotation.
        let needsBothAxes = isTwoDimensional(pathFit)
        let (detectedKind, recommendedModel, autoContext) = classifySingleFinger(
            samples: metricSamples,
            needsBothAxes: needsBothAxes,
            curve: rawCurve,
            path: pathFit,
            capturedMs: activeDurationMs,
            isDrawnBounce: isGraphBounce,
            isDrawnSpring: isGraphSpring,
            overshootPct: overshootPct,
            durationMs: scaledDurationMs,
            primaryAxis: primaryAxis,
            bezier: bezierFit,
            spring: springFit,
            bounce: bounceFit
        )

        // A loop has no meaningful 1D target. Its speed and settle time come from
        // arc progress. Keep the original projection available for alternate fits.
        let spatial = detectedKind == .path && needsBothAxes
        let metricCurve = spatial ? pathFit.timingKnots.map {
            CurvePoint(t: $0.t, value: $0.s, velocity: $0.dsdt)
        } : rawCurve
        // Compute velocity & settle metrics
        var peakVel = 0.0
        var peakVelAt = 0.0
        for pt in metricCurve {
            if abs(pt.velocity) > peakVel {
                peakVel = abs(pt.velocity)
                peakVelAt = pt.t
            }
        }
        let frontLoaded = peakVelAt < 0.42

        // Settle time: last moment more than 2.5% away from where the motion ends (a returning gesture ends near 0)
        let settleValue = metricCurve.last?.value ?? 1.0
        var settleT = 1.0
        for pt in metricCurve.reversed() {
            if abs(pt.value - settleValue) > 0.025 {
                settleT = pt.t
                break
            }
        }
        let settleTimeMs = settleT * scaledDurationMs

        let summary = buildSummary(
            kind: detectedKind,
            durationMs: scaledDurationMs,
            frontLoaded: frontLoaded,
            overshootPct: overshootPct,
            bounceCount: bounceFit.bounceCount,
            bezier: bezierFit,
            spring: springFit,
            transform: nil,
            multi: nil,
            isTwoDimensional: spatial
        )

        let timing = TimingSummary(
            durationMs: activeDurationMs,
            rawDurationMs: rawDurationMs,
            scaledDurationMs: scaledDurationMs,
            timeScale: timeScale,
            sampleRateHz: measuredHz,
            frameCount: frames.count,
            trimmedLeadMs: max(0, activeStartMs - globalStartMs),
            trimmedTailMs: max(0, globalEndMs - activeEndMs), padAspectRatio: aspect
        )

        let metrics = MotionMetrics(
            peakVelocity: peakVel,
            peakVelocityAt: peakVelAt,
            frontLoaded: frontLoaded,
            overshootPercent: spatial ? 0 : overshootPct,
            undershootPercent: spatial ? 0 : undershootPct,
            reversalCount: spatial ? pathFit.impactTimesMs.count : bounceFit.bounceCount,
            settleTimeMs: settleTimeMs,
            primaryAxis: spatial ? "xy" : primaryAxis,
            summary: summary
        )

        let fits = MotionFits(
            bezier: bezierFit,
            spring: springFit,
            bounce: bounceFit,
            keyframes: bounceFit.keyframes,
            path: pathFit,
            transform: nil,
            multi: nil
        )

        let chosenContext = preferredContext ?? autoContext
        let iso = MomoPaths.iso8601String()
        let snippets = CodeGenerator.generate(
            kind: detectedKind,
            model: recommendedModel,
            timing: timing,
            fits: fits
        )

        return MotionAnalysis(
            id: id,
            createdAt: iso,
            detectedKind: detectedKind,
            recommendedModel: recommendedModel,
            selectedModel: recommendedModel,
            context: chosenContext,
            timing: timing,
            metrics: metrics,
            rawCurve: rawCurve,
            fits: fits,
            snippets: snippets
        )
    }

    private static func analyzeMulti(
        _ gesture: MultiGesture.Fit, captureStart: Double, captureEnd: Double,
        sampleRate: Double, frameCount: Int, timeScale: Double, preferredContext: StageContext?, id: String,
        padAspectRatio: Double?
    ) -> MotionAnalysis {
        let duration = gesture.end - gesture.start
        let scaledDuration = duration * timeScale
        let curve = gesture.progress
        let bezier = CurveFitters.fitBezier(to: curve)
        let bounce = CurveFitters.fitBounceAndKeyframes(to: curve, durationMs: scaledDuration)
        let spring = CurveFitters.fitSpring(to: curve, durationMs: scaledDuration)
        let peak = curve.max { $0.velocity < $1.velocity }
        let settled = curve.last { $0.value < 0.975 }?.t ?? 0
        let kind = gesture.kind
        let summary = buildSummary(
            kind: kind, durationMs: scaledDuration, frontLoaded: (peak?.t ?? 0) < 0.42,
            overshootPct: 0, bounceCount: 0, bezier: bezier, spring: spring,
            transform: gesture.transform, multi: gesture.objects
        )
        let timing = TimingSummary(
            durationMs: duration, rawDurationMs: captureEnd - captureStart, scaledDurationMs: scaledDuration,
            timeScale: timeScale, sampleRateHz: sampleRate, frameCount: frameCount,
            trimmedLeadMs: gesture.start - captureStart, trimmedTailMs: captureEnd - gesture.end,
            padAspectRatio: padAspectRatio
        )
        let metrics = MotionMetrics(
            peakVelocity: peak?.velocity ?? 0, peakVelocityAt: peak?.t ?? 0,
            frontLoaded: (peak?.t ?? 0) < 0.42, overshootPercent: 0, undershootPercent: 0,
            reversalCount: 0, settleTimeMs: settled * scaledDuration,
            primaryAxis: kind == .multi ? "tracks" : kind.rawValue, summary: summary
        )
        let fits = MotionFits(
            bezier: bezier, spring: spring, bounce: bounce, keyframes: bounce.keyframes,
            path: nil, transform: gesture.transform, multi: gesture.objects
        )
        let context: StageContext = kind == .multi ? .list : kind == .scale ? .modal : .canvas
        return MotionAnalysis(
            id: id, createdAt: MomoPaths.iso8601String(),
            detectedKind: kind, recommendedModel: .keyframes, selectedModel: .keyframes,
            context: preferredContext ?? context, timing: timing, metrics: metrics, rawCurve: curve, fits: fits,
            snippets: CodeGenerator.generate(kind: kind, model: .keyframes, timing: timing, fits: fits)
        )
    }

    private static func trackTravel(_ samples: [TouchSample]) -> Double {
        guard samples.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<samples.count {
            total += hypot(samples[i].x - samples[i - 1].x, samples[i].y - samples[i - 1].y)
        }
        return total
    }

    // MARK: - Single-Finger Classification

    /// Pick the simplest model that reproduces a one-finger stroke.
    ///
    /// Easing, Spring and Bounce are claims about how the motion works, so each one has to fit the recorded curve.
    /// Anything else keeps its recorded positions and timing as path keyframes.
    private static func classifySingleFinger(
        samples: [TouchSample],
        needsBothAxes: Bool,
        curve: [CurvePoint],
        path: PathFit,
        capturedMs: Double,
        isDrawnBounce: Bool,
        isDrawnSpring: Bool,
        overshootPct: Double,
        durationMs: Double,
        primaryAxis: String,
        bezier: BezierFit,
        spring: SpringFit,
        bounce: BounceFit
    ) -> (kind: MotionKind, model: FitModel, context: StageContext) {
        if isDrawnBounce {
            return (.bounce, .bounce, .card)
        }
        if isDrawnSpring && spring.rSquared >= 0.42 {
            return (.spring, .spring, .sheet)
        }
        // The path fitter marks stationary spans on contact-cleaned positions.
        // Their duration is a property of the recording, independent of replay speed.
        let held = zip(path.timingKnots, path.timingKnots.dropFirst()).contains { a, b in
            guard a.s > 0.04, a.s < 0.96, abs(a.s - b.s) < 1e-9,
                  (b.t - a.t) * capturedMs >= 60 else { return false }
            // The apex of a slow spring or a parabolic flight can stay
            // inside the stationary radius for several frames. A genuine
            // hold would disagree with the modeled motion over that span.
            let springApex = overshootPct >= 4.5
            guard springApex || (bounce.isFloorBounce && bounce.rmse <= 0.025) else { return true }
            let modeled = (0...8).map { i -> Double in
                let t = a.t + (b.t - a.t) * Double(i) / 8
                return springApex ? spring.value(atMs: durationMs * t)
                    : CurveMath.evalKeyframes1D(t: t, keyframes: bounce.keyframes)
            }
            if !springApex, (modeled.max() ?? 1) > 0.98 { return true }
            // The hold detector works in pad coordinates. Keep the
            // permissible apex motion in that same space on a small swipe.
            guard let first = samples.first, let last = samples.last else { return true }
            let travel = hypot(last.x - first.x, last.y - first.y)
            let tolerance = max(0.012, min(0.04, 0.004 / max(0.01, travel)))
            return (modeled.max() ?? 1) - (modeled.min() ?? 0) > tolerance
        }
        if held || needsBothAxes {
            return (.path, .keyframes, .path)
        }

        // The spring and easing models both end at 1. A stroke that returns toward its start does not.
        let endsAtTarget = abs((curve.last?.value ?? 1.0) - 1.0) <= 0.10
        if endsAtTarget {
            if overshootPct >= 4.5 {
                if isCredibleSpring(spring, curve: curve, overshootPct: overshootPct, durationMs: durationMs) {
                    return (.spring, .spring, .sheet)
                }
            } else if isFloorBounceCurve(curve), hasCredibleImpacts(bounce, curve: curve) {
                return (.bounce, .bounce, .card)
            } else if bezier.rSquared >= 0.90, !hasInternalHold(curve, durationMs: capturedMs) {
                let values = curve.map(\.value)
                let range = (values.max() ?? 1) - (values.min() ?? 0)
                let anticipation = bezier.family == "Anticipation" && bezier.rmse <= 0.025 * range
                    && ScalarPhysics.turningPoints(values).count == 1
                let maxBacktrack = bezier.rSquared >= 0.94 ? 0.052 : 0.045
                if bezier.rmse <= 0.05 * range, anticipation || largestBacktrack(curve) < maxBacktrack {
                    return (.easing, .bezier, primaryAxis == "y" ? .sheet : .card)
                }
            }
        }
        return (.path, .keyframes, .path)
    }

    /// True when the stroke needs two dimensions, whatever its angle on the pad.
    /// A straight diagonal, or a straight stroke that doubles back on itself, stays one-dimensional.
    private static func isTwoDimensional(_ path: PathFit) -> Bool {
        let width = path.padAspectRatio ?? 1
        let samples = path.sampledPoints.map { (x: $0.x * width, y: $0.y) }
        let n = Double(samples.count)
        guard samples.count >= 3 else { return false }
        let meanX = samples.reduce(0.0) { $0 + $1.x } / n
        let meanY = samples.reduce(0.0) { $0 + $1.y } / n
        var cxx = 0.0, cyy = 0.0, cxy = 0.0
        for s in samples {
            cxx += (s.x - meanX) * (s.x - meanX)
            cyy += (s.y - meanY) * (s.y - meanY)
            cxy += (s.x - meanX) * (s.y - meanY)
        }
        let theta = 0.5 * atan2(2.0 * cxy, cxx - cyy)
        let along = samples.map { ($0.x - meanX) * cos(theta) + ($0.y - meanY) * sin(theta) }
        let across = samples.map { ($0.y - meanY) * cos(theta) - ($0.x - meanX) * sin(theta) }

        let major = (along.max() ?? 0) - (along.min() ?? 0)
        let minor = (across.max() ?? 0) - (across.min() ?? 0)
        let arcLength = path.fittedArcLength
        guard arcLength >= 0.14, major > 1e-5 else { return false }

        var alongTravel = 0.0
        for i in 1..<along.count { alongTravel += abs(along[i] - along[i - 1]) }
        let aspect = minor / major

        let isBroadCurve = minor >= 0.065 && aspect >= 0.16
        let isShortArc = minor >= 0.04 && aspect >= 0.24
        // A zigzag travels much farther than its progress along the main axis. A retraced line does not.
        let isWave = minor >= 0.04 && arcLength >= alongTravel * 1.25
        return isBroadCurve || isShortArc || isWave
    }

    /// The fitted spring has to stay within 5% of the curve's range for subtle overshoots,
    /// or within 18% (R2 >= 0.70) for unmistakable multi-turn human springs (>=15% overshoot).
    private static func isCredibleSpring(_ spring: SpringFit, curve: [CurvePoint], overshootPct: Double, durationMs: Double) -> Bool {
        let values = curve.map(\.value)
        let range = (values.max() ?? 1.0) - (values.min() ?? 0.0)
        guard range > 1e-6 else { return false }
        let actualTurns = ScalarPhysics.turningPoints(values).count
        let humanSpring = overshootPct >= 15.0 && actualTurns >= 2 && spring.rSquared >= 0.70 && spring.rmse <= range * 0.18
        guard spring.rmse <= range * 0.05 || humanSpring else { return false }
        let durationSec = max(0.016, durationMs / 1000.0) // same floor fitSpring uses
        let fitted = curve.map {
            CurveMath.evalSpring(
                tSec: $0.t * durationSec,
                mass: spring.mass,
                stiffness: spring.stiffness,
                damping: spring.damping,
                initialVelocity: spring.initialVelocity
            )
        }
        // A low average error can still hide the loss of a full oscillation.
        // A small amplitude error at the 4.5% threshold must not demote an
        // otherwise accurate spring when the fitted reversal is still present.
        let prominence = ScalarPhysics.reversalProminence - min(0.012, spring.rmse * 2)
        let fittedTurns = ScalarPhysics.turningPoints(fitted, prominence: prominence).count
        if humanSpring {
            guard fittedTurns >= 1 else { return false }
        } else {
            guard fittedTurns >= actualTurns else { return false }
        }
        let fittedPeak = fitted.max() ?? 1.0
        let ratio = max(0.0, fittedPeak - 1.0) * 100.0 / max(overshootPct, 1e-6)
        return humanSpring ? (ratio >= 0.40 && ratio <= 1.85) : (ratio >= 0.5 && ratio <= 1.6)
    }

    /// The gravity fit has to find a floor and explain at least half of the recorded height.
    /// Calling a drawn stroke a bounce discards its 2D path, so the fit must be good enough to replace it.
    static func hasCredibleImpacts(_ bounce: BounceFit, curve: [CurvePoint]) -> Bool {
        let values = curve.map(\.value)
        let range = (values.max() ?? 1) - (values.min() ?? 0)
        return bounce.isFloorBounce && bounce.bounceCount >= 2 && bounce.rSquared >= 0.5
            && bounce.rmse <= 0.12 * range
    }

    /// Straight-line floor bounce: every rebound returns to the same floor and rises less than the one before.
    /// Ringing fails because it swings past the target. A back-and-forth wave fails because it does not lose height.
    private static func isFloorBounceCurve(_ curve: [CurvePoint]) -> Bool {
        let values = curve.map(\.value)
        let turns = turningPoints(values, prominence: 0.045)
        guard turns.count >= 4, (values.max() ?? 0) <= 1.08 else { return false }

        var previousHeight = 1.0 - values[turns[0]]
        var isFloor = values[turns[1]] > values[turns[0]]
        for idx in turns.dropFirst() {
            if isFloor {
                guard abs(values[idx] - 1.0) <= 0.15 else { return false }
            } else {
                let height = 1.0 - values[idx]
                guard height <= previousHeight * 0.95 else { return false }
                previousHeight = height
            }
            isFloor.toggle()
        }
        return true
    }

    /// Bouncing ball drawn across the pad: X advances while Y falls to a level floor and rebounds lower each time.
    ///
    /// The floor contacts must be sharper than the crests. A ball reverses at the floor and drifts over the top,
    /// so an evenly rounded wave is a drawn path, not a bounce.
    static func isDrawnBounce(_ samples: [TouchSample]) -> Bool {
        guard samples.count >= 12 else { return false }
        let xs = samples.map(\.x)
        let ys = samples.map(\.y) // larger y is lower on the pad
        let netX = xs[xs.count - 1] - xs[0]
        let ySpan = (ys.max() ?? 0) - (ys.min() ?? 0)
        guard abs(netX) >= 0.35, ySpan >= 0.18 else { return false }

        var forwardX = 0.0
        var totalX = 0.0
        for i in 1..<xs.count {
            let step = netX > 0 ? xs[i] - xs[i - 1] : xs[i - 1] - xs[i]
            totalX += abs(step)
            forwardX += max(0, step)
        }
        guard forwardX >= totalX * 0.84 else { return false }

        let turns = turningPoints(ys, prominence: max(0.04, ySpan * 0.12))
        guard turns.count >= 5 else { return false }

        // Split the turning points into floor contacts and crests. A stroke may start with a launch or with a drop.
        var floors: [Int] = []
        var crests: [Int] = []
        for k in turns.indices {
            let neighbor = k == 0 ? turns[1] : turns[k - 1]
            if ys[turns[k]] > ys[neighbor] { floors.append(k) } else { crests.append(k) }
        }
        if floors.first == 0 { floors.removeFirst() } // launch point, not an impact
        guard floors.count >= 2, crests.count >= 2 else { return false }

        let floorLevels = floors.map { ys[turns[$0]] }
        let floorLow = floorLevels.max() ?? 0
        guard floorLow - (floorLevels.min() ?? 0) <= ySpan * 0.25 else { return false }

        let floorLevel = floorLevels.reduce(0, +) / Double(floorLevels.count)
        let heights = crests.filter { $0 < floors[floors.count - 1] }.map { floorLevel - ys[turns[$0]] }
        guard heights.count >= 2, heights[heights.count - 1] <= heights[0] * 0.85 else { return false }
        for i in 1..<heights.count where heights[i] > heights[i - 1] * 1.15 { return false }

        // Width in X within a quarter of the local arch height of each interior turning point
        func turnWidth(_ k: Int) -> Double? {
            guard k > 0, k < turns.count - 1 else { return nil }
            let center = turns[k]
            let depth = 0.25 * min(abs(ys[center] - ys[turns[k - 1]]), abs(ys[center] - ys[turns[k + 1]]))
            func reach(_ direction: Int) -> Double {
                var i = center
                while i + direction >= 0, i + direction < ys.count {
                    let near = abs(ys[i] - ys[center])
                    let far = abs(ys[i + direction] - ys[center])
                    if far >= depth {
                        let u = far > near ? (depth - near) / (far - near) : 0
                        return abs(xs[i] + (xs[i + direction] - xs[i]) * u - xs[center])
                    }
                    i += direction
                }
                return abs(xs[i] - xs[center])
            }
            return reach(-1) + reach(1)
        }
        func median(_ values: [Double]) -> Double? {
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted()
            let mid = sorted.count / 2
            return sorted.count % 2 == 1 ? sorted[mid] : 0.5 * (sorted[mid - 1] + sorted[mid])
        }
        guard let crestWidth = median(crests.compactMap(turnWidth)),
              let floorWidth = median(floors.compactMap(turnWidth)) else { return false }
        return crestWidth >= floorWidth * 1.45
    }

    /// Height over time for a drawn bounce: 0 at the highest crest, 1 at the floor.
    private static func drawnBounceCurve(_ samples: [TouchSample]) -> [CurvePoint] {
        let ys = samples.map(\.y)
        let yMin = ys.min() ?? 0.0
        let ySpan = max(0.05, (ys.max() ?? 1.0) - yMin)
        let startMs = samples[0].tMs
        let spanMs = max(1.0, samples[samples.count - 1].tMs - startMs)
        return SignalProcessor.resample1D(
            timesNorm: samples.map { ($0.tMs - startMs) / spanMs },
            values: ys.map { ($0 - yMin) / ySpan },
            count: 64
        )
    }

    /// Left-to-right drawn spring wave: X advances monotonically while Y rises from a low start,
    /// overshoots above a settled target, dips below that target, and damps smoothly toward it.
    static func isDrawnSpringWave(_ samples: [TouchSample]) -> Bool {
        guard samples.count >= 16 else { return false }
        let xs = samples.map(\.x)
        let ys = samples.map(\.y) // larger y is lower on the pad
        let netX = xs[xs.count - 1] - xs[0]
        let ySpan = (ys.max() ?? 0) - (ys.min() ?? 0)
        guard netX >= 0.30, ySpan >= 0.14 else { return false }

        var forwardX = 0.0, totalX = 0.0
        for i in 1..<xs.count {
            let step = xs[i] - xs[i - 1]
            totalX += abs(step)
            forwardX += max(0, step)
        }
        guard forwardX >= totalX * 0.85 else { return false }

        let turns = turningPoints(ys, prominence: max(0.035, ySpan * 0.12))
        // Need at least start -> first overshoot crest -> opposite dip -> end (4+ turning points)
        guard turns.count >= 4 else { return false }

        let yStart = ys[0]
        let yEnd = ys[ys.count - 1]
        // First motion must climb upward (y decreases) to an overshoot crest above yEnd
        let firstTurnY = ys[turns[1]]
        let secondTurnY = ys[turns[2]]
        guard firstTurnY < yStart - ySpan * 0.25 else { return false }
        guard secondTurnY > firstTurnY + ySpan * 0.18 else { return false }

        let stepUp = yStart - yEnd
        // Case A: clear 0 -> 1 step transition where target settles above start and curve swings both sides of target
        let clearStep = stepUp >= max(0.10, ySpan * 0.24)
            && (yEnd - firstTurnY) >= stepUp * 0.18
            && (secondTurnY - yEnd) >= stepUp * 0.10
            && (secondTurnY - yEnd) <= (yEnd - firstTurnY) * 1.90
        // Case B: multi-ring damped spring wave (>= 3 interior extrema with decaying swings around settled yEnd)
        var multiRing = false
        if turns.count >= 5, stepUp >= 0.03,
           firstTurnY < yEnd - ySpan * 0.15, secondTurnY > yEnd + ySpan * 0.08 {
            let thirdTurnY = ys[turns[3]]
            let amp1 = abs(firstTurnY - yEnd)
            let amp2 = abs(secondTurnY - yEnd)
            let amp3 = abs(thirdTurnY - yEnd)
            multiRing = thirdTurnY < yEnd && amp3 < amp1 * 0.82 && amp2 < ySpan * 0.85
        }
        guard clearStep || multiRing else { return false }
        return true
    }

    /// Normalized 0 -> 1 spring response extracted from a left-to-right drawn spring wave.
    private static func drawnSpringCurve(_ samples: [TouchSample]) -> [CurvePoint] {
        let allY = samples.map(\.y)
        let yStart0 = allY[0]
        let ySpan = max(0.05, (allY.max() ?? 1.0) - (allY.min() ?? 0.0))
        // Trim any flat horizontal lead-in before the upward climb begins so spring t=0 starts on the rise
        let startIdx = allY.firstIndex { yStart0 - $0 >= ySpan * 0.04 } ?? 0
        let active = Array(samples[max(0, startIdx - 1)...])
        let xs = active.map(\.x)
        let ys = active.map(\.y)
        let x0 = xs[0]
        let xSpan = max(1e-4, xs[xs.count - 1] - x0)
        let yStart = ys[0]
        let yEnd = ys[ys.count - 1]
        // Anchor equilibrium 1.0 at yEnd and keep a healthy baseline step so the curve climbs 0 -> peak -> settles at 1.0
        let stepHeight = max(yStart - yEnd, ySpan * 0.45)
        let yBase = yEnd + stepHeight
        let times = xs.map { max(0.0, min(1.0, ($0 - x0) / xSpan)) }
        let values = ys.map { (yBase - $0) / max(1e-4, stepHeight) }
        return SignalProcessor.resample1D(timesNorm: times, values: values, count: 64)
    }

    /// Indices of the endpoints and of every reversal larger than `prominence`.
    private static func turningPoints(_ values: [Double], prominence: Double) -> [Int] {
        guard values.count >= 2 else { return Array(values.indices) }
        var turns = [0]
        var direction = 0.0
        var extreme = 0
        for i in 1..<values.count {
            let delta = values[i] - values[extreme]
            if direction == 0 {
                if abs(delta) >= prominence {
                    direction = delta > 0 ? 1 : -1
                    extreme = i
                }
            } else if delta * direction > 0 {
                extreme = i
            } else if -delta * direction >= prominence {
                turns.append(extreme)
                direction = -direction
                extreme = i
            }
        }
        // A final stretch that never turned by `prominence` is still heading to its extreme, not to a new reversal
        if turns[turns.count - 1] != values.count - 1 { turns.append(values.count - 1) }
        return turns
    }

    /// Largest drop below a value the curve already reached.
    private static func largestBacktrack(_ curve: [CurvePoint]) -> Double {
        var peak = curve.first?.value ?? 0
        var worst = 0.0
        for point in curve {
            peak = max(peak, point.value)
            worst = max(worst, peak - point.value)
        }
        return worst
    }

    /// True when the motion stops partway and then moves again. One cubic-bezier cannot hold a position.
    private static func hasInternalHold(_ curve: [CurvePoint], durationMs: Double) -> Bool {
        guard curve.count >= 8, durationMs > 0 else { return false }
        let minHold = max(0.10, 60.0 / durationMs)
        var lo = 0
        for hi in curve.indices {
            while curve[hi].value - curve[lo].value > 0.02 { lo += 1 }
            guard curve[hi].t - curve[lo].t >= minHold else { continue }
            // Average speed across the whole motion is 1, so both sides have to move at a real pace
            let before = curve[0...lo].map { abs($0.velocity) }.max() ?? 0
            let after = curve[hi...].map { abs($0.velocity) }.max() ?? 0
            if before >= 0.6 && after >= 0.6 && curve[lo].value > 0.04 && curve[hi].value < 0.96 { return true }
        }
        return false
    }

    private static func projectTo1DCurve(_ samples: [TouchSample]) -> (curve: [CurvePoint], primaryAxis: String, overshootPct: Double, undershootPct: Double) {
        let first = samples.first!
        let last = samples.last!
        let startT = first.tMs
        let spanT = max(1.0, last.tMs - startT)

        let dx = last.x - first.x
        let dy = last.y - first.y
        let chord = hypot(dx, dy)

        // Check total excursion along dominant axis to prevent tiny chord (e.g. damped spring returning near start)
        // from blowing up normalized values to 300%+!
        let xSpan = (samples.map(\.x).max() ?? 0) - (samples.map(\.x).min() ?? 0)
        let ySpan = (samples.map(\.y).max() ?? 0) - (samples.map(\.y).min() ?? 0)
        let maxAxisSpan = max(xSpan, ySpan)

        let timesNorm = samples.map { max(0.0, min(1.0, ($0.tMs - startT) / spanT)) }
        let values: [Double]
        let axis: String

        if chord > 0.015 && chord >= maxAxisSpan * 0.45 {
            // Clean net displacement -> project onto net vector (preserves true overshoot past target)
            let ux = dx / chord
            let uy = dy / chord
            values = samples.map { s in
                let proj = (s.x - first.x) * ux + (s.y - first.y) * uy
                return proj / chord
            }
            axis = abs(dx) >= abs(dy) ? "x" : "y"
        } else {
            // A return may end almost exactly where it started. Project onto its
            // largest excursion to keep small endpoint drift from setting the axis.
            var maxExcursion = 0.0
            var peakSample = samples[samples.count / 2]
            for s in samples {
                let d = hypot(s.x - first.x, s.y - first.y)
                if d > maxExcursion {
                    maxExcursion = d
                    peakSample = s
                }
            }
            if maxExcursion >= 0.01 {
                let ux = (peakSample.x - first.x) / maxExcursion
                let uy = (peakSample.y - first.y) / maxExcursion
                let rawProj = samples.map { ($0.x - first.x) * ux + ($0.y - first.y) * uy }
                let tailCount = max(2, rawProj.count / 7)
                let settleProj = rawProj.suffix(tailCount).reduce(0, +) / Double(tailCount)
                // Always normalize so end settle target = 1.00 (never leave a damped spring settled at 0.55!).
                // A stroke that comes back to within a fifth of its travel is a return, not an overshoot, so it is
                // scaled by its excursion. Dividing by such a small settle distance would need clipping.
                if settleProj > maxExcursion * 0.20 {
                    values = rawProj.map { $0 / settleProj }
                } else {
                    values = rawProj.map { $0 / max(0.01, maxExcursion) }
                }
                axis = abs(ux) >= abs(uy) ? "x" : "y"
            } else {
                values = Array(repeating: 0, count: samples.count)
                axis = "x"
            }
        }

        let resampled = SignalProcessor.resample1D(timesNorm: timesNorm, values: values, count: 64)
        let maxVal = resampled.map(\.value).max() ?? 1.0
        let minVal = resampled.map(\.value).min() ?? 0.0
        let overshootPct = max(0.0, (maxVal - 1.0) * 100.0)
        let undershootPct = max(0.0, -minVal * 100.0)
        return (resampled, axis, overshootPct, undershootPct)
    }

    private static func buildSummary(
        kind: MotionKind,
        durationMs: Double,
        frontLoaded: Bool,
        overshootPct: Double,
        bounceCount: Int,
        bezier: BezierFit,
        spring: SpringFit,
        transform: TransformFit?,
        multi: MultiObjectFit?,
        isTwoDimensional: Bool = true
    ) -> String {
        let durInt = Int(round(durationMs))
        switch kind {
        case .easing:
            let feel = frontLoaded ? "front-loaded ease-out" : "gradual ease-in-out"
            return "Smooth \(feel) over \(durInt) ms; \(bezier.css) (R2 \(String(format: "%.3f", bezier.rSquared)))."
        case .spring:
            return "Spring feel over \(durInt) ms with \(Int(round(overshootPct)))% overshoot; stiffness \(Int(round(spring.stiffness))), damping \(Int(round(spring.damping))) (R2 \(String(format: "%.3f", spring.rSquared)))."
        case .bounce:
            return "Bouncing motion over \(durInt) ms with \(bounceCount) reversals and \(Int(round(overshootPct)))% peak overshoot."
        case .path where !isTwoDimensional:
            return "Position keyframes preserve the pauses and changes of direction in this \(durInt) ms stroke."
        case .path:
            return "2D position motion over \(durInt) ms with smoothed spatial curve and preserved velocity."
        case .scale:
            if let tf = transform {
                return "Two fingers scale from \(tf.scaleDescription) over \(durInt) ms."
            }
            return "2-finger pinch scale over \(durInt) ms."
        case .rotation:
            if let tf = transform {
                return "Two fingers rotate \(tf.rotationDescription) around the midpoint over \(durInt) ms."
            }
            return "2-finger rotation over \(durInt) ms."
        case .transform:
            if let tf = transform {
                return "Two fingers scale from \(tf.scaleDescription) and rotate \(tf.rotationDescription) over \(durInt) ms."
            }
            return "2-finger pinch and rotation over \(durInt) ms."
        case .multi:
            if let m = multi {
                return "Multi-object choreography (\(m.objectCount) fingers) over \(durInt) ms with avg stagger \(Int(round(m.averageStaggerMs))) ms."
            }
            return "Multi-finger choreography over \(durInt) ms."
        }
    }
}

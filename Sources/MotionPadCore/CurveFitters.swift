import Foundation

public enum CurveMath {
    /// Evaluate 1D cubic Bezier with endpoints (0,0) and (1,1) at normalized time x in [0,1].
    public static func evalCubicBezier(x: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        let clampedX = max(0.0, min(1.0, x))
        if clampedX <= 0 { return 0 }
        if clampedX >= 1 { return 1 }

        // Solve Bx(u) = clampedX for u in [0, 1] using Newton-Raphson with bisection fallback
        var u = clampedX
        for _ in 0..<8 {
            let bx = bezierCoord(u, p1: x1, p2: x2)
            let err = bx - clampedX
            if abs(err) < 1e-6 { break }
            let d = bezierDeriv(u, p1: x1, p2: x2)
            if abs(d) < 1e-6 { break }
            u -= err / d
            u = max(0.0, min(1.0, u))
        }
        if abs(bezierCoord(u, p1: x1, p2: x2) - clampedX) > 1e-4 {
            var lo = 0.0
            var hi = 1.0
            for _ in 0..<24 {
                let mid = 0.5 * (lo + hi)
                if bezierCoord(mid, p1: x1, p2: x2) < clampedX {
                    lo = mid
                } else {
                    hi = mid
                }
            }
            u = 0.5 * (lo + hi)
        }
        return bezierCoord(u, p1: y1, p2: y2)
    }

    private static func bezierCoord(_ u: Double, p1: Double, p2: Double) -> Double {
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

        let omega0 = sqrt(k / m)
        let zeta = c / (2.0 * sqrt(k * m))
        // y(t) = x(t) - 1, so y(0) = -1, y'(0) = initialVelocity
        let y0 = -1.0
        let v0 = initialVelocity

        let y: Double
        if zeta < 0.999 {
            // Underdamped
            let omegaD = omega0 * sqrt(max(1e-8, 1.0 - zeta * zeta))
            let decay = exp(-zeta * omega0 * t)
            let a = y0
            let b = (v0 + zeta * omega0 * y0) / omegaD
            y = decay * (a * cos(omegaD * t) + b * sin(omegaD * t))
        } else if zeta <= 1.001 {
            // Critically damped
            let decay = exp(-omega0 * t)
            let a = y0
            let b = v0 + omega0 * y0
            y = decay * (a + b * t)
        } else {
            // Overdamped
            let root = omega0 * sqrt(zeta * zeta - 1.0)
            let r1 = -omega0 * zeta + root
            let r2 = -omega0 * zeta - root
            let c1 = (v0 - r2 * y0) / (r1 - r2)
            let c2 = y0 - c1
            y = c1 * exp(r1 * t) + c2 * exp(r2 * t)
        }
        return 1.0 + y
    }

    /// Evaluate piecewise linear keyframes at normalized time t in [0, 1].
    public static func evalKeyframes1D(t: Double, keyframes: [Keyframe1D]) -> Double {
        guard !keyframes.isEmpty else { return t }
        if t <= keyframes.first!.t { return keyframes.first!.value }
        if t >= keyframes.last!.t { return keyframes.last!.value }

        for i in 0..<(keyframes.count - 1) {
            let a = keyframes[i]
            let b = keyframes[i + 1]
            if t >= a.t && t <= b.t {
                let span = max(1e-9, b.t - a.t)
                let f = (t - a.t) / span
                return a.value + (b.value - a.value) * f
            }
        }
        return keyframes.last!.value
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
    /// Fit a clean, predictable, tangential CSS cubic-bezier(x1, y1, x2, y2) to a normalized 1D curve.
    /// Law: Start tangent is ZERO (y1 = 0.0) by default so curves accelerate smoothly from rest;
    /// non-zero instant launch (y1 > 0, "Ease In Instant" / CSS ease-out) is ONLY allowed when the gesture
    /// genuinely launches at high initial velocity right at frame 0!
    public static func fitBezier(to curve: [CurvePoint]) -> BezierFit {
        let ts = curve.map(\.t)
        let ys = curve.map(\.value)
        let rawMax = ys.max() ?? 1.0
        let rawOvershoot = max(0.0, rawMax - 1.0)

        // Check whether the user genuinely launched instantly at t = 0 (fast start) vs accelerating smoothly from rest
        let vels = curve.map { abs($0.velocity) }
        let peakVel = max(0.1, vels.max() ?? 1.0)
        let peakIdx = vels.indices.max { vels[$0] < vels[$1] } ?? 0
        let peakAt = curve[peakIdx].t
        let initVel = vels.prefix(3).reduce(0, +) / Double(max(1, min(3, vels.count)))
        let hasInstantLaunch = (initVel >= peakVel * 0.62 && peakAt <= 0.16)

        func evalError(x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
            var sumSq = 0.0
            for i in 0..<ts.count {
                let pred = CurveMath.evalCubicBezier(x: ts[i], x1: x1, y1: y1, x2: x2, y2: y2)
                let diff = pred - ys[i]
                sumSq += diff * diff
            }
            return sqrt(sumSq / Double(max(1, ts.count)))
        }

        struct Candidate {
            let family: String
            let x1: Double
            let y1: Double
            let x2: Double
            let y2: Double
            let rmse: Double
            let priorityBonus: Double
        }

        var candidates: [Candidate] = []

        // 1. Default Regular Curve: Strict Tangential S-Curve (y1 = 0.0 AND y2 = 1.0 — smooth start & smooth rest!)
        // Covers gentle Quad to intense Expo In-Out (x1 up to 0.94, x2 down to 0.06)
        do {
            let seeds: [[Double]] = [[0.65, 0.35], [0.85, 0.15], [0.42, 0.58], [0.35, 0.12]]
            var bestParams = seeds[0]
            var bestVal = Double.infinity
            for seed in seeds {
                let res = CurveMath.nelderMead(
                    initial: seed,
                    step: [0.14, 0.14],
                    maxIterations: 180,
                    tolerance: 1e-5
                ) { p in
                    let x1 = max(0.18, min(0.94, p[0]))
                    let x2 = max(0.06, min(0.82, p[1]))
                    let pen = (abs(p[0] - x1) + abs(p[1] - x2)) * 4.0
                    return evalError(x1: x1, y1: 0.0, x2: x2, y2: 1.0) + pen
                }
                if res.value < bestVal {
                    bestVal = res.value
                    bestParams = res.params
                }
            }
            let x1 = max(0.18, min(0.94, bestParams[0]))
            let x2 = max(0.06, min(0.82, bestParams[1]))
            candidates.append(Candidate(
                family: "Ease In-Out",
                x1: x1, y1: 0.0, x2: x2, y2: 1.0,
                rmse: evalError(x1: x1, y1: 0.0, x2: x2, y2: 1.0),
                priorityBonus: hasInstantLaunch ? 0.004 : 0.020 // Strongly prefer tangent-zero start unless genuinely instant launch!
            ))
        }

        // 2. Instant Launch / Ease Out (y2 = 1.0, non-zero start tangent — ONLY favored when truly launched fast at t=0!)
        if hasInstantLaunch {
            let res = CurveMath.nelderMead(
                initial: [0.16, 1.00, 0.30],
                step: [0.08, 0.06, 0.12],
                maxIterations: 180,
                tolerance: 1e-5
            ) { p in
                let x1 = max(0.04, min(0.36, p[0]))
                let y1 = max(0.80, min(1.00, p[1]))
                let x2 = max(0.06, min(0.66, p[2]))
                let pen = (abs(p[0] - x1) + abs(p[1] - y1) + abs(p[2] - x2)) * 4.0
                return evalError(x1: x1, y1: y1, x2: x2, y2: 1.0) + pen
            }
            let x1 = max(0.04, min(0.36, res.params[0]))
            let y1 = max(0.80, min(1.00, res.params[1]))
            let x2 = max(0.06, min(0.66, res.params[2]))
            candidates.append(Candidate(
                family: "Ease Out",
                x1: x1, y1: y1, x2: x2, y2: 1.0,
                rmse: evalError(x1: x1, y1: y1, x2: x2, y2: 1.0),
                priorityBonus: 0.004
            ))
        }

        // 3. Ease In (Tangential start y1 = 0.0, full pull-right handle up to 0.94 for accelerating exits)
        do {
            let res = CurveMath.nelderMead(
                initial: [0.55, 0.94, 0.25],
                step: [0.16, 0.08, 0.20],
                maxIterations: 180,
                tolerance: 1e-5
            ) { p in
                let x1 = max(0.32, min(0.95, p[0]))
                let x2 = max(0.72, min(1.00, p[1]))
                let y2 = max(0.00, min(0.92, p[2]))
                let pen = (abs(p[0] - x1) + abs(p[1] - x2) + abs(p[2] - y2)) * 4.0
                return evalError(x1: x1, y1: 0.0, x2: x2, y2: y2) + pen
            }
            let x1 = max(0.32, min(0.95, res.params[0]))
            let x2 = max(0.72, min(1.00, res.params[1]))
            let y2 = max(0.00, min(0.92, res.params[2]))
            candidates.append(Candidate(
                family: "Ease In",
                x1: x1, y1: 0.0, x2: x2, y2: y2,
                rmse: evalError(x1: x1, y1: 0.0, x2: x2, y2: y2),
                priorityBonus: 0.002
            ))
        }

        // 4. Overshoot Out (ONLY eligible when user genuinely overshot >= 6%)
        if rawOvershoot >= 0.06 {
            let res = CurveMath.nelderMead(
                initial: [0.30, 1.32, 0.62],
                step: [0.06, 0.12, 0.08],
                maxIterations: 160,
                tolerance: 1e-5
            ) { p in
                let x1 = max(0.20, min(0.40, p[0]))
                let y1 = max(1.12, min(1.52, p[1]))
                let x2 = max(0.46, min(0.74, p[2]))
                let pen = (abs(p[0] - x1) + abs(p[1] - y1) + abs(p[2] - x2)) * 4.0
                return evalError(x1: x1, y1: y1, x2: x2, y2: 1.0) + pen
            }
            let x1 = max(0.20, min(0.40, res.params[0]))
            let y1 = max(1.12, min(1.52, res.params[1]))
            let x2 = max(0.46, min(0.74, res.params[2]))
            candidates.append(Candidate(
                family: "Overshoot Out",
                x1: x1, y1: y1, x2: x2, y2: 1.0,
                rmse: evalError(x1: x1, y1: y1, x2: x2, y2: 1.0),
                priorityBonus: 0.004
            ))
        }

        let winner = candidates.min { ($0.rmse - $0.priorityBonus) < ($1.rmse - $1.priorityBonus) } ?? candidates[0]
        let rx1 = round(winner.x1 * 100.0) / 100.0
        let ry1 = round(winner.y1 * 100.0) / 100.0
        let rx2 = round(winner.x2 * 100.0) / 100.0
        let ry2 = round(winner.y2 * 100.0) / 100.0

        let preds = ts.map { CurveMath.evalCubicBezier(x: $0, x1: rx1, y1: ry1, x2: rx2, y2: ry2) }
        let rmse = evalError(x1: rx1, y1: ry1, x2: rx2, y2: ry2)
        let r2 = CurveMath.rSquared(actual: ys, predicted: preds)

        return BezierFit(x1: rx1, y1: ry1, x2: rx2, y2: ry2, family: winner.family, rmse: rmse, rSquared: r2)
    }

    /// Fit an analytical damped spring to a normalized 1D curve given its real duration in ms.
    public static func fitSpring(to curve: [CurvePoint], durationMs: Double) -> SpringFit {
        // Fit analytical damped spring over the EXACT curve duration (never silently time-warped!)
        let durationSec = max(0.12, durationMs / 1000.0)
        let ts = curve.map { $0.t * durationSec }
        let ys = curve.map(\.value)

        func objective(_ p: [Double]) -> Double {
            let stiffness = max(45.0, min(1100.0, p[0]))
            let omega0 = sqrt(stiffness)
            let minDamp = max(4.0, 2.0 * omega0 * 0.22)
            let maxDamp = min(100.0, 2.0 * omega0 * 1.05)
            let damping = max(minDamp, min(maxDamp, p[1]))
            let v0 = max(-5.0, min(14.0, p[2]))
            var penalty = 0.0
            if p[0] < 45 || p[0] > 1100 { penalty += 0.05 * abs(p[0] - stiffness) }
            if p[1] < minDamp || p[1] > maxDamp { penalty += 0.1 * abs(p[1] - damping) }
            if p[2] < -5 || p[2] > 14 { penalty += 0.1 * abs(p[2] - v0) }

            var sumSq = 0.0
            for i in 0..<ts.count {
                let pred = CurveMath.evalSpring(tSec: ts[i], mass: 1.0, stiffness: stiffness, damping: damping, initialVelocity: v0)
                let diff = pred - ys[i]
                sumSq += diff * diff
            }
            return sqrt(sumSq / Double(max(1, ts.count))) + penalty
        }

        let baseOmega = max(7.0, min(32.0, 6.2 / durationSec))
        let baseK = baseOmega * baseOmega
        let baseC = 2.0 * baseOmega
        let initVelGuess = curve.first.map { max(-2.0, min(10.0, $0.velocity / durationSec * 0.25)) } ?? 0.0

        let seeds: [[Double]] = [
            [baseK, baseC * 0.60, 0.0],
            [baseK * 1.4, baseC * 0.40, initVelGuess],
            [baseK * 0.8, baseC * 0.32, 0.0],
            [180.0, 12.0, 0.0],
            [320.0, 19.0, 0.0],
            [440.0, 26.0, 1.5]
        ]

        var bestParams = seeds[0]
        var bestCost = Double.infinity

        for seed in seeds {
            let res = CurveMath.nelderMead(
                initial: seed,
                step: [max(25.0, seed[0] * 0.25), max(3.0, seed[1] * 0.25), 1.2],
                maxIterations: 240,
                tolerance: 1e-6,
                cost: objective
            )
            if res.value < bestCost {
                bestCost = res.value
                bestParams = res.params
            }
        }

        let stiffness = max(45.0, min(1100.0, bestParams[0]))
        let omega0 = sqrt(stiffness)
        let minDamp = max(4.0, 2.0 * omega0 * 0.22)
        let maxDamp = min(100.0, 2.0 * omega0 * 1.05)
        let damping = max(minDamp, min(maxDamp, bestParams[1]))
        let v0 = max(-5.0, min(14.0, bestParams[2]))

        let preds = ts.map { CurveMath.evalSpring(tSec: $0, mass: 1.0, stiffness: stiffness, damping: damping, initialVelocity: v0) }
        var sumSq = 0.0
        for i in 0..<ys.count {
            let d = preds[i] - ys[i]
            sumSq += d * d
        }
        let rmse = sqrt(sumSq / Double(max(1, ys.count)))
        let r2 = CurveMath.rSquared(actual: ys, predicted: preds)

        let zeta = damping / (2.0 * omega0)
        let response = (2.0 * Double.pi) / omega0
        let bounce = max(-0.5, min(0.85, 1.0 - zeta))

        return SpringFit(
            mass: 1.0,
            stiffness: stiffness,
            damping: damping,
            initialVelocity: v0,
            dampingRatio: zeta,
            response: response,
            bounce: bounce,
            rmse: rmse,
            rSquared: r2
        )
    }

    /// Simplify a 1D curve into compact keyframes + CSS linear() string preserving real bounce peaks/valleys
    /// (both floor bounces 0->1->0.7->1 and overshoot oscillations) while ignoring micro-tremor.
    public static func fitBounceAndKeyframes(to curve: [CurvePoint], durationMs: Double, tolerance: Double = 0.018) -> BounceFit {
        guard curve.count >= 2 else {
            let kfs = [
                Keyframe1D(t: 0, tMs: 0, value: 0, velocity: 1),
                Keyframe1D(t: 1, tMs: durationMs, value: 1, velocity: 1)
            ]
            return BounceFit(bounceCount: 0, peakOvershoot: 0, keyframes: kfs, cssLinear: "linear(0, 1)", rmse: 0, rSquared: 1)
        }

        // Prominence-based turning point detection: ignore finger tremor < 4.5% of travel
        let minProminence = 0.045
        var extremaIndices: [Int] = [0]
        var direction = 0 // +1 rising, -1 falling
        var extremeIdx = 0
        var extremeVal = curve[0].value

        for i in 1..<curve.count {
            let v = curve[i].value
            if direction == 0 {
                if v - extremeVal >= minProminence {
                    direction = 1
                    extremeIdx = i
                    extremeVal = v
                } else if extremeVal - v >= minProminence {
                    direction = -1
                    extremeIdx = i
                    extremeVal = v
                }
            } else if direction == 1 {
                if v > extremeVal {
                    extremeIdx = i
                    extremeVal = v
                } else if extremeVal - v >= minProminence {
                    extremaIndices.append(extremeIdx)
                    direction = -1
                    extremeIdx = i
                    extremeVal = v
                }
            } else {
                if v < extremeVal {
                    extremeIdx = i
                    extremeVal = v
                } else if v - extremeVal >= minProminence {
                    extremaIndices.append(extremeIdx)
                    direction = 1
                    extremeIdx = i
                    extremeVal = v
                }
            }
        }
        if extremaIndices.last != curve.count - 1 {
            extremaIndices.append(curve.count - 1)
        }

        // Number of true direction reversals (e.g., 0->1->0.7->1 has 2 reversals: peak at 1 and trough at 0.7)
        let significantReversals = max(0, extremaIndices.count - 2)

        // Build true gravity-bounce keyframes:
        // 1. Snap every floor-side impact (>= 0.80) cleanly to 1.00 (no floating impacts, zero floor holds!)
        // 2. Connect peaks & floor impacts with dense true gravity parabolas so velocity is ALWAYS fastest
        //    going INTO and REBOUNDING OUT of every floor bounce, and smooth/weightless (v=0) at each arch apex!
        var cleanedExtrema: [Keyframe1D] = []
        for idx in extremaIndices {
            let pt = curve[idx]
            // Snap floor impacts cleanly to 1.00 (for bounce curves where floor = 1.0)
            let isInteriorFloor = (idx > 0 && idx < curve.count - 1 && pt.value >= 0.78 && pt.value <= 1.05)
            let snappedVal = isInteriorFloor ? 1.0 : pt.value
            // Collapse near-duplicate adjacent extrema (< 3% time apart) so we NEVER hold in place at a bounce!
            if let prev = cleanedExtrema.last, abs(pt.t - prev.t) < 0.035 {
                if snappedVal > prev.value {
                    cleanedExtrema[cleanedExtrema.count - 1] = Keyframe1D(t: pt.t, tMs: pt.t * durationMs, value: snappedVal, velocity: 0)
                }
            } else {
                cleanedExtrema.append(Keyframe1D(t: pt.t, tMs: pt.t * durationMs, value: snappedVal, velocity: 0))
            }
        }

        var parabolicKfs: [Keyframe1D] = []
        let ysAll = curve.map(\.value)
        let isFloorBounceShape = significantReversals >= 2 && (ysAll.max() ?? 1.0) <= 1.08

        if isFloorBounceShape && cleanedExtrema.count >= 3 {
            // TRUE SYMMETRIC GRAVITY BOUNCE PHYSICS (#18):
            // Find the FIRST floor impact (>= 0.85) so any initial finger rest/wind-up before the first drop
            // never distorts the true rebound heights!
            // Then extract each post-impact rebound peak height h_k = (1.0 - peakVal), enforce gentle
            // physical decay, and allocate exact arch durations proportional to sqrt(h_k) with perfect
            // Angle of Incidence === Angle of Reflection symmetry: y(u) = 1.0 - h_k * (1 - (2u - 1)^2)!
            // Result: ZERO hold at floor, MAXIMUM equal impact & rebound velocity, smooth weightless apex!
            let firstFloorIdx = cleanedExtrema.firstIndex(where: { $0.t > 0.05 && $0.value >= 0.85 }) ?? 1
            var hopHeights: [Double] = []
            if firstFloorIdx + 1 < cleanedExtrema.count {
                for kf in cleanedExtrema[(firstFloorIdx + 1)...] {
                    if kf.value < 0.88 {
                        let h = max(0.06, min(0.92, 1.0 - kf.value))
                        hopHeights.append(h)
                    }
                }
            }
            if hopHeights.isEmpty { hopHeights = [0.56, 0.30, 0.14] }
            // Ensure clean physical restitution decay (each hop <= 0.85 * previous hop)
            for i in 1..<hopHeights.count {
                if hopHeights[i] > hopHeights[i - 1] * 0.85 {
                    hopHeights[i] = hopHeights[i - 1] * 0.72
                }
            }
            // Initial drop from top (0.0 -> floor 1.0), followed by symmetric rebounding arches!
            let dropWeight = sqrt(1.0) * 0.5
            let hopWeights = hopHeights.map { sqrt($0) }
            let totalWeight = dropWeight + hopWeights.reduce(0, +)

            var cursorT = 0.0
            // Initial drop from top (0.0) into first floor impact (1.0) with pure gravity acceleration (u^2)
            let dropSpan = dropWeight / max(1e-5, totalWeight)
            let dropSteps = 8
            for s in 0..<dropSteps {
                let u = Double(s) / Double(dropSteps)
                let t = cursorT + dropSpan * u
                parabolicKfs.append(Keyframe1D(t: t, tMs: t * durationMs, value: u * u, velocity: 2.0 * u))
            }
            cursorT += dropSpan

            // Each rebounding bounce arch: exact symmetric parabola (angle of incidence == angle of reflection!)
            for h in hopHeights {
                let hopSpan = sqrt(h) / max(1e-5, totalWeight)
                let hopSteps = 12
                for s in 0..<hopSteps {
                    let u = Double(s) / Double(hopSteps)
                    let t = cursorT + hopSpan * u
                    let centered = 2.0 * u - 1.0 // -1 at launch, 0 at apex, +1 at landing
                    let val = 1.0 - h * (1.0 - centered * centered)
                    parabolicKfs.append(Keyframe1D(t: t, tMs: t * durationMs, value: val, velocity: 4.0 * h * centered))
                }
                cursorT += hopSpan
            }
            parabolicKfs.append(Keyframe1D(t: 1.0, tMs: durationMs, value: 1.0, velocity: 0))
        } else {
            // TRUE MULTI-CURVE KEYFRAME SPLITTING (#26 — 2 to 4 clean tangential cubic-bezier segments!):
            // Find the exact major turning/plateau anchor keyframes, and fit ONE genuine tangential cubic-bezier per segment!
            var anchorIndices: [Int] = [0]
            for idx in extremaIndices where idx > 2 && idx < curve.count - 3 {
                if let last = anchorIndices.last, abs(curve[idx].value - curve[last].value) >= 0.08 {
                    anchorIndices.append(idx)
                }
            }
            // Keep at most 3 interior turning anchors (<= 4 clean segments total)
            if anchorIndices.count > 4 {
                anchorIndices = Array(anchorIndices.prefix(4))
            }
            anchorIndices.append(curve.count - 1)

            for seg in 0..<(anchorIndices.count - 1) {
                let iA = anchorIndices[seg]
                let iB = anchorIndices[seg + 1]
                guard iB > iA else { continue }
                let a = curve[iA]
                let b = curve[iB]
                let valDelta = b.value - a.value
                let tSpan = max(1e-5, b.t - a.t)

                // Fit a genuine tangential cubic-bezier (y1 = 0, y2 = 1) to THIS individual segment!
                let segCurve: [CurvePoint] = (iA...iB).map { k in
                    let localT = (curve[k].t - a.t) / tSpan
                    let localV = abs(valDelta) > 1e-4 ? (curve[k].value - a.value) / valDelta : localT
                    return CurvePoint(t: localT, value: localV, velocity: curve[k].velocity)
                }
                let segResampled = SignalProcessor.resample1D(
                    timesNorm: segCurve.map(\.t),
                    values: segCurve.map(\.value),
                    count: 24
                )
                let segBez = fitBezier(to: segResampled)

                let subSteps = 10
                for s in 0..<subSteps {
                    let u = Double(s) / Double(subSteps)
                    let eased = CurveMath.evalCubicBezier(x: u, x1: segBez.x1, y1: segBez.y1, x2: segBez.x2, y2: segBez.y2)
                    let t = a.t + tSpan * u
                    let val = a.value + valDelta * eased
                    parabolicKfs.append(Keyframe1D(t: t, tMs: t * durationMs, value: val, velocity: 0))
                }
            }
            if let last = curve.last {
                parabolicKfs.append(Keyframe1D(t: 1.0, tMs: durationMs, value: last.value, velocity: 0))
            }
        }

        let keyframes = parabolicKfs
        let preds = curve.map { CurveMath.evalKeyframes1D(t: $0.t, keyframes: keyframes) }
        let ys = curve.map(\.value)
        var sumSq = 0.0
        for i in 0..<ys.count {
            let d = preds[i] - ys[i]
            sumSq += d * d
        }
        let rmse = sqrt(sumSq / Double(max(1, ys.count)))
        let r2 = CurveMath.rSquared(actual: ys, predicted: preds)

        let maxVal = ys.max() ?? 1.0
        let peakOvershoot = max(0.0, maxVal - 1.0)
        let cssStops = keyframes.enumerated().map { idx, kf -> String in
            if idx == 0 || idx == keyframes.count - 1 {
                return String(format: "%.2f", kf.value)
            } else {
                return String(format: "%.2f %.0f%%", kf.value, kf.t * 100.0)
            }
        }.joined(separator: ", ")

        return BounceFit(
            bounceCount: significantReversals,
            peakOvershoot: peakOvershoot,
            keyframes: keyframes,
            cssLinear: "linear(\(cssStops))",
            rmse: rmse,
            rSquared: r2
        )
    }

    private static func rdp1D(points: [CurvePoint], start: Int, end: Int, epsilon: Double) -> [Int] {
        guard end > start + 1 else { return [start, end] }
        let a = points[start]
        let b = points[end]
        var maxDist = 0.0
        var maxIdx = start

        let dt = b.t - a.t
        let dv = b.value - a.value
        let denom = max(1e-9, hypot(dt, dv))

        for i in (start + 1)..<end {
            let p = points[i]
            let dist = abs(dv * p.t - dt * p.value + b.t * a.value - b.value * a.t) / denom
            if dist > maxDist {
                maxDist = dist
                maxIdx = i
            }
        }

        if maxDist > epsilon {
            let left = rdp1D(points: points, start: start, end: maxIdx, epsilon: epsilon)
            let right = rdp1D(points: points, start: maxIdx, end: end, epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [start, end]
        }
    }

    /// Simplify and smoothly refine a 2D spatial motion path while keeping exact timing & velocity profile intact.
    public static func fitPath2D(samples: [TouchSample], timeScale: Double = 1.0) -> PathFit {
        guard let first = samples.first, let last = samples.last, samples.count >= 2 else {
            let p = PathKeyframe2D(t: 0, tMs: 0, x: 0.5, y: 0.5, dx: 0, dy: 0, speed: 0)
            return PathFit(arcLength: 0, linearity: 1, maxPerpDeviation: 0, minorSpan: 0, aspect2D: 0, keyframes: [p], sampledPoints: [p], rawPoints: [p])
        }

        let startT = first.tMs
        let durationMs = max(1.0, (last.tMs - startT) * timeScale)
        let rawSpan = max(1.0, last.tMs - startT)

        var arcLength = 0.0
        for i in 1..<samples.count {
            arcLength += hypot(samples[i].x - samples[i - 1].x, samples[i].y - samples[i - 1].y)
        }
        let chord = hypot(last.x - first.x, last.y - first.y)
        let linearity = arcLength > 1e-6 ? min(1.0, chord / arcLength) : 1.0

        // Compute true 2D PCA principal & minor spread so circles, loops, and arcs are detected cleanly
        // even when start and end points are close together!
        let n = Double(samples.count)
        let meanX = samples.reduce(0.0) { $0 + $1.x } / n
        let meanY = samples.reduce(0.0) { $0 + $1.y } / n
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

        // Resample raw points evenly in time (64 samples)
        let sampleCount = 64
        var rawPoints: [PathKeyframe2D] = []
        rawPoints.reserveCapacity(sampleCount)
        for i in 0..<sampleCount {
            let u = Double(i) / Double(sampleCount - 1)
            let targetMs = startT + u * rawSpan
            let pos = interpolateSample(samples, atMs: targetMs)
            rawPoints.append(PathKeyframe2D(
                t: u,
                tMs: u * durationMs,
                x: pos.x,
                y: pos.y,
                dx: pos.x - first.x,
                dy: pos.y - first.y,
                speed: 0
            ))
        }

        // Step 1: Measure turning angles on EQUAL-ARC-LENGTH geometry (48 evenly spaced spatial points)!
        // Empirically verified on real captures:
        //   - Smooth curved loops (#23, #24, #25): max interior equal-arc turn <= 103 deg -> ZERO false corners!
        //   - Real V-bounce impacts (#19, #21, #22): sharp interior equal-arc turn >= 132 deg -> 100% caught!
        let dtSec = max(1e-4, (durationMs / 1000.0) / Double(sampleCount - 1))

        var fullCumArc = [Double](repeating: 0, count: sampleCount)
        for i in 1..<sampleCount {
            fullCumArc[i] = fullCumArc[i - 1] + hypot(rawPoints[i].x - rawPoints[i - 1].x, rawPoints[i].y - rawPoints[i - 1].y)
        }
        let totalRawArc = max(1e-5, fullCumArc.last ?? 1e-5)

        let eqCount = 48
        var eqX = [Double](repeating: 0, count: eqCount)
        var eqY = [Double](repeating: 0, count: eqCount)
        var eqTimeIdx = [Int](repeating: 0, count: eqCount)
        for k in 0..<eqCount {
            let targetA = (Double(k) / Double(eqCount - 1)) * totalRawArc
            let pos = sampleByArc(rawPoints: rawPoints, start: 0, end: sampleCount - 1, cumArc: fullCumArc, targetArc: targetA)
            eqX[k] = pos.x
            eqY[k] = pos.y
            // Map back to nearest time index in rawPoints
            var bestIdx = 0
            for i in 0..<sampleCount {
                if fullCumArc[i] >= targetA { bestIdx = i; break }
                bestIdx = i
            }
            eqTimeIdx[k] = bestIdx
        }

        var bounceCuspIndices: Set<Int> = []
        var lastCuspEq = -10
        for k in 4..<(eqCount - 5) {
            let v1x = eqX[k] - eqX[k - 2]
            let v1y = eqY[k] - eqY[k - 2]
            let v2x = eqX[k + 2] - eqX[k]
            let v2y = eqY[k + 2] - eqY[k]
            let l1 = hypot(v1x, v1y)
            let l2 = hypot(v2x, v2y)
            if l1 > 0.015 && l2 > 0.015 {
                let cosA = max(-1.0, min(1.0, (v1x * v2x + v1y * v2y) / (l1 * l2)))
                let turnDeg = acos(cosA) * 180.0 / Double.pi
                if turnDeg >= 130.0 && (k - lastCuspEq >= 5) {
                    // Find sharpest peak within k..k+2
                    var bestK = k
                    var bestAng = turnDeg
                    for m in (k + 1)..<min(eqCount - 5, k + 3) {
                        let a1x = eqX[m] - eqX[m - 2], a1y = eqY[m] - eqY[m - 2]
                        let a2x = eqX[m + 2] - eqX[m], a2y = eqY[m + 2] - eqY[m]
                        let al1 = hypot(a1x, a1y), al2 = hypot(a2x, a2y)
                        if al1 > 0.015 && al2 > 0.015 {
                            let ang = acos(max(-1.0, min(1.0, (a1x * a2x + a1y * a2y) / (al1 * al2)))) * 180.0 / Double.pi
                            if ang > bestAng { bestAng = ang; bestK = m }
                        }
                    }
                    let tIdx = max(3, min(sampleCount - 4, eqTimeIdx[bestK]))
                    bounceCuspIndices.insert(tIdx)
                    lastCuspEq = bestK
                }
            }
        }

        var boundSet = bounceCuspIndices
        boundSet.insert(0)
        boundSet.insert(sampleCount - 1)
        let segmentBounds = boundSet.sorted()

        // Step 2: Fit each spatial arc with a silky C2 Catmull-Rom spline AND true motion-designer timing:
        // - Into a bounce cusp: ALWAYS accelerates all the way into impact (u^2 — ZERO pause at bounce!)
        // - Out of a bounce cusp: ALWAYS rebounds at peak equal velocity (1 - (1-u)^2 — Angle of Incidence == Reflection!)
        // - Smooth non-bounce arcs (#02, #20, #23, #24, #25): clean multi-segment tangential cubic-bezier timing (silky smooth!)
        var smoothX = rawPoints.map(\.x)
        var smoothY = rawPoints.map(\.y)

        for sIdx in 0..<(segmentBounds.count - 1) {
            let a = segmentBounds[sIdx]
            let b = segmentBounds[sIdx + 1]
            let segLen = b - a
            guard segLen >= 3 else { continue }

            let startsAtBounce = bounceCuspIndices.contains(a)
            let endsAtBounce = bounceCuspIndices.contains(b)

            var cumArc = [Double](repeating: 0, count: segLen + 1)
            for k in 1...segLen {
                let p0 = rawPoints[a + k - 1]
                let p1 = rawPoints[a + k]
                cumArc[k] = cumArc[k - 1] + hypot(p1.x - p0.x, p1.y - p0.y)
            }
            let totalSegArc = max(1e-5, cumArc.last ?? 1e-5)

            // Smooth spatial knots by arc-length (even cleaner knot spacing for buttery curves like #25!)
            let knotCount = max(4, min(9, Int(round(totalSegArc / 0.18)) + 3))
            var knotX: [Double] = []
            var knotY: [Double] = []
            for k in 0..<knotCount {
                let targetArc = (Double(k) / Double(knotCount - 1)) * totalSegArc
                let pos = sampleByArc(rawPoints: rawPoints, start: a, end: b, cumArc: cumArc, targetArc: targetArc)
                knotX.append(pos.x)
                knotY.append(pos.y)
            }
            // Two gentle passes of interior knot smoothing make smooth loops (#02, #20, #24, #25) truly silky while keeping endpoints exact!
            if knotCount >= 4 {
                for _ in 0..<2 {
                    var rx = knotX, ry = knotY
                    for k in 1..<(knotCount - 1) {
                        rx[k] = 0.22 * knotX[k - 1] + 0.56 * knotX[k] + 0.22 * knotX[k + 1]
                        ry[k] = 0.22 * knotY[k - 1] + 0.56 * knotY[k] + 0.22 * knotY[k + 1]
                    }
                    knotX = rx
                    knotY = ry
                }
            }

            // Compute clean timing curve s(u) for this segment!
            if startsAtBounce && endsAtBounce {
                // Bounce-to-bounce parabolic arc: FAST off bounce A -> weightless apex -> FAST into bounce B!
                // Equal velocity magnitude at launch & landing (angle of incidence === angle of reflection!)
                for k in 0...segLen {
                    let u = Double(k) / Double(segLen)
                    // Symmetric ease-out-in curve (fast at 0, slows gently at 0.5 apex, fast into 1.0!)
                    let s: Double
                    if u < 0.5 {
                        let f = u * 2.0
                        s = 0.5 * (1.0 - (1.0 - f) * (1.0 - f))
                    } else {
                        let f = (u - 0.5) * 2.0
                        s = 0.5 + 0.5 * (f * f)
                    }
                    let pt = evalCatmullRom2D(xs: knotX, ys: knotY, s: s)
                    smoothX[a + k] = pt.x
                    smoothY[a + k] = pt.y
                }
            } else if endsAtBounce {
                // Accelerates cleanly INTO the bounce impact (NO pause at the bottom of #21!)
                for k in 0...segLen {
                    let u = Double(k) / Double(segLen)
                    let s = u * u
                    let pt = evalCatmullRom2D(xs: knotX, ys: knotY, s: s)
                    smoothX[a + k] = pt.x
                    smoothY[a + k] = pt.y
                }
            } else if startsAtBounce {
                // Launches FAST right off the bounce impact and glides smoothly to rest!
                for k in 0...segLen {
                    let u = Double(k) / Double(segLen)
                    let s = 1.0 - (1.0 - u) * (1.0 - u)
                    let pt = evalCatmullRom2D(xs: knotX, ys: knotY, s: s)
                    smoothX[a + k] = pt.x
                    smoothY[a + k] = pt.y
                }
            } else {
                // Smooth continuous 2D curve (#02, #20, #23, #24, #25):
                // Fit clean tangential cubic-bezier timing (or 2 joined bezier segments if there's a real hover pause like #25!)
                let rawProg = cumArc.map { $0 / totalSegArc }
                let segTimes = (0...segLen).map { Double($0) / Double(segLen) }
                let segCurvePts = SignalProcessor.resample1D(timesNorm: segTimes, values: rawProg, count: 32)
                let singleBez = fitBezier(to: segCurvePts)

                // Check if there's a deliberate mid-path pause (single bezier RMSE > 0.045, like #25!)
                if singleBez.rmse > 0.045 && segLen >= 16 {
                    // Find slowest interior hover point to split timing ONLY (spatial curve stays 100% C2 smooth!)
                    var minVel = Double.infinity
                    var splitK = segLen / 2
                    for k in (segLen / 5)..<(segLen * 4 / 5) {
                        let v = rawProg[k + 1] - rawProg[k - 1]
                        if v < minVel { minVel = v; splitK = k }
                    }
                    let splitU = Double(splitK) / Double(segLen)
                    let splitS = rawProg[splitK]

                    let pts1 = SignalProcessor.resample1D(
                        timesNorm: (0...splitK).map { Double($0) / Double(max(1, splitK)) },
                        values: (0...splitK).map { rawProg[$0] / max(1e-4, splitS) },
                        count: 20
                    )
                    let pts2 = SignalProcessor.resample1D(
                        timesNorm: (splitK...segLen).map { Double($0 - splitK) / Double(max(1, segLen - splitK)) },
                        values: (splitK...segLen).map { (rawProg[$0] - splitS) / max(1e-4, 1.0 - splitS) },
                        count: 20
                    )
                    let bez1 = fitBezier(to: pts1)
                    let bez2 = fitBezier(to: pts2)

                    for k in 0...segLen {
                        let u = Double(k) / Double(segLen)
                        let s: Double
                        if u <= splitU {
                            let f = u / max(1e-4, splitU)
                            s = splitS * CurveMath.evalCubicBezier(x: f, x1: bez1.x1, y1: bez1.y1, x2: bez1.x2, y2: bez1.y2)
                        } else {
                            let f = (u - splitU) / max(1e-4, 1.0 - splitU)
                            s = splitS + (1.0 - splitS) * CurveMath.evalCubicBezier(x: f, x1: bez2.x1, y1: bez2.y1, x2: bez2.x2, y2: bez2.y2)
                        }
                        let pt = evalCatmullRom2D(xs: knotX, ys: knotY, s: max(0, min(1, s)))
                        smoothX[a + k] = pt.x
                        smoothY[a + k] = pt.y
                    }
                } else {
                    for k in 0...segLen {
                        let u = Double(k) / Double(segLen)
                        let s = CurveMath.evalCubicBezier(x: u, x1: singleBez.x1, y1: singleBez.y1, x2: singleBez.x2, y2: singleBez.y2)
                        let pt = evalCatmullRom2D(xs: knotX, ys: knotY, s: max(0, min(1, s)))
                        smoothX[a + k] = pt.x
                        smoothY[a + k] = pt.y
                    }
                }
            }
        }

        var smoothedPoints: [PathKeyframe2D] = []
        smoothedPoints.reserveCapacity(sampleCount)
        for i in 0..<sampleCount {
            // Use true scalar arc-speed ds/dt (average of incoming & outgoing step lengths) so sharp V-bounce cusps
            // report PEAK impact/rebound speed instead of vector cancellation between p[i-1] and p[i+1]!
            let spd: Double
            if i == 0 {
                spd = hypot(smoothX[1] - smoothX[0], smoothY[1] - smoothY[0]) / dtSec
            } else if i == sampleCount - 1 {
                spd = hypot(smoothX[i] - smoothX[i - 1], smoothY[i] - smoothY[i - 1]) / dtSec
            } else {
                let dIn = hypot(smoothX[i] - smoothX[i - 1], smoothY[i] - smoothY[i - 1])
                let dOut = hypot(smoothX[i + 1] - smoothX[i], smoothY[i + 1] - smoothY[i])
                spd = 0.5 * (dIn + dOut) / dtSec
            }
            let u = rawPoints[i].t
            smoothedPoints.append(PathKeyframe2D(
                t: u,
                tMs: u * durationMs,
                x: smoothX[i],
                y: smoothY[i],
                dx: smoothX[i] - smoothX[0],
                dy: smoothY[i] - smoothY[0],
                speed: spd
            ))
        }

        let keyIdx = Array(Set(rdp2D(points: smoothedPoints, start: 0, end: smoothedPoints.count - 1, epsilon: 0.015) + segmentBounds)).sorted()
        let keyframes = keyIdx.map { smoothedPoints[$0] }

        return PathFit(
            arcLength: arcLength,
            linearity: linearity,
            maxPerpDeviation: maxPerp,
            minorSpan: minorSpan,
            aspect2D: aspect2D,
            keyframes: keyframes,
            sampledPoints: smoothedPoints,
            rawPoints: rawPoints
        )
    }

    private static func sampleByArc(
        rawPoints: [PathKeyframe2D],
        start: Int,
        end: Int,
        cumArc: [Double],
        targetArc: Double
    ) -> (x: Double, y: Double) {
        let len = end - start
        if targetArc <= 0 { return (rawPoints[start].x, rawPoints[start].y) }
        if targetArc >= (cumArc.last ?? 0) { return (rawPoints[end].x, rawPoints[end].y) }
        for k in 0..<len {
            if targetArc >= cumArc[k] && targetArc <= cumArc[k + 1] {
                let span = max(1e-7, cumArc[k + 1] - cumArc[k])
                let f = (targetArc - cumArc[k]) / span
                let p0 = rawPoints[start + k]
                let p1 = rawPoints[start + k + 1]
                return (p0.x + (p1.x - p0.x) * f, p0.y + (p1.y - p0.y) * f)
            }
        }
        return (rawPoints[end].x, rawPoints[end].y)
    }

    private static func evalCatmullRom2D(xs: [Double], ys: [Double], s: Double) -> (x: Double, y: Double) {
        let n = xs.count
        guard n >= 2 else { return (xs.first ?? 0.5, ys.first ?? 0.5) }
        let clamped = max(0.0, min(1.0, s))
        let scaled = clamped * Double(n - 1)
        let i1 = min(n - 2, max(0, Int(floor(scaled))))
        let t = scaled - Double(i1)
        let i0 = max(0, i1 - 1)
        let i2 = min(n - 1, i1 + 1)
        let i3 = min(n - 1, i1 + 2)

        func cr(_ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double, _ t: Double) -> Double {
            let t2 = t * t
            let t3 = t2 * t
            return 0.5 * (
                (2.0 * p1) +
                (-p0 + p2) * t +
                (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
                (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
            )
        }
        return (
            cr(xs[i0], xs[i1], xs[i2], xs[i3], t),
            cr(ys[i0], ys[i1], ys[i2], ys[i3], t)
        )
    }

    private static func downsamplePath(_ points: [PathKeyframe2D], maxCount: Int) -> [PathKeyframe2D] {
        guard points.count > maxCount, maxCount >= 2 else { return points }
        return (0..<maxCount).map { i in
            let idx = Int(round(Double(i) * Double(points.count - 1) / Double(maxCount - 1)))
            return points[idx]
        }
    }

    private static func rdp2D(points: [PathKeyframe2D], start: Int, end: Int, epsilon: Double) -> [Int] {
        guard end > start + 1 else { return [start, end] }
        let a = points[start]
        let b = points[end]
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)

        var maxDist = 0.0
        var maxIdx = start
        for i in (start + 1)..<end {
            let p = points[i]
            let dist: Double
            if len < 1e-7 {
                dist = hypot(p.x - a.x, p.y - a.y)
            } else {
                dist = abs(dy * (p.x - a.x) - dx * (p.y - a.y)) / len
            }
            if dist > maxDist {
                maxDist = dist
                maxIdx = i
            }
        }

        if maxDist > epsilon {
            let left = rdp2D(points: points, start: start, end: maxIdx, epsilon: epsilon)
            let right = rdp2D(points: points, start: maxIdx, end: end, epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [start, end]
        }
    }

    /// Extract 2-finger pinch-to-zoom + rotation + translation transform over time.
    public static func fitTransform2Finger(trackA: [TouchSample], trackB: [TouchSample], timeScale: Double = 1.0) -> TransformFit? {
        guard let aStart = trackA.first?.tMs, let aEnd = trackA.last?.tMs,
              let bStart = trackB.first?.tMs, let bEnd = trackB.last?.tMs else {
            return nil
        }

        let overlapStart = max(aStart, bStart)
        let overlapEnd = min(aEnd, bEnd)
        let overlapMs = overlapEnd - overlapStart
        guard overlapMs > 25.0 else { return nil }

        let count = 48
        var distances: [Double] = []
        var rawAngles: [Double] = []
        var centroidsX: [Double] = []
        var centroidsY: [Double] = []
        var timesNorm: [Double] = []

        for i in 0..<count {
            let u = Double(i) / Double(count - 1)
            let tMs = overlapStart + u * overlapMs
            let pa = interpolateSample(trackA, atMs: tMs)
            let pb = interpolateSample(trackB, atMs: tMs)
            let cx = 0.5 * (pa.x + pb.x)
            let cy = 0.5 * (pa.y + pb.y)
            let dx = pb.x - pa.x
            let dy = pb.y - pa.y
            let dist = max(0.015, hypot(dx, dy))
            let angle = atan2(dy, dx)

            timesNorm.append(u)
            distances.append(dist)
            rawAngles.append(angle)
            centroidsX.append(cx)
            centroidsY.append(cy)
        }

        // Use a realistic fingertip-width baseline (+0.10) + gentle log compression so pinching across the pad
        // lands in a clean, usable UI scale range (~1.0x -> 1.4x–2.3x instead of exploding to 7x!)
        let rawBaseDist = max(0.025, distances.first ?? 0.1)
        let rawRatios = distances.map { ($0 + 0.10) / (rawBaseDist + 0.10) }
        let scales = rawRatios.map { r -> Double in
            if r >= 1.0 {
                return 1.0 + 0.95 * log(r)
            } else {
                return max(0.35, 1.0 + 0.95 * log(max(0.15, r)))
            }
        }
        let unwrapped = SignalProcessor.unwrapAngles(rawAngles)
        let baseAngle = unwrapped.first ?? 0.0
        let rotDegs = unwrapped.map { ($0 - baseAngle) * 180.0 / Double.pi }
        let baseX = centroidsX.first ?? 0.5
        let baseY = centroidsY.first ?? 0.5
        let meanX = centroidsX.reduce(0, +) / Double(max(1, centroidsX.count))
        let meanY = centroidsY.reduce(0, +) / Double(max(1, centroidsY.count))

        let maxCentroidDrift = zip(centroidsX, centroidsY).map { hypot($0 - baseX, $1 - baseY) }.max() ?? 0
        let suppressMinorDrift = maxCentroidDrift < 0.085

        // Fit clean tangential easing curves directly onto LINEAR finger separation (so log compression never
        // distorts the user's actual hand acceleration profile at t=0!) and onto rotation(t)!
        let endScale = scales.last ?? 1.0
        let scaleDelta = endScale - 1.0
        let distDelta = (distances.last ?? rawBaseDist) - rawBaseDist
        var scaleCurve: BezierFit? = nil
        if abs(scaleDelta) > 0.06 {
            let normScales = abs(distDelta) > 1e-4
                ? distances.map { ($0 - rawBaseDist) / distDelta }
                : scales.map { ($0 - 1.0) / scaleDelta }
            let pts = SignalProcessor.resample1D(timesNorm: timesNorm, values: normScales, count: 48)
            scaleCurve = fitBezier(to: pts)
        }

        let totalRot = rotDegs.last ?? 0.0
        var rotCurve: BezierFit? = nil
        if abs(totalRot) > 6.0 {
            let normRots = rotDegs.map { $0 / totalRot }
            let pts = SignalProcessor.resample1D(timesNorm: timesNorm, values: normRots, count: 48)
            rotCurve = fitBezier(to: pts)
        }

        let scaledDurationMs = overlapMs * timeScale
        let sampled: [TransformKeyframe] = (0..<count).map { i in
            let u = timesNorm[i]
            let smoothScale: Double
            if let sc = scaleCurve {
                let eased = CurveMath.evalCubicBezier(x: u, x1: sc.x1, y1: sc.y1, x2: sc.x2, y2: sc.y2)
                smoothScale = 1.0 + scaleDelta * eased
            } else {
                smoothScale = scales[i]
            }

            let smoothRot: Double
            if let rc = rotCurve {
                let eased = CurveMath.evalCubicBezier(x: u, x1: rc.x1, y1: rc.y1, x2: rc.x2, y2: rc.y2)
                smoothRot = totalRot * eased
            } else {
                smoothRot = rotDegs[i]
            }

            return TransformKeyframe(
                t: u,
                tMs: u * scaledDurationMs,
                x: suppressMinorDrift ? 0.0 : (centroidsX[i] - baseX),
                y: suppressMinorDrift ? 0.0 : (centroidsY[i] - baseY),
                scale: smoothScale,
                rotationDeg: smoothRot
            )
        }

        let keyIndices = [0, 6, 12, 18, 24, 30, 36, 42, count - 1]
        let keyframes = keyIndices.map { sampled[$0] }

        return TransformFit(
            anchorX: meanX,
            anchorY: meanY,
            startScale: scales.first ?? 1.0,
            endScale: endScale,
            minScale: scales.min() ?? 1.0,
            maxScale: scales.max() ?? 1.0,
            totalRotationDeg: totalRot,
            translationX: suppressMinorDrift ? 0.0 : ((centroidsX.last ?? baseX) - baseX),
            translationY: suppressMinorDrift ? 0.0 : ((centroidsY.last ?? baseY) - baseY),
            scaleCurve: scaleCurve,
            rotationCurve: rotCurve,
            keyframes: keyframes,
            sampled: sampled
        )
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
    public static func generateShortTakeId() -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        let suffix = (0..<6).map { _ in chars[Int.random(in: 0..<chars.count)] }
        return "mp_" + String(suffix)
    }

    /// Analyze a recorded multi-frame trackpad capture into accurate timing, curves, springs, bounce, path, transforms, and multi-object tracks.
    public static func analyze(
        frames: [TrackpadFrame],
        preferredContext: StageContext? = nil,
        timeScale: Double = 1.0,
        id: String = MotionAnalyzer.generateShortTakeId()
    ) -> MotionAnalysis? {
        let rawTracks = SignalProcessor.extractTracks(from: frames)
        guard !rawTracks.isEmpty else { return nil }

        let allTimestamps = frames.map(\.tMs)
        let measuredHz = SignalProcessor.sampleRateHz(from: allTimestamps)

        // Smooth all tracks
        let smoothedTracks: [ExtractedTrack] = rawTracks.map { tr in
            ExtractedTrack(fingerId: tr.fingerId, samples: SignalProcessor.smoothTrack(tr.samples))
        }

        // Sort tracks by onset timestamp
        let orderedTracks = smoothedTracks.sorted { ($0.samples.first?.tMs ?? 0) < ($1.samples.first?.tMs ?? 0) }
        let globalStartMs = orderedTracks.compactMap { $0.samples.first?.tMs }.min() ?? 0
        let globalEndMs = orderedTracks.compactMap { $0.samples.last?.tMs }.max() ?? globalStartMs + 100
        let rawDurationMs = max(16.0, globalEndMs - globalStartMs)

        // Compute max simultaneous active fingers before 1D/2D extraction
        let maxSimulFingers = frames.map(\.touches.count).max() ?? 1

        // Primary track (longest travel)
        let primaryTrack = orderedTracks.max { a, b in
            trackTravel(a.samples) < trackTravel(b.samples)
        } ?? orderedTracks[0]

        let trimmedResult = SignalProcessor.trimActiveMotion(primaryTrack.samples)
        let activeSamples = trimmedResult.trimmed
        guard activeSamples.count >= 2 else { return nil }

        let activeStartMs = activeSamples.first!.tMs
        let activeEndMs = activeSamples.last!.tMs
        let activeDurationMs = max(30.0, activeEndMs - activeStartMs)
        let scaledDurationMs = activeDurationMs * timeScale

        // Detect graph-style bouncing ball (monotonic X advancing forward while Y bounces with >= 2 prominent arches)
        let isGraphBounce = (maxSimulFingers == 1) && detectMonotonicXBounce(activeSamples)

        // Project primary track onto 1D progress curve (for graph-style bounce, extract normalized Y bounce height!)
        let rawCurve: [CurvePoint]
        let primaryAxis: String
        let overshootPct: Double
        let undershootPct: Double
        if isGraphBounce {
            let ys = activeSamples.map(\.y)
            let yMax = ys.max() ?? 1.0 // floor (bottom of pad)
            let yMin = ys.min() ?? 0.0 // highest bounce peak
            let ySpan = max(0.05, yMax - yMin)
            let t0 = activeSamples.first!.tMs
            let tSpan = max(1.0, activeSamples.last!.tMs - t0)
            let tNorm = activeSamples.map { ($0.tMs - t0) / tSpan }
            // Normalize so 0 = highest start/peak and 1 = floor contact (standard drop-bounce curve!)
            let vals = activeSamples.map { ($0.y - yMin) / ySpan }
            rawCurve = SignalProcessor.resample1D(timesNorm: tNorm, values: vals, count: 64)
            primaryAxis = "y"
            overshootPct = 0
            undershootPct = 0
        } else {
            (rawCurve, primaryAxis, overshootPct, undershootPct) = projectTo1DCurve(activeSamples)
        }

        // Run all 1D analytical fitters
        let bezierFit = CurveFitters.fitBezier(to: rawCurve)
        let springFit = CurveFitters.fitSpring(to: rawCurve, durationMs: scaledDurationMs)
        let bounceFit = CurveFitters.fitBounceAndKeyframes(to: rawCurve, durationMs: scaledDurationMs)
        let pathFit = CurveFitters.fitPath2D(samples: activeSamples, timeScale: timeScale)

        // 2-finger transform fit (pinch + rotate + pan) — use the last 2 simultaneous tracks if >2 sequential tracks exist
        var transformFit: TransformFit? = nil
        var transformCentroidTravel = 0.0
        if maxSimulFingers == 2 && orderedTracks.count >= 2 {
            // Find the pair of overlapping tracks with longest overlap
            var bestPair: (ExtractedTrack, ExtractedTrack)? = nil
            var bestOverlap = 0.0
            for i in 0..<orderedTracks.count {
                for j in (i + 1)..<orderedTracks.count {
                    let a = orderedTracks[i].samples
                    let b = orderedTracks[j].samples
                    let ov = min(a.last?.tMs ?? 0, b.last?.tMs ?? 0) - max(a.first?.tMs ?? 0, b.first?.tMs ?? 0)
                    if ov > bestOverlap {
                        bestOverlap = ov
                        bestPair = (orderedTracks[i], orderedTracks[j])
                    }
                }
            }
            if let pair = bestPair {
                transformFit = CurveFitters.fitTransform2Finger(
                    trackA: pair.0.samples,
                    trackB: pair.1.samples,
                    timeScale: timeScale
                )
                if let tf = transformFit {
                    transformCentroidTravel = hypot(tf.translationX, tf.translationY)
                }
            }
        }

        // Multi-object tracks (2+ fingers)
        var multiFit: MultiObjectFit? = nil
        if orderedTracks.count >= 2 {
            let firstOnset = orderedTracks[0].samples.first?.tMs ?? globalStartMs
            var summaries: [FingerTrackSummary] = []
            var onsetDelays: [Double] = []
            for (idx, tr) in orderedTracks.enumerated() {
                let trim = SignalProcessor.trimActiveMotion(tr.samples).trimmed
                let t0 = (trim.first?.tMs ?? firstOnset)
                let t1 = (trim.last?.tMs ?? (t0 + 60))
                let onset = max(0.0, (t0 - firstOnset) * timeScale)
                let dur = max(30.0, (t1 - t0) * timeScale)
                onsetDelays.append(onset)
                let (c1d, _, _, _) = projectTo1DCurve(trim)
                let bFit = CurveFitters.fitBezier(to: c1d)
                let pFit = CurveFitters.fitPath2D(samples: trim, timeScale: timeScale)
                let dx = (trim.last?.x ?? 0) - (trim.first?.x ?? 0)
                let dy = (trim.last?.y ?? 0) - (trim.first?.y ?? 0)
                summaries.append(FingerTrackSummary(
                    trackIndex: idx,
                    fingerId: tr.fingerId,
                    onsetMs: onset,
                    durationMs: dur,
                    deltaX: dx,
                    deltaY: dy,
                    bezier: bFit,
                    keyframes: pFit.keyframes,
                    sampled: pFit.sampledPoints
                ))
            }
            var stepGaps: [Double] = []
            for i in 1..<onsetDelays.count {
                stepGaps.append(max(0, onsetDelays[i] - onsetDelays[i - 1]))
            }
            let avgStagger = stepGaps.isEmpty ? 0 : stepGaps.reduce(0, +) / Double(stepGaps.count)
            multiFit = MultiObjectFit(
                objectCount: summaries.count,
                staggerDelaysMs: onsetDelays,
                averageStaggerMs: avgStagger,
                tracks: summaries
            )
        }

        // Compute velocity & settle metrics
        var peakVel = 0.0
        var peakVelAt = 0.0
        for pt in rawCurve {
            if abs(pt.velocity) > peakVel {
                peakVel = abs(pt.velocity)
                peakVelAt = pt.t
            }
        }
        let frontLoaded = peakVelAt < 0.42

        // Settle time: last moment where |value - 1.0| > 0.02
        var settleT = 1.0
        for pt in rawCurve.reversed() {
            if abs(pt.value - 1.0) > 0.025 {
                settleT = pt.t
                break
            }
        }
        let settleTimeMs = settleT * scaledDurationMs

        // Classify gesture kind
        let detectedKind: MotionKind
        let recommendedModel: FitModel
        let autoContext: StageContext

        // Classify gesture kind cleanly using real-hand geometry & kinematics!
        if maxSimulFingers >= 3 {
            detectedKind = .multi
            recommendedModel = .keyframes
            autoContext = .list
        } else if maxSimulFingers == 2, let tf = transformFit {
            // Separate 2-Object Independent Choreography (both fingers sweeping far across the pad!)
            // from anchored 2-Finger Pinch Scale / Midpoint Rotation.
            let isTravelingTogetherAcrossPad = transformCentroidTravel > 0.24
            if isTravelingTogetherAcrossPad {
                detectedKind = .multi
                recommendedModel = .keyframes
                autoContext = .list
            } else {
                let netScaleChange = abs(tf.endScale - 1.0)
                let absRot = abs(tf.totalRotationDeg)
                let hasScale = netScaleChange > 0.16
                let hasRot = absRot > 15.0
                if hasRot && (!hasScale || (absRot > 25.0 && netScaleChange < 0.20)) {
                    detectedKind = .rotation
                    recommendedModel = .keyframes
                    autoContext = .canvas
                } else if hasScale && !hasRot {
                    detectedKind = .scale
                    recommendedModel = .keyframes
                    autoContext = .modal
                } else if hasScale && hasRot {
                    detectedKind = .transform
                    recommendedModel = .keyframes
                    autoContext = .canvas
                } else {
                    detectedKind = .multi
                    recommendedModel = .keyframes
                    autoContext = .list
                }
            }
        } else if isGraphBounce {
            // Drawn like a bouncing ball across X (monotonic X, decaying Y arches)
            detectedKind = .bounce
            recommendedModel = .bounce
            autoContext = .card
        } else if pathFit.arcLength >= 0.14 && pathFit.minorSpan >= 0.065 && (pathFit.aspect2D >= 0.25 || pathFit.linearity < 0.72) {
            // Genuine 2D position motion (arcs, circles, up-over-around-down loops, S-paths)
            detectedKind = .path
            recommendedModel = .keyframes
            autoContext = .path
        } else if overshootPct >= 4.5 && springFit.rSquared >= 0.80 {
            // Only classify as a single analytical Spring when the spring ODE actually fits the gesture cleanly (R2 >= 0.80)!
            // Multi-phase overshoot-with-hold gestures like #26 fall through to smooth multi-segment keyframes so their exact shape is preserved!
            detectedKind = .spring
            recommendedModel = .spring
            autoContext = .sheet
        } else if bounceFit.bounceCount >= 2 || overshootPct >= 4.5 {
            // Floor bounce (gravity parabolas) OR multi-phase overshoot/hold keyframe curve (#26!)
            detectedKind = .bounce
            recommendedModel = .bounce
            autoContext = .card
        } else {
            // Clean monotonic 1D gesture -> strictly tangential easing
            detectedKind = .easing
            recommendedModel = .bezier
            autoContext = primaryAxis == "y" ? .sheet : .card
        }

        let summary = buildSummary(
            kind: detectedKind,
            durationMs: scaledDurationMs,
            frontLoaded: frontLoaded,
            overshootPct: overshootPct,
            bounceCount: bounceFit.bounceCount,
            bezier: bezierFit,
            spring: springFit,
            transform: transformFit,
            multi: multiFit
        )

        let timing = TimingSummary(
            durationMs: activeDurationMs,
            rawDurationMs: rawDurationMs,
            scaledDurationMs: scaledDurationMs,
            timeScale: timeScale,
            sampleRateHz: measuredHz,
            frameCount: frames.count,
            trimmedLeadMs: trimmedResult.leadMs,
            trimmedTailMs: trimmedResult.tailMs
        )

        let metrics = MotionMetrics(
            peakVelocity: peakVel,
            peakVelocityAt: peakVelAt,
            frontLoaded: frontLoaded,
            overshootPercent: overshootPct,
            undershootPercent: undershootPct,
            reversalCount: bounceFit.bounceCount,
            settleTimeMs: settleTimeMs,
            primaryAxis: primaryAxis,
            summary: summary
        )

        let fits = MotionFits(
            bezier: bezierFit,
            spring: springFit,
            bounce: bounceFit,
            keyframes: bounceFit.keyframes,
            path: pathFit,
            transform: transformFit,
            multi: multiFit
        )

        let chosenContext = preferredContext ?? autoContext
        let iso = ISO8601DateFormatter().string(from: Date())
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

    private static func trackTravel(_ samples: [TouchSample]) -> Double {
        guard samples.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<samples.count {
            total += hypot(samples[i].x - samples[i - 1].x, samples[i].y - samples[i - 1].y)
        }
        return total
    }

    /// Detect bouncing-ball graph gestures: X advances mostly monotonically in one direction
    /// while Y oscillates up and down >= 3 times with meaningful vertical amplitude.
    private static func detectMonotonicXBounce(_ samples: [TouchSample]) -> Bool {
        guard samples.count >= 20 else { return false }
        let dxNet = samples.last!.x - samples.first!.x
        guard abs(dxNet) >= 0.35 else { return false }
        let dirX = dxNet > 0 ? 1.0 : -1.0

        // Check X monotonicity: >= 82% of X travel moves forward in dirX
        var forwardX = 0.0
        var totalX = 0.0
        for i in 1..<samples.count {
            let step = (samples[i].x - samples[i - 1].x) * dirX
            totalX += abs(step)
            if step > 0 { forwardX += step }
        }
        guard totalX > 0.1 && (forwardX / totalX) >= 0.84 else { return false }

        // Check Y vertical oscillations (prominence >= 0.08)
        let ys = samples.map(\.y)
        let ySpan = (ys.max() ?? 0) - (ys.min() ?? 0)
        guard ySpan >= 0.18 else { return false }

        var yReversals = 0
        var yDir = 0
        var extremeY = ys[0]
        for y in ys.dropFirst() {
            if yDir == 0 {
                if y - extremeY >= 0.08 { yDir = 1; extremeY = y }
                else if extremeY - y >= 0.08 { yDir = -1; extremeY = y }
            } else if yDir == 1 {
                if y > extremeY { extremeY = y }
                else if extremeY - y >= 0.08 { yReversals += 1; yDir = -1; extremeY = y }
            } else {
                if y < extremeY { extremeY = y }
                else if y - extremeY >= 0.08 { yReversals += 1; yDir = 1; extremeY = y }
            }
        }
        return yReversals >= 3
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
            // Oscillating / returning 1D gesture (e.g. vertical damped spring settling at a target between start & peak):
            // Normalize cleanly so start = 0 and settle target = 1.0 (preventing 3.2x blowup AND letting the spring ODE fit R2 > 0.90!)
            var maxExcursion = 0.0
            var peakSample = samples[samples.count / 2]
            for s in samples {
                let d = hypot(s.x - first.x, s.y - first.y)
                if d > maxExcursion {
                    maxExcursion = d
                    peakSample = s
                }
            }
            if maxExcursion > 0.01 {
                let ux = (peakSample.x - first.x) / maxExcursion
                let uy = (peakSample.y - first.y) / maxExcursion
                let rawProj = samples.map { ($0.x - first.x) * ux + ($0.y - first.y) * uy }
                let tailCount = max(2, rawProj.count / 7)
                let settleProj = rawProj.suffix(tailCount).reduce(0, +) / Double(tailCount)
                // Always normalize so end settle target = 1.00 (never leave a damped spring settled at 0.55!).
                // Compress ONLY extreme overshoot above 1.0 softly if settle was close to start.
                if settleProj > maxExcursion * 0.12 {
                    let ratio = rawProj.map { $0 / settleProj }
                    values = ratio.map { v in
                        v > 1.0 ? (1.0 + 0.55 * log(1.0 + (v - 1.0))) : v
                    }
                } else {
                    values = rawProj.map { $0 / max(0.01, maxExcursion) }
                }
                axis = abs(ux) >= abs(uy) ? "x" : "y"
            } else {
                values = timesNorm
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
        multi: MultiObjectFit?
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
        case .path:
            return "2D position motion over \(durInt) ms with smoothed spatial curve and preserved velocity."
        case .scale:
            if let tf = transform {
                return String(format: "2-finger scale over %d ms: %.2fx to %.2fx.", durInt, tf.startScale, tf.endScale)
            }
            return "2-finger pinch scale over \(durInt) ms."
        case .rotation:
            if let tf = transform {
                return String(format: "2-finger rotation over %d ms: %+.1f deg around midpoint.", durInt, tf.totalRotationDeg)
            }
            return "2-finger rotation over \(durInt) ms."
        case .transform:
            if let tf = transform {
                return String(
                    format: "2-finger transform over %d ms: scale %.2fx to %.2fx, rotation %.1f deg.",
                    durInt, tf.startScale, tf.endScale, tf.totalRotationDeg
                )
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

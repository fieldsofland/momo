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
            let minDamp = max(2.2, 2.0 * omega0 * 0.14)
            let maxDamp = min(100.0, 2.0 * omega0 * 1.05)
            let damping = max(minDamp, min(maxDamp, p[1]))
            let v0 = max(-10.0, min(70.0, p[2]))
            var penalty = 0.0
            if p[0] < 45 || p[0] > 1100 { penalty += 0.05 * abs(p[0] - stiffness) }
            if p[1] < minDamp || p[1] > maxDamp { penalty += 0.1 * abs(p[1] - damping) }
            if p[2] < -10 || p[2] > 70 { penalty += 0.1 * abs(p[2] - v0) }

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
        let initVelGuess = curve.first.map { max(-2.0, min(40.0, $0.velocity / durationSec * 0.35)) } ?? 0.0

        let seeds: [[Double]] = [
            [baseK, baseC * 0.60, 0.0],
            [baseK * 1.4, baseC * 0.40, initVelGuess],
            [baseK * 0.8, baseC * 0.32, 0.0],
            [180.0, 12.0, 0.0],
            [320.0, 19.0, 0.0],
            [440.0, 26.0, 1.5],
            [260.0, 9.0, 42.0],
            [190.0, 7.5, 28.0]
        ]

        var bestParams = seeds[0]
        var bestCost = Double.infinity

        for seed in seeds {
            let res = CurveMath.nelderMead(
                initial: seed,
                step: [max(25.0, seed[0] * 0.25), max(2.5, seed[1] * 0.25), max(1.5, abs(seed[2]) * 0.25)],
                maxIterations: 260,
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
        let minDamp = max(2.2, 2.0 * omega0 * 0.14)
        let maxDamp = min(100.0, 2.0 * omega0 * 1.05)
        let damping = max(minDamp, min(maxDamp, bestParams[1]))
        let v0 = max(-10.0, min(70.0, bestParams[2]))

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
            // TRUE LIVING EXPONENTIAL MULTI-STAGE TANGENTIAL CUBIC-BÉZIER SPLITTING (#26):
            // Never create a dead-flat horizontal line! Place each turning anchor cleanly at the center
            // of its crest/trough and fit a STRICT tangential cubic-bezier (y1 = 0, y2 = 1) with full
            // exponential handle extremity (x1, x2 in [0.02, 0.98]) so motion stays perpetually alive!
            var anchorIndices: [Int] = [0]
            for idx in extremaIndices where idx > 2 && idx < curve.count - 3 {
                if let last = anchorIndices.last, abs(curve[idx].value - curve[last].value) >= 0.08 {
                    // Center the anchor across any broad crest/plateau within 0.015 of this extremum value
                    let vRef = curve[idx].value
                    var lo = idx
                    var hi = idx
                    while lo > last + 1 && abs(curve[lo - 1].value - vRef) <= 0.015 { lo -= 1 }
                    while hi < curve.count - 2 && abs(curve[hi + 1].value - vRef) <= 0.015 { hi += 1 }
                    anchorIndices.append((lo + hi) / 2)
                }
            }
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

                let segCurve: [CurvePoint] = (iA...iB).map { k in
                    let localT = (curve[k].t - a.t) / tSpan
                    let localV = abs(valDelta) > 1e-4 ? (curve[k].value - a.value) / valDelta : localT
                    return CurvePoint(t: localT, value: localV, velocity: curve[k].velocity)
                }
                let segResampled = SignalProcessor.resample1D(
                    timesNorm: segCurve.map(\.t),
                    values: segCurve.map(\.value),
                    count: 28
                )
                let sTs = segResampled.map(\.t)
                let sYs = segResampled.map(\.value)

                // Fit intense tangential cubic-bezier (y1 = 0, y2 = 1) with full [0.02, 0.98] handle extremity!
                let seeds: [[Double]] = [[0.22, 0.04], [0.94, 0.25], [0.65, 0.35], [0.85, 0.15]]
                var bestP = seeds[0]
                var bestErr = Double.infinity
                for seed in seeds {
                    let res = CurveMath.nelderMead(
                        initial: seed,
                        step: [0.16, 0.16],
                        maxIterations: 200,
                        tolerance: 1e-6
                    ) { p in
                        let x1 = max(0.02, min(0.98, p[0]))
                        let x2 = max(0.02, min(0.98, p[1]))
                        let pen = (abs(p[0] - x1) + abs(p[1] - x2)) * 4.0
                        var sumSq = 0.0
                        for i in 0..<sTs.count {
                            let pred = CurveMath.evalCubicBezier(x: sTs[i], x1: x1, y1: 0.0, x2: x2, y2: 1.0)
                            let d = pred - sYs[i]
                            sumSq += d * d
                        }
                        return sqrt(sumSq / Double(max(1, sTs.count))) + pen
                    }
                    if res.value < bestErr {
                        bestErr = res.value
                        bestP = res.params
                    }
                }
                let fx1 = max(0.02, min(0.98, bestP[0]))
                let fx2 = max(0.02, min(0.98, bestP[1]))

                let subSteps = 14
                for s in 0..<subSteps {
                    let u = Double(s) / Double(subSteps)
                    let eased = CurveMath.evalCubicBezier(x: u, x1: fx1, y1: 0.0, x2: fx2, y2: 1.0)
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
            rSquared: r2,
            isFloorBounce: isFloorBounceShape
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
        var arcTable: [Double] = [] // 33 cumulative arc-length samples over u in [0, 1]
        var length: Double = 0
    }

    /// Adaptive Schneider piecewise cubic-Bézier 2D path fitter with multi-scale cusp detection
    /// and exact arc-length monotone cubic Hermite timing s(t).
    public static func fitPath2D(
        samples: [TouchSample],
        rawSamples: [TouchSample]? = nil,
        timeScale: Double = 1.0
    ) -> PathFit {
        guard let first = samples.first, let last = samples.last, samples.count >= 2 else {
            let p = PathKeyframe2D(t: 0, tMs: 0, x: 0.5, y: 0.5, dx: 0, dy: 0, speed: 0)
            return PathFit(arcLength: 0, linearity: 1, maxPerpDeviation: 0, minorSpan: 0, aspect2D: 0, keyframes: [p], sampledPoints: [p], rawPoints: [p])
        }

        // Preserve existing smoothed PCA / classification metrics so 1D/2D classification stays 100% stable!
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

        // Use the unsmoothed primary-finger samples in the active window for spatial + timing fidelity
        let sourceSamples = (rawSamples != nil && rawSamples!.count >= 2) ? rawSamples! : samples
        let startT = sourceSamples.first!.tMs
        let endT = sourceSamples.last!.tMs
        let rawSpanMs = max(1.0, endT - startT)
        let durationMs = rawSpanMs * timeScale
        let durationSec = max(1e-4, durationMs / 1000.0)

        let rawPts: [Vec2] = sourceSamples.map { Vec2(x: $0.x, y: $0.y) }
        let rawTimesMs: [Double] = sourceSamples.map { $0.tMs - startT }
        let mCount = rawPts.count

        var cumArc = [Double](repeating: 0, count: mCount)
        for i in 1..<mCount {
            cumArc[i] = cumArc[i - 1] + (rawPts[i] - rawPts[i - 1]).length
        }
        let totalRawArc = max(1e-6, cumArc.last ?? 1e-6)

        func pointAtRawArc(_ target: Double) -> Vec2 {
            if target <= 0 { return rawPts[0] }
            if target >= totalRawArc { return rawPts[mCount - 1] }
            var lo = 0
            var hi = mCount - 1
            while hi - lo > 1 {
                let mid = (lo + hi) >> 1
                if cumArc[mid] <= target { lo = mid } else { hi = mid }
            }
            let seg = max(1e-9, cumArc[hi] - cumArc[lo])
            let f = (target - cumArc[lo]) / seg
            return rawPts[lo] + (rawPts[hi] - rawPts[lo]) * f
        }

        func turnAngleDeg(atArc s: Double, radius r: Double) -> Double {
            let pPrev = pointAtRawArc(max(0, s - r))
            let pCur = pointAtRawArc(s)
            let pNext = pointAtRawArc(min(totalRawArc, s + r))
            let v1 = pCur - pPrev
            let v2 = pNext - pCur
            let l1 = v1.length
            let l2 = v2.length
            guard l1 > 1e-5 && l2 > 1e-5 else { return 0 }
            let cosA = max(-1.0, min(1.0, v1.dot(v2) / (l1 * l2)))
            return acos(cosA) * 180.0 / Double.pi
        }

        // Step 1: Multi-scale cusp / physical edge impact detection on original arc length
        var impactIndices: [Int] = []
        if totalRawArc > 0.14 && mCount >= 8 {
            let radiusScale = min(1.0, totalRawArc / 0.60)
            let rNear = max(0.008, 0.02 * radiusScale)
            let rFar = max(0.030, 0.08 * radiusScale)
            let armLen = min(0.20, totalRawArc * 0.18)
            let clusterRadius = max(0.03, 0.08 * radiusScale)

            struct CuspCandidate {
                let idx: Int
                let arc: Double
                let score: Double
                let isEdge: Bool
                let edgeDist: Double
            }
            var candidates: [CuspCandidate] = []
            for i in 1..<(mCount - 1) {
                let s = cumArc[i]
                guard s >= armLen && (totalRawArc - s) >= armLen else { continue }
                let p = rawPts[i]
                let pArmIn = pointAtRawArc(s - armLen)
                let pArmOut = pointAtRawArc(s + armLen)
                // Require sustained incoming & outgoing arms (rejects tight smooth loops)
                guard (p - pArmIn).length >= armLen * 0.85 && (pArmOut - p).length >= armLen * 0.85 else { continue }

                let tNear = turnAngleDeg(atArc: s, radius: rNear)
                let tFar = turnAngleDeg(atArc: s, radius: rFar)

                let dLeft = p.x
                let dRight = 1.0 - p.x
                let dBot = p.y
                let dTop = 1.0 - p.y
                let minEdgeDist = min(min(dLeft, dRight), min(dBot, dTop))
                var isEdgeImpact = false
                if minEdgeDist <= 0.012 {
                    let pIn = pointAtRawArc(max(0, s - rFar))
                    let pOut = pointAtRawArc(min(totalRawArc, s + rFar))
                    if dLeft == minEdgeDist && pIn.x >= 0.025 && pOut.x >= 0.025 { isEdgeImpact = true }
                    else if dRight == minEdgeDist && pIn.x <= 0.975 && pOut.x <= 0.975 { isEdgeImpact = true }
                    else if dBot == minEdgeDist && pIn.y >= 0.025 && pOut.y >= 0.025 { isEdgeImpact = true }
                    else if dTop == minEdgeDist && pIn.y <= 0.975 && pOut.y <= 0.975 { isEdgeImpact = true }
                }

                let passInterior = (tNear >= 105.0 && tFar >= 140.0)
                let passEdge = isEdgeImpact && (tNear >= 70.0 && tFar >= 110.0)
                if passInterior || passEdge {
                    candidates.append(CuspCandidate(
                        idx: i,
                        arc: s,
                        score: tNear + tFar,
                        isEdge: passEdge,
                        edgeDist: minEdgeDist
                    ))
                }
            }

            // Cluster candidates within clusterRadius arc length
            var cIdx = 0
            while cIdx < candidates.count {
                var group = [candidates[cIdx]]
                var nextIdx = cIdx + 1
                while nextIdx < candidates.count && (candidates[nextIdx].arc - group.last!.arc) <= clusterRadius {
                    group.append(candidates[nextIdx])
                    nextIdx += 1
                }
                let edgeGroup = group.filter(\.isEdge)
                if !edgeGroup.isEmpty {
                    let minD = edgeGroup.map(\.edgeDist).min() ?? 0
                    let extremal = edgeGroup.filter { $0.edgeDist <= minD + 0.004 }
                    let midPick = extremal[extremal.count / 2]
                    impactIndices.append(midPick.idx)
                } else if let best = group.max(by: { $0.score < $1.score }) {
                    impactIndices.append(best.idx)
                }
                cIdx = nextIdx
            }
        }

        // Step 1.5: Zero-shrinkage Taubin Fairing (lambda = +0.50, mu = -0.53) inside each cusp-free run!
        // Removes fingertip wobble and lumpy curvature bumps while preserving 99%+ of loop radius & wave peaks.
        // Endpoints and confirmed bounce/edge impacts remain pinned exact; edge contacts snap crisply to the wall.
        var fairPts = rawPts
        var fairRunBounds: [Int] = [0] + impactIndices + [mCount - 1]
        fairRunBounds = Array(Set(fairRunBounds)).sorted()

        for impIdx in impactIndices {
            var p = fairPts[impIdx]
            if p.x <= 0.018 { p.x = 0.0 }
            else if p.x >= 0.982 { p.x = 1.0 }
            if p.y <= 0.018 { p.y = 0.0 }
            else if p.y >= 0.982 { p.y = 1.0 }
            fairPts[impIdx] = p
        }

        // Smooth away tiny < 0.045 last-80ms finger-lift hook at end of spiral (#24)
        if impactIndices.isEmpty && mCount >= 20 {
            let tailStartT = max(0, rawTimesMs[mCount - 1] - 85.0)
            if let tIdx = rawTimesMs.firstIndex(where: { $0 >= tailStartT }), tIdx >= 4, tIdx < mCount - 2 {
                let tailArc = cumArc[mCount - 1] - cumArc[tIdx]
                let vIn = fairPts[tIdx] - fairPts[max(0, tIdx - 4)]
                let vOut = fairPts[mCount - 1] - fairPts[tIdx]
                if tailArc < 0.055 && vIn.length > 0.01 && vOut.length > 0.004 {
                    let cosA = vIn.dot(vOut) / max(1e-6, vIn.length * vOut.length)
                    if cosA < 0.25 {
                        // Project trailing lift-hook smoothly onto gentle tangent continuation
                        let endP = fairPts[tIdx]
                        for k in (tIdx + 1)..<mCount {
                            fairPts[k] = endP
                        }
                    }
                }
            }
        }

        let taubinLambda = 0.50
        let taubinMu = -0.53
        for rIdx in 0..<(fairRunBounds.count - 1) {
            let a = fairRunBounds[rIdx]
            let b = fairRunBounds[rIdx + 1]
            guard b - a >= 5 else { continue }
            for _ in 0..<18 {
                var tmp = fairPts
                for i in (a + 1)..<b {
                    let avg = (fairPts[i - 1] + fairPts[i + 1]) * 0.5
                    tmp[i] = fairPts[i] + (avg - fairPts[i]) * taubinLambda
                }
                fairPts = tmp
                var tmp2 = fairPts
                for i in (a + 1)..<b {
                    let avg = (fairPts[i - 1] + fairPts[i + 1]) * 0.5
                    let nextP = fairPts[i] + (avg - fairPts[i]) * taubinMu
                    tmp2[i] = Vec2(x: max(0.0, min(1.0, nextP.x)), y: max(0.0, min(1.0, nextP.y)))
                }
                fairPts = tmp2
            }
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

        // Step 2: Adaptive Pen-Tool Schneider piecewise cubic-Bézier fitting on the Taubin-faired curve
        let errorTol = 0.017
        let rTan = min(0.045, totalFairArc * 0.14)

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

        func clampRayToUnitSquare(origin: Vec2, dir: Vec2, alpha: Double) -> Double {
            var a = alpha
            let eps = 1e-9
            if dir.x > eps { a = min(a, max(0, (1.0 - origin.x) / dir.x)) }
            else if dir.x < -eps { a = min(a, max(0, (0.0 - origin.x) / dir.x)) }
            if dir.y > eps { a = min(a, max(0, (1.0 - origin.y) / dir.y)) }
            else if dir.y < -eps { a = min(a, max(0, (0.0 - origin.y) / dir.y)) }
            return max(1e-5, a)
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
            if count <= 2 {
                let d = max(1e-5, (p3 - p0).length / 3.0)
                let a1 = clampRayToUnitSquare(origin: p0, dir: tLeft, alpha: d)
                let a2 = clampRayToUnitSquare(origin: p3, dir: Vec2(x: -tRight.x, y: -tRight.y), alpha: d)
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
            alphaL = clampRayToUnitSquare(origin: p0, dir: tLeft, alpha: min(maxHandle, max(1e-5, alphaL)))
            alphaR = clampRayToUnitSquare(origin: p3, dir: Vec2(x: -tRight.x, y: -tRight.y), alpha: min(maxHandle, max(1e-5, alphaR)))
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
                        let lo = nextU[k - 1]
                        let hi = min(1.0, nextU[k + 1])
                        nextU[k] = max(lo, min(hi, nextU[k]))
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
            if res.seg.maxError <= errorTol || (i1 - i0) <= 2 || depth >= 10 {
                return [res.seg]
            }
            let splitIdx = max(i0 + 1, min(i1 - 1, res.worstIdx))
            let tMid = estimateTangent(at: splitIdx, runStart: runStart, runEnd: runEnd)
            let leftSegs = fitRunRecursive(i0: i0, i1: splitIdx, tLeft: tLeft, tRight: tMid, runStart: runStart, runEnd: runEnd, depth: depth + 1)
            let rightSegs = fitRunRecursive(i0: splitIdx, i1: i1, tLeft: tMid, tRight: tRight, runStart: runStart, runEnd: runEnd, depth: depth + 1)
            return leftSegs + rightSegs
        }

        // Build cusp-bounded runs and fit + locally merge adjacent cubics within each run
        var runBounds: [Int] = [0] + impactIndices + [mCount - 1]
        runBounds = Array(Set(runBounds)).sorted()

        var allCubics: [FittedCubicInternal] = []
        for rIdx in 0..<(runBounds.count - 1) {
            let a = runBounds[rIdx]
            let b = runBounds[rIdx + 1]
            guard b > a else { continue }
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

        // Step 3: Build per-cubic arc-length lookup tables & map every raw sample to monotone fitted arc distance
        let lutSteps = 32
        var cubicStartArcs: [Double] = []
        var totalFittedArc = 0.0
        for idx in 0..<allCubics.count {
            var seg = allCubics[idx]
            var lut = [Double](repeating: 0, count: lutSteps + 1)
            var prevP = seg.p0
            for k in 1...lutSteps {
                let u = Double(k) / Double(lutSteps)
                let curP = evalCubic(seg.p0, seg.c1, seg.c2, seg.p3, u)
                lut[k] = lut[k - 1] + (curP - prevP).length
                prevP = curP
            }
            seg.arcTable = lut
            seg.length = lut.last ?? 0
            cubicStartArcs.append(totalFittedArc)
            totalFittedArc += seg.length
            allCubics[idx] = seg
        }
        let safeFittedArc = max(1e-6, totalFittedArc)

        func arcInSegment(_ seg: FittedCubicInternal, atU u: Double) -> Double {
            let clamped = max(0.0, min(1.0, u))
            let scaled = clamped * Double(lutSteps)
            let i0 = min(lutSteps, max(0, Int(floor(scaled))))
            let i1 = min(lutSteps, i0 + 1)
            let f = scaled - Double(i0)
            return seg.arcTable[i0] + (seg.arcTable[i1] - seg.arcTable[i0]) * f
        }

        func evalPathAtArc(_ targetS: Double) -> Vec2 {
            guard !allCubics.isEmpty else { return rawPts[0] }
            let clampedS = max(0.0, min(totalFittedArc, targetS))
            // Binary search cubic segment
            var lo = 0
            var hi = allCubics.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) >> 1
                if cubicStartArcs[mid] <= clampedS { lo = mid } else { hi = mid - 1 }
            }
            let seg = allCubics[lo]
            let localS = max(0.0, min(seg.length, clampedS - cubicStartArcs[lo]))
            if seg.length <= 1e-9 { return seg.p0 }
            // Binary search LUT inside segment
            var aLo = 0
            var aHi = lutSteps
            while aHi - aLo > 1 {
                let mid = (aLo + aHi) >> 1
                if seg.arcTable[mid] <= localS { aLo = mid } else { aHi = mid }
            }
            let cellSpan = max(1e-9, seg.arcTable[aHi] - seg.arcTable[aLo])
            let f = (localS - seg.arcTable[aLo]) / cellSpan
            let u = (Double(aLo) + f) / Double(lutSteps)
            return evalCubic(seg.p0, seg.c1, seg.c2, seg.p3, u)
        }

        // Map every raw sample i to its exact ordered fitted arc distance
        var sampleArc = [Double](repeating: 0, count: mCount)
        for (segIdx, seg) in allCubics.enumerated() {
            let baseArc = cubicStartArcs[segIdx]
            let count = seg.endIdx - seg.startIdx + 1
            for k in 0..<count {
                sampleArc[seg.startIdx + k] = baseArc + arcInSegment(seg, atU: seg.uParams[k])
            }
        }
        sampleArc[0] = 0.0
        for i in 1..<mCount {
            if sampleArc[i] < sampleArc[i - 1] { sampleArc[i] = sampleArc[i - 1] }
        }
        sampleArc[mCount - 1] = totalFittedArc

        // Step 4: Smooth s(t) with symmetric triangular kernel (±24 ms) separately per inter-impact span
        // using odd reflection around span endpoints to preserve exact impact timestamps & arc positions!
        var smoothArc = sampleArc
        let impactSet = Set(impactIndices)
        for rIdx in 0..<(runBounds.count - 1) {
            let a = runBounds[rIdx]
            let b = runBounds[rIdx + 1]
            guard b - a >= 2 else { continue }
            let tA = rawTimesMs[a]
            let tB = rawTimesMs[b]
            let sA = sampleArc[a]
            let sB = sampleArc[b]
            let spanMs = max(1.0, tB - tA)

            func sampleSpanArc(atLocalMs tQuery: Double) -> Double {
                // Odd reflection across endpoints tA and tB preserves exact contact times & positions!
                if tQuery < tA {
                    let dt = tA - tQuery
                    let mirrored = min(tB, tA + dt)
                    return 2.0 * sA - sampleSpanArcDirect(mirrored)
                } else if tQuery > tB {
                    let dt = tQuery - tB
                    let mirrored = max(tA, tB - dt)
                    return 2.0 * sB - sampleSpanArcDirect(mirrored)
                }
                return sampleSpanArcDirect(tQuery)
            }

            func sampleSpanArcDirect(_ tQuery: Double) -> Double {
                if tQuery <= tA { return sA }
                if tQuery >= tB { return sB }
                var lo = a
                var hi = b
                while hi - lo > 1 {
                    let mid = (lo + hi) >> 1
                    if rawTimesMs[mid] <= tQuery { lo = mid } else { hi = mid }
                }
                let dt = max(1e-6, rawTimesMs[hi] - rawTimesMs[lo])
                let f = (tQuery - rawTimesMs[lo]) / dt
                return sampleArc[lo] + (sampleArc[hi] - sampleArc[lo]) * f
            }

            let halfWin = min(75.0, spanMs * 0.42)
            let offsets: [Double] = [-75, -50, -25, 0, 25, 50, 75].map { $0 * (halfWin / 75.0) }
            let weights: [Double] = [0.5, 1.5, 3.0, 4.0, 3.0, 1.5, 0.5]
            let wSum = weights.reduce(0, +)

            for i in (a + 1)..<b {
                var acc = 0.0
                for k in 0..<offsets.count {
                    acc += weights[k] * sampleSpanArc(atLocalMs: rawTimesMs[i] + offsets[k])
                }
                smoothArc[i] = max(sA, min(sB, acc / wSum))
            }
            smoothArc[a] = sA
            smoothArc[b] = sB
            for i in (a + 1)...b {
                if smoothArc[i] < smoothArc[i - 1] { smoothArc[i] = smoothArc[i - 1] }
            }
        }

        // Build clean macro motion-designer speed-graph knots (~90 ms spacing + exact impact anchors!)
        // Removes glass-friction fingertip tremor while preserving macro rhythm, pauses, and duration!
        struct RawKnot {
            let t: Double // 0..1
            let s: Double // 0..1 normalized fitted arc
            let isImpact: Bool
        }
        var rawKnots: [RawKnot] = []
        func evalSmoothArcNorm(atRawMs tMs: Double) -> Double {
            if tMs <= 0 { return 0.0 }
            if tMs >= rawSpanMs { return 1.0 }
            var lo = 0
            var hi = mCount - 1
            while hi - lo > 1 {
                let mid = (lo + hi) >> 1
                if rawTimesMs[mid] <= tMs { lo = mid } else { hi = mid }
            }
            let dt = max(1e-6, rawTimesMs[hi] - rawTimesMs[lo])
            let f = (tMs - rawTimesMs[lo]) / dt
            return (smoothArc[lo] + (smoothArc[hi] - smoothArc[lo]) * f) / safeFittedArc
        }

        for rIdx in 0..<(runBounds.count - 1) {
            let a = runBounds[rIdx]
            let b = runBounds[rIdx + 1]
            let tA = rawTimesMs[a]
            let tB = rawTimesMs[b]
            let spanMs = max(0.0, tB - tA)
            let steps = max(2, min(14, Int(round(spanMs / 92.0))))
            for k in 0..<steps {
                let tk = tA + (Double(k) / Double(steps)) * spanMs
                let sNorm = (k == 0) ? (smoothArc[a] / safeFittedArc) : evalSmoothArcNorm(atRawMs: tk)
                let isImp = (k == 0) && impactSet.contains(a)
                rawKnots.append(RawKnot(t: tk / rawSpanMs, s: sNorm, isImpact: isImp))
            }
        }
        rawKnots.append(RawKnot(t: 1.0, s: 1.0, isImpact: false))

        // Enforce strictly increasing t and non-decreasing s
        var cleanKnots: [RawKnot] = []
        for k in rawKnots {
            if let prev = cleanKnots.last {
                if k.t <= prev.t + 1e-5 {
                    if k.isImpact {
                        cleanKnots[cleanKnots.count - 1] = RawKnot(t: prev.t, s: max(prev.s, k.s), isImpact: true)
                    }
                    continue
                }
                cleanKnots.append(RawKnot(t: k.t, s: max(prev.s, k.s), isImpact: k.isImpact))
            } else {
                cleanKnots.append(k)
            }
        }
        if cleanKnots.count < 2 {
            cleanKnots = [RawKnot(t: 0, s: 0, isImpact: false), RawKnot(t: 1, s: 1, isImpact: false)]
        }

        // Compute monotone cubic Hermite derivatives + Bounce Speed Carry-Through!
        // Fingers accidentally brake right before reversing on glass; at confirmed impacts, carry energetic
        // approach/departure speed right through the contact so bounces feel snappy and alive!
        let kCount = cleanKnots.count
        var secants = [Double](repeating: 0, count: max(1, kCount - 1))
        for i in 0..<(kCount - 1) {
            let dt = max(1e-6, cleanKnots[i + 1].t - cleanKnots[i].t)
            secants[i] = max(0.0, (cleanKnots[i + 1].s - cleanKnots[i].s) / dt)
        }
        var tangents = [Double](repeating: 0, count: kCount)
        tangents[0] = secants[0]
        tangents[kCount - 1] = secants[kCount - 2]
        for i in 1..<(kCount - 1) {
            let d0 = secants[i - 1]
            let d1 = secants[i]
            if cleanKnots[i].isImpact {
                // Carry speed energetically through the impact: pull from approach & departure secants!
                let approach = max(d0, i >= 2 ? secants[i - 2] : d0)
                let depart = max(d1, i + 1 < secants.count ? secants[i + 1] : d1)
                let carry = 0.5 * (approach + depart)
                tangents[i] = max(0.25, min(3.0 * min(max(0.15, d0), max(0.15, d1)), carry))
            } else if d0 <= 1e-4 || d1 <= 1e-4 {
                tangents[i] = 0.0
            } else {
                tangents[i] = (2.0 * d0 * d1) / (d0 + d1)
            }
        }
        // Fritsch-Carlson monotonicity safeguard
        for i in 0..<(kCount - 1) {
            let dk = secants[i]
            if dk <= 1e-6 {
                tangents[i] = 0
                tangents[i + 1] = 0
            } else {
                let alpha = tangents[i] / dk
                let beta = tangents[i + 1] / dk
                let r2 = alpha * alpha + beta * beta
                if r2 > 9.0 {
                    let tau = 3.0 / sqrt(r2)
                    tangents[i] = tau * alpha * dk
                    tangents[i + 1] = tau * beta * dk
                }
            }
        }

        let timingKnots: [PathTimingKnot] = (0..<kCount).map { i in
            PathTimingKnot(
                t: cleanKnots[i].t,
                tMs: cleanKnots[i].t * durationMs,
                s: cleanKnots[i].s,
                dsdt: tangents[i],
                isImpact: cleanKnots[i].isImpact
            )
        }

        func evalTiming(atT tNorm: Double) -> (sNorm: Double, dsdtNorm: Double) {
            let t = max(0.0, min(1.0, tNorm))
            var lo = 0
            var hi = kCount - 1
            while hi - lo > 1 {
                let mid = (lo + hi) >> 1
                if cleanKnots[mid].t <= t { lo = mid } else { hi = mid }
            }
            let h = max(1e-7, cleanKnots[hi].t - cleanKnots[lo].t)
            let u = max(0.0, min(1.0, (t - cleanKnots[lo].t) / h))
            let u2 = u * u
            let u3 = u2 * u
            let s0 = cleanKnots[lo].s
            let s1 = cleanKnots[hi].s
            let m0 = tangents[lo]
            let m1 = tangents[hi]

            let h00 = 2.0 * u3 - 3.0 * u2 + 1.0
            let h10 = u3 - 2.0 * u2 + u
            let h01 = -2.0 * u3 + 3.0 * u2
            let h11 = u3 - u2
            let sVal = max(0.0, min(1.0, h00 * s0 + h10 * h * m0 + h01 * s1 + h11 * h * m1))

            let dh00 = 6.0 * u2 - 6.0 * u
            let dh10 = 3.0 * u2 - 4.0 * u + 1.0
            let dh01 = -6.0 * u2 + 6.0 * u
            let dh11 = 3.0 * u2 - 2.0 * u
            let dsdt = max(0.0, (dh00 * s0 + dh01 * s1) / h + dh10 * m0 + dh11 * m1)
            return (sVal, dsdt)
        }

        // Step 5: Build paired 64-sample rawPoints & sampledPoints on the exact same time grid
        let sampleCount = 64
        var rawPoints: [PathKeyframe2D] = []
        var smoothedPoints: [PathKeyframe2D] = []
        rawPoints.reserveCapacity(sampleCount)
        smoothedPoints.reserveCapacity(sampleCount)

        let rawStartPos = rawPts[0]
        let fitStartPos = evalPathAtArc(0)

        for i in 0..<sampleCount {
            let u = Double(i) / Double(sampleCount - 1)
            let targetMs = startT + u * rawSpanMs
            let rp = interpolateSample(sourceSamples, atMs: targetMs)
            rawPoints.append(PathKeyframe2D(
                t: u,
                tMs: u * durationMs,
                x: rp.x,
                y: rp.y,
                dx: rp.x - rawStartPos.x,
                dy: rp.y - rawStartPos.y,
                speed: 0
            ))

            let (sNorm, dsdtNorm) = evalTiming(atT: u)
            let fp = evalPathAtArc(sNorm * totalFittedArc)
            let speedPerSec = (dsdtNorm * totalFittedArc) / durationSec
            smoothedPoints.append(PathKeyframe2D(
                t: u,
                tMs: u * durationMs,
                x: fp.x,
                y: fp.y,
                dx: fp.x - fitStartPos.x,
                dy: fp.y - fitStartPos.y,
                speed: speedPerSec
            ))
        }

        // Populate scalar arc-speed on rawPoints too
        let dtUniform = durationSec / Double(sampleCount - 1)
        for i in 0..<sampleCount {
            let spd: Double
            if i == 0 {
                spd = hypot(rawPoints[1].x - rawPoints[0].x, rawPoints[1].y - rawPoints[0].y) / dtUniform
            } else if i == sampleCount - 1 {
                spd = hypot(rawPoints[i].x - rawPoints[i - 1].x, rawPoints[i].y - rawPoints[i - 1].y) / dtUniform
            } else {
                let dIn = hypot(rawPoints[i].x - rawPoints[i - 1].x, rawPoints[i].y - rawPoints[i - 1].y)
                let dOut = hypot(rawPoints[i + 1].x - rawPoints[i].x, rawPoints[i + 1].y - rawPoints[i].y)
                spd = 0.5 * (dIn + dOut) / dtUniform
            }
            let r = rawPoints[i]
            rawPoints[i] = PathKeyframe2D(t: r.t, tMs: r.tMs, x: r.x, y: r.y, dx: r.dx, dy: r.dy, speed: spd)
        }

        // Timestamp-aware keyframes (preserving exact impact times + timing-accurate position error <= 0.010)
        var denseTimePoints: [PathKeyframe2D] = smoothedPoints
        var forcedT: [Double] = [0.0, 1.0]
        var impactTimesMs: [Double] = []
        for idx in impactIndices {
            let tNorm = rawTimesMs[idx] / rawSpanMs
            forcedT.append(tNorm)
            impactTimesMs.append(tNorm * durationMs)
            let (sNorm, dsdtNorm) = evalTiming(atT: tNorm)
            let fp = evalPathAtArc(sNorm * totalFittedArc)
            denseTimePoints.append(PathKeyframe2D(
                t: tNorm,
                tMs: tNorm * durationMs,
                x: fp.x,
                y: fp.y,
                dx: fp.x - fitStartPos.x,
                dy: fp.y - fitStartPos.y,
                speed: (dsdtNorm * totalFittedArc) / durationSec
            ))
        }
        denseTimePoints.sort { $0.t < $1.t }
        // Deduplicate near-identical timestamps
        var orderedDense: [PathKeyframe2D] = []
        for pt in denseTimePoints {
            if let last = orderedDense.last, abs(pt.t - last.t) < 1e-4 {
                continue
            }
            orderedDense.append(pt)
        }

        let kfIndices = rdpTimePosition2D(points: orderedDense, start: 0, end: orderedDense.count - 1, epsilon: 0.012)
        var kfIdxSet = Set(kfIndices)
        for impT in forcedT {
            if let nearest = orderedDense.indices.min(by: { abs(orderedDense[$0].t - impT) < abs(orderedDense[$1].t - impT) }) {
                kfIdxSet.insert(nearest)
            }
        }
        let keyframes = kfIdxSet.sorted().map { orderedDense[$0] }

        // Export public CubicBezierSegment2D array & SVG cubic path string
        var exportedCubics: [CubicBezierSegment2D] = []
        var svgParts: [String] = []
        for (idx, seg) in allCubics.enumerated() {
            let startA = cubicStartArcs[idx]
            exportedCubics.append(CubicBezierSegment2D(
                p0x: seg.p0.x, p0y: seg.p0.y,
                c1x: seg.c1.x, c1y: seg.c1.y,
                c2x: seg.c2.x, c2y: seg.c2.y,
                p3x: seg.p3.x, p3y: seg.p3.y,
                startArc: startA,
                endArc: startA + seg.length
            ))
            if idx == 0 {
                svgParts.append(String(format: "M %.4f %.4f", seg.p0.x, seg.p0.y))
            }
            svgParts.append(String(
                format: "C %.4f %.4f %.4f %.4f %.4f %.4f",
                seg.c1.x, seg.c1.y, seg.c2.x, seg.c2.y, seg.p3.x, seg.p3.y
            ))
        }
        let maxSpatialError = allCubics.map(\.maxError).max() ?? 0.0

        return PathFit(
            arcLength: totalRawArc,
            fittedArcLength: totalFittedArc,
            linearity: linearity,
            maxPerpDeviation: maxPerp,
            minorSpan: minorSpan,
            aspect2D: aspect2D,
            maxSpatialError: maxSpatialError,
            svgPath: svgParts.joined(separator: " "),
            cubicSegments: exportedCubics,
            timingKnots: timingKnots,
            impactTimesMs: impactTimesMs,
            keyframes: keyframes,
            sampledPoints: smoothedPoints,
            rawPoints: rawPoints
        )
    }

    /// Time-aware 2D keyframe reduction: measures true position error at each point's timestamp (never erases timing on straight lines!)
    private static func rdpTimePosition2D(points: [PathKeyframe2D], start: Int, end: Int, epsilon: Double) -> [Int] {
        guard end > start + 1 else { return [start, end] }
        let a = points[start]
        let b = points[end]
        let tSpan = max(1e-7, b.t - a.t)
        var maxErr = 0.0
        var maxIdx = start
        for i in (start + 1)..<end {
            let p = points[i]
            let f = (p.t - a.t) / tSpan
            let ix = a.x + (b.x - a.x) * f
            let iy = a.y + (b.y - a.y) * f
            let err = hypot(p.x - ix, p.y - iy)
            if err > maxErr {
                maxErr = err
                maxIdx = i
            }
        }
        if maxErr > epsilon {
            let left = rdpTimePosition2D(points: points, start: start, end: maxIdx, epsilon: epsilon)
            let right = rdpTimePosition2D(points: points, start: maxIdx, end: end, epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [start, end]
        }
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
        return "mo_" + String(suffix)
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

        // Compute max simultaneous active fingers before 1D/2D extraction
        let maxSimulFingers = frames.map(\.touches.count).max() ?? 1

        // Stitch sequential 1-finger strokes when finger briefly lifts at a trackpad edge/wall (#22)
        // (gap <= 300ms and lift-to-land distance <= 0.14) so ricochets stay one continuous motion!
        var effectiveRawTracks = rawTracks.sorted { ($0.samples.first?.tMs ?? 0) < ($1.samples.first?.tMs ?? 0) }
        if maxSimulFingers == 1 && effectiveRawTracks.count >= 2 {
            var stitched: [ExtractedTrack] = [effectiveRawTracks[0]]
            for nextTr in effectiveRawTracks.dropFirst() {
                if let prevLast = stitched.last?.samples.last,
                   let nextFirst = nextTr.samples.first {
                    let gapMs = nextFirst.tMs - prevLast.tMs
                    let dist = hypot(nextFirst.x - prevLast.x, nextFirst.y - prevLast.y)
                    if gapMs >= 0 && gapMs <= 300.0 && dist <= 0.14 {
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

        // Smooth all tracks
        let smoothedTracks: [ExtractedTrack] = effectiveRawTracks.map { tr in
            ExtractedTrack(fingerId: tr.fingerId, samples: SignalProcessor.smoothTrack(tr.samples))
        }

        // Sort tracks by onset timestamp
        let orderedTracks = smoothedTracks.sorted { ($0.samples.first?.tMs ?? 0) < ($1.samples.first?.tMs ?? 0) }
        let globalStartMs = orderedTracks.compactMap { $0.samples.first?.tMs }.min() ?? 0
        let globalEndMs = orderedTracks.compactMap { $0.samples.last?.tMs }.max() ?? globalStartMs + 100
        let rawDurationMs = max(16.0, globalEndMs - globalStartMs)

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
        let rawPrimaryTrack = effectiveRawTracks.first(where: { $0.fingerId == primaryTrack.fingerId })?.samples ?? activeSamples
        let rawActiveSamples = rawPrimaryTrack.filter { $0.tMs >= activeStartMs - 1e-6 && $0.tMs <= activeEndMs + 1e-6 }
        let pathFit = CurveFitters.fitPath2D(
            samples: activeSamples,
            rawSamples: rawActiveSamples.count >= 2 ? rawActiveSamples : activeSamples,
            timeScale: timeScale
        )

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
                        max(-2.0, min(5.0, v))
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

import Foundation

// MARK: - Cubic-Bezier Parsing & Description

/// Four cubic-bezier control values with endpoints (0,0) and (1,1).
public struct BezierControlPoints: Sendable, Equatable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    /// Widest overshoot accepted from code, pasteboards, or numeric fields.
    public static let yRange: ClosedRange<Double> = -5.0...5.0

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    /// CSS requires x1 and x2 inside [0, 1]; y may overshoot.
    public var isValid: Bool {
        [x1, y1, x2, y2].allSatisfy(\.isFinite)
            && (0.0...1.0).contains(x1) && (0.0...1.0).contains(x2)
            && Self.yRange.contains(y1) && Self.yRange.contains(y2)
    }

    /// Parse any common spelling of a cubic-bezier found in a codebase:
    /// `cubic-bezier(0.22, 1, 0.36, 1)`, `0.22, 1, 0.36, 1`, `[0.22, 1, 0.36, 1]`, `Easing.bezier(...)`,
    /// `.timingCurve(..., duration: 0.3)`, a full CSS transition declaration, or a CSS easing keyword.
    public static func parse(_ text: String) -> BezierControlPoints? {
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ";\"'`")))
        let lower = trimmed.lowercased()

        switch lower {
        case "linear": return BezierControlPoints(x1: 0, y1: 0, x2: 1, y2: 1)
        case "ease": return BezierControlPoints(x1: 0.25, y1: 0.1, x2: 0.25, y2: 1)
        case "ease-in": return BezierControlPoints(x1: 0.42, y1: 0, x2: 1, y2: 1)
        case "ease-out": return BezierControlPoints(x1: 0, y1: 0, x2: 0.58, y2: 1)
        case "ease-in-out": return BezierControlPoints(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
        default: break
        }

        // Named call anywhere in the text, so a whole CSS declaration or Swift modifier can be pasted as-is
        for marker in ["bezier(", "timingcurve("] {
            if let open = lower.range(of: marker) {
                let body = lower[open.upperBound...]
                let args = body.prefix { $0 != ")" }
                return controlPoints(from: String(args), allowsTrailingArguments: true)
            }
        }

        // Otherwise the whole string has to be a bare list of four numbers
        var bare = lower
        if let first = bare.first, let last = bare.last, (first == "[" && last == "]") || (first == "(" && last == ")") {
            bare = String(bare.dropFirst().dropLast())
        }
        return controlPoints(from: bare, allowsTrailingArguments: false)
    }

    private static func controlPoints(from list: String, allowsTrailingArguments: Bool) -> BezierControlPoints? {
        let parts = list
            .split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map(String.init)
        guard parts.count == 4 || (allowsTrailingArguments && parts.count > 4) else { return nil }
        let values = parts.prefix(4).compactMap(Double.init)
        guard values.count == 4 else { return nil }
        let points = BezierControlPoints(x1: values[0], y1: values[1], x2: values[2], y2: values[3])
        return points.isValid ? points : nil
    }

    /// Easing family shown in prompt chips, read from the curve shape itself.
    public var family: String {
        var lowest = 0.0
        var highest = 1.0
        for i in 1..<100 {
            let v = CurveMath.evalCubicBezier(x: Double(i) / 100.0, x1: x1, y1: y1, x2: x2, y2: y2)
            lowest = min(lowest, v)
            highest = max(highest, v)
        }
        if highest > 1.005 { return "Overshoot Out" }
        if lowest < -0.005 { return "Anticipate In" }
        if abs(x1 - y1) < 0.005 && abs(x2 - y2) < 0.005 { return "Linear" }

        // Average speed over the first and last tenth of the duration (1.0 == linear)
        let launch = CurveMath.evalCubicBezier(x: 0.1, x1: x1, y1: y1, x2: x2, y2: y2) * 10.0
        let landing = (1.0 - CurveMath.evalCubicBezier(x: 0.9, x1: x1, y1: y1, x2: x2, y2: y2)) * 10.0
        if launch < 0.85 && landing < 0.85 { return "Ease In-Out" }
        return launch < landing ? "Ease In" : "Ease Out"
    }

    /// `cubic-bezier(...)` that never rounds away imported precision (e.g. `0.165`).
    public var css: String {
        let values = [x1, y1, x2, y2]
        let fitsTwoDecimals = values.allSatisfy { abs($0 * 100 - ($0 * 100).rounded()) < 1e-6 }
        let text = values.map { raw -> String in
            let v = raw == 0 ? 0.0 : raw
            if fitsTwoDecimals {
                return String(format: "%.2f", abs(v) < 0.005 ? 0.0 : v)
            }
            var s = String(format: "%.4f", v)
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
            return s == "-0" ? "0" : s
        }
        return "cubic-bezier(\(text.joined(separator: ", ")))"
    }

    public var fit: BezierFit {
        BezierFit(x1: x1, y1: y1, x2: x2, y2: y2, family: family, rmse: 0, rSquared: 1.0, css: css)
    }
}

// MARK: - Spring Physics Conversion

/// Physical spring parameters, convertible from SwiftUI `response`/`dampingFraction` and `duration`/`bounce`.
public struct SpringPhysics: Sendable, Equatable {
    public var mass: Double
    public var stiffness: Double
    public var damping: Double
    public var initialVelocity: Double

    public init(mass: Double = 1.0, stiffness: Double, damping: Double, initialVelocity: Double = 0.0) {
        self.mass = mass
        self.stiffness = stiffness
        self.damping = damping
        self.initialVelocity = initialVelocity
    }

    public init(_ fit: SpringFit) {
        self.init(mass: fit.mass, stiffness: fit.stiffness, damping: fit.damping, initialVelocity: fit.initialVelocity)
    }

    /// SwiftUI `.spring(response:dampingFraction:)`, response in seconds.
    public init(response: Double, dampingFraction: Double, mass: Double = 1.0, initialVelocity: Double = 0.0) {
        let omega = 2.0 * Double.pi / response
        self.init(
            mass: mass,
            stiffness: mass * omega * omega,
            damping: 2.0 * dampingFraction * omega * mass,
            initialVelocity: initialVelocity
        )
    }

    /// SwiftUI `.spring(duration:bounce:)`, duration in seconds. Bounce is valid in (-1, 1).
    /// Positive bounce maps to `1 - bounce`, negative bounce to `1 / (1 + bounce)`, matching `SwiftUI.Spring`.
    public init(duration: Double, bounce: Double, mass: Double = 1.0, initialVelocity: Double = 0.0) {
        let fraction = bounce >= 0 ? 1.0 - bounce : 1.0 / (1.0 + bounce)
        self.init(response: duration, dampingFraction: fraction, mass: mass, initialVelocity: initialVelocity)
    }

    public var dampingRatio: Double { damping / (2.0 * sqrt(stiffness * mass)) }
    public var response: Double { 2.0 * Double.pi * sqrt(mass / stiffness) }
    public var bounce: Double { dampingRatio <= 1.0 ? 1.0 - dampingRatio : 1.0 / dampingRatio - 1.0 }

    /// Bounds accepted from imported code. They match the range `CurveMath.evalSpring` evaluates without clamping.
    public var isValid: Bool {
        [mass, stiffness, damping, initialVelocity].allSatisfy(\.isFinite)
            && (0.05...100.0).contains(mass)
            && (1.0...20_000.0).contains(stiffness)
            && (0.1...2_000.0).contains(damping)
            && (-1_000.0...1_000.0).contains(initialVelocity)
    }

    public func value(atSec t: Double) -> Double {
        CurveMath.evalSpring(tSec: t, mass: mass, stiffness: stiffness, damping: damping, initialVelocity: initialVelocity)
    }

    /// Time after which the spring stays within `tolerance` of its target (default 0.5% of travel), capped at 20 s.
    public func settleDurationMs(tolerance: Double = 0.005) -> Double {
        let safe: SpringPhysics
        if isValid {
            safe = self
        } else {
            safe = SpringPhysics(
                mass: mass.isFinite ? max(0.05, min(100.0, mass)) : 1.0,
                stiffness: stiffness.isFinite ? max(1.0, min(20_000.0, stiffness)) : 360.0,
                damping: damping.isFinite ? max(0.1, min(2_000.0, damping)) : 28.0,
                initialVelocity: initialVelocity.isFinite ? max(-1_000.0, min(1_000.0, initialVelocity)) : 0.0
            )
        }
        let omega = sqrt(safe.stiffness / safe.mass)
        let zeta = safe.dampingRatio
        let slowestDecay = zeta <= 1.0 ? zeta * omega : omega / (zeta + sqrt(max(0.0, zeta * zeta - 1.0)))
        guard slowestDecay.isFinite, slowestDecay > 1e-9 else { return 20_000.0 }
        // Upper bound where the decay envelope is guaranteed below tolerance, then scan back to the last crossing
        let horizon = min(20.0, (log(1.0 / tolerance) + log(1.0 + abs(safe.initialVelocity) / omega) + 4.0) / slowestDecay)
        guard horizon.isFinite, horizon > 0 else { return 20_000.0 }
        let step = horizon / 4000.0
        var t = horizon
        while t > step, abs(safe.value(atSec: t) - 1.0) <= tolerance {
            t -= step
        }
        return min(horizon, t + step) * 1000.0
    }

    public var fit: SpringFit {
        SpringFit(
            mass: mass,
            stiffness: stiffness,
            damping: damping,
            initialVelocity: initialVelocity,
            dampingRatio: dampingRatio,
            response: response,
            bounce: bounce,
            rmse: 0,
            rSquared: 1.0
        )
    }
}

// MARK: - Preset Factories

public extension MotionPreset {
    /// `durationMs` defaults to `nil` so easing curves stay modular and duration-free unless explicitly pinned.
    static func easing(
        id: String = "",
        name: String,
        points: BezierControlPoints,
        durationMs: Double? = nil,
        source: String? = nil,
        notes: String? = nil
    ) -> MotionPreset {
        MotionPreset(
            id: id,
            name: name,
            family: points.family,
            model: .bezier,
            durationMs: durationMs,
            bezier: points.fit,
            source: source,
            notes: notes
        )
    }

    /// `durationMs` defaults to the computed settle time.
    static func spring(
        id: String = "",
        name: String,
        physics: SpringPhysics,
        durationMs: Double? = nil,
        source: String? = nil,
        notes: String? = nil
    ) -> MotionPreset {
        MotionPreset(
            id: id,
            name: name,
            family: "Spring",
            model: .spring,
            durationMs: durationMs ?? physics.settleDurationMs().rounded(),
            spring: physics.fit,
            source: source,
            notes: notes
        )
    }
}

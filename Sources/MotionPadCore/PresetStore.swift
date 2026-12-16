import Foundation

public struct MotionPreset: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let family: String
    public let model: FitModel
    public let durationMs: Double
    public let bezier: BezierFit?
    public let spring: SpringFit?
    public let isBuiltIn: Bool

    public init(
        id: String,
        name: String,
        family: String,
        model: FitModel,
        durationMs: Double,
        bezier: BezierFit? = nil,
        spring: SpringFit? = nil,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.family = family
        self.model = model
        self.durationMs = durationMs
        self.bezier = bezier
        self.spring = spring
        self.isBuiltIn = isBuiltIn
    }

    /// Convert preset into a full MotionAnalysis so it previews, graphs, and pastes JSON identically to a captured take.
    public func toAnalysis(context: StageContext = .card) -> MotionAnalysis {
        let durSec = max(0.08, durationMs / 1000.0)
        let bFit = bezier ?? BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, rmse: 0, rSquared: 1.0)
        let sFit = spring ?? SpringFit(
            mass: 1.0,
            stiffness: 360,
            damping: 28,
            initialVelocity: 0,
            dampingRatio: 28.0 / (2.0 * sqrt(360.0)),
            response: (2.0 * Double.pi) / sqrt(360.0),
            bounce: max(-0.5, min(0.85, 1.0 - 28.0 / (2.0 * sqrt(360.0)))),
            rmse: 0,
            rSquared: 1.0
        )

        let steps = 64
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

        let bounceFit = CurveFitters.fitBounceAndKeyframes(to: points, durationMs: durationMs)
        let timing = TimingSummary(
            durationMs: durationMs,
            rawDurationMs: durationMs,
            scaledDurationMs: durationMs,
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
        if model == .spring {
            summary = "\(name) (\(family)) / \(Int(round(durationMs))) ms / stiffness \(Int(round(sFit.stiffness))), damping \(Int(round(sFit.damping)))"
        } else {
            summary = "\(name) (\(family)) / \(Int(round(durationMs))) ms / \(bFit.css)"
        }

        let metrics = MotionMetrics(
            peakVelocity: peakVel,
            peakVelocityAt: peakAt,
            frontLoaded: peakAt < 0.42,
            overshootPercent: overshootPct,
            undershootPercent: 0,
            reversalCount: bounceFit.bounceCount,
            settleTimeMs: durationMs,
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
        let snippets = CodeGenerator.generate(kind: kind, model: model, timing: timing, fits: fits)

        return MotionAnalysis(
            id: id,
            createdAt: ISO8601DateFormatter().string(from: Date()),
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
}

public struct PresetStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let url = fileURL {
            self.fileURL = url
        } else {
            self.fileURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".motionpad/presets.json")
        }
    }

    public static let builtInPresets: [MotionPreset] = [
        MotionPreset(
            id: "preset_swift_out",
            name: "Swift Out",
            family: "Ease Out",
            model: .bezier,
            durationMs: 280,
            bezier: BezierFit(x1: 0.22, y1: 1.00, x2: 0.36, y2: 1.00, rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_smooth_out",
            name: "Smooth Out",
            family: "Ease Out",
            model: .bezier,
            durationMs: 340,
            bezier: BezierFit(x1: 0.25, y1: 1.00, x2: 0.50, y2: 1.00, rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_silk_inout",
            name: "Silk In-Out",
            family: "Ease In-Out",
            model: .bezier,
            durationMs: 420,
            bezier: BezierFit(x1: 0.65, y1: 0.00, x2: 0.35, y2: 1.00, rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_exit_in",
            name: "Exit In",
            family: "Ease In",
            model: .bezier,
            durationMs: 220,
            bezier: BezierFit(x1: 0.55, y1: 0.00, x2: 0.85, y2: 0.15, rmse: 0, rSquared: 1.0),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_crisp_spring",
            name: "Crisp Spring",
            family: "Spring",
            model: .spring,
            durationMs: 400,
            spring: SpringFit(
                mass: 1.0,
                stiffness: 380,
                damping: 29,
                initialVelocity: 0,
                dampingRatio: 29.0 / (2.0 * sqrt(380.0)),
                response: (2.0 * Double.pi) / sqrt(380.0),
                bounce: 1.0 - 29.0 / (2.0 * sqrt(380.0)),
                rmse: 0,
                rSquared: 1.0
            ),
            isBuiltIn: true
        ),
        MotionPreset(
            id: "preset_soft_bounce",
            name: "Soft Bounce",
            family: "Spring",
            model: .spring,
            durationMs: 520,
            spring: SpringFit(
                mass: 1.0,
                stiffness: 280,
                damping: 17.5,
                initialVelocity: 0,
                dampingRatio: 17.5 / (2.0 * sqrt(280.0)),
                response: (2.0 * Double.pi) / sqrt(280.0),
                bounce: 1.0 - 17.5 / (2.0 * sqrt(280.0)),
                rmse: 0,
                rSquared: 1.0
            ),
            isBuiltIn: true
        )
    ]

    public func loadUserPresets() -> [MotionPreset] {
        guard let data = try? Data(contentsOf: fileURL),
              let presets = try? JSONDecoder().decode([MotionPreset].self, from: data) else {
            return []
        }
        return presets
    }

    public func allPresets() -> [MotionPreset] {
        Self.builtInPresets + loadUserPresets()
    }

    public func saveUserPreset(_ preset: MotionPreset) throws {
        var existing = loadUserPresets().filter { $0.id != preset.id }
        existing.insert(preset, at: 0)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(existing)
        try data.write(to: fileURL, options: .atomic)
    }

    public func deleteUserPreset(id: String) throws {
        let remaining = loadUserPresets().filter { $0.id != id }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(remaining)
        try data.write(to: fileURL, options: .atomic)
    }
}

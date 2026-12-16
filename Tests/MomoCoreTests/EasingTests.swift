import XCTest
@testable import MomoCore

final class EasingTests: XCTestCase {
    func testRestingFlicksKeepMonotoneTimeAndOneSpeedPeak() {
        for source in [
            BezierFit(x1: 0.17, y1: 0, x2: 0.24, y2: 1, rmse: 0, rSquared: 1),
            BezierFit(x1: 0.78, y1: 0, x2: 0.86, y2: 1, rmse: 0, rSquared: 1),
            BezierFit(x1: 0.80, y1: 0, x2: 0.18, y2: 1, rmse: 0, rSquared: 1)
        ] {
            let input = samples { source.value(at: $0) }
            let fit = CurveFitters.fitBezier(to: input)
            assertSafeTimeAxis(fit)
            XCTAssertEqual(fit, CurveFitters.fitBezier(to: input))
            XCTAssertEqual(fit.y1, 0)
            XCTAssertEqual(fit.y2, 1)
            XCTAssertGreaterThan(fit.rSquared, 0.998)
            XCTAssertLessThan(fit.value(at: 0.00001) / 0.00001, 0.003)
            XCTAssertLessThan((1 - fit.value(at: 0.99999)) / 0.00001, 0.003)

            let grid = (0...200).map { fit.value(at: Double($0) / 200) }
            let speeds = zip(grid, grid.dropFirst()).map { ($1 - $0) * 200 }
            XCTAssertTrue(speeds.allSatisfy { $0.isFinite && $0 >= 0 })
            let peak = speeds.indices.max { speeds[$0] < speeds[$1] }!
            XCTAssertTrue(zip(speeds.prefix(peak), speeds.dropFirst().prefix(peak)).allSatisfy { $0 <= $1 })
            XCTAssertTrue(zip(speeds.dropFirst(peak), speeds.dropFirst(peak + 1)).allSatisfy { $0 >= $1 })
        }
    }

    func testInstantLaunchAndMovingExitKeepFiniteSignedSpeeds() {
        let launch = CurveFitters.fitBezier(to: samples { t in
            CurveMath.evalCubicBezier(x: t, x1: 0.25, y1: 1, x2: 0.50, y2: 1)
        })
        assertSafeTimeAxis(launch)
        XCTAssertEqual(launch.family, "Ease Out")
        XCTAssertEqual(launch.y1 / launch.x1, 4, accuracy: 0.7)
        XCTAssertEqual(launch.y2, 1)
        XCTAssertLessThan(launch.rmse, 0.01)

        let exit = CurveFitters.fitBezier(to: samples { t in
            CurveMath.evalCubicBezier(x: t, x1: 0.50, y1: 0, x2: 0.75, y2: 0)
        })
        assertSafeTimeAxis(exit)
        XCTAssertEqual(exit.family, "Ease In")
        XCTAssertEqual((1 - exit.y2) / (1 - exit.x2), 4, accuracy: 0.7)
        XCTAssertEqual(exit.y1, 0)
        XCTAssertLessThan(exit.rmse, 0.01)
    }

    func testIsolatedSpikesAndUnusableVelocitiesDoNotInventAReversal() {
        let fit = CurveFitters.fitBezier(to: (0...96).map { i in
            let t = Double(i) / 96
            var value = t * t * (3 - 2 * t)
            if i == 1 { value -= 0.13 }
            if i == 94 { value += 0.10 }
            return CurvePoint(t: t, value: value, velocity: .infinity)
        })
        assertSafeTimeAxis(fit)
        XCTAssertEqual(fit.y1, 0)
        XCTAssertEqual(fit.y2, 1)
        XCTAssertTrue((0...100).allSatisfy { (0...1).contains(fit.value(at: Double($0) / 100)) })
        let empty = CurveFitters.fitBezier(to: [CurvePoint(t: .nan, value: .infinity, velocity: 0)])
        assertSafeTimeAxis(empty)
        XCTAssertEqual(empty.value(at: 0.5), 0.5, accuracy: 1e-12)
    }

    func testSustainedAnticipationAndOvershootHaveOnlyOneTurn() {
        for (source, family) in [
            (BezierFit(x1: 0.23, y1: -0.32, x2: 0.54, y2: 1, rmse: 0, rSquared: 1), "Anticipation"),
            (BezierFit(x1: 0.20, y1: 1.72, x2: 0.68, y2: 1, rmse: 0, rSquared: 1), "Overshoot Out"),
            (BezierFit(x1: 0.28, y1: 0, x2: 0.70, y2: 1.55, rmse: 0, rSquared: 1), "Overshoot Out")
        ] {
            let fit = CurveFitters.fitBezier(to: samples { source.value(at: $0) })
            assertSafeTimeAxis(fit)
            XCTAssertEqual(fit.family, family)
            XCTAssertLessThan(fit.rmse, 0.018)
            if source.y1 == 0 { XCTAssertEqual(fit.y1, 0) }
            if source.y2 == 1 { XCTAssertEqual(fit.y2, 1) }

            let values = (0...200).map { fit.value(at: Double($0) / 200) }
            let signs = zip(values, values.dropFirst()).map { $1 > $0 }
            XCTAssertEqual(zip(signs, signs.dropFirst()).filter { $0 != $1 }.count, 1)
        }
    }

    func testBezierInversionHandlesFlatLegacyTimeTangentsAndDecodesStoredCSS() throws {
        let json = #"{"x1":1,"y1":0,"x2":0,"y2":1,"family":"Ease In-Out","rmse":0,"rSquared":1,"css":"cubic-bezier(1.00, 0.00, 0.00, 1.00)"}"#
        let fit = try JSONDecoder().decode(BezierFit.self, from: Data(json.utf8))
        XCTAssertEqual(fit.css, "cubic-bezier(1.00, 0.00, 0.00, 1.00)")
        for u in [0.001, 0.1, 0.49, 0.499, 0.5, 0.501, 0.51, 0.9, 0.999] {
            let x = 0.5 + 4 * pow(u - 0.5, 3)
            let y = u * u * (3 - 2 * u)
            XCTAssertEqual(fit.value(at: x), y, accuracy: 1e-9)
        }
        let x = 1e-12
        let u = pow(x, 1.0 / 3)
        XCTAssertEqual(CurveMath.evalCubicBezier(x: x, x1: 0, y1: 1, x2: 0, y2: 1),
                       1 - pow(1 - u, 3), accuracy: 1e-12)
    }

    func testAfterEffectsPreservesEndpointVelocityAndInfluence() throws {
        let source = try XCTUnwrap(PresetStore.builtInPresets.first).toAnalysis()
        let curve = BezierFit(x1: 0.25, y1: -0.25, x2: 0.60, y2: 0.80, rmse: 0, rSquared: 1)
        let fits = MotionFits(bezier: curve, spring: source.fits.spring, bounce: source.fits.bounce,
                              keyframes: [], path: nil, transform: nil, multi: nil)
        let export = CodeGenerator.generate(kind: .easing, model: .bezier, timing: source.timing, fits: fits)
        XCTAssertTrue(export.css.contains(curve.css))
        XCTAssertTrue(export.afterEffects.contains("prop.keyTime(2) - prop.keyTime(1)"))
        XCTAssertTrue(export.afterEffects.contains("KeyframeEase(rate * -1.000000, 25.0)"))
        XCTAssertTrue(export.afterEffects.contains("KeyframeEase(rate * 0.500000, 40.0)"))
        XCTAssertTrue(export.afterEffects.contains("KeyframeInterpolationType.BEZIER"))
    }

    func testTransformUsesTimestampInterpolationAndExactFittedScale() {
        let frames = [
            TransformKeyframe(t: 0, tMs: 0, x: 0, y: 0, scale: 1, rotationDeg: 0),
            TransformKeyframe(t: 0.5, tMs: 25, x: 0.06, y: -0.06, scale: 1.10, rotationDeg: 90),
            TransformKeyframe(t: 1, tMs: 100, x: 0.09, y: 0, scale: 2.45, rotationDeg: 450)
        ]
        let scaleCurve = BezierFit(x1: 0.36, y1: 0, x2: 0.64, y2: 1, rmse: 0, rSquared: 1)
        let transform = TransformFit(anchorX: 0.5, anchorY: 0.5, startScale: 1, endScale: 2.45, minScale: 1,
                                     maxScale: 2.45, totalRotationDeg: 450, translationX: 0.09, translationY: 0,
                                     scaleCurve: scaleCurve, rotationCurve: nil, keyframes: frames, sampled: [])
        let state = transform.sample(at: 0.5)
        XCTAssertEqual(state.tMs, 50)
        XCTAssertEqual(state.x, 0.07, accuracy: 1e-12)
        XCTAssertEqual(state.y, -0.04, accuracy: 1e-12)
        XCTAssertEqual(state.rotationDeg, 210, accuracy: 1e-12)
        XCTAssertEqual(state.scale, 1.725, accuracy: 1e-12)
        XCTAssertEqual(transform.sample(at: 1).scale, 2.45, accuracy: 1e-12)
    }

    func testAgentJSONUsesSelectedScalarModelAndKeepsSpringLaunchVelocity() throws {
        let preset = try XCTUnwrap(PresetStore.builtInPresets.first).toAnalysis()
        let source = preset.fits
        let spring = SpringFit(mass: 1, stiffness: 300, damping: 15, initialVelocity: -2.34567,
                               dampingRatio: 0.4, response: 0.36, bounce: 0.6, rmse: 0, rSquared: 1)
        let bounce = BounceFit(bounceCount: 2, peakOvershoot: 0, keyframes: source.bounce.keyframes,
                               cssLinear: source.bounce.cssLinear, rmse: 0, rSquared: 1)
        let scalar = [Keyframe1D(t: 0.25, tMs: 100, value: 1.21, velocity: 1)]
        let fits = MotionFits(bezier: source.bezier, spring: spring, bounce: bounce, keyframes: scalar,
                              path: nil, transform: nil, multi: nil)
        let easing = analysis(from: preset, kind: .easing, model: .keyframes, fits: fits)
        let generalized = try payload(of: easing)
        XCTAssertTrue(easing.promptReference.contains("Keyframe Motion"))
        XCTAssertNil(generalized["cssLinear"])
        let keyframes = try XCTUnwrap(generalized["keyframes"] as? [[String: Double]])
        XCTAssertEqual(keyframes.first?["value"], 1.21)

        let springTake = analysis(from: preset, kind: .spring, model: .spring, fits: fits)
        let springPayload = try XCTUnwrap(try payload(of: springTake)["spring"] as? [String: Double])
        XCTAssertEqual(springPayload["initialVelocity"], -2.34567)
        XCTAssertTrue(springTake.promptReference.contains("initialVelocity=-2.35"))

        let floor = analysis(from: preset, kind: .bounce, model: .bounce, fits: fits)
        XCTAssertTrue(floor.promptReference.contains("Floor Bounce"))
        XCTAssertFalse(floor.promptReference.contains("linear("))
        XCTAssertEqual(try payload(of: floor)["isFloorBounce"] as? Bool, true)
    }

    func testAgentJSONKeepsTransformChannelsAndIndividualTrackTiming() throws {
        let preset = try XCTUnwrap(PresetStore.builtInPresets.first).toAnalysis()
        let source = preset.fits
        let frame = TransformKeyframe(t: 1, tMs: 270, x: 0.1, y: 0, scale: 2.45, rotationDeg: -35)
        let transform = TransformFit(anchorX: 0.5, anchorY: 0.5, startScale: 1, endScale: 2.45,
                                     minScale: 1, maxScale: 2.45, totalRotationDeg: -35, translationX: 0.1,
                                     translationY: 0, scaleCurve: source.bezier, rotationCurve: nil,
                                     keyframes: [frame], sampled: [])
        let track = FingerTrackSummary(trackIndex: 1, fingerId: 3, onsetMs: 84, durationMs: 180,
                                       deltaX: -0.2, deltaY: 0.1, bezier: source.bezier, keyframes: [], sampled: [])
        let multi = MultiObjectFit(objectCount: 1, staggerDelaysMs: [84], averageStaggerMs: 84, tracks: [track])
        let fits = MotionFits(bezier: source.bezier, spring: source.spring, bounce: source.bounce,
                              keyframes: [], path: nil, transform: transform, multi: multi)
        let kinds: [MotionKind] = [.scale, .rotation, .transform]
        for kind in kinds {
            let json = try payload(of: analysis(from: preset, kind: kind, model: .keyframes, fits: fits))
            XCTAssertNil(json["keyframes"])
            let channels = try XCTUnwrap(json["transform"] as? [String: Any])
            XCTAssertEqual(channels["scale"] as? [Double], [1, 2.45])
            XCTAssertEqual(channels["rotationDeg"] as? Double, -35)
            XCTAssertEqual(channels["scaleBezier"] as? [Double], source.bezier.controlPoints)
            XCTAssertNil(channels["rotationBezier"])
        }
        let json = try payload(of: analysis(from: preset, kind: .multi, model: .keyframes, fits: fits))
        XCTAssertNil(json["keyframes"])
        let multiPayload = try XCTUnwrap(json["multi"] as? [String: Any])
        let tracks = try XCTUnwrap(multiPayload["tracks"] as? [[String: Any]])
        XCTAssertEqual(tracks.first?["onsetMs"] as? Double, 84)
        XCTAssertEqual(tracks.first?["durationMs"] as? Double, 180)
        XCTAssertEqual(tracks.first?["delta"] as? [Double], [-0.2, 0.1])
    }

    private func analysis(from preset: MotionAnalysis, kind: MotionKind, model: FitModel, fits: MotionFits) -> MotionAnalysis {
        MotionAnalysis(id: preset.id, createdAt: preset.createdAt, detectedKind: kind, recommendedModel: .bezier,
                       selectedModel: model, context: preset.context, timing: preset.timing, metrics: preset.metrics,
                       rawCurve: preset.rawCurve, fits: fits, snippets: preset.snippets)
    }

    private func payload(of analysis: MotionAnalysis) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(analysis.compactAgentJSON.utf8)) as? [String: Any])
    }

    private func samples(_ value: (Double) -> Double) -> [CurvePoint] {
        (0...96).map {
            let t = Double($0) / 96
            return CurvePoint(t: t, value: value(t), velocity: 0)
        }
    }

    private func assertSafeTimeAxis(_ fit: BezierFit, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(fit.x1, 0, file: file, line: line)
        XCTAssertGreaterThan(fit.x2, 0, file: file, line: line)
        XCTAssertLessThan(fit.x1, 1, file: file, line: line)
        let rates = (0...200).map { i -> Double in
            let t = Double(i) / 200, u = 1 - t
            return 3 * (fit.x1 * u * u + 2 * (fit.x2 - fit.x1) * t * u + (1 - fit.x2) * t * t)
        }
        XCTAssertTrue(rates.allSatisfy { $0 > 0 }, file: file, line: line)
        if fit.x1 >= fit.x2 {
            XCTAssertGreaterThanOrEqual(rates.min() ?? 0, 0.22, file: file, line: line)
        }
        XCTAssertLessThan(fit.x2, 1, file: file, line: line)
        for coordinate in [fit.x1, fit.y1, fit.x2, fit.y2] {
            XCTAssertEqual(coordinate * 100, (coordinate * 100).rounded(), accuracy: 1e-10, file: file, line: line)
        }
    }
}

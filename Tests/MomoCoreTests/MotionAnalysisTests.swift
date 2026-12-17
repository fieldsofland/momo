import XCTest
@testable import MomoCore

final class MotionAnalysisTests: XCTestCase {
    func testEaseOutSwipeTimingAndBezierFit() throws {
        // Generate synthetic 120 Hz ease-out swipe over exactly 320 ms
        let durationMs = 320.0
        let count = 40
        var frames: [TrackpadFrame] = []
        for i in 0..<count {
            let u = Double(i) / Double(count - 1)
            let tMs = u * durationMs
            let eased = CurveMath.evalCubicBezier(x: u, x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0)
            let x = 0.15 + eased * 0.70
            let sample = TouchSample(id: 1, tMs: tMs, x: x, y: 0.5)
            frames.append(TrackpadFrame(tMs: tMs, touches: [sample]))
        }

        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .easing)
        XCTAssertEqual(analysis.timing.rawDurationMs, durationMs, accuracy: 2.0)
        XCTAssertGreaterThan(analysis.timing.sampleRateHz, 100.0)
        XCTAssertGreaterThan(analysis.fits.bezier.rSquared, 0.96)
        XCTAssertTrue(analysis.metrics.frontLoaded)
        XCTAssertTrue(analysis.snippets.css.contains("cubic-bezier("))
    }

    func testSpringOvershootDetectionAndFit() throws {
        let durationMs = 460.0
        let count = 56
        var frames: [TrackpadFrame] = []
        for i in 0..<count {
            let u = Double(i) / Double(count - 1)
            let tMs = u * durationMs
            let val = CurveMath.evalSpring(tSec: tMs / 1000.0, mass: 1.0, stiffness: 320.0, damping: 16.0, initialVelocity: 0.0)
            let x = 0.15 + val * 0.55
            frames.append(TrackpadFrame(tMs: tMs, touches: [TouchSample(id: 1, tMs: tMs, x: x, y: 0.5)]))
        }

        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertTrue(analysis.detectedKind == .spring || analysis.detectedKind == .bounce)
        XCTAssertGreaterThan(analysis.metrics.overshootPercent, 8.0)
        XCTAssertGreaterThan(analysis.fits.spring.rSquared, 0.95)
    }

    func testTwoFingerPinchAndRotationNormalizedAroundMidpoint() throws {
        let durationMs = 400.0
        let count = 48
        var frames: [TrackpadFrame] = []
        let centerX = 0.52
        let centerY = 0.48

        for i in 0..<count {
            let u = Double(i) / Double(count - 1)
            let tMs = u * durationMs
            // Slight realistic hand wobble (< 0.015) around midpoint while zooming 1.0x -> 1.8x and rotating 45 deg
            let wobbleX = 0.01 * sin(u * Double.pi * 2.0)
            let wobbleY = 0.01 * cos(u * Double.pi * 2.0)
            let radius = 0.10 * (1.0 + 0.8 * u)
            let angle = (45.0 * u) * Double.pi / 180.0

            let ax = centerX + wobbleX - radius * cos(angle)
            let ay = centerY + wobbleY - radius * sin(angle)
            let bx = centerX + wobbleX + radius * cos(angle)
            let by = centerY + wobbleY + radius * sin(angle)

            frames.append(TrackpadFrame(tMs: tMs, touches: [
                TouchSample(id: 10, tMs: tMs, x: ax, y: ay),
                TouchSample(id: 11, tMs: tMs, x: bx, y: by)
            ]))
        }

        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .transform)
        let tf = try XCTUnwrap(analysis.fits.transform)
        XCTAssertEqual(tf.anchorX, centerX, accuracy: 0.03)
        XCTAssertEqual(tf.anchorY, centerY, accuracy: 0.03)
        XCTAssertEqual(tf.endScale, 1.41, accuracy: 0.12)
        XCTAssertEqual(tf.totalRotationDeg, 45.0, accuracy: 4.0)
        // Minor midpoint hand wobble should be normalized away
        XCTAssertEqual(tf.translationX, 0.0, accuracy: 0.001)
        XCTAssertEqual(tf.translationY, 0.0, accuracy: 0.001)
    }

    func testMultiFingerStaggerChoreography() throws {
        // 3 fingers rolling down with 60 ms stagger onset each
        var frames: [TrackpadFrame] = []
        let staggers = [0.0, 60.0, 120.0]
        for step in 0..<50 {
            let tMs = Double(step) * 8.0
            var touches: [TouchSample] = []
            for (idx, onset) in staggers.enumerated() {
                if tMs >= onset && tMs <= onset + 220.0 {
                    let localU = (tMs - onset) / 220.0
                    let x = 0.15 + localU * 0.65
                    let y = 0.25 + Double(idx) * 0.25
                    touches.append(TouchSample(id: 100 + idx, tMs: tMs, x: x, y: y))
                }
            }
            if !touches.isEmpty {
                frames.append(TrackpadFrame(tMs: tMs, touches: touches))
            }
        }

        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .multi)
        let multi = try XCTUnwrap(analysis.fits.multi)
        XCTAssertEqual(multi.objectCount, 3)
        XCTAssertEqual(multi.averageStaggerMs, 60.0, accuracy: 18.0)
    }

    func testMCPServerInitializeAndToolsList() throws {
        let server = MCPServer { _, _ in
            throw NSError(domain: "test", code: 1)
        }

        let initResp = try XCTUnwrap(server.handleMessageLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}"#))
        XCTAssertTrue(initResp.contains("momo"))

        let listResp = try XCTUnwrap(server.handleMessageLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        XCTAssertTrue(listResp.contains("record_motion"))
        XCTAssertTrue(listResp.contains("analyze_motion"))
        XCTAssertTrue(listResp.contains("list_takes"))
        XCTAssertTrue(listResp.contains("get_take"))
    }

    func testTangentialEasingRejectsNoisyMicroOvershootAndPresetsConvertCleanly() throws {
        // Slightly noisy ease-out swipe with tiny 2% jitter — should stay cleanly tangential (y2 == 1.0, y1 <= 1.0, Ease Out)
        let durationMs = 300.0
        let count = 40
        var frames: [TrackpadFrame] = []
        for i in 0..<count {
            let u = Double(i) / Double(count - 1)
            let tMs = u * durationMs
            let base = CurveMath.evalCubicBezier(x: u, x1: 0.25, y1: 1.0, x2: 0.50, y2: 1.0)
            let jitter = (i == count - 4) ? 0.018 : 0.0
            let x = 0.15 + (base + jitter) * 0.65
            frames.append(TrackpadFrame(tMs: tMs, touches: [TouchSample(id: 1, tMs: tMs, x: x, y: 0.5)]))
        }

        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.fits.bezier.family, "Ease Out")
        XCTAssertEqual(analysis.fits.bezier.y2, 1.0, accuracy: 0.001)
        XCTAssertLessThanOrEqual(analysis.fits.bezier.y1, 1.0)
        XCTAssertTrue(analysis.compactAgentJSON.contains("cubicBezier"))

        // Built-in presets convert cleanly to compact agent JSON
        let preset = try XCTUnwrap(PresetStore.builtInPresets.first)
        let presetAnalysis = preset.toAnalysis()
        XCTAssertEqual(presetAnalysis.fits.bezier.family, "Ease Out")
        XCTAssertTrue(presetAnalysis.compactAgentJSON.contains("cubic-bezier"))
    }

    func testFloorBounceRecognizedAsBounceKeyframesNotEasing() throws {
        // Classic floor-bounce (0 -> 1.0 -> 0.65 -> 1.0 -> 0.86 -> 1.0) with ZERO overshoot > 1.0
        let stops: [(Double, Double)] = [
            (0.00, 0.00),
            (0.36, 1.00),
            (0.56, 0.64),
            (0.76, 1.00),
            (0.88, 0.86),
            (1.00, 1.00)
        ]
        let durationMs = 520.0
        let count = 64
        var frames: [TrackpadFrame] = []
        for i in 0..<count {
            let u = Double(i) / Double(count - 1)
            let tMs = u * durationMs
            // Piecewise smooth interpolation between bounce stops
            var val = 0.0
            for j in 0..<(stops.count - 1) {
                if u >= stops[j].0 && u <= stops[j + 1].0 {
                    let frac = (u - stops[j].0) / max(1e-6, stops[j + 1].0 - stops[j].0)
                    val = stops[j].1 + (stops[j + 1].1 - stops[j].1) * frac
                    break
                }
            }
            let x = 0.15 + val * 0.65
            frames.append(TrackpadFrame(tMs: tMs, touches: [TouchSample(id: 1, tMs: tMs, x: x, y: 0.5)]))
        }

        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .bounce)
        XCTAssertEqual(analysis.recommendedModel, .bounce)
        XCTAssertEqual(analysis.fits.bounce.bounceCount, 4)
        XCTAssertTrue(analysis.compactAgentJSON.contains("keyframes"))
    }

    func testFullGestureHarnessSuitePasses() {
        let results = GestureHarness.runAll()
        XCTAssertEqual(results.count, 8)
        for res in results {
            XCTAssertTrue(
                res.passed,
                "Harness case failed: \(res.name) — expected \(res.expectedKind?.rawValue ?? "freeform"), got \(res.actualKind.rawValue) (\(res.notes))"
            )
        }
    }

    // MARK: - Signal Cleanup

    func testLiftDriftDoesNotHideTheIdleTail() throws {
        // 400 ms of motion, 400 ms of rest, then the contact patch collapses and the centroid slides
        var frames = stroke(durationMs: 800) { tMs in
            (0.15 + 0.6 * easeInOut(min(1, tMs / 400)), 0.5)
        }
        let rest = try XCTUnwrap(frames.last?.touches.first)
        for (i, size) in [0.5, 0.3, 0.12].enumerated() {
            let tMs = 808.0 + Double(i) * 8
            frames.append(frame(tMs, rest.x + 0.004 * Double(i + 1), rest.y + 0.003 * Double(i + 1), size: size))
        }

        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .easing)
        XCTAssertEqual(analysis.timing.durationMs, 400, accuracy: 60)
        XCTAssertGreaterThan(analysis.timing.trimmedTailMs, 320)
        let timing = analysis.timing
        XCTAssertEqual(timing.rawDurationMs, 824)
        XCTAssertEqual(timing.trimmedLeadMs + timing.durationMs + timing.trimmedTailMs, 824)
    }

    func testLandingTeleportIsDroppedButAFlingKeepsItsLastSamples() throws {
        // The centroid reads 0.06 away for four frames before the contact settles
        let landing = stroke(durationMs: 480) { tMs in
            let x = 0.2 + 0.6 * easeInOut(max(0, min(1, (tMs - 60) / 400)))
            return tMs < 30 ? (x - 0.06, 0.56) : (x, 0.5)
        }
        let landed = try XCTUnwrap(SignalProcessor.extractTracks(from: landing).first).samples
        XCTAssertEqual(try XCTUnwrap(landed.first).x, 0.2, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(landed.first).y, 0.5, accuracy: 0.005)
        XCTAssertEqual(landed.last?.tMs, landing.last?.tMs)

        // A fling is fastest at lift-off, while the contact patch is already shrinking
        let fling = stroke(durationMs: 400, size: { $0 > 376 ? 0.3 : 1.0 }) { tMs in
            (0.1 + 0.8 * pow(tMs / 400, 4), 0.5)
        }
        let flung = try XCTUnwrap(SignalProcessor.extractTracks(from: fling).first).samples
        XCTAssertEqual(flung.count, fling.count)
        XCTAssertEqual(flung.last?.x, fling.last?.touches.first?.x)
    }

    func testTrimDoesNotDependOnSampleRate() throws {
        let durations = try [60.0, 125.0, 240.0].map { hz -> Double in
            let frames = stroke(durationMs: 1000, hz: hz) { tMs in
                let tremor = 0.0006 * sin(tMs * 2 * .pi * 9 / 1000)
                return (0.15 + 0.6 * easeInOut(max(0, min(1, (tMs - 250) / 400))) + tremor, 0.5)
            }
            let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(analysis.detectedKind, .easing, "\(hz) Hz")
            return analysis.timing.durationMs
        }
        XCTAssertLessThanOrEqual(try XCTUnwrap(durations.max()) - XCTUnwrap(durations.min()), 34, "\(durations)")
        for duration in durations { XCTAssertEqual(duration, 400, accuracy: 60) }
    }

    func testVerySlowDragOmitsRestingContactAtBothEnds() throws {
        for hz in [60.0, 125, 240] {
            for amplitude in [0.0, 0.0008] {
                let frames = stroke(durationMs: 3200, hz: hz) { t in
                    let x = 0.1 + 0.08 * min(1, max(0, (t - 600) / 2000))
                    return (x + amplitude * sin(2 * .pi * 7 * t / 1000), 0.4)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.timing.trimmedLeadMs, 600, accuracy: 24)
                XCTAssertEqual(result.timing.trimmedTailMs, 600, accuracy: 24)
                XCTAssertEqual(result.timing.durationMs, 2000, accuracy: 32)
            }
        }
    }

    func testSlowGlideDoesNotTurnIntoAStaircaseOfTinyHolds() throws {
        for hz in [60.0, 125, 240] {
            for travel in [0.04, 0.08] {
                for tremor in [0.0, 0.0008, 0.0012, 0.0016] {
                    let frames = stroke(durationMs: 2000, hz: hz) { t in
                        let p = 0.1 + travel * t / 2000
                        return (p + tremor * sin(2 * .pi * 8 * t / 1000), 0.3)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .easing)
                    XCTAssertEqual(result.timing.durationMs, 2000, accuracy: 20)
                    let path = try XCTUnwrap(result.fits.path)
                    let knots = path.timingKnots
                    let heldMs = zip(knots, knots.dropFirst()).reduce(0.0) { sum, pair in
                        sum + (abs(pair.1.s - pair.0.s) < 1e-9 ? pair.1.tMs - pair.0.tMs : 0)
                    }
                    XCTAssertEqual(heldMs, 0, accuracy: 1)
                    for (a, b) in zip(path.keyframes, path.keyframes.dropFirst()) {
                        XCTAssertGreaterThan(b.x, a.x)
                    }
                }
            }
        }
    }

    func testSlowGlideWithAnActualPauseKeepsThePause() throws {
        let frames = stroke(durationMs: 2400) { t in
            let travel = min(t, 1000) + max(0, t - 1400)
            return (0.1 + 0.08 * travel / 2000 + 0.0006 * sin(2 * .pi * 8 * t / 1000), 0.3)
        }
        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(result.detectedKind, .path)
        let path = try XCTUnwrap(result.fits.path)
        let evaluator = path.evaluator
        for t in [1100.0, 1200, 1300] {
            let point = try XCTUnwrap(evaluator.point(at: (t - result.timing.trimmedLeadMs) / result.timing.durationMs))
            XCTAssertEqual(point.speed, 0, accuracy: 0.0001)
        }
    }

    func testFastLaunchDoesNotTrimTheSlowGlideIntoRest() {
        let frames = stroke(durationMs: 1000) { tMs in
            let launch = 1 - pow(1 - min(1, tMs / 320), 3)
            let glide = min(1, max(0, (tMs - 320) / 240))
            return (0.1 + 0.68 * launch + 0.04 * glide, 0.4)
        }
        let window = SignalProcessor.trimActiveMotion(frames.flatMap(\.touches))
        XCTAssertEqual(window.trimmed.last?.tMs ?? 0, 560, accuracy: 40)
        XCTAssertGreaterThan(window.tailMs, 390)
    }

    func testAcceleratingLaunchAndImpactUseTheSameClock() throws {
        let frames = stroke(durationMs: 880) { tMs in
            if tMs < 120 { return (0.18, 0.18) }
            if tMs <= 440 {
                let u = (tMs - 120) / 320
                return (0.183 + 0.317 * u * u, 0.182 + 0.698 * u * u)
            }
            let u = min(1, (tMs - 440) / 320)
            let rebound = 1 - pow(1 - u, 2)
            return (0.50 + 0.32 * rebound, 0.88 - 0.43 * rebound)
        }
        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        let impact = try XCTUnwrap(result.fits.path?.impactTimesMs.first)
        XCTAssertEqual(result.timing.trimmedLeadMs, 120, accuracy: 8)
        XCTAssertEqual(result.timing.trimmedLeadMs + impact, 440, accuracy: 8)
    }

    func testShortInternalHoldsUseCaptureTimeAtEveryPlaybackScale() throws {
        for hz in [60.0, 125, 240] {
            for (duration, holdMs) in [(400.0, 80.0), (400.0, 96.0), (600.0, 120.0), (800.0, 144.0)] {
                let run = (duration - holdMs) / 2
                let frames = stroke(durationMs: duration, hz: hz) { ms in
                    let progress = 0.5 * min(1, ms / run) + 0.5 * max(0, (ms - run - holdMs) / run)
                    return (0.1 + 0.65 * progress, 0.5)
                }
                for scale in [0.5, 1.0, 2.0] {
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, timeScale: scale))
                    XCTAssertEqual(result.detectedKind, .path, "Rate \(hz), scale \(scale)")
                    let evaluator = try XCTUnwrap(result.fits.path?.evaluator)
                    for offset in [-0.25, 0, 0.25] {
                        let point = try XCTUnwrap(evaluator.point(at: 0.5 + offset * holdMs / duration))
                        XCTAssertEqual(point.x, 0.425, accuracy: 0.002)
                        XCTAssertEqual(point.speed, 0, accuracy: 0.01)
                    }
                }
            }
        }
    }

    func testBriefPauseDuringSlowTravelSurvivesTremorAndPlaybackScaling() throws {
        for hz in [60.0, 125, 240] {
            for tremor in [0.0, 0.0008, 0.0016] {
                let frames = stroke(durationMs: 1200, hz: hz) { t in
                    let travel = min(t, 552) + max(0, t - 648)
                    let p = 0.2 + 0.15 * travel / 1104
                    return (p + tremor * sin(2 * .pi * 8 * t / 1000), 0.5)
                }
                for scale in [0.5, 1, 2] {
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, timeScale: scale))
                    let label = "Rate \(hz), tremor \(tremor), scale \(scale)"
                    XCTAssertEqual(result.detectedKind, .path, label)
                    let evaluator = try XCTUnwrap(result.fits.path?.evaluator)
                    for ms in [580.0, 600, 620] {
                        let u = (ms - result.timing.trimmedLeadMs) / result.timing.durationMs
                        let point = try XCTUnwrap(evaluator.point(at: u))
                        XCTAssertEqual(point.x, 0.275, accuracy: 0.002, label)
                        XCTAssertEqual(point.speed, 0, accuracy: 0.001, label)
                    }
                }
            }
        }
    }

    func testRoundedReturnAndSharpImpactAreDistinct() throws {
        for hz in [60.0, 125, 240] {
            for sharp in [false, true] {
                let frames = stroke(durationMs: 800, hz: hz) { ms in
                    let u = ms / 400
                    let p: Double
                    if sharp {
                        p = u <= 1 ? u * u : 1 - 0.4 * (1 - pow(2 * u - 3, 2))
                    } else {
                        p = u <= 1 ? u * u * (3 - 2 * u) : 1 - 0.4 * pow(sin(.pi * (u - 1)), 2)
                    }
                    return (0.1 + 0.65 * p, 0.5)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, sharp ? .bounce : .path, "Rate \(hz)")
                XCTAssertEqual(result.fits.bounce.isFloorBounce, sharp)
                let path = try XCTUnwrap(result.fits.path)
                if sharp {
                    XCTAssertLessThan(result.fits.bounce.rmse, 0.03)
                    XCTAssertEqual(try XCTUnwrap(path.impactTimesMs.first), 400, accuracy: 1)
                    XCTAssertGreaterThan(try XCTUnwrap(path.evaluator.point(at: 0.5)).speed, 1)
                } else {
                    XCTAssertTrue(path.impactTimesMs.isEmpty)
                    for t in [0.5, 0.75] {
                        XCTAssertEqual(try XCTUnwrap(path.evaluator.point(at: t)).speed, 0, accuracy: 0.001)
                    }
                }
            }
        }
    }

    func testTremorAloneCannotGenerateAnAnimation() {
        let frames = stroke(durationMs: 800) { ms in
            (0.45 + 0.002 * sin(2 * .pi * ms / 100), 0.5)
        }
        XCTAssertNil(MotionAnalyzer.analyze(frames: frames))
        XCTAssertFalse(GestureHarness.evaluate(LabeledCapture(label: .freeform, frames: frames)).passed)
    }

    func testSustainedAnticipationKeepsItsReusableBezier() throws {
        for hz in [60.0, 125, 240] {
            for winding in [-0.5, -0.65] {
                let frames = stroke(durationMs: 1000, hz: hz) { ms in
                    let value = CurveMath.evalCubicBezier(x: ms / 1000, x1: 0.26, y1: winding, x2: 0.62, y2: 1)
                    return (0.25 + 0.45 * value, 0.5)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .easing)
                XCTAssertEqual(result.recommendedModel, .bezier)
                XCTAssertEqual(result.fits.bezier.family, "Anticipation")
                XCTAssertGreaterThan(result.metrics.undershootPercent, 7)
                XCTAssertLessThan(result.fits.bezier.rmse, 0.015)
            }
        }
    }

    func testQuietSensorNoiseDoesNotCutAQuarterOfTheGlide() throws {
        for hz in [60.0, 125, 240] {
            for rest in [0.0, 600] {
                let frames = stroke(durationMs: 504 + rest, hz: hz) { t in
                    let value = 1 - pow(1 - min(1, t / 504), 4)
                    let jitter = 0.00003 * sin(2 * .pi * 9 * t / 1000)
                    return (0.1 + 0.65 * value + jitter, 0.5)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .easing)
                XCTAssertEqual(result.timing.durationMs, 504, accuracy: 40)
            }
        }
    }

    func testSlowContinuousEndsAreKeptButFlatContactIsTrimmed() throws {
        let curves = [(0.22, 1.0, 0.36, 1.0), (0.16, 1.0, 0.30, 1.0),
                      (0.10, 1.0, 0.20, 1.0), (0.70, 0.0, 0.84, 0.0)]
        for hz in [60.0, 125, 240] {
            for (x1, y1, x2, y2) in curves {
                for rest in [0.0, 200] {
                    let frames = stroke(durationMs: 500 + 2 * rest, hz: hz) { ms in
                        let t = max(0, min(1, (ms - rest) / 500))
                        let p = CurveMath.evalCubicBezier(x: t, x1: x1, y1: y1, x2: x2, y2: y2)
                        return (0.1 + 0.65 * p, 0.5)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    let label = "Rate \(hz), handle \(x1), rest \(rest)"
                    XCTAssertEqual(result.detectedKind, .easing, label)
                    XCTAssertEqual(result.timing.trimmedLeadMs, rest, accuracy: 20, label)
                    XCTAssertEqual(result.timing.trimmedTailMs, rest, accuracy: 26, label)
                }
            }
        }
    }

    func testStrongEaseOutWithRecordedJitterKeepsItsTaper() throws {
        for duration in [500.0, 900] {
            for rest in [0.0, 600] {
                let frames = stroke(durationMs: duration + rest) { t in
                    let v = CurveMath.evalCubicBezier(x: min(1, t / duration), x1: 0.22, y1: 1, x2: 0.36, y2: 1)
                    let offset = RestingJitter.sample(at: t)
                    return (0.1 + 0.65 * v + offset.y, 0.5 + offset.x)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .easing)
                XCTAssertEqual(result.timing.durationMs, duration, accuracy: 56)
            }
        }
    }

    func testPausedCornerChangesDirectionWithoutAnImpact() throws {
        for reversal in [false, true] {
            let frames = stroke(durationMs: 880) { t in
                let u = min(t / 320, 1)
                let v = max(0, (t - 560) / 320)
                return (0.1 + 0.65 * u - (reversal ? 0.42 * v : 0), 0.25 + (reversal ? 0 : 0.5 * v))
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            let path = try XCTUnwrap(result.fits.path)
            XCTAssertEqual(result.detectedKind, .path)
            XCTAssertTrue(path.impactTimesMs.isEmpty)
            XCTAssertEqual(result.metrics.reversalCount, reversal ? 1 : 0)
            XCTAssertEqual(try XCTUnwrap(path.evaluator.point(at: 0.5)).speed, 0, accuracy: 1e-9)
        }
    }

    func testInternalPauseSurvivesTrimmingAndIsNotCalledEasing() throws {
        // Move, hold for 240 ms, move again, then rest
        let frames = stroke(durationMs: 1100) { tMs in
            let first = easeInOut(min(1, tMs / 260))
            let second = easeInOut(max(0, min(1, (tMs - 500) / 260)))
            return (0.15 + 0.3 * first + 0.3 * second, 0.5)
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.timing.durationMs, 760, accuracy: 60)
        XCTAssertEqual(analysis.detectedKind, .path)
        XCTAssertEqual(analysis.recommendedModel, .keyframes)

        let path = try XCTUnwrap(analysis.fits.path)
        let held = path.sampledPoints.filter { $0.tMs > 310 - analysis.timing.trimmedLeadMs && $0.tMs < 450 - analysis.timing.trimmedLeadMs }
        XCTAssertFalse(held.isEmpty)
        for point in held { XCTAssertEqual(point.x, 0.45, accuracy: 0.03) }
    }

    func testSpringSettleSurvivesTrimming() {
        // The fitters ignore reversals under 4.5 percent of the travel, so every larger swing has to stay in the window
        for damping in [7.0, 10.0, 16.0] {
            let frames = stroke(durationMs: 1800) { tMs in
                (0.2 + 0.35 * CurveMath.evalSpring(tSec: tMs / 1000, mass: 1, stiffness: 400, damping: damping, initialVelocity: 0), 0.5)
            }
            let samples = frames.flatMap(\.touches)
            let window = SignalProcessor.trimActiveMotion(samples)
            let lastLargeSwingMs = samples.last { abs($0.x - 0.55) >= 0.35 * 0.045 }?.tMs ?? 0
            XCTAssertGreaterThanOrEqual(window.trimmed.last?.tMs ?? 0, lastLargeSwingMs, "Damping \(damping)")
            XCTAssertGreaterThan(window.tailMs, 300, "Damping \(damping)")
        }
    }

    // MARK: - One-Finger Classification

    func testStraightStrokesStayOneDimensionalAndArcsStayPathsAtEveryAngle() throws {
        for degrees in stride(from: 0.0, to: 180.0, by: 22.5) {
            let angle = degrees * .pi / 180
            func rotated(_ along: Double, _ across: Double) -> (Double, Double) {
                (0.5 + along * cos(angle) - across * sin(angle), 0.5 + along * sin(angle) + across * cos(angle))
            }
            // A hand pivots a little, so the straight stroke bows by 4 percent of its length
            let straight = stroke(durationMs: 400) { tMs in
                let u = easeInOut(tMs / 400)
                return rotated(-0.35 + 0.7 * u, 0.028 * sin(u * .pi))
            }
            XCTAssertEqual(try XCTUnwrap(MotionAnalyzer.analyze(frames: straight)).detectedKind, .easing, "Straight at \(degrees)")

            let arc = stroke(durationMs: 400) { tMs in
                let u = easeInOut(tMs / 400)
                return rotated(-0.35 + 0.7 * u, 0.16 * sin(u * .pi))
            }
            XCTAssertEqual(try XCTUnwrap(MotionAnalyzer.analyze(frames: arc)).detectedKind, .path, "Arc at \(degrees)")
        }
    }

    func testShortCurvedStrokesKeepTheirSpatialExport() throws {
        let aspect = 15780.0 / 9780
        let radius = 0.1 / sin(Double.pi / 3)
        for rotation in [0.0, 45, 90, 135] {
            let theta = rotation * .pi / 180
            let frames = stroke(durationMs: 480) { t in
                let angle = (2 * easeInOut(t / 480) - 1) * .pi / 3
                let x = radius * sin(angle), y = radius * (cos(angle) - 0.5)
                return (0.5 + (x * cos(theta) - y * sin(theta)) / aspect,
                        0.5 + x * sin(theta) + y * cos(theta))
            }.map { TrackpadFrame(tMs: $0.tMs, touches: $0.touches, padAspectRatio: aspect) }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .path)
            XCTAssertEqual(result.metrics.primaryAxis, "xy")
            XCTAssertTrue(result.snippets.css.contains("offset-path:"))
        }
    }

    func testShallowPhysicalArcDoesNotFlattenWhenRotated() throws {
        let aspect = 15780.0 / 9780
        for degrees in [0.0, 30, 45, 60, 90, 120, 150] {
            let angle = degrees * .pi / 180
            let frames = stroke(durationMs: 480) { t in
                let u = t / 480, p = u * u * (3 - 2 * u)
                let dx = 0.50 * (p - 0.5), dy = 0.085 * sin(.pi * p)
                return (0.5 + (dx * cos(angle) - dy * sin(angle)) / aspect,
                        0.5 + dx * sin(angle) + dy * cos(angle))
            }.map { TrackpadFrame(tMs: $0.tMs, touches: $0.touches, padAspectRatio: aspect) }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .path, "Heading \(degrees)")
            XCTAssertEqual(result.metrics.primaryAxis, "xy")
        }
    }

    func testRotatedPhysicalArcsExportTheSameMotionOnWidePads() throws {
        for aspect in [15780.0 / 9780, 1.85] {
            for degrees in [0.0, 45, 75, 90, 120, 150] {
                let theta = degrees * .pi / 180
                for height in [0.028, 0.16] {
                    let frames = stroke(durationMs: 800) { t in
                        let u = t / 800, p = u * u * (3 - 2 * u)
                        let x = 0.7 * (p - 0.5), y = height * sin(.pi * p)
                        return (0.5 + (x * cos(theta) - y * sin(theta)) / aspect,
                                0.5 + x * sin(theta) + y * cos(theta))
                    }.map { TrackpadFrame(tMs: $0.tMs, touches: $0.touches, padAspectRatio: aspect) }
                    let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    if height < 0.03 {
                        XCTAssertEqual(analysis.detectedKind, .easing)
                        continue
                    }
                    XCTAssertEqual(analysis.detectedKind, .path)
                    XCTAssertEqual(analysis.metrics.primaryAxis, "xy")
                    XCTAssertTrue(analysis.metrics.summary.contains("2D position"))
                    XCTAssertTrue(analysis.snippets.css.contains("offset-path:"))
                    let path = try XCTUnwrap(analysis.fits.path)
                    XCTAssertEqual(path.fittedArcLength, 0.783, accuracy: 0.015)
                    let middle = try XCTUnwrap(path.evaluator.point(at: 0.5))
                    XCTAssertEqual((middle.x - 0.5) * aspect, -height * sin(theta), accuracy: 0.012)
                    XCTAssertEqual(middle.y - 0.5, height * cos(theta), accuracy: 0.012)
                }
            }
        }
    }

    func testReturningStrokeKeepsItsRecordedMotion() throws {
        // Out and back, ending on the start, a little past it, and a little short of it
        for end in [0.0, -0.05, 0.10] {
            let frames = stroke(durationMs: 700) { tMs in
                let out = easeInOut(min(1, tMs / 350))
                let back = easeInOut(max(0, min(1, (tMs - 350) / 350)))
                return (0.3 + 0.45 * (out - (1 - end) * back), 0.5)
            }
            let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(analysis.detectedKind, .path, "Ends at \(end)")
            XCTAssertEqual(analysis.recommendedModel, .keyframes)
            let peak = analysis.fits.path?.sampledPoints.map(\.x).max() ?? 0
            XCTAssertEqual(peak, 0.75, accuracy: 0.03)
            XCTAssertEqual(analysis.fits.path?.sampledPoints.last?.x ?? 0, 0.3 + 0.45 * end, accuracy: 0.03)
        }
    }

    func testRingingIsASpringEvenWithHighOvershoot() throws {
        for damping in [6.5, 10.0, 16.0] {
            let frames = stroke(durationMs: 900) { tMs in
                (0.5, 0.8 - 0.35 * CurveMath.evalSpring(tSec: tMs / 1000, mass: 1, stiffness: 320, damping: damping, initialVelocity: 0))
            }
            let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(analysis.detectedKind, .spring, "Damping \(damping)")
            XCTAssertFalse(analysis.fits.bounce.isFloorBounce, "Damping \(damping)")
        }
    }

    func testSlowSpringApexAndQuietFinalReversalKeepTheSpring() throws {
        for (zeta, frequency) in [(0.6, 4.0), (0.24, 6.0), (0.26, 24.0), (0.26, 32.0), (0.30, 9.0)] {
            for noise in [0.0, 0.0001] {
                let duration = min(4000, ceil(5500 / (zeta * frequency) / 8) * 8)
                let frames = stroke(durationMs: duration) { t in
                    let value = CurveMath.evalSpring(tSec: t / 1000, mass: 1, stiffness: frequency * frequency,
                                                     damping: 2 * zeta * frequency, initialVelocity: 0)
                    return (0.15 + 0.42 * value + noise * sin(t * 0.045 + 0.2), 0.5)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .spring, "Damping ratio \(zeta), frequency \(frequency)")
                XCTAssertGreaterThan(result.fits.spring.rSquared, 0.98)
            }
        }
    }

    func testShortTravelSpringsKeepTheirParametersAtSlowApexes() throws {
        for distance in [0.12, 0.18, 0.25] {
            for damping in [3.64, 6.16, 8.68] {
                let frames = stroke(durationMs: ceil(11000 / damping / 8) * 8) { t in
                    let y = CurveMath.evalSpring(tSec: t / 1000, mass: 1, stiffness: 49,
                                                 damping: damping, initialVelocity: 0)
                    return (0.15 + distance * y + 0.0001 * sin(t * 0.045 + 0.2), 0.5)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .spring)
                XCTAssertEqual(result.fits.spring.stiffness, 49, accuracy: 6)
            }
        }
    }

    func testOvershootThatHoldsIsNotASpringOrABounce() throws {
        let frames = stroke(durationMs: 1400) { tMs in
            let rise = easeInOut(min(1, tMs / 300))
            let fall = easeInOut(max(0, min(1, (tMs - 900) / 300)))
            return (0.5, 0.9 - 0.75 * rise + 0.25 * fall)
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .path)
        XCTAssertEqual(analysis.recommendedModel, .keyframes)
    }

    func testRubbingBackAndForthIsNotABounce() throws {
        // Returns to the same two ends every time, so nothing is losing energy
        let frames = stroke(durationMs: 1200) { tMs in
            (0.45 - 0.25 * cos(tMs / 1200 * 5 * .pi), 0.5)
        }
        XCTAssertEqual(try XCTUnwrap(MotionAnalyzer.analyze(frames: frames)).detectedKind, .path)
    }

    func testDrawnWaveIsAPathAndDrawnBallIsABounceShape() throws {
        for mirrored in [false, true] {
            func x(_ u: Double) -> Double { mirrored ? 0.9 - 0.8 * u : 0.1 + 0.8 * u }

            // Rounded troughs, with and without decay
            for decay in [0.0, 1.2] {
                let wave = stroke(durationMs: 1400) { tMs in
                    let u = tMs / 1400
                    return (x(u), 0.8 - 0.3 * exp(-decay * u) * (1 - cos(u * 6 * .pi)))
                }
                XCTAssertFalse(MotionAnalyzer.isDrawnBounce(wave.flatMap(\.touches)), "Decay \(decay)")
                XCTAssertEqual(try XCTUnwrap(MotionAnalyzer.analyze(frames: wave)).detectedKind, .path, "Decay \(decay)")
            }

            for startsRising in [false, true] {
                let ball = stroke(durationMs: 1500) { tMs in
                    (x(tMs / 1500), 0.9 - 0.7 * self.ballHeight(tMs / 1500, startsRising: startsRising))
                }
                XCTAssertTrue(MotionAnalyzer.isDrawnBounce(ball.flatMap(\.touches)), "Rising \(startsRising)")
                try assertBounceOnlyWithACredibleFit(XCTUnwrap(MotionAnalyzer.analyze(frames: ball)))
            }

            // The same ball with rebounds that grow is not losing energy
            let growing = stroke(durationMs: 1500) { tMs in
                (x(tMs / 1500), 0.9 - 0.7 * self.ballHeight(1 - tMs / 1500, startsRising: false))
            }
            XCTAssertFalse(MotionAnalyzer.isDrawnBounce(growing.flatMap(\.touches)))
        }
    }

    func testSlowGravityApexIsNotAHoldButAnIntentionalPauseIs() throws {
        for hz in [60.0, 125, 240] {
            for hold in [0.0, 180] {
                let drop = 500.0
                let frames = stroke(durationMs: 2.92 * drop + hold, hz: hz) { t in
                    let v = (t - drop) / drop
                    let depth: Double
                    if v < 0 {
                        depth = pow(t / drop, 2)
                    } else if v < 0.6 {
                        depth = 0.64 + pow(v - 0.6, 2)
                    } else if v < 0.6 + hold / drop {
                        depth = 0.64
                    } else if v < 1.2 + hold / drop {
                        depth = 0.64 + pow(v - 0.6 - hold / drop, 2)
                    } else {
                        depth = 1 - pow(0.36, 2) + pow(v - 1.56 - hold / drop, 2)
                    }
                    return (0.4, 0.2 + 0.2 * depth)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, hold == 0 ? .bounce : .path)
                if hold == 0 {
                    XCTAssertTrue(result.fits.bounce.isFloorBounce)
                    XCTAssertLessThan(result.fits.bounce.rmse, 0.01)
                }
            }
        }
    }

    func testDrawnDropKeepsShortReboundsAtDifferentSampleRates() throws {
        for hz in [60.0, 125, 240] {
            let frames = stroke(durationMs: 1000, hz: hz) { tMs in
                let u = tMs / 1000
                let depth: Double
                if u <= 0.42 {
                    depth = pow(u / 0.42, 2)
                } else if u <= 0.78 {
                    depth = 1 - 0.36 * (1 - pow((u - 0.60) / 0.18, 2))
                } else {
                    depth = 1 - 0.13 * (1 - pow((u - 0.89) / 0.11, 2))
                }
                return (0.1 + 0.8 * u, 0.22 + 0.62 * depth)
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .bounce, "Sample rate \(hz)")
            XCTAssertTrue(MotionAnalyzer.hasCredibleImpacts(result.fits.bounce, curve: result.rawCurve))
        }
    }

    func testRecordedBallsWaveAndSwipe() throws {
        // Both balls start by rising. The wave crosses the pad the same way but rounds its one trough.
        for (name, trace) in [("mp_83rucr", RecordedTrace.ballA), ("mo_gfaewh", RecordedTrace.ballB)] {
            XCTAssertTrue(MotionAnalyzer.isDrawnBounce(trace.frames.flatMap(\.touches)), name)
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: trace.frames))
            XCTAssertEqual(result.detectedKind, .bounce, name)
            XCTAssertGreaterThan(result.fits.bounce.rSquared, 0.8, name)
            assertBounceOnlyWithACredibleFit(result)
        }
        XCTAssertFalse(MotionAnalyzer.isDrawnBounce(RecordedTrace.wave.frames.flatMap(\.touches)))
        XCTAssertEqual(try XCTUnwrap(MotionAnalyzer.analyze(frames: RecordedTrace.wave.frames)).detectedKind, .spring)

        // mo_ykg9w5 was saved as 856 ms, and about half of that is rest
        let swipe = try XCTUnwrap(MotionAnalyzer.analyze(frames: RecordedTrace.swipeWithIdleTail.frames))
        XCTAssertEqual(swipe.detectedKind, .easing)
        XCTAssertLessThan(swipe.timing.durationMs, 520)
        XCTAssertGreaterThan(swipe.timing.durationMs, 380)
    }

    func testAngledSwipeExportsApproachDirectionVector() throws {
        // 45-degree diagonal crash-in swipe
        let frames = stroke(durationMs: 360) { tMs in
            let p = 1.0 - pow(1.0 - tMs / 360.0, 3.0)
            return (0.20 + 0.50 * p, 0.20 + 0.50 * p)
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .easing)
        let jsonData = Data(analysis.compactAgentJSON.utf8)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        let dir = try XCTUnwrap(obj["direction"] as? [String: Any])
        let angle = try XCTUnwrap(dir["angleDeg"] as? Double)
        XCTAssertEqual(angle, 45.0, accuracy: 4.0)
    }

    func testMultiPassFigure8AveragesIntoOneSeamlessRoundLoop() throws {
        // Two passes of a figure-8 lemniscate with mild hand drift between passes
        let frames = stroke(durationMs: 2400) { tMs in
            let u = tMs / 2400.0
            let phi = u * 2.3 * 2.0 * .pi
            let wobble = 0.012 * sin(u * 5.0)
            let x = 0.50 + 0.30 * sin(phi) + wobble
            let y = 0.50 + 0.22 * sin(2.0 * phi) - wobble
            return (x, y)
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .path)
        let path = try XCTUnwrap(analysis.fits.path)
        XCTAssertTrue(path.isLoop, "Multi-pass figure-8 should collapse into a seamless loop")
        XCTAssertEqual(path.cubicSegments.count, 8)
        let cycleMs = try XCTUnwrap(path.cycleDurationMs)
        XCTAssertEqual(cycleMs, 2400.0 / 2.3, accuracy: 140.0)
    }

    func testCircleMotionExportsCircularRotationMetadata() throws {
        // 1.25 clockwise turns around center
        let frames = stroke(durationMs: 900) { tMs in
            let u = tMs / 900.0
            let angle = u * 1.25 * 2.0 * .pi
            return (0.50 + 0.26 * cos(angle), 0.50 + 0.26 * sin(angle))
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .path)
        let jsonData = Data(analysis.compactAgentJSON.utf8)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        let rot = try XCTUnwrap(obj["circularRotation"] as? [String: Any])
        let turns = try XCTUnwrap(rot["turns"] as? Double)
        XCTAssertEqual(turns, 1.25, accuracy: 0.15)
        XCTAssertEqual(rot["direction"] as? String, "cw")
    }

    // MARK: - Dataset Harness

    func testFreeformCapturesAreScoredOnFitQuality() throws {
        XCTAssertNil(CaptureLabel.freeform.expectedKind)
        let loop = stroke(durationMs: 700) { tMs in
            let angle = 2 * .pi * easeInOut(tMs / 700)
            return (0.5 + 0.25 * cos(angle), 0.5 + 0.25 * sin(angle))
        }
        let result = GestureHarness.evaluate(LabeledCapture(id: "loop", label: .freeform, frames: loop))
        XCTAssertNil(result.expectedKind)
        XCTAssertTrue(GestureHarness.renderHTMLReport(results: [result]).contains("Freeform / Detected"))
        XCTAssertEqual(result.actualKind, .path)
        XCTAssertTrue(result.passed, result.notes)
        XCTAssertTrue(result.name.contains("Limit"), result.name)

        // An analysis that covers only the first half of the recording loses travel
        let half = Array(loop.prefix(loop.count / 3))
        let partial = try XCTUnwrap(MotionAnalyzer.analyze(frames: half))
        let lost = FreeformQualityGate.evaluate(partial, frames: loop)
        XCTAssertFalse(lost.passed)
        XCTAssertTrue(lost.headline.contains("Lost Travel"), lost.headline)

        // An easing claim on a loop misses the recorded curve
        let mislabeled = replacingKind(of: result.analysis, with: .easing)
        XCTAssertFalse(FreeformQualityGate.evaluate(mislabeled, frames: loop).passed)
        // A model that was never fitted cannot pass
        for kind in [MotionKind.scale, .rotation, .transform, .multi, .bounce] {
            XCTAssertFalse(FreeformQualityGate.evaluate(replacingKind(of: result.analysis, with: kind), frames: loop).passed, kind.rawValue)
        }
    }

    func testLabeledCapturesStayStrictAndUnreadableCapturesCount() throws {
        let easeOut = stroke(durationMs: 400) { tMs in
            (0.15 + 0.7 * CurveMath.evalCubicBezier(x: tMs / 400, x1: 0.22, y1: 1, x2: 0.36, y2: 1), 0.5)
        }
        func passes(_ label: CaptureLabel) -> Bool {
            GestureHarness.evaluate(LabeledCapture(id: label.rawValue, label: label, frames: easeOut)).passed
        }
        XCTAssertTrue(passes(.easeOut))
        XCTAssertTrue(passes(.freeform))
        // The fit is just as good under these labels, but the label is wrong
        for label in CaptureLabel.allCases where label != .easeOut && label != .freeform {
            XCTAssertFalse(passes(label), label.rawValue)
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("momo-harness-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DatasetStore(directory: directory)
        _ = try store.save(LabeledCapture(id: "good", label: .easeOut, frames: easeOut))
        _ = try store.save(LabeledCapture(id: "empty", label: .freeform, frames: [frame(0, 0.5, 0.5)]))
        let results = GestureHarness.runDataset(directory: directory)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.filter(\.passed).map(\.analysis.id), ["good"])
    }

    func testStrongEaseInOutRetainsItsPeakSpeedAndTimeProfile() throws {
        for x in [0.65, 0.76] {
            func reference(_ t: Double) -> Double {
                CurveMath.evalCubicBezier(x: t, x1: x, y1: 0, x2: 1 - x, y2: 1)
            }
            for duration in [300.0, 500, 800] {
                for rest in [0.0, 200] {
                    let frames = stroke(durationMs: duration + 2 * rest) { t in
                        let u = max(0, min(1, (t - rest) / duration))
                        return (0.12 + 0.7 * reference(u), 0.35)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    let fit = result.fits.bezier
                    let label = "x1 \(x), duration \(duration), rest \(rest), fit \(fit.css)"
                    XCTAssertEqual(result.detectedKind, .easing, label)
                    XCTAssertEqual(result.timing.durationMs, duration, accuracy: 16, label)
                    let error = (0...100).map { i -> Double in
                        let t = Double(i) / 100
                        return pow(fit.value(at: t) - reference(t), 2)
                    }
                    XCTAssertLessThan(sqrt(error.reduce(0, +) / 101), 0.015, label)
                    let peak = (fit.value(at: 0.51) - fit.value(at: 0.49)) / 0.02
                    XCTAssertEqual(peak * (1 - x), 1, accuracy: 0.12, label)
                }
            }
        }
    }

    func testSteepEaseWithTremorKeepsTheQuietEndsOfTheStroke() throws {
        for hz in [60.0, 125, 240] {
            for duration in [300.0, 500, 800] {
                let frames = stroke(durationMs: duration + 400, hz: hz) { t in
                    let u = max(0, min(1, (t - 200) / duration))
                    let s = CurveMath.evalCubicBezier(x: u, x1: 0.76, y1: 0, x2: 0.24, y2: 1)
                    return (0.1 + 0.65 * (s + 0.001 * sin(t * .pi * 0.016)), 0.5)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .easing)
                XCTAssertEqual(result.timing.durationMs, duration, accuracy: 20)
                XCTAssertEqual(result.timing.trimmedLeadMs, 200, accuracy: 16)
                let fit = result.fits.bezier
                XCTAssertEqual(fit.value(at: 0.5), 0.5, accuracy: 0.035)
                let peak = (fit.value(at: 0.51) - fit.value(at: 0.49)) / 0.02
                XCTAssertEqual(peak * 0.24, 1, accuracy: 0.1)
            }
        }
    }

    func testFastSwipeWithMissingFrameAroundThePeakStaysOneStroke() throws {
        for (hz, duration) in [(60.0, 200.0), (125, 160), (240, 200)] {
            for x1 in [0.65, 0.8] {
                let source = stroke(durationMs: duration, hz: hz) { t in
                    let u = CurveMath.evalCubicBezier(x: t / duration, x1: x1, y1: 0, x2: 1 - x1, y2: 1)
                    return (0.2 + 0.6 * u, 0.5)
                }
                for offset in -1...1 {
                    var frames = source
                    frames.remove(at: frames.count / 2 + offset)
                    let label = "Rate \(hz), control \(x1), offset \(offset)"
                    XCTAssertEqual(SignalProcessor.extractTracks(from: frames).count, 1, label)
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .easing, label)
                    XCTAssertEqual(result.timing.durationMs, duration, accuracy: 1, label)
                }
            }
        }
    }

    func testPressureDropInFastTravelNeedsBothTangentsToStitch() throws {
        for perpendicular in [false, true] {
            let frames = stride(from: 0.0, through: 200.0, by: 8).compactMap { t -> TrackpadFrame? in
                guard t <= 80 || t >= 120 else { return nil }
                let turn = t >= 120 && perpendicular
                let x = turn ? 0.58 : 0.10 + 0.004 * t
                let y = turn ? 0.30 + 0.004 * (t - 120) : 0.30
                let touch = TouchSample(id: 2, tMs: t, x: x, y: y, state: t == 80 ? 6 : 4)
                return TrackpadFrame(tMs: t, touches: [touch])
            }
            XCTAssertEqual(SignalProcessor.extractTracks(from: frames).count, 2)
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, perpendicular ? .multi : .easing)
            XCTAssertEqual(result.timing.durationMs, 200, accuracy: 8)
        }
    }

    func testAdjacentDroppedFramesAndAccelerationKeepOneContact() {
        let steady = stride(from: 0.0, through: 184.0, by: 8).filter { $0 != 80 && $0 != 96 }
        let coast = steady.map { frame($0, 0.20 + 0.0012 * $0, 0.5) }
        XCTAssertEqual(SignalProcessor.extractTracks(from: coast).count, 1)

        let takeoff = stride(from: 0.0, through: 184.0, by: 8).filter { $0 != 80 }.map { t in
            let dt = max(0, t - 64)
            return frame(t, 0.2 + 0.000016 * dt * dt, 0.5)
        }
        XCTAssertEqual(SignalProcessor.extractTracks(from: takeoff).count, 1)
    }

    func testOffCenterEasingExportsFollowRawSpeedAndTravel() throws {
        for (x1, y1, x2, y2) in [(0.2, 0.0, 0.0, 1.0), (0.32, 0.72, 0.0, 1.0),
                                 (0.22, 1.0, 0.36, 1.0), (0.86, 0.21, 0.95, 0.47)] {
            for duration in [200.0, 500, 800] {
                let frames = stroke(durationMs: duration) { t in
                    let s = CurveMath.evalCubicBezier(x: t / duration, x1: x1, y1: y1, x2: x2, y2: y2)
                    return (0.2 + 0.4 * s, 0.4)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .easing)
                let checks = FreeformQualityGate.evaluate(result, frames: frames).checks
                let error = try XCTUnwrap(checks.first { $0.name == "Raw Easing Error" })
                let speed = try XCTUnwrap(checks.first { $0.name == "Peak Speed Error" })
                XCTAssertLessThan(error.value, 1.5, result.fits.bezier.css)
                XCTAssertLessThan(speed.value, 10, result.fits.bezier.css)
            }
        }
    }

    func testSelectingRawRegeneratesAllScalarExportsFromTheRecordedSamples() throws {
        let frames = stroke(durationMs: 480) { t in
            (0.1 + 0.7 * self.easeInOut(t / 480), 0.5)
        }
        var take = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, timeScale: 1.5))
        let original = take.snippets
        let selected = take.selectedModel
        take.selectedModel = .raw
        let stops = take.rawCurve.map {
            Keyframe1D(t: $0.t, tMs: $0.t * take.timing.scaledDurationMs, value: $0.value, velocity: $0.velocity)
        }
        XCTAssertTrue(take.snippets.css.contains(ScalarPhysics.cssLinear(stops)))
        let values = stops.map { ScalarPhysics.number($0.value, 3) }.joined(separator: ", ")
        for snippet in [take.snippets.remotion, take.snippets.reanimated, take.snippets.framerMotion] {
            XCTAssertTrue(snippet.contains(values))
        }
        XCTAssertEqual(take.snippets.swiftUI.components(separatedBy: "LinearKeyframe(").count, stops.count)
        XCTAssertNotEqual(take.snippets.afterEffects, original.afterEffects)
        take.selectedModel = selected
        XCTAssertEqual(take.snippets, original)
    }

    func testInvalidOrOverflowingPlaybackScaleIsRejected() {
        let frames = stroke(durationMs: 400) { (0.2 + $0 / 800, 0.5) }
        for scale in [0.0, -1, .nan, .infinity, 1e17, 1e8] {
            XCTAssertNil(MotionAnalyzer.analyze(frames: frames, timeScale: scale))
        }
    }

    func testOversizedInteriorFrameOrContactTimestampIsRejected() {
        var frames = stroke(durationMs: 400) { (0.2 + $0 / 800, 0.5) }
        for time in [1e13, -1e13, .nan, .infinity] {
            frames[5] = TrackpadFrame(tMs: time, touches: [])
            XCTAssertNil(MotionAnalyzer.analyze(frames: frames))
            let touch = TouchSample(id: 1, tMs: time, x: 0.25, y: 0.5)
            frames[5] = TrackpadFrame(tMs: 40, touches: [touch])
            XCTAssertNil(MotionAnalyzer.analyze(frames: frames))
        }
    }

    func testMCPRejectsCoordinatesBeyondSensorRange() throws {
        let server = MCPServer { _, _ in throw CocoaError(.userCancelled) }
        var frames = stroke(durationMs: 400) { (0.2 + $0 / 800, 0.5) }
        frames[5] = frame(40, 1e200, 0.5)
        XCTAssertNil(MotionAnalyzer.analyze(frames: frames))
        let data = try JSONEncoder().encode(frames)
        let array = String(decoding: data, as: UTF8.self)
        let request = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"analyze_motion","arguments":{"frames":\#(array)}}}"#
        let response = try XCTUnwrap(server.handleMessageLine(request))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
        let result = try XCTUnwrap(json["result"] as? [String: Any])
        XCTAssertEqual(result["isError"] as? Bool, true)
    }

    func testDelayedCopiesOfRecordedSwipeExportAsTwoLayers() throws {
        let trace = RecordedTrace.swipeWithIdleTail
        let step = trace.durationMs / Double(trace.points.count - 1)
        for lag in [3, 6, 9] {
            for separate in [false, true] {
                let frames = (0..<(trace.points.count + lag)).map { i -> TrackpadFrame in
                    let time = Double(i) * step
                    var touches: [TouchSample] = []
                    for finger in 0...1 {
                        let index = i - lag * finger
                        if separate && !trace.points.indices.contains(index) { continue }
                        let point = trace.points[min(trace.points.count - 1, max(0, index))]
                        touches.append(TouchSample(id: finger + 1, tMs: time,
                                                   x: Double(point.0) / 1000 + 0.20 * Double(finger),
                                                   y: Double(point.1) / 1000))
                    }
                    return TrackpadFrame(tMs: time, touches: touches, padAspectRatio: 15780.0 / 9780)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                XCTAssertEqual(tracks[1].onsetMs, Double(lag) * step, accuracy: step)
                XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
            }
        }
    }

    func testMCPRejectsInvalidScaleBeforeRecordingOrAnalysis() throws {
        let server = MCPServer { _, _ in
            XCTFail("A rejected recording should never start")
            throw CocoaError(.userCancelled)
        }
        for name in ["record_motion", "analyze_motion"] {
            let request = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(name)","arguments":{"frames":[],"timeScale":-1}}}"#
            let response = try XCTUnwrap(server.handleMessageLine(request))
            XCTAssertTrue(response.contains("timeScale must be a positive number"))
        }
    }

    func testShortNoisyPauseWithCircularTremor() throws {
        let frames = stroke(durationMs: 500) { t in
            let u = (min(t, 210) + max(0, t - 290)) / 420
            let phase = 2 * Double.pi * 8 * t / 1000
            return (0.1 + 0.6 * u + 0.0012 * cos(phase), 0.4 + 0.0012 * sin(phase))
        }
        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(result.detectedKind, .path)
        let evaluator = try XCTUnwrap(result.fits.path?.evaluator)
        for t in [0.46, 0.5, 0.54] {
            let point = try XCTUnwrap(evaluator.point(at: t))
            XCTAssertEqual(point.speed, 0, accuracy: 0.001)
        }
    }

    func testStraightHorizontalAndVerticalSwipesWithSkinRecoilStayEasing() throws {
        let aspect = 15780.0 / 9780.0
        func swipeWithRecoil(dx: Double, dy: Double, moveMs: Double, recoilMs: Double, recoilFrac: Double) -> [TrackpadFrame] {
            let total = moveMs + recoilMs
            let count = Int((total / 8.0).rounded())
            return (0...count).map { i in
                let t = Double(i) * 8.0
                let p: Double
                if t <= moveMs {
                    let u = t / moveMs
                    p = CurveMath.evalCubicBezier(x: u, x1: 0.45, y1: 0.0, x2: 0.20, y2: 1.0)
                } else {
                    // Natural fingertip skin-shear recoil on glass: ~2.6% backward drift while resting before lift
                    let r = min(1.0, (t - moveMs) / recoilMs)
                    p = 1.0 - recoilFrac * sin(Double.pi * min(1.0, r * 0.85))
                }
                let x = 0.2 + dx * p
                let y = 0.8 + dy * p
                return TrackpadFrame(
                    tMs: t,
                    touches: [TouchSample(id: 1, tMs: t, x: x, y: y, size: 1.0)],
                    padAspectRatio: aspect
                )
            }
        }

        // Horizontal right, vertical up, and vertical down — all with 2.6% fingertip recoil over 160 ms
        let cases: [(String, Double, Double)] = [
            ("horizontal", 0.60, 0.0),
            ("vertical-up", 0.0, -0.60),
            ("vertical-down", 0.0, 0.55)
        ]
        for (label, dx, dy) in cases {
            let frames = swipeWithRecoil(dx: dx, dy: dy, moveMs: 300, recoilMs: 160, recoilFrac: 0.026)
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames), label)
            XCTAssertEqual(result.detectedKind, .easing, label)
            XCTAssertEqual(result.recommendedModel, .bezier, label)
            XCTAssertLessThan(result.fits.bezier.rmse, 0.03, label)
            XCTAssertLessThan(result.timing.scaledDurationMs, 360, "\(label) should trim the dead skin-recoil tail")
        }
    }

    // MARK: - Helpers

    /// A drawn bounce replaces the 2D path, so it needs a floor and a fit that explains the height.
    /// Until the gravity fit can follow a given ball, the recorded path is the correct answer.
    private func assertBounceOnlyWithACredibleFit(_ analysis: MotionAnalysis, file: StaticString = #filePath, line: UInt = #line) {
        if analysis.detectedKind == .bounce {
            XCTAssertTrue(analysis.fits.bounce.isFloorBounce, file: file, line: line)
            XCTAssertGreaterThanOrEqual(analysis.fits.bounce.rSquared, 0.5, file: file, line: line)
        } else {
            XCTAssertEqual(analysis.detectedKind, .path, file: file, line: line)
            XCTAssertEqual(analysis.recommendedModel, .keyframes, file: file, line: line)
        }
    }

    private func frame(_ tMs: Double, _ x: Double, _ y: Double, size: Double = 1) -> TrackpadFrame {
        TrackpadFrame(tMs: tMs, touches: [TouchSample(id: 1, tMs: tMs, x: x, y: y, size: size)])
    }

    private func stroke(
        durationMs: Double,
        hz: Double = 125,
        size: (Double) -> Double = { _ in 1 },
        position: (Double) -> (Double, Double)
    ) -> [TrackpadFrame] {
        let count = Int((durationMs * hz / 1000).rounded())
        return (0...count).map { i in
            let tMs = durationMs * Double(i) / Double(count)
            let (x, y) = position(tMs)
            return frame(tMs, x, y, size: size(tMs))
        }
    }

    private func easeInOut(_ u: Double) -> Double {
        u * u * u * (u * (u * 6 - 15) + 10)
    }

    /// Height of a ball that keeps 60 percent of its height on each rebound. Arch widths follow from gravity.
    private func ballHeight(_ u: Double, startsRising: Bool) -> Double {
        let heights = [1.0, 0.6, 0.36, 0.216]
        let spans = heights.enumerated().map { i, h in sqrt(h) * (i == 0 && !startsRising ? 0.5 : 1) }
        var t = u * spans.reduce(0, +)
        for (i, span) in spans.enumerated() {
            if t <= span || i == spans.count - 1 {
                let v = min(1, t / span)
                return i == 0 && !startsRising ? heights[i] * (1 - v * v) : heights[i] * 4 * v * (1 - v)
            }
            t -= span
        }
        return 0
    }

    private func replacingKind(of a: MotionAnalysis, with kind: MotionKind) -> MotionAnalysis {
        MotionAnalysis(
            id: a.id, createdAt: a.createdAt, detectedKind: kind, recommendedModel: a.recommendedModel,
            selectedModel: a.selectedModel, context: a.context, timing: a.timing, metrics: a.metrics,
            rawCurve: a.rawCurve, fits: a.fits, snippets: a.snippets
        )
    }
}

/// Detrended offsets from 248 ms of resting contact in mp_n893ne,
/// quantized to 1/100,000 of the pad and reflected to avoid a loop seam.
enum RestingJitter {
    private static let offsets = [
        (-6, 96), (-6, 79), (1, 51), (-6, 23), (-6, 6), (-6, -11), (1, -18), (1, -35),
        (-5, -41), (1, -48), (8, -54), (8, -61), (15, -57), (8, -53), (9, -49), (2, -34),
        (2, -20), (2, -26), (-4, -1), (-4, 3), (-10, 17), (-4, 32), (-3, 36), (3, 40),
        (3, 55), (10, 48), (4, 52), (4, 45), (-3, 28), (-3, 11), (-2, -27), (-15, -87)
    ]

    static func sample(at ms: Double) -> (x: Double, y: Double) {
        let period = 2 * offsets.count
        let i = Int((ms / 8).rounded()) % period
        let point = offsets[min(i, period - 1 - i)]
        return (Double(point.0) / 100_000, Double(point.1) / 100_000)
    }
}

/// Real one-finger recordings, thinned to at most 64 evenly spaced points in thousandths of the pad.
private struct RecordedTrace {
    let durationMs: Double
    let points: [(Int, Int)]

    var frames: [TrackpadFrame] {
        points.enumerated().map { i, p in
            let tMs = durationMs * Double(i) / Double(points.count - 1)
            return TrackpadFrame(tMs: tMs, touches: [TouchSample(id: 1, tMs: tMs, x: Double(p.0) / 1000, y: Double(p.1) / 1000)])
        }
    }

    static let ballA = RecordedTrace(durationMs: 1728, points: [
        (110, 499), (113, 473), (120, 428), (134, 352), (151, 288), (172, 239), (190, 219), (212, 242),
        (227, 331), (235, 442), (247, 584), (260, 715), (270, 822), (277, 868), (287, 889), (299, 828),
        (316, 693), (338, 558), (365, 452), (390, 393), (412, 371), (430, 385), (444, 453), (457, 546),
        (467, 636), (481, 725), (499, 804), (513, 848), (522, 871), (529, 870), (537, 814), (550, 713),
        (567, 617), (589, 551), (610, 520), (627, 517), (636, 542), (640, 599), (642, 666), (644, 730),
        (646, 791), (648, 824), (651, 845), (659, 836), (672, 779), (695, 698), (724, 620), (755, 576),
        (785, 566), (807, 598), (820, 664), (828, 746), (831, 807), (833, 848), (836, 876)
    ])

    static let ballB = RecordedTrace(durationMs: 1712, points: [
        (97, 519), (97, 507), (99, 484), (106, 444), (118, 401), (133, 362), (152, 334), (174, 317),
        (195, 317), (216, 338), (236, 386), (254, 468), (269, 583), (287, 711), (304, 820), (316, 886),
        (323, 921), (331, 930), (336, 844), (344, 715), (359, 599), (380, 505), (400, 455), (421, 426),
        (444, 423), (463, 458), (478, 530), (490, 624), (498, 715), (506, 789), (512, 838), (515, 863),
        (518, 869), (523, 821), (530, 737), (539, 660), (552, 597), (567, 556), (583, 533), (596, 528),
        (610, 539), (622, 576), (631, 639), (637, 711), (640, 766), (642, 807), (644, 834), (645, 851),
        (648, 847), (655, 797), (665, 728), (682, 672), (705, 634), (729, 622), (749, 630), (765, 659),
        (775, 701), (780, 754), (785, 816), (791, 869), (798, 911), (803, 938), (806, 953), (807, 958)
    ])

    static let wave = RecordedTrace(durationMs: 1088, points: [
        (128, 849), (128, 849), (130, 847), (132, 844), (134, 837), (139, 825), (144, 805), (151, 781),
        (157, 755), (164, 725), (173, 693), (183, 662), (194, 628), (207, 593), (220, 559), (235, 527),
        (248, 505), (263, 481), (279, 462), (295, 445), (311, 432), (326, 421), (342, 416), (357, 416),
        (373, 422), (388, 434), (405, 456), (420, 484), (437, 527), (451, 567), (466, 610), (483, 650),
        (501, 686), (521, 715), (543, 736), (567, 750), (593, 755), (620, 751), (648, 736), (681, 708),
        (709, 674), (733, 640), (755, 608), (774, 583), (789, 568), (804, 556), (815, 552), (824, 554),
        (830, 561), (834, 572), (837, 589), (839, 609), (840, 632), (842, 654), (844, 673), (847, 691),
        (850, 702), (853, 711), (855, 716), (858, 719), (859, 721), (860, 721), (861, 722), (861, 725)
    ])

    static let swipeWithIdleTail = RecordedTrace(durationMs: 856, points: [
        (143, 467), (144, 467), (145, 467), (147, 466), (150, 465), (155, 464), (160, 463), (168, 463),
        (177, 464), (188, 465), (203, 467), (219, 468), (237, 468), (256, 466), (279, 464), (308, 460),
        (335, 458), (363, 457), (393, 457), (424, 456), (463, 456), (489, 454), (522, 452), (553, 450),
        (583, 448), (604, 448), (628, 448), (645, 448), (658, 449), (668, 449), (678, 450), (684, 450),
        (687, 451), (687, 451), (687, 450), (686, 450), (684, 450), (683, 450), (682, 450), (681, 450),
        (680, 450), (680, 450), (680, 450), (681, 450), (681, 450), (681, 450), (682, 450), (682, 450),
        (682, 450), (682, 450), (681, 450), (681, 449), (681, 449), (681, 449), (681, 449), (681, 449),
        (681, 449), (680, 449), (680, 449), (680, 449), (680, 449), (680, 449), (680, 449), (681, 451)
    ])
}

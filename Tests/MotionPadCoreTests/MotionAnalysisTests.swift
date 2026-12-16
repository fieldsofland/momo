import XCTest
@testable import MotionPadCore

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
        XCTAssertTrue(initResp.contains("motionpad"))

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
        XCTAssertGreaterThanOrEqual(analysis.fits.bounce.bounceCount, 2)
        XCTAssertTrue(analysis.compactAgentJSON.contains("keyframes"))
    }

    func testFullGestureHarnessSuitePasses() {
        let results = GestureHarness.runAll()
        XCTAssertEqual(results.count, 8)
        for res in results {
            XCTAssertTrue(
                res.passed,
                "Harness case failed: \(res.name) — expected \(res.expectedKind.rawValue), got \(res.actualKind.rawValue) (\(res.notes))"
            )
        }
    }
}

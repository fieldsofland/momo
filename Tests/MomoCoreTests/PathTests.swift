import Foundation
import XCTest
@testable import MomoCore

final class PathTests: XCTestCase {
    func testPhysicalCircleKeepsItsShapeClockAndRelativeExportOrigin() throws {
        for aspect in [1.3, 15780.0 / 9780, 1.9] {
            // Place part of the stroke past x = 1 in equal-height units.
            let frames = (0...150).map { i -> TrackpadFrame in
                let t = Double(i * 8)
                let angle = Double(i) * 2 * Double.pi / 150
                let point = TouchSample(id: 1, tMs: t, x: 0.72 + 0.25 * cos(angle) / aspect,
                                        y: 0.5 + 0.25 * sin(angle))
                return TrackpadFrame(tMs: t, touches: [point], padAspectRatio: aspect)
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .path)
            let stored = try JSONDecoder().decode(MotionAnalysis.self, from: JSONEncoder().encode(result))
            let path = try XCTUnwrap(stored.fits.path)
            XCTAssertEqual(stored.timing.padAspectRatio, aspect)
            XCTAssertEqual(path.padAspectRatio, aspect)
            XCTAssertEqual(path.fittedArcLength, .pi * 0.5, accuracy: 0.04)
            XCTAssertTrue(path.impactTimesMs.isEmpty)
            let evaluator = path.evaluator
            for i in 0...100 {
                let u = Double(i) / 100, angle = 2 * Double.pi * u
                let point = try XCTUnwrap(evaluator.point(at: u))
                XCTAssertEqual((point.x - 0.72) * aspect, 0.25 * cos(angle), accuracy: 0.01)
                XCTAssertEqual(point.y, 0.5 + 0.25 * sin(angle), accuracy: 0.01)
                XCTAssertEqual(try XCTUnwrap(evaluator.arcProgress(at: u)), u, accuracy: 0.012)
            }
            let sample = HarnessCaseResult(name: "Circle", expectedKind: .path, actualKind: .path,
                                           passed: true, analysis: stored, notes: "")
            let report = GestureHarness.renderHTMLReport(results: [sample])
            let lines = report.components(separatedBy: "points=\"").dropFirst()
            XCTAssertEqual(lines.count, 2)
            for line in lines {
                let points = line.prefix { $0 != "\"" }.split(separator: " ")
                let xy = points.map { $0.split(separator: ",").compactMap { Double($0) } }
                let xs = xy.compactMap(\.first), ys = xy.compactMap(\.last)
                let width = try XCTUnwrap(xs.max()) - XCTUnwrap(xs.min())
                let height = try XCTUnwrap(ys.max()) - XCTUnwrap(ys.min())
                XCTAssertEqual(width, height, accuracy: 1)
            }
            let snippet = stored.snippets
            XCTAssertTrue(snippet.css.contains("path(\"M 0.000000 0.000000 "))
            XCTAssertTrue(snippet.swiftUI.contains("CGPoint(x: 0.000000, y: 0.000000)"))
            XCTAssertTrue(snippet.afterEffects.contains("prop.valueAtTime(t0, false)"))
            let left = try XCTUnwrap(path.keyframes.min { $0.x < $1.x })
            let offset = (left.x - path.keyframes[0].x) * aspect * 100
            XCTAssertEqual(offset, -50, accuracy: 1)
            for code in [snippet.swiftUI, snippet.afterEffects, snippet.framerMotion,
                         snippet.remotion, snippet.reanimated] {
                XCTAssertTrue(code.contains(String(format: "%.6f", offset)))
            }
        }
    }

    func testFrameAspectIsOptionalAndMustStayValidAcrossTheTake() throws {
        let raw = Data(#"{"tMs":0,"touches":[]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(TrackpadFrame.self, from: raw).padAspectRatio)
        func frames(_ aspect: Double?) -> [TrackpadFrame] {
            (0...40).map { i in
                let t = Double(i * 8)
                let sample = TouchSample(id: 1, tMs: t, x: 0.3 + 0.01 * Double(i), y: 0.5)
                return TrackpadFrame(tMs: t, touches: [sample], padAspectRatio: i == 20 ? aspect : 1.6)
            }
        }
        let take = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames(nil)))
        XCTAssertEqual(take.timing.padAspectRatio, 1.6)
        for value in [0.0, .nan, .infinity, 1.5, -1] {
            XCTAssertNil(MotionAnalyzer.analyze(frames: frames(value)))
        }
    }

    func testVariableSpeedFigureEightKeepsTheOrderAtTheCrossing() throws {
        let path = CurveFitters.fitPath2D(samples: samples(duration: 1_600, interval: 8) { t in
            figureEight(t)
        })
        let evaluator = path.evaluator
        for t in [0.0, 0.18, 0.33, 0.42, 0.55, 0.71, 0.9, 1.0] {
            let p = try XCTUnwrap(evaluator.point(at: t))
            let expected = figureEight(t)
            XCTAssertLessThan(hypot(p.x - expected.x, p.y - expected.y), 0.013)
        }
        XCTAssertTrue(path.impactTimesMs.isEmpty)
        XCTAssertLessThanOrEqual(path.cubicSegments.count, 10)
        XCTAssertGreaterThan(try XCTUnwrap(path.fidelity).rSquared, 0.998)

        for (a, b) in zip(path.cubicSegments, path.cubicSegments.dropFirst()) {
            XCTAssertEqual(a.p3x, b.p0x)
            XCTAssertEqual(a.p3y, b.p0y)
            let ax = a.p3x - a.c2x, ay = a.p3y - a.c2y
            let bx = b.c1x - b.p0x, by = b.c1y - b.p0y
            XCTAssertGreaterThan(ax * bx + ay * by, 0)
            XCTAssertEqual(ax * by - ay * bx, 0, accuracy: 1e-12)
        }
        try assertMonotonePlayback(evaluator)
    }

    func testRightAngleAndReversalKeepTheirAnchorTimes() throws {
        let stroke = samples(duration: 1_200, interval: 8) { t in
            if t < 0.4 { return (0.2 + t, 0.3) }
            if t < 0.7 { return (0.6, 0.3 + t - 0.4) }
            return (0.6, 0.6 - 0.9 * (t - 0.7))
        }
        let path = CurveFitters.fitPath2D(samples: stroke, timeScale: 1.5)
        let evaluator = path.evaluator
        XCTAssertEqual(path.impactTimesMs.count, 2)
        let corners = [(t: 0.4, x: 0.6, y: 0.3), (t: 0.7, x: 0.6, y: 0.6)]
        for (corner, impact) in zip(corners, path.impactTimesMs) {
            XCTAssertEqual(impact, corner.t * 1_800, accuracy: 0.0001)
            let p = try XCTUnwrap(evaluator.point(at: corner.t))
            XCTAssertEqual(p.x, corner.x, accuracy: 1e-8)
            XCTAssertEqual(p.y, corner.y, accuracy: 1e-8)
            XCTAssertTrue(path.keyframes.contains { abs($0.tMs - impact) < 1e-6 })
        }
        let before = try XCTUnwrap(evaluator.point(at: 0.67))
        let after = try XCTUnwrap(evaluator.point(at: 0.73))
        XCTAssertLessThan(before.y, 0.59)
        XCTAssertLessThan(after.y, 0.59)
        XCTAssertEqual(try XCTUnwrap(evaluator.point(at: 1)).tMs, 1_800)
        try assertMonotonePlayback(evaluator)
    }

    func testOffGridHoldStaysStillAndSurvivesKeyframeReduction() throws {
        let stroke = samples(duration: 800, interval: 4) { t in
            let ms = t * 800
            if ms < 236 { return (0.15 + 0.35 * ms / 236, 0.3 + 0.1 * ms / 236) }
            if ms <= 408 {
                return (0.5 + 0.0003 * sin((ms - 236) / 18), 0.4 + 0.0003 * sin((ms - 236) / 11))
            }
            let u = (ms - 408) / 392
            return (0.5 + 0.35 * u, 0.4 + 0.15 * u * u)
        }
        let path = CurveFitters.fitPath2D(samples: stroke)
        let evaluator = path.evaluator
        let held = try XCTUnwrap(evaluator.point(at: 0.4))
        for ms in stride(from: 236.0, through: 408, by: 4) {
            let p = try XCTUnwrap(evaluator.point(at: ms / 800))
            XCTAssertEqual(p.x, held.x, accuracy: 1e-10)
            XCTAssertEqual(p.y, held.y, accuracy: 1e-10)
            XCTAssertEqual(p.speed, 0, accuracy: 1e-10)
        }
        XCTAssertTrue(path.keyframes.contains { abs($0.tMs - 236) < 1e-6 })
        XCTAssertTrue(path.keyframes.contains { abs($0.tMs - 408) < 1e-6 })
        XCTAssertGreaterThan(try XCTUnwrap(evaluator.point(at: 0.55)).speed, 0.5)
        try assertMonotonePlayback(evaluator)
    }

    func testTimeDomainFairingRejectsTremorAtIrregularEventRates() throws {
        for frequency in [6.0, 8, 10] {
            let duration = 1_200.0
            var ms = 0.0
            var stroke: [TouchSample] = []
            let intervals = [4.0, 11, 7, 13, 5]
            while ms < duration {
                let t = ms / duration
                let phase = 2 * Double.pi * frequency * ms / 1_000
                stroke.append(TouchSample(id: 1, tMs: ms, x: 0.1 + 0.78 * t + 0.007 * sin(phase),
                                          y: 0.45 + 0.010 * sin(phase)))
                ms += intervals[stroke.count % intervals.count]
            }
            stroke.append(TouchSample(id: 1, tMs: duration, x: 0.88, y: 0.45))
            let path = CurveFitters.fitPath2D(samples: stroke)
            let evaluator = path.evaluator
            var xSquared = 0.0, ySquared = 0.0
            for i in 0..<101 {
                let t = 0.15 + 0.7 * Double(i) / 100
                let p = try XCTUnwrap(evaluator.point(at: t))
                xSquared += pow(p.x - (0.1 + 0.78 * t), 2)
                ySquared += pow(p.y - 0.45, 2)
            }
            XCTAssertLessThan(sqrt(xSquared / 101), 0.0033, "\(frequency) Hz along stroke")
            XCTAssertLessThan(sqrt(ySquared / 101), 0.0038, "\(frequency) Hz across stroke")
            XCTAssertTrue(path.impactTimesMs.isEmpty)
            XCTAssertLessThanOrEqual(path.cubicSegments.count, 3, "\(frequency) Hz cubic count")
        }
    }

    func testShortIntentionalTailSurvivesAndConfirmedLiftOffDoesNotMoveThePath() throws {
        var stroke = samples(duration: 1_000, interval: 8) { t in
            if t <= 0.936 { return (0.2 + 0.6 * t, 0.5) }
            return (0.2 + 0.6 * 0.936, 0.5 + 0.55 * (t - 0.936))
        }
        let drawn = CurveFitters.fitPath2D(samples: stroke)
        let intended = try XCTUnwrap(stroke.last)
        XCTAssertEqual(try XCTUnwrap(drawn.evaluator.point(at: 1)).y, intended.y, accuracy: 1e-8)

        stroke.append(TouchSample(id: 1, tMs: 1_008, x: 0.81, y: 0.65, size: 0.2, state: 6))
        let lifted = CurveFitters.fitPath2D(samples: stroke)
        XCTAssertEqual(try XCTUnwrap(lifted.evaluator.point(at: 1)).x, intended.x, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(lifted.evaluator.point(at: 1)).y, intended.y, accuracy: 1e-8)
        XCTAssertEqual(lifted.rawPoints.last?.y, 0.65)
        XCTAssertGreaterThan(try XCTUnwrap(lifted.fidelity).maxError, 0.1)
    }

    func testFastOffGridAccelerationDoesNotGetAveragedAcrossTimingKnots() throws {
        func position(_ t: Double) -> (x: Double, y: Double) {
            let pulse = min(1, max(0, (t * 700 - 273) / 30))
            return (0.15 + 0.34 * t + 0.25 * pulse * pulse * (3 - 2 * pulse), 0.5)
        }
        let path = CurveFitters.fitPath2D(samples: samples(duration: 700, interval: 4, point: position))
        let evaluator = path.evaluator
        for ms in 250...330 {
            let t = Double(ms) / 700
            let p = try XCTUnwrap(evaluator.point(at: t))
            XCTAssertEqual(p.x, position(t).x, accuracy: 0.024)
        }
        XCTAssertEqual(path.cubicSegments.count, 1)
        try assertMonotonePlayback(evaluator)
    }

    func testStationaryZeroDurationAndDuplicateTimestampsRemainFinite() throws {
        let hold = samples(duration: 300, interval: 8) { _ in (0.24, 0.64) }
        for scale in [0.0, 1, 2] {
            let path = CurveFitters.fitPath2D(samples: hold, timeScale: scale)
            let evaluator = path.evaluator
            XCTAssertEqual(path.fittedArcLength, 0)
            XCTAssertEqual(try XCTUnwrap(path.fidelity).rSquared, 1)
            XCTAssertEqual(evaluator.arcProgress(at: 1), 0)
            let p = try XCTUnwrap(evaluator.point(at: 0.4))
            XCTAssertEqual(p.x, 0.24)
            XCTAssertEqual(p.y, 0.64)
            XCTAssertEqual(p.tMs, 120 * scale)
            XCTAssertEqual(p.speed, 0)
        }

        var duplicate = hold
        duplicate.insert(TouchSample(id: 1, tMs: hold[4].tMs, x: 0.9, y: 0.9), at: 4)
        let fit = CurveFitters.fitPath2D(samples: duplicate)
        XCTAssertEqual(fit.fittedArcLength, 0)
        XCTAssertNil(fit.evaluator.point(at: .nan))
        XCTAssertEqual(fit.evaluator.point(at: -1), fit.evaluator.point(at: 0))
        XCTAssertEqual(fit.evaluator.point(at: 3), fit.evaluator.point(at: 1))
    }

    func testLegacyJSONAndFidelityUseBothAxesAtTheOriginalTimes() throws {
        let old = Data("""
        {
          "arcLength": 0.4, "linearity": 1, "maxPerpDeviation": 0, "keyframes": [],
          "sampledPoints": [
            {"t":0,"tMs":0,"x":0.2,"y":0.4,"dx":0,"dy":0,"speed":4},
            {"t":1,"tMs":100,"x":0.2,"y":0.8,"dx":0,"dy":0.4,"speed":4}
          ]
        }
        """.utf8)
        let path = try JSONDecoder().decode(PathFit.self, from: old)
        let evaluator = path.evaluator
        let preset = PresetStore.builtInPresets[0].toAnalysis()
        let fits = MotionFits(bezier: preset.fits.bezier, spring: preset.fits.spring, bounce: preset.fits.bounce,
                              keyframes: [], path: path, transform: nil, multi: nil)
        let snippets = CodeGenerator.generate(kind: .path, model: .keyframes, timing: preset.timing, fits: fits)
        XCTAssertTrue(snippets.css.contains("translate(0.00000px, 40.00000px)"))
        XCTAssertTrue(snippets.swiftUI.contains("[100.00000, 0.00000, 0.40000, 1.00000, 0.00000]"))
        XCTAssertNil(path.fidelity)
        XCTAssertNil(path.rSquared)
        XCTAssertNil(path.rmse)
        XCTAssertNil(evaluator.arcProgress(at: 0.5))
        XCTAssertEqual(try XCTUnwrap(evaluator.point(at: 0.25)).y, 0.5, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(evaluator.point(at: 0.25)).tMs, 25)

        let reference = [
            PathKeyframe2D(t: 0.75, tMs: 75, x: 0.3, y: 0.4, dx: 0, dy: 0, speed: 0),
            PathKeyframe2D(t: 1, tMs: 100, x: 0.1, y: 0.8, dx: 0, dy: 0, speed: 0)
        ]
        let score = try XCTUnwrap(evaluator.fidelity(against: reference))
        XCTAssertEqual(score.rmse, sqrt(0.11 / 2), accuracy: 1e-12)
        XCTAssertEqual(score.maxError, sqrt(0.1), accuracy: 1e-12)
        XCTAssertEqual(score.rSquared, -0.1, accuracy: 1e-12)
        XCTAssertEqual(score.sampleCount, 2)

        let current = CurveFitters.fitPath2D(samples: samples(duration: 500, interval: 8) { figureEight($0) })
        let encoded = try JSONEncoder().encode(current)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let score2D = try XCTUnwrap(current.fidelity)
        XCTAssertEqual(try XCTUnwrap(json["rSquared"] as? Double), score2D.rSquared, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(json["rmse"] as? Double), score2D.rmse, accuracy: 1e-12)
        XCTAssertEqual(try JSONDecoder().decode(PathFit.self, from: encoded), current)
        XCTAssertEqual(CurveFitters.fitPath2D(samples: samples(duration: 500, interval: 8) { figureEight($0) }), current)
    }

    func testSVGArcLengthsAndAnimatedKeyframesAgreeWithTheEvaluator() throws {
        let stroke = samples(duration: 1_200, interval: 8) { figureEight($0) }
        let frames = stroke.map { TrackpadFrame(tMs: $0.tMs, touches: [$0]) }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, preferredContext: .path))
        let path = try XCTUnwrap(analysis.fits.path)
        XCTAssertEqual(analysis.metrics.primaryAxis, "xy")
        XCTAssertEqual(analysis.metrics.overshootPercent, 0)
        XCTAssertEqual(analysis.metrics.undershootPercent, 0)
        XCTAssertTrue(analysis.compactAgentJSON.contains("rSquared"))
        let evaluator = path.evaluator
        let svg = path.svgPath.split(separator: " ")
        XCTAssertEqual(svg.count, 3 + 7 * path.cubicSegments.count)
        XCTAssertEqual(svg[0], "M")
        for (i, seg) in path.cubicSegments.enumerated() {
            let start = 3 + i * 7
            XCTAssertEqual(svg[start], "C")
            let coordinates = [seg.c1x, seg.c1y, seg.c2x, seg.c2y, seg.p3x, seg.p3y]
            for (j, value) in coordinates.enumerated() {
                XCTAssertEqual(try XCTUnwrap(Double(svg[start + j + 1])), value, accuracy: 5.01e-7)
            }
            var length = 0.0
            var before = (x: seg.p0x, y: seg.p0y)
            for j in 1...512 {
                let p = seg.position(at: Double(j) / 512)
                length += hypot(p.x - before.x, p.y - before.y)
                before = p
            }
            XCTAssertEqual(seg.endArc - seg.startArc, length, accuracy: 2e-6)
        }
        var worst = 0.0
        for (a, b) in zip(path.keyframes, path.keyframes.dropFirst()) {
            XCTAssertLessThan(a.t, b.t)
            for i in 0...10 {
                let f = Double(i) / 10
                let p = try XCTUnwrap(evaluator.point(at: a.t + (b.t - a.t) * f))
                let x = a.x + (b.x - a.x) * f
                let y = a.y + (b.y - a.y) * f
                worst = max(worst, hypot(p.x - x, p.y - y))
            }
        }
        XCTAssertLessThan(worst, 0.004)
        for (raw, fit) in zip(path.rawPoints, path.sampledPoints) {
            XCTAssertEqual(raw.t, fit.t)
            XCTAssertEqual(raw.tMs, fit.tMs)
            XCTAssertEqual(evaluator.point(at: raw.t), fit)
        }

        let snippets = CodeGenerator.generate(kind: .path, model: .keyframes, timing: analysis.timing, fits: analysis.fits)
        XCTAssertTrue(snippets.css.contains("offset-path: path(\"M "))
        XCTAssertTrue(snippets.css.contains("offset-anchor: 0px 0px;"))
        XCTAssertTrue(snippets.css.contains("linear(0.000000 0%"))
        XCTAssertTrue(snippets.css.contains("offset-distance: 100%"))
        let easingStart = try XCTUnwrap(snippets.css.range(of: "linear(")).upperBound
        let easingEnd = try XCTUnwrap(snippets.css[easingStart...].firstIndex(of: ")"))
        let stops = try snippets.css[easingStart..<easingEnd].split(separator: ",").map { stop in
            let fields = stop.split(separator: " ")
            let arc = try XCTUnwrap(Double(fields[0]))
            let t = try XCTUnwrap(Double(fields[1].dropLast())) / 100
            return (t: t, arc: arc)
        }
        for (a, b) in zip(stops, stops.dropFirst()) {
            XCTAssertLessThan(a.t, b.t)
            XCTAssertLessThanOrEqual(a.arc, b.arc)
            let t = (a.t + b.t) / 2
            let error = abs(try XCTUnwrap(evaluator.arcProgress(at: t)) - (a.arc + b.arc) / 2)
            XCTAssertLessThan(error * path.fittedArcLength, 0.004)
        }
        // All six snippets should draw the same size path. A raw 0...1
        // coordinate passed directly to an offset API moves less than a pixel.
        let xs = path.keyframes.map { String(format: "%.6f", ($0.x - path.keyframes[0].x) * 100) }
        let ys = path.keyframes.map { String(format: "%.6f", ($0.y - path.keyframes[0].y) * 100) }
        XCTAssertTrue(snippets.css.contains("path(\"M \(xs[0]) \(ys[0]) "))
        for snippet in [snippets.framerMotion, snippets.reanimated, snippets.remotion] {
            XCTAssertTrue(snippet.contains("[\(xs.joined(separator: ", "))]"))
            XCTAssertTrue(snippet.contains("[\(ys.joined(separator: ", "))]"))
        }
        XCTAssertTrue(snippets.swiftUI.contains("CGPoint(x: \(xs[0]), y: \(ys[0]))"))
        for (x, y) in zip(xs, ys) {
            XCTAssertTrue(snippets.afterEffects.contains("[\(x), \(y)]"))
        }
        for coordinate in xs.dropFirst() + ys.dropFirst() {
            XCTAssertTrue(snippets.swiftUI.contains("LinearKeyframe(\(coordinate), duration:"))
        }
        XCTAssertTrue(snippets.framerMotion.contains("ease: \"linear\""))
        XCTAssertTrue(snippets.swiftUI.contains("KeyframeTrack(\\.y)"))
        XCTAssertTrue(snippets.reanimated.contains("translateY: interpolate"))
        XCTAssertTrue(snippets.remotion.contains("useVideoConfig()"))
        XCTAssertTrue(snippets.afterEffects.contains("prop.setValuesAtTimes(times, positions)"))
    }

    private func assertMonotonePlayback(_ evaluator: PathEvaluator) throws {
        var previous = 0.0
        for i in 0...1_000 {
            let t = Double(i) / 1_000
            let progress = try XCTUnwrap(evaluator.arcProgress(at: t))
            let p = try XCTUnwrap(evaluator.point(at: t))
            XCTAssertGreaterThanOrEqual(progress + 1e-12, previous)
            XCTAssertGreaterThanOrEqual(p.speed, 0)
            XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.speed.isFinite)
            previous = progress
        }
    }

    private func samples(
        duration: Double, interval: Double, point: (Double) -> (x: Double, y: Double)
    ) -> [TouchSample] {
        (Array(stride(from: 0.0, to: duration, by: interval)) + [duration]).map { ms in
            let p = point(ms / duration)
            return TouchSample(id: 1, tMs: ms, x: p.x, y: p.y)
        }
    }

    private func figureEight(_ t: Double) -> (x: Double, y: Double) {
        let phase = 2 * Double.pi * (0.18 * t + 0.82 * t * t * (3 - 2 * t))
        return (0.5 + 0.29 * sin(phase), 0.5 + 0.21 * sin(2 * phase))
    }
}

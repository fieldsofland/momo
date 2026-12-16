import XCTest
@testable import MomoCore

final class MultiGestureTests: XCTestCase {
    func testPanAndZoomAllowIndependentEasingAndTiming() throws {
        func ease(_ u: Double) -> Double { u * u * u * (10 + u * (6 * u - 15)) }
        for (aspect, travel) in [(1.0, 0.30), (15780.0 / 9780, 0.30), (15780.0 / 9780, 0.45)] {
            for heading in [0.0, 90] {
                for turn in [0.0, 40] {
                    for lag in [-0.20, -0.15, -0.10, 0, 0.10, 0.15, 0.20] {
                        let frames = (0...100).map { i -> TrackpadFrame in
                            let t = Double(i * 8), u = t / 800
                            let pan = ease(min(1, max(0, (u + min(0, lag)) / (1 - abs(lag)))))
                            let zoom = lag == 0 ? u : ease(min(1, max(0, (u - max(0, lag)) / (1 - abs(lag)))))
                            let angle = (heading + turn * zoom) * .pi / 180
                            let radius = 0.175 * (1 + 0.5 * zoom)
                            let touches = [-1.0, 1].map { side in
                                TouchSample(id: side < 0 ? 1 : 2, tMs: t,
                                            x: 0.32 + (travel * pan + side * radius * cos(angle)) / aspect,
                                            y: 0.50 + side * radius * sin(angle))
                            }
                            return TrackpadFrame(tMs: t, touches: touches, padAspectRatio: aspect)
                        }
                        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                        XCTAssertEqual(result.detectedKind, turn == 0 ? .scale : .transform)
                        let fit = try XCTUnwrap(result.fits.transform)
                        XCTAssertEqual(fit.endScale, 1 + 0.95 * log(0.625 / 0.45), accuracy: 0.025)
                        XCTAssertEqual(fit.totalRotationDeg, turn, accuracy: 2)
                        XCTAssertEqual(fit.translationX * aspect, travel, accuracy: 0.008)
                        XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
                        // The exported transform must retain the sign of the lead or lag.
                        let mid = fit.sample(at: (400 - result.timing.trimmedLeadMs) / result.timing.durationMs)
                        let panPhase = mid.x * aspect / travel
                        let zoomPhase = expm1((mid.scale - 1) / 0.95) * 0.45 / 0.175
                        if lag != 0 { XCTAssertGreaterThan((panPhase - zoomPhase) * lag, 0.01) }
                    }
                }
            }
        }
    }

    func testDelayedTurnKeepsModestSpacingChangesOnOneLayer() throws {
        let aspect = 15780.0 / 9780
        func phase(_ t: Double, returning: Bool) -> Double {
            let u = min(1, max(0, t / 680))
            let p = u * u * u * (10 + u * (6 * u - 15))
            return returning ? pow(sin(.pi * p), 2) : p
        }
        for returning in [false, true] {
            for lag in [-120.0, 120] {
                for spread in [-0.12, 0, 0.08, 0.25, 0.30, 0.50] {
                    let frames = (0...100).map { i -> TrackpadFrame in
                        let t = Double(i * 8)
                        let pan = phase(t + min(lag, 0), returning: returning)
                        let turn = phase(t - max(lag, 0), returning: returning)
                        let angle = (90 + 40 * turn) * .pi / 180
                        let r = 0.175 * (1 + spread * turn)
                        let touches = [-1.0, 1].map { sign in
                            TouchSample(id: sign < 0 ? 1 : 2, tMs: t,
                                        x: 0.32 + (0.3 * pan + sign * r * cos(angle)) / aspect,
                                        y: 0.5 + sign * r * sin(angle))
                        }
                        return TrackpadFrame(tMs: t, touches: touches, padAspectRatio: aspect)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    let transform = try XCTUnwrap(result.fits.transform)
                    let peak = try XCTUnwrap(transform.keyframes.max { $0.rotationDeg < $1.rotationDeg })
                    XCTAssertEqual(peak.rotationDeg, 40, accuracy: 2)
                    XCTAssertEqual(peak.scale, 1 + 0.95 * log(1 + 0.35 * spread / 0.45), accuracy: 0.02)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
                    let t = (340 + max(lag, 0) - result.timing.trimmedLeadMs) / result.timing.durationMs
                    XCTAssertEqual(transform.sample(at: t).rotationDeg, returning ? 40 : 20, accuracy: 2)
                }
            }
        }
    }

    func testPhysicalLoopStaggersKeepSpecimenPeakOrder() throws {
        for aspect in [1.0, 15780.0 / 9780, 1.85] {
            for delay in [40.0, 80, 120] {
                let frames = (0...Int((600 + delay) / 8)).map { i -> TrackpadFrame in
                    let t = Double(i * 8)
                    let touches = [0, 1].map { index -> TouchSample in
                        let phase = min(1, max(0, (t - delay * Double(index)) / 600))
                        let angle = 2 * Double.pi * phase
                        return TouchSample(id: index + 1, tMs: t,
                                           x: 0.5 + 0.1 * (1 - cos(angle)) / aspect,
                                           y: 0.25 + 0.4 * Double(index) + 0.1 * sin(angle))
                    }
                    return TrackpadFrame(tMs: t, touches: touches, padAspectRatio: aspect)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                var peaks: [Double] = []
                for (index, track) in tracks.enumerated() {
                    let progress = track.sampled.map {
                        track.specimenProgress(at: $0.t, padAspectRatio: result.timing.padAspectRatio)
                    }
                    XCTAssertGreaterThan(try XCTUnwrap(progress.min()), -0.01)
                    let peak = try XCTUnwrap(progress.indices.max { progress[$0] < progress[$1] })
                    let time = result.timing.trimmedLeadMs + track.onsetMs + track.sampled[peak].tMs
                    XCTAssertEqual(time, 300 + delay * Double(index), accuracy: 10)
                    peaks.append(time)
                }
                XCTAssertEqual(try XCTUnwrap(peaks.last) - (try XCTUnwrap(peaks.first)), delay, accuracy: 14)
            }
        }
    }

    func testTurnCanLeadThePanWithNearlyParallelFingerPaths() throws {
        let aspect = 15780.0 / 9780
        for linear in [false, true] {
            for heading in [90.0, 150] {
                let frames = (0...100).map { i -> TrackpadFrame in
                    let u = Double(i) / 100
                    let v = max(0, (u - (linear ? 0 : 0.2)) / (linear ? 1 : 0.8))
                    let pan = v * v * v * (10 + v * (6 * v - 15))
                    let w = min(1, u / 0.8)
                    let turn = linear ? u : w * w * w * (10 + w * (6 * w - 15))
                    let angle = (heading + 25 * turn) * .pi / 180
                    let r = 0.175 * (1 + 0.06 * turn)
                    let contacts = [-1.0, 1].map { sign in
                        TouchSample(id: sign < 0 ? 1 : 2, tMs: u * 800,
                                    x: 0.32 + (0.3 * pan + sign * r * cos(angle)) / aspect,
                                    y: 0.5 + sign * r * sin(angle))
                    }
                    return TrackpadFrame(tMs: u * 800, touches: contacts, padAspectRatio: aspect)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                let fit = try XCTUnwrap(result.fits.transform)
                XCTAssertEqual(result.detectedKind, .rotation)
                XCTAssertEqual(fit.totalRotationDeg, 25, accuracy: 1)
                XCTAssertEqual(fit.translationX * aspect, 0.30, accuracy: 0.005)
                if linear { XCTAssertEqual(result.timing.durationMs, 800, accuracy: 8) }
            }
        }
    }

    func testPanWithZoomOrTurnCanBeginBeforeTheSecondContactLands() throws {
        let aspect = 15780.0 / 9780
        for steps in [30, 63, 120] {
            for power in [1.0, 3] {
                for (turn, spread) in [(0.0, 0.5), (40.0, 0.06), (90.0, 0.25)] {
                    let frames = (0...steps).map { i -> TrackpadFrame in
                        let u = Double(i) / Double(steps)
                        let p = 1 - pow(1 - u, power), t = u * 500
                        let radius = 0.175 * (1 + spread * p)
                        let angle = (90 + turn * p) * .pi / 180
                        let sides = i == 0 ? [-1.0] : [-1.0, 1.0]
                        let touches = sides.map { side in
                            TouchSample(id: side < 0 ? 1 : 2, tMs: t,
                                        x: 0.3 + (0.32 * p + side * radius * cos(angle)) / aspect,
                                        y: 0.5 + side * radius * sin(angle))
                        }
                        return TrackpadFrame(tMs: t, touches: touches, padAspectRatio: aspect)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    let fit = try XCTUnwrap(result.fits.transform)
                    let landing = 1 - pow(1 - 1 / Double(steps), power)
                    let ratio = (0.45 + 0.35 * spread) / (0.45 + 0.35 * spread * landing)
                    XCTAssertEqual(result.timing.trimmedLeadMs, 500 / Double(steps), accuracy: 0.001)
                    XCTAssertEqual(fit.translationX * aspect, 0.32 * (1 - landing), accuracy: 0.006)
                    XCTAssertEqual(fit.totalRotationDeg, turn * (1 - landing), accuracy: 2)
                    XCTAssertEqual(fit.endScale, 1 + 0.95 * log(ratio), accuracy: 0.015)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
                }
            }
        }
    }

    func testEqualPhysicalDistancesGiveEachStaggerTheSameWeight() throws {
        let aspect = 15780.0 / 9780
        let frames = (0...100).map { i -> TrackpadFrame in
            let t = Double(i * 8)
            let u = min(1, max(0, (t - (i < 50 ? 0 : 480)) / 320))
            let touch = i < 50
                ? TouchSample(id: 1, tMs: t, x: 0.15 + 0.25 * u / aspect, y: 0.20)
                : TouchSample(id: 2, tMs: t, x: 0.7, y: 0.50 + 0.25 * u)
            return TrackpadFrame(tMs: t, touches: [touch], padAspectRatio: aspect)
        }
        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        let tracks = try XCTUnwrap(result.fits.multi?.tracks)
        XCTAssertEqual(result.detectedKind, .multi)
        XCTAssertEqual(tracks.count, 2)
        for track in tracks {
            XCTAssertEqual(try XCTUnwrap(track.sampled.first { $0.t > 0.5 }).speed, 0.25 / 0.32, accuracy: 0.02)
        }
        XCTAssertEqual(try XCTUnwrap(result.rawCurve.first { $0.t >= 0.5 }).value, 0.5, accuracy: 0.01)
    }

    func testMatchingReturnsUseOutboundAndInboundCrossingsForLayerOrder() throws {
        for delay in [24.0, 40, 64] {
            for loops in [true, false] {
                let frames = capture(through: 800 + 2 * delay) { t in
                    [9, 7, 2].enumerated().map { i, id in
                        let u = min(1, max(0, (t - 80 - delay * Double(i)) / 600))
                        let phase = CurveMath.evalCubicBezier(x: u, x1: 0.65, y1: 0, x2: 0.35, y2: 1)
                        let tremor = 0.016 * Double.pi * t + Double(i)
                        let x = 0.25 + 0.18 * pow(sin(.pi * phase), 2)
                        let y = 0.25 * Double(i + 1) + (loops ? 0.09 * sin(2 * .pi * phase) : 0)
                        return TouchSample(id: id, tMs: t, x: x + 0.0006 * cos(tremor), y: y + 0.0006 * sin(tremor))
                    }
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                let objects = try XCTUnwrap(result.fits.multi)
                XCTAssertEqual(objects.tracks.map(\.fingerId), [9, 7, 2])
                XCTAssertEqual(objects.averageStaggerMs, delay, accuracy: 8)
            }
        }
    }

    func testPhysicalPanZoomAndReturningTurnsOnRectangularPads() throws {
        for aspect in [1.25, 15780.0 / 9780, 1.85] {
            for start in [0.0, 90, 135] {
                for (degrees, zoom, returning) in [(45.0, 0.0, false), (90, 0, false),
                                                    (40, 0.04, true), (35, 0.6, false), (0, 0.6, false)] {
                    let frames = (0...100).map { i -> TrackpadFrame in
                        let u = Double(i) / 100, t = Double(i * 8)
                        let p = u * u * (3 - 2 * u)
                        let motion = returning ? sin(.pi * p) : p
                        let r = 0.1 * (1 + zoom * motion)
                        let angle = (start + degrees * motion) * .pi / 180
                        let touches = [-1.0, 1].map { side in
                            TouchSample(id: side < 0 ? 1 : 2, tMs: t,
                                        x: 0.34 + 0.25 * p + side * r * cos(angle) / aspect,
                                        y: 0.5 + side * r * sin(angle))
                        }
                        return TrackpadFrame(tMs: t, touches: touches, padAspectRatio: aspect)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    let expected: MotionKind = degrees == 0 ? .scale : (zoom > 0.2 ? .transform : .rotation)
                    XCTAssertEqual(result.detectedKind, expected)
                    let fit = try XCTUnwrap(result.fits.transform)
                    let peak = fit.sample(at: returning ? 0.5 : 1)
                    XCTAssertEqual(peak.rotationDeg, degrees, accuracy: 2)
                    XCTAssertEqual(peak.scale, 1 + 0.95 * log(1 + 2 * zoom / 3), accuracy: 0.012)
                    XCTAssertEqual(fit.totalRotationDeg, returning ? 0 : degrees, accuracy: 2)
                    XCTAssertEqual(fit.translationX, 0.25, accuracy: 0.005)
                    XCTAssertEqual(result.timing.padAspectRatio, aspect)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
                    let offset = String(format: "%.5fpx", fit.translationX * aspect * 100)
                    XCTAssertTrue(result.snippets.css.contains(offset))
                    XCTAssertTrue(result.snippets.framerMotion.contains(offset))
                    if start == 90 {
                        let gate = FreeformQualityGate.evaluate(result, frames: frames)
                        XCTAssertTrue(gate.passed, "\(aspect) \(degrees)° zoom \(zoom) \(gate.headline)")
                    }
                }
            }
        }
    }

    func testRotationCanLeadThePanOnNearlyStraightContactTracks() throws {
        let aspect = 15780.0 / 9780
        for hz in [60, 125, 240] {
            let count = hz * 4 / 5
            let frames = (0...count).map { index -> TrackpadFrame in
                let u = Double(index) / Double(count)
                let p = u * u * (3 - 2 * u), t = 800 * u
                let theta = (120 + 40 * pow(p, 0.75)) * .pi / 180
                let radius = 0.1 * (1 + 0.08 * p)
                let touches = [-1.0, 1].map { side in
                    TouchSample(id: side < 0 ? 1 : 2, tMs: t,
                                x: 0.34 + 0.25 * p + side * radius * cos(theta) / aspect,
                                y: 0.5 + side * radius * sin(theta))
                }
                return TrackpadFrame(tMs: t, touches: touches, padAspectRatio: aspect)
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .rotation)
            let fit = try XCTUnwrap(result.fits.transform)
            XCTAssertEqual(fit.totalRotationDeg, 40, accuracy: 2)
            XCTAssertEqual(fit.sample(at: 0.5).rotationDeg, 40 * pow(0.5, 0.75), accuracy: 2)
            XCTAssertEqual(fit.translationX, 0.25, accuracy: 0.005)
            XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
        }
    }

    func testPhysicalPivotsPreserveAngleAndRadiusAcrossHeadings() throws {
        for aspect in [1.2, 1.61, 1.9] {
            for offset in [0.0, 45, 90, 135] {
                let frames = (0...64).map { i -> TrackpadFrame in
                    let t = Double(i * 8)
                    let a = (offset + 90.0 * Double(i) / 64) * Double.pi / 180
                    let samples = [TouchSample(id: 1, tMs: t, x: 0.5, y: 0.5),
                                   TouchSample(id: 2, tMs: t, x: 0.5 + 0.34 * cos(a) / aspect,
                                               y: 0.5 + 0.34 * sin(a))]
                    return TrackpadFrame(tMs: t, touches: samples, padAspectRatio: aspect)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                let fit = try XCTUnwrap(result.fits.transform)
                XCTAssertEqual(result.detectedKind, .rotation)
                XCTAssertEqual(fit.totalRotationDeg, 90, accuracy: 1)
                XCTAssertEqual(fit.minScale, 1, accuracy: 0.002)
                XCTAssertEqual(fit.maxScale, 1, accuracy: 0.002)
            }
        }
    }

    func testPinchRetainsBothChangesOfDirectionAndIgnoresGrazingContacts() throws {
        let frames = capture(through: 400) { t in
            let amount = t <= 120 ? -0.08 * t / 120 : -0.08 + 0.11 * min(1, (t - 120) / 160)
            let radius = 0.17 + amount
            var touches = [TouchSample(id: 9, tMs: t, x: 0.51 - radius, y: 0.48)]
            if t != 104 && t != 112 {
                touches.append(TouchSample(id: 3, tMs: t, x: 0.51 + radius, y: 0.48))
            }
            if (80...96).contains(t) { touches.append(TouchSample(id: 12, tMs: t, x: 0.995, y: 0.99)) }
            return touches
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, timeScale: 1.5))
        let fit = try XCTUnwrap(analysis.fits.transform)
        XCTAssertEqual(analysis.detectedKind, .scale)
        XCTAssertEqual(analysis.fits.multi?.objectCount, 2)
        XCTAssertEqual(fit.anchorX, 0.51, accuracy: 0.002)
        XCTAssertEqual(fit.anchorY, 0.48, accuracy: 0.002)
        XCTAssertEqual(fit.startScale, 1, accuracy: 1e-9)
        XCTAssertLessThan(fit.minScale, 0.65)
        XCTAssertGreaterThan(fit.endScale, 1.10)
        XCTAssertEqual(fit.totalRotationDeg, 0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(fit.sampled.last).tMs, analysis.timing.scaledDurationMs, accuracy: 1e-6)
        XCTAssertEqual(analysis.timing.rawDurationMs, 400)
        XCTAssertEqual(analysis.timing.scaledDurationMs, 420, accuracy: 24)
        XCTAssertTrue(analysis.snippets.css.contains("transform-origin: 51.00000% 48.00000%"))
        XCTAssertTrue(analysis.snippets.css.contains("rotate(0.00000deg) scale("))
    }

    func testRotationUnwrapsPastOneTurnAndPlaysTheReturn() throws {
        let frames = capture(through: 720) { t in
            let degrees: Double
            if t < 480 { degrees = 165 + 420 * (t / 480) }
            else { degrees = 585 - 75 * min(1, (t - 480) / 120) }
            return self.pair(at: t, radius: 0.16, degrees: degrees, midpointX: 0.48 + 0.09 * t / 720)
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        let fit = try XCTUnwrap(analysis.fits.transform)
        XCTAssertEqual(analysis.detectedKind, .rotation)
        XCTAssertEqual(fit.totalRotationDeg, 345, accuracy: 0.5)
        XCTAssertGreaterThan(fit.sampled.map(\.rotationDeg).max() ?? 0, 410)
        XCTAssertGreaterThan(fit.sample(at: 480 / analysis.timing.durationMs).rotationDeg, 410)
        XCTAssertEqual(try XCTUnwrap(fit.keyframes.map(\.rotationDeg).max()),
                       try XCTUnwrap(fit.sampled.map(\.rotationDeg).max()), accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(fit.sampled.first).rotationDeg, 0, accuracy: 1e-6)
        XCTAssertEqual(fit.anchorX, try XCTUnwrap(frames.first).touches.map(\.x).reduce(0, +) / 2, accuracy: 0.01)
        XCTAssertEqual(fit.translationX, 0.09 * analysis.timing.durationMs / 720, accuracy: 0.003)
        XCTAssertEqual(fit.endScale, 1, accuracy: 0.003)
        XCTAssertTrue(analysis.snippets.afterEffects.contains("transform.rotation.setValueAtTime"))
        XCTAssertTrue(analysis.snippets.remotion.contains("transformOrigin:"))
    }

    func testPivotAroundOneRestingFingerUsesMotionOnset() throws {
        let frames = capture(through: 520) { t in
            let u = min(1, max(0, (t - 120) / 320))
            let angle = u * .pi / 2
            return [
                TouchSample(id: 1, tMs: t, x: 0.38, y: 0.48),
                TouchSample(id: 2, tMs: t, x: 0.38 + 0.19 * cos(angle), y: 0.48 + 0.19 * sin(angle))
            ]
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        let fit = try XCTUnwrap(analysis.fits.transform)
        XCTAssertEqual(analysis.detectedKind, .rotation)
        XCTAssertEqual(analysis.timing.trimmedLeadMs, 120, accuracy: 8)
        XCTAssertEqual(fit.anchorX, 0.475, accuracy: 0.005)
        XCTAssertEqual(fit.anchorY, 0.48, accuracy: 0.005)
        XCTAssertEqual(fit.totalRotationDeg, 90, accuracy: 1)
        XCTAssertEqual(fit.endScale, 1, accuracy: 0.001)
    }

    func testPivotClassificationIsIndependentOfTheAnchorPosition() throws {
        for anchor in [0.2, 0.31, 0.38, 0.41, 0.50] {
            for radius in [0.34, 0.45] {
                let frames = capture(through: 520) { t in
                    let angle = min(1, max(0, (t - 120) / 320)) * .pi / 2
                    return [
                        TouchSample(id: 1, tMs: t, x: anchor, y: 0.48),
                        TouchSample(id: 2, tMs: t, x: anchor + radius * cos(angle), y: 0.48 + radius * sin(angle))
                    ]
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .rotation)
                let fit = try XCTUnwrap(result.fits.transform)
                XCTAssertEqual(fit.totalRotationDeg, 90, accuracy: 1)
                XCTAssertEqual(fit.translationX, -radius / 2, accuracy: 0.002)
                XCTAssertEqual(fit.translationY, radius / 2, accuracy: 0.002)
            }
        }
    }

    func testNearCoincidentFingersDoNotInventAHalfTurn() throws {
        let frames = capture(through: 320) { t in
            self.pair(at: t, radius: 0.15 * (1 - 2 * t / 320), degrees: 0, midpointX: 0.5)
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        let fit = try XCTUnwrap(analysis.fits.transform)
        XCTAssertEqual(analysis.detectedKind, .scale)
        XCTAssertEqual(fit.endScale, 1, accuracy: 0.015)
        XCTAssertLessThan(fit.minScale, 0.5)
        XCTAssertTrue(fit.sampled.allSatisfy { abs($0.rotationDeg) < 0.01 })
    }

    func testPairedPlaybackEndsOnFirstLiftAndKeepsPerTrackTimeline() throws {
        let frames = capture(through: 480) { t in
            let contacts = self.pair(at: t, radius: 0.12 + 0.11 * min(1, t / 440), degrees: 0, midpointX: 0.5)
            if t <= 320 { return contacts }
            if t <= 440 { return [contacts[0]] }
            return []
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, timeScale: 0.5))
        let fit = try XCTUnwrap(analysis.fits.transform)
        let tracks = try XCTUnwrap(analysis.fits.multi).tracks
        XCTAssertEqual(analysis.timing.rawDurationMs, 480)
        XCTAssertEqual(analysis.timing.durationMs, 320)
        XCTAssertEqual(analysis.timing.trimmedTailMs, 160)
        XCTAssertEqual(analysis.timing.scaledDurationMs, 160)
        XCTAssertEqual(try XCTUnwrap(fit.sampled.last).tMs, 160, accuracy: 1e-6)
        XCTAssertEqual(tracks.map(\.durationMs), [220, 160])
    }

    func testMovementOnsetsRatherThanLandingTimesAndLatestMovementControlsDuration() throws {
        let frames = capture(through: 720) { t in
            var touches: [TouchSample] = []
            if t <= 440 {
                let local = min(1, max(0, (t - 152) / 232))
                touches.append(TouchSample(id: 9, tMs: t, x: 0.16 + 0.48 * local, y: 0.35))
            }
            if t >= 80 && t <= 680 {
                let local = min(1, max(0, (t - 256) / 400))
                let x = 0.19 + 0.53 * local
                let y = 0.67 + 0.12 * sin(2 * .pi * local)
                touches.append(TouchSample(id: 1, tMs: t, x: x, y: y))
            }
            return touches
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, timeScale: 1.25))
        let multi = try XCTUnwrap(analysis.fits.multi)
        XCTAssertEqual(analysis.detectedKind, .multi)
        XCTAssertNil(analysis.fits.transform)
        XCTAssertEqual(multi.tracks.map(\.fingerId), [9, 1])
        XCTAssertEqual(multi.staggerDelaysMs[0], 0)
        XCTAssertEqual(multi.staggerDelaysMs[1], 130, accuracy: 10)
        XCTAssertEqual(analysis.timing.trimmedLeadMs, 152, accuracy: 8)
        XCTAssertEqual(analysis.timing.trimmedTailMs, 64, accuracy: 20)
        XCTAssertEqual(multi.tracks[0].durationMs / 1.25, 232, accuracy: 20)
        XCTAssertEqual(multi.tracks[1].durationMs / 1.25, 400, accuracy: 20)
        XCTAssertEqual(multi.tracks.map { $0.onsetMs + $0.durationMs }.max(), analysis.timing.scaledDurationMs)
        for track in multi.tracks {
            let first = try XCTUnwrap(track.sampled.first)
            let last = try XCTUnwrap(track.sampled.last)
            XCTAssertEqual(first.tMs, 0)
            XCTAssertEqual(first.dx, 0)
            XCTAssertEqual(first.dy, 0)
            XCTAssertEqual(last.tMs, track.durationMs, accuracy: 1e-6)
            XCTAssertEqual(last.dx, track.deltaX, accuracy: 1e-8)
            XCTAssertEqual(last.dy, track.deltaY, accuracy: 1e-8)
        }
        XCTAssertGreaterThan(multi.tracks[1].sampled.map(\.y).max() ?? 0, 0.77)
        XCTAssertEqual(analysis.metrics.primaryAxis, "tracks")
        XCTAssertEqual(analysis.metrics.overshootPercent, 0)
        XCTAssertEqual(analysis.metrics.reversalCount, 0)
        XCTAssertTrue(analysis.snippets.css.contains("130.00000ms both"))
        XCTAssertTrue(analysis.snippets.framerMotion.contains("delay: 0.13000"))
        XCTAssertTrue(analysis.snippets.swiftUI.contains("[130.00000, 0.00000, 0.00000, 1.00000, 0.00000]"))
    }

    func testStableTiesAndIndependentPathsThatReversePastTheirEndpoint() throws {
        let frames = capture(through: 480) { t in
            let u = t / 480
            let x = 0.13 + 0.37 * sin(.pi * u) + 0.13 * u
            return [TouchSample(id: 8, tMs: t, x: x, y: 0.26), TouchSample(id: 2, tMs: t, x: x, y: 0.64)]
        }
        let reversed = frames.map { TrackpadFrame(tMs: $0.tMs, touches: Array($0.touches.reversed())) }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .multi)
        XCTAssertNil(analysis.fits.transform)
        let multi = try XCTUnwrap(analysis.fits.multi)
        XCTAssertEqual(multi.tracks.map(\.fingerId), [2, 8])
        XCTAssertEqual(multi, MotionAnalyzer.analyze(frames: reversed)?.fits.multi)
        XCTAssertEqual(analysis.metrics.overshootPercent, 0)
        XCTAssertEqual(analysis.metrics.undershootPercent, 0)
        XCTAssertTrue(zip(analysis.rawCurve, analysis.rawCurve.dropFirst()).allSatisfy { $0.value <= $1.value })
        XCTAssertGreaterThan(multi.tracks[0].sampled.map(\.x).max() ?? 0, 0.5)
        XCTAssertEqual(try XCTUnwrap(multi.tracks[0].sampled.last).x, 0.26, accuracy: 0.01)
    }

    func testExportUsesReducedKeysAndSupportsLegacyTrackStorage() throws {
        for pinch in [false, true] {
            let frames = capture(through: 640) { t in
                let u = t / 640
                let d = 0.12 * u * u * (3 - 2 * u)
                return [TouchSample(id: 3, tMs: t, x: 0.25 + (pinch ? -d : d), y: 0.5),
                        TouchSample(id: 5, tMs: t, x: 0.75 + d, y: 0.5)]
            }
            let a = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            let tracks = try XCTUnwrap(a.fits.multi?.tracks)
            let keys = a.fits.transform?.keyframes.count ?? tracks.reduce(0) { $0 + $1.keyframes.count }
            let samples = a.fits.transform?.sampled.count ?? tracks.reduce(0) { $0 + $1.sampled.count }
            XCTAssertLessThan(keys, samples)
            XCTAssertEqual(a.snippets.css.components(separatedBy: "{ transform: translate(").count - 1, keys)
            let data = try JSONEncoder().encode(a.fits)
            for omit in ["keyframes", "sampled"] {
                var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                if var transform = json["transform"] as? [String: Any] {
                    transform[omit] = []
                    json["transform"] = transform
                }
                var multi = try XCTUnwrap(json["multi"] as? [String: Any])
                var entries = try XCTUnwrap(multi["tracks"] as? [[String: Any]])
                for i in entries.indices { entries[i][omit] = [] }
                multi["tracks"] = entries
                json["multi"] = multi
                let fits = try JSONDecoder().decode(MotionFits.self, from: JSONSerialization.data(withJSONObject: json))
                let code = CodeGenerator.generate(kind: a.detectedKind, model: .keyframes, timing: a.timing, fits: fits)
                XCTAssertEqual(code.css.components(separatedBy: "{ transform: translate(").count - 1,
                               omit == "sampled" ? keys : samples)
            }
        }
    }

    func testSmallPerpendicularDriftDoesNotHideAReturningCard() throws {
        let frames = capture(through: 800) { t in
            let u = t / 800
            return [1, 2].map { id in
                TouchSample(id: id, tMs: t, x: 0.2 + 0.48 * sin(.pi * u), y: 0.3 * Double(id) + 0.003 * u)
            }
        }
        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(result.detectedKind, .multi)
        for track in try XCTUnwrap(result.fits.multi?.tracks) {
            XCTAssertEqual(track.specimenProgress(at: 0), 0, accuracy: 0.01)
            XCTAssertGreaterThan(track.specimenProgress(at: 0.5), 0.95)
            XCTAssertEqual(track.specimenProgress(at: 1), 0, accuracy: 0.01)
        }
    }

    func testRestingContactsNeverBridgeAReusedHardwareID() throws {
        for id in [3, 4] {
            for moving in [0, 1, 2] {
                let frames = capture(through: 496) { t in
                    if t <= 160 {
                        let x = 0.1 + (moving == 1 ? 0.2 * t / 160 : 0)
                        return [TouchSample(id: 3, tMs: t, x: x, y: 0.3, state: t == 160 ? 6 : 5)]
                    }
                    if t >= 336 {
                        let x = 0.8 - (moving == 2 ? 0.2 * (t - 336) / 160 : 0)
                        return [TouchSample(id: id, tMs: t, x: x, y: 0.8, state: t == 336 ? 4 : 5)]
                    }
                    return []
                }
                let runs = SignalProcessor.extractTracks(from: frames)
                XCTAssertEqual(runs.count, 2)
                let fit = MotionAnalyzer.analyze(frames: frames)
                if moving == 0 {
                    XCTAssertNil(fit)
                } else {
                    let result = try XCTUnwrap(fit)
                    XCTAssertEqual(result.detectedKind, .easing)
                    XCTAssertEqual(result.timing.durationMs, 160)
                    XCTAssertEqual(result.timing.trimmedLeadMs, moving == 1 ? 0 : 336)
                    let gate = FreeformQualityGate.evaluate(result, frames: frames)
                    XCTAssertTrue(gate.passed, gate.headline)
                    XCTAssertEqual(try XCTUnwrap(result.fits.path?.rawPoints.first).x, moving == 1 ? 0.1 : 0.8)
                }
            }
        }
    }

    func testShortContactGapsWithoutBreakEventsDoNotJoinTapsOrSwipes() throws {
        for gap in [16.0, 32, 48] {
            let secondStart = 160 + gap
            for moving in [0, 1, 2, 3] {
                let frames = capture(through: secondStart + 160) { t in
                    if t <= 160 {
                        let x = 0.1 + (moving & 1 == 1 ? 0.2 * t / 160 : 0)
                        return [TouchSample(id: 3, tMs: t, x: x, y: 0.3)]
                    }
                    if t >= secondStart {
                        let x = 0.8 - (moving & 2 == 2 ? 0.2 * (t - secondStart) / 160 : 0)
                        return [TouchSample(id: 3, tMs: t, x: x, y: 0.8)]
                    }
                    return []
                }
                for stream in [frames, frames.filter({ !$0.touches.isEmpty })] {
                    XCTAssertEqual(SignalProcessor.extractTracks(from: stream).count, 2)
                    let result = MotionAnalyzer.analyze(frames: stream)
                    switch moving {
                    case 0:
                        XCTAssertNil(result)
                    case 3:
                        let tracks = try XCTUnwrap(result?.fits.multi?.tracks)
                        XCTAssertEqual(tracks.map(\.onsetMs), [0, secondStart])
                        XCTAssertEqual(tracks.map(\.durationMs), [160, 160])
                    default:
                        let swipe = try XCTUnwrap(result)
                        XCTAssertEqual(swipe.detectedKind, .easing)
                        XCTAssertEqual(swipe.timing.durationMs, 160)
                        XCTAssertEqual(swipe.timing.trimmedLeadMs, moving == 1 ? 0 : secondStart)
                    }
                }
            }
        }
    }

    func testMissingFramesDistinguishNearbyRestingContactsFromAFastSwipe() throws {
        for gap in [8.0, 16, 32] {
            let frames = capture(through: 320 + gap) { t in
                if t > 160 && t < 160 + gap { return [] }
                return [TouchSample(id: 3, tMs: t, x: t <= 160 ? 0.2 : 0.25, y: 0.3)]
            }.filter { !$0.touches.isEmpty }
            XCTAssertNil(MotionAnalyzer.analyze(frames: frames))
        }

        let swipe = capture(through: 320) { t in
            [TouchSample(id: 3, tMs: t, x: 0.1 + 0.8 * t / 320, y: 0.3)]
        }.filter { $0.tMs <= 160 || $0.tMs >= 192 }
        XCTAssertEqual(SignalProcessor.extractTracks(from: swipe).count, 1)
        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: swipe))
        XCTAssertEqual(result.timing.durationMs, 320)
        XCTAssertEqual(result.detectedKind, .easing)

        // A changing contact patch can move the centroid abruptly while
        // the finger is already moving, as in the mp_hdg5st pinch.
        let continuous = capture(through: 400) { t in
            let y = 0.2 + 0.0002 * t + (t >= 128 ? 0.07 : 0)
            return [TouchSample(id: 9, tMs: t, x: 0.4, y: y, size: t < 128 ? 1.4 : 0.72, state: 4)]
        }
        XCTAssertEqual(SignalProcessor.extractTracks(from: continuous).count, 1)
    }

    func testAStationaryTapCannotAddALegToASwipeAcrossAnUnreportedGap() throws {
        for gap in [16.0, 32, 48] {
            for tapFirst in [false, true] {
                for offset in [0.04, 0.12] {
                    let duration = 320 + gap
                    let frames = capture(through: duration) { t in
                        let time = tapFirst ? duration - t : t
                        if time <= 160 {
                            return [TouchSample(id: 3, tMs: t, x: 0.2 + 0.3 * time / 160, y: 0.5)]
                        }
                        if time >= 160 + gap {
                            return [TouchSample(id: 3, tMs: t, x: 0.5, y: 0.5 + offset)]
                        }
                        return []
                    }.filter { !$0.touches.isEmpty }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .easing)
                    XCTAssertEqual(result.timing.durationMs, 160)
                    let path = try XCTUnwrap(result.fits.path)
                    XCTAssertTrue(path.impactTimesMs.isEmpty)
                    XCTAssertTrue(path.keyframes.allSatisfy { abs($0.y - 0.5) < 1e-6 })
                }
            }
        }
    }

    func testDelayedCopiesOfAContourStayOnSeparateLayers() throws {
        let aspect = 15780.0 / 9780
        for hz in [60.0, 125, 240] {
            for heading in [45.0, 90, 135] {
                for bow in [-0.06, 0.02, 0.04, 0.12] {
                    let angle = heading * .pi / 180
                    let frames = stride(from: 0.0, through: 560, by: 1000 / hz).map { t -> TrackpadFrame in
                        var touches: [TouchSample] = []
                        for i in 0...1 {
                            if i == 1 && bow < 0 && t < 80 { continue }
                            let u = max(0, min(1, (t - 80 * Double(i + 1)) / 320))
                            let progress = u * u * (3 - 2 * u)
                            let spacing = 0.25 * (Double(i) - 0.5)
                            let travel = i == 0 || bow == 0.02 ? 0.35 : 0.315
                            let x = spacing * cos(angle) + travel * progress
                            let y = spacing * sin(angle) + travel * bow * sin(.pi * progress)
                            touches.append(TouchSample(id: i + 1, tMs: t, x: 0.35 + x / aspect, y: 0.5 + y))
                        }
                        return TrackpadFrame(tMs: t, touches: touches, padAspectRatio: aspect)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .multi)
                    XCTAssertNil(result.fits.transform)
                    let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                    XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                    XCTAssertEqual(tracks[1].onsetMs, 80, accuracy: 1000 / hz + 1)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
                }
            }
        }
    }

    func testDelayedCurvedSwipesKeepTheirWindupAndOvershootOnSeparateLayers() throws {
        let aspect = 15780.0 / 9780
        func smooth(_ t: Double) -> Double {
            let u = min(1, max(0, t))
            return u * u * (3 - 2 * u)
        }
        for (windup, overshoot) in [(0.0, 0.03), (0.03, 0), (0.08, 0.12)] {
            for hz in [60.0, 125, 240] {
                for heading in [0.0, 45, 90, 135] {
                    let angle = heading * .pi / 180
                    let frames = stride(from: 0.0, through: 560, by: 1000 / hz).map { time -> TrackpadFrame in
                        var touches: [TouchSample] = []
                        for i in 0...1 {
                            let u = (time - 80 * Double(i + 1)) / 320
                            let start = windup > 0 ? 0.25 : 0.0
                            let end = overshoot > 0 ? 0.75 : 1.0
                            let travel = (1 + windup + overshoot) * smooth((u - start) / (end - start))
                            let progress = travel - windup * smooth(4 * u) - overshoot * smooth(4 * u - 3)
                            let spacing = 0.25 * (Double(i) - 0.5)
                            let slant = heading == 45 && i == 1 ? 15.0 * .pi / 180 : 0
                            let bow = 0.02 * sin(.pi * progress)
                            let x = spacing * cos(angle) + 0.35 * (progress * cos(slant) - bow * sin(slant))
                            let y = spacing * sin(angle) + 0.35 * (progress * sin(slant) + bow * cos(slant))
                            touches.append(TouchSample(id: 2 - i, tMs: time, x: 0.35 + x / aspect, y: 0.5 + y))
                        }
                        return TrackpadFrame(tMs: time, touches: touches, padAspectRatio: aspect)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .multi)
                    XCTAssertNil(result.fits.transform)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
                    let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                    XCTAssertEqual(tracks.map(\.fingerId), [2, 1])
                    XCTAssertEqual(tracks[1].onsetMs, 80, accuracy: 1000 / hz + 1)
                    for track in tracks {
                        let slant = heading == 45 && track.fingerId == 1 ? 15.0 * .pi / 180 : 0
                        let progress = track.keyframes.map { ($0.dx * aspect * cos(slant) + $0.dy * sin(slant)) / 0.35 }
                        XCTAssertEqual(try XCTUnwrap(progress.min()), -windup, accuracy: 0.015)
                        XCTAssertEqual(try XCTUnwrap(progress.max()), 1 + overshoot, accuracy: 0.015)
                        XCTAssertEqual(try XCTUnwrap(progress.last), 1, accuracy: 0.015)
                    }
                }
            }
        }
    }

    func testDelayedBackOutsAndDampedStrokesRemainTwoLayers() throws {
        let aspect = 15780.0 / 9780
        // The cubic reaches 1 + 4k³ / (27(k+1)²) before settling.
        let backOuts = [0.901217, 1.165295, 1.5, 1.70154, 1.892304].map { k in
            { (u: Double) in 1 + (k + 1) * pow(u - 1, 3) + k * pow(u - 1, 2) }
        }
        let damped = [0.6, 0.7].map { ratio in
            let frequency = sqrt(1 - ratio * ratio)
            return { (u: Double) in
                let angle = 12 * frequency * u
                return 1 - exp(-12 * ratio * u) * (cos(angle) + ratio / frequency * sin(angle))
            }
        }
        for curve in backOuts + damped {
            for (lag, heading, bow) in [(40.0, 0.0, 0.0), (80, 60, 0.02), (120, 120, 0.02)] {
                let angle = heading * .pi / 180
                let frames = stride(from: 0.0, through: 760 + lag, by: 8).map { t -> TrackpadFrame in
                    var touches: [TouchSample] = []
                    for i in 0...1 {
                        let u = max(0, min(1, (t - 80 - lag * Double(i)) / 600))
                        let progress = curve(u)
                        let offset = 0.25 * (Double(i) - 0.5)
                        let x = offset * cos(angle) + 0.35 * progress
                        let y = offset * sin(angle) + 0.35 * bow * sin(.pi * min(1, progress))
                        touches.append(TouchSample(id: i + 1, tMs: t, x: 0.28 + x / aspect, y: 0.5 + y))
                    }
                    return TrackpadFrame(tMs: t, touches: touches, padAspectRatio: aspect)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                XCTAssertEqual(tracks[1].onsetMs, lag, accuracy: 8)
                XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
                for track in tracks {
                    let peak = try XCTUnwrap(track.keyframes.map(\.dx).max())
                    XCTAssertGreaterThan((peak - track.deltaX) * aspect, 0.005)
                }
            }
        }
    }

    func testStaggeredBowsKeepTheirDelayWhenTheirHeadingsDiffer() throws {
        for degrees in [-15.0, 0, 15] {
            for delay in [32.0, 80] {
                let frames = capture(through: 560 + delay) { t in
                    [1, 2].map { id in
                        let u = max(0, min(1, (t - 80 - (id == 1 ? 0 : delay)) / 400))
                        let p = u * u * (3 - 2 * u)
                        let angle = id == 1 ? 0 : degrees * .pi / 180
                        let travel = id == 1 ? 0.30 : 0.255
                        let bend = (id == 1 ? 0.05 : 0.08) * sin(.pi * p)
                        return TouchSample(id: id, tMs: t,
                                           x: 0.25 + travel * (p * cos(angle) - bend * sin(angle)),
                                           y: (id == 1 ? 0.3 : 0.55) + travel * (p * sin(angle) + bend * cos(angle)))
                    }
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                XCTAssertEqual(tracks[1].onsetMs, delay, accuracy: 8)
            }
        }
    }

    func testSmallSpacingChangesDuringATurnDoNotInventAStagger() throws {
        for (heading, distance, spread) in [(120.0, 0.12, 0.04), (120, 0.15, 0.05), (150, 0.22, 0.08)] {
            let frames = capture(through: 680) { t in
                let u = min(1, max(0, (t - 80) / 400))
                let progress = u * u * (3 - 2 * u)
                let angle = (heading + 25 * progress) * .pi / 180
                let radius = 0.1 * (1 + spread * sin(.pi * progress))
                return [-1.0, 1].map { side in
                    let phase = .pi * 0.016 * t + side
                    let x = 0.34 + distance * progress + side * radius * cos(angle)
                    let y = 0.5 + side * radius * sin(angle)
                    return TouchSample(id: Int(side) + 2, tMs: t,
                                       x: x + 0.0006 * cos(phase), y: y + 0.0006 * sin(phase))
                }
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .rotation)
            let fit = try XCTUnwrap(result.fits.transform)
            XCTAssertEqual(fit.totalRotationDeg, 25, accuracy: 2)
            XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
        }
    }

    func testParallelStaggerDoesNotRotateWhenBothFingersStayDown() throws {
        for hz in [60.0, 125, 240] {
            for delay in [80.0, 240, 480] {
                let frames = capture(through: delay + 480, step: 1000 / hz) { t in
                    [1, 2].map { id in
                        let local = (t - 80 - (id == 1 ? 0 : delay)) / 320
                        let x = 0.20 + 0.20 * min(1, max(0, local))
                        return TouchSample(id: id, tMs: t, x: x, y: id == 1 ? 0.4 : 0.6)
                    }
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                XCTAssertNil(result.fits.transform)
                let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                XCTAssertEqual(tracks[1].onsetMs, delay, accuracy: 1000 / hz + 1)
                XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
            }
        }
    }

    func testShortParallelStrokesWithUnequalTravelStaySeparate() throws {
        for hz in [60.0, 125, 240] {
            for duration in [160.0, 320] {
                for travel in [0.16, 0.20, 0.24] {
                    let frames = capture(through: duration + 640, step: 1000 / hz) { t in
                        [1, 2].map { id in
                            let start = id == 1 ? 80.0 : 560.0
                            let u = min(1, max(0, (t - start) / duration))
                            let progress = CurveMath.evalCubicBezier(x: u, x1: 0.65, y1: 0, x2: 0.35, y2: 1)
                            let x = 0.20 + (id == 1 ? 0.20 : travel) * progress
                            return TouchSample(id: id, tMs: t, x: x, y: id == 1 ? 0.4 : 0.6)
                        }
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .multi)
                    XCTAssertNil(result.fits.transform)
                    let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                    XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                    XCTAssertEqual(tracks[1].onsetMs, 480, accuracy: 1000 / hz + 1)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
                }
            }
        }
    }

    func testStaggersTolerateDifferentAnglesLengthsAndSpeeds() throws {
        let variants = [(5.0, 0.7), (-10, 0.9), (12, 1), (20, 0.8), (-35, 1.3)]
        for (degrees, ratio) in variants {
            for delay in [120.0, 200, 300, 400] {
                let angle = degrees * .pi / 180
                let frames = capture(through: 480 + delay) { t in
                    let u = min(1, max(0, (t - 80) / 300))
                    let v = min(1, max(0, (t - 80 - delay) / 300))
                    let x = 0.20 + 0.20 * u * u * (3 - 2 * u)
                    let travel = 0.20 * ratio * CurveMath.evalCubicBezier(x: v, x1: 0.65, y1: 0, x2: 0.35, y2: 1)
                    return [TouchSample(id: 1, tMs: t, x: x, y: 0.35),
                            TouchSample(id: 2, tMs: t, x: 0.20 + travel * cos(angle), y: 0.60 + travel * sin(angle))]
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                XCTAssertNil(result.fits.transform)
                let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                XCTAssertEqual(tracks[1].onsetMs, delay, accuracy: 24)
                XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
            }
        }
    }

    func testDisjointPerpendicularSwipesRemainSeparateLayers() throws {
        for degrees in [75.0, 90, 100] {
            let angle = degrees * .pi / 180
            let frames = capture(through: 960) { t in
                let u = min(1, max(0, (t - 80) / 300))
                let v = min(1, max(0, (t - 580) / 300))
                let distance = 0.2 * v * v * (3 - 2 * v)
                return [TouchSample(id: 1, tMs: t, x: 0.35 + 0.2 * u * u * (3 - 2 * u), y: 0.3),
                        TouchSample(id: 2, tMs: t, x: 0.35 + distance * cos(angle), y: 0.55 + distance * sin(angle))]
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .multi)
            let tracks = try XCTUnwrap(result.fits.multi?.tracks)
            XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
            XCTAssertEqual(tracks[1].onsetMs, 500, accuracy: 12)
        }
    }

    func testQuickStaggerWithSeparateLandingsAndUnequalTravel() throws {
        for delay in [32.0, 48, 64] {
            for ratio in [1.0, 1.05, 1.1, 1.2] {
                let frames = capture(through: 544 + delay) { t in
                    [1, 2].compactMap { id -> TouchSample? in
                        let local = t - (id == 1 ? 0 : delay)
                        guard local >= 0 else { return nil }
                        let u = min(1, max(0, (local - 12) / 400))
                        let p = CurveMath.evalCubicBezier(x: u, x1: 0.22, y1: 1, x2: 0.36, y2: 1)
                        let x = 0.2 + 0.14 * (id == 1 ? 1 : ratio) * p
                        return TouchSample(id: id, tMs: t, x: x, y: id == 1 ? 0.4 : 0.52)
                    }
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                XCTAssertEqual(tracks[1].onsetMs, delay, accuracy: 8)
                XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
            }
        }
    }

    func testCloselySpacedStaggersCanTipTheAxisWithoutTurning() throws {
        for gap in [0.05, 0.10, 0.15, 0.20] {
            for offset in [0.0, 0.15] {
                for delay in [32.0, 64, 80] {
                    let frames = capture(through: 560 + delay) { t in
                        [1, 2].map { id in
                            let u = min(1, max(0, (t - 80 - (id == 1 ? 0 : delay)) / 400))
                            let x = 0.20 + (id == 1 ? 0 : gap * offset) + 0.20 * u
                            return TouchSample(id: id, tMs: t, x: x, y: id == 1 ? 0.4 : 0.4 + gap)
                        }
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .multi)
                    let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                    XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                    XCTAssertEqual(tracks[1].onsetMs, delay, accuracy: 8)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
                }
            }
        }
    }

    func testSimultaneousPanAndTwistRetainsOneRigidObject() throws {
        for pan in [0.15, 0.25, 0.4] {
            for offset in [0.0, 30, 60, 90, 120, 150] {
                for degrees in [25.0, 40, 60] {
                    let frames = capture(through: 680) { t in
                        let u = min(1, max(0, (t - 80) / 400))
                        let p = CurveMath.evalCubicBezier(x: u, x1: 0.65, y1: 0, x2: 0.35, y2: 1)
                        let angle = (offset + p * degrees) * .pi / 180
                        return [-1.0, 1.0].map { side in
                            let phase = 0.016 * Double.pi * t + side
                            let x = 0.34 + pan * p + side * 0.1 * cos(angle) + 0.0006 * cos(phase)
                            let y = 0.50 + side * 0.1 * sin(angle) + 0.0006 * sin(phase)
                            return TouchSample(id: Int(side) + 2, tMs: t, x: x, y: y)
                        }
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .rotation)
                    let last = try XCTUnwrap(result.fits.transform?.sampled.last)
                    XCTAssertEqual(last.rotationDeg, degrees, accuracy: 2)
                    XCTAssertEqual(last.x, pan, accuracy: 0.005)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
                }
            }
        }
    }

    func testPanAndTwistCanKeepItsRhythmWithSlightChangesInFingerSpacing() throws {
        for pan in [0.12, 0.25, 0.40] {
            for turn in [25.0, 55] {
                for spread in [false, true] {
                    let frames = capture(through: 680) { t in
                        let u = min(1, max(0, (t - 80) / 400))
                        let p = u * u * (3 - 2 * u)
                        let radius = 0.10 * (1 + 0.08 * (spread ? p : sin(.pi * p)))
                        return self.pair(at: t, radius: radius, degrees: 30 + turn * p, midpointX: 0.34 + pan * p)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .rotation)
                    let fit = try XCTUnwrap(result.fits.transform)
                    XCTAssertEqual(fit.totalRotationDeg, turn, accuracy: 2)
                    XCTAssertEqual(fit.translationX, pan, accuracy: 0.005)
                    XCTAssertGreaterThan(fit.maxScale, 1.04)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
                }
            }
        }
    }

    func testReturningTwistDuringPanKeepsItsIntermediateRotation() throws {
        for pan in [0.15, 0.25, 0.4] {
            let frames = capture(through: 800) { t in
                let u = t / 800
                let p = u * u * (3 - 2 * u)
                return self.pair(at: t, radius: 0.1, degrees: 90 + 40 * sin(.pi * p), midpointX: 0.34 + pan * p)
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .rotation)
            let fit = try XCTUnwrap(result.fits.transform)
            XCTAssertEqual(try XCTUnwrap(fit.keyframes.map(\.rotationDeg).max()), 40, accuracy: 1)
            XCTAssertEqual(fit.totalRotationDeg, 0, accuracy: 2)
            XCTAssertEqual(fit.translationX, pan, accuracy: 0.005)
            XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
        }
    }

    func testShortPhysicalPinchKeepsItsDurationInAnyDirection() throws {
        for aspect in [1.3, 15780.0 / 9780, 1.85] {
            var durations: [Double] = []
            for heading in [0.0, 30, 60, 90, 120, 150] {
                let angle = heading * .pi / 180
                let frames = (0...60).map { i -> TrackpadFrame in
                    let u = Double(i) / 60, t = Double(i * 8)
                    let r = 0.075 * (1 + u * u * (3 - 2 * u))
                    let samples = [-1.0, 1].map { side in
                        TouchSample(id: side < 0 ? 1 : 2, tMs: t, x: 0.5 + side * r * cos(angle) / aspect,
                                    y: 0.5 + side * r * sin(angle))
                    }
                    return TrackpadFrame(tMs: t, touches: samples, padAspectRatio: aspect)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .scale)
                XCTAssertEqual(result.timing.durationMs, 480, accuracy: 24)
                XCTAssertEqual(try XCTUnwrap(result.fits.transform).endScale, 1 + 0.95 * log(1.6), accuracy: 0.01)
                durations.append(result.timing.durationMs)
            }
            XCTAssertLessThanOrEqual(try XCTUnwrap(durations.max()) - XCTUnwrap(durations.min()), 8)
        }
    }

    func testReturningPanUsesTheSameClockForZoomAndTwist() throws {
        let aspect = 15780.0 / 9780
        for hz in [60, 125, 240] {
            let count = hz * 4 / 5
            for heading in [0.0, 90, 150] {
                for (turn, spread, kind) in [(40.0, 0.6, MotionKind.transform), (0, 0.6, .scale), (40, 0.08, .rotation)] {
                    let frames = (0...count).map { i -> TrackpadFrame in
                        let u = Double(i) / Double(count), t = 800 * u
                        let p = pow(sin(.pi * u), 2)
                        let angle = (heading + turn * p) * .pi / 180
                        let radius = 0.1 * (1 + spread * p)
                        let pair = [-1.0, 1].map { sign in
                            TouchSample(id: sign < 0 ? 1 : 2, tMs: t,
                                        x: 0.34 + 0.25 * p + sign * radius * cos(angle) / aspect,
                                        y: 0.5 + sign * radius * sin(angle))
                        }
                        return TrackpadFrame(tMs: t, touches: pair, padAspectRatio: aspect)
                    }
                    let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(analysis.detectedKind, kind)
                    let transform = try XCTUnwrap(analysis.fits.transform)
                    let peak = transform.sample(at: 0.5)
                    XCTAssertEqual(peak.x, 0.25, accuracy: 0.005)
                    XCTAssertEqual(peak.rotationDeg, turn, accuracy: 2)
                    XCTAssertEqual(peak.scale, 1 + 0.95 * log(1 + 2 * spread / 3), accuracy: 0.015)
                    XCTAssertEqual(transform.translationX, 0, accuracy: 0.005)
                    XCTAssertEqual(transform.totalRotationDeg, 0, accuracy: 2)
                    XCTAssertEqual(transform.endScale, 1, accuracy: 0.015)
                    XCTAssertEqual(analysis.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
                }
            }
        }
    }

    func testReturningTwistKeepsItsPanThroughChangesInFingerSpacing() throws {
        for hz in [60.0, 125, 240] {
            for spread in [0.04, 0.08] {
                for turn in [-40.0, 40] {
                    let frames = capture(through: 800, step: 1000 / hz) { t in
                        let u = t / 800, p = u * u * (3 - 2 * u)
                        let swing = sin(.pi * p)
                        return self.pair(at: t, radius: 0.1 * (1 + spread * swing),
                                         degrees: 90 + turn * swing, midpointX: 0.34 + 0.25 * p)
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    XCTAssertEqual(result.detectedKind, .rotation)
                    let fit = try XCTUnwrap(result.fits.transform)
                    XCTAssertEqual(fit.sample(at: 0.5).rotationDeg, turn, accuracy: 1)
                    XCTAssertEqual(fit.totalRotationDeg, 0, accuracy: 2)
                    XCTAssertEqual(fit.translationX, 0.25, accuracy: 0.005)
                    XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
                    XCTAssertTrue(result.promptReference.contains("back to"))
                    XCTAssertTrue(result.metrics.summary.contains("back to"))
                }
            }
        }
    }

    func testTwoDelayedSwipesAlongTheirSeparationAxisStaySeparate() throws {
        for delay in [32.0, 80, 160] {
            for spacing in [-0.25, 0.25] {
                let frames = capture(through: 560 + delay) { t in
                    [0, 1].map { i in
                        let u = min(1, max(0, (t - 80 - delay * Double(i)) / 400))
                        let p = CurveMath.evalCubicBezier(x: u, x1: 0.65, y1: 0, x2: 0.35, y2: 1)
                        return TouchSample(id: i + 1, tMs: t, x: 0.35 + spacing * Double(i) + 0.20 * p, y: 0.4)
                    }
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                XCTAssertEqual(tracks.map(\.fingerId), [1, 2])
                XCTAssertEqual(tracks[1].onsetMs, delay, accuracy: 8)
                XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
            }
        }
    }

    func testSynchronizedPanAndZoomKeepsOneObjectWithOrWithoutRotation() throws {
        for pan in [0.23, 0.25, 0.4] {
            for turn in [0.0, 40] {
                for reverse in [false, true] {
                    for spread in [-0.5, 0.6] {
                        let frames = capture(through: 800) { t in
                            let u = t / 800, p = u * u * (3 - 2 * u)
                            let progress = reverse ? sin(.pi * p) : p
                            let radius = 0.1 * (1 + spread * progress)
                            return self.pair(at: t, radius: radius, degrees: 30 + turn * progress,
                                             midpointX: 0.34 + pan * p)
                        }
                        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                        XCTAssertEqual(result.detectedKind, turn == 0 ? .scale : .transform)
                        let fit = try XCTUnwrap(result.fits.transform)
                        let peak = fit.sample(at: reverse ? 0.5 : 1)
                        XCTAssertEqual(peak.scale, 1 + 0.95 * log((0.3 + spread * 0.2) / 0.3), accuracy: 0.02)
                        XCTAssertEqual(peak.rotationDeg, turn, accuracy: 2)
                        XCTAssertEqual(fit.translationX, pan, accuracy: 0.005)
                        XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 1)
                        if reverse {
                            XCTAssertTrue(result.promptReference.contains("back to"))
                            XCTAssertTrue(result.metrics.summary.contains("back to"))
                        }
                    }
                }
            }
        }
    }

    func testPinchDecelerationAcrossTremorAmplitudesAndRestDurations() throws {
        for hz in [60.0, 125, 240] {
            for rest in [0.0, 200, 600] {
                for amplitude in [0.0007, 0.0008, 0.0012] {
                    for phase in [0.0, 2.0, 4.0] {
                        let frames = capture(through: 360 + rest, step: 1000 / hz) { t in
                            let u = min(1, t / 360)
                            let p = CurveMath.evalCubicBezier(x: u, x1: 0.22, y1: 1, x2: 0.36, y2: 1)
                            let r = 0.09 + 0.0675 * p
                            let angle = 2 * Double.pi * 8 * t / 1000 + phase
                            let x = amplitude * cos(angle), y = amplitude * sin(angle)
                            return [TouchSample(id: 1, tMs: t, x: 0.50 - r + x, y: 0.50 + y),
                                    TouchSample(id: 2, tMs: t, x: 0.50 + r + y, y: 0.50 - x)]
                        }
                        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                        XCTAssertEqual(result.detectedKind, .scale)
                        XCTAssertEqual(result.timing.durationMs, 360, accuracy: 56,
                                       "\(hz) Hz rest \(rest) amplitude \(amplitude) phase \(phase)")
                    }
                }
            }
        }
    }

    func testLayerOrderDelayAndHalfwayCrossingsSurviveGentleLaunches() throws {
        for (fingerCount, delay, noise) in [(2, 40.0, 0.0), (3, 64.0, 0.0006)] {
            for lead in [0.0, 16, 40, 72, 80, 96, 120] {
                for phase in [0.0, 1.0, 3.0] {
                    // Hardware identifiers are deliberately out of temporal order.
                    let ids = Array([7, 2, 4].prefix(fingerCount))
                    let length = lead + delay * Double(fingerCount - 1) + 560
                    let frames = capture(through: length) { t in
                        ids.enumerated().map { i, id in
                            let u = min(1, max(0, (t - lead - delay * Double(i)) / 400))
                            let progress = CurveMath.evalCubicBezier(x: u, x1: 0.65, y1: 0, x2: 0.35, y2: 1)
                            let tremor = t * Double.pi * 0.016 + phase + Double(i)
                            return TouchSample(id: id, tMs: t, x: 0.2 + 0.2 * progress + noise * cos(tremor),
                                               y: 0.25 * Double(i + 1) + noise * sin(tremor))
                        }
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    let multi = try XCTUnwrap(result.fits.multi)
                    XCTAssertEqual(result.detectedKind, .multi)
                    XCTAssertEqual(multi.tracks.map(\.fingerId), ids)
                    var previous = -1.0
                    for (i, track) in multi.tracks.enumerated() {
                        XCTAssertEqual(track.onsetMs, Double(i) * delay, accuracy: 12)
                        XCTAssertEqual(track.durationMs, 400, accuracy: 20)
                        let segment = try XCTUnwrap(zip(track.keyframes, track.keyframes.dropFirst()).first {
                            $0.0.x <= 0.30 && $0.1.x > 0.30
                        })
                        let (a, b) = segment
                        let fraction = (0.30 - a.x) / (b.x - a.x)
                        let half = result.timing.trimmedLeadMs + track.onsetMs + a.tMs + fraction * (b.tMs - a.tMs)
                        XCTAssertGreaterThan(half, previous)
                        XCTAssertEqual(half, lead + Double(i) * delay + 200, accuracy: 4)
                        previous = half
                    }
                    let gate = FreeformQualityGate.evaluate(result, frames: frames)
                    XCTAssertTrue(gate.passed, gate.headline)
                }
            }
        }
    }

    func testSmallMatchingStrokesKeepLayerOrderUnderTremor() throws {
        for duration in [400.0, 800] {
            for handle in [0.42, 0.65, 0.8] {
                for phase in [0.0, 1, 2] {
                    let frames = capture(through: duration + 256) { t in
                        (0...2).map { i in
                            let u = min(1, max(0, (t - Double(i) * 48) / duration))
                            let p = CurveMath.evalCubicBezier(x: u, x1: handle, y1: 0, x2: 1 - handle, y2: 1)
                            let angle = t * Double.pi * 0.016 + phase + Double(i)
                            return TouchSample(id: 3 - i, tMs: t, x: 0.2 + 0.1 * p + 0.0012 * cos(angle),
                                               y: 0.25 * Double(i + 1) + 0.0012 * sin(angle))
                        }
                    }
                    let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                    let multi = try XCTUnwrap(result.fits.multi)
                    XCTAssertEqual(multi.tracks.map(\.fingerId), [3, 2, 1])
                    for (i, track) in multi.tracks.enumerated() {
                        XCTAssertEqual(track.onsetMs, 48 * Double(i), accuracy: 20,
                                       "duration \(duration), handle \(handle), phase \(phase)")
                    }
                }
            }
        }
    }

    func testRawStaggerGateRejectsSwappedLayerIdentities() throws {
        let frames = capture(through: 680) { t in
            [1, 2].map { id in
                let x = 0.2 + 0.2 * min(1, max(0, (t - Double(id) * 64) / 400))
                return TouchSample(id: id, tMs: t, x: x, y: Double(id) * 0.25)
            }
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        let reversed = try changingFits(of: analysis) { fits in
            var multi = fits["multi"] as! [String: Any]
            var tracks = multi["tracks"] as! [[String: Any]]
            tracks[0]["fingerId"] = 2
            tracks[1]["fingerId"] = 1
            multi["tracks"] = tracks
            fits["multi"] = multi
        }
        let gate = FreeformQualityGate.evaluate(reversed, frames: frames)
        XCTAssertTrue(gate.checks.contains { $0.name == "Raw Stagger Error" && !$0.passed }, gate.headline)
    }

    func testStaggerAlignmentSurvivesUnevenSettleTimeOnSteepStrokes() throws {
        for delay in [64.0, 320.0] {
            let frames = capture(through: 480 + delay) { t in
                [1, 2].map { id in
                    let u = min(1, max(0, (t - 80 - (id == 1 ? 0 : delay)) / 320))
                    let p = CurveMath.evalCubicBezier(x: u, x1: 0.76, y1: 0, x2: 0.24, y2: 1)
                    let x = 0.2 + 0.10 * p + 0.0006 * sin(.pi * 0.016 * t + Double(id))
                    return TouchSample(id: id, tMs: t, x: x, y: 0.16 + 0.175 * Double(id))
                }
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .multi)
            XCTAssertNil(result.fits.transform)
            XCTAssertEqual(result.fits.multi?.objectCount, 2)
        }
    }

    func testOneFingerCanMissASampleNearPeakSpeedWithoutSplitting() throws {
        for hz in [60.0, 125, 240] {
            let count = Int((0.16 * hz).rounded())
            for omitted in (count / 2 - 1)...(count / 2 + 1) {
                let frames = (0...count).map { i -> TrackpadFrame in
                    let u = Double(i) / Double(count)
                    let x = 0.2 + 0.6 * CurveMath.evalCubicBezier(x: u, x1: 0.8, y1: 0, x2: 0.2, y2: 1)
                    let ids = i == omitted ? [2] : [1, 2]
                    let touches = ids.map { TouchSample(id: $0, tMs: 160 * u, x: x, y: $0 == 1 ? 0.3 : 0.7) }
                    return TrackpadFrame(tMs: 160 * u, touches: touches)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                let tracks = try XCTUnwrap(result.fits.multi?.tracks)
                XCTAssertEqual(tracks.map(\.fingerId).sorted(), [1, 2])
                XCTAssertEqual(result.snippets.css.components(separatedBy: "@keyframes").count - 1, 2)
            }
        }
    }

    func testOpposingStaggeredPinchRetainsItsReturn() throws {
        let frames = capture(through: 720) { t in
            [-1, 1].map { side in
                let u = min(1, max(0, (t - (side == 1 ? 240.0 : 80.0)) / 320))
                let x = 0.5 + Double(side) * (0.075 + 0.12 * sin(.pi * u))
                return TouchSample(id: side + 2, tMs: t, x: x, y: 0.5)
            }
        }
        let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(result.detectedKind, .scale)
        let fit = try XCTUnwrap(result.fits.transform)
        // At the midpoint each finger is sin(π/4) through its excursion.
        let peakDistance = 0.15 + 2 * 0.12 * sin(Double.pi / 4)
        let expectedPeak = 1 + 0.95 * log((peakDistance + 0.10) / 0.25)
        XCTAssertEqual(fit.maxScale, expectedPeak, accuracy: 0.02)
        XCTAssertEqual(fit.endScale, 1, accuracy: 0.03)
    }

    func testPinchRetainsContinuousDecelerationUntilRest() throws {
        for hz in [60.0, 125, 240] {
            for rest in [0.0, 600] {
                let frames = capture(through: 360 + rest, step: 1000 / hz) { t in
                    let eased = 1 - pow(max(0, 1 - t / 360), 3)
                    return self.pair(at: t, radius: 0.09 + 0.07 * eased, degrees: 0, midpointX: 0.5)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .scale)
                XCTAssertEqual(result.timing.durationMs, 360, accuracy: 24)
                XCTAssertEqual(result.timing.trimmedTailMs, rest, accuracy: 24)
            }
        }
    }

    func testExpressiveTapersSurviveRecordedJitterAndTrailingRest() throws {
        for kind in [MotionKind.scale, .rotation, .multi] {
            for duration in [360.0, 1000.0] {
                let tracks = kind == .multi ? 3 : 2
                let frames = capture(through: duration + 360) { t in
                    (0..<tracks).map { finger -> TouchSample in
                        let delay = kind == .multi ? Double(finger) * 64 : 0
                        let u = min(1, max(0, (t - delay) / duration))
                        let eased = CurveMath.evalCubicBezier(x: u, x1: 0.22, y1: 1, x2: 0.36, y2: 1)
                        let noise = RestingJitter.sample(at: t + Double(finger) * 88)
                        let x: Double, y: Double
                        if kind == .multi {
                            x = 0.15 + 0.3 * eased
                            y = 0.2 + Double(finger) * 0.25
                        } else {
                            let r = kind == .scale ? 0.09 + 0.0675 * eased : 0.15
                            let angle = (kind == .rotation ? 1.3 * eased : 0) + Double(finger) * .pi
                            x = 0.5 + r * cos(angle)
                            y = 0.5 + r * sin(angle)
                        }
                        return TouchSample(id: finger, tMs: t, x: x + noise.x, y: y + noise.y)
                    }
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, kind)
                let fit = try XCTUnwrap(result.fits.multi)
                XCTAssertEqual(fit.objectCount, tracks)
                for track in fit.tracks {
                    let end = result.timing.trimmedLeadMs + track.onsetMs + track.durationMs
                    let expected = duration + (kind == .multi ? Double(track.fingerId) * 64 : 0)
                    XCTAssertEqual(end, expected, accuracy: max(48, duration * 0.12), "\(kind) track \(track.fingerId)")
                }
                let gate = FreeformQualityGate.evaluate(result, frames: frames)
                XCTAssertTrue(gate.passed, gate.headline)
            }
        }
    }

    func testIndependentTaperClockCanDetectPrematureCutoff() throws {
        let samples = stride(from: 0.0, through: 560, by: 8).map { t -> TouchSample in
            let u = min(1, t / 360)
            let eased = CurveMath.evalCubicBezier(x: u, x1: 0.22, y1: 1, x2: 0.36, y2: 1)
            let jitter = RestingJitter.sample(at: t)
            return TouchSample(id: 1, tMs: t, x: 0.4 + 0.0675 * eased + jitter.x, y: 0.5 + jitter.y)
        }
        let end = try XCTUnwrap(FreeformQualityGate.estimatedTaperEnd(samples))
        XCTAssertEqual(end, 360, accuracy: 32)
        XCTAssertGreaterThan(end - 200, 120)
    }

    func testSmallSlowPinchPreservesItsLaunch() throws {
        for rest in [0.0, 400] {
            let frames = capture(through: 3000 + 2 * rest) { t in
                let u = min(1, max(0, (t - rest) / 3000))
                return self.pair(at: t, radius: 0.08 + 0.03 * u, degrees: 0, midpointX: 0.5)
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .scale)
            XCTAssertEqual(result.timing.trimmedLeadMs, rest, accuracy: 24)
            XCTAssertEqual(result.timing.durationMs, 3000, accuracy: 32)
        }
    }

    func testTremorDoesNotExtendAResumedDragThroughRest() throws {
        for hz in [60.0, 125, 240] {
            for frequency in [6.0, 7, 8, 10] {
                let frames = capture(through: 3640, step: 1000 / hz) { t in
                    let x = 0.1 + 0.30 * min(1, t / 400) + 0.08 * min(1, max(0, (t - 640) / 2400))
                    let tremor = 0.0008 * sin(2 * .pi * frequency * t / 1000)
                    return [TouchSample(id: 1, tMs: t, x: x, y: 0.3),
                            TouchSample(id: 2, tMs: t, x: x + tremor, y: 0.6)]
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                XCTAssertEqual(result.timing.trimmedTailMs, 600, accuracy: 24)
                for track in try XCTUnwrap(result.fits.multi?.tracks) {
                    XCTAssertEqual(track.durationMs, 3040, accuracy: 24)
                    XCTAssertEqual(track.deltaX, 0.38, accuracy: 0.002)
                }
            }
        }
    }

    func testSlowPinchesAndResumedDragsStopUnderRecordedRestingJitter() throws {
        for duration in [1200.0, 2000, 3040] {
            let drag = duration == 3040
            let frames = capture(through: duration + 600) { t in
                [0, 1].map { finger in
                    let noise = RestingJitter.sample(at: t + Double(finger) * 88)
                    let radius = 0.1 + 0.12 * min(1, t / duration)
                    let travel = 0.30 * min(1, t / 400) + 0.08 * min(1, max(0, (t - 640) / 2400))
                    let x = drag ? 0.1 + travel : 0.5 + (finger == 0 ? -radius : radius)
                    let y = drag ? (finger == 0 ? 0.3 : 0.6) : 0.5
                    return TouchSample(id: finger, tMs: t, x: x + noise.y, y: y + noise.x)
                }
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, drag ? .multi : .scale)
            XCTAssertEqual(result.timing.trimmedTailMs, 600, accuracy: 24)
            for track in try XCTUnwrap(result.fits.multi?.tracks) {
                let end = result.timing.trimmedLeadMs + track.onsetMs + track.durationMs
                XCTAssertEqual(end, duration, accuracy: 24)
            }
            let gate = FreeformQualityGate.evaluate(result, frames: frames)
            XCTAssertTrue(gate.passed, gate.headline)
        }
    }

    func testSlowPinchEndsAtRestEvenWithoutAFastSegment() throws {
        for hz in [60.0, 125, 240] {
            for rest in [0.0, 600] {
                let frames = capture(through: 2000 + rest, step: 1000 / hz) { t in
                    let radius = 0.1 + 0.12 * min(1, t / 2000)
                    return self.pair(at: t, radius: radius, degrees: 0, midpointX: 0.5)
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .scale)
                XCTAssertEqual(result.timing.trimmedTailMs, rest, accuracy: 20)
                XCTAssertEqual(result.timing.durationMs, 2000, accuracy: 40)
                let gate = FreeformQualityGate.evaluate(result, frames: frames)
                XCTAssertTrue(gate.passed, gate.headline)
            }
        }
    }

    func testSlowDragCanResumeAfterAPauseAndFinishBeforeLift() throws {
        for hz in [60.0, 125, 240] {
            for rest in [0.0, 600] {
                let frames = capture(through: 3040 + rest, step: 1000 / hz) { t in
                    let x = 0.1 + 0.30 * min(1, t / 400) + 0.08 * min(1, max(0, (t - 640) / 2400))
                    return [TouchSample(id: 1, tMs: t, x: x, y: 0.3), TouchSample(id: 2, tMs: t, x: x, y: 0.6)]
                }
                let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
                XCTAssertEqual(result.detectedKind, .multi)
                XCTAssertEqual(result.timing.durationMs, 3040, accuracy: 24)
                for track in try XCTUnwrap(result.fits.multi?.tracks) {
                    XCTAssertEqual(track.deltaX, 0.38, accuracy: 0.002)
                    XCTAssertEqual(track.durationMs, 3040, accuracy: 24)
                    for sample in track.sampled where (440...600).contains(sample.tMs) {
                        XCTAssertEqual(sample.x, 0.40, accuracy: 0.001)
                    }
                }
                let gate = FreeformQualityGate.evaluate(result, frames: frames)
                XCTAssertTrue(gate.passed, gate.headline)
            }
        }
    }

    func testSingleHardwareIDCanRepresentSeparateStrokes() throws {
        for nextID in [3, 4] {
            let frames = capture(through: 496) { t in
                if t <= 160 {
                    return [TouchSample(id: 3, tMs: t, x: 0.1 + 0.2 * t / 160, y: 0.3, state: t == 160 ? 6 : 5)]
                }
                if t >= 336 {
                    return [TouchSample(id: nextID, tMs: t, x: 0.5 + 0.2 * (t - 336) / 160, y: 0.8, state: t == 336 ? 4 : 5)]
                }
                return []
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .multi)
            let tracks = try XCTUnwrap(result.fits.multi?.tracks)
            XCTAssertEqual(tracks.map(\.onsetMs), [0, 336])
            XCTAssertEqual(tracks.map(\.durationMs), [160, 160])
        }
    }

    func testLongStaggerPreservesEveryTurnInReducedKeyframes() throws {
        let frames = capture(through: 4000) { t in
            let x = 0.35 + 0.22 * sin(t * .pi / 235)
            return [TouchSample(id: 1, tMs: t, x: x, y: 0.25), TouchSample(id: 2, tMs: t, x: x, y: 0.75)]
        }
        let tracks = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames)?.fits.multi?.tracks)
        for track in tracks {
            let keys = track.keyframes
            XCTAssertLessThan(keys.count, track.sampled.count)
            for point in track.sampled.dropFirst() {
                let i = try XCTUnwrap(keys.firstIndex { $0.t >= point.t })
                let a = keys[i - 1], b = keys[i]
                let f = (point.t - a.t) / (b.t - a.t)
                XCTAssertEqual(a.x + (b.x - a.x) * f, point.x, accuracy: 0.002001)
            }
        }
    }

    func testDisconnectedContactsReusingAnIDDoNotCreateAPairAcrossTheGap() throws {
        let frames = capture(through: 560) { t in
            if t <= 128 { return [TouchSample(id: 3, tMs: t, x: 0.15 + t * 0.002, y: 0.22)] }
            if (176...368).contains(t) { return [TouchSample(id: 4, tMs: t, x: 0.74, y: 0.15 + (t - 176) * 0.002)] }
            if t >= 424 { return [TouchSample(id: 3, tMs: t, x: 0.20 + (t - 424) * 0.002, y: 0.75)] }
            return []
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .multi)
        XCTAssertNil(analysis.fits.transform)
        let tracks = try XCTUnwrap(analysis.fits.multi?.tracks)
        XCTAssertEqual(tracks.map(\.fingerId), [3, 4, 3])
        XCTAssertEqual(tracks.map(\.onsetMs), [0, 176, 424])
        XCTAssertEqual(tracks.map(\.durationMs), [128, 192, 136])
    }

    func testTransientGhostCannotReplacePrimarySwipe() throws {
        let frames = capture(through: 320) { t in
            let primary = TouchSample(id: 2, tMs: t, x: 0.15 + 0.55 * t / 320, y: 0.5)
            if t == 120 || t == 128 {
                return [primary, TouchSample(id: 4, tMs: t, x: t == 120 ? 0.01 : 0.99, y: 0.99)]
            }
            return [primary]
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .easing)
        XCTAssertNil(analysis.fits.multi)
        XCTAssertEqual(analysis.timing.durationMs, 320)
    }

    func testPinchDurationAndShapeIgnoreRestAfterAnInternalHold() throws {
        for hz in [60.0, 125.0, 240.0] {
            let step = 1000 / hz
            var observedDurations: [Double] = []
            for idle in [0.0, 200.0, 600.0] {
                let frames = capture(through: 380 + idle + step * 0.5, step: step) { t in
                    let first = min(t / 120, 1)
                    let second = max(0, min(1, (t - 210) / 170))
                    return self.pair(at: t, radius: 0.13 + 0.09 * first - 0.052 * second, degrees: 0, midpointX: 0.5)
                }
                let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, timeScale: 1.75))
                let transform = try XCTUnwrap(analysis.fits.transform)
                XCTAssertEqual(analysis.detectedKind, .scale)
                XCTAssertEqual(analysis.timing.durationMs, 380, accuracy: 21)
                XCTAssertEqual(analysis.timing.scaledDurationMs, analysis.timing.durationMs * 1.75, accuracy: 1e-6)
                let beforeHold = transform.sample(at: 140 / analysis.timing.durationMs)
                let afterHold = transform.sample(at: 190 / analysis.timing.durationMs)
                XCTAssertEqual(beforeHold.scale, afterHold.scale, accuracy: 0.005)
                XCTAssertGreaterThan(afterHold.scale, transform.endScale + 0.15)
                observedDurations.append(analysis.timing.durationMs)
            }
            XCTAssertEqual(try XCTUnwrap(observedDurations.first), try XCTUnwrap(observedDurations.last), accuracy: 21)
        }
    }

    func testStaggerDelaysAndDurationsUseMeasuredClockAtThreeRates() throws {
        for hz in [60.0, 125.0, 240.0] {
            let step = 1000 / hz
            let frames = capture(through: 1000, step: step) { t in
                [70.0, 157.0, 263.0].enumerated().compactMap { i, onset in
                    guard t <= [560.0, 700.0, 960.0][i] else { return nil }
                    let movement = max(0, min(1, (t - onset) / 240))
                    return TouchSample(id: i, tMs: t, x: 0.15 + movement * 0.65, y: 0.2 + 0.3 * Double(i))
                }
            }
            let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, timeScale: 0.6))
            let multi = try XCTUnwrap(analysis.fits.multi)
            XCTAssertEqual(analysis.detectedKind, .multi)
            XCTAssertEqual(multi.tracks.count, 3)
            for (delay, expected) in zip(multi.staggerDelaysMs, [0.0, 87, 193]) {
                XCTAssertEqual(delay / 0.6, expected, accuracy: max(8, step * 1.25))
            }
            for track in multi.tracks {
                XCTAssertEqual(track.durationMs / 0.6, 240, accuracy: 30)
            }
            XCTAssertEqual(analysis.timing.durationMs, 433, accuracy: 30)
            XCTAssertTrue(FreeformQualityGate.evaluate(analysis, frames: frames).passed)
        }
    }

    func testStaggerRetainsTheQuietEndOfAnEaseOutBeforeRest() throws {
        let frames = capture(through: 820) { t in
            [120.0, 208.0, 296.0].enumerated().map { i, onset in
                let u = max(0, min(1, (t - onset) / 320))
                let ease = CurveMath.evalCubicBezier(x: u, x1: 0.22, y1: 1, x2: 0.36, y2: 1)
                let tremor = u > 0 && u < 1 ? 0.0025 : 0.0003
                return TouchSample(
                    id: i, tMs: t, x: 0.18 + 0.60 * ease + tremor * sin(t * 0.052 + Double(i)),
                    y: 0.2 + 0.3 * Double(i) + tremor * cos(t * 0.049 + Double(i))
                )
            }
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        let tracks = try XCTUnwrap(analysis.fits.multi?.tracks)
        for (track, delay) in zip(tracks, [0.0, 88, 176]) {
            XCTAssertEqual(track.onsetMs, delay, accuracy: 8)
            XCTAssertEqual(track.durationMs, 320, accuracy: 28)
            XCTAssertGreaterThan(track.deltaX, 0.59)
        }
        let gate = FreeformQualityGate.evaluate(analysis, frames: frames)
        XCTAssertTrue(gate.passed, gate.headline)
    }

    func testSlowContinuousDragSurvivesUntilTheActualRest() throws {
        for rest in [0.0, 600] {
            let frames = capture(through: 3600 + rest) { t in
                let u = min(1, t / 400)
                let glide = min(1, max(0, (t - 400) / 3200))
                return [TouchSample(id: 1, tMs: t, x: 0.15 + 0.3 * u + 0.032 * glide, y: 0.3),
                        TouchSample(id: 2, tMs: t, x: 0.15 + 0.3 * u + 0.032 * glide, y: 0.7)]
            }
            let result = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
            XCTAssertEqual(result.detectedKind, .multi)
            XCTAssertEqual(result.timing.durationMs, 3600, accuracy: 24)
            let gate = FreeformQualityGate.evaluate(result, frames: frames)
            XCTAssertTrue(gate.passed, gate.headline)
        }
    }

    func testRawContactGateRejectsOmittedDelayedOrDisplacedTracksAndPaddedIdle() throws {
        let frames = capture(through: 1000) { t in
            [80.0, 168.0, 264.0].enumerated().map { i, onset in
                let travel = max(0, min(1, (t - onset) / 224))
                return TouchSample(id: i, tMs: t, x: 0.14 + 0.60 * travel, y: 0.20 + 0.3 * Double(i))
            }
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames))
        XCTAssertEqual(analysis.detectedKind, .multi)
        XCTAssertTrue(FreeformQualityGate.evaluate(analysis, frames: frames).passed)

        let mutations: [(String, (inout [[String: Any]]) -> Void)] = [
            ("Missing or Extra Raw Contacts", { tracks in tracks.removeLast() }),
            ("Raw Contact Onset Error", { tracks in tracks[2]["onsetMs"] = 300.0 }),
            ("Raw Contact Position Error", { tracks in
                for key in ["sampled", "keyframes"] {
                    var points = tracks[1][key] as! [[String: Double]]
                    for i in points.indices { points[i]["y", default: 0] += 0.15 }
                    tracks[1][key] = points
                }
            }),
            ("Raw Contact Idle Tail", { tracks in
                let index = tracks.count - 1
                tracks[index]["durationMs"] = 700.0
                for key in ["sampled", "keyframes"] {
                    var points = tracks[index][key] as! [[String: Double]]
                    for i in points.indices { points[i]["t"] = points[i]["tMs"]! / 700 }
                    var idle = points[points.count - 1]
                    idle["t"] = 1
                    idle["tMs"] = 700
                    points.append(idle)
                    tracks[index][key] = points
                }
            })
        ]
        for (name, mutate) in mutations {
            let broken = try changingFits(of: analysis) { fits in
                var multi = fits["multi"] as! [String: Any]
                var tracks = multi["tracks"] as! [[String: Any]]
                mutate(&tracks)
                multi["tracks"] = tracks
                multi["objectCount"] = tracks.count
                multi["staggerDelaysMs"] = tracks.map { $0["onsetMs"]! }
                fits["multi"] = multi
            }
            let gate = FreeformQualityGate.evaluate(broken, frames: frames)
            XCTAssertFalse(gate.passed)
            XCTAssertTrue(gate.checks.contains { $0.name == name && !$0.passed }, gate.headline)
        }
    }

    func testRawTransformGateUsesTheSharedContactClockAndRejectsInventedScale() throws {
        let frames = capture(through: 800) { t in
            let u = max(0, min(1, (t - 80) / 360))
            let contacts = self.pair(at: t, radius: 0.11 + 0.09 * u, degrees: 40 * u, midpointX: 0.5)
            return t < 128 ? [contacts[0]] : contacts
        }
        let analysis = try XCTUnwrap(MotionAnalyzer.analyze(frames: frames, timeScale: 1.4))
        XCTAssertEqual(analysis.detectedKind, .transform)
        XCTAssertEqual(analysis.timing.trimmedLeadMs, 128, accuracy: 1e-6)
        let tracks = try XCTUnwrap(analysis.fits.multi?.tracks)
        XCTAssertEqual(tracks[0].onsetMs, -48 * 1.4, accuracy: 1.4 * 8)
        XCTAssertEqual(tracks[1].onsetMs, 0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(analysis.fits.transform?.sampled.last).tMs, analysis.timing.scaledDurationMs, accuracy: 1e-6)
        let gate = FreeformQualityGate.evaluate(analysis, frames: frames)
        XCTAssertTrue(gate.passed, gate.headline)

        let broken = try changingFits(of: analysis) { fits in
            var transform = fits["transform"] as! [String: Any]
            for key in ["sampled", "keyframes"] {
                var points = transform[key] as! [[String: Double]]
                for i in points.indices { points[i]["scale"] = 1 }
                transform[key] = points
            }
            fits["transform"] = transform
        }
        let badGate = FreeformQualityGate.evaluate(broken, frames: frames)
        XCTAssertFalse(badGate.passed)
        XCTAssertTrue(badGate.checks.contains { $0.name == "Raw Scale Error" && !$0.passed }, badGate.headline)
    }

    private func changingFits(
        of analysis: MotionAnalysis, with change: (inout [String: Any]) -> Void
    ) throws -> MotionAnalysis {
        let encoded = try JSONEncoder().encode(analysis)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var fits = try XCTUnwrap(record["fits"] as? [String: Any])
        change(&fits)
        record["fits"] = fits
        return try JSONDecoder().decode(MotionAnalysis.self, from: JSONSerialization.data(withJSONObject: record))
    }

    private func capture(through duration: Double, step: Double = 8, touches: (Double) -> [TouchSample]) -> [TrackpadFrame] {
        stride(from: 0.0, through: duration, by: step).map { TrackpadFrame(tMs: $0, touches: touches($0)) }
    }

    private func pair(at time: Double, radius: Double, degrees: Double, midpointX: Double) -> [TouchSample] {
        let angle = degrees * .pi / 180
        let x = radius * cos(angle)
        let y = radius * sin(angle)
        return [
            TouchSample(id: 1, tMs: time, x: midpointX - x, y: 0.5 - y),
            TouchSample(id: 2, tMs: time, x: midpointX + x, y: 0.5 + y)
        ]
    }
}

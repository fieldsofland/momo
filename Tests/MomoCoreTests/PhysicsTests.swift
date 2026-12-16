import XCTest
@testable import MomoCore

final class PhysicsTests: XCTestCase {
    // MARK: - Floor Bounce

    func testSmallFinalHopDoesNotStretchPreviousFlight() throws {
        for restitution in [0.5, 0.55, 0.6] {
            let e = restitution
            let widths = [1, 2 * e, 2 * e * e, 2 * e * e * e]
            let edges = widths.indices.map { widths[0...$0].reduce(0, +) / widths.reduce(0, +) }
            let heights = (0...3).map { 1 - pow(e, Double(2 * $0)) }
            let body = Ballistic(start: 0, contacts: edges, apexes: heights)
            let result = fit(body.value, durationMs: 1600)
            XCTAssertTrue(result.isFloorBounce)
            let actual = floorContacts(result)
            XCTAssertEqual(actual.count, 4)
            for (expected, contact) in zip(edges, actual) {
                XCTAssertEqual(contact.t, expected, accuracy: 0.01)
            }
            XCTAssertLessThan(result.rmse, 0.006)
        }
    }

    /// Contacts fall between samples, so reading the highest sample would be up to half a frame late.
    func testDropKeepsContactTimesAndGravity() throws {
        let body = Ballistic(start: 0, contacts: [0.337, 0.6713, 0.8719, 1.0], apexes: [0.0, 0.64, 0.87, 0.947])
        let fit = fit(body.value, durationMs: 1200)

        XCTAssertTrue(fit.isFloorBounce)
        let contacts = floorContacts(fit)
        XCTAssertEqual(contacts.count, 4)
        for (found, expected) in zip(contacts, [0.337, 0.6713, 0.8719, 1.0]) {
            XCTAssertEqual(found.t, expected, accuracy: 0.002)
            XCTAssertEqual(found.value, 1.0)
        }
        XCTAssertGreaterThan(fit.rSquared, 0.995)
        assertConstantAcceleration(fit)
        assertNoStallAtContacts(fit)
    }

    func testLaunchFromTheFloorMovesOnTheFirstFrame() {
        let body = Ballistic(start: 1, contacts: [0.50, 0.82, 1.0], apexes: [0.0, 0.59, 0.87])
        let fit = fit(body.value, durationMs: 1088)

        XCTAssertTrue(fit.isFloorBounce)
        XCTAssertEqual(fit.keyframes.first?.value, 1.0)
        XCTAssertEqual(floorContacts(fit).map(\.t).first ?? 0, 0.50, accuracy: 0.002)
        XCTAssertEqual(fit.keyframes.map(\.value).min() ?? 1, 0.0, accuracy: 0.01)
        XCTAssertLessThan(play(fit, 0.02), 0.90, "The body must leave the floor at once")
        XCTAssertGreaterThan(fit.rSquared, 0.995)
        assertConstantAcceleration(fit)
        assertNoStallAtContacts(fit)
    }

    func testTossFromMidairRisesBeforeItFalls() {
        let body = Ballistic(start: 0.3, contacts: [0.30, 0.65, 1.0], apexes: [0.0, 0.3, 0.45])
        let fit = fit(body.value, durationMs: 1700)

        XCTAssertTrue(fit.isFloorBounce)
        XCTAssertEqual(fit.keyframes[0].value, 0.3, accuracy: 0.001)
        XCTAssertLessThan(fit.keyframes[0].velocity, 0)
        XCTAssertGreaterThan(fit.rSquared, 0.99)
        assertConstantAcceleration(fit)
    }

    /// A finger rounds its contacts and turns back early. Every one of them is still a contact.
    func testRoundedContactsThatFallShortReachTheFloorOnTime() {
        let stops: [(Double, Double)] = [(0, 0.3), (0.12, 0), (0.26, 0.90), (0.37, 0.18), (0.49, 0.80),
                                         (0.61, 0.35), (0.74, 0.78), (0.84, 0.50), (1, 1)]
        let fit = fit({ eased($0, stops) }, durationMs: 1700)

        XCTAssertTrue(fit.isFloorBounce)
        let contacts = floorContacts(fit)
        XCTAssertEqual(contacts.count, 4)
        for (found, expected) in zip(contacts, [0.26, 0.49, 0.74, 1.0]) {
            XCTAssertEqual(found.t, expected, accuracy: 1.0 / 63.0)
        }
        XCTAssertEqual(fit.bounceCount, 7)
        XCTAssertEqual(fit.peakOvershoot, 0)
        assertConstantAcceleration(fit)
        assertNoStallAtContacts(fit)
    }

    func testLaunchBelowLaterContactsStillRetainsThem() throws {
        let stops: [(Double, Double)] = [(0, 1), (0.36, 0), (0.57, 0.62), (0.74, 0.33), (1, 0.70)]
        let fit = fit({ eased($0, stops) }, durationMs: 1088)

        XCTAssertTrue(fit.isFloorBounce)
        XCTAssertEqual(floorContacts(fit).count, 2)
        XCTAssertEqual(try XCTUnwrap(floorContacts(fit).first).t, 0.57, accuracy: 1.0 / 63.0)
        XCTAssertEqual(fit.keyframes.last?.value, 1.0)
        assertNoStallAtContacts(fit)
    }

    func testRestBeforeTheDropAndAfterTheLandingIsKept() {
        let body = Ballistic(start: 0, contacts: [0.30, 0.60], apexes: [0.0, 0.5])
        let fit = fit({ t in
            if t < 0.2 { return 0 }
            return t > 0.8 ? 1 : body.value(t - 0.2)
        }, durationMs: 1000)

        XCTAssertTrue(fit.isFloorBounce)
        XCTAssertEqual(play(fit, 0.15), 0, accuracy: 0.001)
        XCTAssertEqual(play(fit, 0.50), 1, accuracy: 0.03)
        XCTAssertEqual(play(fit, 0.65), 0.5, accuracy: 0.02)
        XCTAssertEqual(play(fit, 0.90), 1, accuracy: 0.001)
        XCTAssertGreaterThan(fit.rSquared, 0.995)
    }

    func testMotionThatOnlyLooksLikeABounceClaimsNoFloor() {
        let shapes: [(name: String, stops: [(Double, Double)])] = [
            ("peaks far from the floor", [(0, 0), (0.22, 0.34), (0.38, 0.13), (0.7, 0.78), (0.88, 0.53), (1, 1)]),
            ("climb, dip, climb", [(0, 0), (0.43, 0.64), (0.68, 0.36), (1, 1)]),
            ("hold at the top", [(0, 0), (0.22, 0.95), (0.42, 0.95), (0.6, 0.35), (0.8, 1), (0.9, 0.6), (1, 1)]),
            ("hold between contacts", [(0, 0), (0.2, 1), (0.35, 0.5), (0.8, 0.5), (1, 1)]),
            ("growing swings", [(0, 0.6), (0.2, 1), (0.4, 0.6), (0.6, 1), (0.8, 0), (1, 1)]),
            ("even rocking", [(0, 0), (0.25, 1), (0.5, 0), (0.75, 1), (0.875, 0), (1, 1)]),
            ("overshoot and settle", [(0, 0), (0.35, 1.3), (0.6, 0.85), (0.8, 1.05), (1, 1)]),
            ("snap then slow sag", [(0, 0), (0.06, 1), (0.55, 0.7), (1, 1)]),
            ("one arch", [(0, 1), (0.5, 0), (1, 1)]),
            ("plain ease", [(0, 0), (1, 1)])
        ]
        for shape in shapes {
            let curve = curve { eased($0, shape.stops) }
            let fit = CurveFitters.fitBounceAndKeyframes(to: curve, durationMs: 1400)
            XCTAssertFalse(fit.isFloorBounce, shape.name)
            assertFollows(fit, curve, shape.name)
        }
    }

    // MARK: - Freeform

    func testEveryReversalSurvives() {
        let levels: [Double] = [0.1, 1.4, 0.1, 1.4, 0.1, 1.4, 0.1, 1.4, 0.1, 1.4, 1.0]
        let stops: [(Double, Double)] = levels.enumerated().map { (Double($0.offset) / 10, $0.element) }
        let curve = curve { eased($0, stops) }
        let fit = CurveFitters.fitBounceAndKeyframes(to: curve, durationMs: 3400)

        XCTAssertFalse(fit.isFloorBounce)
        XCTAssertEqual(fit.bounceCount, 9)
        XCTAssertEqual(fit.peakOvershoot, 0.4, accuracy: 0.03)
        assertFollows(fit, curve, "nine reversals")
    }

    func testHoldStaysFlatAndTheMoveAfterItStaysFast() {
        let stops: [(Double, Double)] = [(0, 0), (0.25, 1.5), (0.65, 1.5), (0.85, 0.75), (1, 1)]
        let curve = curve { eased($0, stops) }
        let fit = CurveFitters.fitBounceAndKeyframes(to: curve, durationMs: 1600)

        assertFollows(fit, curve, "hold")
        for t in stride(from: 0.30, through: 0.60, by: 0.02) {
            XCTAssertEqual(play(fit, t), 1.5, accuracy: 0.02)
        }
    }

    /// A corner above the floor is not a bounce, but easing into it would add a stall nobody performed.
    func testSharpCornerKeepsItsSpeedOnBothSides() {
        let corner = 32.0 / 63.0
        let rise = 1.4 / corner
        let fall = 0.4 / (1 - corner)
        let curve = curve { t in t < corner ? t * rise : 1.4 - (t - corner) * fall }
        let fit = CurveFitters.fitBounceAndKeyframes(to: curve, durationMs: 700)

        XCTAssertFalse(fit.isFloorBounce)
        XCTAssertEqual((play(fit, corner) - play(fit, corner - 0.02)) / 0.02, rise, accuracy: 0.3)
        XCTAssertEqual((play(fit, corner + 0.02) - play(fit, corner)) / 0.02, -fall, accuracy: 0.15)
    }

    func testHighExcursionIsFollowedToItsPeak() {
        let curve = curve { CurveMath.evalSpring(tSec: $0 * 1.07, stiffness: 260, damping: 9, initialVelocity: 42) }
        let fit = CurveFitters.fitBounceAndKeyframes(to: curve, durationMs: 1070)
        XCTAssertFalse(fit.isFloorBounce)
        XCTAssertEqual(fit.peakOvershoot, (curve.map(\.value).max() ?? 0) - 1, accuracy: 0.03)
        assertFollows(fit, curve, "high excursion")
    }

    func testDegenerateCurvesStayFiniteAndOrdered() {
        let curves: [[Double]] = [[], [0.4], [0, 1], [0, 0.5, 1], [1, 0, 1], Array(repeating: 0.5, count: 64), [0, 1, 0, 1, 0, 1]]
        for values in curves {
            let points = values.enumerated().map {
                CurvePoint(t: Double($0.offset) / Double(max(1, values.count - 1)), value: $0.element, velocity: 0)
            }
            let fit = CurveFitters.fitBounceAndKeyframes(to: points, durationMs: 300)
            XCTAssertGreaterThanOrEqual(fit.keyframes.count, 2)
            XCTAssertEqual(fit.keyframes.first?.t, 0)
            XCTAssertEqual(fit.keyframes.last?.t, 1)
            XCTAssertTrue(zip(fit.keyframes, fit.keyframes.dropFirst()).allSatisfy { $0.t < $1.t })
            XCTAssertTrue(fit.keyframes.allSatisfy { $0.value.isFinite && $0.velocity.isFinite })
            XCTAssertFalse(fit.isFloorBounce)

            let spring = CurveFitters.fitSpring(to: points, durationMs: 300)
            XCTAssertTrue([spring.stiffness, spring.damping, spring.initialVelocity, spring.rmse].allSatisfy(\.isFinite))
        }
    }

    func testFitsDoNotDependOnPlaybackSpeedOrRepetition() {
        let body = Ballistic(start: 0, contacts: [0.4, 0.75, 1.0], apexes: [0.0, 0.35, 0.65])
        let fast = fit(body.value, durationMs: 400)
        let slow = fit(body.value, durationMs: 4000)
        XCTAssertEqual(fast.cssLinear, slow.cssLinear)
        XCTAssertEqual(fast, fit(body.value, durationMs: 400))
        for kf in slow.keyframes { XCTAssertEqual(kf.tMs, kf.t * 4000, accuracy: 1e-9) }
    }

    // MARK: - Spring

    func testSpringRecoversKnownParameters() {
        let cases: [(k: Double, c: Double, v: Double, ms: Double)] = [
            (260, 9, 42, 1070),   // peaks near three times the travel
            (320, 16, 0, 460),
            (1800, 50, 0, 160),   // shorter than a blink, stiffer than any preset
            (14, 4.5, 0, 2600),   // slow and heavy
            (200, 34, 12, 700),   // overdamped with a push
            (180, 14, -9, 900)    // pulled back before release
        ]
        for spec in cases {
            let curve = curve {
                CurveMath.evalSpring(tSec: $0 * spec.ms / 1000, stiffness: spec.k, damping: spec.c, initialVelocity: spec.v)
            }
            let fit = CurveFitters.fitSpring(to: curve, durationMs: spec.ms)
            XCTAssertGreaterThan(fit.rSquared, 0.9999, "k \(spec.k)")
            XCTAssertEqual(fit.stiffness, spec.k, accuracy: spec.k * 0.02)
            XCTAssertEqual(fit.damping, spec.c, accuracy: spec.c * 0.02)
            XCTAssertEqual(fit.initialVelocity, spec.v, accuracy: max(0.1, abs(spec.v) * 0.02))
        }
    }

    /// A slow hand start used to fit best with a negative launch, which played as a dip the hand never made.
    func testSlowStartDoesNotDipBackwards() {
        let curve = curve { CurveMath.evalCubicBezier(x: $0, x1: 0.7, y1: 0, x2: 0.3, y2: 1) }
        let fit = CurveFitters.fitSpring(to: curve, durationMs: 900)
        XCTAssertGreaterThanOrEqual(fit.initialVelocity, 0)
        for i in 0...90 { XCTAssertGreaterThanOrEqual(play(fit, ms: Double(i) * 10), -1e-9) }
    }

    func testSmallPullBackDoesNotBecomeALargeOne() {
        let stops: [(Double, Double)] = [(0, 0), (0.06, -0.03), (0.35, 1.65), (0.52, 1.03), (0.67, 1.24), (1, 1)]
        let fit = CurveFitters.fitSpring(to: curve { eased($0, stops) }, durationMs: 780)
        let lowest = (0...78).map { play(fit, ms: Double($0) * 10) }.min() ?? 0
        XCTAssertGreaterThan(lowest, -0.05)
    }

    func testSpringSettlesWhenTheGestureDoes() {
        let held: [(Double, Double)] = [(0, 0), (0.25, 1.5), (0.65, 1.5), (0.85, 0.75), (1, 1)]
        let fit = CurveFitters.fitSpring(to: curve { eased($0, held) }, durationMs: 1600)
        for ms in stride(from: 3200.0, through: 6000, by: 50) {
            XCTAssertEqual(play(fit, ms: ms), 1, accuracy: 0.05)
        }
    }

    func testSpringIsContinuousThroughCriticalDamping() {
        for t in [0.01, 0.1, 0.3, 1.0, 5.0] {
            var previous: Double?
            for step in -40...40 {
                let damping = 40 * (1 + Double(step) * 1e-4)
                let value = CurveMath.evalSpring(tSec: t, stiffness: 400, damping: damping, initialVelocity: 6)
                XCTAssertTrue(value.isFinite)
                if let previous { XCTAssertEqual(value, previous, accuracy: 2e-4) }
                previous = value
            }
        }
        XCTAssertEqual(CurveMath.evalSpring(tSec: 60, stiffness: 400, damping: 4000), 1, accuracy: 0.01)
    }

    // MARK: - Exports

    func testBounceExportsPlayTheSameStopsAsTheApp() throws {
        let body = Ballistic(start: 0, contacts: [0.337, 0.6713, 0.8719, 1.0], apexes: [0.0, 0.64, 0.87, 0.947])
        let fit = fit(body.value, durationMs: 3000)
        let code = snippets(.bounce, fit: fit, durationMs: 3000)

        let css = try parseLinear(code.css)
        XCTAssertEqual(css.map(\.value), fit.keyframes.map(\.value))
        for (stop, kf) in zip(css, fit.keyframes) { XCTAssertEqual(stop.t, kf.t, accuracy: 1e-9) }
        XCTAssertTrue(code.css.hasPrefix("transition: transform 3000ms linear(0, "))
        XCTAssertTrue(code.framerMotion.contains("ease: \"linear\""), "Framer eases each segment unless told not to")
        XCTAssertTrue(code.remotion.contains("frame / fps"))
        XCTAssertEqual(code.afterEffects.components(separatedBy: "setValueAtTime").count - 1, fit.keyframes.count)

        let durations = code.swiftUI.components(separatedBy: "duration: ").dropFirst().compactMap {
            Double($0.prefix { $0.isNumber || $0 == "." })
        }
        XCTAssertEqual(durations.count, fit.keyframes.count - 1)
        XCTAssertEqual(durations.reduce(0, +), 3.0, accuracy: 1e-6)
    }

    func testLaunchExportsAsAnAnimationSoTheFirstFrameDoesNotJump() throws {
        let body = Ballistic(start: 1, contacts: [0.5, 1.0], apexes: [0.0, 0.5])
        let fit = fit(body.value, durationMs: 1000)
        let css = snippets(.bounce, fit: fit, durationMs: 1000).css
        XCTAssertFalse(css.contains("transition:"))
        XCTAssertTrue(css.contains("animation: momo-motion 1000ms linear(1, "))
        XCTAssertEqual(try parseLinear(css).map(\.value), fit.keyframes.map(\.value))
    }

    func testSpringExportsPlayTheFittedSpringUntilItRests() throws {
        let curve = curve { CurveMath.evalSpring(tSec: $0 * 0.8, stiffness: 190, damping: 7.5, initialVelocity: 28) }
        let spring = CurveFitters.fitSpring(to: curve, durationMs: 800)
        let bounce = CurveFitters.fitBounceAndKeyframes(to: curve, durationMs: 800)
        let code = snippets(.spring, spring: spring, fit: bounce, durationMs: 800)

        let total = try XCTUnwrap(Double(code.css.dropFirst("transition: transform ".count).prefix { $0.isNumber }))
        XCTAssertGreaterThan(total, 800)
        XCTAssertEqual(total, spring.playbackDurationMs(capturedMs: 800), accuracy: 0.51)
        XCTAssertEqual(spring.value(atMs: total), 1, accuracy: 0.0045)
        let stops = try parseLinear(code.css).map { Keyframe1D(t: $0.t, tMs: 0, value: $0.value, velocity: 0) }
        XCTAssertEqual(stops.last?.value, 1)
        for ms in stride(from: 0.0, through: total, by: 8) {
            XCTAssertEqual(CurveMath.evalKeyframes1D(t: ms / total, keyframes: stops), play(spring, ms: ms), accuracy: 0.03)
        }

        let launch = ScalarPhysics.number(spring.initialVelocity, 2)
        XCTAssertTrue(code.framerMotion.contains("velocity: \(launch) * (to - from)"))
        XCTAssertTrue(code.reanimated.contains("velocity: \(launch) * (to - from)"))
        XCTAssertTrue(code.swiftUI.contains("interpolatingSpring") && code.swiftUI.contains("initialVelocity: \(launch)"))
        XCTAssertTrue(code.remotion.hasPrefix("interpolate(frame / fps"), "Remotion's spring() drops launch velocity")
    }

    func testReportedQualityDescribesPlayback() {
        let curve = curve { eased($0, [(0, 0), (0.3, 1.4), (0.55, 0.7), (0.8, 1.1), (1, 1)]) }
        let fit = CurveFitters.fitBounceAndKeyframes(to: curve, durationMs: 900)
        let squares: [Double] = curve.map { pow($0.value - play(fit, $0.t), 2) }
        XCTAssertEqual(fit.rmse, sqrt(squares.reduce(0, +) / Double(squares.count)), accuracy: 1e-12)
        XCTAssertEqual(fit.peakOvershoot, (fit.keyframes.map(\.value).max() ?? 1) - 1, accuracy: 1e-12)
        XCTAssertEqual(fit.bounceCount, 3)
    }

    // MARK: - Helpers

    /// A reference body: one drop, toss or launch into `contacts[0]`, then one arc per later contact.
    private struct Ballistic {
        let start: Double
        let contacts: [Double]
        let apexes: [Double]

        func value(_ t: Double) -> Double {
            let k = contacts.firstIndex { t <= $0 } ?? contacts.count - 1
            if k > 0 {
                let u = (t - contacts[k - 1]) / (contacts[k] - contacts[k - 1])
                return 1 - (1 - apexes[k]) * 4 * u * (1 - u)
            }
            let climb = sqrt(max(0, start - apexes[0]))
            let fall = sqrt(1 - apexes[0])
            let top = contacts[0] * climb / (climb + fall)
            let s = (t - top) / (contacts[0] - top)
            return apexes[0] + (1 - apexes[0]) * s * s
        }
    }

    private func curve(_ value: (Double) -> Double) -> [CurvePoint] {
        (0..<64).map { CurvePoint(t: Double($0) / 63, value: value(Double($0) / 63), velocity: 0) }
    }

    private func fit(_ value: (Double) -> Double, durationMs: Double) -> BounceFit {
        CurveFitters.fitBounceAndKeyframes(to: curve(value), durationMs: durationMs)
    }

    /// Cosine easing between stops, the way a hand rounds off every turn.
    private func eased(_ t: Double, _ stops: [(Double, Double)]) -> Double {
        for (a, b) in zip(stops, stops.dropFirst()) where t <= b.0 {
            let u: Double = (t - a.0) / (b.0 - a.0)
            let blend: Double = 0.5 - 0.5 * cos(Double.pi * u)
            return a.1 + (b.1 - a.1) * blend
        }
        return stops[stops.count - 1].1
    }

    private func play(_ fit: BounceFit, _ t: Double) -> Double {
        CurveMath.evalKeyframes1D(t: t, keyframes: fit.keyframes)
    }

    private func play(_ fit: SpringFit, ms: Double) -> Double {
        CurveMath.evalSpring(
            tSec: ms / 1000, mass: fit.mass, stiffness: fit.stiffness, damping: fit.damping, initialVelocity: fit.initialVelocity
        )
    }

    private func floorContacts(_ fit: BounceFit) -> [Keyframe1D] {
        fit.keyframes.filter { $0.t > 0 && $0.value == 1.0 }
    }

    private func assertFollows(_ fit: BounceFit, _ curve: [CurvePoint], _ name: String, line: UInt = #line) {
        let values = curve.map(\.value)
        let range = (values.max() ?? 1) - (values.min() ?? 0)
        let worst = curve.map { abs($0.value - play(fit, $0.t)) }.max() ?? 0
        XCTAssertLessThan(worst, 0.018 * range + 0.001, name, line: line)
        XCTAssertGreaterThan(fit.rSquared, 0.998, name, line: line)
    }

    private func assertConstantAcceleration(_ fit: BounceFit, line: UInt = #line) {
        let edges = [0.0] + floorContacts(fit).map(\.t)
        for (a, b) in zip(edges, edges.dropFirst()) {
            let samples: [Double] = (0...4).map { play(fit, a + (b - a) * Double($0) / 4) }
            let bends: [Double] = (1...3).map { i in
                let before = samples[i] - samples[i - 1]
                let after = samples[i + 1] - samples[i]
                return after - before
            }
            for bend in bends {
                XCTAssertGreaterThan(bend, 0, line: line)
                XCTAssertEqual(bend, bends[1], accuracy: 0.015, line: line)
            }
        }
    }

    /// Within 10 ms of a 1 s motion, the body has to move at close to its contact speed on both sides.
    private func assertNoStallAtContacts(_ fit: BounceFit, line: UInt = #line) {
        let contacts = floorContacts(fit)
        let edges = [0.0] + contacts.map(\.t)
        for (k, contact) in contacts.enumerated() {
            let sides = k + 1 < contacts.count ? [(-0.01, edges[k]), (0.01, contacts[k + 1].t)] : [(-0.01, edges[k])]
            for (offset, neighbor) in sides {
                let lo = min(contact.t, neighbor)
                let hi = max(contact.t, neighbor)
                let apex = stride(from: lo, through: hi, by: 0.001).map { play(fit, $0) }.min() ?? 1
                let averageSpeed = (1 - apex) / (hi - lo)
                let contactSpeed = (1 - play(fit, contact.t + offset)) / 0.01
                XCTAssertGreaterThan(contactSpeed, 1.6 * averageSpeed, "Stall beside \(contact.t)", line: line)
            }
        }
    }

    private func parseLinear(_ css: String) throws -> [(t: Double, value: Double)] {
        let open = try XCTUnwrap(css.range(of: "linear("))
        let body = css[open.upperBound...].prefix { $0 != ")" }
        let stops: [String] = String(body).components(separatedBy: ", ")
        var parsed: [(t: Double, value: Double)] = []
        for stop in stops {
            let parts = stop.split(separator: " ")
            let value = try XCTUnwrap(Double(parts[0]))
            var t = parsed.isEmpty ? 0.0 : 1.0
            if parts.count > 1 {
                let percent = try XCTUnwrap(Double(parts[1].dropLast()))
                t = percent / 100
            }
            parsed.append((t: t, value: value))
        }
        return parsed
    }

    private func snippets(_ model: FitModel, spring: SpringFit? = nil, fit: BounceFit, durationMs: Double) -> CodeSnippets {
        let spring = spring ?? SpringFit(
            mass: 1, stiffness: 100, damping: 20, initialVelocity: 0, dampingRatio: 1, response: 0.628, bounce: 0, rmse: 0, rSquared: 1
        )
        return CodeGenerator.generate(
            kind: model == .spring ? .spring : .bounce,
            model: model,
            timing: TimingSummary(
                durationMs: durationMs, rawDurationMs: durationMs, scaledDurationMs: durationMs, timeScale: 1,
                sampleRateHz: 120, frameCount: 64, trimmedLeadMs: 0, trimmedTailMs: 0
            ),
            fits: MotionFits(
                bezier: BezierFit(x1: 0, y1: 0, x2: 1, y2: 1, rmse: 0, rSquared: 1), spring: spring, bounce: fit,
                keyframes: fit.keyframes, path: nil, transform: nil, multi: nil
            )
        )
    }
}

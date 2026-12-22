import Foundation

/// Scalar motion solver behind `CurveFitters.fitSpring` and `CurveFitters.fitBounceAndKeyframes`.
///
/// Two solvers share one output format, a list of keyframes joined by straight lines:
/// - `solveFloorBounce` rebuilds a drop, toss or launch as constant-acceleration arcs that meet a floor at 1.0.
/// - `followFreeform` traces any other scalar motion, including holds, without claiming a floor.
///
/// `CurveMath.evalKeyframes1D` and CSS `linear()` both interpolate linearly between stops, so the app
/// and the exported code play the same motion.
enum ScalarPhysics {
    /// Smallest swing, in travel units, that counts as a change of direction.
    static let reversalProminence = 0.045
    /// Largest gap between a ballistic arc and the straight lines that stand in for it.
    private static let chordTolerance = 0.0025

    // MARK: - Turning Points

    /// Indices of interior peaks and troughs whose swing is at least `prominence`.
    /// Equal samples around a turning point resolve to the middle of the run.
    static func turningPoints(_ v: [Double], prominence: Double = reversalProminence) -> [Int] {
        guard v.count >= 3 else { return [] }
        var turns: [Int] = []
        var direction = 0
        var lowest = v[0]
        var highest = v[0]
        var extreme = 0
        for i in 1..<v.count {
            if direction == 0 {
                lowest = min(lowest, v[i])
                highest = max(highest, v[i])
                if v[i] - lowest >= prominence {
                    direction = 1
                    extreme = i
                } else if highest - v[i] >= prominence {
                    direction = -1
                    extreme = i
                }
                continue
            }
            let gain = (v[i] - v[extreme]) * Double(direction)
            if gain > 0 {
                extreme = i
            } else if -gain >= prominence {
                turns.append(extreme)
                direction = -direction
                extreme = i
            }
        }
        return turns.map { turn in
            var end = turn
            while end + 1 < v.count - 1 && abs(v[end + 1] - v[turn]) < 1e-9 { end += 1 }
            return (turn + end) / 2
        }
    }

    // MARK: - Floor Bounce

    /// One flight between two instants, with constant acceleration toward the floor.
    private struct Arc {
        let start: Double
        let end: Double
        let startValue: Double
        let endValue: Double
        /// Value change per normalized time squared. Positive pulls toward the floor at 1.0.
        let acceleration: Double

        var duration: Double { end - start }
        var launchVelocity: Double {
            (endValue - startValue) / duration - 0.5 * acceleration * duration
        }
        func value(_ t: Double) -> Double {
            let dt = t - start
            return startValue + launchVelocity * dt + 0.5 * acceleration * dt * dt
        }
        func velocity(_ t: Double) -> Double { launchVelocity + acceleration * (t - start) }
    }

    /// Returns keyframes only when the motion reads as a body bouncing on a floor at 1.0.
    ///
    /// Contact times come from the performance. Hand-drawn contacts round off before they reach the floor,
    /// so each accepted contact is lifted to 1.0 while apex heights stay where they were drawn.
    static func solveFloorBounce(times t: [Double], values v: [Double]) -> [Keyframe1D]? {
        let n = v.count
        let turns = turningPoints(v)
        guard n >= 8, turns.count >= 2, (v.max() ?? 2) <= 1.08 else { return nil }

        // Once two rebounds establish a floor, a smaller last hop can
        // fall below the threshold used to discover a bounce. Look only
        // after the final clear apex. Keep the extra contact if the same
        // flight checks still hold, so it cannot stretch the previous arc.
        if turns.count >= 4, let apex = turns.last, v[apex] < v[turns[turns.count - 2]],
           v[n - 1] >= 0.98 {
            let extra = turningPoints(Array(v[apex...]), prominence: 2 * chordTolerance).map { $0 + apex }
            if extra.count == 2, extra[0] >= apex + 2, extra[1] >= extra[0] + 2,
               extra[1] <= n - 3, v[extra[0]] >= 0.98, v[extra[1]] > v[apex],
               let refined = fitFlights(t, v, turns: turns + extra) {
                return refined
            }
        }
        return fitFlights(t, v, turns: turns)
    }

    private static func fitFlights(_ t: [Double], _ v: [Double], turns: [Int]) -> [Keyframe1D]? {
        let n = v.count
        let firstIsContact = v[turns[0]] > v[0]
        let contacts = turns.indices.filter { ($0 % 2 == 0) == firstIsContact }.map { turns[$0] }
        guard let firstContact = contacts.first, let lastContact = contacts.last else { return nil }

        // Every flight is bounded by the start, a contact, or the end.
        let bounds = [0] + contacts + [n - 1]
        let apexes: [Int] = (0..<(bounds.count - 1)).map { k in
            (bounds[k]...bounds[k + 1]).min { v[$0] < v[$1] } ?? bounds[k]
        }
        let drops = apexes.map { 1.0 - v[$0] }

        // A contact has to return more than halfway to the floor from its higher neighboring apex.
        for (k, c) in contacts.enumerated() where 1.0 - v[c] > 0.5 * max(drops[k], drops[k + 1]) {
            return nil
        }
        let lowestContact = contacts.map { v[$0] }.min() ?? 1.0
        let lastTurnIsApex = turns[turns.count - 1] != lastContact
        let lands = lastTurnIsApex || drops[drops.count - 1] < reversalProminence
        let endGrounded = lands
            && (1.0 - v[n - 1] <= 0.5 * drops[drops.count - 1] || v[n - 1] >= lowestContact - 0.05)
        let startGrounded = 1.0 - v[0] <= 0.12 * drops[0] && apexes[0] > 0

        // One complete flight from floor to floor is the least evidence of a bounce.
        guard contacts.count >= 2 || startGrounded || (endGrounded && lastTurnIsApex) else { return nil }

        // Both ends of a flight share one floor, so its shorter side is more than half its longer side.
        // A climb that pauses, dips and climbs again fails here.
        for k in apexes.indices {
            guard k > 0 || startGrounded, k < apexes.count - 1 || (endGrounded && lastTurnIsApex) else { continue }
            let sides = [v[bounds[k]], v[bounds[k + 1]]].map { $0 - v[apexes[k]] }.sorted()
            if sides[0] < 0.5 * sides[1] { return nil }
        }

        // Holds are not bounces. A ballistic arc spends 22% of its flight within 5% of the apex.
        for k in apexes.indices where k > 0 || startGrounded {
            guard k < apexes.count - 1 || (endGrounded && lastTurnIsApex) else { continue }
            let limit = v[apexes[k]] + 0.05 * drops[k]
            if dwell(around: apexes[k], t, isInside: { v[$0] <= limit }) > 0.40 * (t[bounds[k + 1]] - t[bounds[k]]) {
                return nil
            }
        }
        var sharpContacts = 0
        for (k, c) in contacts.enumerated() {
            let limit = v[c] - 0.08 * max(drops[k], drops[k + 1])
            let approach = t[apexes[k + 1]] - t[apexes[k]]
            let rest = dwell(around: c, t, isInside: { v[$0] >= limit })
            if rest > 0.36 * approach && (k < contacts.count - 1 || lastTurnIsApex) { return nil }
            if rest < 0.10 * approach { sharpContacts += 1 }
        }

        // With no sequence of decaying flights to corroborate a rebound,
        // require a sharp reversal. A slow, rounded dip has no impact.
        if contacts.count == 1 && !startGrounded && sharpContacts == 0 { return nil }

        // Resolve contacts between samples, then look for rest before the first flight and after the last.
        let contactTimes = contacts.enumerated().map { k, c in
            refineContact(c, from: apexes[k], to: apexes[k + 1], t, v)
        }
        let release = restDuration(t: t, v: v, until: firstContact, contactTime: contactTimes[0])
        var landing = 1.0
        if endGrounded {
            let reversedRest = restDuration(
                t: t.reversed().map { 1.0 - $0 },
                v: v.reversed(),
                until: n - 1 - lastContact,
                contactTime: 1.0 - contactTimes[contactTimes.count - 1]
            )
            landing = lastTurnIsApex ? 1.0 - reversedRest : contactTimes[contactTimes.count - 1]
        }

        var edges = [release] + contactTimes
        if landing > edges[edges.count - 1] + 1e-6 { edges.append(landing) }
        for k in 1..<edges.count where edges[k] - edges[k - 1] < 0.01 { return nil }

        // Flights between two contacts carry the gravity evidence, so solve them before the edge flights.
        var arcs = [Arc?](repeating: nil, count: edges.count - 1)
        var hopGravity: [Double] = []
        var ceiling = Double.infinity
        for k in arcs.indices {
            let opensOnFloor = k > 0 || startGrounded
            let closesOnFloor = k < contacts.count || endGrounded
            guard opensOnFloor && closesOnFloor else { continue }
            let height = min(drops[k], ceiling)
            if drops[k] > 1.15 * ceiling { return nil }
            ceiling = height
            let duration = edges[k + 1] - edges[k]
            let gravity = 8.0 * height / (duration * duration)
            arcs[k] = Arc(start: edges[k], end: edges[k + 1], startValue: 1, endValue: 1, acceleration: gravity)
            hopGravity.append(gravity)
        }
        guard !hopGravity.isEmpty else { return nil }
        let typicalGravity = hopGravity.sorted()[hopGravity.count / 2]
        if arcs[0] == nil {
            arcs[0] = airborneArc(
                from: edges[0], to: edges[1], openValue: v[0], apexValue: v[apexes[0]],
                released: release > 0, gravity: typicalGravity
            )
        }
        if arcs[arcs.count - 1] == nil {
            let k = arcs.count - 1
            let mirrored = airborneArc(
                from: 0, to: edges[k + 1] - edges[k], openValue: v[n - 1], apexValue: v[apexes[k]],
                released: false, gravity: typicalGravity
            )
            arcs[k] = Arc(
                start: edges[k], end: edges[k + 1], startValue: 1, endValue: v[n - 1],
                acceleration: mirrored.acceleration
            )
        }
        let flights = arcs.compactMap { $0 }

        // One body falls at one rate. Allow for an uneven hand, not for a glide stitched to a snap.
        let gravities = flights.map(\.acceleration)
        guard let weakest = gravities.min(), let strongest = gravities.max(),
              weakest > 0, strongest <= 6.0 * weakest else { return nil }

        // A contact keeps a fair share of its speed. A snap followed by a slow sag keeps almost none.
        for (before, after) in zip(flights, flights.dropFirst())
        where abs(after.launchVelocity) < 0.2 * before.velocity(before.end) {
            return nil
        }

        // An even rocking motion is only a bounce when its contacts are sharp.
        let heights = drops.filter { $0 >= reversalProminence }
        if let first = heights.first, let last = heights.last, last > 0.9 * first,
           sharpContacts < contacts.count {
            return nil
        }

        var keyframes: [Keyframe1D] = []
        if release > 0 {
            let restValue = startGrounded ? 1.0 : v[0]
            keyframes.append(Keyframe1D(t: 0, tMs: 0, value: restValue, velocity: 0))
        }
        for arc in flights { keyframes += sample(arc) }
        if let last = flights.last {
            let closesAtEnd = last.end >= 1.0 - 1e-6
            keyframes.append(Keyframe1D(
                t: last.end, tMs: 0, value: last.endValue, velocity: closesAtEnd ? last.velocity(last.end) : 0
            ))
            if !closesAtEnd { keyframes.append(Keyframe1D(t: 1, tMs: 0, value: last.endValue, velocity: 0)) }
        }
        return keyframes
    }

    /// Time spent continuously inside a band around `index`, measured across sample gaps.
    private static func dwell(around index: Int, _ t: [Double], isInside: (Int) -> Bool) -> Double {
        var lo = index
        var hi = index
        while lo > 0 && isInside(lo - 1) { lo -= 1 }
        while hi < t.count - 1 && isInside(hi + 1) { hi += 1 }
        return t[hi] - t[lo]
    }

    /// Vertex of the parabola through a sample and its neighbors.
    private static func vertex(_ i: Int, _ t: [Double], _ v: [Double]) -> (t: Double, value: Double) {
        guard i > 0, i < v.count - 1 else { return (t[i], v[i]) }
        let curvature = v[i - 1] - 2 * v[i] + v[i + 1]
        guard abs(curvature) > 1e-9 else { return (t[i], v[i]) }
        let slope = 0.5 * (v[i + 1] - v[i - 1])
        let offset = max(-0.5, min(0.5, -slope / curvature))
        return (t[i] + offset * 0.5 * (t[i + 1] - t[i - 1]), v[i] + 0.5 * slope * offset)
    }

    /// Find the instant, within one sample of the observed peak, where both neighboring flights meet.
    private static func refineContact(_ c: Int, from left: Int, to right: Int, _ t: [Double], _ v: [Double]) -> Double {
        // A body can rest before it drops. Free fall itself spends its first tenth within 1% of the start,
        // so only stillness beyond that moves the release.
        var a = vertex(left, t, v)
        var opening = left
        if left == 0 {
            let still = (0..<c).prefix { abs(v[$0] - v[0]) <= 0.01 * abs(v[c] - v[0]) }.last ?? 0
            a.t = max(t[0], t[0] + (t[still] - t[0] - 0.1 * (t[c] - t[0])) / 0.9)
            opening = (0..<c).first { t[$0] >= a.t } ?? 0
        }
        let b = right == v.count - 1 ? (t: t[right], value: v[right]) : vertex(right, t, v)
        guard c - opening >= 2, right - c >= 2 else { return t[c] }

        func misfit(_ contact: Double) -> Double {
            var rows: [(weight: Double, rest: Double)] = []
            for i in opening...right {
                let apex = t[i] <= contact ? a : b
                let s = (t[i] - apex.t) / (contact - apex.t)
                rows.append((s * s, v[i] - apex.value * (1 - s * s)))
            }
            let denominator = rows.reduce(0) { $0 + $1.weight * $1.weight }
            let level = rows.reduce(0) { $0 + $1.weight * $1.rest } / max(1e-9, denominator)
            return rows.reduce(0) { $0 + pow($1.rest - level * $1.weight, 2) }
        }

        let lo = t[c - 1]
        let hi = t[c + 1]
        let steps = 48
        var best = t[c]
        var bestCost = Double.infinity
        for s in 0...steps {
            let candidate = lo + (hi - lo) * Double(s) / Double(steps)
            let cost = misfit(candidate)
            if cost < bestCost {
                bestCost = cost
                best = candidate
            }
        }
        var span = (hi - lo) / Double(steps)
        for _ in 0..<12 {
            for candidate in [best - span, best + span] where candidate > lo && candidate < hi {
                let cost = misfit(candidate)
                if cost < bestCost {
                    bestCost = cost
                    best = candidate
                }
            }
            span *= 0.5
        }
        // A true corner lies between the neighboring samples. Landing on one means the arcs do not fit here.
        let edge = 0.02 * (hi - lo)
        return best - lo > edge && hi - best > edge ? best : t[c]
    }

    /// Length of stillness before the first flight, or 0 when a flight from the first sample explains the data.
    /// A hand eases into a launch, so rounding alone must not turn into a pause on the floor.
    private static func restDuration(t: [Double], v: [Double], until contact: Int, contactTime: Double) -> Double {
        guard contact >= 4 else { return 0 }
        let range = Array(0...contact)
        let apex = range.min { v[$0] < v[$1] } ?? 0
        let tosses = v[0] - v[apex] >= reversalProminence
        let rise = v[contact] - v[0]

        func misfit(_ release: Double) -> Double {
            let span = contactTime - release
            let flight = range.filter { t[$0] > release && t[$0] <= contactTime }
            let shape = flight.map { i -> (line: Double, bow: Double) in
                let u = (t[i] - release) / span
                return (v[0] + rise * u, u * (1 - u))
            }
            var bow = release > 0 && !tosses ? rise : 0
            if release == 0 || tosses {
                let numerator = zip(flight, shape).reduce(0) { $0 + ($1.1.line - v[$1.0]) * $1.1.bow }
                bow = max(0, numerator / max(1e-9, shape.reduce(0) { $0 + $1.bow * $1.bow }))
            }
            let flying = zip(flight, shape).reduce(0) { $0 + pow($1.1.line - bow * $1.1.bow - v[$1.0], 2) }
            let resting = range.filter { t[$0] <= release }.reduce(0) { $0 + pow(v[$1] - v[0], 2) }
            return flying + resting
        }

        let baseline = misfit(0)
        guard sqrt(baseline / Double(range.count)) > 0.02 else { return 0 }
        let height = max(abs(rise), v[0] - v[apex])
        let stillUntil = t[range.first { abs(v[$0] - v[0]) > 0.03 * height } ?? contact]
        guard stillUntil > 0.2 * (contactTime - stillUntil) else { return 0 }
        let latest = min(stillUntil, contactTime - 3 * (t[1] - t[0]))
        var best = 0.0
        var bestCost = baseline
        var candidate = 0.04
        while candidate <= latest {
            let cost = misfit(candidate)
            if cost < bestCost {
                bestCost = cost
                best = candidate
            }
            candidate += 0.0025
        }
        return bestCost <= 0.5 * baseline ? best : 0
    }

    /// Flight from an airborne `openValue` to the floor, over the observed apex when there is one.
    private static func airborneArc(
        from start: Double, to end: Double, openValue: Double, apexValue: Double, released: Bool, gravity: Double
    ) -> Arc {
        let duration = end - start
        let openHeight = max(0, 1 - openValue)
        let fromRest = 2 * openHeight / (duration * duration)
        let acceleration: Double
        if released {
            acceleration = fromRest
        } else if openValue - apexValue > 0.02 {
            let climb = sqrt(2 * (openValue - apexValue)) + sqrt(2 * (1 - apexValue))
            acceleration = climb * climb / (duration * duration)
        } else {
            // No visible rise, so a thrown start is possible but an upward kick is not.
            acceleration = min(fromRest, gravity)
        }
        return Arc(start: start, end: end, startValue: openValue, endValue: 1, acceleration: acceleration)
    }

    /// Straight-line stand-in for an arc, split at its apex. The closing contact belongs to the next arc.
    private static func sample(_ arc: Arc) -> [Keyframe1D] {
        let apex = arc.start - arc.launchVelocity / arc.acceleration
        let inside = apex > arc.start + 0.02 * arc.duration && apex < arc.end - 0.02 * arc.duration
        let pieces = inside ? [(arc.start, apex), (apex, arc.end)] : [(arc.start, arc.end)]
        return pieces.flatMap { lo, hi -> [Keyframe1D] in
            let steps = max(2, min(16, Int(ceil((hi - lo) * sqrt(arc.acceleration / (8 * chordTolerance))))))
            return (0..<steps).map { s in
                let t = lo + (hi - lo) * Double(s) / Double(steps)
                return Keyframe1D(t: t, tMs: 0, value: arc.value(t), velocity: arc.velocity(t))
            }
        }
    }

    // MARK: - Freeform

    /// Trace any scalar motion to within `tolerance` of its range.
    ///
    /// Knots start at the ends and every turning point, then go wherever the trace is furthest off.
    /// Slopes are limited so nothing overshoots a knot or wobbles through a hold, and a sharp corner
    /// keeps its separate incoming and outgoing speeds.
    static func followFreeform(times t: [Double], values v: [Double], tolerance: Double) -> [Keyframe1D] {
        let n = v.count
        let range = (v.max() ?? 1) - (v.min() ?? 0)
        guard n >= 3, range > 1e-6 else {
            return [0, n - 1].map { Keyframe1D(t: t[$0], tMs: 0, value: v[$0], velocity: 0) }
        }
        let budget = max(1e-4, tolerance) * range
        let anchors = [0] + turningPoints(v, prominence: max(0.02 * range, 2 * budget)) + [n - 1]
        var knots = anchors
        var slopes = knotSlopes(knots, t, v)
        while knots.count < n {
            var worst = 0.7 * budget
            var insertion: (position: Int, sample: Int)?
            for k in 0..<(knots.count - 1) where knots[k + 1] - knots[k] > 1 {
                for i in (knots[k] + 1)..<knots[k + 1] {
                    let error = abs(hermite(t[i], k, knots, slopes, t, v).value - v[i])
                    if error > worst {
                        worst = error
                        insertion = (k + 1, i)
                    }
                }
            }
            guard let insertion else { break }
            knots.insert(insertion.sample, at: insertion.position)
            slopes = knotSlopes(knots, t, v)
        }

        var dense: [Keyframe1D] = []
        var keep: [Int] = []
        let fixed = Set(anchors)
        for k in 0..<(knots.count - 1) {
            if fixed.contains(knots[k]) { keep.append(dense.count) }
            let steps = max(4, (knots[k + 1] - knots[k]) * 4)
            for s in 0..<steps {
                let at = t[knots[k]] + (t[knots[k + 1]] - t[knots[k]]) * Double(s) / Double(steps)
                let point = hermite(at, k, knots, slopes, t, v)
                dense.append(Keyframe1D(t: at, tMs: 0, value: point.value, velocity: point.velocity))
            }
        }
        keep.append(dense.count)
        dense.append(Keyframe1D(t: t[n - 1], tMs: 0, value: v[n - 1], velocity: slopes[slopes.count - 1].incoming))

        var result: [Keyframe1D] = []
        for k in 0..<(keep.count - 1) {
            result += simplify(dense, keep[k], keep[k + 1], tolerance: 0.25 * budget).dropLast().map { dense[$0] }
        }
        return result + [dense[dense.count - 1]]
    }

    private typealias KnotSlope = (incoming: Double, outgoing: Double)

    private static func knotSlopes(_ knots: [Int], _ t: [Double], _ v: [Double]) -> [KnotSlope] {
        let last = v.count - 1
        func secant(_ a: Int, _ b: Int) -> Double {
            let dt = t[b] - t[a]
            return abs(dt) > 1e-9 ? (v[b] - v[a]) / dt : 0
        }
        /// Slope at `i` read from one side only, so a corner does not average to zero.
        func oneSided(_ i: Int, _ direction: Int) -> Double {
            let near = i + direction
            let far = i + 2 * direction
            guard near >= 0, near <= last else { return 0 }
            guard far >= 0, far <= last else { return secant(i, near) }
            return 2 * secant(i, near) - secant(i, far)
        }
        func limited(_ slope: Double, _ chord: Double) -> Double {
            slope * chord <= 0 ? 0 : copysign(min(abs(slope), 3 * abs(chord)), chord)
        }

        return knots.indices.map { k in
            let i = knots[k]
            if k == 0 {
                let slope = limited(oneSided(i, 1), secant(i, knots[1]))
                return (slope, slope)
            }
            if k == knots.count - 1 {
                let slope = limited(oneSided(i, -1), secant(knots[k - 1], i))
                return (slope, slope)
            }
            let before = secant(knots[k - 1], i)
            let after = secant(i, knots[k + 1])
            if before * after < 0 {
                let incoming = oneSided(i, -1)
                let outgoing = oneSided(i, 1)
                let isCorner = abs(incoming) > 0.6 * abs(secant(max(0, i - 3), i))
                    && abs(outgoing) > 0.6 * abs(secant(i, min(last, i + 3)))
                return isCorner ? (limited(incoming, before), limited(outgoing, after)) : (0, 0)
            }
            let reach = min(2, i, last - i)
            var numerator = 0.0
            var denominator = 0.0
            for d in 1...max(1, reach) {
                let dt = t[i + d] - t[i - d]
                numerator += dt * (v[i + d] - v[i - d])
                denominator += dt * dt
            }
            let slope = limited(limited(numerator / max(1e-12, denominator), before), after)
            return (slope, slope)
        }
    }

    private static func hermite(
        _ at: Double, _ k: Int, _ knots: [Int], _ slopes: [KnotSlope], _ t: [Double], _ v: [Double]
    ) -> (value: Double, velocity: Double) {
        let a = knots[k]
        let b = knots[k + 1]
        let h = max(1e-9, t[b] - t[a])
        let u = (at - t[a]) / h
        let m0 = slopes[k].outgoing * h
        let m1 = slopes[k + 1].incoming * h
        let dv = v[b] - v[a]
        let c2 = 3 * dv - 2 * m0 - m1
        let c3 = m0 + m1 - 2 * dv
        return (v[a] + u * (m0 + u * (c2 + u * c3)), (m0 + u * (2 * c2 + 3 * u * c3)) / h)
    }

    /// Ramer-Douglas-Peucker on vertical error, which is the error a viewer sees during playback.
    private static func simplify(_ points: [Keyframe1D], _ start: Int, _ end: Int, tolerance: Double) -> [Int] {
        guard end > start + 1 else { return [start, end] }
        let a = points[start]
        let b = points[end]
        var worst = tolerance
        var split = -1
        for i in (start + 1)..<end {
            let line = a.value + (b.value - a.value) * (points[i].t - a.t) / max(1e-9, b.t - a.t)
            let error = abs(points[i].value - line)
            if error > worst {
                worst = error
                split = i
            }
        }
        guard split > 0 else { return [start, end] }
        return simplify(points, start, split, tolerance: tolerance).dropLast()
            + simplify(points, split, end, tolerance: tolerance)
    }

    // MARK: - Spring

    /// Stiffness and damping are searched. The best launch velocity for each pair has a closed form.
    static func solveSpring(
        times: [Double], values: [Double], durationSec: Double
    ) -> (stiffness: Double, damping: Double, velocity: Double) {
        // A spring may start backwards only as far as the hand did.
        let deepest = min(0, values.min() ?? 0)
        let sampleCount = times.count
        let denomCount = Double(max(1, sampleCount))

        @Sendable
        func solve(
            _ omega: Double,
            _ zeta: Double,
            still: inout [Double],
            push: inout [Double]
        ) -> (velocity: Double, cost: Double) {
            let k = omega * omega
            let c = 2 * zeta * omega
            CurveMath.evalSpringBasis(times: times, stiffness: k, damping: c, still: &still, push: &push)
            var numerator = 0.0
            var denominator = 0.0
            for i in 0..<sampleCount {
                numerator += (values[i] - still[i]) * push[i]
                denominator += push[i] * push[i]
            }
            var velocity = denominator > 1e-12 ? numerator / denominator : 0
            if velocity < 0 {
                var slowest = deepest < -0.01 ? -Double.infinity : 0
                for i in 0..<sampleCount where times[i] > 0 {
                    guard push[i] > 0 else { break }
                    slowest = max(slowest, (deepest - 0.01 - still[i]) / push[i])
                }
                velocity = max(min(0, slowest), velocity)
            }
            var sum = 0.0
            for i in 0..<sampleCount {
                let diff = still[i] + velocity * push[i] - values[i]
                sum += diff * diff
            }
            return (velocity, sqrt(sum / denomCount))
        }

        // The gesture ends at rest, so the spring has to as well. Its slowest term must decay by e^-3 over the
        // gesture. Without this, a slow swing can imitate an overshoot that was held and then dropped.
        // `evalSpring` floors stiffness at 1.
        let settle = 3.0 / durationSec
        let slowest = max(1.0, settle)
        let fastest = max(slowest * 4, 80 / durationSec)
        @Sendable
        func bounded(_ p: [Double]) -> (omega: Double, zeta: Double, excess: Double) {
            let omega = max(slowest, min(fastest, exp(p[0])))
            let zetaFloor = min(1.0, max(0.1, settle / omega))
            // Overdamped springs settle at the slower root, so cap damping where that root gets too slow.
            let ratio = min(1.0, settle / omega)
            let zetaCeiling = max(1.0, min(1.5, (1 + ratio * ratio) / (2 * ratio)))
            let zeta = max(zetaFloor, min(zetaCeiling, p[1]))
            return (omega, zeta, abs(exp(p[0]) - omega) / omega + abs(p[1] - zeta))
        }

        let omegaSteps = 28
        let zetas: [Double] = [0.1, 0.16, 0.24, 0.33, 0.43, 0.54, 0.66, 0.8, 1.0, 1.25]
        let logSlowest = log(slowest)
        let logSpan = log(fastest) - logSlowest
        let totalStarts = (omegaSteps + 1) * zetas.count

        let startSlots = ParallelSlotStorage<(params: [Double], cost: Double)>(
            repeating: (params: [0.0, 0.0], cost: .infinity),
            count: totalStarts
        )
        DispatchQueue.concurrentPerform(iterations: omegaSteps + 1) { i in
            var still = [Double](repeating: 0, count: sampleCount)
            var push = [Double](repeating: 0, count: sampleCount)
            let logOmega = logSlowest + logSpan * Double(i) / Double(omegaSteps)
            let base = i * zetas.count
            for j in zetas.indices {
                let b = bounded([logOmega, zetas[j]])
                startSlots[base + j] = ([logOmega, b.zeta], solve(b.omega, b.zeta, still: &still, push: &push).cost)
            }
        }
        var starts = startSlots.toArray()
        starts.sort { $0.cost < $1.cost }

        let topStarts = Array(starts.prefix(4))
        let refinedSlots = ParallelSlotStorage<(params: [Double], cost: Double)>(
            repeating: (params: [0.0, 0.0], cost: .infinity),
            count: topStarts.count
        )
        DispatchQueue.concurrentPerform(iterations: topStarts.count) { idx in
            var still = [Double](repeating: 0, count: sampleCount)
            var push = [Double](repeating: 0, count: sampleCount)
            let refined = CurveMath.nelderMead(
                initial: topStarts[idx].params, step: [0.06, 0.05], maxIterations: 160, tolerance: 1e-9
            ) { p in
                let b = bounded(p)
                return solve(b.omega, b.zeta, still: &still, push: &push).cost + 0.1 * b.excess
            }
            refinedSlots[idx] = (refined.params, refined.value)
        }

        var best = starts[0]
        for idx in 0..<topStarts.count {
            let refined = refinedSlots[idx]
            if refined.cost < best.cost { best = refined }
        }
        let b = bounded(best.params)
        var finalStill = [Double](repeating: 0, count: sampleCount)
        var finalPush = [Double](repeating: 0, count: sampleCount)
        return (b.omega * b.omega, 2 * b.zeta * b.omega, solve(b.omega, b.zeta, still: &finalStill, push: &finalPush).velocity)
    }

    /// Play a spring as keyframes until it rests, which can be later than the end of the gesture.
    static func springKeyframes(_ spring: SpringFit, durationMs: Double) -> (keyframes: [Keyframe1D], durationMs: Double) {
        let total = spring.playbackDurationMs(capturedMs: durationMs)
        let quarterMs = spring.quarterPeriodMs
        // The spring is sampled finely enough for the fastest swing before the trace thins it out.
        let count = max(96, min(720, Int(total / quarterMs * 24)))
        let t = (0..<count).map { Double($0) / Double(count - 1) }
        var v = t.map { spring.value(atMs: $0 * total) }
        v[count - 1] = 1
        return (finalize(followFreeform(times: t, values: v, tolerance: 0.006), durationMs: total), total)
    }

    // MARK: - Output

    /// Round stops to the precision every exporter prints, so playback and exported code share one set of numbers.
    static func finalize(_ keyframes: [Keyframe1D], durationMs: Double) -> [Keyframe1D] {
        var result: [Keyframe1D] = []
        for kf in keyframes {
            let t = (max(0, min(1, kf.t)) * 10_000).rounded() / 10_000
            let value = (kf.value * 1_000).rounded() / 1_000
            // Two stops can round to one instant. The later one wins so the final value survives.
            if let last = result.last, t <= last.t, result.count > 1 { result.removeLast() }
            if let last = result.last, t <= last.t { continue }
            result.append(Keyframe1D(t: t, tMs: t * durationMs, value: value == 0 ? 0 : value, velocity: kf.velocity))
        }
        return result
    }

    static func cssLinear(_ keyframes: [Keyframe1D]) -> String {
        let stops = keyframes.enumerated().map { i, kf in
            i == 0 || i == keyframes.count - 1
                ? number(kf.value, 3)
                : "\(number(kf.value, 3)) \(number(kf.t * 100, 2))%"
        }
        return "linear(\(stops.joined(separator: ", ")))"
    }

    /// Fixed-point text without trailing zeros.
    static func number(_ value: Double, _ places: Int) -> String {
        var text = String(format: "%.\(places)f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }
}

extension SpringFit {
    fileprivate var quarterPeriodMs: Double {
        let safeK = stiffness.isFinite ? max(1, stiffness) : 360
        let safeM = mass.isFinite ? max(0.05, mass) : 1
        return 500 * Double.pi / sqrt(safeK / safeM)
    }

    public func value(atMs elapsed: Double) -> Double {
        CurveMath.evalSpring(tSec: elapsed / 1000, mass: mass, stiffness: stiffness,
                             damping: damping, initialVelocity: initialVelocity)
    }

    /// Keep the measured gesture clock, then allow any residual motion to settle.
    /// Check a whole period to avoid treating one crossing of the target as rest.
    public func playbackDurationMs(capturedMs: Double) -> Double {
        let gesture = capturedMs.isFinite ? max(1, min(60_000_000, capturedMs)) : 320
        let quarter = max(1e-3, quarterPeriodMs)
        func isResting(after ms: Double) -> Bool {
            stride(from: 0.0, through: 4.0, by: 0.25).allSatisfy {
                abs(value(atMs: ms + $0 * quarter) - 1) < 0.004
            }
        }
        var total = gesture
        while !isResting(after: total) && total < 8 * gesture { total += max(4, gesture * 0.02) }
        return total
    }
}

/// Contiguous indexed storage for `DispatchQueue.concurrentPerform` where each index is written by a single worker.
final class ParallelSlotStorage<Element>: @unchecked Sendable {
    let count: Int
    private let buffer: UnsafeMutablePointer<Element>

    init(repeating value: Element, count: Int) {
        self.count = count
        self.buffer = .allocate(capacity: count)
        self.buffer.initialize(repeating: value, count: count)
    }

    deinit {
        buffer.deinitialize(count: count)
        buffer.deallocate()
    }

    subscript(index: Int) -> Element {
        get { buffer[index] }
        set { buffer[index] = newValue }
    }

    func toArray() -> [Element] {
        Array(UnsafeBufferPointer(start: buffer, count: count))
    }
}

import Foundation

public struct OneEuroFilter: Sendable {
    private let minCutoff: Double
    private let beta: Double
    private let dCutoff: Double

    private var xPrev: Double?
    private var dxPrev: Double = 0
    private var tPrev: Double?

    public init(minCutoff: Double = 1.6, beta: Double = 0.035, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    private func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / max(dt, 1e-5))
    }

    public mutating func filter(_ x: Double, tSec: Double) -> Double {
        guard let prevX = xPrev, let prevT = tPrev else {
            xPrev = x
            tPrev = tSec
            dxPrev = 0
            return x
        }
        let dt = max(tSec - prevT, 1e-4)
        let dx = (x - prevX) / dt
        let aD = alpha(cutoff: dCutoff, dt: dt)
        let dxHat = aD * dx + (1.0 - aD) * dxPrev

        let cutoff = minCutoff + beta * abs(dxHat)
        let a = alpha(cutoff: cutoff, dt: dt)
        let xHat = a * x + (1.0 - a) * prevX

        xPrev = xHat
        dxPrev = dxHat
        tPrev = tSec
        return xHat
    }
}

public struct ExtractedTrack: Sendable {
    public let fingerId: Int
    public let samples: [TouchSample]
}

public enum SignalProcessor {
    /// A hardware ID may be reused between touches. Split physical contacts
    /// before cleaning either edge, regardless of the number of fingers.
    public static func extractTracks(from frames: [TrackpadFrame]) -> [ExtractedTrack] {
        var byFinger: [Int: [(sample: TouchSample, frame: Int)]] = [:]
        var order: [Int] = []

        for (index, frame) in frames.enumerated() {
            for touch in frame.touches {
                if byFinger[touch.id] == nil {
                    order.append(touch.id)
                    byFinger[touch.id] = []
                }
                byFinger[touch.id]?.append((touch, index))
            }
        }

        let rate = sampleRateHz(from: frames.map(\.tMs))
        let period = rate > 0 ? 1000 / rate : 8
        let maxGap = max(48, 5 * period)
        var tracks: [ExtractedTrack] = []
        for id in order {
            var run: [TouchSample] = []
            func finish() {
                if run.count >= 2 {
                    tracks.append(ExtractedTrack(fingerId: id, samples: rejectContactSpikes(run)))
                }
                run.removeAll(keepingCapacity: true)
            }
            let entries = (byFinger[id] ?? []).sorted { $0.sample.tMs < $1.sample.tMs }
            func speed(_ a: TouchSample, _ b: TouchSample) -> Double {
                hypot(b.x - a.x, b.y - a.y) / max(0.05, b.tMs - a.tMs)
            }
            // A dropped frame in a swipe or pinch has motion on both
            // sides. Look beyond single noisy samples when one side may
            // instead be a separate resting contact.
            func moves(from index: Int, step: Int) -> Bool {
                let origin = entries[index].sample
                var i = index
                while entries.indices.contains(i + step) {
                    let next = entries[i + step].sample
                    let earlier = entries[min(i, i + step)]
                    let later = entries[max(i, i + step)]
                    // The adjacent step may have a dropped frame of its own.
                    // Never borrow support from across a lift or a missing contact.
                    if later.frame != earlier.frame + 1 ||
                        (earlier.sample.state == 6 && later.sample.state != 6) ||
                        later.sample.tMs - earlier.sample.tMs > 2.5 * period { break }
                    if hypot(next.x - origin.x, next.y - origin.y) >= 0.004 { return true }
                    if abs(next.tMs - origin.tMs) >= 48 { break }
                    i += step
                }
                return false
            }
            for (i, entry) in entries.enumerated() {
                let (point, frame) = entry
                if let previous = run.last {
                    let gap = point.tMs - previous.tMs
                    // A break event is optional. Some recorders also omit the
                    // empty frames between touches. Keep a brief dropout in
                    // a continuous pinch or a fast swipe with matching motion.
                    let lastFrame = entries[i - 1].frame
                    let absent = frame > lastFrame + 1
                    let lifted = previous.state == 6 && point.state != 6
                    let returned = absent || gap > 1.5 * period || (previous.state == 5 && point.state == 4)
                    let jump = hypot(point.x - previous.x, point.y - previous.y)
                    // One sensor report may be absent for this finger alone
                    // while the other contacts continue to report normally.
                    let missedSample = frame <= lastFrame + 2 && gap <= 2.5 * period
                    var separate = returned && jump > 0.008 &&
                        (!moves(from: i - 1, step: -1) || !moves(from: i, step: 1))
                    // A swipe can accelerate from near rest during a missed
                    // frame. The small incoming step must point into the gap.
                    if separate && !lifted && missedSample &&
                        jump < 0.04 && run.count >= 2 && i + 1 < entries.count {
                        let a = run[run.count - 2], b = entries[i + 1].sample
                        let dx = point.x - previous.x, dy = point.y - previous.y
                        let before = ((previous.x - a.x) * dx + (previous.y - a.y) * dy) / jump
                        let after = ((b.x - point.x) * dx + (b.y - point.y) * dy) / jump
                        if min(before, after) > 0.0006 && max(before, after) >= 0.5 * jump {
                            separate = false
                        }
                    }
                    if returned && jump > 0.14 && !separate {
                        // A single missed sample near the peak of a fast swipe
                        // can span much of the pad. Check both tangents.
                        func support(_ a: TouchSample, _ b: TouchSample) -> Double {
                            let dx = b.x - a.x, dy = b.y - a.y
                            let dot = dx * (point.x - previous.x) + dy * (point.y - previous.y)
                            guard dot >= 0.85 * hypot(dx, dy) * jump else { return 0 }
                            return speed(a, b) * gap / jump
                        }
                        if run.count >= 2, i + 1 < entries.count {
                            let before = support(run[run.count - 2], previous)
                            let after = support(point, entries[i + 1].sample)
                            // At the speed peak a single lost sample can leave
                            // just one fast neighbor. Require both directions
                            // to agree, and test their combined speed.
                            if missedSample {
                                separate = min(before, after) < 0.20 || (before + after) / 2 < 0.32
                            } else {
                                separate = min(before, after) < 0.45
                            }
                        } else {
                            separate = true
                        }
                    }
                    // A fast swipe has comparable steps on either side of a
                    // missed frame. An isolated jump between two resting
                    // positions has no velocity support, even at full cadence.
                    // Leave the original landing/lift windows to spike rejection.
                    let interior = point.tMs - run[0].tMs > 48 && entries[entries.count - 1].sample.tMs - point.tMs >= 40
                    if returned || interior, gap >= 0.05, jump > 0.01,
                       run.count >= 2, i + 1 < entries.count {
                        let incoming = speed(run[run.count - 2], previous)
                        let outgoing = speed(point, entries[i + 1].sample)
                        let localSpeed = max(incoming, outgoing)
                        // During uninterrupted motion the contact patch can
                        // recenter as another finger lands. A small step at
                        // normal cadence is ambiguous unless both sides rest.
                        if returned || jump > 0.14 || localSpeed < 0.0001 {
                            separate = separate || jump > 4 * localSpeed * gap + 0.006
                        }
                    }
                    let allUp = absent && frames[(lastFrame + 1)..<frame].contains { $0.touches.isEmpty }
                    if gap > maxGap || lifted || allUp || separate {
                        finish()
                    } else if gap < 0.05 {
                        run[run.count - 1] = point
                        continue
                    }
                }
                run.append(point)
            }
            finish()
        }
        return tracks
    }

    /// Keep nearby strokes contiguous at a wall. A fast swipe may also
    /// travel farther during a brief loss of pressure. Require comparable
    /// speed and matching direction on both sides of a larger gap.
    static func canStitch(_ lhs: [TouchSample], _ rhs: [TouchSample]) -> Bool {
        guard let a = lhs.last, let b = rhs.first else { return false }
        let gap = b.tMs - a.tMs
        guard gap >= 0, gap <= 300 else { return false }
        let x = b.x - a.x, y = b.y - a.y
        let span = hypot(x, y)
        if span <= 0.14 { return true }
        guard a.id == b.id, gap > 0, gap <= 48, lhs.count >= 2, rhs.count >= 2 else { return false }
        func matches(_ p: TouchSample, _ q: TouchSample) -> Bool {
            let dx = q.x - p.x, dy = q.y - p.y, dt = q.tMs - p.tMs
            let length = hypot(dx, dy)
            guard dt > 0, length > 0, x * dx + y * dy >= 0.90 * span * length else { return false }
            return (0.45...2.2).contains(length * gap / (span * dt))
        }
        return matches(lhs[lhs.count - 2], a) && matches(b, rhs[1])
    }

    /// Drop landing and lift samples whose position jumps because the contact patch is forming or collapsing.
    ///
    /// Only the first 48 ms and last 40 ms are eligible. A step counts as a spike when it is much faster than
    /// every step on the solid-contact side of it, so a real fling that is still accelerating at lift-off stays.
    /// A shrunken contact patch lowers the bar, because that is when the reported centroid drifts.
    public static func rejectContactSpikes(_ samples: [TouchSample]) -> [TouchSample] {
        let n = samples.count
        guard n >= 8, let first = samples.first, let last = samples.last,
              last.tMs - first.tMs >= 120 else { return samples }

        // stepSpeed[i] is the speed of the step from sample i - 1 to sample i, in pad units per second
        var stepSpeed = [Double](repeating: 0, count: n)
        for i in 1..<n {
            let dt = max((samples[i].tMs - samples[i - 1].tMs) / 1000.0, 1e-4)
            stepSpeed[i] = hypot(samples[i].x - samples[i - 1].x, samples[i].y - samples[i - 1].y) / dt
        }
        let solidSize = samples.map(\.size).sorted()[n / 2]
        let referenceMs = 40.0

        func isSpike(speed: Double, reference: Double, contactSize: Double) -> Bool {
            let isCollapsing = contactSize < solidSize * 0.7
            return isCollapsing
                ? speed > reference * 1.8 + 0.04
                : speed > reference * 3.0 + 0.8
        }

        // Landing: walk back from solid contact and cut at the latest jump
        var start = 0
        var k = n - 1
        while k >= 1 {
            defer { k -= 1 }
            guard samples[k].tMs - first.tMs <= 48.0 else { continue }
            var reference = 0.0
            var j = k + 1
            while j < n, samples[j].tMs - samples[k].tMs <= referenceMs {
                reference = max(reference, stepSpeed[j])
                j += 1
            }
            if j > k + 1, isSpike(speed: stepSpeed[k], reference: reference, contactSize: samples[k - 1].size) {
                start = k
                break
            }
        }

        // Lift: walk forward from solid contact and cut at the earliest jump
        var end = n - 1
        k = start + 1
        while k < n {
            defer { k += 1 }
            guard last.tMs - samples[k].tMs < 40.0 else { continue }
            var reference = 0.0
            var j = k - 1
            while j > start, samples[k - 1].tMs - samples[j].tMs < referenceMs {
                reference = max(reference, stepSpeed[j])
                j -= 1
            }
            if j < k - 1, isSpike(speed: stepSpeed[k], reference: reference, contactSize: samples[k].size) {
                end = k - 1
                break
            }
        }

        guard end - start >= 3, start > 0 || end < n - 1 else { return samples }
        return Array(samples[start...end])
    }

    /// A slow, steady glide may travel less than the jitter radius in one
    /// tremor cycle. Fit velocity in capture time, then require that averaging
    /// over each cycle removes the residual. Real pauses leave a persistent
    /// deviation from the line, even if their instantaneous speed is tiny.
    static func steadyGlide(_ samples: [TouchSample]) -> (x: Double, y: Double, vx: Double, vy: Double)? {
        guard let first = samples.first, let last = samples.last, samples.count >= 12 else { return nil }
        let span = last.tMs - first.tMs
        guard span.isFinite else { return nil }
        let reach = hypot(last.x - first.x, last.y - first.y)
        guard span >= 500, reach >= 0.01, reach <= 0.00015 * span else { return nil }
        let count = Double(samples.count)
        var mt = 0.0, mx = 0.0, my = 0.0
        for p in samples {
            mt += (p.tMs - first.tMs) / count
            mx += p.x / count
            my += p.y / count
        }
        var tt = 0.0, tx = 0.0, ty = 0.0
        for p in samples {
            let dt = p.tMs - first.tMs - mt
            tt += dt * dt
            tx += dt * (p.x - mx)
            ty += dt * (p.y - my)
        }
        let vx = tx / tt, vy = ty / tt
        let x = mx - vx * mt, y = my - vy * mt
        let travel = span * hypot(vx, vy)
        guard travel >= 0.01 else { return nil }
        let bins = Int(min(Double(samples.count), span / 144).rounded())
        var bin = 0, n = 0.0, dx = 0.0, dy = 0.0
        var noise = 0.0, drift = 0.0
        for p in samples {
            let t = p.tMs - first.tMs
            let i = min(bins - 1, Int(t / span * Double(bins)))
            if i != bin {
                drift += (dx * dx + dy * dy) / n
                n = 0
                dx = 0
                dy = 0
                bin = i
            }
            let rx = p.x - x - vx * t, ry = p.y - y - vy * t
            dx += rx
            dy += ry
            noise += rx * rx + ry * ry
            n += 1
        }
        drift += (dx * dx + dy * dy) / n
        let rms = sqrt(noise / count)
        guard rms <= min(0.003, travel * 0.08),
              sqrt(drift / count) <= max(0.00015, rms * 0.4) else { return nil }
        return (x, y, vx, vy)
    }

    /// Apply zero-phase (forward + backward) One-Euro smoothing to eliminate hand tremor
    /// without introducing phase lag or distorting final rotation/scale endpoints.
    public static func smoothTrack(_ samples: [TouchSample]) -> [TouchSample] {
        guard samples.count >= 3 else { return samples }

        // Forward pass
        var fxFwd = OneEuroFilter(minCutoff: 4.5, beta: 0.35, dCutoff: 2.0)
        var fyFwd = OneEuroFilter(minCutoff: 4.5, beta: 0.35, dCutoff: 2.0)
        var fwdX = [Double](repeating: 0, count: samples.count)
        var fwdY = [Double](repeating: 0, count: samples.count)
        for i in 0..<samples.count {
            let tSec = samples[i].tMs / 1000.0
            fwdX[i] = fxFwd.filter(samples[i].x, tSec: tSec)
            fwdY[i] = fyFwd.filter(samples[i].y, tSec: tSec)
        }

        // Backward pass (cancels causal phase lag cleanly)
        var fxBwd = OneEuroFilter(minCutoff: 4.5, beta: 0.35, dCutoff: 2.0)
        var fyBwd = OneEuroFilter(minCutoff: 4.5, beta: 0.35, dCutoff: 2.0)
        var bwdX = [Double](repeating: 0, count: samples.count)
        var bwdY = [Double](repeating: 0, count: samples.count)
        let tEnd = samples.last!.tMs / 1000.0
        for i in stride(from: samples.count - 1, through: 0, by: -1) {
            let revT = max(0.0, tEnd - (samples[i].tMs / 1000.0))
            bwdX[i] = fxBwd.filter(samples[i].x, tSec: revT)
            bwdY[i] = fyBwd.filter(samples[i].y, tSec: revT)
        }

        var smoothed: [TouchSample] = []
        smoothed.reserveCapacity(samples.count)
        for i in 0..<samples.count {
            let s = samples[i]
            let sx = (i == 0 || i == samples.count - 1) ? s.x : 0.5 * (fwdX[i] + bwdX[i])
            let sy = (i == 0 || i == samples.count - 1) ? s.y : 0.5 * (fwdY[i] + bwdY[i])
            smoothed.append(TouchSample(
                id: s.id,
                tMs: s.tMs,
                x: sx,
                y: sy,
                vx: s.vx,
                vy: s.vy,
                size: s.size,
                state: s.state
            ))
        }

        // Recompute central-difference velocities in normalized units / second
        var withVel = smoothed
        for i in 0..<smoothed.count {
            let prev = smoothed[max(0, i - 1)]
            let next = smoothed[min(smoothed.count - 1, i + 1)]
            let dt = max((next.tMs - prev.tMs) / 1000.0, 1e-4)
            let vx = (next.x - prev.x) / dt
            let vy = (next.y - prev.y) / dt
            let cur = smoothed[i]
            withVel[i] = TouchSample(
                id: cur.id,
                tMs: cur.tMs,
                x: cur.x,
                y: cur.y,
                vx: vx,
                vy: vy,
                size: cur.size,
                state: cur.state
            )
        }
        return withVel
    }

    // A continuous ease can spend a third of its time inside the rest band.
    // Follow the local tangent outwards while speed falls. A stationary
    // sample, reversal or new movement breaks the run in either direction.
    static func continuousBoundary(_ samples: [TouchSample], from index: Int, step: Int) -> Int? {
        guard samples.indices.contains(index - step) else { return nil }
        let inner = samples[index - step]
        let axisX = samples[index].x - inner.x
        let axisY = samples[index].y - inner.y
        let length = hypot(axisX, axisY)
        var speed = length / max(1e-6, abs(samples[index].tMs - inner.tMs))
        var i = index
        while samples.indices.contains(i + step) {
            let a = samples[i], b = samples[i + step]
            let dx = b.x - a.x, dy = b.y - a.y
            let distance = hypot(dx, dy)
            let next = distance / max(1e-6, abs(b.tMs - a.tMs))
            guard distance > 1e-10, dx * axisX + dy * axisY > 0.98 * distance * length,
                  next <= speed * 1.05 else { break }
            speed = next
            i += step
        }
        // Oscillating noise can also briefly slow down. Only extend the
        // window if the run reaches lift, touchdown or a stationary span.
        if samples.indices.contains(i + step) {
            let a = samples[i], b = samples[i + step]
            if hypot(a.x - b.x, a.y - b.y) > 1e-10 { return nil }
        }
        return i
    }

    /// A steep ease-in-out spends both ends of its motion near the sensor
    /// noise floor. Recover those times from the reliable interior instead.
    /// With resting tangents, progress is smoothstep(u) and time is cubic
    /// in u. Four interior crossings determine that time polynomial.
    private static func easeInOutWindow(_ samples: [TouchSample]) -> (Double, Double)? {
        guard samples.count >= 12, let first = samples.first, let last = samples.last else { return nil }
        let dx = last.x - first.x, dy = last.y - first.y
        let length = hypot(dx, dy)
        guard length > 0.1 else { return nil }
        func progress(_ p: TouchSample) -> Double {
            ((p.x - first.x) * dx + (p.y - first.y) * dy) / (length * length)
        }
        let nodes = [0.10, 0.25, 0.75, 0.90]
        var times: [Double] = []
        var i = 1
        for u in nodes {
            let level = u * u * (3 - 2 * u)
            while i < samples.count && progress(samples[i]) < level { i += 1 }
            guard i < samples.count else { return nil }
            let a = samples[i - 1], b = samples[i]
            let fraction = (level - progress(a)) / (progress(b) - progress(a))
            times.append(a.tMs + fraction * (b.tMs - a.tMs))
        }
        func time(_ u: Double) -> Double {
            var result = 0.0
            for j in nodes.indices {
                var term = times[j]
                for k in nodes.indices where j != k {
                    term *= (u - nodes[k]) / (nodes[j] - nodes[k])
                }
                result += term
            }
            return result
        }
        let start = time(0), end = time(1), span = end - start
        guard span >= 120, times[2] - times[1] < 0.35 * span,
              start >= first.tMs - 0.02 * span, end <= last.tMs + 0.02 * span else { return nil }
        // Solve the two interior Bézier time controls from the polynomial
        // at one and two thirds. Require agreement across the whole capture,
        // including the supposed rests, before moving either boundary.
        let a = 27 * (time(1.0 / 3) - start) / span - 1
        let b = 27 * (time(2.0 / 3) - start) / span - 8
        let x1 = (2 * a - b) / 18, x2 = (2 * b - a) / 18
        guard (0.45...0.95).contains(x1), (0.05...0.55).contains(x2), x1 > x2 else { return nil }
        for p in samples {
            let t = max(0, min(1, (p.tMs - start) / span))
            let v = CurveMath.evalCubicBezier(x: t, x1: x1, y1: 0, x2: x2, y2: 1)
            guard hypot(p.x - first.x - v * dx, p.y - first.y - v * dy) <= 0.012 * length else { return nil }
        }
        return (start, end)
    }

    // Over a short symmetric window a steady velocity contributes zero
    // and a constant acceleration contributes a fixed offset. Look for
    // periodic curvature above that offset before subtracting tremor
    // from the stop estimate. Playback keeps the original contact.
    private static func removeTremor(_ points: inout [(time: Double, x: Double, y: Double)]) {
        guard let last = points.last, last.time >= 200 else { return }
        let step = last.time / Double(points.count - 1)
        let lag = max(1, Int((32 / step).rounded()))
        guard points.count >= 2 * lag + 7 else { return }
        var bends: [(t: Double, x: Double, y: Double)] = []
        for i in lag..<(points.count - lag) {
            let a = points[i - lag], p = points[i], b = points[i + lag]
            guard abs((b.time - a.time) / 2 - Double(lag) * step) <= 0.1 * step else { continue }
            let u = (p.time - a.time) / (b.time - a.time)
            let dx = p.x - a.x - u * (b.x - a.x)
            let dy = p.y - a.y - u * (b.y - a.y)
            bends.append((p.time, dx, dy))
        }
        guard bends.count >= 7 else { return }
        let n = Double(bends.count)
        let mx = bends.reduce(0) { $0 + $1.x } / n
        let my = bends.reduce(0) { $0 + $1.y } / n
        let energy = bends.reduce(0.0) { $0 + pow($1.x - mx, 2) + pow($1.y - my, 2) }
        guard energy > n * 0.00035 * 0.00035 else { return }

        var best = 0.72 * energy
        var wave: (omega: Double, x: SIMD2<Double>, y: SIMD2<Double>)?
        for hz in stride(from: 6.0, through: 10, by: 0.25) {
            let omega = hz * 2 * Double.pi / 1000
            var c = 0.0, s = 0.0, cc = 0.0, cs = 0.0, ss = 0.0
            var cx = 0.0, cy = 0.0, sx = 0.0, sy = 0.0
            for p in bends {
                let a = cos(p.t * omega), b = sin(p.t * omega)
                c += a
                s += b
                cc += a * a
                cs += a * b
                ss += b * b
                cx += a * (p.x - mx)
                cy += a * (p.y - my)
                sx += b * (p.x - mx)
                sy += b * (p.y - my)
            }
            cc -= c * c / n
            ss -= s * s / n
            cs -= c * s / n
            let det = cc * ss - cs * cs
            guard det > 1e-10 else { continue }
            let x = SIMD2((ss * cx - cs * sx) / det, (cc * sx - cs * cx) / det)
            let y = SIMD2((ss * cy - cs * sy) / det, (cc * sy - cs * cy) / det)
            // Undo the amplitude response of the symmetric difference.
            let gain = 1 - cos(omega * Double(lag) * step)
            guard gain > 0.1 else { continue }
            let explained = x.x * cx + x.y * sx + y.x * cy + y.y * sy
            if explained > best {
                best = explained
                wave = (omega, x / gain, y / gain)
            }
        }
        guard let wave, hypot(hypot(wave.x.x, wave.x.y), hypot(wave.y.x, wave.y.y)) < 0.004 else { return }
        for i in points.indices {
            let t = points[i].time * wave.omega
            let c = cos(t), s = sin(t)
            points[i].x -= c * wave.x.x + s * wave.x.y
            points[i].y -= c * wave.y.x + s * wave.y.y
        }
    }

    // Individual steps at the end of a strong ease can be smaller
    // than resting jitter. Estimate when the approach reaches zero
    // speed using the last few percent of travel on both axes.
    static func taperedBoundary(
        _ samples: [TouchSample], from index: Int, step: Int, extent: Double, individualContact: Bool = false
    ) -> Int {
        // A finger in a pinch can travel only a few percent of the pad.
        // Include more of its approach to distinguish a taper from jitter.
        let smallMotion = individualContact || extent < 0.10
        let edge = step > 0 ? samples.count - 1 : 0
        let sign = Double(step)
        let t = samples[index].tMs
        guard abs(t - samples[edge].tMs) >= 64, extent >= 0.035 else { return index }
        // Do not extrapolate a run already within a few sensor-noise
        // widths of its endpoint. Tiny settling drift can look like easing.
        let edgeDistance = hypot(samples[index].x - samples[edge].x, samples[index].y - samples[edge].y)
        guard edgeDistance >= (smallMotion ? 0.0004 : 0.003) else { return index }
        let radius = smallMotion ? min(0.028, max(0.012, extent * 0.12)) : min(0.035, extent * 0.08)
        var inner = index
        while samples.indices.contains(inner - step) {
            let p = samples[inner]
            if abs(p.tMs - t) > 400 { return index }
            if abs(p.tMs - t) >= 32, hypot(p.x - samples[edge].x, p.y - samples[edge].y) >= radius { break }
            inner -= step
        }
        let start = samples[inner].tMs
        guard abs(start - t) >= 32 else { return index }
        var points: [(time: Double, x: Double, y: Double)] = []
        for i in stride(from: inner, through: edge, by: step) {
            let p = samples[i]
            if abs(p.tMs - t) > 600 { break }
            points.append((sign * (p.tMs - start), p.x, p.y))
        }
        guard points.count >= 8 else { return index }
        removeTremor(&points)
        let n = Double(points.count)
        let x = points.reduce(0) { $0 + $1.x } / n
        let y = points.reduce(0) { $0 + $1.y } / n
        let spread = points.reduce(0.0) { $0 + pow($1.x - x, 2) + pow($1.y - y, 2) }
        // Compare a straight glide and several rates of deceleration. Each candidate
        // is flat past its endpoint. Fit the direction and resting point
        // by least squares, accepting only a noise-sized residual.
        // Explain enough displacement to distinguish a real approach from
        // fitting random fluctuations on an otherwise stationary contact.
        var bestError = min(n * 0.00075 * 0.00075, spread * 0.60)
        var best = index
        for candidate in stride(from: index, through: edge, by: step) {
            if abs(samples[candidate].tMs - t) > 600 { break }
            let duration = abs(samples[candidate].tMs - start)
            for power in (smallMotion ? 1 : 2)...4 {
                var sum = 0.0, squares = 0.0, sx = 0.0, sy = 0.0
                for point in points {
                    if point.time >= duration { break }
                    let u = 1 - point.time / duration
                    let q = u * u
                    let v: Double
                    switch power {
                    case 1: v = u
                    case 2: v = q
                    case 3: v = q * u
                    default: v = q * q
                    }
                    sum += v
                    squares += v * v
                    sx += v * (point.x - x)
                    sy += v * (point.y - y)
                }
                let variance = squares - sum * sum / n
                guard variance > 1e-18 else { continue }
                let error = spread - (sx * sx + sy * sy) / variance
                if error < bestError {
                    bestError = error
                    best = candidate
                }
            }
        }
        return best
    }

    /// Trim the resting lead-in and the idle tail so holding a hotkey around a swipe does not inflate its duration.
    ///
    /// Every threshold is a distance, a speed or a time, never a sample count, so the same gesture trims the same
    /// way at 60 Hz and 240 Hz. Only the ends are trimmed. Pauses inside the motion and settling oscillations stay.
    public static func trimActiveMotion(_ samples: [TouchSample]) -> (trimmed: [TouchSample], leadMs: Double, tailMs: Double) {
        guard samples.count >= 6, let first = samples.first, let last = samples.last else {
            return (samples, 0, 0)
        }

        if steadyGlide(samples) != nil { return (samples, 0, 0) }
        let xs = samples.map(\.x)
        let ys = samples.map(\.y)
        let extent = hypot((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
        let speeds = windowedSpeeds(samples, halfWindowMs: 16.0)
        let peakSpeed = speeds.max() ?? 0
        if extent < 0.01 {
            return (samples, 0, 0)
        }

        // A sample is active when it is clearly away from the resting position, or slightly away and still moving.
        // The second case keeps the low-amplitude end of a spring settle.
        let slowDrag = peakSpeed < 0.20 && last.tMs - first.tMs > 500
        let nearRest = max(slowDrag ? 0.0045 : 0.003, extent * 0.008)
        let awayFromRest = max(0.006, extent * 0.02)
        // A fast launch can decelerate into a long, deliberate glide.
        // Moving 0.4% of the pad over the 32 ms speed window is still visible.
        let movingSpeed = min(0.004 / 0.032, max(0.03, peakSpeed * 0.04))
        func isActive(_ i: Int, restingAt rest: TouchSample) -> Bool {
            let dist = hypot(samples[i].x - rest.x, samples[i].y - rest.y)
            return dist > awayFromRest || (dist > nearRest && speeds[i] > movingSpeed)
        }

        guard let firstActive = samples.indices.first(where: { isActive($0, restingAt: first) }),
              let lastActive = samples.indices.last(where: { isActive($0, restingAt: last) }),
              lastActive > firstActive else {
            return (samples, 0, 0)
        }

        // Motion starts and stops between two samples, so measure from the midpoint and round to the nearest sample.
        // Keep a short rest on each side so the launch and landing tangents stay smooth.
        func midpoint(_ i: Int, _ j: Int) -> Double {
            0.5 * (samples[i].tMs + samples[max(0, min(samples.count - 1, j))].tMs)
        }
        func nearestIndex(_ tMs: Double) -> Int {
            samples.indices.min { abs(samples[$0].tMs - tMs) < abs(samples[$1].tMs - tMs) } ?? 0
        }
        // Walk back over a sustained departure from rest. A gentle accelerating
        // stroke can move just a few thousandths of the pad in its first 40 ms.
        var launch = firstActive
        let departure = min(0.0025, nearRest * 0.6)
        while launch > 0, samples[firstActive].tMs - samples[launch - 1].tMs <= 48 {
            let point = samples[launch - 1]
            if hypot(point.x - first.x, point.y - first.y) < departure { break }
            launch -= 1
        }
        func continuousBoundary(from index: Int, step: Int) -> Int {
            SignalProcessor.continuousBoundary(samples, from: index, step: step)
                ?? taperedBoundary(samples, from: index, step: step, extent: extent)
        }
        var startIdx = min(continuousBoundary(from: launch, step: -1),
                           nearestIndex(midpoint(firstActive, firstActive - 1) - 12.0))
        var endIdx = max(continuousBoundary(from: lastActive, step: 1),
                         nearestIndex(midpoint(lastActive, lastActive + 1) + 20.0))
        // In a slow drag tremor can dominate the velocity of a single
        // step. Estimate the start and end from the longer, coherent glide.
        if slowDrag {
            startIdx = nearestIndex(glideBoundary(samples, near: samples[startIdx].tMs, direction: -1, allowEase: true))
            endIdx = nearestIndex(glideBoundary(samples, near: samples[endIdx].tMs, direction: 1, allowEase: true))
        }
        // An exact rest also gives a better boundary for an instantaneous
        // launch or lift than the generic allowance around the speed window.
        while startIdx < firstActive && samples[startIdx].x == samples[startIdx + 1].x
            && samples[startIdx].y == samples[startIdx + 1].y { startIdx += 1 }
        while endIdx > lastActive && samples[endIdx].x == samples[endIdx - 1].x
            && samples[endIdx].y == samples[endIdx - 1].y { endIdx -= 1 }
        if (startIdx > 0 || endIdx < samples.count - 1), let (start, end) = easeInOutWindow(samples) {
            startIdx = nearestIndex(start)
            endIdx = nearestIndex(end)
        }
        // Trim fingertip skin-shear recoil at the end of a brisk swipe: when a finger stops on glass,
        // the pad often relaxes 1% to 3.8% backward over 60+ ms (well below a real >=4.5% spring overshoot).
        if !slowDrag, extent >= 0.15, peakSpeed >= 1.5, endIdx - startIdx >= 8 {
            let s0 = samples[startIdx]
            let sEnd = samples[endIdx]
            let netX = sEnd.x - s0.x
            let netY = sEnd.y - s0.y
            let netLen = hypot(netX, netY)
            if netLen >= extent * 0.70,
               let peakIdx = (startIdx...endIdx).max(by: { speeds[$0] < speeds[$1] }) {
                let ux = netX / netLen
                let uy = netY / netLen
                let endProj = (sEnd.x - s0.x) * ux + (sEnd.y - s0.y) * uy
                let maxStrokeProj = (startIdx...endIdx).reduce(endProj) { best, idx in
                    max(best, (samples[idx].x - s0.x) * ux + (samples[idx].y - s0.y) * uy)
                }
                let maxRecoilRadius = max(0.006, extent * 0.038)
                let minRecoilOvershoot = extent * 0.008
                let tailSpeedCap = max(0.30, peakSpeed * 0.12)
                let stopSpeedCap = max(0.25, peakSpeed * 0.08)

                // Never trim a real spring's quiet final oscillation ring (>=4.2% overshoot anywhere in the stroke)
                let isMicroRecoilOnly = (maxStrokeProj - endProj) < netLen * 0.042

                // Walk backward from endIdx while samples remain inside the slow micro-recoil zone
                var zoneStart = endIdx
                while isMicroRecoilOnly, zoneStart > peakIdx {
                    let prev = samples[zoneStart - 1]
                    let distEnd = hypot(prev.x - sEnd.x, prev.y - sEnd.y)
                    if distEnd > maxRecoilRadius || speeds[zoneStart - 1] > tailSpeedCap {
                        break
                    }
                    zoneStart -= 1
                }
                if zoneStart > peakIdx,
                   sEnd.tMs - samples[zoneStart].tMs >= 60.0 {
                    // Find the stopping apex (furthest forward point past sEnd inside the recoil zone)
                    var apexIdx = zoneStart
                    var apexProj = (samples[zoneStart].x - s0.x) * ux + (samples[zoneStart].y - s0.y) * uy
                    for i in zoneStart...endIdx {
                        let proj = (samples[i].x - s0.x) * ux + (samples[i].y - s0.y) * uy
                        if proj > apexProj {
                            apexProj = proj
                            apexIdx = i
                        }
                    }
                    if apexProj - endProj >= minRecoilOvershoot,
                       sEnd.tMs - samples[apexIdx].tMs >= 60.0,
                       speeds[apexIdx] <= stopSpeedCap {
                        endIdx = apexIdx
                    }
                }
            }
        }
        guard endIdx - startIdx >= 3 else {
            return (samples, 0, 0)
        }

        let slice = Array(samples[startIdx...endIdx])
        let leadMs = max(0, samples[startIdx].tMs - first.tMs)
        let tailMs = max(0, last.tMs - samples[endIdx].tMs)
        return (slice, leadMs, tailMs)
    }

    /// Refine an approximate boundary between a slow glide and resting
    /// contact. Fit a linear glide or a gently decelerating approach that
    /// becomes flat at the candidate time. Measuring both axes over several
    /// tremor cycles avoids chasing the last wobble.
    static func glideBoundary(
        _ samples: [TouchSample], near time: Double, direction: Double, allowEase: Bool = false
    ) -> Double {
        let local = samples.filter { abs($0.tMs - time) <= 440 }
        guard local.count >= 8 else { return time }
        let n = Double(local.count)
        let meanX = local.reduce(0) { $0 + $1.x } / n
        let meanY = local.reduce(0) { $0 + $1.y } / n
        // Scan from motion toward rest. Prefix sums let us evaluate
        // each possible stop in constant time, even on high-rate captures.
        var best = time, bestScore = 0.0
        var count = 0.0, sum = 0.0, squares = 0.0
        var sx = 0.0, sy = 0.0, tx = 0.0, ty = 0.0
        var cubes = 0.0, fourths = 0.0, qx = 0.0, qy = 0.0
        for index in local.indices {
            let p = local[direction > 0 ? index : local.count - 1 - index]
            let t = direction * (p.tMs - time)
            if t > 224 && !allowEase { break }
            count += 1
            sum += t
            squares += t * t
            sx += p.x - meanX
            sy += p.y - meanY
            tx += t * (p.x - meanX)
            ty += t * (p.y - meanY)
            let t2 = t * t
            cubes += t2 * t
            fourths += t2 * t2
            qx += t2 * (p.x - meanX)
            qy += t2 * (p.y - meanY)
            guard t >= -224, count >= 3 else { continue }
            // The moving part uses (sample time - stop time), the rest zero.
            let second = squares - 2 * t * sum + count * t2
            let variance = second - pow(sum - count * t, 2) / n
            guard variance > 0 else { continue }
            var score = (pow(tx - t * sx, 2) + pow(ty - t * sy, 2)) / variance
            if allowEase {
                // Also test a squared time ramp approaching zero speed.
                let fourth = fourths - 4 * t * cubes + t2 * (6 * squares - 4 * t * sum + count * t2)
                let qVariance = fourth - second * second / n
                let xx = qx - 2 * t * tx + t2 * sx
                let yy = qy - 2 * t * ty + t2 * sy
                if qVariance > 0 { score = max(score, (xx * xx + yy * yy) / qVariance) }
            }
            if score > bestScore {
                bestScore = score
                best = p.tMs
            }
        }
        return best
    }

    /// Speed over a fixed time window around each sample, in pad units per second.
    private static func windowedSpeeds(_ samples: [TouchSample], halfWindowMs: Double) -> [Double] {
        let n = samples.count
        guard n >= 2 else { return [Double](repeating: 0, count: n) }

        func position(atMs t: Double, from hint: Int) -> (x: Double, y: Double) {
            var i = min(max(hint, 0), n - 2)
            while i > 0 && samples[i].tMs > t { i -= 1 }
            while i < n - 2 && samples[i + 1].tMs < t { i += 1 }
            let a = samples[i]
            let b = samples[i + 1]
            let u = max(0, min(1, (t - a.tMs) / max(b.tMs - a.tMs, 1e-4)))
            return (a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u)
        }

        return samples.indices.map { i in
            let t0 = max(samples[0].tMs, samples[i].tMs - halfWindowMs)
            let t1 = min(samples[n - 1].tMs, samples[i].tMs + halfWindowMs)
            let p0 = position(atMs: t0, from: i)
            let p1 = position(atMs: t1, from: i)
            return hypot(p1.x - p0.x, p1.y - p0.y) / max((t1 - t0) / 1000.0, 1e-4)
        }
    }

    /// Compute measured sample rate in Hz from frame timestamps.
    public static func sampleRateHz(from timestampsMs: [Double]) -> Double {
        guard timestampsMs.count >= 2 else { return 0 }
        var deltas: [Double] = []
        deltas.reserveCapacity(timestampsMs.count - 1)
        for i in 1..<timestampsMs.count {
            let d = timestampsMs[i] - timestampsMs[i - 1]
            if d > 0.5 && d < 200 {
                deltas.append(d)
            }
        }
        guard !deltas.isEmpty else { return 0 }
        deltas.sort()
        let medianMs = deltas[deltas.count / 2]
        return 1000.0 / medianMs
    }

    /// Resample a 1D (tNorm, value) series onto N evenly spaced points in [0, 1].
    public static func resample1D(timesNorm: [Double], values: [Double], count: Int) -> [CurvePoint] {
        guard timesNorm.count >= 2, timesNorm.count == values.count, count >= 2 else {
            return (0..<max(count, 2)).map { i in
                let t = Double(i) / Double(max(count - 1, 1))
                return CurvePoint(t: t, value: t, velocity: 1.0)
            }
        }

        var ys = [Double](repeating: 0, count: count)
        var cursor = 0
        for i in 0..<count {
            let targetT = Double(i) / Double(count - 1)
            while cursor + 1 < timesNorm.count - 1 && timesNorm[cursor + 1] < targetT {
                cursor += 1
            }
            let t0 = timesNorm[cursor]
            let t1 = timesNorm[cursor + 1]
            let v0 = values[cursor]
            let v1 = values[cursor + 1]
            if abs(t1 - t0) < 1e-9 {
                ys[i] = v0
            } else {
                let frac = max(0, min(1, (targetT - t0) / (t1 - t0)))
                ys[i] = v0 + (v1 - v0) * frac
            }
        }

        let dt = 1.0 / Double(count - 1)
        var points: [CurvePoint] = []
        points.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) * dt
            let vel: Double
            if i == 0 {
                vel = (ys[1] - ys[0]) / dt
            } else if i == count - 1 {
                vel = (ys[count - 1] - ys[count - 2]) / dt
            } else {
                vel = (ys[i + 1] - ys[i - 1]) / (2.0 * dt)
            }
            points.append(CurvePoint(t: t, value: ys[i], velocity: vel))
        }
        return points
    }

    /// Unwrap an angle sequence in radians so rotations past +/- pi stay continuous.
    public static func unwrapAngles(_ radians: [Double]) -> [Double] {
        guard let first = radians.first else { return [] }
        var out: [Double] = [first]
        out.reserveCapacity(radians.count)
        var offset = 0.0
        for i in 1..<radians.count {
            var delta = radians[i] - radians[i - 1]
            while delta > Double.pi {
                offset -= 2.0 * Double.pi
                delta -= 2.0 * Double.pi
            }
            while delta < -Double.pi {
                offset += 2.0 * Double.pi
                delta += 2.0 * Double.pi
            }
            out.append(radians[i] + offset)
        }
        return out
    }
}

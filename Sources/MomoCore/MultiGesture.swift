import Foundation

enum MultiGesture {
    struct Fit {
        let kind: MotionKind
        let start: Double
        let end: Double
        let transform: TransformFit?
        let objects: MultiObjectFit
        let progress: [CurvePoint]
    }

    struct Contact: Sendable {
        // Preserve capture fractions for playback and edge tests. Use pad
        // heights for distances, directions and movement windows.
        let samples: [TouchSample]
        let geometry: [TouchSample]
        let onsetIndex: Int?
        let motionEnd: Double
        let excursion: Double

        var id: Int { samples[0].id }
        var start: Double { samples[0].tMs }
        var end: Double { samples[samples.count - 1].tMs }
        var onset: Double { samples[onsetIndex ?? 0].tMs }
        var span: Double { end - start }
        var motionSpan: Double { motionEnd - onset }
    }

    static func fit(_ tracks: [ExtractedTrack], timeScale: Double, padAspectRatio: Double = 1) -> Fit? {
        guard tracks.count >= 2 else { return nil }
        let byContact = contactsForFit(tracks, aspect: padAspectRatio)
        guard byContact.count >= 2 else { return nil }

        // Leave close sequential lift-and-land strokes to the original edge-stitching path.
        let isOneStroke = zip(byContact, byContact.dropFirst()).allSatisfy { a, b in
            SignalProcessor.canStitch(a.samples, b.samples)
        }
        guard !isOneStroke else { return nil }

        let trackStart = byContact.filter { $0.onsetIndex != nil }.map(\.onset).min() ?? byContact[0].start
        if byContact.count == 2, let pair = pairedFit(byContact[0], byContact[1], timeScale: timeScale, aspect: padAspectRatio) {
            let objects = objectFit(byContact, start: pair.start, pairWindow: pair.start...pair.end, timeScale: timeScale, aspect: padAspectRatio)
            return Fit(
                kind: pair.kind, start: pair.start, end: pair.end, transform: pair.transform, objects: objects,
                progress: progress(on: pair.transform.sampled.map(\.t), increments: zip(
                    pair.transform.sampled, pair.transform.sampled.dropFirst()
                ).map { a, b in
                    let shift = hypot((b.x - a.x) * padAspectRatio, b.y - a.y)
                    return hypot(shift, hypot(log(b.scale / a.scale), (b.rotationDeg - a.rotationDeg) * .pi / 180))
                })
            )
        }

        let movers = byContact.filter { $0.onsetIndex != nil }
        guard movers.count >= 2, let trackEnd = movers.map(\.motionEnd).max() else { return nil }
        let objects = objectFit(movers, start: trackStart, timeScale: timeScale, aspect: padAspectRatio)
        return Fit(
            kind: .multi, start: trackStart, end: trackEnd, transform: nil, objects: objects,
            progress: groupProgress(objects.tracks, duration: (trackEnd - trackStart) * timeScale, aspect: padAspectRatio)
        )
    }

    /// Select moving contacts and any stationary pivot anchor.
    static func contactsForFit(_ tracks: [ExtractedTrack], aspect: Double = 1) -> [Contact] {
        let contacts = tracks.map { contact($0.samples, aspect: aspect) }
            .filter { $0.samples.count >= 4 && $0.span >= 25 }
        guard let longest = contacts.map(\.span).max(), let largest = contacts.map(\.excursion).max() else { return [] }

        // Keep short purposeful strokes in a two-contact gesture. With extra contacts,
        // discard brief grazes whose displacement is small relative to the other fingers.
        let movingContacts = contacts.filter { $0.onsetIndex != nil }
        var selected = movingContacts.count > 2 ? movingContacts.filter {
            $0.span >= min(128, longest * 0.28) || $0.excursion >= largest * 0.22
        } : movingContacts
        if selected.count == 1, let moving = selected.first {
            let anchors = contacts.filter { contact in
                let overlap = min(contact.end, moving.motionEnd) - max(contact.start, moving.onset)
                return contact.onsetIndex == nil && overlap >= max(60, moving.motionSpan * 0.5)
            }
            if anchors.count == 1 { selected.append(contentsOf: anchors) }
        }

        return alignedStrokes(selected).sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.id < $1.id
        }
    }

    /// Corresponding interior points give a more precise relative clock than
    /// the first few pixels of a slow launch. Only pool estimates when the
    /// fingers trace the same progress profile with a constant time shift.
    /// Positions are always sampled from each finger's original timestamps.
    private static func matchingDelays(_ contacts: [Contact]) -> [Double]? {
        guard contacts.count >= 2, let reference = contacts.first,
              let a = reference.geometry.first, let b = reference.geometry.last else { return nil }
        var referenceTimes: [Double] = []
        var delays: [Double] = []
        for contact in contacts {
            guard contact.onsetIndex != nil, let first = contact.geometry.first,
                  let last = contact.geometry.last else { return nil }
            let dx = last.x - first.x, dy = last.y - first.y
            let length = hypot(dx, dy)
            guard length >= max(0.04, 0.95 * contact.excursion),
                  dx * (b.x - a.x) + dy * (b.y - a.y) > 0.85 * length * reference.excursion else { return nil }
            let distances = contact.geometry.map { (($0.x - first.x) * dx + ($0.y - first.y) * dy) / length }
            var peak = 0.0
            for d in distances {
                peak = max(peak, d)
                if peak - d > max(0.003, length * 0.025) { return nil }
            }
            var times: [Double] = []
            var index = 1
            for step in 1...7 {
                let level = Double(step) * length / 8
                while index < distances.count && distances[index] < level { index += 1 }
                guard index < distances.count else { return nil }
                let fraction = (level - distances[index - 1]) / (distances[index] - distances[index - 1])
                let t = contact.geometry[index - 1].tMs
                times.append(t + fraction * (contact.geometry[index].tMs - t))
            }
            if referenceTimes.isEmpty { referenceTimes = times }
            let offsets = zip(times, referenceTimes).map { $0 - $1 }
            let shifts = offsets.sorted()
            // A zoom along the pan axis moves one finger farther. If
            // its delay also grows across the stroke, the fingers have
            // different velocity profiles, not a constant stagger.
            if contacts.count == 2, abs(length - reference.excursion) > 0.1 * reference.excursion {
                let trend = (offsets[6] + offsets[5] - offsets[0] - offsets[1]) * 0.5
                guard abs(trend) <= max(9, 0.25 * abs(shifts[3])) else { return nil }
            }
            guard shifts[6] - shifts[0] <= max(12, min(36, 0.05 * contact.motionSpan)) else { return nil }
            delays.append(shifts[3])
        }
        return delays
    }

    /// Anticipation, overshoot and loops make the endpoint a poor proxy
    /// for reach. Estimate the lag on the outward leg, then check that the
    /// entire signed path, including all reversals, repeats on that clock.
    private static func matchingPathDelays(_ contacts: [Contact], verifyReturnShape: Bool = false) -> [Double]? {
        guard contacts.count >= 2, let first = contacts.first else { return nil }
        var reference: [Double] = [], delays: [Double] = []
        var heading: SIMD2<Double>?
        let returning = contacts.allSatisfy { c in
            distance(c.geometry[0], c.geometry[c.geometry.count - 1]) < 0.25 * c.excursion
        }
        for contact in contacts {
            let samples = contact.geometry
            guard contact.onsetIndex != nil, contact.excursion.isFinite, contact.excursion >= 0.04,
                  let origin = samples.first else { return nil }
            let reach = samples.map { distance(origin, $0) / contact.excursion }
            guard let peak = reach.indices.max(by: { reach[$0] < reach[$1] }) else { return nil }
            let direction = SIMD2(samples[peak].x - origin.x, samples[peak].y - origin.y) / contact.excursion
            if let heading, heading.x * direction.x + heading.y * direction.y < 0.85 { return nil }

            func crossings(start: Int, step: Int) -> [Double] {
                var result: [Double] = []
                var i = start
                for level in [0.25, 0.375, 0.5, 0.625, 0.75] {
                    while i != peak && reach[i] < level { i += step }
                    let j = i - step
                    let u = (level - reach[j]) / (reach[i] - reach[j])
                    result.append(samples[j].tMs + u * (samples[i].tMs - samples[j].tMs))
                }
                return result
            }
            var times = crossings(start: 0, step: 1)
            if returning { times += crossings(start: samples.count - 1, step: -1) }
            if reference.isEmpty { reference = times }
            let shifts = zip(times, reference).map { $0 - $1 }.sorted()
            guard let lastShift = shifts.last,
                  lastShift - shifts[0] <= max(12, min(36, 0.05 * contact.motionSpan)) else { return nil }
            let delay = (shifts[(shifts.count - 1) / 2] + shifts[shifts.count / 2]) / 2
            if !returning {
                // Monotone swipes use the stricter chord timing check above.
                // Requiring a real backtrack in both traces prevents a zoom
                // along the pan axis from matching at a small time offset.
                var maximum = 0.0, backtrack = 0.0
                for p in samples {
                    let q = (p.x - origin.x) * direction.x + (p.y - origin.y) * direction.y
                    maximum = max(maximum, q)
                    backtrack = max(backtrack, maximum - q)
                }
                guard backtrack > max(0.003, 0.012 * contact.excursion) else { return nil }
            }
            if let heading, !returning || verifyReturnShape,
               !repeatsPath(first, contact, firstAxis: heading, secondAxis: direction, delay: delay) {
                return nil
            }
            heading = heading ?? direction
            delays.append(delay)
        }
        return delays
    }

    private static func repeatsPath(
        _ a: Contact, _ b: Contact, firstAxis: SIMD2<Double>, secondAxis: SIMD2<Double>, delay: Double
    ) -> Bool {
        // Compare along and across each finger's own direction of travel.
        // A small difference in heading should not erase a shared reversal.
        func displacement(_ contact: Contact, axis: SIMD2<Double>, at time: Double) -> SIMD2<Double> {
            let p = position(in: contact.geometry, at: time)
            let x = p.x - contact.geometry[0].x, y = p.y - contact.geometry[0].y
            return SIMD2(x * axis.x + y * axis.y, y * axis.x - x * axis.y) / contact.excursion
        }
        // Use the union of the two windows. Comparing only the intersection
        // would hide a windup or settle performed by just one finger.
        let start = min(a.start, b.start - delay)
        let end = max(a.end, b.end - delay)
        var error = 0.0
        for i in 0...48 {
            let time = start + (end - start) * Double(i) / 48
            let delta = displacement(a, axis: firstAxis, at: time) - displacement(b, axis: secondAxis, at: time + delay)
            let squared = delta.x * delta.x + delta.y * delta.y
            guard squared <= 0.03 * 0.03 else { return false }
            error += squared
        }
        return error <= 49 * 0.012 * 0.012
    }

    /// A windup can cross the starting position twice. Likewise, a small
    /// overshoot can slow down before the return becomes visible. Walk in
    /// from either edge to retain both ends of a repeated reversal.
    private static func reversalBoundary(_ c: Contact, fromEnd: Bool) -> Double {
        let samples = c.geometry, step = fromEnd ? -1 : 1
        let start = fromEnd ? samples.count - 1 : 0
        let stop = fromEnd ? 0 : samples.count - 1
        let boundary = fromEnd ? c.motionEnd : c.onset
        let origin = samples[start]
        let dx = samples[stop].x - origin.x, dy = samples[stop].y - origin.y
        let length = hypot(dx, dy)
        guard length >= 0.5 * c.excursion else { return boundary }
        let threshold = max(0.004, 0.015 * length)
        for i in stride(from: start, to: stop, by: step) {
            let point = samples[i]
            let along = ((point.x - origin.x) * dx + (point.y - origin.y) * dy) / length
            if along > threshold { break }
            if along < -threshold {
                var j = i
                while j != start && distance(samples[j], origin) > 0.0015 { j -= step }
                return fromEnd ? max(boundary, samples[j].tMs) : min(boundary, samples[j].tMs)
            }
        }
        return boundary
    }

    private static func alignedStrokes(_ contacts: [Contact]) -> [Contact] {
        guard let delays = matchingDelays(contacts) ?? matchingPathDelays(contacts) else { return contacts }
        let onsets = contacts.map { reversalBoundary($0, fromEnd: false) }
        let launches = zip(onsets, delays).map { $0 - $1 }.sorted()
        let middle = (launches[(launches.count - 1) / 2] + launches[launches.count / 2]) / 2
        // Clamp the shared origin once. Clamping each launch independently
        // would compress the stagger when the first finger moves at landing.
        let earliest = zip(contacts, delays).map { $0.start - $1 }.max() ?? middle
        let origin = max(earliest, middle)
        var aligned: [Contact] = []
        for index in contacts.indices {
            let c = contacts[index]
            let time = origin + delays[index]
            let samples = c.geometry
            guard let i = samples.indices.min(by: { abs(samples[$0].tMs - time) < abs(samples[$1].tMs - time) }),
                  samples[i].tMs < c.motionEnd, abs(time - onsets[index]) <= 120,
                  distance(samples[0], samples[i]) <= max(0.003, 0.025 * c.excursion) else { return contacts }
            let end = reversalBoundary(c, fromEnd: true)
            aligned.append(Contact(samples: c.samples, geometry: samples, onsetIndex: i, motionEnd: end, excursion: c.excursion))
        }
        return aligned
    }

    private static func contact(_ input: [TouchSample], aspect: Double) -> Contact {
        var captured = input
        // Keep the lift timestamp when a low-pressure release reports a spurious position.
        if captured.count >= 3, let last = captured.last, last.state == 6 {
            let previous = captured[captured.count - 2]
            let step = distance(previous, captured[captured.count - 3])
            if last.size < previous.size * 0.35 && distance(last, previous) > max(0.008, 3 * step) {
                captured[captured.count - 1] = TouchSample(
                    id: last.id, tMs: last.tMs, x: previous.x, y: previous.y, size: last.size, state: last.state
                )
            }
        }
        let samples = CurveFitters.metricSamples(captured, width: aspect)
        let offsets = samples.map { distance($0, samples[0]) }
        let excursion = offsets.max() ?? 0
        var onset = movementOnset(offsets, excursion: excursion)
        if onset != nil, let window = strokeWindow(samples) {
            return Contact(samples: captured, geometry: samples, onsetIndex: window.onset, motionEnd: window.end, excursion: excursion)
        }
        if let index = onset, samples[index].tMs - samples[0].tMs >= 48 {
            // For a slow departure, the displacement threshold may be
            // reached long after motion started. Resolve that edge against
            // the observed approach rather than assuming a fixed speed.
            let time = samples[index].tMs
            let later = position(in: samples, at: time + 240)
            let travel = hypot(later.x - samples[index].x, later.y - samples[index].y)
            if travel >= 0.0015, travel < 0.024 {
                let launch = SignalProcessor.glideBoundary(samples, near: time, direction: -1)
                if launch < time { onset = samples.firstIndex { $0.tMs >= launch } }
            }
        }
        if let index = onset, index > 0 {
            onset = SignalProcessor.taperedBoundary(samples, from: index, step: -1, extent: excursion, individualContact: true)
        }
        // A fitted launch cannot precede an observed stationary interval.
        if var i = onset, distance(samples[0], samples[i]) < 1e-10 {
            while i + 1 < samples.count, distance(samples[i], samples[i + 1]) < 1e-10 { i += 1 }
            onset = i
        }
        let end = onset.map { movementEnd(samples, onset: $0, excursion: excursion) } ?? samples[0].tMs
        return Contact(samples: captured, geometry: samples, onsetIndex: onset, motionEnd: end, excursion: excursion)
    }

    /// Estimate the active window of a straight stroke from its interior.
    /// Tiny differences in the speed threshold crossing can otherwise move
    /// a slow launch by more than the delay between two staggered layers.
    private static func strokeWindow(_ samples: [TouchSample]) -> (onset: Int, end: Double)? {
        guard let first = samples.first, let last = samples.last, samples.count >= 10 else { return nil }
        // Average the measured resting positions when the finger is
        // already down before the stroke or remains down after it.
        func restingPoint(_ p: TouchSample, step: Int) -> (x: Double, y: Double) {
            let start = step > 0 ? 0 : samples.count - 1
            var x = 0.0, y = 0.0, n = 0.0
            var i = start
            while samples.indices.contains(i), abs(samples[i].tMs - p.tMs) <= 96 {
                if distance(p, samples[i]) > 0.0018 { break }
                x += samples[i].x
                y += samples[i].y
                n += 1
                i += step
            }
            return (x / n, y / n)
        }
        let origin = restingPoint(first, step: 1), target = restingPoint(last, step: -1)
        let dx = target.x - origin.x, dy = target.y - origin.y
        let length = hypot(dx, dy)
        guard length >= 0.05 else { return nil }
        func progress(_ p: TouchSample) -> Double {
            ((p.x - origin.x) * dx + (p.y - origin.y) * dy) / (length * length)
        }

        // A cubic with resting endpoints has progress smoothstep(u).
        // Its time is cubic in z = 2u - 1. Paired displacement crossings
        // separate the even and odd coefficients into two small regressions.
        var i = 1
        var sum = 0.0, z2 = 0.0, z4 = 0.0, z6 = 0.0
        var t0 = 0.0, t1 = 0.0, t2 = 0.0, t3 = 0.0
        for k in -10...10 {
            let z = Double(k) * 0.08, q = z * z
            let level = (2 + z * (3 - q)) / 4
            while i < samples.count, progress(samples[i]) < level { i += 1 }
            guard i < samples.count else { return nil }
            let a = samples[i - 1], b = samples[i]
            guard progress(a) < level else { return nil }
            let f = (level - progress(a)) / (progress(b) - progress(a))
            let t = a.tMs - first.tMs + f * (b.tMs - a.tMs)
            sum += 1
            z2 += q
            z4 += q * q
            z6 += q * q * q
            t0 += t
            t1 += z * t
            t2 += q * t
            t3 += z * q * t
        }
        let even = sum * z4 - z2 * z2, odd = z2 * z6 - z4 * z4
        let a = (t0 * z4 - t2 * z2) / even, c = (sum * t2 - z2 * t0) / even
        let b = (t1 * z6 - t3 * z4) / odd, d = (z2 * t3 - z4 * t1) / odd
        let center = first.tMs + a + c, half = b + d
        let start = center - half, end = center + half
        guard half >= 55, start >= first.tMs - 24, end <= last.tMs + 24 else { return nil }
        let x1 = (b - 2 * c + 3 * d) / (3 * half)
        let x2 = 1 - (b + 2 * c + 3 * d) / (3 * half)
        // A one-sided ease at full speed at one end needs the separate
        // taper estimator. Extrapolating both ends would cut its settle.
        let twoSided = (0.15...0.94).contains(x1) && (0.06...0.85).contains(x2)
        let linear = abs(x1) <= 0.08 && abs(1 - x2) <= 0.08
        // c is the offset from the middle of the fitted interval at
        // half travel. A strongly lopsided stroke is a one-sided ease.
        guard abs(c) < 0.25 * half, twoSided || linear else { return nil }
        // Require agreement throughout the recording, including the rests.
        // A curved path, hold or reversal keeps its local motion detector.
        let tolerance = max(0.0018, 0.028 * length)
        for p in samples {
            let u = (p.tMs - start) / (2 * half)
            let v = CurveMath.evalCubicBezier(x: u, x1: max(0, x1), y1: 0, x2: min(1, x2), y2: 1)
            if hypot(p.x - origin.x - dx * v, p.y - origin.y - dy * v) > tolerance { return nil }
        }
        func nearest(_ t: Double) -> Int {
            samples.indices.min { abs(samples[$0].tMs - t) < abs(samples[$1].tMs - t) } ?? 0
        }
        let onset = nearest(start), stop = nearest(end)
        guard onset < stop else { return nil }
        return (onset, samples[stop].tMs)
    }

    private static func movementOnset(_ offsets: [Double], excursion: Double) -> Int? {
        // Confirm a sustained departure, then walk back to the first visible movement.
        // Use positions because sensor velocities and a symmetric filter both smear the onset.
        let threshold = max(0.008, min(0.018, excursion * 0.06))
        guard let confirmed = offsets.indices.first(where: { i in
            i + 2 < offsets.count && offsets[i] >= threshold &&
                offsets[i + 1] >= threshold && offsets[i + 2] >= threshold
        }) else { return nil }
        let onsetThreshold = max(0.0015, threshold * 0.23)
        var index = confirmed
        while index > 0 && offsets[index - 1] > onsetThreshold {
            index -= 1
        }
        // At high event rates the first clear motion may occupy less than
        // the departure threshold. Include the beginning of that step.
        index = max(0, index - 1)
        while index > 0 && offsets[index] - offsets[index - 1] > 0.0015 { index -= 1 }
        return index
    }

    private static func movementEnd(_ samples: [TouchSample], onset: Int, excursion: Double) -> Double {
        let start = samples[onset].tMs
        let lift = samples[samples.count - 1].tMs
        let threshold = max(0.004, min(0.01, excursion * 0.015))
        let window = 32.0
        let confirmation = 8.0
        let evidence = samples.dropFirst(onset).compactMap { sample -> (time: Double, displacement: Double)? in
            let time = sample.tMs
            guard time >= start + window + confirmation else { return nil }
            let before = position(in: samples, at: time - window)
            let latest = hypot(sample.x - before.x, sample.y - before.y)
            let confirmedEnd = position(in: samples, at: time - confirmation)
            let confirmedStart = position(in: samples, at: time - window - confirmation)
            let earlier = hypot(confirmedEnd.x - confirmedStart.x, confirmedEnd.y - confirmedStart.y)
            return (time, min(latest, earlier))
        }
        guard !evidence.isEmpty else { return lift }
        let lastStrong = evidence.lastIndex { $0.displacement >= threshold }

        // Keep a quiet taper connected to the main stroke above the noise floor.
        let resting = evidence.filter { $0.time >= lift - 120 }.map(\.displacement).sorted()
        let quietThreshold = max(0.0013, min(0.004, resting[resting.count / 2] * 2.3))
        var end = lastStrong.map { evidence[$0].time } ?? start
        if let lastStrong {
            for sample in evidence.dropFirst(lastStrong + 1) {
                if sample.time - end > 48 { break }
                if sample.displacement >= quietThreshold { end = sample.time }
            }
        }

        // A slow pinch or a drag resumed after a pause may never cross the
        // short-window threshold. Search all remaining contact for sustained
        // directional travel, restarting the measurement after each pause.
        if let slowEnd = slowMovementEnd(samples, after: end, excursion: excursion) {
            return slowEnd
        }
        let release = samples[samples.count - 1]
        guard lastStrong != nil else {
            // Very short contacts can contain fewer than two speed windows.
            // Trim repeated resting samples without erasing the last move.
            let departure = samples.last { distance($0, release) > 0.001 }
            return min(lift, max(start + confirmation, (departure?.tMs ?? lift) + confirmation))
        }

        // A continuously decelerating pinch can have many sub-threshold
        // steps before its actual stop. Follow them while the tangent holds.
        if let index = samples.lastIndex(where: { $0.tMs <= end - window * 0.5 }),
           samples[index].tMs > start {
            let boundary = SignalProcessor.continuousBoundary(samples, from: index, step: 1)
                ?? SignalProcessor.taperedBoundary(samples, from: index, step: 1, extent: excursion, individualContact: true)
            if samples[boundary].tMs > end { return samples[boundary].tMs }
        }

        // A trailing window still registers motion after the finger stops.
        // Keep the actual lift when it contains motion, otherwise trim the window's lag.
        let beforeRelease = position(in: samples, at: lift - window * 0.5)
        if lift - end <= confirmation &&
            hypot(release.x - beforeRelease.x, release.y - beforeRelease.y) >= quietThreshold * 0.5 {
            return lift
        }
        return end - window * 0.5
    }

    private static func slowMovementEnd(
        _ samples: [TouchSample], after start: Double, excursion: Double
    ) -> Double? {
        guard let last = samples.last, last.tMs - start >= 96 else { return nil }
        let minimumTravel = min(excursion * 0.5, max(0.012, 0.04 * excursion))
        // Estimate travel on a fixed clock. Average over a typical hand
        // tremor cycle before testing direction so a brief reversal in the
        // raw positions cannot hide a slow drag or extend it through rest.
        func center(at time: Double) -> (x: Double, y: Double) {
            let radius = min(72, time - start, last.tMs - time)
            var x = 0.0, y = 0.0
            for i in -3...3 {
                let p = position(in: samples, at: time + Double(i) * radius / 3)
                x += p.x
                y += p.y
            }
            return (x / 7, y / 7)
        }
        var origin = position(in: samples, at: start)
        var previous = origin
        var arc = 0.0
        var lastMove: Double?
        let end = last.tMs - min(72, (last.tMs - start) / 3)
        var time = start
        while time < end {
            time = min(end, time + 96)
            let p = center(at: time)
            let step = hypot(p.x - previous.x, p.y - previous.y)
            let net = hypot(p.x - origin.x, p.y - origin.y)
            if net < 0.90 * (arc + step) {
                // Restart at the previous point so a reversal can begin a new run.
                origin = previous
                arc = 0
            }
            arc += step
            if hypot(p.x - origin.x, p.y - origin.y) >= minimumTravel {
                // Earlier travel alone cannot justify extending the track.
                let recent = center(at: max(start, time - 192))
                if hypot(p.x - recent.x, p.y - recent.y) >= 0.0012 { lastMove = time }
            }
            previous = p
        }
        guard let stop = lastMove else { return nil }
        return max(start, SignalProcessor.glideBoundary(samples, near: stop, direction: 1))
    }

    private static func pairedFit(_ a: Contact, _ b: Contact, timeScale: Double, aspect: Double)
        -> (kind: MotionKind, start: Double, end: Double, transform: TransformFit)? {
        let firstMotion = [a, b].filter { $0.onsetIndex != nil }.map(\.onset).min() ?? max(a.start, b.start)
        let landing = max(a.start, b.start)
        let lastLift = min(a.end, b.end)
        var start = max(landing, firstMotion)
        var end = min(lastLift, max(a.motionEnd, b.motionEnd))
        // During a quiet pan the separation vector can still turn or
        // change length, even below each fingertip's speed threshold.
        // Require sustained progress over two consecutive windows.
        func changingSeparation(at edge: Double, step: Double) -> Bool {
            func vector(_ time: Double) -> SIMD2<Double> {
                let p = position(in: a.geometry, at: time), q = position(in: b.geometry, at: time)
                return SIMD2(q.x - p.x, q.y - p.y)
            }
            let mid = vector(edge + step)
            let first = mid - vector(edge), next = vector(edge + 2 * step) - mid
            let u = hypot(first.x, first.y), v = hypot(next.x, next.y)
            return min(u, v) > 0.004 && first.x * next.x + first.y * next.y > 0.5 * u * v
        }
        if lastLift - landing >= 64 {
            if start > landing, start - landing <= 96, changingSeparation(at: landing, step: 32) { start = landing }
            if end < lastLift, lastLift - end <= 96, changingSeparation(at: lastLift, step: -32) { end = lastLift }
        }
        let shared = end - start
        let shorterMotion = [a, b].filter { $0.onsetIndex != nil }.map(\.motionSpan).min() ?? 0
        let physicalOverlap = lastLift - max(a.start, b.start)
        guard shared >= 45, physicalOverlap >= 45, shared >= shorterMotion * 0.55 else { return nil }
        guard let transform = CurveFitters.fitTransform2Finger(
            trackA: clipped(a.samples, from: start, through: end),
            trackB: clipped(b.samples, from: start, through: end), timeScale: timeScale, padAspectRatio: aspect
        ) else { return nil }
        let scaleRange = max(1 - transform.minScale, transform.maxScale - 1)
        let angleRange = transform.sampled.map { abs($0.rotationDeg) }.max() ?? 0
        let hasRotation = angleRange > 15
        let hasScale = scaleRange > (hasRotation ? 0.22 : 0.12)
        guard hasScale || hasRotation else { return nil }
        // During a pivot, midpoint and relative travel are equal. During
        // a pan with a rigid turn, the midpoint can travel much farther
        // than the fingertips turn. Neither implies independent layers.
        if a.onsetIndex != nil, b.onsetIndex != nil {
            let separation = transform.sampled.map { sample in
                let time = start + sample.t * shared
                let pa = position(in: a.geometry, at: time)
                let pb = position(in: b.geometry, at: time)
                return SIMD2(pb.x - pa.x, pb.y - pa.y)
            }
            let rigidTurn = hasRotation && scaleRange < 0.02 && tracesArc(separation)
            let stagger = parallelStagger(a, b)
            let straight = stagger && !bends(a) && !bends(b)
            // Translating a curved swipe in time can look like rotation
            // around the midpoint. Test both the timing of interior
            // crossings and the full, time-shifted fingertip paths.
            // When one launch is truncated by landing, the two contacts
            // may be synchronous throughout their shared observation.
            if stagger && !(start > firstMotion && synchronousTravel(a, b, start: start, end: end)) {
                if let delay = matchingDelays([a, b])?.last, abs(delay) >= 12,
                   abs(delay - (b.onset - a.onset)) <= max(24, shared * 0.06),
                   (straight && (!hasRotation || start > firstMotion)) || followsSameStroke(a, b, delay: delay) {
                    return nil
                }
                if let delay = matchingPathDelays([a, b], verifyReturnShape: true)?.last, abs(delay) >= 12 { return nil }
            }
            // The shared clock starts at the later landing. A fingertip
            // moving before then cannot by itself establish a stagger.
            let coordinated = coordinatedPan(transform, straightStagger: straight, aspect: aspect)
            let simultaneous = !rigidTurn && !coordinated &&
                simultaneousTransform(transform, a, b, straightStagger: straight, aspect: aspect)
            if !rigidTurn && !coordinated && !simultaneous {
                if stagger { return nil }
                let shift = transform.sampled.map { hypot($0.x * aspect, $0.y) }.max() ?? 0
                let relativeReach = separation.map { v in
                    let delta = v - separation[0]
                    return 0.5 * hypot(delta.x, delta.y)
                }.max() ?? 0
                if shift > 0.24 && shift > relativeReach { return nil }
                let separated = abs(a.onset - b.onset) > max(64, shared * 0.16) ||
                    abs(a.motionEnd - b.motionEnd) > max(80, shared * 0.22)
                if separated && max(soloTravel(a, start: start, end: lastLift), soloTravel(b, start: start, end: lastLift)) > 0.38 {
                    return nil
                }
            }
        }

        switch (hasScale, hasRotation) {
        case (true, true): return (.transform, start, end, transform)
        case (true, false): return (.scale, start, end, transform)
        case (false, true): return (.rotation, start, end, transform)
        case (false, false): return nil
        }
    }

    // Measure phase between the first and last clear travel. A few
    // milliseconds of extra settle at either end can otherwise move
    // the speed peak far enough to resemble a turn.
    private static func activeSpan(_ contact: Contact) -> (start: Double, duration: Double) {
        let origin = contact.geometry[0], finish = contact.geometry[contact.geometry.count - 1]
        let margin = max(0.003, contact.excursion * 0.06)
        // Interpolate each crossing. Rounding both to sample times can
        // shift a short stroke's speed peak by a frame at either end.
        func crossing(from i: Int, step: Int, reference: TouchSample) -> Double {
            let inner = contact.geometry[i], outer = contact.geometry[i - step]
            let d = distance(outer, reference)
            let fraction = (margin - d) / (distance(inner, reference) - d)
            return outer.tMs + fraction * (inner.tMs - outer.tMs)
        }
        guard let i = contact.geometry.firstIndex(where: { distance($0, origin) > margin }),
              let j = contact.geometry.lastIndex(where: { distance($0, finish) > margin }) else {
            return (contact.onset, contact.motionSpan)
        }
        let start = crossing(from: i, step: 1, reference: origin)
        let end = crossing(from: j, step: -1, reference: finish)
        return end > start ? (start, end - start) : (contact.onset, contact.motionSpan)
    }

    /// Align by the measured time offset, allowing a difference in reach.
    /// Preserve signed curvature so a coordinated turn, where the fingers
    /// bow in opposite directions, cannot match on speed alone.
    private static func followsSameStroke(_ a: Contact, _ b: Contact, delay: Double) -> Bool {
        // A synchronized twist can shift the middle crossings but leave
        // both launches and landings simultaneous. A real delay persists
        // near the ends, where the midpoint alone is less informative.
        let first = activeSpan(a), second = activeSpan(b)
        let launchLag = second.start - first.start
        let stopLag = launchLag + second.duration - first.duration
        let lagTolerance = max(4, 0.25 * abs(delay))
        guard max(abs(launchLag - delay), abs(stopLag - delay)) <= lagTolerance else { return false }
        let start = max(a.onset, b.onset - delay)
        let end = min(a.motionEnd, b.motionEnd - delay)
        guard end - start > 0.75 * max(a.motionSpan, b.motionSpan) else { return false }
        // Use each stroke's chord as its local x-axis. The crossing
        // test already requires headings within 32 degrees of each other.
        func localPath(_ c: Contact, offset: Double) -> [SIMD2<Double>] {
            let first = c.geometry[0], last = c.geometry[c.geometry.count - 1]
            let dx = last.x - first.x, dy = last.y - first.y
            let squaredLength = dx * dx + dy * dy
            return (0...16).map { i in
                let time = start + (end - start) * Double(i) / 16
                let p = position(in: c.geometry, at: time + offset)
                let x = p.x - first.x, y = p.y - first.y
                return SIMD2(x * dx + y * dy, y * dx - x * dy) / squaredLength
            }
        }
        let left = localPath(a, offset: 0), right = localPath(b, offset: delay)
        let error = zip(left, right).reduce(0.0) { sum, pair in
            let d = pair.0 - pair.1
            return sum + d.x * d.x + d.y * d.y
        }
        // The shape mismatch must be smaller than the travel explained
        // by the lag. A small offset alone is weak evidence of a stagger.
        let tolerance = min(0.055, abs(delay) / (end - start))
        return error <= Double(left.count) * tolerance * tolerance
    }

    private static func synchronousTravel(_ a: Contact, _ b: Contact, start: Double, end: Double) -> Bool {
        func travel(_ contact: Contact) -> [Double]? {
            let first = position(in: contact.geometry, at: start)
            let last = position(in: contact.geometry, at: end)
            let length = hypot(last.x - first.x, last.y - first.y)
            guard length >= 0.04 else { return nil }
            return (1..<16).map { i in
                let p = position(in: contact.geometry, at: start + Double(i) / 16 * (end - start))
                return hypot(p.x - first.x, p.y - first.y) / length
            }
        }
        guard let left = travel(a), let right = travel(b) else { return false }
        return zip(left, right).allSatisfy { abs($0 - $1) <= 0.015 }
    }

    /// Two staggered straight strokes can create a very smooth swing in
    /// apparent angle. A returning turn must bend a fingertip trajectory
    /// away from its chord. Measure RMS distance in pad units.
    private static func bends(_ contact: Contact) -> Bool {
        let points = contact.geometry
        let a = points[0], last = points[points.count - 1]
        // A returning stroke has no stable end-to-end chord.
        let b = distance(a, last) < contact.excursion * 0.5
            ? points.max(by: { distance(a, $0) < distance(a, $1) }) ?? last : last
        let dx = b.x - a.x, dy = b.y - a.y
        let squaredReach = dx * dx + dy * dy
        guard squaredReach > 0.0001 else { return false }
        let error = points.reduce(0.0) { sum, p in
            let cross = (p.y - a.y) * dx - (p.x - a.x) * dy
            return sum + cross * cross
        }
        return error > 0.002 * 0.002 * squaredReach * Double(points.count)
    }

    /// Measure turns and changes in spacing against progress along the pan,
    /// independent of the speed of the hand. A quadratic with fixed endpoints
    /// can describe both a steady change and a broad excursion that returns.
    /// Delayed copies of a stroke usually tilt the axis only near the launch
    /// and stop, or in a narrow pulse around the speed peak.
    private static func coordinatedPan(_ fit: TransformFit, straightStagger: Bool, aspect: Double) -> Bool {
        // A pan can return to its origin. Its farthest midpoint supplies
        // a direction and a reference pose shared by both legs. Projection
        // then runs from zero to one and back on the recorded clock.
        func distanceSquared(_ sample: TransformKeyframe) -> Double {
            let x = sample.x * aspect
            return x * x + sample.y * sample.y
        }
        guard let tip = fit.sampled.indices.max(by: {
            distanceSquared(fit.sampled[$0]) < distanceSquared(fit.sampled[$1])
        }) else { return false }
        let x = fit.sampled[tip].x * aspect, y = fit.sampled[tip].y
        let reachSquared = x * x + y * y
        guard reachSquared >= 0.05 * 0.05 else { return false }
        let phase = fit.sampled.map { (x * $0.x * aspect + y * $0.y) / reachSquared }
        let basis = phase.map { 4 * $0 * (1 - $0) }
        let energy = basis.reduce(0) { $0 + $1 * $1 }
        guard energy >= Double(phase.count) * 0.04 else { return false }

        func followsPan(_ values: [Double], tolerance: Double, allowReturn: Bool) -> Bool {
            let end = values[tip]
            let peak = values.lazy.map { abs($0) }.max() ?? 0
            let residuals = zip(values, phase).map { $0 - $1 * end }
            let coefficient = zip(residuals, basis).reduce(0) { $0 + $1.0 * $1.1 } / energy
            // For nearly straight traces the angle may lead or lag the pan,
            // but it must not turn back. The endpoint slopes of the quadratic
            // are end ± 4 * bend, so this bound keeps both slopes aligned.
            let bound = 0.25 * abs(end)
            let bend = allowReturn ? coefficient : min(bound, max(-bound, coefficient))
            let limit = max(tolerance, 0.085 * peak)
            return zip(residuals, basis).allSatisfy { abs($0 - bend * $1) <= limit }
        }
        // Compare physical spacing before the logarithmic screen-scale map.
        let spacing = fit.sampled.map { expm1(($0.scale - 1) / 0.95) }
        return followsPan(fit.sampled.map(\.rotationDeg), tolerance: 2, allowReturn: !straightStagger) &&
            followsPan(spacing, tolerance: 0.017, allowReturn: true)
    }

    /// Translation, rotation and zoom can use different eases. Compare the
    /// active intervals and channel shapes on their own clocks. A single
    /// expansion or contraction may reverse once. Repeated spacing changes
    /// on a long drag are more characteristic of independent strokes.
    private static func simultaneousTransform(
        _ fit: TransformFit, _ a: Contact, _ b: Contact, straightStagger: Bool, aspect: Double
    ) -> Bool {
        let overlap = min(a.motionEnd, b.motionEnd) - max(a.onset, b.onset)
        guard overlap >= 0.5 * max(a.motionSpan, b.motionSpan) else { return false }
        let angles = fit.sampled.map(\.rotationDeg)
        let scale = fit.sampled.map(\.scale)
        guard ScalarPhysics.turningPoints(scale, prominence: 0.025).count <= 1,
              ScalarPhysics.turningPoints(angles, prominence: 3).count <= 1 else { return false }
        // A turn or pinch can launch before the midpoint moves. Both
        // fingertips travel in opposite directions during that interval.
        // A delayed copy of a straight swipe has no such counter-motion.
        // Only use this evidence for a single sustained change in pose.
        if abs(fit.totalRotationDeg) > 15 || abs(fit.endScale - 1) > 0.12 {
            let start = max(a.onset, b.onset)
            let end = min(a.motionEnd, b.motionEnd)
            let span = min(64.0, end - start)
            func displacement(_ c: Contact, at time: Double) -> SIMD2<Double> {
                let p = position(in: c.geometry, at: time)
                let q = position(in: c.geometry, at: time + span)
                return SIMD2(q.x - p.x, q.y - p.y)
            }
            for i in 0...16 {
                let time = start + (end - start - span) * Double(i) / 16
                let p = displacement(a, at: time), q = displacement(b, at: time)
                let u = hypot(p.x, p.y), v = hypot(q.x, q.y)
                if min(u, v) > 0.004 && p.x * q.x + p.y * q.y < -0.5 * u * v { return true }
            }
        }
        // A straight stagger can induce a swing in the apparent angle.
        // A true axial pinch keeps the same heading throughout the zoom.
        if straightStagger && angles.contains(where: { abs($0) > 3 }) { return false }

        // Compare the fraction of each channel's travel performed on the
        // same clock. A turn is evidence on its own, even when the change
        // in spacing is too small to call the result a combined transform.
        let steps = zip(fit.sampled, fit.sampled.dropFirst()).map { first, second in
            (pan: hypot((second.x - first.x) * aspect, second.y - first.y),
             zoom: abs(second.scale - first.scale), turn: abs(second.rotationDeg - first.rotationDeg))
        }
        let pan = steps.reduce(0) { $0 + $1.pan }
        guard pan >= 0.05 else { return false }
        func overlapsPan(_ increments: [Double]) -> Bool {
            let total = increments.reduce(0, +)
            guard total > 0 else { return false }
            let shared = steps.indices.reduce(0.0) { $0 + min(steps[$1].pan / pan, increments[$1] / total) }
            return shared >= 0.25
        }
        return (angles.contains { abs($0) > 15 } && overlapsPan(steps.map(\.turn))) ||
            (scale.contains { abs($0 - 1) > 0.12 } && overlapsPan(steps.map(\.zoom)))
    }

    /// A delayed parallel swipe can tip the axis by 15 degrees with very
    /// little length change. Its separation vector traces a line. A rigid
    /// turn instead traces a circle about zero, even if it turns back.
    private static func tracesArc(_ vectors: [SIMD2<Double>]) -> Bool {
        guard vectors.count >= 3 else { return false }
        let n = Double(vectors.count)
        let center = vectors.reduce(.zero, +) / n
        let radii = vectors.map { hypot($0.x, $0.y) }
        let radius = radii.reduce(0, +) / n
        var xx = 0.0, xy = 0.0, yy = 0.0, circleError = 0.0
        for (v, r) in zip(vectors, radii) {
            let d = v - center
            xx += d.x * d.x
            xy += d.x * d.y
            yy += d.y * d.y
            circleError += (r - radius) * (r - radius)
        }
        // The smaller eigenvalue is the squared error perpendicular to
        // the best line, in the same pad units as the radial residual.
        let lineError = (xx + yy - hypot(xx - yy, 2 * xy)) / 2
        return circleError < lineError
    }

    /// When both fingers stay down, delaying one copy of a stroke creates
    /// temporary separation and rotation. Compare their displacements on
    /// each finger's active clock before interpreting that as a transform.
    private static func parallelStagger(_ a: Contact, _ b: Contact) -> Bool {
        guard a.onsetIndex != nil, b.onsetIndex != nil,
              min(a.motionSpan, b.motionSpan) > 0 else { return false }
        let a0 = a.geometry[0], b0 = b.geometry[0]
        let first = activeSpan(a), second = activeSpan(b)
        let launchDelay = abs(first.start - second.start)
        let stopDelay = abs(first.start + first.duration - second.start - second.duration)
        guard max(launchDelay, stopDelay) >= 16 ||
            max(abs(a.onset - b.onset), abs(a.motionEnd - b.motionEnd)) >= 24 else { return false }
        // Simultaneous contact need not mean simultaneous motion. Two
        // separate swipes can vary in length, speed and direction. Compare
        // their overall headings before demanding a close match in shape.
        let overlap = min(first.start + first.duration, second.start + second.duration)
            - max(first.start, second.start)
        let mostlySeparate = overlap < 0.5 * min(first.duration, second.duration)
        let comparable = min(a.excursion, b.excursion) / max(a.excursion, b.excursion)
        guard comparable >= (mostlySeparate ? 0.35 : 0.55) else { return false }
        let a1 = a.geometry[a.geometry.count - 1], b1 = b.geometry[b.geometry.count - 1]
        let reachA = distance(a0, a1), reachB = distance(b0, b1)
        if reachA >= 0.65 * a.excursion, reachB >= 0.65 * b.excursion {
            let alignment = (a1.x - a0.x) * (b1.x - b0.x) + (a1.y - a0.y) * (b1.y - b0.y)
            // Even perpendicular strokes can be separate layers if their
            // movement intervals are disjoint. Preserve opposing pinches.
            let minimumCosine = overlap <= 0 ? -0.35 : (mostlySeparate ? 0.5 : 0.70)
            if alignment >= minimumCosine * reachA * reachB { return true }
        }
        // Out-and-back gestures lack a reliable endpoint heading. Use the
        // full displacement histories to distinguish them from a pinch.
        var dot = 0.0, energyA = 0.0, energyB = 0.0
        for i in 1...16 {
            let u = Double(i) / 16
            let pa = position(in: a.geometry, at: first.start + u * first.duration)
            let pb = position(in: b.geometry, at: second.start + u * second.duration)
            let ax = pa.x - a0.x, ay = pa.y - a0.y
            let bx = pb.x - b0.x, by = pb.y - b0.y
            dot += ax * bx + ay * by
            energyA += ax * ax + ay * ay
            energyB += bx * bx + by * by
        }
        return dot > 0 && dot >= (mostlySeparate ? 0.75 : 0.90) * sqrt(energyA * energyB)
    }

    private static func soloTravel(_ contact: Contact, start: Double, end: Double) -> Double {
        var total = 0.0
        var alone = 0.0
        for (a, b) in zip(contact.geometry, contact.geometry.dropFirst()) {
            let midpoint = (a.tMs + b.tMs) / 2
            guard midpoint >= contact.onset, midpoint <= contact.motionEnd else { continue }
            let step = distance(a, b)
            total += step
            if midpoint < start || midpoint > end { alone += step }
        }
        return alone / max(1e-6, total)
    }

    private static func objectFit(
        _ contacts: [Contact], start: Double, pairWindow: ClosedRange<Double>? = nil, timeScale: Double, aspect: Double
    ) -> MultiObjectFit {
        let ordered = contacts.map { contact in
            let anchor = contact.onsetIndex == nil
            let onset = anchor ? pairWindow?.lowerBound ?? contact.start : contact.onset
            let end = anchor ? pairWindow?.upperBound ?? contact.end : contact.motionEnd
            return (contact: contact, onset: onset, end: end)
        }.sorted {
            if $0.onset != $1.onset { return $0.onset < $1.onset }
            if $0.contact.id != $1.contact.id { return $0.contact.id < $1.contact.id }
            return $0.contact.start < $1.contact.start
        }
        @Sendable
        func buildTrack(index: Int, window: (contact: Contact, onset: Double, end: Double)) -> FingerTrackSummary {
            let contact = window.contact
            let duration = window.end - window.onset
            let onset = (window.onset - start) * timeScale
            let count = min(240, max(64, Int(ceil(duration / (1000.0 / 60))) + 1))
            // On brief strokes a fixed 32 ms filter can cover much of a
            // windup or settle. Limit its radius to two playback samples.
            let radius = min(16, 2 * duration / Double(count - 1))
            let points = (0..<count).map { i in
                let time = window.onset + duration * Double(i) / Double(count - 1)
                return filteredPosition(in: contact.samples, at: time, start: window.onset, end: window.end, radius: radius)
            }
            let stepMs = duration * timeScale / Double(count - 1)
            let increments = zip(points, points.dropFirst()).map { hypot(($1.x - $0.x) * aspect, $1.y - $0.y) }
            let sampled = points.indices.map { i in
                let incoming = increments[max(0, i - 1)]
                let outgoing = increments[min(i, increments.count - 1)]
                return PathKeyframe2D(
                    t: Double(i) / Double(count - 1), tMs: Double(i) * stepMs,
                    x: points[i].x, y: points[i].y,
                    dx: points[i].x - points[0].x, dy: points[i].y - points[0].y,
                    speed: (incoming + outgoing) * 500 / max(1e-6, stepMs)
                )
            }
            let travel = progress(on: sampled.map(\.t), increments: increments)
            let indices = CurveFitters.rdpTimePosition2D(points: sampled, start: 0, end: count - 1, epsilon: 0.002)
            return FingerTrackSummary(
                trackIndex: index, fingerId: contact.id, onsetMs: onset, durationMs: duration * timeScale,
                deltaX: points[count - 1].x - points[0].x, deltaY: points[count - 1].y - points[0].y,
                bezier: CurveFitters.fitBezier(to: travel),
                keyframes: indices.map { sampled[$0] }, sampled: sampled
            )
        }

        let tracks: [FingerTrackSummary]
        if ordered.count > 1 {
            let slots = ParallelSlotStorage<FingerTrackSummary?>(repeating: nil, count: ordered.count)
            DispatchQueue.concurrentPerform(iterations: ordered.count) { index in
                slots[index] = buildTrack(index: index, window: ordered[index])
            }
            tracks = slots.toArray().compactMap { $0 }
        } else {
            tracks = ordered.enumerated().map { index, window in
                buildTrack(index: index, window: window)
            }
        }
        let delays = tracks.map(\.onsetMs)
        return MultiObjectFit(
            objectCount: tracks.count, staggerDelaysMs: delays,
            averageStaggerMs: (delays[delays.count - 1] - delays[0]) / Double(tracks.count - 1), tracks: tracks
        )
    }

    private static func progress(on times: [Double], increments: [Double]) -> [CurvePoint] {
        var travel = 0.0
        var values = [0.0]
        for increment in increments {
            travel += increment
            values.append(travel)
        }
        if travel > 1e-8 { values = values.map { $0 / travel } }
        return SignalProcessor.resample1D(timesNorm: times, values: values, count: 64)
    }

    private static func groupProgress(_ tracks: [FingerTrackSummary], duration: Double, aspect: Double) -> [CurvePoint] {
        // Sum track arc lengths on the shared clock. A reversal in position still advances
        // progress, and any gap between tracks stays a hold.
        var merged: [Double: Double] = [0: 0, duration: 0]
        for track in tracks {
            let points = track.sampled
            for (a, b) in zip(points, points.dropFirst()) {
                let speed = hypot((b.x - a.x) * aspect, b.y - a.y) / max(1e-6, b.tMs - a.tMs)
                merged[track.onsetMs + a.tMs, default: 0] += speed
                merged[track.onsetMs + b.tMs, default: 0] -= speed
            }
        }
        let clock = merged.keys.sorted()
        var speed = 0.0
        let increments = zip(clock, clock.dropFirst()).map { a, b in
            speed = max(0, speed + merged[a, default: 0])
            return speed * (b - a)
        }
        return progress(on: clock.map { $0 / max(1e-6, duration) }, increments: increments)
    }

    private static func clipped(_ samples: [TouchSample], from start: Double, through end: Double) -> [TouchSample] {
        let inside = samples.filter { $0.tMs > start && $0.tMs < end }
        let a = position(in: samples, at: start)
        let b = position(in: samples, at: end)
        let first = TouchSample(id: samples[0].id, tMs: start, x: a.x, y: a.y)
        let last = TouchSample(id: samples[0].id, tMs: end, x: b.x, y: b.y)
        return [first] + inside + [last]
    }

    static func filteredPosition(
        in samples: [TouchSample], at time: Double, start: Double, end: Double, radius: Double = 16
    ) -> (x: Double, y: Double) {
        let point = position(in: samples, at: time)
        // Symmetric smoothing keeps broad reversals and does not delay the motion.
        let window = min(radius, time - start, end - time)
        guard window > 0 else { return point }
        let before = position(in: samples, at: time - window)
        let after = position(in: samples, at: time + window)
        return ((before.x + 2 * point.x + after.x) / 4, (before.y + 2 * point.y + after.y) / 4)
    }

    static func position(in samples: [TouchSample], at time: Double) -> (x: Double, y: Double) {
        var lo = 0
        var hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].tMs <= time { lo = mid } else { hi = mid }
        }
        let a = samples[lo]
        let b = samples[hi]
        let u = max(0, min(1, (time - a.tMs) / max(1e-6, b.tMs - a.tMs)))
        return (a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u)
    }

    private static func distance(_ a: TouchSample, _ b: TouchSample) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }
}

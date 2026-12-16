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
    /// Group frames into per-finger chronological tracks.
    public static func extractTracks(from frames: [TrackpadFrame]) -> [ExtractedTrack] {
        var byFinger: [Int: [TouchSample]] = [:]
        var order: [Int] = []

        for frame in frames {
            for touch in frame.touches {
                if byFinger[touch.id] == nil {
                    order.append(touch.id)
                    byFinger[touch.id] = []
                }
                byFinger[touch.id]?.append(touch)
            }
        }

        return order.compactMap { id in
            guard let samples = byFinger[id], samples.count >= 2 else { return nil }
            let sorted = samples.sorted { $0.tMs < $1.tMs }
            // Deduplicate identical timestamps
            var deduped: [TouchSample] = []
            deduped.reserveCapacity(sorted.count)
            for s in sorted {
                if let last = deduped.last, abs(s.tMs - last.tMs) < 0.05 {
                    deduped[deduped.count - 1] = s
                } else {
                    deduped.append(s)
                }
            }
            guard deduped.count >= 2 else { return nil }
            return ExtractedTrack(fingerId: id, samples: deduped)
        }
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

    /// Trim resting lead-in and post-settle tail aggressively using peak-speed-relative thresholds
    /// so holding a hotkey before/after a crisp swipe doesn't inflate duration or skew easing handles.
    public static func trimActiveMotion(_ samples: [TouchSample]) -> (trimmed: [TouchSample], leadMs: Double, tailMs: Double) {
        guard samples.count >= 6 else {
            return (samples, 0, 0)
        }

        let first = samples.first!
        let last = samples.last!

        var totalTravel = 0.0
        var peakSpeed = 0.0
        for i in 0..<samples.count {
            let spd = hypot(samples[i].vx, samples[i].vy)
            if spd > peakSpeed { peakSpeed = spd }
            if i > 0 {
                totalTravel += hypot(samples[i].x - samples[i - 1].x, samples[i].y - samples[i - 1].y)
            }
        }
        if totalTravel < 0.01 || peakSpeed < 0.05 {
            return (samples, 0, 0)
        }

        // Peak-speed-relative dead-air thresholds (8% of peak speed or 1.2% of total travel)
        let startSpeedThresh = max(0.08, peakSpeed * 0.07)
        let endSpeedThresh = max(0.06, peakSpeed * 0.055)
        let startDistThresh = max(0.004, totalTravel * 0.012)
        let endDistThresh = max(0.004, totalTravel * 0.012)

        var startIdx = 0
        for i in 0..<(samples.count - 3) {
            let speed = hypot(samples[i].vx, samples[i].vy)
            let dist = hypot(samples[i].x - first.x, samples[i].y - first.y)
            if speed >= startSpeedThresh || dist >= startDistThresh {
                startIdx = max(0, i - 1)
                break
            }
        }

        var endIdx = samples.count - 1
        if samples.count > 8 {
            let tailCandidate = samples[endIdx]
            let prev = samples[endIdx - 1]
            if tailCandidate.state == 6 && tailCandidate.size < prev.size * 0.35 {
                endIdx -= 1
            }
        }

        let settleRef = samples[endIdx]
        while endIdx > startIdx + 4 {
            let s = samples[endIdx]
            let speed = hypot(s.vx, s.vy)
            let distToEnd = hypot(s.x - settleRef.x, s.y - settleRef.y)
            if speed < endSpeedThresh && distToEnd < endDistThresh {
                endIdx -= 1
            } else {
                // Keep 2 settle frames so landing tangent stays smooth
                endIdx = min(samples.count - 1, endIdx + 2)
                break
            }
        }

        let slice = Array(samples[startIdx...endIdx])
        let leadMs = max(0, slice.first!.tMs - first.tMs)
        let tailMs = max(0, last.tMs - slice.last!.tMs)
        return (slice, leadMs, tailMs)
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

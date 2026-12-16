// Motion review driver.
//
// run.py compiles this file together with one copy of Sources/MomoCore, once for the
// baseline ref and once for the source tree under review. It reads one capture from
// stdin and writes the analysis plus what the HUD would play to stdout. Curves, path
// evaluation and transform sampling come from that build's own MomoCore.
//
// The HUD lives in MomoApp, which is not compiled here, so its playback rules are copied
// below. MOMO_CONTRACT_V2 selects the rules for timed cubic paths, sampled transforms and
// recorded track progress. MOMO_CONTRACT_V3 adds springs that settle past finger lift and
// short gestures that finish on time, then hold. Without either the c15ac24 rules apply.
// run.py sets the flags from the MomoCore sources and warns when the HUD functions no
// longer match the copy.

import Foundation

private struct InputTouch: Decodable {
    let id: Int
    let tMs: Double
    let x: Double
    let y: Double
    let vx: Double?
    let vy: Double?
    let size: Double?
    let state: Int?
}

private struct InputFrame: Decodable {
    let padAspectRatio: Double?
    let tMs: Double
    let touches: [InputTouch]
}

private struct InputCapture: Decodable {
    let id: String
    let frames: [InputFrame]
}

private struct TransformPlayback: Encodable {
    let anchorX: Double
    let anchorY: Double
    /// [progress, rotation in degrees, scale, x travel, y travel] as the card shows them.
    let frames: [[Double]]
}

private struct SpringSettle: Encodable {
    /// How long the card follows the spring before it rests at the target.
    let durationMs: Double
    /// Card value at even steps over that time.
    let values: [Double]
}

private struct Playback: Encodable {
    /// Time over which card progress runs from 0 to 1.
    let cardMs: Double
    /// Scalar card value over replay progress.
    let values: [Double]
    let floorBounce: Bool
    /// Vertical range of the multi-phase bounce card.
    let cardRange: [Double]
    /// [progress, x, y, tilt in degrees] of the card that follows the path.
    let path: [[Double]]?
    let transform: TransformPlayback?
    /// Card progress of each multi track over that track's own local time.
    let tracks: [[Double]]
    /// Range of the stacked cards' shared clock.
    let stackMs: Double
    /// Input time of the fit's own zero after the capture's first frame, when the fit has no path.
    let gestureStartMs: Double?
    /// A real spring runs on its own clock in the HUD.
    let settle: SpringSettle?
}

private struct Output: Encodable {
    let analysis: MotionAnalysis?
    let playback: Playback?
}

private func unit(_ index: Int, _ count: Int) -> Double {
    Double(index) / Double(count - 1)
}

/// Dense enough that linear interpolation between entries stays within 4 ms of the build's evaluator.
private func denseCount(_ durationMs: Double) -> Int {
    max(121, min(1201, Int(durationMs / 4) + 1))
}

private func playbackKeyframes(_ analysis: MotionAnalysis) -> [Keyframe1D] {
    #if MOMO_CONTRACT_V2
    switch analysis.selectedModel {
    case .bounce where analysis.detectedKind == .bounce && analysis.fits.bounce.isFloorBounce:
        return analysis.fits.bounce.keyframes
    case .bounce, .keyframes:
        return analysis.fits.keyframes
    default:
        return []
    }
    #else
    return analysis.fits.bounce.keyframes
    #endif
}

private func specimenValue(_ analysis: MotionAnalysis, at t: Double) -> Double {
    switch analysis.selectedModel {
    case .bezier:
        let b = analysis.fits.bezier
        return CurveMath.evalCubicBezier(x: t, x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
    case .spring:
        #if MOMO_CONTRACT_V3
        return analysis.fits.spring.value(atMs: t * analysis.timing.scaledDurationMs)
        #else
        let s = analysis.fits.spring
        return CurveMath.evalSpring(
            tSec: t * (analysis.timing.scaledDurationMs / 1000.0),
            mass: s.mass,
            stiffness: s.stiffness,
            damping: s.damping,
            initialVelocity: s.initialVelocity
        )
        #endif
    case .bounce, .keyframes:
        return CurveMath.evalKeyframes1D(t: t, keyframes: playbackKeyframes(analysis))
    case .raw:
        let points = analysis.rawCurve
        #if MOMO_CONTRACT_V2
        guard let last = points.last else { return t }
        guard let upper = points.firstIndex(where: { $0.t >= t }) else { return last.value }
        let b = points[upper]
        guard upper > 0 else { return b.value }
        let a = points[upper - 1]
        let fraction = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
        return a.value + (b.value - a.value) * fraction
        #else
        guard !points.isEmpty else { return t }
        let index = Int((t * Double(points.count - 1)).rounded())
        return points[max(0, min(points.count - 1, index))].value
        #endif
    }
}

private func pathPlayback(_ analysis: MotionAnalysis) -> [[Double]]? {
    guard let path = analysis.fits.path else { return nil }
    let count = denseCount(analysis.timing.scaledDurationMs)
    func tilt(_ vx: Double) -> Double { max(-10.0, min(10.0, vx * 120.0)) }
    #if MOMO_CONTRACT_V2
    let evaluator = path.evaluator
    return (0..<count).compactMap { i in
        let t = unit(i, count)
        guard let point = evaluator.point(at: t) else { return nil }
        let vx = (evaluator.point(at: t + 1.0 / 63)?.x ?? point.x) - point.x
        return [t, point.x, point.y, tilt(vx)]
    }
    #else
    let points = path.sampledPoints
    guard points.count >= 2 else { return nil }
    return (0..<count).map { i in
        let t = unit(i, count)
        let position = t * Double(points.count - 1)
        let i0 = min(points.count - 1, max(0, Int(floor(position))))
        let i1 = min(points.count - 1, i0 + 1)
        let fraction = position - Double(i0)
        return [
            t,
            points[i0].x + (points[i1].x - points[i0].x) * fraction,
            points[i0].y + (points[i1].y - points[i0].y) * fraction,
            tilt(points[i1].x - points[i0].x),
        ]
    }
    #endif
}

private func transformPlayback(_ analysis: MotionAnalysis) -> TransformPlayback? {
    let kind = analysis.detectedKind
    guard kind == .rotation || kind == .scale || kind == .transform,
          let fit = analysis.fits.transform, !fit.sampled.isEmpty else { return nil }
    let count = denseCount(analysis.timing.scaledDurationMs)
    #if MOMO_CONTRACT_V2
    let frames = (0..<count).map { i in
        let t = unit(i, count)
        let frame = fit.sample(at: t)
        return [t, frame.rotationDeg, frame.scale, frame.x, frame.y]
    }
    return TransformPlayback(anchorX: fit.anchorX, anchorY: fit.anchorY, frames: frames)
    #else
    let frames = (0..<count).map { i in
        let t = unit(i, count)
        let index = min(fit.sampled.count - 1, max(0, Int((t * Double(fit.sampled.count - 1)).rounded())))
        let sample = fit.sampled[index]
        // The c15ac24 card shows one channel for rotation or scale, caps scale and never translates.
        let rotation = kind == .scale ? 0 : sample.rotationDeg
        let scale = kind == .rotation ? 1 : max(0.45, min(1.85, sample.scale))
        return [t, rotation, scale, 0, 0]
    }
    return TransformPlayback(anchorX: 0.5, anchorY: 0.5, frames: frames)
    #endif
}

private func trackProgress(_ track: FingerTrackSummary, at time: Double, analysis: MotionAnalysis) -> Double {
    let model = analysis.selectedModel
    func eased() -> Double {
        let b = track.bezier
        return CurveMath.evalCubicBezier(x: time, x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
    }
    #if MOMO_CONTRACT_V6
    return model == .bezier ? eased() : track.specimenProgress(at: time, padAspectRatio: analysis.timing.padAspectRatio)
    #elseif MOMO_CONTRACT_V4
    return model == .bezier ? eased() : track.specimenProgress(at: time)
    #elseif MOMO_CONTRACT_V2
    let frames = track.sampled.isEmpty ? track.keyframes : track.sampled
    guard model != .bezier, let first = frames.first, let last = frames.last else { return eased() }
    let farthest = frames.max { hypot($0.x - first.x, $0.y - first.y) < hypot($1.x - first.x, $1.y - first.y) } ?? first
    let extent = hypot(farthest.x - first.x, farthest.y - first.y)
    guard extent > 1e-9 else { return 0 }
    let travel = hypot(track.deltaX, track.deltaY)
    let dx = travel > 1e-9 ? track.deltaX / travel : (farthest.x - first.x) / extent
    let dy = travel > 1e-9 ? track.deltaY / travel : (farthest.y - first.y) / extent
    let upper = frames.firstIndex { $0.t >= time }
    let a = upper.map { frames[max(0, $0 - 1)] } ?? last
    let b = upper.map { frames[$0] } ?? last
    let fraction = a.t < b.t ? (time - a.t) / (b.t - a.t) : 0
    let x = a.x + fraction * (b.x - a.x) - first.x
    let y = a.y + fraction * (b.y - a.y) - first.y
    return (x * dx + y * dy) / extent
    #else
    return eased()
    #endif
}

private func springSettle(_ analysis: MotionAnalysis) -> SpringSettle? {
    #if MOMO_CONTRACT_V3
    guard analysis.detectedKind == .spring, analysis.selectedModel == .spring else { return nil }
    let spring = analysis.fits.spring
    let duration = spring.playbackDurationMs(capturedMs: analysis.timing.scaledDurationMs)
    let samples = 241
    return SpringSettle(
        durationMs: duration,
        values: (0..<samples).map { spring.value(atMs: unit($0, samples) * duration) }
    )
    #else
    return nil
    #endif
}

private func playback(_ analysis: MotionAnalysis) -> Playback {
    let samples = 121
    let grid = (0..<samples).map { unit($0, samples) }
    let tracks = analysis.fits.multi?.tracks ?? []

    #if MOMO_CONTRACT_V2
    let floorBounce = analysis.selectedModel == .bounce && analysis.fits.bounce.isFloorBounce
    let rangeValues = playbackKeyframes(analysis).map(\.value) + analysis.rawCurve.map(\.value) + [0.0, 1.0]
    let trackEnd = tracks.map { $0.onsetMs + $0.durationMs }.max() ?? 0
    let stackMs = max(analysis.timing.scaledDurationMs, trackEnd)
    let gestureStart = analysis.fits.path == nil ? analysis.timing.trimmedLeadMs : nil
    #else
    let floorBounce = analysis.fits.bounce.isFloorBounce
    let rangeValues = analysis.fits.bounce.keyframes.map(\.value) + [0.0, 1.0]
    let stackMs = max(1.0, analysis.timing.scaledDurationMs)
    let gestureStart: Double? = nil
    #endif

    #if MOMO_CONTRACT_V3
    let cardMs = max(1.0, analysis.timing.scaledDurationMs)
    #else
    let cardMs = max(220.0, analysis.timing.scaledDurationMs)
    #endif

    let low = rangeValues.min() ?? 0.0
    return Playback(
        cardMs: cardMs,
        values: grid.map { specimenValue(analysis, at: $0) },
        floorBounce: floorBounce,
        cardRange: [low, max(low + 0.2, rangeValues.max() ?? 1.0)],
        path: pathPlayback(analysis),
        transform: transformPlayback(analysis),
        tracks: tracks.map { track in grid.map { trackProgress(track, at: $0, analysis: analysis) } },
        stackMs: stackMs,
        gestureStartMs: gestureStart,
        settle: springSettle(analysis)
    )
}

private func run() throws {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    let capture = try JSONDecoder().decode(InputCapture.self, from: data)
    let frames = capture.frames.map { frame in
        let touches = frame.touches.map {
            TouchSample(id: $0.id, tMs: $0.tMs, x: $0.x, y: $0.y, vx: $0.vx ?? 0, vy: $0.vy ?? 0,
                        size: $0.size ?? 1, state: $0.state ?? 5)
        }
        #if MOMO_CONTRACT_V5
        return TrackpadFrame(tMs: frame.tMs, touches: touches, padAspectRatio: frame.padAspectRatio)
        #else
        return TrackpadFrame(tMs: frame.tMs, touches: touches)
        #endif
    }

    let analysis = MotionAnalyzer.analyze(frames: frames, id: capture.id)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.nonConformingFloatEncodingStrategy = .convertToString(
        positiveInfinity: "Infinity",
        negativeInfinity: "-Infinity",
        nan: "NaN"
    )
    let out = Output(analysis: analysis, playback: analysis.map(playback))
    FileHandle.standardOutput.write(try encoder.encode(out))
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("driver: \(error)\n".utf8))
    exit(1)
}

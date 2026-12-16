import Foundation

public struct HarnessCaseResult: Sendable {
    public let name: String
    public let expectedKind: MotionKind?
    public let actualKind: MotionKind
    public let passed: Bool
    public let analysis: MotionAnalysis
    public let notes: String
}

/// Deterministic realistic human-gesture testing harness with simulated 8Hz finger tremor & lift-off noise.
/// Verifies classification accuracy and curve smoothing quality across all gesture families,
/// and can render a standalone visual HTML comparison sheet (Raw vs. Refined).
public enum GestureHarness {
    public static func runAll() -> [HarnessCaseResult] {
        var results: [HarnessCaseResult] = []

        results.append(runCase(
            name: "Jittery Ease-Out Swipe",
            expected: .easing,
            frames: make1DGesture(durationMs: 310, count: 40) { u in
                CurveMath.evalCubicBezier(x: u, x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0) + tremor(u, amp: 0.012)
            },
            extraCheck: { $0.fits.bezier.family == "Ease Out" && abs($0.fits.bezier.y2 - 1.0) < 0.01 }
        ))

        results.append(runCase(
            name: "Editorial Ease-In-Out",
            expected: .easing,
            frames: make1DGesture(durationMs: 420, count: 52) { u in
                CurveMath.evalCubicBezier(x: u, x1: 0.65, y1: 0.0, x2: 0.35, y2: 1.0) + tremor(u, amp: 0.010)
            },
            extraCheck: { analysis in
                let fit = analysis.fits.bezier
                let errors = (0...100).map { i -> Double in
                    let t = Double(i) / 100
                    let reference = CurveMath.evalCubicBezier(x: t, x1: 0.65, y1: 0, x2: 0.35, y2: 1)
                    return pow(fit.value(at: t) - reference, 2)
                }
                let speed = (fit.value(at: 0.51) - fit.value(at: 0.49)) / 0.02
                return fit.family == "Ease In-Out" && sqrt(errors.reduce(0, +) / 101) < 0.015
                    && abs(speed * 0.35 - 1) < 0.15
            }
        ))

        results.append(runCase(
            name: "Floor Bounce (Zero Overshoot)",
            expected: .bounce,
            frames: makeFloorBounceGesture(durationMs: 520),
            extraCheck: { $0.fits.bounce.isFloorBounce && $0.fits.bounce.bounceCount == 4 }
        ))

        results.append(runCase(
            name: "Spring Overshoot Settle",
            expected: .spring,
            frames: make1DGesture(durationMs: 460, count: 56) { u in
                CurveMath.evalSpring(tSec: u * 0.46, mass: 1.0, stiffness: 320, damping: 17, initialVelocity: 0) + tremor(u, amp: 0.008)
            },
            extraCheck: { $0.metrics.overshootPercent >= 6.0 && $0.fits.spring.rSquared >= 0.90 }
        ))

        results.append(runCase(
            name: "Circular Loop (Up, Right, Around, Down)",
            expected: .path,
            frames: makeCircularLoopGesture(durationMs: 680),
            extraCheck: { ($0.fits.path?.keyframes.count ?? 0) >= 5 && ($0.fits.path?.minorSpan ?? 0) >= 0.15 }
        ))

        results.append(runCase(
            name: "2-Finger Pinch Scale",
            expected: .scale,
            frames: makePinchScaleGesture(durationMs: 360),
            extraCheck: { ($0.fits.transform?.endScale ?? 1.0) > 1.30 && abs($0.timing.durationMs - 360) < 32 }
        ))

        results.append(runCase(
            name: "2-Finger Midpoint Rotation",
            expected: .rotation,
            frames: makeRotationGesture(durationMs: 380),
            extraCheck: { abs(($0.fits.transform?.totalRotationDeg ?? 0) - 55.0) < 6.0 }
        ))

        results.append(runCase(
            name: "3-Finger Drum Stagger",
            expected: .multi,
            frames: makeThreeFingerStaggerGesture(),
            extraCheck: { ($0.fits.multi?.objectCount ?? 0) == 3 }
        ))

        return results
    }

    /// Generate a clean visual HTML report plotting Raw vs. Refined curves and 2D paths side-by-side.
    public static func renderHTMLReport(results: [HarnessCaseResult]) -> String {
        let passedCount = results.filter(\.passed).count
        let cardsHTML = results.map { res -> String in
            let svg = renderCaseSVG(res)
            let badgeColor = res.passed ? "#34d399" : "#f87171"
            let badgeText = res.passed ? "Pass" : "Fail"
            let target = res.expectedKind.map { "Expected \($0.displayTitle)" } ?? "Freeform"
            return """
            <div class="card">
              <div class="card-head">
                <div>
                  <div class="title">\(escapeHTML(res.name))</div>
                  <div class="meta">\(target) / Detected \(res.actualKind.displayTitle) / \(Int(round(res.analysis.timing.scaledDurationMs))) ms</div>
                </div>
                <span class="badge" style="color:\(badgeColor);border-color:\(badgeColor)44;background:\(badgeColor)14">\(badgeText)</span>
              </div>
              <div class="svg-wrap">\(svg)</div>
              <div class="chip">\(escapeHTML(res.analysis.promptReference))</div>
            </div>
            """
        }.joined(separator: "\n")

        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <title>Momo Curve &amp; Gesture Harness</title>
        <style>
          * { box-sizing: border-box; }
          body { margin: 0; padding: 28px; background: #141517; color: #eceef0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; }
          header { display: flex; justify-content: space-between; align-items: baseline; margin-bottom: 20px; border-bottom: 1px solid rgba(255,255,255,0.08); padding-bottom: 12px; }
          h1 { margin: 0; font-size: 18px; font-weight: 600; letter-spacing: -0.01em; }
          .score { font-size: 13px; color: #9ca3af; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
          .grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 14px; }
          .card { background: #1c1e22; border: 1px solid rgba(255,255,255,0.09); border-radius: 14px; padding: 14px; }
          .card-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 10px; margin-bottom: 10px; }
          .title { font-size: 13.5px; font-weight: 600; }
          .meta { font-size: 11px; color: #9ca3af; margin-top: 2px; }
          .badge { font-size: 10.5px; font-weight: 600; padding: 2px 8px; border-radius: 999px; border: 1px solid; }
          .svg-wrap { background: #131417; border-radius: 10px; border: 1px solid rgba(255,255,255,0.06); padding: 8px; }
          .chip { margin-top: 10px; font-size: 10.5px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; color: #d1d5db; background: rgba(255,255,255,0.04); padding: 6px 8px; border-radius: 7px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
          .legend { display: flex; gap: 14px; font-size: 11px; color: #9ca3af; margin-bottom: 14px; }
          .dot { display: inline-block; width: 8px; height: 8px; border-radius: 99px; margin-right: 5px; }
        </style>
        </head>
        <body>
          <header>
            <h1>Momo Curve &amp; Gesture Testing Harness</h1>
            <div class="score">\(passedCount) / \(results.count) Passing</div>
          </header>
          <div class="legend">
            <span><span class="dot" style="background:rgba(255,255,255,0.32)"></span>Raw Jittery Input</span>
            <span><span class="dot" style="background:#f57557"></span>Refined Smooth Output</span>
          </div>
          <div class="grid">
            \(cardsHTML)
          </div>
        </body>
        </html>
        """
    }

    private static func renderCaseSVG(_ res: HarnessCaseResult) -> String {
        let w = 340.0
        let h = 112.0
        let pad = 14.0
        let analysis = res.analysis

        if analysis.detectedKind == .path, let p = analysis.fits.path {
            // Draw both traces with the same physical scale on each axis.
            let aspect = p.padAspectRatio ?? 1
            let height = min(h - 2 * pad, (w - 2 * pad) / aspect)
            let width = height * aspect
            func coordinates(_ x: Double, _ y: Double) -> String {
                String(format: "%.1f,%.1f", w / 2 + (x - 0.5) * width, h / 2 + (y - 0.5) * height)
            }
            let rawStr = p.rawPoints.map { coordinates($0.x, $0.y) }.joined(separator: " ")
            let smoothStr = p.sampledPoints.map { coordinates($0.x, $0.y) }.joined(separator: " ")
            return """
            <svg viewBox="0 0 \(Int(w)) \(Int(h))" width="100%" height="112">
              <polyline fill="none" stroke="rgba(255,255,255,0.32)" stroke-width="1.4" stroke-dasharray="3 2" points="\(rawStr)" />
              <polyline fill="none" stroke="#f57557" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" points="\(smoothStr)" />
            </svg>
            """
        }

        if (analysis.detectedKind == .scale || analysis.detectedKind == .rotation || analysis.detectedKind == .transform), let tf = analysis.fits.transform {
            let isScale = analysis.detectedKind == .scale
            let vals = tf.sampled.map { isScale ? $0.scale : $0.rotationDeg }
            let minV = (vals.min() ?? 0) - 0.1
            let maxV = max(minV + 0.2, (vals.max() ?? 1) + 0.1)
            let pts = tf.sampled.enumerated().map { idx, s -> String in
                let x = pad + s.t * (w - pad * 2)
                let y = pad + (1.0 - (vals[idx] - minV) / (maxV - minV)) * (h - pad * 2)
                return String(format: "%.1f,%.1f", x, y)
            }.joined(separator: " ")
            return """
            <svg viewBox="0 0 \(Int(w)) \(Int(h))" width="100%" height="112">
              <polyline fill="none" stroke="#f57557" stroke-width="2.2" stroke-linecap="round" points="\(pts)" />
            </svg>
            """
        }

        // 1D Curve (Raw vs Fitted)
        let rawVals = analysis.rawCurve.map(\.value)
        let fitVals = analysis.rawCurve.map { pt -> Double in
            switch analysis.recommendedModel {
            case .bezier:
                let b = analysis.fits.bezier
                return CurveMath.evalCubicBezier(x: pt.t, x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
            case .spring:
                let s = analysis.fits.spring
                return CurveMath.evalSpring(tSec: pt.t * (analysis.timing.scaledDurationMs / 1000.0), mass: s.mass, stiffness: s.stiffness, damping: s.damping, initialVelocity: s.initialVelocity)
            default:
                return CurveMath.evalKeyframes1D(t: pt.t, keyframes: analysis.fits.bounce.keyframes)
            }
        }
        let allV = rawVals + fitVals
        let minV = min(-0.05, (allV.min() ?? 0) - 0.05)
        let maxV = max(1.08, (allV.max() ?? 1) + 0.05)
        let spanV = max(0.2, maxV - minV)

        func mapPts(_ vs: [Double]) -> String {
            analysis.rawCurve.enumerated().map { i, pt in
                let x = pad + pt.t * (w - pad * 2)
                let y = pad + (1.0 - (vs[i] - minV) / spanV) * (h - pad * 2)
                return String(format: "%.1f,%.1f", x, y)
            }.joined(separator: " ")
        }

        let y0 = pad + (1.0 - (0.0 - minV) / spanV) * (h - pad * 2)
        let y1 = pad + (1.0 - (1.0 - minV) / spanV) * (h - pad * 2)

        return """
        <svg viewBox="0 0 \(Int(w)) \(Int(h))" width="100%" height="112">
          <line x1="\(pad)" y1="\(String(format: "%.1f", y0))" x2="\(w - pad)" y2="\(String(format: "%.1f", y0))" stroke="rgba(255,255,255,0.1)" stroke-dasharray="3 3" />
          <line x1="\(pad)" y1="\(String(format: "%.1f", y1))" x2="\(w - pad)" y2="\(String(format: "%.1f", y1))" stroke="rgba(255,255,255,0.1)" stroke-dasharray="3 3" />
          <polyline fill="none" stroke="rgba(255,255,255,0.34)" stroke-width="1.3" stroke-dasharray="3 2" points="\(mapPts(rawVals))" />
          <polyline fill="none" stroke="#f57557" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" points="\(mapPts(fitVals))" />
        </svg>
        """
    }

    // MARK: - Synthetic Realistic Gestures

    private static func runCase(
        name: String,
        expected: MotionKind,
        frames: [TrackpadFrame],
        extraCheck: (MotionAnalysis) -> Bool
    ) -> HarnessCaseResult {
        guard let analysis = MotionAnalyzer.analyze(frames: frames) else {
            fatalError("Harness case produced nil analysis: \(name)")
        }
        let ok = (analysis.detectedKind == expected) && extraCheck(analysis)
        return HarnessCaseResult(
            name: name,
            expectedKind: expected,
            actualKind: analysis.detectedKind,
            passed: ok,
            analysis: analysis,
            notes: analysis.metrics.summary
        )
    }

    private static func tremor(_ u: Double, amp: Double) -> Double {
        if u <= 0.02 || u >= 0.98 { return 0 }
        return amp * sin(u * 38.0) * cos(u * 13.0)
    }

    private static func make1DGesture(durationMs: Double, count: Int, fn: (Double) -> Double) -> [TrackpadFrame] {
        (0..<count).map { i in
            let u = Double(i) / Double(count - 1)
            let tMs = u * durationMs
            let v = fn(u)
            let x = 0.14 + v * 0.68
            let y = 0.50 + tremor(u, amp: 0.008)
            return TrackpadFrame(tMs: tMs, touches: [TouchSample(id: 1, tMs: tMs, x: x, y: y)])
        }
    }

    private static func makeFloorBounceGesture(durationMs: Double) -> [TrackpadFrame] {
        let stops: [(Double, Double)] = [
            (0.00, 0.00), (0.36, 1.00), (0.56, 0.64), (0.76, 1.00), (0.88, 0.86), (1.00, 1.00)
        ]
        return make1DGesture(durationMs: durationMs, count: 64) { u in
            for j in 0..<(stops.count - 1) {
                if u >= stops[j].0 && u <= stops[j + 1].0 {
                    let f = (u - stops[j].0) / max(1e-6, stops[j + 1].0 - stops[j].0)
                    return stops[j].1 + (stops[j + 1].1 - stops[j].1) * f + tremor(u, amp: 0.006)
                }
            }
            return 1.0
        }
    }

    /// Reproduces Matt's exact test motion: up, over to the right, around in a circle, and back down with eased velocity!
    private static func makeCircularLoopGesture(durationMs: Double) -> [TrackpadFrame] {
        let count = 72
        return (0..<count).map { i in
            let u = Double(i) / Double(count - 1)
            let tMs = u * durationMs
            let eased = CurveMath.evalCubicBezier(x: u, x1: 0.42, y1: 0.0, x2: 0.58, y2: 1.0)
            // Start bottom-left (0.28, 0.78), go up, over right, around in a circle, and back down
            let angle = Double.pi * 1.15 - eased * (Double.pi * 1.85)
            let cx = 0.52, cy = 0.48
            let rx = 0.28, ry = 0.28
            let x = cx + rx * cos(angle) + tremor(u, amp: 0.015)
            let y = cy - ry * sin(angle) + tremor(u, amp: 0.015)
            return TrackpadFrame(tMs: tMs, touches: [TouchSample(id: 1, tMs: tMs, x: x, y: y)])
        }
    }

    /// The detector must separate the taper from 200 ms of noisy rest.
    /// The expected end time comes from the authored motion.
    private static func makePinchScaleGesture(durationMs: Double) -> [TrackpadFrame] {
        stride(from: 0.0, through: durationMs + 200, by: 8).map { tMs in
            let u = min(1, tMs / durationMs)
            let eased = CurveMath.evalCubicBezier(x: u, x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0)
            let r = 0.09 * (1.0 + 0.75 * eased)
            let phase = 2 * Double.pi * 8 * tMs / 1000
            let x = 0.0002 * cos(phase), y = 0.0002 * sin(phase)
            return TrackpadFrame(tMs: tMs, touches: [
                TouchSample(id: 10, tMs: tMs, x: 0.50 - r + x, y: 0.50 + y),
                TouchSample(id: 11, tMs: tMs, x: 0.50 + r + y, y: 0.50 - x)
            ])
        }
    }

    private static func makeRotationGesture(durationMs: Double) -> [TrackpadFrame] {
        let count = 44
        return (0..<count).map { i in
            let u = Double(i) / Double(count - 1)
            let tMs = u * durationMs
            let eased = CurveMath.evalCubicBezier(x: u, x1: 0.25, y1: 1.0, x2: 0.50, y2: 1.0)
            let angle = (55.0 * eased) * Double.pi / 180.0
            let wobbleX = 0.012 * sin(u * Double.pi * 2.0)
            let wobbleY = 0.010 * cos(u * Double.pi * 2.0)
            let r = 0.14
            return TrackpadFrame(tMs: tMs, touches: [
                TouchSample(id: 20, tMs: tMs, x: 0.50 + wobbleX - r * cos(angle), y: 0.50 + wobbleY - r * sin(angle)),
                TouchSample(id: 21, tMs: tMs, x: 0.50 + wobbleX + r * cos(angle), y: 0.50 + wobbleY + r * sin(angle))
            ])
        }
    }

    private static func makeThreeFingerStaggerGesture() -> [TrackpadFrame] {
        var frames: [TrackpadFrame] = []
        let staggers = [0.0, 55.0, 110.0]
        for step in 0..<52 {
            let tMs = Double(step) * 8.0
            var touches: [TouchSample] = []
            for (idx, onset) in staggers.enumerated() {
                if tMs >= onset && tMs <= onset + 220.0 {
                    let localU = (tMs - onset) / 220.0
                    let x = 0.16 + localU * 0.64
                    let y = 0.24 + Double(idx) * 0.25
                    touches.append(TouchSample(id: 30 + idx, tMs: tMs, x: x, y: y))
                }
            }
            if !touches.isEmpty {
                frames.append(TrackpadFrame(tMs: tMs, touches: touches))
            }
        }
        return frames
    }

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
    }
}

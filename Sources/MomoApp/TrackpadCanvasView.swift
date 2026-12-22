import SwiftUI
import MomoCore

public enum FingerPalette {
    public static let colors: [Color] = [
        Color(red: 0.96, green: 0.46, blue: 0.34), // Coral
        Color(red: 0.36, green: 0.72, blue: 0.98), // Sky
        Color(red: 0.34, green: 0.85, blue: 0.64), // Mint
        Color(red: 0.96, green: 0.76, blue: 0.32), // Amber
        Color(red: 0.82, green: 0.58, blue: 0.96)  // Lavender
    ]

    public static func color(for index: Int) -> Color {
        colors[abs(index) % colors.count]
    }
}

/// Pure MacBook Force Touch trackpad surface featuring:
/// 1. Live finger capture on etched anodized glass
/// 2. Smooth "magic morph" transforming your raw stroke into a refined tangential curve or smooth 2D path
/// 3. Contextual visual specimens blooming smoothly in the center (Modal for Position/Easing, Sheet for Spring,
///    Bouncing card for Bounce, Rotating dial for Rotation, Scaling frame for Scale, Stacked layers for Multi-Object).
public struct TrackpadCanvasView: View {
    @ObservedObject var state: MomoState
    @State private var playbackPath: (id: String, evaluator: PathEvaluator)?
    @State private var springPlayback: (start: TimeInterval, durationMs: Double)?
    @State private var curveCacheBox = ReplayCurveCacheBox()

    @MainActor
    private final class ReplayCurveCacheBox {
        var key: ReplayCurveCacheKey?
        var value: ReplayCurveCache?
    }

    private struct ReplayCurveCacheKey: Equatable {
        let analysisId: String
        let selectedModel: FitModel
        let durationMs: Double
        let padAspectRatio: Double?
        let size: CGSize
    }

    private struct ReplayCurveCache {
        // Path geometry
        let cubicGuidePath: Path?
        let denseRaw: [CGPoint]
        let denseFit: [CGPoint]
        let cumArc: [Double]
        let totalArc: Double
        let denseFitSettledPath: Path?

        // 1D curve geometry
        let rawVals: [Double]
        let fitVals: [Double]
        let cumT: [Double]
        let minV: Double
        let maxV: Double
        let spanV: Double
        let settled1DPath: Path?

        // Non-floor bounce vertical bounds
        let bounceLo: Double
        let bounceHi: Double
    }

    public init(state: MomoState) {
        self.state = state
    }

    public var body: some View {
        let finish = state.finish
        GeometryReader { geo in
            ZStack {
                // Unified recessed matte etched glass (shared with Presets drawer, zero orange recording border)
                EtchedGlassSurface(finish: finish, cornerRadius: 12)

                // Canvas layer: Digital Touch live ink OR sleek luminous light-sweep refinement
                Canvas { ctx, size in
                    if state.phase == .recording || state.phase == .armed {
                        drawLiveCapture(ctx: &ctx, size: size, finish: finish)
                    } else if state.phase == .confirmed {
                        drawMagicMorphCurve(ctx: &ctx, size: size, finish: finish)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // Contextual visual specimen blooming smoothly in the center once the curve refines
                if state.phase == .confirmed, let analysis = state.currentAnalysis {
                    contextualSpecimen(analysis: analysis, size: geo.size, finish: finish)
                        .opacity(state.specimenRevealProgress)
                        .scaleEffect(0.90 + 0.10 * state.specimenRevealProgress)
                        .blur(radius: CGFloat((1.0 - state.specimenRevealProgress) * 2.4))
                        .allowsHitTesting(false)
                }

                // Quiet centered hint only while armed, idle, and not counting down
                if state.phase == .armed && state.countdownStep == 0 && state.activeTouches.isEmpty {
                    Text(state.waitingForFingerLift ? "Lift finger" : "Draw motion")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(finish.primaryInk.opacity(0.40))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onChange(of: state.currentAnalysis?.id, initial: true) { _, _ in
                springPlayback = nil
                guard let take = state.currentAnalysis, take.detectedKind == .path, let path = take.fits.path else {
                    playbackPath = nil
                    return
                }
                playbackPath = (take.id, path.evaluator)
            }
            .onChange(of: state.currentAnalysis?.selectedModel) { _, _ in springPlayback = nil }
            .onChange(of: state.currentAnalysis?.timing.scaledDurationMs) { _, _ in springPlayback = nil }
            .onChange(of: state.replayProgress) { _, progress in
                // Start with the HUD clock. A real spring can keep moving past finger lift.
                if progress == 0 { springPlayback = nil }
                guard progress > 0, springPlayback == nil, let take = state.currentAnalysis,
                      take.detectedKind == .spring, take.selectedModel == .spring else { return }
                let capturedMs = take.timing.scaledDurationMs
                let elapsed = progress * max(0.22, capturedMs / 1000)
                springPlayback = (ProcessInfo.processInfo.systemUptime - elapsed,
                                  take.fits.spring.playbackDurationMs(capturedMs: capturedMs))
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let nx = max(0, min(1, value.location.x / max(1, geo.size.width)))
                        let ny = max(0, min(1, value.location.y / max(1, geo.size.height)))
                        state.injectPointerDrag(normalizedPoint: CGPoint(x: nx, y: ny), isEnded: false)
                    }
                    .onEnded { value in
                        let nx = max(0, min(1, value.location.x / max(1, geo.size.width)))
                        let ny = max(0, min(1, value.location.y / max(1, geo.size.height)))
                        state.injectPointerDrag(normalizedPoint: CGPoint(x: nx, y: ny), isEnded: true)
                    }
            )
        }
    }

    // MARK: - Inset Hardware Coordinate Mapping (TrackpadCapture already maps y=0 top -> y=1 bottom)

    private func mapPadPoint(x: Double, y: Double, size: CGSize) -> CGPoint {
        let padX: CGFloat = 24
        let padTop: CGFloat = 20
        let padBottom: CGFloat = 44
        let uw = max(1, size.width - padX * 2)
        let uh = max(1, size.height - padTop - padBottom)
        if state.phase == .confirmed, let aspect = state.currentAnalysis?.timing.padAspectRatio {
            let height = min(uh, uw / aspect)
            let width = height * aspect
            return CGPoint(x: size.width / 2 + (x - 0.5) * width,
                           y: padTop + uh / 2 + (y - 0.5) * height)
        }
        return CGPoint(x: padX + x * uw, y: padTop + y * uh)
    }

    private func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = max(0.0, min(1.0, (x - e0) / max(1e-5, e1 - e0)))
        return t * t * (3.0 - 2.0 * t)
    }

    private func drawLuminousTip(ctx: inout GraphicsContext, at pt: CGPoint, finish: MacBookFinish, secondary: Bool = false, scale: CGFloat = 1.0) {
        let bloomScale: Double = finish.isLightFinish ? 0.62 : 1.0
        let core = secondary ? Color(red: 0.94, green: 0.98, blue: 1.00) : finish.inkCore
        let inner = secondary ? Color(red: 0.68, green: 0.88, blue: 1.00) : finish.inkInnerLight
        let outer = secondary ? Color(red: 0.45, green: 0.72, blue: 0.94) : finish.accentColor

        // Atmospheric bloom (sigma ~11 pt)
        let rAtmo = 28.0 * scale
        let atmoRect = CGRect(x: pt.x - rAtmo, y: pt.y - rAtmo, width: rAtmo * 2, height: rAtmo * 2)
        ctx.fill(
            Path(ellipseIn: atmoRect),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: inner.opacity(0.36 * bloomScale * Double(scale)), location: 0.0),
                    .init(color: outer.opacity(0.14 * bloomScale * Double(scale)), location: 0.42),
                    .init(color: outer.opacity(0.0), location: 1.0)
                ]),
                center: pt,
                startRadius: 0,
                endRadius: rAtmo
            )
        )

        // Inner concentrated light halo (7 pt)
        let rInner = 8.5 * scale
        let innerRect = CGRect(x: pt.x - rInner, y: pt.y - rInner, width: rInner * 2, height: rInner * 2)
        ctx.fill(
            Path(ellipseIn: innerRect),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: core, location: 0.0),
                    .init(color: inner.opacity(0.88), location: 0.48),
                    .init(color: inner.opacity(0.0), location: 1.0)
                ]),
                center: pt,
                startRadius: 0,
                endRadius: rInner
            )
        )

        // Incandescent contact core (3.5 pt diameter)
        let rCore = 2.0 * scale
        let coreRect = CGRect(x: pt.x - rCore, y: pt.y - rCore, width: rCore * 2, height: rCore * 2)
        ctx.fill(Path(ellipseIn: coreRect), with: .color(core))
    }

    /// Smooth quadratic midpoint path through densely sampled points (zero polygonal kinks or per-segment cap beads).
    private func smoothPolyline(_ pts: [CGPoint]) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        for i in 1..<(pts.count - 1) {
            let mid = CGPoint(
                x: (pts[i].x + pts[i + 1].x) * 0.5,
                y: (pts[i].y + pts[i + 1].y) * 0.5
            )
            path.addQuadCurve(to: mid, control: pts[i])
        }
        if let last = pts.last {
            path.addLine(to: last)
        }
        return path
    }

    /// Catmull-Rom upsampler so sparse fitted paths render as glass-smooth optical curves.
    private func catmullRomResample(_ pts: [CGPoint], targetCount: Int) -> [CGPoint] {
        guard pts.count >= 2, targetCount >= 2 else { return pts }
        if pts.count == 2 {
            return (0..<targetCount).map { idx in
                let u = CGFloat(idx) / CGFloat(targetCount - 1)
                return CGPoint(x: pts[0].x + (pts[1].x - pts[0].x) * u, y: pts[0].y + (pts[1].y - pts[0].y) * u)
            }
        }
        let segs = pts.count - 1
        var out: [CGPoint] = []
        out.reserveCapacity(targetCount)
        for idx in 0..<targetCount {
            let scaled = Double(idx) / Double(targetCount - 1) * Double(segs)
            let i = min(segs - 1, Int(floor(scaled)))
            let t = CGFloat(scaled - Double(i))
            let p0 = pts[max(0, i - 1)]
            let p1 = pts[i]
            let p2 = pts[min(pts.count - 1, i + 1)]
            let p3 = pts[min(pts.count - 1, i + 2)]
            let t2 = t * t
            let t3 = t2 * t
            let x = 0.5 * ((2 * p1.x) + (-p0.x + p2.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2 + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3)
            let y = 0.5 * ((2 * p1.y) + (-p0.y + p2.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2 + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3)
            out.append(CGPoint(x: x, y: y))
        }
        return out
    }

    /// Extract a continuous sub-array of points between normalized arc positions [sStart, sEnd].
    private func sliceArcPoints(_ pts: [CGPoint], cumArc: [Double], totalArc: Double, from sStart: Double, to sEnd: Double) -> [CGPoint] {
        guard pts.count >= 2, sEnd > sStart else { return [] }
        let a = max(0.0, min(1.0, sStart))
        let b = max(a, min(1.0, sEnd))

        func pointAt(_ sTarget: Double) -> CGPoint {
            let target = sTarget * totalArc
            for i in 1..<pts.count {
                if cumArc[i] >= target {
                    let segLen = max(1e-6, cumArc[i] - cumArc[i - 1])
                    let u = CGFloat(max(0.0, min(1.0, (target - cumArc[i - 1]) / segLen)))
                    return CGPoint(
                        x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * u,
                        y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * u
                    )
                }
            }
            return pts[pts.count - 1]
        }

        var result: [CGPoint] = [pointAt(a)]
        for i in 1..<(pts.count - 1) {
            let s = cumArc[i] / totalArc
            if s > a && s < b {
                result.append(pts[i])
            }
        }
        result.append(pointAt(b))
        return result
    }

    // MARK: - Digital Touch Live Capture Ink

    private func drawLiveCapture(ctx: inout GraphicsContext, size: CGSize, finish: MacBookFinish) {
        let sortedIds = state.liveTrails.keys.sorted()
        let nowMs = state.liveElapsedMs
        let bloomScale: Double = finish.isLightFinish ? 0.55 : 1.0

        for (colorIdx, fingerId) in sortedIds.enumerated() {
            guard let samples = state.liveTrails[fingerId], samples.count >= 2 else { continue }
            let isSecondary = colorIdx > 0
            let hotRGB = isSecondary ? (0.94, 0.98, 1.00) : finish.inkHotRGB
            let coolRGB = isSecondary ? (0.50, 0.74, 0.92) : finish.inkCoolRGB
            let innerGlowColor = isSecondary ? Color(red: 0.68, green: 0.88, blue: 1.00) : finish.inkInnerLight

            let allPts = samples.map { mapPadPoint(x: $0.x, y: $0.y, size: size) }
            let fullPath = smoothPolyline(allPts)

            // 1. Continuous base cooled trail — single smooth path (zero per-segment cap beads)
            ctx.stroke(
                fullPath,
                with: .color(Color(red: coolRGB.0, green: coolRGB.1, blue: coolRGB.2).opacity(0.64)),
                style: StrokeStyle(lineWidth: 1.85, lineCap: .round, lineJoin: .round)
            )

            // 2. Layered continuous hot-tail subpaths from the active tip backward (optical heat cooling)
            let bands: [(maxAgeMs: Double, heat: Double)] = [
                (260.0, 0.16),
                (175.0, 0.34),
                (115.0, 0.56),
                (70.0,  0.78),
                (36.0,  0.96),
            ]
            for band in bands {
                guard let firstHotIdx = samples.firstIndex(where: { max(0.0, nowMs - $0.tMs) <= band.maxAgeMs }) else { continue }
                let startIdx = max(0, firstHotIdx - 1)
                guard samples.count - startIdx >= 2 else { continue }
                let subPts = Array(allPts[startIdx..<allPts.count])
                let subPath = smoothPolyline(subPts)
                let h = band.heat

                // Volumetric near bloom along the active hot head
                ctx.stroke(
                    subPath,
                    with: .color(innerGlowColor.opacity(0.11 * bloomScale * h)),
                    style: StrokeStyle(lineWidth: CGFloat(3.0 + 7.5 * h), lineCap: .round, lineJoin: .round)
                )

                // Hotter inner filament
                let r = coolRGB.0 + (hotRGB.0 - coolRGB.0) * h
                let g = coolRGB.1 + (hotRGB.1 - coolRGB.1) * h
                let bl = coolRGB.2 + (hotRGB.2 - coolRGB.2) * h
                ctx.stroke(
                    subPath,
                    with: .color(Color(red: r, green: g, blue: bl).opacity(0.32 + 0.62 * h)),
                    style: StrokeStyle(lineWidth: CGFloat(1.75 + 0.80 * h), lineCap: .round, lineJoin: .round)
                )
            }
        }

        if state.activeTouches.count == 2 {
            let a = state.activeTouches[0]
            let b = state.activeTouches[1]
            let pa = mapPadPoint(x: a.x, y: a.y, size: size)
            let pb = mapPadPoint(x: b.x, y: b.y, size: size)
            let mid = CGPoint(x: (pa.x + pb.x) * 0.5, y: (pa.y + pb.y) * 0.5)

            var span = Path()
            span.move(to: pa)
            span.addLine(to: pb)
            ctx.stroke(span, with: .color(finish.primaryInk.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

            let anchor = Path(ellipseIn: CGRect(x: mid.x - 2.5, y: mid.y - 2.5, width: 5, height: 5))
            ctx.fill(anchor, with: .color(finish.primaryInk.opacity(0.45)))
        }

        for (idx, touch) in state.activeTouches.enumerated() {
            let colorIdx = sortedIds.firstIndex(of: touch.id) ?? idx
            let pt = mapPadPoint(x: touch.x, y: touch.y, size: size)
            drawLuminousTip(ctx: &ctx, at: pt, finish: finish, secondary: colorIdx > 0, scale: 1.0)
        }
    }

    // MARK: - Phase 1: Pure Luminous Light-Sweep Refinement (Raw -> Crisp Fitted Curve)

    private func replayCache(for analysis: MotionAnalysis, size: CGSize) -> ReplayCurveCache {
        let key = ReplayCurveCacheKey(
            analysisId: analysis.id,
            selectedModel: analysis.selectedModel,
            durationMs: analysis.timing.scaledDurationMs,
            padAspectRatio: analysis.timing.padAspectRatio,
            size: size
        )
        if curveCacheBox.key == key, let cached = curveCacheBox.value {
            return cached
        }

        // Precompute path geometry if applicable
        var cubicGuidePath: Path? = nil
        var denseRaw: [CGPoint] = []
        var denseFit: [CGPoint] = []
        var cumArc: [Double] = []
        var totalArc: Double = 1e-5
        var denseFitSettledPath: Path? = nil

        if analysis.detectedKind == .path, let pathFit = analysis.fits.path {
            if let first = pathFit.cubicSegments.first {
                var guide = Path()
                guide.move(to: mapPadPoint(x: first.p0x, y: first.p0y, size: size))
                for segment in pathFit.cubicSegments {
                    guide.addCurve(
                        to: mapPadPoint(x: segment.p3x, y: segment.p3y, size: size),
                        control1: mapPadPoint(x: segment.c1x, y: segment.c1y, size: size),
                        control2: mapPadPoint(x: segment.c2x, y: segment.c2y, size: size)
                    )
                }
                cubicGuidePath = guide
            }
            if pathFit.sampledPoints.count >= 2, pathFit.rawPoints.count == pathFit.sampledPoints.count {
                let rawCG = pathFit.rawPoints.map { mapPadPoint(x: $0.x, y: $0.y, size: size) }
                let fitCG = pathFit.sampledPoints.map { mapPadPoint(x: $0.x, y: $0.y, size: size) }
                denseRaw = catmullRomResample(rawCG, targetCount: 160)
                denseFit = catmullRomResample(fitCG, targetCount: 160)
                let n = denseFit.count
                cumArc = [Double](repeating: 0, count: n)
                for i in 1..<n {
                    cumArc[i] = cumArc[i - 1] + hypot(Double(denseFit[i].x - denseFit[i - 1].x), Double(denseFit[i].y - denseFit[i - 1].y))
                }
                totalArc = max(1e-5, cumArc.last ?? 1e-5)
                denseFitSettledPath = smoothPolyline(denseFit)
            }
        }

        // Precompute 1D curve geometry & bounce bounds
        let keyframes = playbackKeyframes(for: analysis)
        let rawVals = analysis.rawCurve.map(\.value)
        let cumT = analysis.rawCurve.map(\.t)
        let fitVals = analysis.rawCurve.map { evalValue(analysis: analysis, t: $0.t) }

        var rawAndKfMin = 0.0
        var rawAndKfMax = 1.0
        for v in keyframes.map(\.value) {
            if v < rawAndKfMin { rawAndKfMin = v }
            if v > rawAndKfMax { rawAndKfMax = v }
        }
        for v in rawVals {
            if v < rawAndKfMin { rawAndKfMin = v }
            if v > rawAndKfMax { rawAndKfMax = v }
        }
        let bounceLo = rawAndKfMin
        let bounceHi = max(bounceLo + 0.2, rawAndKfMax)

        var allMin = rawAndKfMin
        var allMax = rawAndKfMax
        for v in fitVals {
            if v < allMin { allMin = v }
            if v > allMax { allMax = v }
        }
        let minV = allMin - 0.04
        let maxV = max(minV + 0.2, allMax + 0.04)
        let spanV = max(0.2, maxV - minV)

        var settled1DPath: Path? = nil
        if analysis.rawCurve.count >= 2 {
            let padX: CGFloat = 34
            let padTop: CGFloat = 28
            let padBot: CGFloat = 52
            let w = max(1, size.width - padX * 2)
            let h = max(1, size.height - padTop - padBot)
            var guide = Path()
            let times = keyframes.isEmpty ? cumT : keyframes.map(\.t)
            for (i, time) in times.enumerated() {
                let v = evalValue(analysis: analysis, t: time)
                let p = CGPoint(x: padX + CGFloat(time) * w, y: padTop + CGFloat(1.0 - (v - minV) / spanV) * h)
                if i == 0 { guide.move(to: p) } else { guide.addLine(to: p) }
            }
            settled1DPath = guide
        }

        let built = ReplayCurveCache(
            cubicGuidePath: cubicGuidePath,
            denseRaw: denseRaw,
            denseFit: denseFit,
            cumArc: cumArc,
            totalArc: totalArc,
            denseFitSettledPath: denseFitSettledPath,
            rawVals: rawVals,
            fitVals: fitVals,
            cumT: cumT,
            minV: minV,
            maxV: maxV,
            spanV: spanV,
            settled1DPath: settled1DPath,
            bounceLo: bounceLo,
            bounceHi: bounceHi
        )
        curveCacheBox.key = key
        curveCacheBox.value = built
        return built
    }

    private func drawMagicMorphCurve(ctx: inout GraphicsContext, size: CGSize, finish: MacBookFinish) {
        guard let analysis = state.currentAnalysis else { return }
        let sweep = state.refineMorphProgress
        let settledAlpha = 0.84 - 0.50 * state.specimenRevealProgress
        let bloomScale: Double = finish.isLightFinish ? 0.55 : 1.0
        let cache = replayCache(for: analysis, size: size)

        if analysis.detectedKind == .path, sweep >= 0.99, let guide = cache.cubicGuidePath {
            ctx.stroke(guide, with: .color(finish.settledCurveInk.opacity(settledAlpha)),
                       style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
            return
        }

        if analysis.detectedKind == .path, cache.denseFit.count >= 2, cache.denseRaw.count == cache.denseFit.count {
            if sweep >= 0.99, let guide = cache.denseFitSettledPath {
                ctx.stroke(
                    guide,
                    with: .color(finish.settledCurveInk.opacity(settledAlpha)),
                    style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                )
            } else {
                let denseRaw = cache.denseRaw
                let denseFit = cache.denseFit
                let cumArc = cache.cumArc
                let totalArc = cache.totalArc
                let n = denseFit.count

                let morphedPts: [CGPoint] = (0..<n).map { i in
                    let s = cumArc[i] / totalArc
                    let localM = CGFloat(sweep >= 0.99 ? 1.0 : (1.0 - smoothstep(sweep - 0.10, sweep + 0.10, s)))
                    let r = denseRaw[i]
                    let f = denseFit[i]
                    return CGPoint(x: r.x + (f.x - r.x) * localM, y: r.y + (f.y - r.y) * localM)
                }

                let coolRGB = finish.inkCoolRGB

                // 1. Un-swept raw warm ink ahead of the luminous front (single continuous smooth path)
                let aheadPts = sliceArcPoints(morphedPts, cumArc: cumArc, totalArc: totalArc, from: sweep, to: 1.0)
                if aheadPts.count >= 2 {
                    ctx.stroke(
                        smoothPolyline(aheadPts),
                        with: .color(Color(red: coolRGB.0, green: coolRGB.1, blue: coolRGB.2).opacity(0.56)),
                        style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                    )
                }

                // 2. Settled neutral vector guide behind the luminous front (single continuous smooth path)
                let behindPts = sliceArcPoints(morphedPts, cumArc: cumArc, totalArc: totalArc, from: 0.0, to: sweep)
                if behindPts.count >= 2 {
                    ctx.stroke(
                        smoothPolyline(behindPts),
                        with: .color(finish.settledCurveInk.opacity(0.68)),
                        style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                    )
                }

                // 3. Concentric continuous light-sweep bloom bands centered at `sweep`
                let glowBands: [(halfWidth: Double, bloomAlpha: Double, bloomWidth: CGFloat, coreAlpha: Double, coreWidth: CGFloat)] = [
                    (0.115, 0.14, 7.2, 0.18, 2.2),
                    (0.072, 0.22, 5.2, 0.42, 2.0),
                    (0.038, 0.30, 3.6, 0.78, 1.9),
                    (0.016, 0.36, 2.4, 0.96, 1.7),
                ]
                for band in glowBands {
                    let sub = sliceArcPoints(morphedPts, cumArc: cumArc, totalArc: totalArc, from: sweep - band.halfWidth, to: sweep + band.halfWidth)
                    guard sub.count >= 2 else { continue }
                    let p = smoothPolyline(sub)
                    ctx.stroke(
                        p,
                        with: .color(finish.inkInnerLight.opacity(band.bloomAlpha * bloomScale)),
                        style: StrokeStyle(lineWidth: band.bloomWidth, lineCap: .round, lineJoin: .round)
                    )
                    ctx.stroke(
                        p,
                        with: .color(finish.inkCore.opacity(band.coreAlpha)),
                        style: StrokeStyle(lineWidth: band.coreWidth, lineCap: .round, lineJoin: .round)
                    )
                }

                let headPt = behindPts.last ?? morphedPts[0]
                drawLuminousTip(ctx: &ctx, at: headPt, finish: finish, scale: CGFloat(0.84 * (1.0 - sweep * 0.35)))
            }
            return
        }

        if analysis.detectedKind == .rotation || analysis.detectedKind == .scale || analysis.detectedKind == .transform {
            let cx = size.width * 0.5
            let cy = size.height * 0.46
            let r: CGFloat = 50
            let ring = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            ctx.stroke(ring, with: .color(finish.settledCurveInk.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            return
        }

        // 1D Curve light sweep (Easing, Spring, Bounce)
        let count = cache.rawVals.count
        guard count >= 2 else { return }

        if sweep >= 0.99, let guide = cache.settled1DPath {
            ctx.stroke(
                guide,
                with: .color(finish.settledCurveInk.opacity(settledAlpha)),
                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
            )
        } else {
            let padX: CGFloat = 34
            let padTop: CGFloat = 28
            let padBot: CGFloat = 52
            let w = max(1, size.width - padX * 2)
            let h = max(1, size.height - padTop - padBot)
            let minV = cache.minV
            let spanV = cache.spanV
            let rawVals = cache.rawVals
            let fitVals = cache.fitVals
            let cumT = cache.cumT

            func pt(t: Double, v: Double) -> CGPoint {
                CGPoint(x: padX + CGFloat(t) * w, y: padTop + CGFloat(1.0 - (v - minV) / spanV) * h)
            }

            let pts: [CGPoint] = (0..<count).map { i in
                let t = cumT[i]
                let m = 1.0 - smoothstep(sweep - 0.12, sweep + 0.12, t)
                return pt(t: t, v: rawVals[i] + (fitVals[i] - rawVals[i]) * m)
            }
            let behindPts = sliceArcPoints(pts, cumArc: cumT, totalArc: 1.0, from: 0.0, to: sweep)
            if behindPts.count >= 2 {
                ctx.stroke(
                    smoothPolyline(behindPts),
                    with: .color(finish.settledCurveInk.opacity(0.68)),
                    style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                )
            }
            let glowBands: [(halfWidth: Double, bloomAlpha: Double, bloomWidth: CGFloat, coreAlpha: Double, coreWidth: CGFloat)] = [
                (0.11, 0.14, 7.0, 0.20, 2.1),
                (0.06, 0.24, 4.8, 0.52, 1.9),
                (0.025, 0.34, 3.0, 0.90, 1.7),
            ]
            for band in glowBands {
                let sub = sliceArcPoints(pts, cumArc: cumT, totalArc: 1.0, from: sweep - band.halfWidth, to: sweep + band.halfWidth)
                guard sub.count >= 2 else { continue }
                let p = smoothPolyline(sub)
                ctx.stroke(
                    p,
                    with: .color(finish.inkInnerLight.opacity(band.bloomAlpha * bloomScale)),
                    style: StrokeStyle(lineWidth: band.bloomWidth, lineCap: .round, lineJoin: .round)
                )
                ctx.stroke(
                    p,
                    with: .color(finish.inkCore.opacity(band.coreAlpha)),
                    style: StrokeStyle(lineWidth: band.coreWidth, lineCap: .round, lineJoin: .round)
                )
            }
            let headPt = behindPts.last ?? pts[0]
            drawLuminousTip(ctx: &ctx, at: headPt, finish: finish, scale: CGFloat(0.84 * (1.0 - sweep * 0.35)))
        }
    }

    // MARK: - Phase 2: Contextual Visual Specimens in the Center of the Trackpad

    @ViewBuilder
    private func contextualSpecimen(analysis: MotionAnalysis, size: CGSize, finish: MacBookFinish) -> some View {
        // The HUD clock reserves 220 ms even for shorter gestures. Let short
        // specimens finish in their captured time and hold for the remaining ticks.
        let duration = max(1, analysis.timing.scaledDurationMs)
        let t = min(1, state.replayProgress * max(220, duration) / duration)

        switch analysis.detectedKind {
        case .path:
            let evaluator = playbackPath?.id == analysis.id ? playbackPath?.evaluator : analysis.fits.path?.evaluator
            if let evaluator, let point = evaluator.point(at: t) {
                let pos = mapPadPoint(x: point.x, y: point.y, size: size)
                let vx = (evaluator.point(at: t + 1.0 / 63)?.x ?? point.x) - point.x
                let subtleTilt = max(-10.0, min(10.0, vx * 120.0))

                miniModalCard(finish: finish)
                    .rotationEffect(.degrees(subtleTilt))
                    .position(x: pos.x, y: pos.y)
            }

        case .easing:
            // Crisp Mini Modal sliding horizontally along your tangential easing curve
            let val = evalValue(analysis: analysis, t: t)
            let travel = size.width * 0.44
            let xOff = -travel * 0.5 + val * travel
            miniModalCard(finish: finish)
                .offset(x: xOff, y: -4)

        case .spring:
            let clock = analysis.selectedModel == .spring ? springPlayback : nil
            let val = clock.map { playback in
                let elapsedMs = (ProcessInfo.processInfo.systemUptime - playback.start) * 1000
                let phase = elapsedMs.truncatingRemainder(dividingBy: playback.durationMs + 550)
                return phase >= playback.durationMs ? 1.0 : analysis.fits.spring.value(atMs: phase)
            } ?? evalValue(analysis: analysis, t: t)
            let yOff = (1.0 - val) * 48.0 - 4.0
            miniSheetCard(finish: finish)
                .offset(y: yOff)

        case .bounce:
            let val = evalValue(analysis: analysis, t: t)
            if analysis.selectedModel == .bounce && analysis.fits.bounce.isFloorBounce {
                // Tactile bouncing card dropping onto a crisp floor line with bounded impact squash
                let floorY: CGFloat = 34
                let dropHeight: CGFloat = 78
                let clampedVal = max(-0.15, min(1.05, val))
                let yOff = floorY - CGFloat(1.0 - clampedVal) * dropHeight
                let nearFloor = max(0.0, min(1.0, (val - 0.94) / 0.06))
                let squashX = 1.0 + nearFloor * 0.12
                let squashY = 1.0 - nearFloor * 0.10

                ZStack {
                    Capsule()
                        .fill(finish.primaryInk.opacity(0.16))
                        .frame(width: 96, height: 2)
                        .offset(y: floorY + 21)

                    miniModalCard(finish: finish)
                        .scaleEffect(x: squashX, y: squashY, anchor: .bottom)
                        .offset(y: yOff)
                }
            } else {
                // Multi-phase keyframe curve (e.g. overshoot + hold + drop): dynamic vertical bounds, zero clipping/squash
                let cache = replayCache(for: analysis, size: size)
                let lo = cache.bounceLo
                let hi = cache.bounceHi
                let norm = (val - lo) / (hi - lo)
                let bottomY: CGFloat = 42
                let topY: CGFloat = -42
                let yOff = bottomY - CGFloat(norm) * (bottomY - topY)

                miniSheetCard(finish: finish)
                    .offset(y: yOff)
            }

        case .rotation, .scale, .transform:
            if let tf = analysis.fits.transform {
                let frame = tf.sample(at: t)
                let anchor = UnitPoint(x: tf.anchorX, y: tf.anchorY)
                let isScale = analysis.detectedKind == .scale
                let unitHeight = isScale ? 44.0 : 56.0
                let unitWidth = analysis.timing.padAspectRatio.map { $0 * unitHeight } ?? (isScale ? 68.0 : 56.0)
                Group {
                    if isScale {
                        miniModalCard(finish: finish)
                    } else {
                        miniDialCard(finish: finish)
                    }
                }
                .scaleEffect(frame.scale, anchor: anchor)
                .rotationEffect(.degrees(frame.rotationDeg), anchor: anchor)
                .offset(x: frame.x * unitWidth, y: frame.y * unitHeight - 4)
            }

        case .multi:
            // Synchronized stacked cards cascading in with exact finger-drum stagger timing
            if let multi = analysis.fits.multi, !multi.tracks.isEmpty {
                let trackEndMs = multi.tracks.map { $0.onsetMs + $0.durationMs }.max() ?? 0
                let nowMs = t * max(analysis.timing.scaledDurationMs, trackEndMs)
                VStack(spacing: 6) {
                    ForEach(Array(multi.tracks.prefix(4).enumerated()), id: \.offset) { idx, tr in
                        let localT = max(0.0, min(1.0, (nowMs - tr.onsetMs) / max(1.0, tr.durationMs)))
                        let progress = trackProgress(tr, at: localT, analysis: analysis)
                        HStack(spacing: 6) {
                            Circle()
                                .fill(FingerPalette.color(for: idx))
                                .frame(width: 6, height: 6)
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(finish.primaryInk.opacity(0.35))
                                .frame(width: 72, height: 5)
                            Spacer()
                        }
                        .padding(.horizontal, 9)
                        .frame(width: 124, height: 20)
                        .background(specimenFill(finish: finish), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(finish.subtleBorder, lineWidth: 0.8)
                        )
                        .offset(x: (progress - 0.5) * 64)
                    }
                }
                .offset(y: -4)
            }
        }
    }

    // MARK: - Specimen Primitives (Tactile, Restraint-First)

    private func miniModalCard(finish: MacBookFinish) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(specimenFill(finish: finish))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(finish.specularTopHighlight.opacity(0.8), lineWidth: 1)
            )
            .overlay(
                VStack(alignment: .leading, spacing: 5) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(finish.primaryInk.opacity(0.65))
                        .frame(width: 28, height: 4)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(finish.primaryInk.opacity(0.26))
                        .frame(width: 44, height: 3.5)
                }
                .padding(9),
                alignment: .topLeading
            )
            .frame(width: 68, height: 44)
            .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
    }

    private func miniSheetCard(finish: MacBookFinish) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(specimenFill(finish: finish))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(finish.specularTopHighlight.opacity(0.8), lineWidth: 1)
            )
            .overlay(
                VStack(spacing: 7) {
                    Capsule()
                        .fill(finish.primaryInk.opacity(0.45))
                        .frame(width: 22, height: 3)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(finish.primaryInk.opacity(0.28))
                        .frame(width: 68, height: 4)
                }
                .padding(.top, 8),
                alignment: .top
            )
            .frame(width: 108, height: 64)
            .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 5)
    }

    private func miniDialCard(finish: MacBookFinish) -> some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(specimenFill(finish: finish))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(finish.specularTopHighlight.opacity(0.85), lineWidth: 1)
            )
            .overlay(
                VStack {
                    Circle()
                        .fill(finish.accentColor)
                        .frame(width: 6, height: 6)
                        .padding(.top, 7)
                    Spacer()
                }
            )
            .frame(width: 56, height: 56)
            .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
    }

    private func specimenFill(finish: MacBookFinish) -> Color {
        finish.isLightFinish
            ? Color.white.opacity(0.86)
            : Color.white.opacity(0.14)
    }

    private func trackProgress(_ track: FingerTrackSummary, at time: Double, analysis: MotionAnalysis) -> Double {
        analysis.selectedModel == .bezier ? track.bezier.value(at: time)
            : track.specimenProgress(at: time, padAspectRatio: analysis.timing.padAspectRatio)
    }

    private func playbackKeyframes(for analysis: MotionAnalysis) -> [Keyframe1D] {
        switch analysis.selectedModel {
        case .bounce where analysis.detectedKind == .bounce && analysis.fits.bounce.isFloorBounce:
            return analysis.fits.bounce.keyframes
        case .bounce, .keyframes:
            return analysis.fits.keyframes
        default:
            return []
        }
    }

    private func evalValue(analysis: MotionAnalysis, t: Double) -> Double {
        switch analysis.selectedModel {
        case .bezier:
            return analysis.fits.bezier.value(at: t)
        case .spring:
            return analysis.fits.spring.value(atMs: t * analysis.timing.scaledDurationMs)
        case .bounce, .keyframes:
            return CurveMath.evalKeyframes1D(t: t, keyframes: playbackKeyframes(for: analysis))
        case .raw:
            let points = analysis.rawCurve
            guard let last = points.last else { return t }
            guard let upper = points.firstIndex(where: { $0.t >= t }) else { return last.value }
            let b = points[upper]
            guard upper > 0 else { return b.value }
            let a = points[upper - 1]
            let fraction = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
            return a.value + (b.value - a.value) * fraction
        }
    }
}

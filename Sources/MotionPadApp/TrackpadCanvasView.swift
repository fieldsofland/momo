import SwiftUI
import MotionPadCore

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
    @ObservedObject var state: MotionPadState

    public init(state: MotionPadState) {
        self.state = state
    }

    public var body: some View {
        let finish = state.finish
        GeometryReader { geo in
            ZStack {
                // Matte etched trackpad glass
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: finish.trackpadGradient,
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                // Fine metallic/etched-glass grain texture (cached offscreen image)
                Image(nsImage: MetallicNoiseTexture.tileImage)
                    .resizable(resizingMode: .tile)
                    .opacity(finish.isLightFinish ? 0.05 : 0.032)
                    .blendMode(.overlay)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .allowsHitTesting(false)

                // Recessed bevel rim
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(finish.isLightFinish ? 0.22 : 0.58),
                                Color.black.opacity(finish.isLightFinish ? 0.08 : 0.18),
                                finish.specularTopHighlight.opacity(0.6)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.2
                    )

                if state.phase == .recording {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(finish.accentColor.opacity(0.65), lineWidth: 1.2)
                }

                // Canvas layer: live capture OR magic-morph curve refinement
                Canvas { ctx, size in
                    if state.phase == .recording || state.phase == .armed {
                        drawLiveCapture(ctx: &ctx, size: size, finish: finish)
                    } else if state.phase == .confirmed {
                        drawMagicMorphCurve(ctx: &ctx, size: size, finish: finish)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

                // Contextual visual specimen blooming smoothly in the center once the curve refines!
                if state.phase == .confirmed, let analysis = state.currentAnalysis {
                    contextualSpecimen(analysis: analysis, size: geo.size, finish: finish)
                        .opacity(state.specimenRevealProgress)
                        .scaleEffect(0.88 + 0.12 * state.specimenRevealProgress)
                        .blur(radius: CGFloat((1.0 - state.specimenRevealProgress) * 3.0))
                        .allowsHitTesting(false)
                }

                // Quiet centered hint only while armed & idle
                if state.phase == .armed && state.activeTouches.isEmpty {
                    Text(state.waitingForFingerLift
                         ? "Lift finger"
                         : (state.isHandsFreeLocked ? "Locked  /  Move fingers" : "Draw motion"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(finish.primaryInk.opacity(0.42))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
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

    // MARK: - Live Touch Capture

    private func drawLiveCapture(ctx: inout GraphicsContext, size: CGSize, finish: MacBookFinish) {
        let sortedIds = state.liveTrails.keys.sorted()
        for (colorIdx, fingerId) in sortedIds.enumerated() {
            guard let samples = state.liveTrails[fingerId], samples.count >= 2 else { continue }
            let col = FingerPalette.color(for: colorIdx)
            var trail = Path()
            for (i, s) in samples.enumerated() {
                let pt = CGPoint(x: s.x * size.width, y: s.y * size.height)
                if i == 0 { trail.move(to: pt) } else { trail.addLine(to: pt) }
            }
            ctx.stroke(trail, with: .color(col.opacity(0.75)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        }

        if state.activeTouches.count == 2 {
            let a = state.activeTouches[0]
            let b = state.activeTouches[1]
            let pa = CGPoint(x: a.x * size.width, y: a.y * size.height)
            let pb = CGPoint(x: b.x * size.width, y: b.y * size.height)
            let mid = CGPoint(x: (pa.x + pb.x) * 0.5, y: (pa.y + pb.y) * 0.5)
            let radius = hypot(pb.x - pa.x, pb.y - pa.y) * 0.5

            var span = Path()
            span.move(to: pa)
            span.addLine(to: pb)
            ctx.stroke(span, with: .color(finish.primaryInk.opacity(0.28)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

            let ring = Path(ellipseIn: CGRect(x: mid.x - radius, y: mid.y - radius, width: radius * 2, height: radius * 2))
            ctx.stroke(ring, with: .color(finish.primaryInk.opacity(0.14)), lineWidth: 1)

            let anchor = Path(ellipseIn: CGRect(x: mid.x - 3.5, y: mid.y - 3.5, width: 7, height: 7))
            ctx.fill(anchor, with: .color(finish.primaryInk.opacity(0.8)))
        }

        for (idx, touch) in state.activeTouches.enumerated() {
            let colorIdx = sortedIds.firstIndex(of: touch.id) ?? idx
            let col = FingerPalette.color(for: colorIdx)
            let pt = CGPoint(x: touch.x * size.width, y: touch.y * size.height)
            let halo = Path(ellipseIn: CGRect(x: pt.x - 13, y: pt.y - 13, width: 26, height: 26))
            ctx.fill(halo, with: .color(col.opacity(0.18)))
            let dot = Path(ellipseIn: CGRect(x: pt.x - 5.5, y: pt.y - 5.5, width: 11, height: 11))
            ctx.fill(dot, with: .color(col))
        }
    }

    // MARK: - Phase 1: Magic Morph (Raw Stroke -> Silky Refined Curve / 2D Loop)

    private func drawMagicMorphCurve(ctx: inout GraphicsContext, size: CGSize, finish: MacBookFinish) {
        guard let analysis = state.currentAnalysis else { return }
        let morph = state.refineMorphProgress
        // Curve glows brightly during the morph, then settles gently into a crisp background guide behind the specimen
        let guideOpacity = 0.85 - 0.56 * state.specimenRevealProgress

        if analysis.detectedKind == .path, let pathFit = analysis.fits.path,
           pathFit.sampledPoints.count >= 2, pathFit.rawPoints.count == pathFit.sampledPoints.count {
            // Morph raw shaky 2D stroke -> silky smoothed 2D loop in-place!
            var morphed = Path()
            for i in 0..<pathFit.sampledPoints.count {
                let raw = pathFit.rawPoints[i]
                let smooth = pathFit.sampledPoints[i]
                let x = (raw.x + (smooth.x - raw.x) * morph) * size.width
                let y = (raw.y + (smooth.y - raw.y) * morph) * size.height
                let pt = CGPoint(x: x, y: y)
                if i == 0 { morphed.move(to: pt) } else { morphed.addLine(to: pt) }
            }
            ctx.stroke(
                morphed,
                with: .color(finish.primaryInk.opacity(guideOpacity)),
                style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
            )

            // Luminous magic-refine pulse sweeping along the path during morph
            if morph < 0.99 {
                let pulseIdx = min(pathFit.sampledPoints.count - 1, max(0, Int(round(morph * Double(pathFit.sampledPoints.count - 1)))))
                let s = pathFit.sampledPoints[pulseIdx]
                let pt = CGPoint(x: s.x * size.width, y: s.y * size.height)
                let glow = Path(ellipseIn: CGRect(x: pt.x - 16, y: pt.y - 16, width: 32, height: 32))
                ctx.fill(glow, with: .color(finish.accentColor.opacity(0.32 * (1.0 - morph))))
            }
            return
        }

        if analysis.detectedKind == .rotation || analysis.detectedKind == .scale || analysis.detectedKind == .transform {
            // Draw delicate radial calibration ring centered on the glass
            let cx = size.width * 0.5
            let cy = size.height * 0.48
            let r: CGFloat = 52
            let ring = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            ctx.stroke(ring, with: .color(finish.primaryInk.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            return
        }

        // 1D Curve morph (Easing, Spring, Bounce): morph raw 1D finger values -> refined tangential curve / bounce keyframes
        let padX: CGFloat = 34
        let padY: CGFloat = 32
        let w = size.width - padX * 2
        let h = size.height - padY * 2 - 14

        let count = max(2, analysis.rawCurve.count)
        var rawVals: [Double] = []
        var fitVals: [Double] = []
        for i in 0..<count {
            let pt = analysis.rawCurve[i]
            rawVals.append(pt.value)
            fitVals.append(evalValue(analysis: analysis, t: pt.t))
        }
        let allV = rawVals + fitVals
        let minV = min(-0.05, (allV.min() ?? 0.0) - 0.05)
        let maxV = max(1.08, (allV.max() ?? 1.0) + 0.05)
        let spanV = max(0.2, maxV - minV)

        func pt(t: Double, v: Double) -> CGPoint {
            CGPoint(x: padX + CGFloat(t) * w, y: padY + CGFloat(1.0 - (v - minV) / spanV) * h)
        }

        var morphed = Path()
        for i in 0..<count {
            let t = analysis.rawCurve[i].t
            let v = rawVals[i] + (fitVals[i] - rawVals[i]) * morph
            let p = pt(t: t, v: v)
            if i == 0 { morphed.move(to: p) } else { morphed.addLine(to: p) }
        }
        ctx.stroke(
            morphed,
            with: .color(finish.primaryInk.opacity(guideOpacity)),
            style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
        )

        // Luminous refinement spark sweeping cleanly along the curve as it locks in
        if morph < 0.99 {
            let idx = min(count - 1, max(0, Int(round(morph * Double(count - 1)))))
            let t = analysis.rawCurve[idx].t
            let p = pt(t: t, v: fitVals[idx])
            let glow = Path(ellipseIn: CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32))
            ctx.fill(glow, with: .color(finish.accentColor.opacity(0.36 * (1.0 - morph))))
            let core = Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
            ctx.fill(core, with: .color(finish.accentColor))
        }
    }

    // MARK: - Phase 2: Contextual Visual Specimens in the Center of the Trackpad

    @ViewBuilder
    private func contextualSpecimen(analysis: MotionAnalysis, size: CGSize, finish: MacBookFinish) -> some View {
        let t = state.replayProgress

        switch analysis.detectedKind {
        case .path:
            // Floating Mini Modal gliding along your EXACT smoothed 2D loop / arc with captured velocity!
            if let pathFit = analysis.fits.path, pathFit.sampledPoints.count >= 2 {
                let pts = pathFit.sampledPoints
                let fIdx = t * Double(pts.count - 1)
                let i0 = min(pts.count - 1, max(0, Int(floor(fIdx))))
                let i1 = min(pts.count - 1, i0 + 1)
                let frac = fIdx - Double(i0)
                let x = (pts[i0].x + (pts[i1].x - pts[i0].x) * frac) * size.width
                let y = (pts[i0].y + (pts[i1].y - pts[i0].y) * frac) * size.height
                let vx = pts[i1].x - pts[i0].x
                let subtleTilt = max(-10.0, min(10.0, vx * 120.0))

                miniModalCard(finish: finish)
                    .rotationEffect(.degrees(subtleTilt))
                    .position(x: x, y: y)
            }

        case .easing:
            // Crisp Mini Modal sliding horizontally along your tangential easing curve
            let val = evalValue(analysis: analysis, t: t)
            let travel = size.width * 0.44
            let xOff = -travel * 0.5 + val * travel
            miniModalCard(finish: finish)
                .offset(x: xOff, y: -4)

        case .spring:
            // Modal Sheet springing smoothly up into place with physical overshoot
            let val = evalValue(analysis: analysis, t: t)
            let yOff = (1.0 - val) * 48.0 - 4.0
            miniSheetCard(finish: finish)
                .offset(y: yOff)

        case .bounce:
            let val = evalValue(analysis: analysis, t: t)
            if analysis.fits.bounce.isFloorBounce {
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
                let kfVals = analysis.fits.bounce.keyframes.map(\.value) + [0.0, 1.0]
                let lo = kfVals.min() ?? 0.0
                let hi = max(lo + 0.2, kfVals.max() ?? 1.0)
                let norm = (val - lo) / (hi - lo)
                let bottomY: CGFloat = 42
                let topY: CGFloat = -42
                let yOff = bottomY - CGFloat(norm) * (bottomY - topY)

                miniSheetCard(finish: finish)
                    .offset(y: yOff)
            }

        case .rotation:
            // Rotating card pivoting cleanly around the normalized 2-finger midpoint
            if let tf = analysis.fits.transform, !tf.sampled.isEmpty {
                let idx = min(tf.sampled.count - 1, max(0, Int(round(t * Double(tf.sampled.count - 1)))))
                let rot = tf.sampled[idx].rotationDeg
                miniDialCard(finish: finish, angleDeg: rot)
                    .offset(y: -4)
            }

        case .scale:
            // Scaling frame expanding/contracting around the midpoint
            if let tf = analysis.fits.transform, !tf.sampled.isEmpty {
                let idx = min(tf.sampled.count - 1, max(0, Int(round(t * Double(tf.sampled.count - 1)))))
                let sc = max(0.45, min(1.85, tf.sampled[idx].scale))
                miniModalCard(finish: finish)
                    .scaleEffect(sc)
                    .offset(y: -4)
            }

        case .transform:
            // Combined Pinch Scale + Rotation specimen
            if let tf = analysis.fits.transform, !tf.sampled.isEmpty {
                let idx = min(tf.sampled.count - 1, max(0, Int(round(t * Double(tf.sampled.count - 1)))))
                let kf = tf.sampled[idx]
                miniDialCard(finish: finish, angleDeg: kf.rotationDeg)
                    .scaleEffect(max(0.45, min(1.85, kf.scale)))
                    .offset(y: -4)
            }

        case .multi:
            // Synchronized stacked cards cascading in with exact finger-drum stagger timing
            if let multi = analysis.fits.multi, !multi.tracks.isEmpty {
                let totalMs = max(1.0, analysis.timing.scaledDurationMs)
                let nowMs = t * totalMs
                VStack(spacing: 6) {
                    ForEach(Array(multi.tracks.prefix(4).enumerated()), id: \.offset) { idx, tr in
                        let localT = max(0.0, min(1.0, (nowMs - tr.onsetMs) / max(1.0, tr.durationMs)))
                        let eased = CurveMath.evalCubicBezier(x: localT, x1: tr.bezier.x1, y1: tr.bezier.y1, x2: tr.bezier.x2, y2: tr.bezier.y2)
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
                        .offset(x: (eased - 0.5) * 64)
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

    private func miniDialCard(finish: MacBookFinish, angleDeg: Double) -> some View {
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
            .rotationEffect(.degrees(angleDeg))
            .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 4)
    }

    private func specimenFill(finish: MacBookFinish) -> Color {
        finish.isLightFinish
            ? Color.white.opacity(0.86)
            : Color.white.opacity(0.14)
    }

    private func evalValue(analysis: MotionAnalysis, t: Double) -> Double {
        switch analysis.selectedModel {
        case .bezier:
            let b = analysis.fits.bezier
            return CurveMath.evalCubicBezier(x: t, x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
        case .spring:
            let s = analysis.fits.spring
            return CurveMath.evalSpring(tSec: t * (analysis.timing.scaledDurationMs / 1000.0), mass: s.mass, stiffness: s.stiffness, damping: s.damping, initialVelocity: s.initialVelocity)
        case .bounce, .keyframes:
            return CurveMath.evalKeyframes1D(t: t, keyframes: analysis.fits.bounce.keyframes)
        case .raw:
            guard !analysis.rawCurve.isEmpty else { return t }
            let idx = min(analysis.rawCurve.count - 1, max(0, Int(round(t * Double(analysis.rawCurve.count - 1)))))
            return analysis.rawCurve[idx].value
        }
    }
}

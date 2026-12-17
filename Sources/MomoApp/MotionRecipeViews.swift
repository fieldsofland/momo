import SwiftUI
import AppKit
import MomoCore

// MARK: - Live Programmatic Hover Preview Stage (Zero Video, Real Curve Math)

/// Miniature 60fps programmatic motion preview driven by the recipe's exact easing curve,
/// stagger delay, travel offset, opacity, scale, blur, and clip mask.
struct MotionRecipePreviewStage: View {
    let recipe: MotionRecipe
    let finish: MacBookFinish
    /// When `isAnimating` is true (on hover or in the editor), loops cleanly at 60fps.
    /// When `forcedPhase` is supplied (e.g. deterministic Retina snapshots), renders at that exact moment in `[0, 1]`.
    var isAnimating: Bool = true
    var forcedPhase: Double? = nil

    @State private var startDate = Date()

    var body: some View {
        ZStack {
            // Subtle recessed stage backdrop inside the etched glass tray
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(finish.isLightFinish ? Color.black.opacity(0.045) : Color.black.opacity(0.28))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(finish.subtleBorder.opacity(0.65), lineWidth: 0.5)
                )

            Group {
                if let forcedPhase {
                    stageContent(elapsedMs: forcedPhase * recipe.totalCycleMs)
                } else if isAnimating {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                        let activeMs = max(160.0, recipe.totalCycleMs)
                        let elapsed = context.date.timeIntervalSince(startDate) * 1000.0

                        if recipe.kind == .exit {
                            // Resting hold -> graceful exit -> quiet empty pause -> soft fade back in
                            let restMs = 780.0
                            let emptyMs = 680.0
                            let resetFadeMs = 220.0
                            let periodMs = restMs + activeMs + emptyMs + resetFadeMs
                            let modMs = elapsed.truncatingRemainder(dividingBy: periodMs)
                            if modMs < restMs {
                                stageContent(elapsedMs: 0)
                            } else if modMs < restMs + activeMs {
                                stageContent(elapsedMs: modMs - restMs)
                            } else if modMs < restMs + activeMs + emptyMs {
                                stageContent(elapsedMs: activeMs)
                                    .opacity(0)
                            } else {
                                let u = (modMs - (restMs + activeMs + emptyMs)) / resetFadeMs
                                let fade = CurveMath.evalCubicBezier(x: u, x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0)
                                stageContent(elapsedMs: 0)
                                    .opacity(fade)
                            }
                        } else {
                            // Entrance plays -> calm 1.35s settled pause -> soft 200ms fade out -> 260ms breath -> repeat
                            let holdMs = 1350.0
                            let fadeOutMs = 200.0
                            let breathMs = 260.0
                            let periodMs = activeMs + holdMs + fadeOutMs + breathMs
                            let modMs = elapsed.truncatingRemainder(dividingBy: periodMs)
                            if modMs <= activeMs + holdMs {
                                stageContent(elapsedMs: min(activeMs, modMs))
                            } else if modMs <= activeMs + holdMs + fadeOutMs {
                                let u = (modMs - (activeMs + holdMs)) / fadeOutMs
                                let fade = 1.0 - CurveMath.evalCubicBezier(x: u, x1: 0.4, y1: 0.0, x2: 1.0, y2: 1.0)
                                stageContent(elapsedMs: activeMs)
                                    .opacity(max(0, fade))
                            } else {
                                stageContent(elapsedMs: 0)
                                    .opacity(0)
                            }
                        }
                    }
                } else {
                    // Resting calm state: show final settled composition
                    stageContent(elapsedMs: recipe.kind == .exit ? 0 : recipe.totalCycleMs)
                }
            }
            .id(recipe.id)
            .transition(.opacity)
            .animation(MotionCurves.contentReveal, value: recipe.id)
        }
        .onChange(of: recipe.id) { _, _ in
            startDate = Date()
        }
        .onChange(of: isAnimating) { _, animating in
            if animating { startDate = Date() }
        }
    }

    @ViewBuilder
    private func stageContent(elapsedMs: Double) -> some View {
        switch recipe.kind {
        case .stagger:
            staggerPreview(elapsedMs: elapsedMs)
        case .textReveal:
            textRevealPreview(elapsedMs: elapsedMs)
        case .entrance:
            cardMovePreview(elapsedMs: elapsedMs, isExit: false)
        case .exit:
            cardMovePreview(elapsedMs: elapsedMs, isExit: true)
        case .sheet:
            sheetPreview(elapsedMs: elapsedMs)
        case .pop:
            popPreview(elapsedMs: elapsedMs)
        }
    }

    private func itemProgress(index: Int, elapsedMs: Double) -> Double {
        let step = recipe.staggerMs ?? 0
        let localMs = elapsedMs - Double(index) * step
        guard localMs > 0 else { return 0 }
        let u = min(1.0, localMs / max(40.0, recipe.durationMs))
        return recipe.evaluate(at: u)
    }

    private func scaledOffset(_ p: Double, isExit: Bool, cap: Double) -> CGSize {
        let dist = min(cap, recipe.offsetPx * 0.55)
        let vec = recipe.direction.offsetVector(distance: dist)
        let factor = isExit ? p : (1.0 - p)
        return CGSize(width: vec.dx * factor, height: vec.dy * factor)
    }

    private func staggerPreview(elapsedMs: Double) -> some View {
        let count = recipe.previewItemCount
        let widths: [CGFloat] = [118, 102, 112, 86, 98]
        return VStack(alignment: .leading, spacing: 4.5) {
            ForEach(0..<count, id: \.self) { idx in
                let p = itemProgress(index: idx, elapsedMs: elapsedMs)
                let off = scaledOffset(p, isExit: false, cap: 15)
                let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
                let sc = recipe.fromScale + (recipe.toScale - recipe.fromScale) * p
                let blur = (recipe.blurPx ?? 0) * (1.0 - p) * 0.45

                HStack(spacing: 5) {
                    Circle()
                        .fill(finish.primaryInk.opacity(0.42))
                        .frame(width: 4.5, height: 4.5)
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(finish.primaryInk.opacity(idx == 0 ? 0.80 : 0.48))
                        .frame(width: widths[idx % widths.count], height: 5.5)
                }
                .scaleEffect(CGFloat(sc))
                .offset(off)
                .opacity(max(0, min(1, op)))
                .blur(radius: CGFloat(max(0, blur)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func textRevealPreview(elapsedMs: Double) -> some View {
        let lines = ["Crafted Motion", "Measured Timing", "Zero Friction"]
        let count = min(lines.count, max(2, recipe.previewItemCount))
        return VStack(alignment: .leading, spacing: 2.5) {
            ForEach(0..<count, id: \.self) { idx in
                let p = itemProgress(index: idx, elapsedMs: elapsedMs)
                let off = scaledOffset(p, isExit: false, cap: 14)
                let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
                let blur = (recipe.blurPx ?? 0) * (1.0 - p) * 0.55

                let textRow = Text(lines[idx])
                    .font(.system(size: idx == 0 ? 10.5 : 9.5, weight: idx == 0 ? .semibold : .regular))
                    .foregroundStyle(idx == 0 ? finish.primaryInk.opacity(0.92) : finish.secondaryInk.opacity(0.82))
                    .offset(off)
                    .opacity(max(0, min(1, op)))
                    .blur(radius: CGFloat(max(0, blur)))

                if recipe.clippedMask {
                    textRow
                        .frame(height: 13, alignment: .leading)
                        .clipped()
                } else {
                    textRow
                        .frame(height: 13, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cardMovePreview(elapsedMs: Double, isExit: Bool) -> some View {
        let p = itemProgress(index: 0, elapsedMs: elapsedMs)
        let off = scaledOffset(p, isExit: isExit, cap: 18)
        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
        let sc = recipe.fromScale + (recipe.toScale - recipe.fromScale) * p
        let blur = (recipe.blurPx ?? 0) * (isExit ? p : (1.0 - p)) * 0.45

        return ZStack {
            // Subtle resting target outline so travel reads crisply
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(finish.primaryInk.opacity(0.11), style: StrokeStyle(lineWidth: 0.75, dash: [2.5, 2.5]))
                .frame(width: 82, height: 32)

            miniCardSurface
                .frame(width: 82, height: 32)
                .scaleEffect(CGFloat(sc))
                .offset(off)
                .opacity(max(0, min(1, op)))
                .blur(radius: CGFloat(max(0, blur)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sheetPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, elapsedMs: elapsedMs)
        let travel = min(28.0, max(16.0, recipe.offsetPx * 0.7))
        let yOff = travel * (1.0 - p)
        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p

        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(finish.primaryInk.opacity(0.16), lineWidth: 0.75)
                .frame(width: 78, height: 42)

            VStack(spacing: 4) {
                Capsule()
                    .fill(finish.primaryInk.opacity(0.38))
                    .frame(width: 16, height: 2)
                    .padding(.top, 4)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.28))
                    .frame(width: 44, height: 4)
                Spacer(minLength: 0)
            }
            .frame(width: 74, height: 26)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 6, style: .continuous)
                    .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.14 : 0.18))
                    .overlay(
                        UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 6, style: .continuous)
                            .strokeBorder(finish.primaryInk.opacity(0.28), lineWidth: 0.6)
                    )
            )
            .offset(y: CGFloat(yOff))
            .opacity(max(0, min(1, op)))
            .padding(.bottom, 2)
        }
        .frame(width: 78, height: 42)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func popPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, elapsedMs: elapsedMs)
        let sc = recipe.fromScale + (recipe.toScale - recipe.fromScale) * p
        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
        let blur = (recipe.blurPx ?? 0) * (1.0 - p) * 0.45

        return ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(finish.primaryInk.opacity(0.11), style: StrokeStyle(lineWidth: 0.75, dash: [2.5, 2.5]))
                .frame(width: 68, height: 32)

            miniCardSurface
                .frame(width: 68, height: 32)
                .scaleEffect(CGFloat(sc))
                .opacity(max(0, min(1, op)))
                .blur(radius: CGFloat(max(0, blur)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var miniCardSurface: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(finish.primaryInk.opacity(0.32))
                .frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 3.5) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.76))
                    .frame(width: 34, height: 3.5)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.34))
                    .frame(width: 22, height: 3)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.11 : 0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.24), lineWidth: 0.65)
                )
        )
    }
}

// MARK: - Crisp 24x14 Row Glyph for Each Motion Kind

struct MotionRecipeGlyph: View {
    let kind: MotionRecipeKind
    let finish: MacBookFinish
    let highlighted: Bool

    var body: some View {
        Canvas { ctx, sz in
            let ink = highlighted ? finish.accentColor : finish.primaryInk.opacity(0.54)
            let muted = highlighted ? finish.accentColor.opacity(0.45) : finish.primaryInk.opacity(0.26)
            let stroke = StrokeStyle(lineWidth: highlighted ? 1.55 : 1.35, lineCap: .round, lineJoin: .round)

            switch kind {
            case .stagger:
                // Three ascending staggered bars
                let ys: [CGFloat] = [3.0, 7.0, 11.0]
                let xs: [(CGFloat, CGFloat)] = [(2.0, 14.0), (5.5, 18.0), (9.0, 22.0)]
                for i in 0..<3 {
                    var p = Path()
                    p.move(to: CGPoint(x: xs[i].0, y: ys[i]))
                    p.addLine(to: CGPoint(x: xs[i].1, y: ys[i]))
                    ctx.stroke(p, with: .color(i == 0 ? ink : (i == 1 ? ink.opacity(0.75) : muted)), style: stroke)
                }
            case .textReveal:
                // Masked baseline + rising text strokes
                var base = Path()
                base.move(to: CGPoint(x: 2, y: 11.5))
                base.addLine(to: CGPoint(x: 22, y: 11.5))
                ctx.stroke(base, with: .color(muted), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))

                var l1 = Path()
                l1.move(to: CGPoint(x: 4, y: 4.0)); l1.addLine(to: CGPoint(x: 18, y: 4.0))
                var l2 = Path()
                l2.move(to: CGPoint(x: 4, y: 8.0)); l2.addLine(to: CGPoint(x: 14, y: 8.0))
                ctx.stroke(l1, with: .color(ink), style: stroke)
                ctx.stroke(l2, with: .color(ink.opacity(0.72)), style: stroke)
            case .entrance:
                // Upward slide arrow + settling bar
                var top = Path()
                top.move(to: CGPoint(x: 4, y: 3.5)); top.addLine(to: CGPoint(x: 20, y: 3.5))
                ctx.stroke(top, with: .color(ink), style: stroke)
                var arrow = Path()
                arrow.move(to: CGPoint(x: 12, y: 12.0)); arrow.addLine(to: CGPoint(x: 12, y: 6.2))
                arrow.move(to: CGPoint(x: 9.2, y: 8.8)); arrow.addLine(to: CGPoint(x: 12, y: 6.2)); arrow.addLine(to: CGPoint(x: 14.8, y: 8.8))
                ctx.stroke(arrow, with: .color(muted), style: stroke)
            case .exit:
                // Downward fade arrow
                var top = Path()
                top.move(to: CGPoint(x: 4, y: 3.0)); top.addLine(to: CGPoint(x: 20, y: 3.0))
                ctx.stroke(top, with: .color(muted), style: stroke)
                var arrow = Path()
                arrow.move(to: CGPoint(x: 12, y: 5.5)); arrow.addLine(to: CGPoint(x: 12, y: 11.5))
                arrow.move(to: CGPoint(x: 9.2, y: 9.0)); arrow.addLine(to: CGPoint(x: 12, y: 11.5)); arrow.addLine(to: CGPoint(x: 14.8, y: 9.0))
                ctx.stroke(arrow, with: .color(ink), style: stroke)
            case .sheet:
                // Frame + rising bottom sheet
                let outer = RoundedRectangle(cornerRadius: 2.5).path(in: CGRect(x: 4, y: 1.5, width: 16, height: 11))
                ctx.stroke(outer, with: .color(muted), style: StrokeStyle(lineWidth: 1.0))
                let inner = RoundedRectangle(cornerRadius: 1.5).path(in: CGRect(x: 6, y: 6.0, width: 12, height: 6.2))
                ctx.fill(inner, with: .color(ink.opacity(0.28)))
                ctx.stroke(inner, with: .color(ink), style: StrokeStyle(lineWidth: 1.15))
            case .pop:
                // Concentric scale-in square
                let outer = RoundedRectangle(cornerRadius: 3).path(in: CGRect(x: 5.5, y: 1.8, width: 13, height: 10.4))
                let inner = RoundedRectangle(cornerRadius: 1.5).path(in: CGRect(x: 9.0, y: 4.5, width: 6, height: 5))
                ctx.stroke(outer, with: .color(ink), style: stroke)
                ctx.stroke(inner, with: .color(muted), style: StrokeStyle(lineWidth: 1.0))
            }
        }
    }
}

// MARK: - Motion Recipe Editor Model & View

@MainActor
public final class MotionRecipeEditorModel: ObservableObject {
    @Published public var editingId: String? = nil
    @Published public var name: String = ""
    @Published public var kind: MotionRecipeKind = .stagger
    @Published public var direction: MotionRecipeDirection = .up
    @Published public var curveName: String = "Dease 2"
    @Published public var bezier: BezierFit = BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0)
    @Published public var spring: SpringFit? = nil
    @Published public var durationMs: Double = 360
    @Published public var staggerMs: Double = 100
    @Published public var offsetPx: Double = 24
    @Published public var blurPx: Double = 0
    @Published public var fromScale: Double = 1.0
    @Published public var clippedMask: Bool = false
    @Published public var saveError: String? = nil

    public var isEditingExisting: Bool { editingId != nil }

    public var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func begin(editing recipe: MotionRecipe?, availableCurves: [MotionPreset]) {
        saveError = nil
        if let recipe {
            editingId = recipe.id
            name = recipe.name
            kind = recipe.kind
            direction = recipe.direction
            curveName = recipe.curveName
            bezier = recipe.bezier ?? BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, rmse: 0, rSquared: 1.0)
            spring = recipe.spring
            durationMs = recipe.durationMs
            staggerMs = recipe.staggerMs ?? (recipe.kind == .stagger ? 100 : (recipe.kind == .textReveal ? 50 : 0))
            offsetPx = recipe.offsetPx
            blurPx = recipe.blurPx ?? 0
            fromScale = recipe.kind == .exit ? recipe.toScale : recipe.fromScale
            clippedMask = recipe.clippedMask
        } else {
            editingId = nil
            name = "Custom Stagger"
            kind = .stagger
            direction = .up
            if let firstCurve = availableCurves.first(where: { $0.bezier != nil }) {
                curveName = firstCurve.name
                bezier = firstCurve.bezier!
                spring = nil
            } else {
                curveName = "Dease 2"
                bezier = BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0)
                spring = nil
            }
            durationMs = 360
            staggerMs = 100
            offsetPx = 24
            blurPx = 0
            fromScale = 1.0
            clippedMask = false
        }
    }

    public func selectCurve(_ preset: MotionPreset) {
        curveName = preset.name
        if let b = preset.bezier {
            bezier = b
            spring = nil
        } else if let s = preset.spring {
            spring = s
        }
    }

    public func selectKind(_ newKind: MotionRecipeKind) {
        kind = newKind
        switch newKind {
        case .stagger:
            if staggerMs <= 0 { staggerMs = 100 }
            if offsetPx <= 0 { offsetPx = 24 }
            direction = .up
            fromScale = 1.0
        case .textReveal:
            if staggerMs <= 0 { staggerMs = 55 }
            if offsetPx <= 0 { offsetPx = 16 }
            direction = .up
            clippedMask = true
            fromScale = 1.0
        case .entrance:
            staggerMs = 0
            if offsetPx <= 0 { offsetPx = 20 }
            direction = .up
            fromScale = 1.0
        case .exit:
            staggerMs = 0
            if offsetPx <= 0 { offsetPx = 12 }
            direction = .down
            durationMs = min(durationMs, 220)
            fromScale = 0.98
        case .sheet:
            staggerMs = 0
            offsetPx = 36
            direction = .up
            clippedMask = true
            fromScale = 1.0
        case .pop:
            staggerMs = 0
            offsetPx = 0
            direction = .none
            fromScale = 0.94
        }
    }

    public func makeRecipe() -> MotionRecipe {
        let isMulti = (kind == .stagger || kind == .textReveal)
        let isExit = (kind == .exit)
        return MotionRecipe(
            id: editingId ?? "",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            direction: direction,
            curveName: curveName,
            bezier: spring == nil ? bezier : nil,
            spring: spring,
            durationMs: durationMs,
            staggerMs: isMulti && staggerMs > 0 ? staggerMs : nil,
            itemCount: kind == .stagger ? 4 : (kind == .textReveal ? 3 : 1),
            offsetPx: offsetPx,
            fromOpacity: isExit ? 1 : 0,
            toOpacity: isExit ? 0 : 1,
            fromScale: isExit ? 1.0 : fromScale,
            toScale: isExit ? fromScale : 1.0,
            blurPx: blurPx > 0.5 ? blurPx : nil,
            clippedMask: clippedMask
        )
    }
}

struct MotionRecipeEditorView: View {
    @ObservedObject var state: MomoState
    @ObservedObject var model: MotionRecipeEditorModel
    @Namespace private var kindNamespace

    private var finish: MacBookFinish { state.finish }

    var body: some View {
        let previewRecipe = model.makeRecipe()
        VStack(spacing: 0) {
            // Header: Kind pills + Collapse
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    ForEach(MotionRecipeKind.allCases, id: \.self) { k in
                        let selected = model.kind == k
                        Button {
                            model.selectKind(k)
                        } label: {
                            Text(k.shortLabel)
                                .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? finish.primaryInk : finish.secondaryInk)
                                .padding(.horizontal, 7)
                                .frame(height: 20)
                                .background {
                                    if selected {
                                        KeycapFace(finish: finish, cornerRadius: 5.5)
                                            .matchedGeometryEffect(id: "recipeKind", in: kindNamespace)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(RecessedWell(finish: finish))
                .frame(height: 26)

                Spacer()

                Button {
                    state.closeRecipeEditor()
                } label: {
                    HugeIcon(.collapse, size: 10.5, lineWidth: 2.0)
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
                .help("Back to Motion")
            }
            .padding(.horizontal, 13)
            .padding(.top, 9)
            .padding(.bottom, 7)

            // Live 60fps programmatic preview stage inside etched glass
            ZStack {
                EtchedGlassSurface(finish: finish, cornerRadius: 12)
                MotionRecipePreviewStage(
                    recipe: previewRecipe,
                    finish: finish,
                    isAnimating: true,
                    forcedPhase: state.forcedRecipePreviewPhase
                )
                .padding(7)
            }
            .frame(height: 112)
            .padding(.horizontal, 7)

            // Curve selector + direction/mask row
            HStack(spacing: 6) {
                ZStack {
                    RecessedWell(finish: finish, cornerRadius: 6.5)
                    Menu {
                        ForEach(state.presets) { preset in
                            Button(preset.name) {
                                model.selectCurve(preset)
                            }
                        }
                    } label: {
                        Text(model.curveName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(finish.primaryInk)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                    }
                    .menuStyle(.borderlessButton)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 26)

                // Direction selector
                HStack(spacing: 1) {
                    ForEach(MotionRecipeDirection.allCases, id: \.self) { dir in
                        let sel = model.direction == dir
                        Button {
                            model.direction = dir
                        } label: {
                            Text(directionSymbol(dir))
                                .font(.system(size: 10, weight: sel ? .bold : .medium))
                                .foregroundStyle(sel ? finish.primaryInk : finish.secondaryInk)
                                .frame(width: 22, height: 20)
                                .background {
                                    if sel {
                                        KeycapFace(finish: finish, cornerRadius: 4.5)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Direction: \(dir.label)")
                    }
                }
                .padding(2)
                .background(RecessedWell(finish: finish, cornerRadius: 6.5))

                Button {
                    model.clippedMask.toggle()
                } label: {
                    Text("Mask")
                        .font(.system(size: 10, weight: model.clippedMask ? .semibold : .medium))
                        .foregroundStyle(model.clippedMask ? finish.accentColor : finish.secondaryInk)
                        .padding(.horizontal, 7)
                        .frame(height: 24)
                        .background(
                            RecessedWell(
                                finish: finish,
                                cornerRadius: 6.5,
                                highlight: model.clippedMask ? finish.accentColor : nil
                            )
                        )
                }
                .buttonStyle(.plain)
                .help("Clip Inside Mask")
            }
            .padding(.horizontal, 13)
            .padding(.top, 8)

            // Figma-style scrubbable numeric controls (Duration, Stagger, Offset, Blur)
            HStack(spacing: 5) {
                NumericField(
                    label: "Duration in Milliseconds",
                    icon: .duration,
                    value: model.durationMs,
                    range: 60...2400,
                    step: 10,
                    scrubSensitivity: 2.0,
                    fineSensitivity: 0.5,
                    coarseStep: 50,
                    decimals: 0...0,
                    suffix: "ms",
                    finish: finish,
                    onPaste: { _ in false },
                    onChange: { model.durationMs = $0 }
                )

                if model.kind == .stagger || model.kind == .textReveal {
                    NumericField(
                        label: "Stagger Delay in Milliseconds",
                        icon: .stagger,
                        value: model.staggerMs,
                        range: 0...600,
                        step: 5,
                        scrubSensitivity: 1.0,
                        fineSensitivity: 0.25,
                        coarseStep: 25,
                        decimals: 0...0,
                        suffix: "ms",
                        finish: finish,
                        onPaste: { _ in false },
                        onChange: { model.staggerMs = $0 }
                    )
                }

                NumericField(
                    label: "Offset Distance in Points",
                    icon: .offset,
                    value: model.offsetPx,
                    range: 0...120,
                    step: 1,
                    scrubSensitivity: 0.4,
                    fineSensitivity: 0.1,
                    coarseStep: 8,
                    decimals: 0...0,
                    suffix: "pt",
                    finish: finish,
                    onPaste: { _ in false },
                    onChange: { model.offsetPx = $0 }
                )

                NumericField(
                    label: "Blur Radius in Pixels",
                    icon: .blur,
                    value: model.blurPx,
                    range: 0...24,
                    step: 1,
                    scrubSensitivity: 0.15,
                    fineSensitivity: 0.05,
                    coarseStep: 2,
                    decimals: 0...0,
                    suffix: "px",
                    finish: finish,
                    onPaste: { _ in false },
                    onChange: { model.blurPx = $0 }
                )
            }
            .frame(height: 28)
            .padding(.horizontal, 13)
            .padding(.top, 7)

            Spacer(minLength: 4)

            // Footer: Name input + Cancel / Delete / Save
            HStack(spacing: 6) {
                TextField("Motion Name", text: $model.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(finish.primaryInk)
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(RecessedWell(finish: finish, cornerRadius: 6.5))

                if model.isEditingExisting, let editId = model.editingId {
                    Button {
                        if let existing = state.recipes.first(where: { $0.id == editId }) {
                            state.deleteRecipe(existing)
                            state.closeRecipeEditor()
                        }
                    } label: {
                        Text("Delete")
                            .foregroundStyle(Color.red.opacity(0.85))
                    }
                    .buttonStyle(MotionKeycapStyle(finish: finish))
                }

                Button("Cancel") {
                    state.closeRecipeEditor()
                }
                .buttonStyle(MotionKeycapStyle(finish: finish))

                Button("Save") {
                    state.saveRecipeEditor()
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, prominent: true))
                .disabled(!model.canSave)
            }
            .padding(.horizontal, 13)
            .padding(.bottom, 10)
        }
        .animation(MotionCurves.contentReveal, value: model.kind)
    }

    private func directionSymbol(_ dir: MotionRecipeDirection) -> String {
        switch dir {
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        case .none: return "○"
        }
    }
}

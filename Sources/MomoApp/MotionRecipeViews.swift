import SwiftUI
import AppKit
import MomoCore

// MARK: - Live Programmatic Preview Stage for All 9 Predetermined Animatable Elements

/// Miniature 60fps programmatic motion preview driven by the recipe's exact easing curve,
/// universal count-agnostic stagger formula, travel offset, opacity, scale, blur, and clip mask.
struct MotionRecipePreviewStage: View {
    let targetRecipe: MotionRecipe
    let finish: MacBookFinish
    var isAnimating: Bool = true
    var forcedPhase: Double? = nil

    @State private var displayedRecipe: MotionRecipe
    @State private var switchOpacity: Double = 1.0
    @State private var switchTask: Task<Void, Never>? = nil
    @State private var startDate = Date()

    init(
        recipe: MotionRecipe,
        finish: MacBookFinish,
        isAnimating: Bool = true,
        forcedPhase: Double? = nil
    ) {
        self.targetRecipe = recipe
        self.finish = finish
        self.isAnimating = isAnimating
        self.forcedPhase = forcedPhase
        self._displayedRecipe = State(initialValue: recipe)
    }

    private var recipe: MotionRecipe {
        forcedPhase != nil ? targetRecipe : displayedRecipe
    }

    private static func stageIdentity(for r: MotionRecipe) -> String {
        "\(r.id)|\(r.subject.rawValue)|\(r.role.rawValue)"
    }

    var body: some View {
        let current = recipe
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    finish.isLightFinish
                        ? Color.black.opacity(0.045)
                        : (finish.isFlatOLED ? Color.white.opacity(0.035) : Color.black.opacity(0.28))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(finish.subtleBorder.opacity(finish.isFlatOLED ? 0.85 : 0.65), lineWidth: 0.5)
                )

            Group {
                if let forcedPhase {
                    RecipeStageBody(
                        recipe: current,
                        finish: finish,
                        stageElapsedMs: forcedPhase * current.totalCycleMs,
                        opacity: 1.0
                    )
                    .equatable()
                } else if isAnimating {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                        let elapsed = max(0.0, context.date.timeIntervalSince(startDate) * 1000.0)
                        let sample = Self.loopSample(for: current, elapsedMs: elapsed)
                        RecipeStageBody(
                            recipe: current,
                            finish: finish,
                            stageElapsedMs: sample.stageElapsedMs,
                            opacity: sample.opacity
                        )
                        .equatable()
                    }
                } else {
                    // Resting calm state: show clean settled composition
                    let restMs: Double = (current.role == .exit || current.role == .emphasis) ? 0 : current.totalCycleMs
                    RecipeStageBody(
                        recipe: current,
                        finish: finish,
                        stageElapsedMs: restMs,
                        opacity: 1.0
                    )
                    .equatable()
                }
            }
            .opacity(forcedPhase != nil ? 1.0 : switchOpacity)
        }
        .onChange(of: targetRecipe) { _, next in
            guard forcedPhase == nil else {
                displayedRecipe = next
                return
            }
            if Self.stageIdentity(for: next) == Self.stageIdentity(for: displayedRecipe) {
                // Live parameter tweak inside the editor on the same specimen: update immediately in place
                displayedRecipe = next
                return
            }
            // Sequential fade-out before swapping and starting the next animation (no overlap)
            switchTask?.cancel()
            withAnimation(MotionCurves.contentExit) {
                switchOpacity = 0.0
            }
            switchTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 115_000_000)
                guard !Task.isCancelled else { return }
                displayedRecipe = next
                startDate = Date()
                withAnimation(MotionCurves.contentReveal) {
                    switchOpacity = 1.0
                }
            }
        }
        .onChange(of: isAnimating) { _, animating in
            if animating {
                startDate = Date()
            }
        }
        .onDisappear {
            switchTask?.cancel()
            switchTask = nil
        }
    }

    /// Computes `(stageElapsedMs, opacity)` for every motion role so EVERY animation smoothly
    /// fades out to 0 with a quiet breath before the next repetition begins.
    private static func loopSample(for recipe: MotionRecipe, elapsedMs: Double) -> (stageElapsedMs: Double, opacity: Double) {
        let activeMs = max(160.0, recipe.totalCycleMs)
        let fadeOutMs = 220.0
        let breathMs = 260.0
        let fadeInMs = 180.0

        func easeOut(_ u: Double) -> Double {
            max(0, min(1, CurveMath.evalCubicBezier(x: max(0, min(1, u)), x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0)))
        }
        func easeIn(_ u: Double) -> Double {
            max(0, min(1, CurveMath.evalCubicBezier(x: max(0, min(1, u)), x1: 0.4, y1: 0.0, x2: 1.0, y2: 1.0)))
        }

        switch recipe.role {
        case .entrance:
            // Entrance plays -> calm 1.35s settled hold -> smooth fade out -> quiet breath -> repeat
            let holdMs = 1350.0
            let periodMs = activeMs + holdMs + fadeOutMs + breathMs
            let modMs = elapsedMs.truncatingRemainder(dividingBy: periodMs)
            if modMs <= activeMs + holdMs {
                return (min(activeMs, modMs), 1.0)
            } else if modMs <= activeMs + holdMs + fadeOutMs {
                let u = (modMs - (activeMs + holdMs)) / fadeOutMs
                return (activeMs, 1.0 - easeIn(u))
            } else {
                return (0, 0.0)
            }

        case .exit:
            // Resting hold -> graceful exit -> smooth fade out of remaining frame -> empty breath -> soft fade back in
            let restMs = 740.0
            let exitBreathMs = 320.0
            let bodyMs = restMs + activeMs + fadeOutMs + exitBreathMs
            let repeatPeriodMs = fadeInMs + bodyMs
            let isFirstCycle = elapsedMs < bodyMs
            let localMs: Double
            if isFirstCycle {
                localMs = elapsedMs + fadeInMs
            } else {
                localMs = (elapsedMs - bodyMs).truncatingRemainder(dividingBy: repeatPeriodMs)
            }

            if localMs < fadeInMs {
                return (0, easeOut(localMs / fadeInMs))
            } else if localMs < fadeInMs + restMs {
                return (0, 1.0)
            } else if localMs < fadeInMs + restMs + activeMs {
                return (localMs - (fadeInMs + restMs), 1.0)
            } else if localMs < fadeInMs + restMs + activeMs + fadeOutMs {
                let u = (localMs - (fadeInMs + restMs + activeMs)) / fadeOutMs
                return (activeMs, 1.0 - easeIn(u))
            } else {
                return (0, 0.0)
            }

        case .emphasis, .transition:
            // Rest -> forward -> hold -> return -> settle -> smooth fade out -> quiet breath -> soft fade back in
            let leadMs = 260.0
            let holdMs = 460.0
            let settleMs = 620.0
            let bodyMs = leadMs + activeMs + holdMs + activeMs + settleMs + fadeOutMs + breathMs
            let repeatPeriodMs = fadeInMs + bodyMs
            let isFirstCycle = elapsedMs < bodyMs
            let localMs: Double
            if isFirstCycle {
                localMs = elapsedMs + fadeInMs
            } else {
                localMs = (elapsedMs - bodyMs).truncatingRemainder(dividingBy: repeatPeriodMs)
            }

            let t0 = fadeInMs
            let t1 = t0 + leadMs
            let t2 = t1 + activeMs
            let t3 = t2 + holdMs
            let t4 = t3 + activeMs
            let t5 = t4 + settleMs
            let t6 = t5 + fadeOutMs

            if localMs < t0 {
                return (0, easeOut(localMs / fadeInMs))
            } else if localMs < t1 {
                return (0, 1.0)
            } else if localMs < t2 {
                return (localMs - t1, 1.0)
            } else if localMs < t3 {
                return (activeMs, 1.0)
            } else if localMs < t4 {
                return (t4 - localMs, 1.0)
            } else if localMs < t5 {
                return (0, 1.0)
            } else if localMs < t6 {
                let u = (localMs - t5) / fadeOutMs
                return (0, 1.0 - easeIn(u))
            } else {
                return (0, 0.0)
            }

        case .ambient:
            // Calm sweep -> brief hold -> smooth fade out -> quiet breath -> soft fade back in
            let sweepMs = max(700.0, activeMs)
            let settleMs = 360.0
            let bodyMs = sweepMs + settleMs + fadeOutMs + breathMs
            let repeatPeriodMs = fadeInMs + bodyMs
            let isFirstCycle = elapsedMs < bodyMs
            let localMs: Double
            if isFirstCycle {
                localMs = elapsedMs + fadeInMs
            } else {
                localMs = (elapsedMs - bodyMs).truncatingRemainder(dividingBy: repeatPeriodMs)
            }

            let t0 = fadeInMs
            let t1 = t0 + sweepMs
            let t2 = t1 + settleMs
            let t3 = t2 + fadeOutMs

            if localMs < t0 {
                return (0, easeOut(localMs / fadeInMs))
            } else if localMs < t1 {
                return ((localMs - t0) * (activeMs / sweepMs), 1.0)
            } else if localMs < t2 {
                return (activeMs, 1.0)
            } else if localMs < t3 {
                let u = (localMs - t2) / fadeOutMs
                return (activeMs, 1.0 - easeIn(u))
            } else {
                return (0, 0.0)
            }
        }
    }
}

/// Equatable preview body so static holds and empty breaths skip SwiftUI view diffing during 60fps playback.
private struct RecipeStageBody: View, Equatable {
    let recipe: MotionRecipe
    let finish: MacBookFinish
    let stageElapsedMs: Double
    let opacity: Double

    var body: some View {
        stageContent(for: recipe, elapsedMs: stageElapsedMs)
            .opacity(opacity)
    }

    @ViewBuilder
    private func stageContent(for r: MotionRecipe, elapsedMs: Double) -> some View {
        switch r.subject {
        case .list:
            listRowsPreview(elapsedMs: elapsedMs)
        case .text:
            textLinesPreview(elapsedMs: elapsedMs)
        case .card:
            cardPreview(elapsedMs: elapsedMs)
        case .grid:
            gridTilesPreview(elapsedMs: elapsedMs)
        case .sheet:
            sheetPreview(elapsedMs: elapsedMs)
        case .modal:
            modalPreview(elapsedMs: elapsedMs)
        case .toast:
            toastPreview(elapsedMs: elapsedMs)
        case .button:
            buttonPreview(elapsedMs: elapsedMs)
        case .tabs:
            tabsPreview(elapsedMs: elapsedMs)
        case .popover:
            popoverPreview(elapsedMs: elapsedMs)
        case .accordion:
            accordionPreview(elapsedMs: elapsedMs)
        case .morph:
            morphPreview(elapsedMs: elapsedMs)
        case .number:
            numberPreview(elapsedMs: elapsedMs)
        case .icon:
            iconSwapPreview(elapsedMs: elapsedMs)
        case .drawer:
            drawerPreview(elapsedMs: elapsedMs)
        case .carousel:
            carouselPreview(elapsedMs: elapsedMs)
        case .toggle:
            togglePreview(elapsedMs: elapsedMs)
        case .progress:
            progressPreview(elapsedMs: elapsedMs)
        case .shimmer:
            shimmerPreview(elapsedMs: elapsedMs)
        }
    }

    private func itemProgress(index: Int, count: Int, elapsedMs: Double) -> Double {
        let delay = recipe.stagger?.delayMs(index: index, count: count) ?? 0
        let localMs = elapsedMs - delay
        guard localMs > 0 else { return 0 }
        let u = min(1.0, localMs / max(40.0, recipe.durationMs))
        return recipe.evaluate(at: u)
    }

    private func scaledOffset(_ p: Double, cap: Double) -> CGSize {
        let dist = min(cap, recipe.offsetPx * 0.55)
        let vec = recipe.direction.offsetVector(distance: dist)
        let factor = recipe.role == .exit ? p : (1.0 - p)
        return CGSize(width: vec.dx * factor, height: vec.dy * factor)
    }

    // MARK: - 1. Rows / List

    private func listRowsPreview(elapsedMs: Double) -> some View {
        let count = 4
        let widths: [CGFloat] = [118, 98, 110, 84]
        return VStack(alignment: .leading, spacing: 4.5) {
            ForEach(0..<count, id: \.self) { idx in
                let p = itemProgress(index: idx, count: count, elapsedMs: elapsedMs)
                let off = scaledOffset(p, cap: 14)
                let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
                let sc = recipe.fromScale + (recipe.toScale - recipe.fromScale) * p
                let blur = (recipe.blurPx ?? 0) * (recipe.role == .exit ? p : (1.0 - p)) * 0.45

                HStack(spacing: 5) {
                    Circle()
                        .fill(finish.primaryInk.opacity(0.42))
                        .frame(width: 4.5, height: 4.5)
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(finish.primaryInk.opacity(idx == 0 ? 0.80 : 0.48))
                        .frame(width: widths[idx], height: 5.5)
                }
                .scaleEffect(CGFloat(sc))
                .offset(off)
                .opacity(max(0, min(1, op)))
                .blur(radius: CGFloat(max(0, blur)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 2. Text Lines

    private func textLinesPreview(elapsedMs: Double) -> some View {
        let lines = ["Crafted Motion", "Measured Timing", "Zero Friction"]
        let count = lines.count
        return VStack(alignment: .leading, spacing: 2.5) {
            ForEach(0..<count, id: \.self) { idx in
                let p = itemProgress(index: idx, count: count, elapsedMs: elapsedMs)
                let off = scaledOffset(p, cap: 14)
                let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
                let blur = (recipe.blurPx ?? 0) * (recipe.role == .exit ? p : (1.0 - p)) * 0.55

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

    // MARK: - 3. Card

    private func cardPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let off = scaledOffset(p, cap: 16)
        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
        let sc = recipe.fromScale + (recipe.toScale - recipe.fromScale) * p
        let blur = (recipe.blurPx ?? 0) * (recipe.role == .exit ? p : (1.0 - p)) * 0.45

        return ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(finish.primaryInk.opacity(0.11), style: StrokeStyle(lineWidth: 0.75, dash: [2.5, 2.5]))
                .frame(width: 104, height: 40)

            miniCardSurface
                .scaleEffect(CGFloat(sc))
                .offset(off)
                .opacity(max(0, min(1, op)))
                .blur(radius: CGFloat(max(0, blur)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 4. Tile Grid (3 x 2)

    private func gridTilesPreview(elapsedMs: Double) -> some View {
        let cols = 3
        let rows = 2
        let count = cols * rows
        return VStack(spacing: 4.5) {
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: 4.5) {
                    ForEach(0..<cols, id: \.self) { c in
                        let idx = r * cols + c
                        let p = itemProgress(index: idx, count: count, elapsedMs: elapsedMs)
                        let off = scaledOffset(p, cap: 11)
                        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
                        let sc = recipe.fromScale + (recipe.toScale - recipe.fromScale) * p
                        let blur = (recipe.blurPx ?? 0) * (recipe.role == .exit ? p : (1.0 - p)) * 0.4

                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(finish.primaryInk.opacity(idx == 0 ? 0.34 : 0.18))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(finish.primaryInk.opacity(0.24), lineWidth: 0.6)
                            )
                            .frame(width: 28, height: 17)
                            .scaleEffect(CGFloat(sc))
                            .offset(off)
                            .opacity(max(0, min(1, op)))
                            .blur(radius: CGFloat(max(0, blur)))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 5. Bottom Sheet

    private func sheetPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let travel = min(28.0, max(16.0, recipe.offsetPx * 0.7))
        let yOff = recipe.role == .exit ? travel * p : travel * (1.0 - p)
        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p

        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(finish.primaryInk.opacity(0.16), lineWidth: 0.75)
                .frame(width: 78, height: 44)

            VStack(spacing: 4) {
                Capsule()
                    .fill(finish.primaryInk.opacity(0.42))
                    .frame(width: 16, height: 2)
                    .padding(.top, 4)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.28))
                    .frame(width: 44, height: 4)
                Spacer(minLength: 0)
            }
            .frame(width: 74, height: 27)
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
        .frame(width: 78, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 6. Modal Dialog

    private func modalPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let off = scaledOffset(p, cap: 12)
        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
        let sc = recipe.fromScale + (recipe.toScale - recipe.fromScale) * p
        let blur = (recipe.blurPx ?? 0) * (recipe.role == .exit ? p : (1.0 - p)) * 0.45

        return ZStack {
            // Outer miniature viewport frame with scrim dimming in sync
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.black.opacity(0.22 * max(0, min(1, op))))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.15), lineWidth: 0.75)
                )
                .frame(width: 92, height: 46)

            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.75))
                    .frame(width: 34, height: 3.5)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.32))
                    .frame(width: 46, height: 3)
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(finish.primaryInk.opacity(0.18))
                        .frame(width: 18, height: 6)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(finish.primaryInk.opacity(0.55))
                        .frame(width: 18, height: 6)
                }
                .padding(.top, 1)
            }
            .frame(width: 62, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.14 : 0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(finish.primaryInk.opacity(0.32), lineWidth: 0.65)
                    )
            )
            .scaleEffect(CGFloat(sc))
            .offset(off)
            .opacity(max(0, min(1, op)))
            .blur(radius: CGFloat(max(0, blur)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 7. Toast / Status Pill

    private func toastPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let off = scaledOffset(p, cap: 14)
        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
        let sc = recipe.fromScale + (recipe.toScale - recipe.fromScale) * p

        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(finish.primaryInk.opacity(0.15), lineWidth: 0.75)
                .frame(width: 96, height: 44)

            HStack(spacing: 5) {
                Circle()
                    .fill(finish.accentColor.opacity(0.9))
                    .frame(width: 5, height: 5)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.82))
                    .frame(width: 38, height: 3.5)
            }
            .padding(.horizontal, 8)
            .frame(height: 16)
            .background(
                Capsule()
                    .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.14 : 0.18))
                    .overlay(Capsule().strokeBorder(finish.primaryInk.opacity(0.30), lineWidth: 0.6))
            )
            .padding(.top, 7)
            .scaleEffect(CGFloat(sc))
            .offset(off)
            .opacity(max(0, min(1, op)))
        }
        .frame(width: 96, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 8. Tactile Button Press

    private func buttonPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let targetScale = abs(recipe.toScale - recipe.fromScale) > 0.005 ? recipe.toScale : 0.95
        let sc = recipe.fromScale + (targetScale - recipe.fromScale) * p
        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p

        return HStack(spacing: 6) {
            Circle()
                .fill(finish.primaryInk.opacity(0.55))
                .frame(width: 5, height: 5)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(finish.primaryInk.opacity(0.85))
                .frame(width: 34, height: 4)
        }
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.12 : 0.16))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.30 + p * 0.25), lineWidth: 0.7)
                )
        )
        .scaleEffect(CGFloat(sc))
        .opacity(max(0.2, min(1, op)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 9. Segmented Tabs Indicator

    private func tabsPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let segW: CGFloat = 34
        let travel: CGFloat = segW * 2

        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(finish.primaryInk.opacity(0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.32), lineWidth: 0.6)
                )
                .frame(width: segW, height: 18)
                .offset(x: CGFloat(p) * travel)

            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { idx in
                    let dist = abs(p * 2.0 - Double(idx))
                    let active = max(0, 1.0 - dist)
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(finish.primaryInk.opacity(0.30 + active * 0.58))
                        .frame(width: 16, height: 3.5)
                        .frame(width: segW, height: 18)
                }
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(finish.primaryInk.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.16), lineWidth: 0.65)
                )
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 10. Trigger-Anchored Popover / Menu

    private func popoverPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let sc = 0.84 + 0.16 * p
        let op = recipe.fromOpacity + (recipe.toOpacity - recipe.fromOpacity) * p
        let yOff = (1.0 - p) * -4.0

        return VStack(alignment: .trailing, spacing: 4) {
            Capsule()
                .fill(finish.primaryInk.opacity(0.28))
                .frame(width: 24, height: 8)

            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.74))
                    .frame(width: 44, height: 3.2)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.42))
                    .frame(width: 34, height: 3.0)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.42))
                    .frame(width: 39, height: 3.0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.13 : 0.17))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(finish.primaryInk.opacity(0.30), lineWidth: 0.65)
                    )
            )
            .scaleEffect(CGFloat(sc), anchor: .topTrailing)
            .offset(y: CGFloat(yOff))
            .opacity(max(0, min(1, op)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 11. Accordion / Disclosure

    private func accordionPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let bodyHeight = CGFloat(max(0, min(1, p))) * 22.0

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(finish.primaryInk.opacity(0.75))
                    .rotationEffect(.degrees(90.0 * p))
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.82))
                    .frame(width: 54, height: 3.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 18)

            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.40))
                    .frame(width: 72, height: 3.0)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.28))
                    .frame(width: 52, height: 3.0)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 5)
            .frame(height: bodyHeight, alignment: .topLeading)
            .opacity(max(0, min(1, (p - 0.15) / 0.85)))
            .clipped()
        }
        .frame(width: 108)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.10 : 0.13))
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.22), lineWidth: 0.65)
                )
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 12. Shared-Element Container Morph

    private func morphPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let w = CGFloat(50.0 + 58.0 * p)
        let h = CGFloat(18.0 + 26.0 * p)
        let r = CGFloat(9.0 - 2.0 * p)
        let detailOpacity = max(0, min(1, (p - 0.35) / 0.65))
        let pillOpacity = max(0, min(1, 1.0 - p * 2.2))

        return ZStack {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.12 : 0.16))
                .overlay(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.28), lineWidth: 0.65)
                )
                .frame(width: w, height: h)

            HStack(spacing: 4) {
                Circle().fill(finish.accentColor.opacity(0.9)).frame(width: 4.5, height: 4.5)
                RoundedRectangle(cornerRadius: 1.5).fill(finish.primaryInk.opacity(0.8)).frame(width: 24, height: 3)
            }
            .opacity(pillOpacity)

            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.28))
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5).fill(finish.primaryInk.opacity(0.82)).frame(width: 54, height: 3.5)
                    RoundedRectangle(cornerRadius: 1.5).fill(finish.primaryInk.opacity(0.36)).frame(width: 38, height: 3.0)
                }
            }
            .opacity(detailOpacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 13. Rolling Number / Tabular Counter

    private func numberPreview(elapsedMs: Double) -> some View {
        let rawP = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let p = rawP.isFinite ? max(-5.0, min(6.0, rawP)) : 0.0
        let rawValue = 24.0 + 104.0 * p
        let current = Int(round(rawValue))
        let formatted = String(format: "%03d", current)
        let frac = rawValue - floor(rawValue)

        return HStack(spacing: 4) {
            Text("$")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(finish.secondaryInk)
            Text(formatted)
                .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(finish.primaryInk.opacity(0.94))
                .offset(y: CGFloat((0.5 - frac) * 1.4))
                .frame(height: 22)
                .clipped()
            Text(".00")
                .font(.system(size: 11, weight: .regular, design: .rounded).monospacedDigit())
                .foregroundStyle(finish.secondaryInk.opacity(0.75))
                .padding(.top, 3)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(finish.primaryInk.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.18), lineWidth: 0.6)
                )
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 14. Icon / State Swap (Copy -> Check)

    private func iconSwapPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let outP = max(0, min(1, p * 2.0))
        let inP = max(0, min(1, (p - 0.35) / 0.65))

        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.11 : 0.15))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.24 + inP * 0.20), lineWidth: 0.7)
                )
                .frame(width: 34, height: 34)

            Image(systemName: "doc.on.doc")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(finish.primaryInk.opacity(0.84))
                .scaleEffect(CGFloat(1.0 - 0.45 * outP))
                .rotationEffect(.degrees(-14.0 * outP))
                .opacity(1.0 - outP)

            Image(systemName: "checkmark")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(finish.accentColor)
                .scaleEffect(CGFloat(0.55 + 0.45 * inP))
                .rotationEffect(.degrees(12.0 * (1.0 - inP)))
                .opacity(inP)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 15. Edge-Anchored Side Drawer

    private func drawerPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let fromRight = (recipe.direction == .left)
        let drawerW: CGFloat = 38
        let xOff = fromRight ? drawerW * CGFloat(1.0 - p) : -drawerW * CGFloat(1.0 - p)

        return ZStack(alignment: fromRight ? .trailing : .leading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.black.opacity(0.22 * max(0, min(1, p))))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.16), lineWidth: 0.75)
                )
                .frame(width: 96, height: 46)

            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 1.5).fill(finish.primaryInk.opacity(0.75)).frame(width: 22, height: 3.5)
                RoundedRectangle(cornerRadius: 1.5).fill(finish.primaryInk.opacity(0.36)).frame(width: 26, height: 3)
                RoundedRectangle(cornerRadius: 1.5).fill(finish.primaryInk.opacity(0.36)).frame(width: 18, height: 3)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(width: drawerW, height: 42, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.15 : 0.20))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(finish.primaryInk.opacity(0.30), lineWidth: 0.6)
                    )
            )
            .padding(2)
            .offset(x: xOff)
        }
        .frame(width: 96, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 16. Horizontal Carousel / Card Rail

    private func carouselPreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let cardW: CGFloat = 46
        let gap: CGFloat = 6
        let step = cardW + gap

        return HStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { idx in
                let centerFocus = max(0, 1.0 - abs(Double(idx) - (0.5 + p)))
                let sc = 0.90 + 0.10 * centerFocus
                let op = 0.42 + 0.58 * centerFocus
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.14 + 0.14 * centerFocus))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(finish.primaryInk.opacity(0.20 + 0.20 * centerFocus), lineWidth: 0.65)
                    )
                    .frame(width: cardW, height: 30)
                    .scaleEffect(CGFloat(sc))
                    .opacity(op)
            }
        }
        .offset(x: CGFloat(0.5 - p) * step * 0.85)
        .frame(width: 132, height: 44)
        .clipped()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 17. Toggle / Switch

    private func togglePreview(elapsedMs: Double) -> some View {
        let p = itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)
        let trackW: CGFloat = 44
        let trackH: CGFloat = 24
        let thumbD: CGFloat = 18
        let travel = trackW - thumbD - 6

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(finish.primaryInk.opacity(0.14))
                .overlay(
                    Capsule()
                        .fill(finish.accentColor.opacity(0.75 * max(0, min(1, p))))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(finish.primaryInk.opacity(0.24), lineWidth: 0.65)
                )
                .frame(width: trackW, height: trackH)

            Circle()
                .fill(finish.primaryInk.opacity(0.95))
                .frame(width: thumbD, height: thumbD)
                .padding(.leading, 3)
                .offset(x: CGFloat(p) * travel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 18. Progress Ring & Bar

    private func progressPreview(elapsedMs: Double) -> some View {
        let p = max(0, min(1, itemProgress(index: 0, count: 1, elapsedMs: elapsedMs)))
        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .stroke(finish.primaryInk.opacity(0.16), lineWidth: 2.6)
                Circle()
                    .trim(from: 0, to: CGFloat(p))
                    .stroke(finish.accentColor, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 24, height: 24)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(finish.primaryInk.opacity(0.15))
                    .frame(width: 68, height: 5)
                Capsule()
                    .fill(finish.primaryInk.opacity(0.82))
                    .frame(width: max(5, 68 * CGFloat(p)), height: 5)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 19. Ambient Skeleton Shimmer

    private func shimmerPreview(elapsedMs: Double) -> some View {
        let activeMs = max(160.0, recipe.totalCycleMs)
        let u = max(0, min(1, elapsedMs / activeMs))
        let p = recipe.evaluate(at: u)
        let sweepX = CGFloat(-70.0 + p * 180.0)

        return VStack(alignment: .leading, spacing: 6) {
            shimmerBar(width: 112, height: 8, sweepX: sweepX)
            shimmerBar(width: 82, height: 6.5, sweepX: sweepX - 10)
            shimmerBar(width: 96, height: 6.5, sweepX: sweepX - 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shimmerBar(width: CGFloat, height: CGFloat, sweepX: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: height * 0.5, style: .continuous)
            .fill(finish.primaryInk.opacity(0.12))
            .frame(width: width, height: height)
            .overlay(
                LinearGradient(
                    colors: [Color.clear, finish.primaryInk.opacity(0.32), Color.clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 44)
                .offset(x: sweepX)
            )
            .clipShape(RoundedRectangle(cornerRadius: height * 0.5, style: .continuous))
    }

    private var miniCardSurface: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(finish.primaryInk.opacity(0.28))
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.82))
                    .frame(width: 50, height: 3.5)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(finish.primaryInk.opacity(0.36))
                    .frame(width: 34, height: 3.0)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(width: 104, height: 40)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(finish.primaryInk.opacity(finish.isLightFinish ? 0.12 : 0.16))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(finish.primaryInk.opacity(0.28), lineWidth: 0.65)
                )
        )
    }
}

// MARK: - Crisp 24x14 Hairline Glyphs for All 9 Predetermined Subjects

struct MotionRecipeGlyph: View {
    let subject: MotionSubject
    let role: MotionRole
    let finish: MacBookFinish
    let highlighted: Bool

    var body: some View {
        Canvas { ctx, _ in
            let ink = highlighted ? finish.accentColor : finish.primaryInk.opacity(0.54)
            let muted = highlighted ? finish.accentColor.opacity(0.45) : finish.primaryInk.opacity(0.26)
            let stroke = StrokeStyle(lineWidth: highlighted ? 1.55 : 1.35, lineCap: .round, lineJoin: .round)

            switch subject {
            case .list:
                let ys: [CGFloat] = [3.0, 7.0, 11.0]
                let xs: [(CGFloat, CGFloat)] = [(2.0, 14.0), (5.5, 18.0), (9.0, 22.0)]
                for i in 0..<3 {
                    var p = Path()
                    p.move(to: CGPoint(x: xs[i].0, y: ys[i]))
                    p.addLine(to: CGPoint(x: xs[i].1, y: ys[i]))
                    ctx.stroke(p, with: .color(i == 0 ? ink : (i == 1 ? ink.opacity(0.75) : muted)), style: stroke)
                }
            case .text:
                var base = Path()
                base.move(to: CGPoint(x: 2, y: 11.5)); base.addLine(to: CGPoint(x: 22, y: 11.5))
                ctx.stroke(base, with: .color(muted), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))
                var l1 = Path()
                l1.move(to: CGPoint(x: 4, y: 4.0)); l1.addLine(to: CGPoint(x: 18, y: 4.0))
                var l2 = Path()
                l2.move(to: CGPoint(x: 4, y: 8.0)); l2.addLine(to: CGPoint(x: 14, y: 8.0))
                ctx.stroke(l1, with: .color(ink), style: stroke)
                ctx.stroke(l2, with: .color(ink.opacity(0.72)), style: stroke)
            case .card:
                var top = Path()
                top.move(to: CGPoint(x: 4, y: 3.2)); top.addLine(to: CGPoint(x: 20, y: 3.2))
                var arrow = Path()
                if role == .exit {
                    ctx.stroke(top, with: .color(muted), style: stroke)
                    arrow.move(to: CGPoint(x: 12, y: 5.5)); arrow.addLine(to: CGPoint(x: 12, y: 11.8))
                    arrow.move(to: CGPoint(x: 9.2, y: 9.2)); arrow.addLine(to: CGPoint(x: 12, y: 11.8)); arrow.addLine(to: CGPoint(x: 14.8, y: 9.2))
                    ctx.stroke(arrow, with: .color(ink), style: stroke)
                } else {
                    ctx.stroke(top, with: .color(ink), style: stroke)
                    arrow.move(to: CGPoint(x: 12, y: 11.8)); arrow.addLine(to: CGPoint(x: 12, y: 6.0))
                    arrow.move(to: CGPoint(x: 9.2, y: 8.6)); arrow.addLine(to: CGPoint(x: 12, y: 6.0)); arrow.addLine(to: CGPoint(x: 14.8, y: 8.6))
                    ctx.stroke(arrow, with: .color(muted), style: stroke)
                }
            case .grid:
                for r in 0..<2 {
                    for c in 0..<3 {
                        let rect = CGRect(x: 3.5 + CGFloat(c) * 6.0, y: 2.2 + CGFloat(r) * 5.2, width: 4.5, height: 3.8)
                        let box = RoundedRectangle(cornerRadius: 1).path(in: rect)
                        ctx.stroke(box, with: .color((r == 0 && c == 0) ? ink : muted), style: StrokeStyle(lineWidth: 1.15))
                    }
                }
            case .sheet:
                let outer = RoundedRectangle(cornerRadius: 2.5).path(in: CGRect(x: 4, y: 1.5, width: 16, height: 11))
                ctx.stroke(outer, with: .color(muted), style: StrokeStyle(lineWidth: 1.0))
                let inner = RoundedRectangle(cornerRadius: 1.5).path(in: CGRect(x: 6, y: 6.0, width: 12, height: 6.2))
                ctx.fill(inner, with: .color(ink.opacity(0.28)))
                ctx.stroke(inner, with: .color(ink), style: StrokeStyle(lineWidth: 1.15))
            case .modal:
                let outer = RoundedRectangle(cornerRadius: 3).path(in: CGRect(x: 3.5, y: 1.5, width: 17, height: 11))
                let inner = RoundedRectangle(cornerRadius: 1.5).path(in: CGRect(x: 7.5, y: 4.2, width: 9, height: 5.6))
                ctx.stroke(outer, with: .color(muted), style: StrokeStyle(lineWidth: 1.0))
                ctx.fill(inner, with: .color(ink.opacity(0.24)))
                ctx.stroke(inner, with: .color(ink), style: StrokeStyle(lineWidth: 1.2))
            case .toast:
                let outer = RoundedRectangle(cornerRadius: 2.5).path(in: CGRect(x: 3.5, y: 1.5, width: 17, height: 11))
                let pill = Capsule().path(in: CGRect(x: 7.0, y: 3.5, width: 10, height: 3.2))
                ctx.stroke(outer, with: .color(muted), style: StrokeStyle(lineWidth: 1.0))
                ctx.fill(pill, with: .color(ink))
            case .button:
                let pill = RoundedRectangle(cornerRadius: 4).path(in: CGRect(x: 4, y: 3.0, width: 16, height: 8))
                ctx.stroke(pill, with: .color(ink), style: stroke)
                var dash = Path()
                dash.move(to: CGPoint(x: 8.5, y: 7.0)); dash.addLine(to: CGPoint(x: 15.5, y: 7.0))
                ctx.stroke(dash, with: .color(muted), style: stroke)
            case .tabs:
                let track = RoundedRectangle(cornerRadius: 3.5).path(in: CGRect(x: 2.5, y: 3.2, width: 19, height: 7.6))
                let thumb = RoundedRectangle(cornerRadius: 2.2).path(in: CGRect(x: 4.2, y: 4.6, width: 7.2, height: 4.8))
                ctx.stroke(track, with: .color(muted), style: StrokeStyle(lineWidth: 1.05))
                ctx.fill(thumb, with: .color(ink))
            case .popover:
                let trig = Capsule().path(in: CGRect(x: 14, y: 1.5, width: 6, height: 2.4))
                let menu = RoundedRectangle(cornerRadius: 2).path(in: CGRect(x: 5, y: 5.2, width: 15, height: 7.2))
                ctx.fill(trig, with: .color(ink))
                ctx.stroke(menu, with: .color(ink), style: StrokeStyle(lineWidth: 1.15))
            case .accordion:
                let top = RoundedRectangle(cornerRadius: 1.5).path(in: CGRect(x: 4, y: 2.0, width: 16, height: 3.8))
                let bot = RoundedRectangle(cornerRadius: 1.5).path(in: CGRect(x: 4, y: 7.0, width: 16, height: 5.0))
                ctx.stroke(top, with: .color(ink), style: StrokeStyle(lineWidth: 1.15))
                ctx.stroke(bot, with: .color(muted), style: StrokeStyle(lineWidth: 1.05))
            case .morph:
                let small = RoundedRectangle(cornerRadius: 2).path(in: CGRect(x: 2.5, y: 4.5, width: 6, height: 5))
                let large = RoundedRectangle(cornerRadius: 2.5).path(in: CGRect(x: 11, y: 2.0, width: 10.5, height: 10))
                ctx.stroke(small, with: .color(muted), style: StrokeStyle(lineWidth: 1.1))
                ctx.stroke(large, with: .color(ink), style: StrokeStyle(lineWidth: 1.25))
            case .number:
                var p = Path()
                p.move(to: CGPoint(x: 6.5, y: 10.5)); p.addLine(to: CGPoint(x: 6.5, y: 3.5))
                p.move(to: CGPoint(x: 4.8, y: 5.0)); p.addLine(to: CGPoint(x: 6.5, y: 3.5))
                p.move(to: CGPoint(x: 11.5, y: 3.5)); p.addLine(to: CGPoint(x: 18.0, y: 3.5)); p.addLine(to: CGPoint(x: 18.0, y: 7.0)); p.addLine(to: CGPoint(x: 11.5, y: 7.0)); p.addLine(to: CGPoint(x: 11.5, y: 10.5)); p.addLine(to: CGPoint(x: 18.0, y: 10.5))
                ctx.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
            case .icon:
                var check = Path()
                check.move(to: CGPoint(x: 6.0, y: 7.5)); check.addLine(to: CGPoint(x: 10.2, y: 11.0)); check.addLine(to: CGPoint(x: 18.0, y: 3.2))
                ctx.stroke(check, with: .color(ink), style: stroke)
            case .drawer:
                let outer = RoundedRectangle(cornerRadius: 2.5).path(in: CGRect(x: 3.5, y: 1.5, width: 17, height: 11))
                let side = RoundedRectangle(cornerRadius: 1.5).path(in: CGRect(x: 4.2, y: 2.2, width: 6.2, height: 9.6))
                ctx.stroke(outer, with: .color(muted), style: StrokeStyle(lineWidth: 1.0))
                ctx.fill(side, with: .color(ink.opacity(0.32)))
                ctx.stroke(side, with: .color(ink), style: StrokeStyle(lineWidth: 1.15))
            case .carousel:
                let left = RoundedRectangle(cornerRadius: 1.2).path(in: CGRect(x: 2.0, y: 3.8, width: 4.2, height: 6.4))
                let mid = RoundedRectangle(cornerRadius: 1.8).path(in: CGRect(x: 8.2, y: 2.0, width: 7.6, height: 10.0))
                let right = RoundedRectangle(cornerRadius: 1.2).path(in: CGRect(x: 17.8, y: 3.8, width: 4.2, height: 6.4))
                ctx.stroke(left, with: .color(muted), style: StrokeStyle(lineWidth: 1.0))
                ctx.stroke(mid, with: .color(ink), style: StrokeStyle(lineWidth: 1.25))
                ctx.stroke(right, with: .color(muted), style: StrokeStyle(lineWidth: 1.0))
            case .toggle:
                let track = Capsule().path(in: CGRect(x: 4.0, y: 3.2, width: 16, height: 7.6))
                let knob = Circle().path(in: CGRect(x: 13.4, y: 4.5, width: 5.0, height: 5.0))
                ctx.stroke(track, with: .color(muted), style: StrokeStyle(lineWidth: 1.15))
                ctx.fill(knob, with: .color(ink))
            case .progress:
                let ring = Path(ellipseIn: CGRect(x: 6.5, y: 1.5, width: 11, height: 11))
                ctx.stroke(ring, with: .color(muted), style: StrokeStyle(lineWidth: 1.2))
                var arc = Path()
                arc.addArc(center: CGPoint(x: 12, y: 7), radius: 5.5, startAngle: .degrees(-90), endAngle: .degrees(140), clockwise: false)
                ctx.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            case .shimmer:
                var p1 = Path(); p1.move(to: CGPoint(x: 3, y: 4.5)); p1.addLine(to: CGPoint(x: 21, y: 4.5))
                var p2 = Path(); p2.move(to: CGPoint(x: 3, y: 9.5)); p2.addLine(to: CGPoint(x: 16, y: 9.5))
                ctx.stroke(p1, with: .color(ink), style: stroke)
                ctx.stroke(p2, with: .color(muted), style: stroke)
            }
        }
    }
}

// MARK: - Motion Recipe Editor Model & View

@MainActor
public final class MotionRecipeEditorModel: ObservableObject {
    @Published public var editingId: String? = nil
    @Published public var name: String = "" {
        didSet { if name != oldValue { saveError = nil } }
    }
    @Published public var subject: MotionSubject = .list
    @Published public var role: MotionRole = .entrance
    @Published public var direction: MotionRecipeDirection = .up
    @Published public var curveName: String = "Dease 2"
    @Published public var bezier: BezierFit = BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0)
    @Published public var spring: SpringFit? = nil
    @Published public var durationMs: Double = 360
    @Published public var staggerMs: Double = 100
    @Published public var maxTotalDelayMs: Double = 600
    @Published public var offsetPx: Double = 24
    @Published public var blurPx: Double = 0
    @Published public var fromScale: Double = 1.0
    @Published public var clippedMask: Bool = false
    @Published public var saveError: String? = nil

    private var originalRole: MotionRole? = nil
    private var originalFromOpacity: Double? = nil
    private var originalToOpacity: Double? = nil

    public var isEditingExisting: Bool { editingId != nil }

    public var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func begin(editing recipe: MotionRecipe?, availableCurves: [MotionPreset]) {
        saveError = nil
        if let recipe {
            editingId = recipe.id
            originalRole = recipe.role
            originalFromOpacity = recipe.fromOpacity
            originalToOpacity = recipe.toOpacity
            name = recipe.name
            subject = recipe.subject
            role = recipe.role
            direction = recipe.direction
            curveName = recipe.curveName
            bezier = recipe.bezier ?? BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, rmse: 0, rSquared: 1.0)
            spring = recipe.spring
            durationMs = recipe.durationMs
            staggerMs = recipe.stagger?.stepMs ?? 0
            maxTotalDelayMs = recipe.stagger?.maxTotalDelayMs ?? 600
            offsetPx = recipe.offsetPx
            blurPx = recipe.blurPx ?? 0
            fromScale = (recipe.role == .exit || recipe.role == .emphasis) ? recipe.toScale : recipe.fromScale
            clippedMask = recipe.clippedMask
        } else {
            editingId = nil
            originalRole = nil
            originalFromOpacity = nil
            originalToOpacity = nil
            name = "Custom Stagger"
            subject = .list
            role = .entrance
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
            maxTotalDelayMs = 600
            offsetPx = 24
            blurPx = 0
            fromScale = 1.0
            clippedMask = false
        }
    }

    public func selectCurve(_ preset: MotionPreset) {
        curveName = preset.name
        if preset.model == .spring, let s = preset.spring {
            spring = s
            bezier = preset.bezier ?? bezier
        } else if let b = preset.bezier {
            bezier = b
            spring = nil
        }
    }

    public func selectSubject(_ newSubject: MotionSubject) {
        subject = newSubject
        switch newSubject {
        case .list:
            role = .entrance
            if staggerMs <= 0 { staggerMs = 100 }
            maxTotalDelayMs = max(maxTotalDelayMs, 500)
            offsetPx = 24
            direction = .up
            fromScale = 1.0
            clippedMask = false
        case .grid:
            role = .entrance
            staggerMs = 55
            maxTotalDelayMs = 420
            offsetPx = 16
            direction = .up
            fromScale = 0.96
            clippedMask = false
        case .text:
            role = .entrance
            staggerMs = 55
            maxTotalDelayMs = 380
            offsetPx = 18
            direction = .up
            fromScale = 1.0
            clippedMask = true
        case .card:
            staggerMs = 0
            offsetPx = 20
            direction = role == .exit ? .down : .up
            fromScale = 1.0
            clippedMask = false
        case .sheet:
            role = .entrance
            staggerMs = 0
            offsetPx = 36
            direction = .up
            fromScale = 1.0
            clippedMask = true
        case .modal:
            role = .entrance
            staggerMs = 0
            offsetPx = 0
            direction = .none
            fromScale = 0.94
            clippedMask = false
        case .toast:
            role = .entrance
            staggerMs = 0
            offsetPx = 14
            direction = .down
            fromScale = 0.96
            clippedMask = false
        case .button:
            role = .emphasis
            staggerMs = 0
            offsetPx = 0
            direction = .none
            durationMs = 160
            fromScale = 0.96
            clippedMask = false
        case .tabs:
            role = .transition
            staggerMs = 0
            offsetPx = 0
            direction = .right
            durationMs = 240
            fromScale = 1.0
            clippedMask = false
        case .popover:
            role = .entrance
            staggerMs = 0
            offsetPx = 6
            direction = .down
            durationMs = 240
            fromScale = 0.88
            clippedMask = false
        case .accordion:
            role = .transition
            staggerMs = 0
            offsetPx = 0
            direction = .down
            durationMs = 280
            fromScale = 1.0
            clippedMask = true
        case .morph:
            role = .transition
            staggerMs = 0
            offsetPx = 0
            direction = .none
            durationMs = 360
            fromScale = 1.0
            clippedMask = true
        case .number:
            role = .transition
            staggerMs = 0
            offsetPx = 0
            direction = .up
            durationMs = 460
            fromScale = 1.0
            clippedMask = true
        case .icon:
            role = .transition
            staggerMs = 0
            offsetPx = 0
            direction = .none
            durationMs = 260
            fromScale = 0.6
            clippedMask = false
        case .drawer:
            role = .entrance
            staggerMs = 0
            offsetPx = 38
            direction = .right
            durationMs = 340
            fromScale = 1.0
            clippedMask = true
        case .carousel:
            role = .transition
            staggerMs = 0
            offsetPx = 24
            direction = .left
            durationMs = 380
            fromScale = 0.92
            clippedMask = true
        case .toggle:
            role = .transition
            staggerMs = 0
            offsetPx = 0
            direction = .right
            durationMs = 220
            fromScale = 1.0
            clippedMask = false
        case .progress:
            role = .transition
            staggerMs = 0
            offsetPx = 0
            direction = .right
            durationMs = 620
            fromScale = 1.0
            clippedMask = false
        case .shimmer:
            role = .ambient
            staggerMs = 0
            offsetPx = 0
            direction = .right
            durationMs = 1100
            fromScale = 1.0
            clippedMask = true
        }
    }

    public func makeRecipe() -> MotionRecipe {
        let isExit = (role == .exit)
        let isEmphasis = (role == .emphasis)
        let isTransition = (role == .transition || role == .ambient)
        let staggerSpec: StaggerSpec? = (subject.supportsStagger && staggerMs > 0)
            ? StaggerSpec(stepMs: staggerMs, maxTotalDelayMs: max(staggerMs, maxTotalDelayMs))
            : nil

        let defaultFromOpacity: Double = (isExit || isEmphasis || isTransition) ? 1 : 0
        let defaultToOpacity: Double = isExit ? 0 : (isEmphasis ? 0.86 : 1)
        let preserveOpacity = (editingId != nil && role == originalRole)

        return MotionRecipe(
            id: editingId ?? "",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            subject: subject,
            role: role,
            direction: direction,
            curveName: curveName,
            bezier: spring == nil ? bezier : nil,
            spring: spring,
            durationMs: durationMs,
            stagger: staggerSpec,
            offsetPx: offsetPx,
            fromOpacity: preserveOpacity ? (originalFromOpacity ?? defaultFromOpacity) : defaultFromOpacity,
            toOpacity: preserveOpacity ? (originalToOpacity ?? defaultToOpacity) : defaultToOpacity,
            fromScale: (isExit || isEmphasis) ? 1.0 : fromScale,
            toScale: (isExit || isEmphasis) ? fromScale : 1.0,
            blurPx: blurPx > 0.5 ? blurPx : nil,
            clippedMask: clippedMask
        )
    }
}

struct MotionRecipeEditorView: View {
    @ObservedObject var state: MomoState
    @ObservedObject var model: MotionRecipeEditorModel

    private var finish: MacBookFinish { state.finish }

    var body: some View {
        let previewRecipe = model.makeRecipe()
        VStack(spacing: 0) {
            // Header: Predetermined Element picker + Role toggle + Collapse
            HStack(spacing: 6) {
                ZStack {
                    RecessedWell(finish: finish, cornerRadius: 6.5)
                    Menu {
                        ForEach(MotionSubject.allCases, id: \.self) { subj in
                            Button(subj.label) {
                                model.selectSubject(subj)
                            }
                        }
                    } label: {
                        Text(model.subject.label)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(finish.primaryInk)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                    }
                    .menuStyle(.borderlessButton)
                    .environment(\.colorScheme, finish.isLightFinish ? .light : .dark)
                }
                .frame(width: 86, height: 26)

                HStack(spacing: 0) {
                    ForEach(MotionRole.allCases, id: \.self) { r in
                        let selected = model.role == r
                        Button {
                            model.role = r
                        } label: {
                            Text(r.label)
                                .font(.system(size: 9.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? finish.primaryInk : finish.secondaryInk)
                                .padding(.horizontal, 6)
                                .frame(height: 20)
                                .background {
                                    if selected {
                                        KeycapFace(finish: finish, cornerRadius: 5.5)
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

                if let error = model.saveError {
                    Text(error)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(finish.accentColor)
                        .lineLimit(3)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(finish.chassisGradient[0], in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .allowsHitTesting(false)
                }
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
                    .environment(\.colorScheme, finish.isLightFinish ? .light : .dark)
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

            // Figma-style scrubbable numeric controls (Duration, Stagger Step / Cap, Offset, Blur)
            HStack(spacing: 5) {
                NumericField(
                    label: "Duration in Milliseconds",
                    icon: .duration,
                    value: model.durationMs,
                    readValue: { model.durationMs },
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

                if model.subject.supportsStagger {
                    NumericField(
                        label: "Stagger Step in Milliseconds",
                        icon: .stagger,
                        value: model.staggerMs,
                        readValue: { model.staggerMs },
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
                    readValue: { model.offsetPx },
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
                    readValue: { model.blurPx },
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

            // Footer: Name input + Delete / Cancel / Save
            HStack(spacing: 6) {
                TextField("Motion Name", text: $model.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(finish.primaryInk)
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(RecessedWell(finish: finish, cornerRadius: 6.5))
                    .onSubmit {
                        state.saveRecipeEditor()
                    }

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
        .animation(MotionCurves.contentReveal, value: model.subject)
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

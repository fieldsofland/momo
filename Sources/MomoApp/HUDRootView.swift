import SwiftUI
import MomoCore

/// Unified anodized-aluminum & etched-glass MacBook HUD.
/// Lives inside a fixed transparent click-through canvas so every appear, disappear, and morph
/// runs smoothly at 120Hz blooming inward from whichever screen edge it is snapped to.
public struct HUDRootView: View {
    @ObservedObject var state: MomoState
    public let panelSize: CGSize
    public let shadowInset: CGFloat

    public init(state: MomoState, panelSize: CGSize, shadowInset: CGFloat) {
        self.state = state
        self.panelSize = panelSize
        self.shadowInset = shadowInset
    }

    public var body: some View {
        let finish = state.finish
        let cardSize = state.visibleCardSize
        let cornerRadius: CGFloat = state.phase == .standby ? 14 : 18

        ZStack(alignment: state.anchor.swiftUIAlignment) {
            Color.clear
                .frame(width: panelSize.width, height: panelSize.height)

            // Single unified morphing MacBook aluminum shell
            ZStack {
                aluminumShell(cornerRadius: cornerRadius, finish: finish)

                Group {
                    switch state.phase {
                    case .standby:
                        standbyPillContent(finish: finish)
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: state.anchor.scaleAnchor)))

                    case .menu:
                        presetsMenuContent(finish: finish)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: state.anchor.scaleAnchor)))

                    case .editor:
                        CurveEditorView(state: state, model: state.editor)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: state.anchor.scaleAnchor)))

                    case .recipeEditor:
                        MotionRecipeEditorView(state: state, model: state.recipeEditor)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: state.anchor.scaleAnchor)))

                    case .settings:
                        SettingsView(state: state)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: state.anchor.scaleAnchor)))

                    case .armed, .recording, .confirmed:
                        trackpadCaptureContent(finish: finish)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: state.anchor.scaleAnchor)))
                    }
                }
                .compositingGroup()
            }
            .frame(width: cardSize.width, height: cardSize.height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .background {
                if shadowInset > 0 {
                    SoftCardShadow(
                        cardSize: cardSize,
                        cornerRadius: cornerRadius,
                        spread: state.phase == .standby ? 19 : 54,
                        yOffset: state.phase == .standby ? 3 : 12,
                        opacity: state.phase == .standby ? 0.34 : 0.48
                    )
                }
            }
            .onHover { hovering in
                if state.phase == .standby {
                    state.isHoveringPill = hovering
                } else {
                    state.isHoveringPill = false
                }
            }
            .padding(shadowInset)
            .animation(MotionCurves.morphSpring, value: state.phase)
            .animation(MotionCurves.hoverSpring, value: state.isHoveringPill)
        }
        .frame(width: panelSize.width, height: panelSize.height)
    }

    // MARK: - 1. Orbit Standby Corner Pill

    private func standbyPillContent(finish: MacBookFinish) -> some View {
        Group {
            if state.copyFeedbackLabel.isEmpty {
                standbyActions(finish: finish)
            } else {
                CopyFeedbackBadge(label: state.copyFeedbackLabel, progress: state.copyFeedbackProgress, finish: finish)
                    .transition(.opacity)
            }
        }
        .animation(MotionCurves.contentReveal, value: state.copyFeedbackLabel.isEmpty)
        .padding(.horizontal, (state.isHoveringPill || !state.copyFeedbackLabel.isEmpty) ? 10 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Capsule())
        .onTapGesture {
            state.openMenu()
        }
    }

    private func standbyActions(finish: MacBookFinish) -> some View {
        HStack(spacing: 6) {
            OrbitMarkView(finish: finish, size: 14.5, monochrome: false)

            if state.isHoveringPill {
                Spacer(minLength: 2)

                Button {
                    state.openSettings()
                } label: {
                    HugeIcon(.settings, size: 12.5, lineWidth: 1.3)
                        .foregroundStyle(finish.secondaryInk)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(TactilePressStyle())
                .help("Settings")
                .accessibilityLabel("Settings")
            }
        }
    }

    // MARK: - 2. Pure MacBook Trackpad Surface + Controls

    private func trackpadCaptureContent(finish: MacBookFinish) -> some View {
        ZStack {
            TrackpadCanvasView(state: state)
                .padding(7)

            // Crisp pre-record countdown ring after clicking Redo or Draw
            if state.phase == .armed && state.countdownStep > 0 {
                ZStack {
                    Circle()
                        .stroke(finish.primaryInk.opacity(0.14), lineWidth: 2.2)
                        .frame(width: 48, height: 48)
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0.02, 1.0 - state.countdownProgress)))
                        .stroke(finish.accentColor.opacity(0.9), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 48, height: 48)
                    Text("\(state.countdownStep)")
                        .font(.system(size: 19, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(finish.primaryInk)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            VStack {
                // Top-left detected motion readout (in Review) & quiet top-right collapse button
                HStack {
                    if state.phase == .confirmed, let analysis = state.currentAnalysis {
                        Text(state.primaryLabel(for: analysis))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(finish.primaryInk.opacity(0.90))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(finish.recessedCapsuleFill, in: Capsule())
                            .padding(.leading, 14)
                    }
                    Spacer()
                    if state.phase != .recording {
                        Button {
                            if state.isOneShotCapture {
                                state.onCancel?()
                            } else {
                                state.enterStandby()
                            }
                        } label: {
                            HugeIcon(.collapse, size: 10.5, lineWidth: 2.0)
                                .foregroundStyle(finish.secondaryInk.opacity(0.75))
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(TactilePressStyle())
                        .padding(.trailing, 11)
                    }
                }
                .padding(.top, 10)

                Spacer()

                // Bottom bar: Recessed Duration Capsule (left) + Real Tactile macOS Keycaps (right)
                HStack(spacing: 6) {
                    if state.phase == .recording || state.phase == .confirmed {
                        let duration = state.phase == .recording ? state.liveElapsedMs
                            : (state.currentAnalysis?.timing.scaledDurationMs ?? state.liveElapsedMs)
                        DurationStatusCapsule(
                            durationMs: Int(round(duration)),
                            label: state.copyFeedbackLabel,
                            progress: state.copyFeedbackProgress,
                            finish: finish
                        )
                    } else if state.phase == .armed {
                        Text(state.countdownStep > 0
                             ? "Get ready"
                             : "Draw on trackpad / Esc to cancel")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(finish.secondaryInk.opacity(0.82))
                            .padding(.leading, 2)
                    }

                    Spacer()

                    if state.phase == .confirmed {
                        Button {
                            state.armWithCountdown()
                        } label: {
                            HStack(spacing: 4) {
                                HugeIcon(.redo, size: 10.5, lineWidth: 1.75)
                                Text("Redo")
                            }
                        }
                        .buttonStyle(MotionKeycapStyle(finish: finish))

                        if !state.isOneShotCapture,
                           let kind = state.currentAnalysis?.detectedKind,
                           (kind == .easing || kind == .spring) {
                            Button {
                                state.saveLastTakeAsPreset()
                            } label: {
                                Text("Save")
                            }
                            .buttonStyle(MotionKeycapStyle(finish: finish))
                        }

                        Button {
                            state.commitTake()
                        } label: {
                            Text(state.isOneShotCapture ? "Send" : "Copy")
                        }
                        .buttonStyle(MotionKeycapStyle(finish: finish, prominent: true))
                    } else if state.phase == .armed {
                        Button {
                            state.openMenu()
                        } label: {
                            HStack(spacing: 4.5) {
                                HugeIcon(.presets, size: 11, lineWidth: 1.75)
                                Text("Curves")
                            }
                        }
                        .buttonStyle(MotionKeycapStyle(finish: finish))
                    }
                }
                .padding(.horizontal, 15)
                .padding(.bottom, 13)
            }
        }
    }

    // MARK: - 3. Unified Divider-Free Paged Drawer (Curves <-> Motions via Two-Finger Swipe)

    private func presetsMenuContent(finish: MacBookFinish) -> some View {
        let clampedProgress = max(0.0, min(1.0, state.menuPageProgress))
        let tabWidth: CGFloat = 52

        return VStack(spacing: 0) {
            // Header inside chassis rim: continuous gesture-tracked Curves / Motion segmented control + actions
            HStack(spacing: 5) {
                ZStack(alignment: .leading) {
                    KeycapFace(finish: finish, cornerRadius: 5.5)
                        .frame(width: tabWidth, height: 20)
                        .offset(x: CGFloat(clampedProgress) * tabWidth)

                    HStack(spacing: 0) {
                        ForEach(MenuPage.allCases, id: \.self) { page in
                            let selected = state.menuPage == page
                            Button {
                                state.finishInteractiveMenuSwipe(to: page, duration: 0.24)
                            } label: {
                                Text(page.rawValue)
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? finish.primaryInk : finish.secondaryInk)
                                    .frame(width: tabWidth, height: 20)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .padding(2)
                .background(RecessedWell(finish: finish))
                .frame(height: 26)

                Spacer(minLength: 4)

                Button {
                    state.armWithCountdown()
                } label: {
                    HugeIcon(.draw, size: 11, lineWidth: 1.75)
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, prominent: true, compact: true))
                .help("Draw Motion")
                .accessibilityLabel("Draw Motion")

                Button(action: state.openSettings) {
                    HugeIcon(.settings, size: 13.5, lineWidth: 1.25)
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
                .help("Settings")
                .accessibilityLabel("Settings")

                Button {
                    if state.menuPage == .motions {
                        state.openRecipeEditor()
                    } else {
                        state.openEditor()
                    }
                } label: {
                    HugeIcon(.plus, size: 10.5, lineWidth: 2.0)
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
                .help(state.menuPage == .motions ? "New Motion Recipe" : "New Easing or Spring")
                .accessibilityLabel(state.menuPage == .motions ? "New Motion Recipe" : "New Easing or Spring")

                Button {
                    state.enterStandby()
                } label: {
                    HugeIcon(.collapse, size: 10.5, lineWidth: 2.0)
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 7)

            // Recessed etched-glass tray: continuous 1:1 gesture-controlled horizontal pager between Curves & Motion
            ZStack {
                EtchedGlassSurface(finish: finish, cornerRadius: 12)

                GeometryReader { geo in
                    HStack(spacing: 0) {
                        curvesPageTray(finish: finish)
                            .frame(width: geo.size.width, height: geo.size.height)
                        motionsPageTray(finish: finish)
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                    .offset(x: -CGFloat(state.menuPageProgress) * geo.size.width)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 7)

            // Machined hardware footer: fixed height so swatches & pagination dots never shift vertically
            HStack(spacing: 8) {
                FinishSwatches(state: state, compact: true)

                Spacer()

                if !state.isAccessibilityGranted {
                    Button("Grant") {
                        HotkeyAndGestureGuard.openAccessibilitySettings()
                    }
                    .buttonStyle(TactilePressStyle())
                    .help("Grant Accessibility Access")
                    .accessibilityLabel("Grant Accessibility Access")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(finish.accentColor)
                }

                // Continuous gesture-tracked pagination dots anchored cleanly at bottom right
                HStack(spacing: 5) {
                    ForEach(Array(MenuPage.allCases.enumerated()), id: \.element) { idx, page in
                        let weight = idx == 0 ? (1.0 - clampedProgress) : clampedProgress
                        Button {
                            state.finishInteractiveMenuSwipe(to: page, duration: 0.24)
                        } label: {
                            Capsule()
                                .fill(finish.primaryInk.opacity(0.28 + weight * 0.54))
                                .frame(width: 4.5 + CGFloat(weight) * 6.5, height: 4.5)
                        }
                        .buttonStyle(.plain)
                        .help(page.rawValue)
                    }
                }
            }
            .frame(height: 30)
            .padding(.horizontal, 13)
        }
    }

    private func curvesPageTray(finish: MacBookFinish) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 1) {
                    ForEach(state.presets) { preset in
                        let isCopied = state.copiedPresetId == preset.id
                        let isHovered = isCopied || state.hoveredPresetId == preset.id
                        let showsEdit = isHovered && !isCopied && !preset.isBuiltIn
                        PresetRowView(
                            preset: preset,
                            finish: finish,
                            isHovered: isHovered,
                            isCopied: isCopied,
                            showsEdit: showsEdit,
                            copyFeedbackLabel: isCopied ? state.copyFeedbackLabel : "",
                            copyFeedbackProgress: isCopied ? state.copyFeedbackProgress : 0,
                            onPick: { state.pickAndPastePreset(preset) },
                            onEdit: { state.openEditor(preset) },
                            onDelete: { state.deleteUserPreset(preset) },
                            onHover: { inside in
                                if inside { state.touchMenuActivity() }
                                state.hoveredPresetId = inside ? preset.id : (state.hoveredPresetId == preset.id ? nil : state.hoveredPresetId)
                            }
                        )
                        .equatable()
                    }

                    if let last = state.lastTake, !last.isPreset {
                        Button {
                            state.saveLastTakeAsPreset()
                        } label: {
                            HStack(spacing: 8) {
                                HugeIcon(.plus, size: 11, lineWidth: 1.8)
                                    .foregroundStyle(finish.accentColor)
                                    .frame(width: 24)
                                Text("Save Last (\(state.primaryLabel(for: last.analysis)))")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(finish.accentColor)
                                Spacer()
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TactilePressStyle())
                    }
                }
                .padding(5)
            }
            .onAppear {
                if let saved = state.activePresetId { proxy.scrollTo(saved) }
            }
        }
    }

    private func motionsPageTray(finish: MacBookFinish) -> some View {
        let displayedId = state.forcedRecipePreviewPhase != nil
            ? (state.hoveredRecipeId ?? state.previewedRecipeId)
            : state.previewedRecipeId
        let previewRecipe = state.recipes.first(where: { $0.id == displayedId })
            ?? state.recipes.first(where: { $0.id == state.activeRecipeId })
            ?? state.recipes.first

        return VStack(spacing: 0) {
            // Clean centered programmatic preview stage (starts playing after hover-intent settle)
            if let previewRecipe {
                MotionRecipePreviewStage(
                    recipe: previewRecipe,
                    finish: finish,
                    isAnimating: state.isPreviewingRecipe && state.menuPageProgress > 0.01,
                    forcedPhase: state.forcedRecipePreviewPhase
                )
                .frame(height: 68)
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .padding(.bottom, 3)
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 1) {
                        ForEach(state.recipes) { recipe in
                            let isCopied = state.copiedRecipeId == recipe.id
                            let isHovered = isCopied || state.hoveredRecipeId == recipe.id
                            let showsEdit = isHovered && !isCopied
                            RecipeRowView(
                                recipe: recipe,
                                finish: finish,
                                isHovered: isHovered,
                                isCopied: isCopied,
                                showsEdit: showsEdit,
                                copyFeedbackLabel: isCopied ? state.copyFeedbackLabel : "",
                                copyFeedbackProgress: isCopied ? state.copyFeedbackProgress : 0,
                                onPick: { state.pickAndPasteRecipe(recipe) },
                                onEdit: { state.openRecipeEditor(recipe) },
                                onDelete: { state.deleteRecipe(recipe) },
                                onHover: { inside in
                                    if inside {
                                        state.setHoveredRecipe(recipe.id)
                                    } else if state.hoveredRecipeId == recipe.id {
                                        state.setHoveredRecipe(nil)
                                    }
                                }
                            )
                            .equatable()
                        }
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 4)
                }
                .onAppear {
                    if let saved = state.activeRecipeId { proxy.scrollTo(saved) }
                }
            }
        }
    }

    // MARK: - Helpers

    private func aluminumShell(cornerRadius: CGFloat, finish: MacBookFinish) -> some View {
        ZStack {
            if finish.isFlatOLED {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.black)

                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: finish.chassisGradient,
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                Image(nsImage: MetallicNoiseTexture.tileImage)
                    .resizable(resizingMode: .tile)
                    .opacity(finish.isLightFinish ? 0.05 : 0.032)
                    .blendMode(.overlay)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .allowsHitTesting(false)

                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                finish.specularTopHighlight,
                                finish.subtleBorder,
                                Color.black.opacity(finish.isLightFinish ? 0.16 : 0.48)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.0
                    )
            }
        }
    }
}

/// True Gaussian multi-layer shadow drawn inside an expanded SwiftUI Canvas so CoreAnimation's
/// `CALayer.shadowRadius` blur bounding box can never clip the outer tail into a hard rectangle,
/// while staying completely smooth (zero ring banding) on both light and dark wallpapers.
private struct SoftCardShadow: View, Animatable {
    var cardSize: CGSize
    var cornerRadius: CGFloat
    var spread: CGFloat
    var yOffset: CGFloat
    var opacity: Double

    nonisolated var animatableData: AnimatablePair<
        AnimatablePair<CGFloat, CGFloat>,
        AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, Double>>
    > {
        get {
            AnimatablePair(
                AnimatablePair(cardSize.width, cardSize.height),
                AnimatablePair(AnimatablePair(cornerRadius, spread), AnimatablePair(yOffset, opacity))
            )
        }
        set {
            cardSize = CGSize(width: newValue.first.first, height: newValue.first.second)
            cornerRadius = newValue.second.first.first
            spread = newValue.second.first.second
            yOffset = newValue.second.second.first
            opacity = newValue.second.second.second
        }
    }

    var body: some View {
        // Gaussian blur reaches ~0 within 3*sigma, so sizing sigma = spread / 3.0 guarantees
        // the shadow tail reaches 0 well inside the padded Canvas without clipping.
        let ambientSigma = max(2.0, spread / 3.0)
        let contactSigma = max(1.0, spread * 0.085)
        let padX = ceil(spread) + 4
        let padTop = ceil(spread) + 4
        let padBottom = ceil(spread + max(0, yOffset)) + 4
        let totalW = cardSize.width + padX * 2
        let totalH = cardSize.height + padTop + padBottom

        Canvas { ctx, _ in
            // 1. Broad ambient diffused shadow
            let ambientRect = CGRect(
                x: padX,
                y: padTop + yOffset,
                width: cardSize.width,
                height: cardSize.height
            )
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: ambientSigma))
                layer.fill(
                    Path(roundedRect: ambientRect, cornerRadius: cornerRadius, style: .continuous),
                    with: .color(Color.black.opacity(opacity * 0.72))
                )
            }

            // 2. Tight grounding contact shadow right under the aluminum shell
            let contactY = max(1.0, yOffset * 0.28)
            let contactRect = CGRect(
                x: padX,
                y: padTop + contactY,
                width: cardSize.width,
                height: cardSize.height
            )
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: contactSigma))
                layer.fill(
                    Path(roundedRect: contactRect, cornerRadius: cornerRadius, style: .continuous),
                    with: .color(Color.black.opacity(opacity * 0.42))
                )
            }
        }
        .frame(width: totalW, height: totalH)
        .offset(y: (padBottom - padTop) * 0.5)
        .allowsHitTesting(false)
    }
}

/// Cached normalized curve glyph path so drawer hover & scroll never re-evaluate CurveMath.
@MainActor
private enum MiniCurveGlyphCache {
    private struct Key: Hashable {
        let model: String
        let a: UInt64
        let b: UInt64
        let c: UInt64
        let d: UInt64
        let dur: UInt64
        let w: UInt64
        let h: UInt64
    }

    private static var cache: [Key: Path] = [:]

    static func path(for preset: MotionPreset, size: CGSize) -> Path {
        let key: Key
        if preset.model == .spring, let s = preset.spring {
            key = Key(
                model: "spring",
                a: s.mass.bitPattern,
                b: s.stiffness.bitPattern,
                c: s.damping.bitPattern,
                d: s.initialVelocity.bitPattern,
                dur: preset.previewDurationMs.bitPattern,
                w: Double(size.width).bitPattern,
                h: Double(size.height).bitPattern
            )
        } else if let b = preset.bezier {
            key = Key(
                model: "bezier",
                a: b.x1.bitPattern,
                b: b.y1.bitPattern,
                c: b.x2.bitPattern,
                d: b.y2.bitPattern,
                dur: 0,
                w: Double(size.width).bitPattern,
                h: Double(size.height).bitPattern
            )
        } else {
            key = Key(
                model: "linear",
                a: 0, b: 0, c: 0, d: 0, dur: 0,
                w: Double(size.width).bitPattern,
                h: Double(size.height).bitPattern
            )
        }

        if let existing = cache[key] {
            return existing
        }

        var p = Path()
        if preset.model != .spring, let b = preset.bezier,
           b.x1.isFinite && b.x2.isFinite && b.y1.isFinite && b.y2.isFinite,
           b.x1 >= 0 && b.x1 <= 1 && b.x2 >= 0 && b.x2 <= 1,
           b.y1 >= -0.1 && b.y1 <= 1.2 && b.y2 >= -0.1 && b.y2 <= 1.2 {
            // Native CoreGraphics cubic Bezier: infinite mathematical smoothness at any zoom.
            func pt(_ u: Double, _ v: Double) -> CGPoint {
                CGPoint(
                    x: CGFloat(u) * size.width,
                    y: size.height - CGFloat(v / 1.25) * size.height
                )
            }
            p.move(to: pt(0, 0))
            p.addCurve(
                to: pt(1, 1),
                control1: pt(b.x1, b.y1),
                control2: pt(b.x2, b.y2)
            )
        } else {
            let steps = 128
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let val: Double
                if preset.model == .spring, let s = preset.spring {
                    val = CurveMath.evalSpring(tSec: t * (preset.previewDurationMs / 1000.0), mass: s.mass, stiffness: s.stiffness, damping: s.damping, initialVelocity: s.initialVelocity)
                } else if let b = preset.bezier {
                    val = CurveMath.evalCubicBezier(x: t, x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
                } else {
                    val = t
                }
                let x = CGFloat(t) * size.width
                let y = size.height - CGFloat(max(-0.1, min(1.2, val)) / 1.25) * size.height
                if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
        }
        if cache.count > 256 { cache.removeAll(keepingCapacity: true) }
        cache[key] = p
        return p
    }
}

private struct PresetRowView: View, Equatable {
    let preset: MotionPreset
    let finish: MacBookFinish
    let isHovered: Bool
    let isCopied: Bool
    let showsEdit: Bool
    let copyFeedbackLabel: String
    let copyFeedbackProgress: Double
    let onPick: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onHover: (Bool) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.preset == rhs.preset
            && lhs.finish == rhs.finish
            && lhs.isHovered == rhs.isHovered
            && lhs.isCopied == rhs.isCopied
            && lhs.showsEdit == rhs.showsEdit
            && lhs.copyFeedbackLabel == rhs.copyFeedbackLabel
            && lhs.copyFeedbackProgress == rhs.copyFeedbackProgress
    }

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 10) {
                Canvas { ctx, size in
                    let p = MiniCurveGlyphCache.path(for: preset, size: size)
                    let strokeColor = isHovered ? finish.accentColor : finish.primaryInk.opacity(0.50)
                    ctx.stroke(p, with: .color(strokeColor), style: StrokeStyle(lineWidth: isHovered ? 1.75 : 1.45, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 24, height: 14)

                Text(preset.name)
                    .lineLimit(1)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(finish.primaryInk)

                Spacer()

                if isCopied {
                    CopyFeedbackBadge(label: copyFeedbackLabel, progress: copyFeedbackProgress, finish: finish)
                } else if let durationMs = preset.durationMs {
                    HStack(spacing: 1.5) {
                        Text("\(Int(round(durationMs)))")
                            .font(.system(size: 10.5, weight: .regular).monospacedDigit())
                        Text("ms")
                            .font(.system(size: 10, weight: .regular))
                            .opacity(0.75)
                    }
                    .foregroundStyle(finish.secondaryInk)
                    .padding(.trailing, showsEdit ? 23 : 0)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .animation(MotionCurves.contentReveal, value: isCopied)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? finish.rowHoverFill : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                (isHovered && !finish.isFlatOLED) ? finish.specularTopHighlight.opacity(0.28) : Color.clear,
                                lineWidth: 0.5
                            )
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if showsEdit {
                Button(action: onEdit) {
                    HugeIcon(.draw, size: 11.5, lineWidth: 1.65)
                        .foregroundStyle(finish.primaryInk.opacity(0.86))
                        .frame(width: 26, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TactilePressStyle())
                .help("Edit Curve")
                .accessibilityLabel("Edit \(preset.name)")
                .padding(.trailing, 3)
                .transition(.opacity)
            }
        }
        .animation(MotionCurves.hoverSpring, value: showsEdit)
        .onHover(perform: onHover)
        .contextMenu {
            if !preset.isBuiltIn {
                Button("Edit Curve", action: onEdit)
                Button("Remove Curve", role: .destructive, action: onDelete)
            }
        }
    }
}

private struct RecipeRowView: View, Equatable {
    let recipe: MotionRecipe
    let finish: MacBookFinish
    let isHovered: Bool
    let isCopied: Bool
    let showsEdit: Bool
    let copyFeedbackLabel: String
    let copyFeedbackProgress: Double
    let onPick: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onHover: (Bool) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.recipe == rhs.recipe
            && lhs.finish == rhs.finish
            && lhs.isHovered == rhs.isHovered
            && lhs.isCopied == rhs.isCopied
            && lhs.showsEdit == rhs.showsEdit
            && lhs.copyFeedbackLabel == rhs.copyFeedbackLabel
            && lhs.copyFeedbackProgress == rhs.copyFeedbackProgress
    }

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 10) {
                MotionRecipeGlyph(subject: recipe.subject, role: recipe.role, finish: finish, highlighted: isHovered)
                    .frame(width: 24, height: 14)

                Text(recipe.name)
                    .lineLimit(1)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(finish.primaryInk)

                Spacer()

                if isCopied {
                    CopyFeedbackBadge(label: copyFeedbackLabel, progress: copyFeedbackProgress, finish: finish)
                } else if !showsEdit {
                    Text(recipe.timingBadge)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .font(.system(size: 10, weight: .regular).monospacedDigit())
                        .foregroundStyle(finish.secondaryInk)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .animation(MotionCurves.contentReveal, value: isCopied)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? finish.rowHoverFill : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                (isHovered && !finish.isFlatOLED) ? finish.specularTopHighlight.opacity(0.28) : Color.clear,
                                lineWidth: 0.5
                            )
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if showsEdit {
                Button(action: onEdit) {
                    HugeIcon(.draw, size: 11.5, lineWidth: 1.65)
                        .foregroundStyle(finish.primaryInk.opacity(0.86))
                        .frame(width: 26, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TactilePressStyle())
                .help("Edit Motion")
                .accessibilityLabel("Edit \(recipe.name)")
                .padding(.trailing, 3)
                .transition(.opacity)
            }
        }
        .animation(MotionCurves.hoverSpring, value: showsEdit)
        .onHover(perform: onHover)
        .contextMenu {
            Button("Edit Motion", action: onEdit)
            Button("Remove Motion", role: .destructive, action: onDelete)
        }
    }
}

/// Crisp tactile micro-press feedback for lightweight icon controls.
struct TactilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .animation(MotionCurves.tactilePress, value: configuration.isPressed)
    }
}

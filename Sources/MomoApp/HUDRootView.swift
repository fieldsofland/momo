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

                    case .armed, .recording, .confirmed:
                        trackpadCaptureContent(finish: finish)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: state.anchor.scaleAnchor)))
                    }
                }
                .compositingGroup()
            }
            .frame(width: cardSize.width, height: cardSize.height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(
                color: Color.black.opacity(state.phase == .standby ? 0.30 : 0.44),
                radius: state.phase == .standby ? 10 : 22,
                x: 0,
                y: state.phase == .standby ? 4 : 11
            )
            .padding(shadowInset)
            .animation(MotionCurves.morphSpring, value: state.phase)
            .animation(MotionCurves.hoverSpring, value: state.isHoveringPill)
            .onHover { hovering in
                if state.phase == .standby {
                    state.isHoveringPill = hovering
                } else {
                    state.isHoveringPill = false
                }
            }
        }
        .frame(width: panelSize.width, height: panelSize.height)
    }

    // MARK: - 1. Orbit Standby Corner Pill

    private func standbyPillContent(finish: MacBookFinish) -> some View {
        HStack(spacing: 7) {
            OrbitMarkView(finish: finish, size: 15.5, monochrome: false)

            Text(state.hotkeyChoice.shortLabel)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(finish.primaryInk.opacity(0.86))

            if state.isHoveringPill {
                Spacer(minLength: 2)

                Button {
                    state.armForNewTake(requireCleanRelease: true)
                } label: {
                    HugeIcon(.draw, size: 11.5, lineWidth: 1.65)
                        .foregroundStyle(finish.primaryInk.opacity(0.86))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(TactilePressStyle())
                .help("Draw Motion")

                Button {
                    state.openMenu()
                } label: {
                    HugeIcon(.presets, size: 11.5, lineWidth: 1.65)
                        .foregroundStyle(finish.secondaryInk)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(TactilePressStyle())
                .help("Motion Presets")
            }
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Capsule())
        .onTapGesture {
            state.armForNewTake(requireCleanRelease: true)
        }
    }

    // MARK: - 2. Pure MacBook Trackpad Surface + FactMachine Controls

    private func trackpadCaptureContent(finish: MacBookFinish) -> some View {
        ZStack {
            TrackpadCanvasView(state: state)
                .padding(7)

            VStack {
                // Top-left Locked badge (only when locked) & quiet top-right collapse button
                HStack {
                    if state.isHandsFreeLocked {
                        Text("Locked")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(finish.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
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
                    if state.phase == .recording {
                        DurationStatusCapsule(
                            durationMs: Int(round(state.liveElapsedMs)),
                            showCheck: false,
                            checkProgress: 0,
                            finish: finish
                        )
                    } else if state.phase == .confirmed {
                        let durMs = Int(round(state.currentAnalysis?.timing.scaledDurationMs ?? state.liveElapsedMs))
                        DurationStatusCapsule(
                            durationMs: durMs,
                            showCheck: state.showConfirmCheck,
                            checkProgress: state.checkDrawProgress,
                            finish: finish
                        )
                    } else if state.phase == .armed {
                        Text(state.isHandsFreeLocked
                             ? "Space to finish"
                             : "Hold \(state.hotkeyChoice.shortLabel) to draw")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(finish.secondaryInk.opacity(0.82))
                            .padding(.leading, 2)
                    }

                    Spacer()

                    if state.phase == .confirmed {
                        Button {
                            state.armForNewTake(requireCleanRelease: true)
                        } label: {
                            HStack(spacing: 4.5) {
                                HugeIcon(.redo, size: 11, lineWidth: 1.75)
                                Text("Redo")
                            }
                        }
                        .buttonStyle(MotionKeycapStyle(finish: finish))

                        if state.isOneShotCapture {
                            Button {
                                state.commitTake()
                            } label: {
                                Text("Send")
                            }
                            .buttonStyle(MotionKeycapStyle(finish: finish, prominent: true))
                        } else {
                            Button {
                                state.openMenu()
                            } label: {
                                HStack(spacing: 4.5) {
                                    HugeIcon(.presets, size: 11, lineWidth: 1.75)
                                    Text("Presets")
                                }
                            }
                            .buttonStyle(MotionKeycapStyle(finish: finish))
                        }
                    } else if state.phase == .armed {
                        Button {
                            state.openMenu()
                        } label: {
                            HStack(spacing: 4.5) {
                                HugeIcon(.presets, size: 11, lineWidth: 1.75)
                                Text("Presets")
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

    // MARK: - 3. Unified Divider-Free Presets Drawer (Same Etched Glass Hardware Assembly)

    private func presetsMenuContent(finish: MacBookFinish) -> some View {
        VStack(spacing: 0) {
            // Header inside chassis rim (42 pt)
            HStack(spacing: 6) {
                Text("Presets")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(finish.primaryInk)

                Spacer()

                Button {
                    state.armForNewTake(requireCleanRelease: true)
                } label: {
                    HStack(spacing: 4.5) {
                        HugeIcon(.draw, size: 11, lineWidth: 1.75)
                        Text("Draw")
                    }
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, prominent: true))

                Button {
                    state.openEditor()
                } label: {
                    HugeIcon(.plus, size: 10.5, lineWidth: 2.0)
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
                .help("New Easing or Spring")
                .accessibilityLabel("New Easing or Spring")

                Button {
                    state.enterStandby()
                } label: {
                    HugeIcon(.collapse, size: 10.5, lineWidth: 2.0)
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
            }
            .padding(.horizontal, 13)
            .padding(.top, 9)
            .padding(.bottom, 7)

            // Recessed etched-glass tray identical to the trackpad surface — ZERO Divider() lines!
            ZStack {
                EtchedGlassSurface(finish: finish, cornerRadius: 12)

                ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 1) {
                        ForEach(state.presets) { preset in
                            let isHovered = (state.hoveredPresetId == preset.id)
                            let showsEdit = isHovered && !preset.isBuiltIn
                            Button {
                                state.pickAndPastePreset(preset)
                            } label: {
                                HStack(spacing: 10) {
                                    miniCurveGlyph(preset: preset, finish: finish, highlighted: isHovered)
                                        .frame(width: 24, height: 14)

                                    Text(preset.name)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                        .foregroundStyle(finish.primaryInk)

                                    Spacer()

                                    HStack(spacing: 1.5) {
                                        Text("\(Int(round(preset.durationMs)))")
                                            .font(.system(size: 10.5, weight: .regular).monospacedDigit())
                                        Text("ms")
                                            .font(.system(size: 10, weight: .regular))
                                            .opacity(0.75)
                                    }
                                    .foregroundStyle(finish.secondaryInk)
                                    .padding(.trailing, showsEdit ? 23 : 0)
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isHovered ? finish.rowHoverFill : Color.clear)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(
                                                    isHovered ? finish.specularTopHighlight.opacity(0.28) : Color.clear,
                                                    lineWidth: 0.5
                                                )
                                        )
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .trailing) {
                                if showsEdit {
                                    Button {
                                        state.openEditor(preset)
                                    } label: {
                                        HugeIcon(.draw, size: 11.5, lineWidth: 1.65)
                                            .foregroundStyle(finish.primaryInk.opacity(0.86))
                                            .frame(width: 26, height: 28)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(TactilePressStyle())
                                    .help("Edit Preset")
                                    .accessibilityLabel("Edit \(preset.name)")
                                    .padding(.trailing, 3)
                                    .transition(.opacity)
                                }
                            }
                            .animation(MotionCurves.hoverSpring, value: showsEdit)
                            .onHover { inside in
                                state.hoveredPresetId = inside ? preset.id : (state.hoveredPresetId == preset.id ? nil : state.hoveredPresetId)
                            }
                            .contextMenu {
                                if !preset.isBuiltIn {
                                    Button("Edit Preset") {
                                        state.openEditor(preset)
                                    }
                                    Button("Remove Preset", role: .destructive) {
                                        state.deleteUserPreset(preset)
                                    }
                                }
                            }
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
                    // Returning from the editor: bring the saved preset into view
                    if let saved = state.activePresetId { proxy.scrollTo(saved) }
                }
                }
            }
            .padding(.horizontal, 7)

            // Machined hardware footer: 5 anodized finish samples (concentric ring on selected) + hotkey selector
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(MacBookFinish.allCases) { f in
                        let selected = (state.finish == f)
                        Button {
                            withAnimation(MotionCurves.hoverSpring) {
                                state.selectFinish(f)
                            }
                        } label: {
                            ZStack {
                                if selected {
                                    Circle()
                                        .strokeBorder(finish.primaryInk.opacity(0.65), lineWidth: 1.0)
                                        .frame(width: 15, height: 15)
                                }
                                Circle()
                                    .fill(f.swatchColor)
                                    .frame(width: 10.5, height: 10.5)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                Color.white.opacity(f.isLightFinish ? 0.55 : 0.22),
                                                lineWidth: 0.6
                                            )
                                    )
                            }
                            .frame(width: 15, height: 15)
                        }
                        .buttonStyle(TactilePressStyle())
                        .help(f.displayTitle)
                    }
                }

                Spacer()

                if !state.isAccessibilityGranted {
                    Button("Auto-Paste") {
                        HotkeyAndGestureGuard.openAccessibilitySettings()
                    }
                    .buttonStyle(TactilePressStyle())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(finish.accentColor)
                }

                Menu {
                    ForEach(HotkeyChoice.allCases) { choice in
                        Button {
                            state.selectHotkey(choice)
                        } label: {
                            if state.hotkeyChoice == choice {
                                Label(choice.displayTitle, systemImage: "checkmark")
                            } else {
                                Text(choice.displayTitle)
                            }
                        }
                    }
                } label: {
                    Text(state.hotkeyChoice.shortLabel)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(finish.secondaryInk)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
        }
    }

    // MARK: - Helpers

    private func miniCurveGlyph(preset: MotionPreset, finish: MacBookFinish, highlighted: Bool) -> some View {
        Canvas { ctx, size in
            var p = Path()
            let steps = 20
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let val: Double
                if preset.model == .spring, let s = preset.spring {
                    val = CurveMath.evalSpring(tSec: t * (preset.durationMs / 1000.0), mass: s.mass, stiffness: s.stiffness, damping: s.damping, initialVelocity: s.initialVelocity)
                } else if let b = preset.bezier {
                    val = CurveMath.evalCubicBezier(x: t, x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
                } else {
                    val = t
                }
                let x = CGFloat(t) * size.width
                let y = size.height - CGFloat(max(-0.1, min(1.2, val)) / 1.25) * size.height
                if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
            let strokeColor = highlighted ? finish.accentColor : finish.primaryInk.opacity(0.50)
            ctx.stroke(p, with: .color(strokeColor), style: StrokeStyle(lineWidth: highlighted ? 1.75 : 1.45, lineCap: .round, lineJoin: .round))
        }
    }

    private func aluminumShell(cornerRadius: CGFloat, finish: MacBookFinish) -> some View {
        ZStack {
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

/// Crisp tactile micro-press feedback for lightweight icon controls.
struct TactilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.12), value: configuration.isPressed)
    }
}

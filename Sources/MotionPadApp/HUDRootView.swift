import SwiftUI
import MotionPadCore

/// Ultra-distilled Wispr Flow-inspired MacBook Pro trackpad HUD.
/// Lives inside a fixed transparent click-through canvas so every expand, contract, and morph
/// runs at 120Hz on the GPU blooming smoothly inward from whichever screen edge it is snapped to.
public struct HUDRootView: View {
    @ObservedObject var state: MotionPadState
    public let panelSize: CGSize
    public let shadowInset: CGFloat

    public init(state: MotionPadState, panelSize: CGSize, shadowInset: CGFloat) {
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

            // Single unified morphing MacBook aluminum shell — never swaps windows or jumps frames!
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
                color: Color.black.opacity(state.phase == .standby ? 0.28 : 0.40),
                radius: state.phase == .standby ? 10 : 20,
                x: 0,
                y: state.phase == .standby ? 4 : 10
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

    // MARK: - 1. Wispr-Style Ultra-Minimal Micro-Pill

    private func standbyPillContent(finish: MacBookFinish) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(finish.primaryInk.opacity(0.55))
                .frame(width: 5.5, height: 5.5)

            Text(state.hotkeyChoice.shortLabel)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(finish.primaryInk.opacity(0.85))

            if state.isHoveringPill {
                Spacer(minLength: 2)

                Button {
                    state.armForNewTake(requireCleanRelease: true)
                } label: {
                    Image(systemName: "hand.point.up.left")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(finish.primaryInk.opacity(0.8))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(TactilePressStyle())
                .help("Draw Motion")

                Button {
                    state.openMenu()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 10, weight: .medium))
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

    // MARK: - 2. Pure MacBook Trackpad Surface (Zero Clutter)

    private func trackpadCaptureContent(finish: MacBookFinish) -> some View {
        ZStack {
            TrackpadCanvasView(state: state)
                .padding(7)

            // Whisper-quiet top-right dismiss & bottom telemetry overlaid seamlessly on the etched glass
            VStack {
                HStack {
                    if state.isHandsFreeLocked {
                        Text("Locked")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(finish.accentColor)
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
                            Image(systemName: "minus")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(finish.secondaryInk.opacity(0.75))
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(TactilePressStyle())
                        .padding(.trailing, 10)
                    }
                }
                .padding(.top, 9)

                Spacer()

                HStack(spacing: 8) {
                    Circle()
                        .fill(statusDot(finish: finish))
                        .frame(width: 5.5, height: 5.5)

                    Text(glassCaption)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(finish.primaryInk.opacity(0.72))
                        .lineLimit(1)

                    Spacer()

                    if state.phase == .confirmed {
                        Button("Redo") {
                            state.armForNewTake(requireCleanRelease: true)
                        }
                        .buttonStyle(TactilePressStyle())
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(finish.secondaryInk)

                        if state.isOneShotCapture {
                            Button("Send") {
                                state.commitTake()
                            }
                            .buttonStyle(TactilePressStyle())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(finish.accentColor)
                        } else {
                            Button("Presets") {
                                state.openMenu()
                            }
                            .buttonStyle(TactilePressStyle())
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(finish.secondaryInk)
                        }
                    } else if state.phase == .armed {
                        Button("Presets") {
                            state.openMenu()
                        }
                        .buttonStyle(TactilePressStyle())
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(finish.secondaryInk.opacity(0.8))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
    }

    // MARK: - 3. Distilled Presets Drawer (Always Blooms Inward)

    private func presetsMenuContent(finish: MacBookFinish) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Presets")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(finish.primaryInk)

                Spacer()

                Button("Draw") {
                    state.armForNewTake(requireCleanRelease: true)
                }
                .buttonStyle(TactilePressStyle())
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(finish.accentColor)
                .padding(.trailing, 8)

                Button {
                    state.enterStandby()
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(finish.secondaryInk)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(TactilePressStyle())
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)

            Divider().overlay(finish.subtleBorder)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(state.presets) { preset in
                        Button {
                            state.pickAndPastePreset(preset)
                        } label: {
                            HStack(spacing: 10) {
                                miniCurveGlyph(preset: preset, finish: finish)
                                    .frame(width: 24, height: 14)

                                Text(preset.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(finish.primaryInk)

                                Spacer()

                                Text("\(Int(round(preset.durationMs))) ms")
                                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                                    .foregroundStyle(finish.secondaryInk)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7.5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TactilePressStyle())
                        .contextMenu {
                            if !preset.isBuiltIn {
                                Button("Remove Preset", role: .destructive) {
                                    state.deleteUserPreset(preset)
                                }
                            }
                        }

                        Divider()
                            .overlay(finish.subtleBorder.opacity(0.4))
                            .padding(.leading, 47)
                    }
                }
            }

            if let last = state.lastTake, !last.isPreset {
                Divider().overlay(finish.subtleBorder)
                Button {
                    state.saveLastTakeAsPreset()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Save Last (\(state.primaryLabel(for: last.analysis)))")
                            .font(.system(size: 10.5, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(finish.accentColor)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactilePressStyle())
            }

            Divider().overlay(finish.subtleBorder)

            // Ultra-quiet hardware footer: 5 MacBook finishes + Hotkey
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    ForEach(MacBookFinish.allCases) { f in
                        Button {
                            withAnimation(MotionCurves.hoverSpring) {
                                state.selectFinish(f)
                            }
                        } label: {
                            Circle()
                                .fill(f.swatchColor)
                                .frame(width: 9.5, height: 9.5)
                                .overlay(
                                    Circle().strokeBorder(
                                        state.finish == f ? finish.accentColor : finish.subtleBorder,
                                        lineWidth: state.finish == f ? 1.5 : 0.7
                                    )
                                )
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
                    .font(.system(size: 9.5, weight: .semibold))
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
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(finish.secondaryInk)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Helpers

    private func miniCurveGlyph(preset: MotionPreset, finish: MacBookFinish) -> some View {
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
            ctx.stroke(p, with: .color(finish.primaryInk.opacity(0.72)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
    }

    private func statusDot(finish: MacBookFinish) -> Color {
        switch state.phase {
        case .recording: return finish.accentColor
        case .armed: return Color(red: 0.34, green: 0.85, blue: 0.64)
        case .confirmed: return Color(red: 0.36, green: 0.72, blue: 0.98)
        default: return finish.secondaryInk
        }
    }

    private var glassCaption: String {
        switch state.phase {
        case .recording:
            let count = max(1, state.activeTouches.count)
            return count == 1 ? "\(Int(round(state.liveElapsedMs))) ms" : "\(count) fingers / \(Int(round(state.liveElapsedMs))) ms"
        case .armed:
            return "Hold \(state.hotkeyChoice.shortLabel) to draw"
        case .confirmed:
            return state.statusLine
        default:
            return ""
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
                .opacity(finish.isLightFinish ? 0.055 : 0.04)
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
                    lineWidth: 1.1
                )
        }
    }
}

/// Subtle Emil Kowalski-style tactile button press feedback (0.97 scale, crisp settle).
struct TactilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.12), value: configuration.isPressed)
    }
}

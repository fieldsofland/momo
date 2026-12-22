import SwiftUI
import AppKit
import MomoCore

/// Easing and spring editor. Shares the drawer's hardware: aluminum deck, one etched-glass tray, tactile keycaps.
struct CurveEditorView: View {
    @ObservedObject var state: MomoState
    @ObservedObject var model: CurveEditorModel
    @Namespace private var modeNamespace

    private var finish: MacBookFinish { state.finish }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 13)
                .padding(.top, 7)
                .padding(.bottom, 5)

            CurveEditorStage(model: model, finish: finish)
                .padding(.horizontal, 7)

            Group {
                switch model.mode {
                case .easing: easingControls.transition(.opacity)
                case .spring: springControls.transition(.opacity)
                }
            }
            .frame(height: model.mode == .easing ? 28 : 42)
            .padding(.horizontal, 13)
            .padding(.top, 8)

            footer
                .padding(.horizontal, 13)
                .padding(.top, 7)
                .padding(.bottom, 8)
        }
        .animation(MotionCurves.contentReveal, value: model.mode)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(CurveEditorModel.Mode.allCases, id: \.self) { mode in
                    let selected = model.mode == mode
                    Button {
                        model.selectMode(mode)
                    } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? finish.primaryInk : finish.secondaryInk)
                            .frame(width: 62, height: 20)
                            .background {
                                if selected {
                                    KeycapFace(finish: finish, cornerRadius: 5.5)
                                        .matchedGeometryEffect(id: "mode", in: modeNamespace)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(RecessedWell(finish: finish))
            .frame(height: 28)

            Spacer()

            Button {
                state.enterStandby()
            } label: {
                HugeIcon(.collapse, size: 10.5, lineWidth: 2.0)
            }
            .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
            .help("Collapse")
            .accessibilityLabel("Collapse")
        }
    }

    // MARK: - Easing Fields (Figma-Style Inline Scrubbable Icon Inputs)

    private var easingControls: some View {
        HStack(spacing: 5) {
            easingField("X1", icon: .x1, \.x1, range: 0...1)
            easingField("Y1", icon: .y1, \.y1, range: BezierControlPoints.yRange)
            easingField("X2", icon: .x2, \.x2, range: 0...1)
            easingField("Y2", icon: .y2, \.y2, range: BezierControlPoints.yRange)
            NumericField(
                label: "Preview Speed in Milliseconds",
                icon: .duration,
                value: model.easingDurationMs,
                readValue: { model.easingDurationMs },
                range: CurveEditorModel.durationRange,
                step: 5,
                scrubSensitivity: 1.5,
                fineSensitivity: 0.4,
                coarseStep: 25,
                decimals: 0...0,
                suffix: "ms",
                finish: finish,
                onPaste: model.applyPastedCurve,
                onChange: { value in
                    model.easingDurationMs = value
                },
                onEnd: {
                    model.replay()
                }
            )
            .frame(width: 82)
            .help("Preview Speed (Not Saved on Easing Curves)")
        }
    }

    private func easingField(
        _ label: String,
        icon: ScrubIconKind,
        _ key: WritableKeyPath<BezierControlPoints, Double>,
        range: ClosedRange<Double>
    ) -> some View {
        NumericField(
            label: label,
            icon: icon,
            value: model.points[keyPath: key],
            readValue: { model.points[keyPath: key] },
            range: range,
            step: 0.01,
            scrubSensitivity: 0.003,
            fineSensitivity: 0.001,
            coarseStep: 0.05,
            decimals: 2...4,
            finish: finish,
            onPaste: model.applyPastedCurve,
            onChange: { value in
                model.points[keyPath: key] = value
            },
            onEnd: {
                model.replay()
            }
        )
    }

    // MARK: - Spring Channels (Figma-Style Scrubbable Icon Inputs)

    private var springControls: some View {
        HStack(spacing: 6) {
            springChannel("Stiffness", icon: .stiffness, \.stiffness, range: CurveEditorModel.stiffnessRange, step: 1, scrub: 1.2, fine: 0.3, coarse: 10, decimals: 0...1)
            springChannel("Damping", icon: .damping, \.damping, range: CurveEditorModel.dampingRange, step: 0.1, scrub: 0.12, fine: 0.03, coarse: 1.0, decimals: 0...1)
            springChannel("Mass", icon: .mass, \.mass, range: CurveEditorModel.massRange, step: 0.05, scrub: 0.006, fine: 0.002, coarse: 0.1, decimals: 1...2)
            springChannel("Velocity", icon: .velocity, \.initialVelocity, range: CurveEditorModel.velocityRange, step: 0.1, scrub: 0.03, fine: 0.01, coarse: 0.5, decimals: 1...1)
        }
    }

    private func springChannel(
        _ label: String,
        icon: ScrubIconKind,
        _ key: WritableKeyPath<SpringPhysics, Double>,
        range: ClosedRange<Double>,
        step: Double,
        scrub: Double,
        fine: Double,
        coarse: Double,
        decimals: ClosedRange<Int>
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            caption(label)
            NumericField(
                label: label,
                icon: icon,
                value: model.spring[keyPath: key],
                readValue: { model.spring[keyPath: key] },
                range: range,
                step: step,
                scrubSensitivity: scrub,
                fineSensitivity: fine,
                coarseStep: coarse,
                decimals: decimals,
                finish: finish,
                onPaste: model.applyPastedCurve,
                onChange: { value in
                    model.spring[keyPath: key] = value
                },
                onEnd: {
                    model.replay()
                }
            )
        }
    }

    private func caption(_ text: String) -> Text {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(finish.secondaryInk)
    }

    // MARK: - Name & Save

    private var footer: some View {
        HStack(spacing: 6) {
            EditorField(
                text: model.name,
                placeholder: "Curve Name",
                label: "Curve Name",
                finish: finish,
                warning: model.isNameInUse ? "Name In Use" : nil,
                onEdit: { text in
                    if model.applyPastedCurve(text) { return true }
                    model.name = text
                    return false
                },
                onSubmit: { state.saveEditor() }
            )
            .frame(height: 24)

            Button("Cancel") { state.closeEditor() }
                .buttonStyle(MotionKeycapStyle(finish: finish))

            Button("Save") { state.saveEditor() }
                .buttonStyle(MotionKeycapStyle(finish: finish, prominent: true))
                .disabled(!model.canSave)
                .opacity(model.canSave ? 1 : 0.45)
        }
    }
}

// MARK: - Etched-Glass Stage (Plot + Preview Rail)

private struct CurveEditorStage: View {
    @ObservedObject var model: CurveEditorModel
    let finish: MacBookFinish

    @State private var hoveredHandle: CurveEditorModel.Handle? = nil
    @State private var drag: DragSession? = nil
    @State private var snappedAngleDeg: Int? = nil

    private struct DragSession {
        let handle: CurveEditorModel.Handle
        /// Plot mapping from when the drag began, so a stretching axis never feeds back into the value
        let plot: PlotGeometry
        let grabOffset: CGSize
    }

    private static let railHeight: CGFloat = 32

    var body: some View {
        GeometryReader { geo in
            let sampled = model.sampledCurveData()
            let plot = PlotGeometry(
                size: CGSize(width: geo.size.width, height: max(1, geo.size.height - Self.railHeight)),
                valueRange: valueRange(sampled)
            )
            let rail = RailGeometry(
                width: geo.size.width,
                y: geo.size.height - Self.railHeight * 0.5 - 2,
                low: min(-0.08, sampled.minValue),
                high: max(1.22, sampled.maxValue)
            )

            ZStack(alignment: .topLeading) {
                EtchedGlassSurface(finish: finish, cornerRadius: 12)

                StaticCurvePlotCanvas(
                    mode: model.mode,
                    points: model.points,
                    spring: model.spring,
                    plotSpanMs: model.plotSpanMs,
                    plot: plot,
                    rail: rail,
                    finish: finish,
                    values: sampled.values
                )
                .equatable()
                .allowsHitTesting(false)

                if model.mode == .easing {
                    tangentHandles(plot: plot)
                        .transition(.opacity)
                }

                MotionSpecimen(finish: finish, isPlaying: model.isPlaying) { date in
                    let frame = model.previewFrame(at: date)
                    let value = model.value(atMs: frame.ms)
                    return MotionSpecimen.Pose(
                        dot: plot.point(t: frame.ms / max(1e-6, model.plotSpanMs), value: value),
                        card: CGPoint(x: rail.x(value), y: rail.y),
                        opacity: frame.opacity
                    )
                }
                .allowsHitTesting(false)

                statusText
                    .allowsHitTesting(false)

                // Click the preview rail anytime for an extra replay pass
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: geo.size.width, height: Self.railHeight)
                    .offset(y: geo.size.height - Self.railHeight)
                    .onTapGesture { model.replay() }

                if model.mode == .easing {
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: plot.size.width, height: plot.size.height)
                        .gesture(handleDrag(plot: plot))
                        .onContinuousHover { phase in
                            if case .active(let location) = phase {
                                hoveredHandle = nearestHandle(to: location, plot: plot)
                            } else {
                                hoveredHandle = nil
                            }
                        }
                        .accessibilityHidden(true) // the numeric fields expose the same values
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    /// Generous headroom by default, stretching further for extreme handles or bouncy springs so nothing clips.
    private func valueRange(_ sampled: CurveEditorModel.SampledCurveData) -> ClosedRange<Double> {
        switch model.mode {
        case .easing:
            let p = model.points
            return min(-0.4, p.y1, p.y2)...max(1.5, p.y1, p.y2)
        case .spring:
            return min(-0.12, sampled.minValue - 0.06)...max(1.35, sampled.maxValue + 0.08)
        }
    }

    @ViewBuilder
    private var statusText: some View {
        Group {
            if let error = model.saveError {
                Text(error)
                    .foregroundStyle(finish.accentColor)
                    .lineLimit(3)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(finish.chassisGradient[0], in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else if model.mode == .spring {
                HStack(spacing: 4) {
                    Text("Settles In")
                        .foregroundStyle(finish.secondaryInk)
                    Text("\(Int(model.settleMs.rounded())) ms")
                        .monospacedDigit()
                        .foregroundStyle(finish.primaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(.system(size: 10, weight: .medium))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    // MARK: Tangent Handles

    private func tangentHandles(plot: PlotGeometry) -> some View {
        let p1 = plot.point(t: model.points.x1, value: model.points.y1)
        let p2 = plot.point(t: model.points.x2, value: model.points.y2)
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: plot.point(t: 0, value: 0))
                path.addLine(to: p1)
                path.move(to: plot.point(t: 1, value: 1))
                path.addLine(to: p2)
            }
            .stroke(finish.primaryInk.opacity(0.24), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))

            handleKnob(.p1).position(p1)
            handleKnob(.p2).position(p2)

            if let active = model.activeHandle {
                let at = active == .p1 ? p1 : p2
                let x = active == .p1 ? model.points.x1 : model.points.x2
                let y = active == .p1 ? model.points.y1 : model.points.y2
                let coordText = snappedAngleDeg.map { String(format: "%.2f, %.2f  %d°", x, y, $0) }
                    ?? String(format: "%.2f, %.2f", x, y)
                Text(coordText)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(finish.primaryInk)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 76, minHeight: 20)
                    .fixedSize()
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(finish.chassisGradient[0])
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(finish.specularTopHighlight, lineWidth: 0.75)
                            )
                            .shadow(color: Color.black.opacity(0.3), radius: 4, x: 0, y: 2)
                    )
                    // Sits beside the handle and flips sides before it can leave the glass
                    .position(
                        x: at.x + (at.x + 114 > plot.size.width ? -60 : 60),
                        y: max(16, min(plot.size.height - 14, at.y))
                    )
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(MotionCurves.hoverSpring, value: model.activeHandle)
    }

    private func handleKnob(_ handle: CurveEditorModel.Handle) -> some View {
        let raised = model.activeHandle == handle || (model.activeHandle == nil && hoveredHandle == handle)
        return Circle()
            .fill(finish.primaryInk.opacity(raised ? 0.94 : 0.72))
            .overlay(
                Circle()
                    .strokeBorder(finish.chassisGradient[0].opacity(0.90), lineWidth: 1.25)
            )
            .frame(width: 9.5, height: 9.5)
            .scaleEffect(raised ? 1.18 : 1.0)
            .animation(MotionCurves.hoverSpring, value: raised)
    }

    private func nearestHandle(to location: CGPoint, plot: PlotGeometry) -> CurveEditorModel.Handle? {
        let p1 = plot.point(t: model.points.x1, value: model.points.y1)
        let p2 = plot.point(t: model.points.x2, value: model.points.y2)
        let d1 = hypot(location.x - p1.x, location.y - p1.y)
        let d2 = hypot(location.x - p2.x, location.y - p2.y)
        guard min(d1, d2) <= 26 else { return nil }
        // P2 draws on top, so it wins a tie
        return d1 < d2 ? .p1 : .p2
    }

    private func handleDrag(plot: PlotGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { gesture in
                if drag == nil {
                    // Leave any text field first so its pending value cannot overwrite the drag
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    guard let handle = nearestHandle(to: gesture.startLocation, plot: plot) else { return }
                    let at = handle == .p1
                        ? plot.point(t: model.points.x1, value: model.points.y1)
                        : plot.point(t: model.points.x2, value: model.points.y2)
                    drag = DragSession(
                        handle: handle,
                        plot: plot,
                        grabOffset: CGSize(width: at.x - gesture.startLocation.x, height: at.y - gesture.startLocation.y)
                    )
                    model.activeHandle = handle
                }
                guard let drag, gesture.translation != .zero else { return }
                let rawPt = CGPoint(
                    x: gesture.location.x + drag.grabOffset.width,
                    y: gesture.location.y + drag.grabOffset.height
                )
                let target = drag.plot.value(at: rawPt)
                var x = (min(1, max(0, target.t)) * 100).rounded() / 100
                let range = CurveEditorModel.handleYRange
                var y = (min(range.upperBound, max(range.lowerBound, target.value)) * 100).rounded() / 100

                // Shift snaps tangent arm cleanly to 0° (horizontal) or 90° (vertical) from its anchor
                if NSEvent.modifierFlags.contains(.shift) {
                    let anchorPt = drag.handle == .p1
                        ? drag.plot.point(t: 0, value: 0)
                        : drag.plot.point(t: 1, value: 1)
                    let dx = abs(rawPt.x - anchorPt.x)
                    let dy = abs(rawPt.y - anchorPt.y)
                    if dx >= dy {
                        y = drag.handle == .p1 ? 0.0 : 1.0
                        snappedAngleDeg = 0
                    } else {
                        x = drag.handle == .p1 ? 0.0 : 1.0
                        snappedAngleDeg = 90
                    }
                } else {
                    snappedAngleDeg = nil
                }

                switch drag.handle {
                case .p1: (model.points.x1, model.points.y1) = (x, y)
                case .p2: (model.points.x2, model.points.y2) = (x, y)
                }
            }
            .onEnded { _ in
                if drag != nil { model.replay() }
                drag = nil
                snappedAngleDeg = nil
                model.activeHandle = nil
            }
    }
}

private struct StaticCurvePlotCanvas: View, Equatable {
    let mode: CurveEditorModel.Mode
    let points: BezierControlPoints
    let spring: SpringPhysics
    let plotSpanMs: Double
    let plot: PlotGeometry
    let rail: RailGeometry
    let finish: MacBookFinish
    let values: [Double]

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.mode == rhs.mode
            && lhs.points == rhs.points
            && lhs.spring == rhs.spring
            && lhs.plotSpanMs == rhs.plotSpanMs
            && lhs.plot == rhs.plot
            && lhs.rail == rhs.rail
            && lhs.finish == rhs.finish
    }

    var body: some View {
        Canvas { ctx, _ in
            drawGrid(&ctx)
            drawCurve(&ctx)
            drawRail(&ctx)
        }
    }

    private func drawGrid(_ ctx: inout GraphicsContext) {
        func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, dash: [CGFloat] = []) {
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 0.75, dash: dash))
        }
        let top = plot.inset.height - 4
        let bottom = plot.size.height - plot.inset.height + 4

        // Time gridlines: quarters for easing, round milliseconds for springs
        let ticks: [(t: Double, label: String?)]
        if mode == .easing {
            ticks = (0...4).map { (Double($0) / 4.0, nil) }
        } else {
            let span = max(1, plotSpanMs)
            let step = [50.0, 100, 200, 250, 500, 1000, 2000, 5000].first { span / $0 <= 5.5 } ?? 10_000
            ticks = stride(from: 0, through: span, by: step).map { ($0 / span, $0 == 0 ? nil : "\(Int($0))") }
        }
        for tick in ticks {
            let x = plot.point(t: tick.t, value: 0).x
            line(CGPoint(x: x, y: top), CGPoint(x: x, y: bottom), finish.padGridLine)
            if let label = tick.label {
                let text = ctx.resolve(
                    Text(label)
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(finish.secondaryInk.opacity(0.8))
                )
                ctx.draw(text, at: CGPoint(x: x + 3, y: bottom), anchor: .bottomLeading)
            }
        }

        // Start and target hairlines
        line(plot.point(t: 0, value: 0), plot.point(t: 1, value: 0), finish.primaryInk.opacity(0.12))
        line(plot.point(t: 0, value: 1), plot.point(t: 1, value: 1), finish.primaryInk.opacity(0.22), dash: [3, 3])
    }

    private func drawCurve(_ ctx: inout GraphicsContext) {
        guard values.count >= 2 else { return }
        var path = Path()
        let denom = Double(values.count - 1)
        for (i, value) in values.enumerated() {
            let p = plot.point(t: Double(i) / denom, value: value)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        ctx.stroke(
            path,
            with: .color(finish.settledCurveInk.opacity(0.84)),
            style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawRail(_ ctx: inout GraphicsContext) {
        let grooveWidth = max(1, rail.width - (rail.inset - 13) * 2)
        let groove = CGRect(x: rail.inset - 13, y: rail.y - 2, width: grooveWidth, height: 4)
        ctx.fill(Path(roundedRect: groove, cornerRadius: 2), with: .color(finish.recessedCapsuleFill))
        for (value, color) in [(0.0, finish.primaryInk.opacity(0.22)), (1.0, finish.primaryInk.opacity(0.38))] {
            let tick = CGRect(x: rail.x(value) - 0.5, y: rail.y - 11, width: 1, height: 22)
            ctx.fill(Path(tick), with: .color(color))
        }
    }
}

private struct PlotGeometry: Equatable {
    let size: CGSize
    let valueRange: ClosedRange<Double>
    let inset = CGSize(width: 18, height: 12)

    func point(t: Double, value: Double) -> CGPoint {
        let span = max(1e-6, valueRange.upperBound - valueRange.lowerBound)
        let plotW = max(1, size.width - inset.width * 2)
        let plotH = max(1, size.height - inset.height * 2)
        return CGPoint(
            x: inset.width + CGFloat(t) * plotW,
            y: inset.height + CGFloat((valueRange.upperBound - value) / span) * plotH
        )
    }

    func value(at point: CGPoint) -> (t: Double, value: Double) {
        let span = max(1e-6, valueRange.upperBound - valueRange.lowerBound)
        let plotW = max(1, size.width - inset.width * 2)
        let plotH = max(1, size.height - inset.height * 2)
        return (
            Double((point.x - inset.width) / plotW),
            valueRange.upperBound - Double((point.y - inset.height) / plotH) * span
        )
    }
}

/// Maps travel onto the preview rail, compressing it just enough that overshoot stays on the glass.
private struct RailGeometry: Equatable {
    let width: CGFloat
    let y: CGFloat
    let low: Double
    let high: Double
    let inset: CGFloat = 28

    func x(_ value: Double) -> CGFloat {
        let span = max(1e-6, high - low)
        let railW = max(1, width - inset * 2)
        return inset + CGFloat((value - low) / span) * railW
    }
}

// MARK: - Live Motion Preview

/// The traveling curve dot and the specimen card. A display link moves two small AppKit views directly,
/// because animating them through SwiftUI re-lays out the entire panel on every frame.
private struct MotionSpecimen: NSViewRepresentable {
    struct Pose {
        let dot: CGPoint
        let card: CGPoint
        let opacity: Double
    }

    let finish: MacBookFinish
    let isPlaying: Bool
    let pose: @MainActor (Date) -> Pose

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ surface: Surface, context: Context) {
        surface.update(finish: finish, isPlaying: isPlaying, pose: pose)
    }

    static func dismantleNSView(_ surface: Surface, coordinator: ()) {
        surface.stop()
    }

    final class Surface: NSView {
        private let dot = DotView(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
        private let card = CardView(frame: CGRect(x: 0, y: 0, width: 44, height: 36))
        private var link: CADisplayLink?
        private var isPlaying = false
        private var pose: (@MainActor (Date) -> Pose)?

        override var isFlipped: Bool { true }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            addSubview(dot)
            addSubview(card)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        func update(finish: MacBookFinish, isPlaying: Bool, pose: @escaping @MainActor (Date) -> Pose) {
            dot.finish = finish
            card.finish = finish
            self.pose = pose
            self.isPlaying = isPlaying
            link?.isPaused = !isPlaying
            applyPose()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            let link = displayLink(target: self, selector: #selector(applyPose))
            link.isPaused = !isPlaying
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        @objc private func applyPose() {
            guard let pose = pose?(Date()) else { return }
            for (view, center) in [(dot, pose.dot), (card, pose.card)] as [(NSView, CGPoint)] {
                view.setFrameOrigin(CGPoint(x: center.x - view.frame.width * 0.5, y: center.y - view.frame.height * 0.5))
                view.alphaValue = pose.opacity
            }
        }
    }

    class SpecimenView: NSView {
        var finish: MacBookFinish = .spaceBlack {
            didSet { if finish != oldValue { needsDisplay = true } }
        }
        override var isFlipped: Bool { true }
        override var wantsUpdateLayer: Bool { false }

        override init(frame: CGRect) {
            super.init(frame: frame)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    }

    final class DotView: SpecimenView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor(finish.chassisGradient[0]).withAlphaComponent(0.92).setFill()
            NSBezierPath(ovalIn: CGRect(x: bounds.midX - 4.0, y: bounds.midY - 4.0, width: 8.0, height: 8.0)).fill()
            NSColor(finish.primaryInk).withAlphaComponent(0.88).setFill()
            NSBezierPath(ovalIn: CGRect(x: bounds.midX - 2.75, y: bounds.midY - 2.75, width: 5.5, height: 5.5)).fill()
        }
    }

    final class CardView: SpecimenView {
        override func draw(_ dirtyRect: NSRect) {
            let rect = CGRect(x: bounds.midX - 14, y: bounds.midY - 10, width: 28, height: 20)
            let shape = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            let (top, bottom) = finish.isLightFinish
                ? (NSColor(white: 0.99, alpha: 1), NSColor(white: 0.93, alpha: 1))
                : (NSColor(white: 0.40, alpha: 1), NSColor(white: 0.30, alpha: 1))

            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
            shadow.shadowBlurRadius = 5
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.set()
            bottom.setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()

            NSGradient(starting: top, ending: bottom)?.draw(in: shape, angle: 90)
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.375, dy: 0.375), xRadius: 4.625, yRadius: 4.625)
            edge.lineWidth = 0.75
            NSColor(finish.specularTopHighlight).setStroke()
            edge.stroke()

            let ink = NSColor(finish.primaryInk)
            for (y, width, opacity) in [(5.0, 9.0, 0.65), (9.5, 15.0, 0.28)] {
                ink.withAlphaComponent(opacity).setFill()
                NSBezierPath(
                    roundedRect: CGRect(x: rect.minX + 5, y: rect.minY + y, width: width, height: 2),
                    xRadius: 1,
                    yRadius: 1
                ).fill()
            }
        }
    }
}

// MARK: - Editor Hardware Primitives

struct RecessedWell: View {
    let finish: MacBookFinish
    var cornerRadius: CGFloat = 7
    var highlight: Color? = nil

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(finish.recessedCapsuleFill)
            if !finish.isFlatOLED {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(finish.isLightFinish ? 0.18 : 0.48),
                                Color.clear,
                                finish.specularTopHighlight.opacity(finish.isLightFinish ? 0.65 : 0.16)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            }
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder((highlight ?? .clear).opacity(0.75), lineWidth: 1)
        }
        .animation(MotionCurves.hoverSpring, value: highlight)
    }
}

struct KeycapFace: View {
    let finish: MacBookFinish
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            if finish.isFlatOLED {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(0.15))
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LinearGradient(colors: [finish.keycapFaceTop, finish.keycapFaceBottom], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [finish.keycapInnerTop, Color.clear, finish.keycapInnerBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .padding(0.5)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(finish.keycapHairline, lineWidth: 0.6)
            }
        }
        .shadow(color: finish.keycapDropShadow, radius: 1.5, x: 0, y: 1)
    }
}

// MARK: - Figma-Style Scrubbable Icon Badges

enum ScrubIconKind {
    case x1, y1, x2, y2, duration, stiffness, damping, mass, velocity, stagger, offset, blur
}

/// Crisp vector glyph inside the left side of each numeric pill with a generous hitbox and real AppKit
/// `NSCursor.resizeLeftRight` (`↔`) cursor tracking + smooth global horizontal scrubbing.
private struct ScrubIconBadge: View {
    let kind: ScrubIconKind
    let value: Double
    let readValue: (() -> Double)?
    let range: ClosedRange<Double>
    let step: Double
    let sensitivity: Double
    let fineSensitivity: Double
    let coarseStep: Double
    let finish: MacBookFinish
    let onScrubChange: (Double) -> Void
    let onScrubEnd: () -> Void
    @Binding var isScrubbing: Bool

    @State private var isHovered = false

    var body: some View {
        ZStack {
            iconGlyph
                .foregroundStyle(isScrubbing ? finish.primaryInk : (isHovered ? finish.primaryInk.opacity(0.92) : finish.secondaryInk.opacity(0.84)))
                .allowsHitTesting(false)

            ScrubHitView(
                value: value,
                readValue: readValue,
                range: range,
                step: step,
                sensitivity: sensitivity,
                fineSensitivity: fineSensitivity,
                coarseStep: coarseStep,
                onHoverChange: { hovering in isHovered = hovering },
                onScrubStateChange: { scrubbing in isScrubbing = scrubbing },
                onScrubChange: onScrubChange,
                onScrubEnd: onScrubEnd
            )
        }
        .frame(width: badgeWidth, height: 24)
    }

    private var badgeWidth: CGFloat {
        switch kind {
        case .x1, .y1, .x2, .y2: return 22
        case .duration, .stiffness, .damping, .mass, .velocity, .stagger, .offset, .blur: return 24
        }
    }

    @ViewBuilder
    private var iconGlyph: some View {
        switch kind {
        case .x1:
            Text("X1").font(.system(size: 8.5, weight: .semibold, design: .monospaced))
        case .y1:
            Text("Y1").font(.system(size: 8.5, weight: .semibold, design: .monospaced))
        case .x2:
            Text("X2").font(.system(size: 8.5, weight: .semibold, design: .monospaced))
        case .y2:
            Text("Y2").font(.system(size: 8.5, weight: .semibold, design: .monospaced))
        case .duration:
            // Tiny crisp stopwatch/clock vector icon
            Canvas { ctx, sz in
                let r = min(sz.width, sz.height) * 0.34
                let c = CGPoint(x: sz.width * 0.5, y: sz.height * 0.54)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                           with: .foreground, style: StrokeStyle(lineWidth: 1.25))
                var top = Path()
                top.move(to: CGPoint(x: c.x - 1.5, y: c.y - r - 1.6))
                top.addLine(to: CGPoint(x: c.x + 1.5, y: c.y - r - 1.6))
                ctx.stroke(top, with: .foreground, style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
                var hands = Path()
                hands.move(to: CGPoint(x: c.x, y: c.y - r * 0.55))
                hands.addLine(to: c)
                hands.addLine(to: CGPoint(x: c.x + r * 0.45, y: c.y + r * 0.15))
                ctx.stroke(hands, with: .foreground, style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 13, height: 13)
        case .stiffness:
            // Tiny spring coil zigzag
            Canvas { ctx, sz in
                var p = Path()
                let y = sz.height * 0.5
                p.move(to: CGPoint(x: 1.5, y: y))
                p.addLine(to: CGPoint(x: 3.5, y: y - 3.2))
                p.addLine(to: CGPoint(x: 5.8, y: y + 3.2))
                p.addLine(to: CGPoint(x: 8.2, y: y - 3.2))
                p.addLine(to: CGPoint(x: 10.2, y: y + 3.2))
                p.addLine(to: CGPoint(x: 11.8, y: y))
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 13, height: 13)
        case .damping:
            // Tiny damped sine wave
            Canvas { ctx, sz in
                var p = Path()
                let mid = sz.height * 0.5
                p.move(to: CGPoint(x: 1.5, y: mid))
                p.addQuadCurve(to: CGPoint(x: 5.5, y: mid), control: CGPoint(x: 3.5, y: mid - 4.5))
                p.addQuadCurve(to: CGPoint(x: 9.0, y: mid), control: CGPoint(x: 7.25, y: mid + 2.6))
                p.addQuadCurve(to: CGPoint(x: 11.8, y: mid), control: CGPoint(x: 10.4, y: mid - 1.1))
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 13, height: 13)
        case .mass:
            // Tiny solid calibration weight
            Canvas { ctx, sz in
                var body = Path()
                body.move(to: CGPoint(x: 4.0, y: 4.8))
                body.addLine(to: CGPoint(x: 9.0, y: 4.8))
                body.addLine(to: CGPoint(x: 10.6, y: 10.5))
                body.addLine(to: CGPoint(x: 2.4, y: 10.5))
                body.closeSubpath()
                ctx.stroke(body, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
                ctx.stroke(Path(ellipseIn: CGRect(x: 5.0, y: 2.0, width: 3.0, height: 2.8)),
                           with: .foreground, style: StrokeStyle(lineWidth: 1.15))
            }
            .frame(width: 13, height: 13)
        case .velocity:
            // Tiny forward velocity chevron arrow
            Canvas { ctx, sz in
                var p = Path()
                p.move(to: CGPoint(x: 2.0, y: 6.5))
                p.addLine(to: CGPoint(x: 10.5, y: 6.5))
                p.move(to: CGPoint(x: 7.5, y: 3.5))
                p.addLine(to: CGPoint(x: 10.5, y: 6.5))
                p.addLine(to: CGPoint(x: 7.5, y: 9.5))
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 13, height: 13)
        case .stagger:
            // Staggered horizontal bars
            Canvas { ctx, _ in
                var p = Path()
                p.move(to: CGPoint(x: 2.0, y: 3.5)); p.addLine(to: CGPoint(x: 8.5, y: 3.5))
                p.move(to: CGPoint(x: 3.8, y: 6.5)); p.addLine(to: CGPoint(x: 10.3, y: 6.5))
                p.move(to: CGPoint(x: 5.5, y: 9.5)); p.addLine(to: CGPoint(x: 11.5, y: 9.5))
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            }
            .frame(width: 13, height: 13)
        case .offset:
            // Vertical travel arrow
            Canvas { ctx, _ in
                var p = Path()
                p.move(to: CGPoint(x: 6.5, y: 10.8)); p.addLine(to: CGPoint(x: 6.5, y: 2.4))
                p.move(to: CGPoint(x: 3.8, y: 5.0)); p.addLine(to: CGPoint(x: 6.5, y: 2.4)); p.addLine(to: CGPoint(x: 9.2, y: 5.0))
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 13, height: 13)
        case .blur:
            // Concentric soft focus rings
            Canvas { ctx, _ in
                ctx.stroke(Path(ellipseIn: CGRect(x: 2.2, y: 2.2, width: 8.6, height: 8.6)),
                           with: .foreground, style: StrokeStyle(lineWidth: 0.9, dash: [1.5, 1.5]))
                ctx.stroke(Path(ellipseIn: CGRect(x: 4.5, y: 4.5, width: 4.0, height: 4.0)),
                           with: .foreground, style: StrokeStyle(lineWidth: 1.2))
            }
            .frame(width: 13, height: 13)
        }
    }
}

/// Real AppKit cursor-rect & mouse-tracking view so `NSCursor.resizeLeftRight` (`↔`) works reliably
/// inside a floating NSPanel even right beside an NSTextField, and tracks smoothly across the full screen.
private struct ScrubHitView: NSViewRepresentable {
    let value: Double
    let readValue: (() -> Double)?
    let range: ClosedRange<Double>
    let step: Double
    let sensitivity: Double
    let fineSensitivity: Double
    let coarseStep: Double
    let onHoverChange: (Bool) -> Void
    let onScrubStateChange: (Bool) -> Void
    let onScrubChange: (Double) -> Void
    let onScrubEnd: () -> Void

    func makeNSView(context: Context) -> ScrubNSView { ScrubNSView() }

    func updateNSView(_ view: ScrubNSView, context: Context) {
        view.value = value
        view.readValue = readValue
        view.range = range
        view.step = step
        view.sensitivity = sensitivity
        view.fineSensitivity = fineSensitivity
        view.coarseStep = coarseStep
        view.onHoverChange = onHoverChange
        view.onScrubStateChange = onScrubStateChange
        view.onScrubChange = onScrubChange
        view.onScrubEnd = onScrubEnd
    }

    final class ScrubNSView: NSView {
        var value: Double = 0
        var readValue: (() -> Double)?
        var range: ClosedRange<Double> = 0...1
        var step: Double = 0.01
        var sensitivity: Double = 0.003
        var fineSensitivity: Double = 0.001
        var coarseStep: Double = 0.05
        var onHoverChange: ((Bool) -> Void)?
        var onScrubStateChange: ((Bool) -> Void)?
        var onScrubChange: ((Double) -> Void)?
        var onScrubEnd: (() -> Void)?

        private var trackingArea: NSTrackingArea?
        private var dragStartMouseX: CGFloat = 0
        private var dragStartValue: Double = 0
        private var isDragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil && isDragging {
                isDragging = false
                onScrubStateChange?(false)
                NSCursor.arrow.set()
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
            window?.invalidateCursorRects(for: self)
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func cursorUpdate(with event: NSEvent) {
            NSCursor.resizeLeftRight.set()
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            onHoverChange?(true)
            NSCursor.resizeLeftRight.set()
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            onHoverChange?(false)
            if !isDragging {
                NSCursor.arrow.set()
            }
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(nil)
            isDragging = true
            dragStartMouseX = NSEvent.mouseLocation.x
            let committed = readValue?() ?? value
            value = committed
            dragStartValue = committed
            onScrubStateChange?(true)
            NSCursor.resizeLeftRight.set()
        }

        override func mouseDragged(with event: NSEvent) {
            guard isDragging else { return }
            NSCursor.resizeLeftRight.set()
            let dx = Double(NSEvent.mouseLocation.x - dragStartMouseX)
            let mods = event.modifierFlags
            let rate = mods.contains(.option) ? fineSensitivity : sensitivity
            let raw = dragStartValue + dx * rate
            let activeStep = mods.contains(.shift) ? coarseStep : (mods.contains(.option) ? min(step, fineSensitivity) : step)
            let snapped = activeStep > 0 ? (raw / activeStep).rounded() * activeStep : raw
            let clamped = min(range.upperBound, max(range.lowerBound, (snapped * 10_000).rounded() / 10_000))
            if clamped != value {
                value = clamped
                onScrubChange?(clamped)
            }
        }

        override func mouseUp(with event: NSEvent) {
            guard isDragging else { return }
            isDragging = false
            onScrubStateChange?(false)
            onScrubEnd?()
            let local = convert(event.locationInWindow, from: nil)
            if bounds.contains(local) {
                NSCursor.resizeLeftRight.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }
}

// MARK: - Text Fields

/// Tabular numeric field with Figma-style scrubbable left icon badge. Values apply live while scrubbing
/// or typing once in range, arrow keys nudge, and pasting a cubic-bezier anywhere fills the whole curve.
struct NumericField: View {
    let label: String
    var icon: ScrubIconKind? = nil
    let value: Double
    var readValue: (() -> Double)? = nil
    let range: ClosedRange<Double>
    let step: Double
    var scrubSensitivity: Double = 0.003
    var fineSensitivity: Double = 0.001
    var coarseStep: Double = 0.05
    let decimals: ClosedRange<Int>
    var suffix: String? = nil
    var compact = false
    let finish: MacBookFinish
    let onPaste: (String) -> Bool
    let onChange: (Double) -> Void
    var onEnd: () -> Void = {}

    @State private var isScrubbing = false

    var body: some View {
        EditorField(
            text: formatted,
            label: label,
            suffix: suffix,
            compact: compact,
            numeric: true,
            isActive: isScrubbing,
            finish: finish,
            leadingBadge: {
                if let icon {
                    ScrubIconBadge(
                        kind: icon,
                        value: value,
                        readValue: readValue,
                        range: range,
                        step: step,
                        sensitivity: scrubSensitivity,
                        fineSensitivity: fineSensitivity,
                        coarseStep: coarseStep,
                        finish: finish,
                        onScrubChange: onChange,
                        onScrubEnd: onEnd,
                        isScrubbing: $isScrubbing
                    )
                }
            },
            onEdit: { text in
                if onPaste(text) { return true }
                if let typed = Double(text), range.contains(typed), typed != value {
                    onChange(typed)
                    onEnd()
                }
                return false
            },
            onCommit: { text in
                guard let typed = Double(text), typed.isFinite else { return }
                let clamped = min(range.upperBound, max(range.lowerBound, typed))
                if clamped != value {
                    onChange(clamped)
                    onEnd()
                }
            },
            onNudge: { steps in
                let next = ((value + steps * step) * 10_000).rounded() / 10_000
                onChange(min(range.upperBound, max(range.lowerBound, next)))
                onEnd()
            }
        )
        .frame(height: compact ? 22 : 24)
    }

    private var formatted: String {
        var text = String(format: "%.\(decimals.upperBound)f", value)
        var extra = decimals.upperBound - decimals.lowerBound
        while extra > 0, text.hasSuffix("0") {
            text.removeLast()
            extra -= 1
        }
        if compact, text.count > 4 { text = String(format: "%.0f", value) }
        if text.hasSuffix(".") { text.removeLast() }
        return Double(text) == 0 && text.hasPrefix("-") ? String(text.dropFirst()) : text
    }
}

private struct EditorField<Badge: View>: View {
    let text: String
    var placeholder = ""
    let label: String
    var suffix: String? = nil
    var compact = false
    var numeric = false
    var isActive = false
    let finish: MacBookFinish
    var warning: String? = nil
    let leadingBadge: () -> Badge
    /// Called on every edit. Return true when the text was consumed as a pasted curve.
    let onEdit: (String) -> Bool
    var onCommit: (String) -> Void = { _ in }
    var onSubmit: () -> Void = {}
    var onNudge: ((Double) -> Void)? = nil

    @State private var isFocused = false

    init(
        text: String,
        placeholder: String = "",
        label: String,
        suffix: String? = nil,
        compact: Bool = false,
        numeric: Bool = false,
        isActive: Bool = false,
        finish: MacBookFinish,
        warning: String? = nil,
        @ViewBuilder leadingBadge: @escaping () -> Badge,
        onEdit: @escaping (String) -> Bool,
        onCommit: @escaping (String) -> Void = { _ in },
        onSubmit: @escaping () -> Void = {},
        onNudge: ((Double) -> Void)? = nil
    ) {
        self.text = text
        self.placeholder = placeholder
        self.label = label
        self.suffix = suffix
        self.compact = compact
        self.numeric = numeric
        self.isActive = isActive
        self.finish = finish
        self.warning = warning
        self.leadingBadge = leadingBadge
        self.onEdit = onEdit
        self.onCommit = onCommit
        self.onSubmit = onSubmit
        self.onNudge = onNudge
    }

    var body: some View {
        HStack(spacing: 1) {
            leadingBadge()
            NativeTextField(
                text: text,
                placeholder: placeholder,
                label: label,
                alignment: compact ? .center : .left,
                fontSize: compact ? 10.5 : 10.5,
                numeric: numeric,
                finish: finish,
                isFocused: $isFocused,
                onEdit: onEdit,
                onCommit: onCommit,
                onSubmit: onSubmit,
                onNudge: onNudge
            )
            if let suffix {
                Text(suffix)
                    .font(.system(size: 10))
                    .foregroundStyle(finish.secondaryInk)
            }
            if let warning {
                Text(warning)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(finish.accentColor)
                    .fixedSize()
            }
        }
        .padding(.leading, numeric ? 1 : 8)
        .padding(.trailing, numeric ? 5 : 8)
        .frame(maxHeight: .infinity)
        .background(
            RecessedWell(
                finish: finish,
                cornerRadius: compact ? 5 : 7,
                highlight: isFocused || isActive || warning != nil ? finish.primaryInk.opacity(0.32) : nil
            )
        )
    }
}

extension EditorField where Badge == EmptyView {
    init(
        text: String,
        placeholder: String = "",
        label: String,
        suffix: String? = nil,
        compact: Bool = false,
        numeric: Bool = false,
        isActive: Bool = false,
        finish: MacBookFinish,
        warning: String? = nil,
        onEdit: @escaping (String) -> Bool,
        onCommit: @escaping (String) -> Void = { _ in },
        onSubmit: @escaping () -> Void = {},
        onNudge: ((Double) -> Void)? = nil
    ) {
        self.init(
            text: text,
            placeholder: placeholder,
            label: label,
            suffix: suffix,
            compact: compact,
            numeric: numeric,
            isActive: isActive,
            finish: finish,
            warning: warning,
            leadingBadge: { EmptyView() },
            onEdit: onEdit,
            onCommit: onCommit,
            onSubmit: onSubmit,
            onNudge: onNudge
        )
    }
}

/// Borderless AppKit field: selects everything on focus, which SwiftUI's `TextField` does not do on click,
/// so a paste always replaces the old value.
private struct NativeTextField: NSViewRepresentable {
    let text: String
    let placeholder: String
    let label: String
    let alignment: NSTextAlignment
    let fontSize: CGFloat
    let numeric: Bool
    let finish: MacBookFinish
    @Binding var isFocused: Bool
    let onEdit: (String) -> Bool
    let onCommit: (String) -> Void
    let onSubmit: () -> Void
    let onNudge: ((Double) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> FocusField {
        let field = FocusField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = numeric ? .byClipping : .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel(label)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.onFocus = { [weak coordinator = context.coordinator] in coordinator?.focused() }
        return field
    }

    func updateNSView(_ field: FocusField, context: Context) {
        context.coordinator.parent = self
        field.font = numeric
            ? .monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)
            : .systemFont(ofSize: fontSize, weight: .medium)
        field.alignment = alignment
        field.textColor = NSColor(finish.primaryInk)
        field.insertionColor = NSColor(finish.accentColor)
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: NSColor(finish.secondaryInk), .font: field.font as Any]
        )
        // Never rewrite text under the caret
        if field.currentEditor() == nil, field.stringValue != text {
            field.stringValue = text
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NativeTextField
        private var isDirty = false

        init(_ parent: NativeTextField) { self.parent = parent }

        func focused() {
            isDirty = false
            parent.isFocused = true
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if parent.onEdit(field.stringValue) {
                isDirty = false
                showModelValue(in: field)
            } else {
                isDirty = true
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if isDirty { parent.onCommit(field.stringValue) }
            isDirty = false
            parent.isFocused = false
            showModelValue(in: field)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                control.window?.makeFirstResponder(nil)
                parent.onSubmit()
                return true
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)),
                 #selector(NSResponder.moveUpAndModifySelection(_:)), #selector(NSResponder.moveDownAndModifySelection(_:)):
                guard let nudge = parent.onNudge, let field = control as? NSTextField else { return false }
                let up = selector == #selector(NSResponder.moveUp(_:)) || selector == #selector(NSResponder.moveUpAndModifySelection(_:))
                let large = selector == #selector(NSResponder.moveUpAndModifySelection(_:)) || selector == #selector(NSResponder.moveDownAndModifySelection(_:))
                nudge((up ? 1 : -1) * (large ? 10 : 1))
                isDirty = false
                showModelValue(in: field)
                return true
            default:
                return false
            }
        }

        /// Replace the visible text with the model's value once SwiftUI has passed it down.
        private func showModelValue(in field: NSTextField) {
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, !self.isDirty else { return }
                field.stringValue = self.parent.text
                field.currentEditor()?.selectAll(nil)
            }
        }
    }

    final class FocusField: NSTextField {
        var onFocus: (() -> Void)?
        var insertionColor: NSColor = .textColor
        private var justFocused = false

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            (currentEditor() as? NSTextView)?.insertionPointColor = insertionColor
            onFocus?()
            justFocused = true
            DispatchQueue.main.async { [weak self] in self?.justFocused = false }
            return true
        }

        override func mouseDown(with event: NSEvent) {
            // AppKit focuses the field just before delivering the click that caused it
            let isFocusingClick = justFocused
            super.mouseDown(with: event)
            // That click selects the value; later clicks place the caret
            if isFocusingClick, let editor = currentEditor(), editor.selectedRange.length == 0 {
                editor.selectAll(nil)
            }
        }
    }
}

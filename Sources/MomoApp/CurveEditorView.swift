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
            .frame(height: 40)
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
                model.toggleLoop()
            } label: {
                HugeIcon(.loop, size: 12, lineWidth: 1.75)
                    .foregroundStyle(model.isLooping ? finish.accentColor : finish.secondaryInk)
            }
            .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
            .help(model.isLooping ? "Stop Looping" : "Loop Preview")
            .accessibilityLabel("Loop Preview")
            .accessibilityValue(model.isLooping ? "On" : "Off")

            Button {
                model.replay()
            } label: {
                HStack(spacing: 4.5) {
                    HugeIcon(.redo, size: 11, lineWidth: 1.75)
                    Text("Replay")
                }
            }
            .buttonStyle(MotionKeycapStyle(finish: finish))
        }
    }

    // MARK: - Easing Fields

    private var easingControls: some View {
        HStack(spacing: 6) {
            easingField("X1", \.x1, range: 0...1)
            easingField("Y1", \.y1, range: BezierControlPoints.yRange)
            easingField("X2", \.x2, range: 0...1)
            easingField("Y2", \.y2, range: BezierControlPoints.yRange)
            VStack(alignment: .leading, spacing: 3) {
                caption("Duration")
                NumericField(
                    label: "Duration in Milliseconds",
                    value: model.easingDurationMs,
                    range: CurveEditorModel.durationRange,
                    step: 10,
                    decimals: 0...0,
                    suffix: "ms",
                    finish: finish,
                    onPaste: model.applyPastedCurve
                ) { value in
                    model.easingDurationMs = value
                    model.replay()
                }
            }
            .frame(width: 82)
        }
    }

    private func easingField(
        _ label: String,
        _ key: WritableKeyPath<BezierControlPoints, Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            caption(label)
            NumericField(
                label: label,
                value: model.points[keyPath: key],
                range: range,
                step: 0.01,
                decimals: 2...4,
                finish: finish,
                onPaste: model.applyPastedCurve
            ) { value in
                model.points[keyPath: key] = value
                model.replay()
            }
        }
    }

    // MARK: - Spring Channels

    private var springControls: some View {
        HStack(spacing: 7) {
            springChannel("Stiffness", \.stiffness, range: CurveEditorModel.stiffnessRange, step: 5, decimals: 0...1)
            springChannel("Damping", \.damping, range: CurveEditorModel.dampingRange, step: 0.5, decimals: 0...1)
            springChannel("Mass", \.mass, range: CurveEditorModel.massRange, step: 0.05, decimals: 1...2)
            springChannel("Velocity", \.initialVelocity, range: CurveEditorModel.velocityRange, step: 0.1, decimals: 1...1)
        }
    }

    private func springChannel(
        _ label: String,
        _ key: WritableKeyPath<SpringPhysics, Double>,
        range: ClosedRange<Double>,
        step: Double,
        decimals: ClosedRange<Int>
    ) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                caption(label)
                    .tracking(-0.2)
                    .fixedSize()
                Spacer(minLength: 0)
                NumericField(
                    label: label,
                    value: model.spring[keyPath: key],
                    range: range,
                    step: step,
                    decimals: decimals,
                    compact: true,
                    finish: finish,
                    onPaste: model.applyPastedCurve
                ) { value in
                    model.spring[keyPath: key] = value
                    model.replay()
                }
                .frame(width: 33)
            }
            ChannelSlider(
                value: model.spring[keyPath: key],
                range: range,
                step: step,
                finish: finish,
                onChange: { model.spring[keyPath: key] = $0 },
                onEnd: { model.replay() }
            )
            .accessibilityLabel(label)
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
                placeholder: "Preset Name",
                label: "Preset Name",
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

    private struct DragSession {
        let handle: CurveEditorModel.Handle
        /// Plot mapping from when the drag began, so a stretching axis never feeds back into the value
        let plot: PlotGeometry
        let grabOffset: CGSize
    }

    private static let railHeight: CGFloat = 32

    var body: some View {
        GeometryReader { geo in
            let values = model.sampledValues()
            let plot = PlotGeometry(
                size: CGSize(width: geo.size.width, height: geo.size.height - Self.railHeight),
                valueRange: valueRange(values)
            )
            let rail = RailGeometry(
                width: geo.size.width,
                y: geo.size.height - Self.railHeight * 0.5 - 2,
                low: min(-0.08, values.min() ?? 0),
                high: max(1.22, values.max() ?? 1)
            )

            ZStack(alignment: .topLeading) {
                EtchedGlassSurface(finish: finish, cornerRadius: 12)

                Canvas { ctx, _ in
                    drawGrid(&ctx, plot: plot)
                    drawCurve(&ctx, plot: plot, values: values)
                    drawRail(&ctx, rail: rail)
                }
                .allowsHitTesting(false)

                if model.mode == .easing {
                    tangentHandles(plot: plot)
                        .transition(.opacity)
                }

                MotionSpecimen(finish: finish, isPlaying: model.isPlaying) { date in
                    let frame = model.previewFrame(at: date)
                    let value = model.value(atMs: frame.ms)
                    return MotionSpecimen.Pose(
                        dot: plot.point(t: frame.ms / model.plotSpanMs, value: value),
                        card: CGPoint(x: rail.x(value), y: rail.y),
                        opacity: frame.opacity
                    )
                }
                .allowsHitTesting(false)

                statusText
                    .allowsHitTesting(false)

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
    private func valueRange(_ values: [Double]) -> ClosedRange<Double> {
        switch model.mode {
        case .easing:
            let p = model.points
            return min(-0.4, p.y1, p.y2)...max(1.5, p.y1, p.y2)
        case .spring:
            return min(-0.12, (values.min() ?? 0) - 0.06)...max(1.35, (values.max() ?? 1) + 0.08)
        }
    }

    // MARK: Static Drawing

    private func drawGrid(_ ctx: inout GraphicsContext, plot: PlotGeometry) {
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
        if model.mode == .easing {
            ticks = (0...4).map { (Double($0) / 4.0, nil) }
        } else {
            let span = model.plotSpanMs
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
        line(plot.point(t: 0, value: 0), plot.point(t: 1, value: 0), finish.primaryInk.opacity(0.14))
        line(plot.point(t: 0, value: 1), plot.point(t: 1, value: 1), finish.accentColor.opacity(0.42), dash: [3, 3])
    }

    private func drawCurve(_ ctx: inout GraphicsContext, plot: PlotGeometry, values: [Double]) {
        var path = Path()
        for (i, value) in values.enumerated() {
            let p = plot.point(t: Double(i) / Double(values.count - 1), value: value)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        ctx.drawLayer { glow in
            glow.addFilter(.blur(radius: 4))
            glow.stroke(
                path,
                with: .color(finish.accentColor.opacity(finish.isLightFinish ? 0.18 : 0.34)),
                style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
            )
        }
        ctx.stroke(path, with: .color(finish.settledCurveInk), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    private func drawRail(_ ctx: inout GraphicsContext, rail: RailGeometry) {
        let groove = CGRect(x: rail.inset - 13, y: rail.y - 2, width: rail.width - (rail.inset - 13) * 2, height: 4)
        ctx.fill(Path(roundedRect: groove, cornerRadius: 2), with: .color(finish.recessedCapsuleFill))
        for (value, color) in [(0.0, finish.primaryInk.opacity(0.28)), (1.0, finish.accentColor.opacity(0.75))] {
            let tick = CGRect(x: rail.x(value) - 0.5, y: rail.y - 11, width: 1, height: 22)
            ctx.fill(Path(tick), with: .color(color))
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
            .stroke(finish.accentColor.opacity(0.55), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))

            handleKnob(.p1).position(p1)
            handleKnob(.p2).position(p2)

            if let active = model.activeHandle {
                let at = active == .p1 ? p1 : p2
                let x = active == .p1 ? model.points.x1 : model.points.x2
                let y = active == .p1 ? model.points.y1 : model.points.y2
                Text(String(format: "%.2f, %.2f", x, y))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(finish.primaryInk)
                    .padding(.horizontal, 7)
                    .frame(width: 76, height: 20)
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
                        x: at.x + (at.x + 100 > plot.size.width ? -54 : 54),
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
        return ZStack {
            SoftHalo(color: finish.accentColor.opacity(raised ? 0.75 : 0.50), diameter: 32)
            Circle()
                .fill(
                    RadialGradient(
                        colors: finish.isLightFinish
                            ? [finish.inkInnerLight, finish.accentColor]
                            : [finish.inkCore, finish.accentColor],
                        center: UnitPoint(x: 0.4, y: 0.32),
                        startRadius: 0,
                        endRadius: 8
                    )
                )
                .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.75))
                .frame(width: 12, height: 12)
                .shadow(color: Color.black.opacity(0.35), radius: 2, x: 0, y: 1)
        }
        .scaleEffect(raised ? 1.22 : 1)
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
                let target = drag.plot.value(at: CGPoint(
                    x: gesture.location.x + drag.grabOffset.width,
                    y: gesture.location.y + drag.grabOffset.height
                ))
                let x = (min(1, max(0, target.t)) * 100).rounded() / 100
                let range = CurveEditorModel.handleYRange
                let y = (min(range.upperBound, max(range.lowerBound, target.value)) * 100).rounded() / 100
                switch drag.handle {
                case .p1: (model.points.x1, model.points.y1) = (x, y)
                case .p2: (model.points.x2, model.points.y2) = (x, y)
                }
            }
            .onEnded { _ in
                if drag != nil { model.replay() }
                drag = nil
                model.activeHandle = nil
            }
    }
}

private struct PlotGeometry {
    let size: CGSize
    let valueRange: ClosedRange<Double>
    let inset = CGSize(width: 18, height: 12)

    func point(t: Double, value: Double) -> CGPoint {
        let span = valueRange.upperBound - valueRange.lowerBound
        return CGPoint(
            x: inset.width + CGFloat(t) * (size.width - inset.width * 2),
            y: inset.height + CGFloat((valueRange.upperBound - value) / span) * (size.height - inset.height * 2)
        )
    }

    func value(at point: CGPoint) -> (t: Double, value: Double) {
        let span = valueRange.upperBound - valueRange.lowerBound
        return (
            Double((point.x - inset.width) / (size.width - inset.width * 2)),
            valueRange.upperBound - Double((point.y - inset.height) / (size.height - inset.height * 2)) * span
        )
    }
}

/// Maps travel onto the preview rail, compressing it just enough that overshoot stays on the glass.
private struct RailGeometry {
    let width: CGFloat
    let y: CGFloat
    let low: Double
    let high: Double
    let inset: CGFloat = 28

    func x(_ value: Double) -> CGFloat {
        inset + CGFloat((value - low) / (high - low)) * (width - inset * 2)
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
            let halo = NSColor(finish.accentColor).withAlphaComponent(finish.isLightFinish ? 0.45 : 0.60)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            NSGradient(starting: halo, ending: halo.withAlphaComponent(0))?
                .draw(fromCenter: center, radius: 2, toCenter: center, radius: 13, options: [])
            NSColor(finish.isLightFinish ? finish.accentColor : finish.inkCore).setFill()
            NSBezierPath(ovalIn: CGRect(x: bounds.midX - 3.5, y: bounds.midY - 3.5, width: 7, height: 7)).fill()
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

private struct SoftHalo: View {
    let color: Color
    let diameter: CGFloat

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 2, endRadius: diameter * 0.5))
            .frame(width: diameter, height: diameter)
    }
}

private struct RecessedWell: View {
    let finish: MacBookFinish
    var cornerRadius: CGFloat = 7
    var highlight: Color? = nil

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(finish.recessedCapsuleFill)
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
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder((highlight ?? .clear).opacity(0.75), lineWidth: 1)
        }
        .animation(MotionCurves.hoverSpring, value: highlight)
    }
}

private struct KeycapFace: View {
    let finish: MacBookFinish
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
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
        .shadow(color: finish.keycapDropShadow, radius: 1.5, x: 0, y: 1)
    }
}

private struct ChannelSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let finish: MacBookFinish
    let onChange: (Double) -> Void
    let onEnd: () -> Void

    @State private var isDragging = false
    private let knob = CGSize(width: 11, height: 15)

    var body: some View {
        GeometryReader { geo in
            let travel = geo.size.width - knob.width
            let x = fraction(value) * travel
            // Velocity fills outward from zero; everything else fills from the left
            let origin = fraction(min(range.upperBound, max(range.lowerBound, 0))) * travel

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(finish.recessedCapsuleFill)
                    .frame(height: 4)
                Capsule()
                    .fill(finish.accentColor.opacity(0.70))
                    .frame(width: abs(x - origin) + (origin == 0 ? knob.width * 0.5 : 0), height: 2)
                    .offset(x: min(x, origin) + (origin == 0 ? 1 : knob.width * 0.5))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(finish.chassisGradient[0])
                    .overlay(KeycapFace(finish: finish, cornerRadius: 4))
                    .frame(width: knob.width, height: knob.height)
                    .scaleEffect(isDragging ? 1.08 : 1)
                    .animation(MotionCurves.hoverSpring, value: isDragging)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !isDragging {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            isDragging = true
                        }
                        let t = Double(max(0, min(1, (gesture.location.x - knob.width * 0.5) / travel)))
                        onChange(snapped(range.lowerBound + t * (range.upperBound - range.lowerBound)))
                    }
                    .onEnded { _ in
                        isDragging = false
                        onEnd()
                    }
            )
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityValue(String(format: "%g", value))
        .accessibilityAdjustableAction { direction in
            onChange(snapped(value + (direction == .increment ? step : -step)))
            onEnd()
        }
    }

    private func fraction(_ v: Double) -> CGFloat {
        CGFloat(max(0, min(1, (v - range.lowerBound) / (range.upperBound - range.lowerBound))))
    }

    private func snapped(_ v: Double) -> Double {
        let onStep = (v / step).rounded() * step
        return min(range.upperBound, max(range.lowerBound, (onStep * 1000).rounded() / 1000))
    }
}

// MARK: - Text Fields

/// Tabular numeric field. Values apply live while typing once they are in range, arrow keys nudge,
/// and pasting a cubic-bezier anywhere fills the whole curve.
private struct NumericField: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let decimals: ClosedRange<Int>
    var suffix: String? = nil
    var compact = false
    let finish: MacBookFinish
    let onPaste: (String) -> Bool
    let onChange: (Double) -> Void

    var body: some View {
        EditorField(
            text: formatted,
            label: label,
            suffix: suffix,
            compact: compact,
            numeric: true,
            finish: finish,
            onEdit: { text in
                if onPaste(text) { return true }
                if let typed = Double(text), range.contains(typed), typed != value { onChange(typed) }
                return false
            },
            onCommit: { text in
                guard let typed = Double(text), typed.isFinite else { return }
                let clamped = min(range.upperBound, max(range.lowerBound, typed))
                if clamped != value { onChange(clamped) }
            },
            onNudge: { steps in
                let next = ((value + steps * step) * 10_000).rounded() / 10_000
                onChange(min(range.upperBound, max(range.lowerBound, next)))
            }
        )
        .frame(height: compact ? 20 : 24)
    }

    private var formatted: String {
        var text = String(format: "%.\(decimals.upperBound)f", value)
        var extra = decimals.upperBound - decimals.lowerBound
        while extra > 0, text.hasSuffix("0") {
            text.removeLast()
            extra -= 1
        }
        // Compact channels fit four characters, so long values display rounded (the stored value stays exact)
        if compact, text.count > 4 { text = String(format: "%.0f", value) }
        if text.hasSuffix(".") { text.removeLast() }
        return Double(text) == 0 && text.hasPrefix("-") ? String(text.dropFirst()) : text
    }
}

private struct EditorField: View {
    let text: String
    var placeholder = ""
    let label: String
    var suffix: String? = nil
    var compact = false
    var numeric = false
    let finish: MacBookFinish
    var warning: String? = nil
    /// Called on every edit. Return true when the text was consumed as a pasted curve.
    let onEdit: (String) -> Bool
    var onCommit: (String) -> Void = { _ in }
    var onSubmit: () -> Void = {}
    var onNudge: ((Double) -> Void)? = nil

    @State private var isFocused = false

    var body: some View {
        HStack(spacing: 2) {
            NativeTextField(
                text: text,
                placeholder: placeholder,
                label: label,
                alignment: compact ? .center : .left,
                fontSize: compact ? 10.5 : 11,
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
                    .font(.system(size: 10.5))
                    .foregroundStyle(finish.secondaryInk)
            }
            if let warning {
                Text(warning)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(finish.accentColor)
                    .fixedSize()
            }
        }
        .padding(.horizontal, compact ? 2 : 8)
        .frame(maxHeight: .infinity)
        .background(
            RecessedWell(
                finish: finish,
                cornerRadius: compact ? 5 : 7,
                highlight: isFocused || warning != nil ? finish.accentColor : nil
            )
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

import SwiftUI
import AppKit

// MARK: - Orbit Brand Mark (Kinetic Cut with Optical Small-Size Compensation)

public struct OrbitMarkView: View {
    public let finish: MacBookFinish?
    public let size: CGFloat
    public let monochrome: Bool

    public init(finish: MacBookFinish? = nil, size: CGFloat = 14, monochrome: Bool = false) {
        self.finish = finish
        self.size = size
        self.monochrome = monochrome
    }

    private var palette: (ring: Color, warm: Color, cool: Color) {
        if monochrome {
            return (.primary, .primary, .primary)
        }
        switch finish {
        case .dynamicBlack:
            return (
                Color(red: 0.961, green: 0.961, blue: 0.969).opacity(0.86),
                Color.white,
                Color(red: 0.698, green: 0.718, blue: 0.761)
            )
        case .midnight:
            return (
                Color(red: 0.878, green: 0.910, blue: 0.949).opacity(0.72),
                Color(red: 0.749, green: 0.918, blue: 1.000),
                Color(red: 0.498, green: 0.722, blue: 0.878)
            )
        case .starlight:
            return (
                Color(red: 0.149, green: 0.145, blue: 0.161).opacity(0.72),
                Color(red: 0.580, green: 0.388, blue: 0.200),
                Color(red: 0.290, green: 0.349, blue: 0.412)
            )
        case .silver:
            return (
                Color(red: 0.122, green: 0.129, blue: 0.149).opacity(0.72),
                Color(red: 0.580, green: 0.388, blue: 0.200),
                Color(red: 0.231, green: 0.322, blue: 0.431)
            )
        case .spaceGray:
            return (
                Color(red: 0.941, green: 0.937, blue: 0.918).opacity(0.72),
                Color(red: 1.000, green: 0.831, blue: 0.600),
                Color(red: 0.749, green: 0.918, blue: 1.000)
            )
        case .spaceBlack, .none:
            return (
                Color(red: 0.925, green: 0.922, blue: 0.902).opacity(0.72),
                Color(red: 1.000, green: 0.831, blue: 0.600),
                Color(red: 0.749, green: 0.918, blue: 1.000)
            )
        }
    }

    public var body: some View {
        let pal = palette
        Canvas { ctx, sz in
            let dim = min(sz.width, sz.height)
            let smallT = max(0.0, min(1.0, (36.0 - dim) / 20.0))
            let strokeBoost = 1.0 + 0.32 * smallT
            let nodeBoost = 1.0 + 0.32 * smallT

            let cx = sz.width * 0.5
            let cy = sz.height * 0.5
            let rx = dim * 0.375
            let ry = dim * 0.270
            let ringStroke = dim * 0.090 * strokeBoost
            let orbR = dim * 0.1175 * nodeBoost
            let gapR = dim * 0.080 * (1.0 - 0.15 * smallT)
            let cutR = orbR + gapR

            // Kinetic Cut ring: punch clean negative-space halos around both nodes on an isolated layer
            ctx.drawLayer { layer in
                layer.translateBy(x: cx, y: cy)
                layer.rotate(by: .degrees(-32))

                let track = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
                layer.stroke(
                    track,
                    with: .color(pal.ring),
                    style: StrokeStyle(lineWidth: ringStroke, lineCap: .round)
                )

                layer.blendMode = .destinationOut
                let warmCut = Path(ellipseIn: CGRect(x: rx - cutR, y: -cutR, width: cutR * 2, height: cutR * 2))
                let coolCut = Path(ellipseIn: CGRect(x: -rx - cutR, y: -cutR, width: cutR * 2, height: cutR * 2))
                layer.fill(warmCut, with: .color(.black))
                layer.fill(coolCut, with: .color(.black))
            }

            // Leading (warm, upper-right) and trailing (cool, lower-left) motion nodes
            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: .degrees(-32))

            let warmOrb = Path(ellipseIn: CGRect(x: rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2))
            let coolOrb = Path(ellipseIn: CGRect(x: -rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2))
            ctx.fill(warmOrb, with: .color(pal.warm))
            ctx.fill(coolOrb, with: .color(pal.cool))
        }
        .frame(width: size, height: size)
    }

    /// Render a crisp macOS template NSImage for the system Menu Bar status item.
    @MainActor
    public static func menuBarTemplateImage() -> NSImage {
        let dim: CGFloat = 16
        let sz = NSSize(width: dim, height: dim)
        let img = NSImage(size: sz, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let smallT: CGFloat = 1.0 // 16pt optical compensation
            let strokeBoost: CGFloat = 1.0 + 0.32 * smallT
            let nodeBoost: CGFloat = 1.0 + 0.32 * smallT

            let rx = dim * 0.375
            let ry = dim * 0.270
            let ringStroke = dim * 0.090 * strokeBoost
            let orbR = dim * 0.1175 * nodeBoost
            let gapR = dim * 0.080 * (1.0 - 0.15 * smallT)
            let cutR = orbR + gapR

            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: -32.0 * .pi / 180.0)

            // Isolated transparency layer for crisp Kinetic Cut ring knockouts
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(ringStroke)
            ctx.setLineCap(.round)
            ctx.strokeEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))

            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: CGRect(x: rx - cutR, y: -cutR, width: cutR * 2, height: cutR * 2))
            ctx.fillEllipse(in: CGRect(x: -rx - cutR, y: -cutR, width: cutR * 2, height: cutR * 2))
            ctx.endTransparencyLayer()

            ctx.setBlendMode(.normal)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillEllipse(in: CGRect(x: rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2))
            ctx.fillEllipse(in: CGRect(x: -rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2))
            ctx.restoreGState()
            return true
        }
        img.isTemplate = true
        return img
    }
}

// MARK: - HugeIcons Rounded-Stroke Vector Glyphs

public enum HugeIconKind {
    case settings, back
    case draw      // HugeIcons pencil-edit
    case redo      // HugeIcons rotate-left
    case presets   // HugeIcons preference-horizontal (sliders)
    case collapse  // HugeIcons minus-sign
    case plus      // HugeIcons plus-sign
    case loop      // HugeIcons repeat
}

public struct HugeIcon: View {
    public let kind: HugeIconKind
    public let size: CGFloat
    public let lineWidth: CGFloat

    public init(_ kind: HugeIconKind, size: CGFloat = 12, lineWidth: CGFloat = 1.7) {
        self.kind = kind
        self.size = size
        self.lineWidth = lineWidth
    }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height) / 24.0
            let ox = (sz.width - 24.0 * s) * 0.5
            let oy = (sz.height - 24.0 * s) * 0.5
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + x * s, y: oy + y * s)
            }
            let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)

            switch kind {
            case .back:
                var arrow = Path()
                arrow.move(to: pt(15.5, 4.5))
                arrow.addLine(to: pt(8, 12))
                arrow.addLine(to: pt(15.5, 19.5))
                ctx.stroke(arrow, with: .foreground, style: style)

            case .settings:
                var gear = Path()
                for tooth in 0..<8 {
                    for (offset, radius) in [(-0.34, 8.0), (-0.19, 10.3), (0.19, 10.3), (0.34, 8.0)] {
                        let angle = (Double(tooth) + offset) * .pi / 4
                        let point = pt(12 + radius * cos(angle), 12 + radius * sin(angle))
                        if gear.isEmpty { gear.move(to: point) } else { gear.addLine(to: point) }
                    }
                }
                gear.closeSubpath()
                gear.addEllipse(in: CGRect(origin: pt(8.75, 8.75), size: CGSize(width: 6.5 * s, height: 6.5 * s)))
                ctx.stroke(gear, with: .foreground, style: style)

            case .draw:
                // Clean HugeIcons pencil-edit outline
                var bodyPath = Path()
                bodyPath.move(to: pt(15.2, 4.3))
                bodyPath.addLine(to: pt(19.7, 8.8))
                bodyPath.addLine(to: pt(8.4, 20.1))
                bodyPath.addLine(to: pt(3.5, 20.8))
                bodyPath.addLine(to: pt(4.2, 15.9))
                bodyPath.closeSubpath()
                ctx.stroke(bodyPath, with: .foreground, style: style)

                var nib = Path()
                nib.move(to: pt(12.6, 6.9))
                nib.addLine(to: pt(17.1, 11.4))
                ctx.stroke(nib, with: .foreground, style: style)

            case .redo:
                // Clean HugeIcons rotate-left arrow
                var arc = Path()
                arc.addArc(
                    center: pt(12.5, 12.5),
                    radius: 7.5 * s,
                    startAngle: .degrees(-135),
                    endAngle: .degrees(165),
                    clockwise: false
                )
                ctx.stroke(arc, with: .foreground, style: style)

                var head = Path()
                head.move(to: pt(4.5, 4.2))
                head.addLine(to: pt(4.8, 9.2))
                head.addLine(to: pt(9.8, 8.9))
                ctx.stroke(head, with: .foreground, style: style)

            case .presets:
                // Clean HugeIcons horizontal sliders
                var l1 = Path()
                l1.move(to: pt(3.5, 7.5))
                l1.addLine(to: pt(13.5, 7.5))
                ctx.stroke(l1, with: .foreground, style: style)
                let c1 = Path(ellipseIn: CGRect(x: pt(14.0, 5.0).x, y: pt(14.0, 5.0).y, width: 5.0 * s, height: 5.0 * s))
                ctx.stroke(c1, with: .foreground, style: style)

                var l2 = Path()
                l2.move(to: pt(20.5, 16.5))
                l2.addLine(to: pt(10.5, 16.5))
                ctx.stroke(l2, with: .foreground, style: style)
                let c2 = Path(ellipseIn: CGRect(x: pt(5.0, 14.0).x, y: pt(5.0, 14.0).y, width: 5.0 * s, height: 5.0 * s))
                ctx.stroke(c2, with: .foreground, style: style)

            case .collapse:
                var line = Path()
                line.move(to: pt(5.5, 12.0))
                line.addLine(to: pt(18.5, 12.0))
                ctx.stroke(line, with: .foreground, style: style)

            case .plus:
                var p = Path()
                p.move(to: pt(12.0, 5.0))
                p.addLine(to: pt(12.0, 19.0))
                p.move(to: pt(5.0, 12.0))
                p.addLine(to: pt(19.0, 12.0))
                ctx.stroke(p, with: .foreground, style: style)

            case .loop:
                // Two opposing arrows around a rounded track
                var top = Path()
                top.move(to: pt(4.0, 11.5))
                top.addCurve(to: pt(9.0, 6.5), control1: pt(4.0, 8.7), control2: pt(6.2, 6.5))
                top.addLine(to: pt(20.0, 6.5))
                top.move(to: pt(16.8, 3.2))
                top.addLine(to: pt(20.0, 6.5))
                top.addLine(to: pt(16.8, 9.8))
                ctx.stroke(top, with: .foreground, style: style)

                var bottom = Path()
                bottom.move(to: pt(20.0, 12.5))
                bottom.addCurve(to: pt(15.0, 17.5), control1: pt(20.0, 15.3), control2: pt(17.8, 17.5))
                bottom.addLine(to: pt(4.0, 17.5))
                bottom.move(to: pt(7.2, 14.2))
                bottom.addLine(to: pt(4.0, 17.5))
                bottom.addLine(to: pt(7.2, 20.8))
                ctx.stroke(bottom, with: .foreground, style: style)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Tactile macOS Keycap Button Style

public struct MotionKeycapStyle: ButtonStyle {
    public let finish: MacBookFinish
    public let prominent: Bool
    public let compact: Bool

    public init(finish: MacBookFinish, prominent: Bool = false, compact: Bool = false) {
        self.finish = finish
        self.prominent = prominent
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        KeycapBody(
            configuration: configuration,
            finish: finish,
            prominent: prominent,
            compact: compact
        )
    }

    private struct KeycapBody: View {
        let configuration: Configuration
        let finish: MacBookFinish
        let prominent: Bool
        let compact: Bool
        @State private var isHovered: Bool = false

        var body: some View {
            let pressed = configuration.isPressed
            let radius: CGFloat = 7
            let topBoost: Double = (prominent ? 0.05 : 0.0) + (isHovered && !pressed ? 0.04 : 0.0)

            configuration.label
                .font(.system(size: 11, weight: prominent ? .semibold : .medium))
                .foregroundStyle(finish.primaryInk)
                .padding(.horizontal, compact ? 7 : 10)
                .frame(height: 24)
                .background(
                    ZStack {
                        if finish.isFlatOLED {
                            let fillAlpha = pressed ? 0.08 : (prominent ? 0.17 : (isHovered ? 0.15 : 0.11))
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(Color.white.opacity(fillAlpha))
                        } else {
                            // Tactile keycap face gradient
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            finish.keycapFaceTop.opacity(pressed ? 0.65 : (1.0 + topBoost * 3.0)),
                                            finish.keycapFaceBottom.opacity(pressed ? 0.85 : 1.0)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )

                            // Inner specular top lip & recessed bottom shade
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            pressed ? finish.keycapInnerBottom : finish.keycapInnerTop,
                                            Color.clear,
                                            pressed ? finish.keycapInnerTop.opacity(0.45) : finish.keycapInnerBottom
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 1.0
                                )
                                .padding(0.5)

                            // Crisp 1-pixel outer hairline
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(finish.keycapHairline, lineWidth: 0.6)
                        }
                    }
                )
                .shadow(
                    color: finish.keycapDropShadow.opacity(pressed ? 0.45 : 1.0),
                    radius: pressed ? 0.8 : 2.2,
                    x: 0,
                    y: pressed ? 0.5 : 1.25
                )
                .scaleEffect(pressed ? 0.985 : 1.0)
                .offset(y: pressed ? 0.75 : 0)
                .animation(pressed ? MotionCurves.keycapPress : MotionCurves.keycapRelease, value: pressed)
                .animation(MotionCurves.keycapHover, value: isHovered)
                .onHover { isHovered = $0 }
                .frame(minHeight: 28) // generous hit target
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Animated Checkmark Path + Recessed Duration Status Capsule

/// Normalized checkmark stroke path (`M 0.16 0.50 L 0.40 0.72 L 0.84 0.28`).
public struct CheckmarkShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.50))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.72))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.84, y: rect.minY + rect.height * 0.28))
        return p
    }
}

/// Expands beside the tabular duration while the clipboard confirmation is visible.
struct DurationStatusCapsule: View {
    let durationMs: Int
    var label = ""
    var progress: Double = 0
    let finish: MacBookFinish

    var body: some View {
        HStack(spacing: 7) {
            HStack(spacing: 1.5) {
                Text("\(max(0, durationMs))")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(finish.primaryInk.opacity(0.90))
                Text("ms")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(finish.primaryInk.opacity(0.55))
            }

            if !label.isEmpty {
                CopyFeedbackBadge(label: label, progress: progress, finish: finish)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(finish.recessedCapsuleFill)

                if !finish.isFlatOLED {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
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
            }
        )
        .overlay { if !label.isEmpty { ClipboardSheen(progress: progress) } }
        .animation(MotionCurves.contentReveal, value: label.isEmpty)
    }
}

// MARK: - Shared Recessed Etched-Glass Tray (Used by Both Trackpad HUD & Presets Drawer)

public struct EtchedGlassSurface: View {
    public let finish: MacBookFinish
    public let cornerRadius: CGFloat

    public init(finish: MacBookFinish, cornerRadius: CGFloat = 12) {
        self.finish = finish
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        ZStack {
            if finish.isFlatOLED {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.black)

                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.085), lineWidth: 0.6)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: finish.trackpadGradient,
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

                // Recessed bezel lighting: darker upper inset shadow + subtle reflected lower lip
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(finish.isLightFinish ? 0.22 : 0.54),
                                Color.black.opacity(finish.isLightFinish ? 0.06 : 0.14),
                                finish.specularTopHighlight.opacity(finish.isLightFinish ? 0.62 : 0.16)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.1
                    )
            }
        }
    }
}

import SwiftUI
import AppKit

// MARK: - Orbit Brand Mark (Machined Silver Companion Icon for Standby Pill & Menu Bar)

public struct OrbitMarkView: View {
    public let finish: MacBookFinish?
    public let size: CGFloat
    public let monochrome: Bool

    public init(finish: MacBookFinish? = nil, size: CGFloat = 15, monochrome: Bool = false) {
        self.finish = finish
        self.size = size
        self.monochrome = monochrome
    }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height)
            let cx = sz.width * 0.5
            let cy = sz.height * 0.5

            if monochrome {
                let rx = s * 0.38
                let ry = s * 0.225
                let ringStroke = max(1.15, s * 0.095)
                let orbR = max(1.35, s * 0.115)
                ctx.translateBy(x: cx, y: cy)
                ctx.rotate(by: .degrees(-32))
                let track = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
                ctx.stroke(track, with: .color(.primary), style: StrokeStyle(lineWidth: ringStroke, lineCap: .round))
                ctx.fill(Path(ellipseIn: CGRect(x: rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2)), with: .color(.primary))
                ctx.fill(Path(ellipseIn: CGRect(x: -rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2)), with: .color(.primary))
                return
            }

            // Machined Silver squircle tile (1:1 miniature of Option C AppIcon)
            let tileRect = CGRect(x: (sz.width - s) * 0.5, y: (sz.height - s) * 0.5, width: s, height: s)
            let tilePath = Path(roundedRect: tileRect, cornerRadius: s * 0.25, style: .continuous)
            ctx.fill(
                tilePath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.93, green: 0.94, blue: 0.95),
                        Color(red: 0.78, green: 0.80, blue: 0.83),
                        Color(red: 0.67, green: 0.69, blue: 0.73),
                    ]),
                    startPoint: CGPoint(x: tileRect.minX, y: tileRect.minY),
                    endPoint: CGPoint(x: tileRect.maxX, y: tileRect.maxY)
                )
            )
            ctx.stroke(tilePath, with: .color(Color.white.opacity(0.45)), lineWidth: 0.5)

            // Recessed dark graphite orbital groove + silver center island
            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: .degrees(-38))

            let outerRx = s * 0.41
            let outerRy = s * 0.23
            let groovePath = Path(ellipseIn: CGRect(x: -outerRx, y: -outerRy, width: outerRx * 2, height: outerRy * 2))
            ctx.fill(groovePath, with: .color(Color(red: 0.21, green: 0.22, blue: 0.24)))

            let innerRx = s * 0.27
            let innerRy = s * 0.13
            let islandPath = Path(ellipseIn: CGRect(x: -innerRx, y: -innerRy, width: innerRx * 2, height: innerRy * 2))
            ctx.fill(
                islandPath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.90, green: 0.91, blue: 0.93),
                        Color(red: 0.72, green: 0.74, blue: 0.78),
                    ]),
                    startPoint: CGPoint(x: -innerRx, y: -innerRy),
                    endPoint: CGPoint(x: innerRx, y: innerRy)
                )
            )

            // Warm ivory-pearl sphere (top-right along orbit) + cool chrome-silver sphere (bottom-left)
            let orbDist = s * 0.34
            let orbR = max(1.35, s * 0.105)
            let pearlCenter = CGPoint(x: orbDist, y: 0)
            let pearlRect = CGRect(x: pearlCenter.x - orbR, y: pearlCenter.y - orbR, width: orbR * 2, height: orbR * 2)
            ctx.fill(
                Path(ellipseIn: pearlRect),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 1.00, green: 0.99, blue: 0.95),
                        Color(red: 0.87, green: 0.84, blue: 0.76),
                    ]),
                    center: CGPoint(x: pearlCenter.x - orbR * 0.25, y: pearlCenter.y - orbR * 0.25),
                    startRadius: 0,
                    endRadius: orbR * 1.15
                )
            )

            let chromeCenter = CGPoint(x: -orbDist, y: 0)
            let chromeRect = CGRect(x: chromeCenter.x - orbR, y: chromeCenter.y - orbR, width: orbR * 2, height: orbR * 2)
            ctx.fill(
                Path(ellipseIn: chromeRect),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 0.95, green: 0.97, blue: 1.00),
                        Color(red: 0.56, green: 0.62, blue: 0.70),
                    ]),
                    center: CGPoint(x: chromeCenter.x - orbR * 0.25, y: chromeCenter.y - orbR * 0.25),
                    startRadius: 0,
                    endRadius: orbR * 1.15
                )
            )
        }
        .frame(width: size, height: size)
    }

    /// Render a crisp macOS template NSImage for the system Menu Bar status item.
    @MainActor
    public static func menuBarTemplateImage() -> NSImage {
        let sz = NSSize(width: 16, height: 16)
        let img = NSImage(size: sz, flipped: false) { rect in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()
            let ctx = NSGraphicsContext.current?.cgContext
            ctx?.saveGState()
            ctx?.translateBy(x: rect.midX, y: rect.midY)
            ctx?.rotate(by: -32.0 * .pi / 180.0)
            let rx: CGFloat = 5.6
            let ry: CGFloat = 3.3
            let orbit = NSBezierPath(ovalIn: NSRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
            orbit.lineWidth = 1.4
            orbit.stroke()
            let orbR: CGFloat = 1.65
            NSBezierPath(ovalIn: NSRect(x: rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2)).fill()
            NSBezierPath(ovalIn: NSRect(x: -rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2)).fill()
            ctx?.restoreGState()
            return true
        }
        img.isTemplate = true
        return img
    }
}

// MARK: - HugeIcons Rounded-Stroke Vector Glyphs

public enum HugeIconKind {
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

// MARK: - FactMachine-Inspired Tactile macOS Keycap Button Style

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

                        // Inner specular top lip & recessed bottom shade (FactMachine Plastic3D recipe)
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
                )
                .shadow(
                    color: finish.keycapDropShadow.opacity(pressed ? 0.45 : 1.0),
                    radius: pressed ? 0.8 : 2.2,
                    x: 0,
                    y: pressed ? 0.5 : 1.25
                )
                .scaleEffect(pressed ? 0.985 : 1.0)
                .offset(y: pressed ? 0.75 : 0)
                .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: pressed ? 0.065 : 0.14), value: pressed)
                .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.10), value: isHovered)
                .onHover { isHovered = $0 }
                .frame(minHeight: 28) // generous hit target
                .contentShape(Rectangle())
        }
    }
}

// MARK: - FactMachine AnimatedSkiaCheck Path + Recessed Duration Status Capsule

/// Exact normalized check path from Matt's FactMachine `AnimatedSkiaCheck.tsx`:
/// `M 0.16 0.50 L 0.40 0.72 L 0.84 0.28`
public struct FactMachineCheckShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.50))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.72))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.84, y: rect.minY + rect.height * 0.28))
        return p
    }
}

/// Recessed lower-left duration capsule: shows ONLY clean tabular `ms`, smoothly expands ~20 pt on paste
/// dispatch to draw the animated FactMachine checkmark, then collapses quietly back to `ms`.
public struct DurationStatusCapsule: View {
    public let durationMs: Int
    public let showCheck: Bool
    public let checkProgress: Double
    public let finish: MacBookFinish

    public init(durationMs: Int, showCheck: Bool, checkProgress: Double, finish: MacBookFinish) {
        self.durationMs = durationMs
        self.showCheck = showCheck
        self.checkProgress = checkProgress
        self.finish = finish
    }

    public var body: some View {
        HStack(spacing: showCheck ? 6 : 0) {
            HStack(spacing: 1.5) {
                Text("\(max(0, durationMs))")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(finish.primaryInk.opacity(0.90))
                Text("ms")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(finish.primaryInk.opacity(0.55))
            }

            if showCheck {
                ZStack {
                    Circle()
                        .fill(finish.checkInk.opacity(finish.isLightFinish ? 0.14 : 0.13))
                        .overlay(
                            Circle()
                                .strokeBorder(finish.specularTopHighlight.opacity(0.35), lineWidth: 0.5)
                        )
                        .frame(width: 15, height: 15)

                    FactMachineCheckShape()
                        .trim(from: 0, to: CGFloat(max(0, min(1, checkProgress))))
                        .stroke(
                            finish.checkInk,
                            style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                        )
                        .frame(width: 11, height: 11)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(finish.recessedCapsuleFill)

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
        )
        .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.26), value: showCheck)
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

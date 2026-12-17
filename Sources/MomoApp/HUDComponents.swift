import SwiftUI
import AppKit

// MARK: - Orbit Brand Mark (14 pt Companion Icon for Standby Pill & Menu Bar)

public struct OrbitMarkView: View {
    public let finish: MacBookFinish?
    public let size: CGFloat
    public let monochrome: Bool

    public init(finish: MacBookFinish? = nil, size: CGFloat = 14, monochrome: Bool = false) {
        self.finish = finish
        self.size = size
        self.monochrome = monochrome
    }

    public var body: some View {
        Canvas { ctx, sz in
            let cx = sz.width * 0.5
            let cy = sz.height * 0.5
            let rx = sz.width * 0.38
            let ry = sz.height * 0.225
            let ringStroke = max(1.15, sz.width * 0.095)
            let orbR = max(1.35, sz.width * 0.115)

            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: .degrees(-32))

            let track = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
            let ringColor: Color = monochrome
                ? Color.primary
                : (finish?.primaryInk.opacity(0.68) ?? Color.white.opacity(0.72))
            ctx.stroke(track, with: .color(ringColor), style: StrokeStyle(lineWidth: ringStroke, lineCap: .round))

            let warmOrb = Path(ellipseIn: CGRect(x: rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2))
            let coolOrb = Path(ellipseIn: CGRect(x: -rx - orbR, y: -orbR, width: orbR * 2, height: orbR * 2))

            if monochrome {
                ctx.fill(warmOrb, with: .color(.primary))
                ctx.fill(coolOrb, with: .color(.primary))
            } else if finish?.isLightFinish == true {
                ctx.fill(warmOrb, with: .color(Color(red: 0.56, green: 0.40, blue: 0.24)))
                ctx.fill(coolOrb, with: .color(Color(red: 0.28, green: 0.34, blue: 0.42)))
            } else {
                ctx.fill(warmOrb, with: .color(Color(red: 1.00, green: 0.85, blue: 0.64)))
                ctx.fill(coolOrb, with: .color(Color(red: 0.76, green: 0.91, blue: 1.00)))
            }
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
                        if finish.isFlatOLED {
                            let fillAlpha = pressed ? 0.07 : (prominent ? 0.16 : (isHovered ? 0.145 : 0.10))
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(Color.white.opacity(fillAlpha))
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(Color.white.opacity(prominent ? 0.18 : 0.11), lineWidth: 0.6)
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

                if finish.isFlatOLED {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
                } else {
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

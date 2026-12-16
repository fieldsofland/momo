import SwiftUI
import MomoCore

extension MotionCurves {
    static let clipboardDuration = 0.70

    static func clipboardEase(_ x: Double) -> Double {
        CurveMath.evalCubicBezier(x: x, x1: 0.32, y1: 0, x2: 0.15, y2: 1)
    }

    static func clipboardGlide(_ x: Double) -> Double {
        CurveMath.evalCubicBezier(x: x, x1: 0.42, y1: 0, x2: 0.58, y2: 1)
    }
}

/// Pure progress sampling keeps the page, clip and four rays in sync even across a HUD collapse.
struct AnimatedClipboardCheckView: View {
    let progress: Double
    let finish: MacBookFinish

    var body: some View {
        Canvas { context, _ in
            // Extra drawing room for the raised page and rays outside the 18 pt icon.
            context.translateBy(x: 4, y: 3)
            let ink = finish.checkInk
            let board = Path(roundedRect: CGRect(x: 2.5, y: 3.5, width: 12, height: 13), cornerRadius: 2.5)
            context.fill(board, with: .color(ink.opacity(0.14)))
            context.stroke(board, with: .color(ink.opacity(0.9)), lineWidth: 1)

            let lift = MotionCurves.clipboardEase(progress / 0.13)
                - MotionCurves.clipboardGlide((progress - 0.13) / 0.19)
            var page = context
            page.translateBy(x: 8.5, y: 10 - 3.5 * lift)
            page.rotate(by: .degrees(-6 * lift))
            let paper = Path(roundedRect: CGRect(x: -4.5, y: -5, width: 9, height: 10), cornerRadius: 1.25)
            page.fill(paper, with: .color(ink.opacity(0.25 + 0.55 * lift)))
            page.stroke(paper, with: .color(ink.opacity(0.45)), lineWidth: 0.5)

            let clamp = MotionCurves.clipboardEase((progress - 0.22) / 0.06)
                - MotionCurves.clipboardEase((progress - 0.28) / 0.04)
            let clipY = 1.5 - 0.75 * lift + 0.8 * clamp
            let clip = Path(roundedRect: CGRect(x: 5.5, y: clipY, width: 6, height: 3.5), cornerRadius: 1.5)
            context.fill(clip, with: .linearGradient(
                Gradient(colors: [.white, Color(white: 0.82), Color(white: 0.55)]),
                startPoint: CGPoint(x: 8.5, y: clipY), endPoint: CGPoint(x: 8.5, y: clipY + 3.5)))
            context.stroke(clip, with: .color(.black.opacity(0.55)), lineWidth: 0.6)
            context.fill(Path(ellipseIn: CGRect(x: 7.75, y: clipY + 0.8, width: 1.5, height: 1.5)),
                         with: .color(.black.opacity(0.65)))

            let drawn = MotionCurves.clipboardEase((progress - 0.30) * MotionCurves.clipboardDuration / 0.20)
            let check = FactMachineCheckShape().path(in: CGRect(x: 3.5, y: 5.5, width: 10, height: 10))
            context.stroke(check.trimmedPath(from: 0, to: drawn), with: .color(ink),
                           style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

            let burst = MotionCurves.clipboardEase((progress - 0.30) / 0.42)
            let fade = MotionCurves.clipboardGlide((progress - 0.57) / 0.15)
            let spark = finish.isLightFinish ? finish.accentColor : Color(red: 1, green: 0.86, blue: 0.63)
            let length = 2.5 * MotionCurves.clipboardEase((progress - 0.30) / 0.13)
            if length > 0 && fade < 1 {
                context.translateBy(x: 13, y: 4.5)
                for angle in [-94.0, -60, -26, 8] {
                    var ray = context
                    ray.rotate(by: .degrees(angle))
                    var tick = Path()
                    tick.move(to: CGPoint(x: 1 + 2.1 * burst, y: 0))
                    tick.addLine(to: CGPoint(x: 1 + 2.1 * burst + length, y: 0))
                    ray.stroke(tick, with: .color(spark.opacity(1 - fade)),
                               style: StrokeStyle(lineWidth: 0.85, lineCap: .round))
                }
            }
        }
        .frame(width: 26, height: 24)
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

struct CopyFeedbackBadge: View {
    let label: String
    let progress: Double
    let finish: MacBookFinish

    var body: some View {
        HStack(spacing: 4) {
            AnimatedClipboardCheckView(progress: progress, finish: finish)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(finish.checkInk)
        }
        .fixedSize()
    }
}

struct ClipboardSheen: View {
    let progress: Double

    var body: some View {
        GeometryReader { proxy in
            let sweep = MotionCurves.clipboardGlide((progress - 0.72) / 0.28)
            LinearGradient(colors: [.clear, .white.opacity(0.16), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 36, height: 52)
                .rotationEffect(.degrees(22))
                .position(x: -28 + sweep * (proxy.size.width + 56), y: proxy.size.height / 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .allowsHitTesting(false)
    }
}

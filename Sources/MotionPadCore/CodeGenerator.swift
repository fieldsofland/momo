import Foundation

public enum CodeGenerator {
    public static func generate(
        kind: MotionKind,
        model: FitModel,
        timing: TimingSummary,
        fits: MotionFits
    ) -> CodeSnippets {
        let durMs = Int(round(timing.scaledDurationMs))
        let durSec = timing.scaledDurationMs / 1000.0
        let b = fits.bezier
        let s = fits.spring
        let bn = fits.bounce

        let css: String
        let framer: String
        let swiftUI: String
        let reanimated: String
        let remotion: String
        let ae: String

        switch model {
        case .spring:
            css = "transition: transform \(durMs)ms \(bn.cssLinear);"
            framer = String(
                format: "transition={{ type: \"spring\", mass: %.2f, stiffness: %.0f, damping: %.1f, velocity: %.2f }}",
                s.mass, s.stiffness, s.damping, s.initialVelocity
            )
            swiftUI = String(
                format: ".spring(response: %.3f, dampingFraction: %.3f)",
                s.response, min(1.5, max(0.1, s.dampingRatio))
            )
            reanimated = String(
                format: "withSpring(target, { mass: %.2f, stiffness: %.0f, damping: %.1f, velocity: %.2f })",
                s.mass, s.stiffness, s.damping, s.initialVelocity
            )
            remotion = String(
                format: "spring({ frame, fps, config: { mass: %.2f, stiffness: %.0f, damping: %.1f } })",
                s.mass, s.stiffness, s.damping
            )
            ae = afterEffectsKeyframes(durationSec: durSec, keyframes: bn.keyframes)

        case .bounce, .keyframes, .raw:
            if kind == .path, let pf = fits.path, !pf.svgPath.isEmpty {
                let kfs = pf.keyframes
                let times = kfs.map { String(format: "%.3f", $0.t) }.joined(separator: ", ")
                let xs = kfs.map { String(format: "%.3f", $0.x) }.joined(separator: ", ")
                let ys = kfs.map { String(format: "%.3f", $0.y) }.joined(separator: ", ")
                css = "offset-path: path(\"\(pf.svgPath)\");\n/* \(pf.cubicSegments.count) cubics, \(durMs)ms */"
                framer = String(
                    format: "animate={{ x: [%@], y: [%@] }}\ntransition={{ duration: %.3f, times: [%@] }}",
                    xs, ys, durSec, times
                )
                swiftUI = String(
                    format: "// 2D Cubic Path: %@\nKeyframeAnimator(initialValue: CGPoint.zero) { /* %.0f ms, %d keyframes */ }",
                    pf.svgPath, timing.scaledDurationMs, kfs.count
                )
                reanimated = String(
                    format: "// %d cubic segments (%d keyframes) over %d ms\n// svgPath: \"%@\"",
                    pf.cubicSegments.count, kfs.count, durMs, pf.svgPath
                )
                let framesStr = kfs.map { String(format: "%.1f", $0.t * durSec * 60.0) }.joined(separator: ", ")
                remotion = "const x = interpolate(frame, [\(framesStr)], [\(xs)], { extrapolateRight: \"clamp\" });\nconst y = interpolate(frame, [\(framesStr)], [\(ys)], { extrapolateRight: \"clamp\" });"
                ae = "// 2D Path SVG: \(pf.svgPath)\n" + afterEffectsKeyframes(durationSec: durSec, keyframes: bn.keyframes)
            } else {
                css = "transition: transform \(durMs)ms \(bn.cssLinear);"
                let times = bn.keyframes.map { String(format: "%.3f", $0.t) }.joined(separator: ", ")
                let vals = bn.keyframes.map { String(format: "%.3f", $0.value) }.joined(separator: ", ")
                framer = String(
                    format: "transition={{ duration: %.3f, times: [%@] }} // values: [%@]",
                    durSec, times, vals
                )
                swiftUI = String(
                    format: "KeyframeAnimator(initialValue: 0.0) { /* %.0f ms, %d keyframes */ }",
                    timing.scaledDurationMs, bn.keyframes.count
                )
                reanimated = String(
                    format: "// %d keyframes over %d ms\n// progress stops: [%@]",
                    bn.keyframes.count, durMs, vals
                )
                let inputRange = bn.keyframes.map { String(format: "%.1f", $0.t * durSec * 60.0) }.joined(separator: ", ")
                remotion = "interpolate(frame, [\(inputRange)], [\(vals)], { extrapolateRight: \"clamp\" })"
                ae = afterEffectsKeyframes(durationSec: durSec, keyframes: bn.keyframes)
            }

        case .bezier:
            css = "transition: transform \(durMs)ms \(b.css);"
            framer = String(
                format: "transition={{ duration: %.3f, ease: [%.3f, %.3f, %.3f, %.3f] }}",
                durSec, b.x1, b.y1, b.x2, b.y2
            )
            swiftUI = String(
                format: ".timingCurve(%.3f, %.3f, %.3f, %.3f, duration: %.3f)",
                b.x1, b.y1, b.x2, b.y2, durSec
            )
            reanimated = String(
                format: "withTiming(target, { duration: %d, easing: Easing.bezier(%.3f, %.3f, %.3f, %.3f) })",
                durMs, b.x1, b.y1, b.x2, b.y2
            )
            remotion = String(
                format: "interpolate(frame, [0, %.1f], [0, 1], { easing: Easing.bezier(%.3f, %.3f, %.3f, %.3f), extrapolateRight: \"clamp\" })",
                durSec * 60.0, b.x1, b.y1, b.x2, b.y2
            )
            ae = afterEffectsBezier(durationSec: durSec, bezier: b)
        }

        // Enrich comment header if scale / rotation / transform or multi-object
        if (kind == .transform || kind == .scale || kind == .rotation), let tf = fits.transform {
            let note = String(
                format: "// Pinch scale: %.2fx -> %.2fx, Rotate: %.1f deg around (%.2f, %.2f)\n",
                tf.startScale, tf.endScale, tf.totalRotationDeg, tf.anchorX, tf.anchorY
            )
            return CodeSnippets(
                css: note + css,
                framerMotion: note + framer,
                swiftUI: note + swiftUI,
                reanimated: note + reanimated,
                remotion: note + remotion,
                afterEffects: note + ae
            )
        }

        if kind == .multi, let multi = fits.multi {
            let delays = multi.staggerDelaysMs.map { "\(Int(round($0)))ms" }.joined(separator: ", ")
            let note = "// \(multi.objectCount) tracks, onset delays: [\(delays)]\n"
            return CodeSnippets(
                css: note + css,
                framerMotion: note + framer,
                swiftUI: note + swiftUI,
                reanimated: note + reanimated,
                remotion: note + remotion,
                afterEffects: note + ae
            )
        }

        return CodeSnippets(
            css: css,
            framerMotion: framer,
            swiftUI: swiftUI,
            reanimated: reanimated,
            remotion: remotion,
            afterEffects: ae
        )
    }

    private static func afterEffectsBezier(durationSec: Double, bezier: BezierFit) -> String {
        let outInfluence = max(0.1, min(100.0, bezier.x1 * 100.0))
        let inInfluence = max(0.1, min(100.0, (1.0 - bezier.x2) * 100.0))
        return String(
            format: """
            // After Effects ExtendScript (%.3fs)
            var outEase = new KeyframeEase(0, %.1f);
            var inEase = new KeyframeEase(0, %.1f);
            prop.setTemporalEaseAtKey(1, [outEase], [outEase]);
            prop.setTemporalEaseAtKey(2, [inEase], [inEase]);
            """,
            durationSec, outInfluence, inInfluence
        )
    }

    private static func afterEffectsKeyframes(durationSec: Double, keyframes: [Keyframe1D]) -> String {
        let lines = keyframes.map { kf in
            String(format: "prop.setValueAtTime(t0 + %.4f, startVal + delta * %.4f);", kf.t * durationSec, kf.value)
        }.joined(separator: "\n")
        return "// After Effects ExtendScript (\(keyframes.count) keyframes, \(Int(round(durationSec * 1000)))ms)\n" + lines
    }
}

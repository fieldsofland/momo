import Foundation

public enum CodeGenerator {
    public static func generate(
        kind: MotionKind,
        model: FitModel,
        timing: TimingSummary,
        fits: MotionFits,
        rawCurve: [CurvePoint] = []
    ) -> CodeSnippets {
        if (kind == .transform || kind == .scale || kind == .rotation),
           let transform = fits.transform, !transform.keyframes.isEmpty || !transform.sampled.isEmpty {
            let points = transform.keyframes.isEmpty ? transform.sampled : transform.keyframes
            return playback([PlaybackTrack(
                delay: 0, origin: (transform.anchorX, transform.anchorY), points: points
            )], aspect: timing.padAspectRatio)
        }
        if kind == .multi, let multi = fits.multi {
            let tracks = multi.tracks.compactMap { track -> PlaybackTrack? in
                let points = track.keyframes.isEmpty ? track.sampled : track.keyframes
                guard let first = points.first else { return nil }
                return PlaybackTrack(delay: track.onsetMs, origin: nil, points: points.map {
                    TransformKeyframe(
                        t: $0.t, tMs: $0.tMs, x: $0.x - first.x, y: $0.y - first.y, scale: 1, rotationDeg: 0
                    )
                })
            }
            if !tracks.isEmpty { return playback(tracks, aspect: timing.padAspectRatio) }
        }

        let safeScaledMs = timing.scaledDurationMs.isFinite ? max(1.0, timing.scaledDurationMs) : 320.0
        let durMs = MotionAnalysis.safeRoundedInt(safeScaledMs, fallback: 320)
        let durSec = safeScaledMs / 1000.0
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
            // Every export plays the fitted spring, the same one the app previews. CSS and After Effects
            // have no spring with launch velocity, so they get it as keyframes that run until it rests.
            let played = ScalarPhysics.springKeyframes(s, durationMs: safeScaledMs)
            let playedMs = MotionAnalysis.safeRoundedInt(played.durationMs, fallback: durMs)
            let mass = ScalarPhysics.number(s.mass, 2)
            let stiffness = ScalarPhysics.number(s.stiffness, 2)
            let damping = ScalarPhysics.number(s.damping, 2)
            let launches = abs(s.initialVelocity) >= 0.005
            // The fit measures velocity in travels per second. Framer Motion and Reanimated want units per second.
            let velocity = launches ? "\(ScalarPhysics.number(s.initialVelocity, 2)) * (to - from)" : "0"
            css = "transition: transform \(playedMs)ms \(ScalarPhysics.cssLinear(played.keyframes));"
            framer = "transition={{ type: \"spring\", mass: \(mass), stiffness: \(stiffness), damping: \(damping), velocity: \(velocity) }}"
            swiftUI = launches
                ? ".interpolatingSpring(mass: \(mass), stiffness: \(stiffness), damping: \(damping), initialVelocity: \(ScalarPhysics.number(s.initialVelocity, 2)))"
                : String(format: ".spring(response: %.4f, dampingFraction: %.4f)", s.response, s.dampingRatio)
            reanimated = "withSpring(to, { mass: \(mass), stiffness: \(stiffness), damping: \(damping), velocity: \(velocity) })"
            // Remotion's spring() has no launch velocity.
            remotion = launches
                ? remotionKeyframes(played.keyframes, durationMs: played.durationMs)
                : "spring({ frame, fps, config: { mass: \(mass), stiffness: \(stiffness), damping: \(damping) } })"
            ae = afterEffectsKeyframes(durationSec: played.durationMs / 1000.0, keyframes: played.keyframes)

        case .bounce, .keyframes, .raw:
            if kind == .path, let pf = fits.path, max(pf.keyframes.count, pf.sampledPoints.count) >= 2 {
                let kfs = pf.keyframes.count >= 2 ? pf.keyframes : pf.sampledPoints
                let first = kfs[0]
                let aspect = pf.padAspectRatio ?? timing.padAspectRatio ?? 1
                // Positions are offsets from the layer's initial pose.
                // Use one display scale on both physical axes.
                if pf.cubicSegments.isEmpty {
                    return playback([PlaybackTrack(delay: 0, origin: nil, points: kfs.map {
                        TransformKeyframe(t: $0.t, tMs: $0.tMs, x: $0.x - first.x, y: $0.y - first.y,
                                          scale: 1, rotationDeg: 0)
                    })], aspect: aspect)
                }
                func decimal(_ value: Double) -> String { ScalarPhysics.number(value, 7) }
                func x(_ k: PathKeyframe2D) -> String { String(format: "%.6f", (k.x - first.x) * aspect * 100) }
                func y(_ k: PathKeyframe2D) -> String { String(format: "%.6f", (k.y - first.y) * 100) }
                let times = kfs.map { decimal($0.t) }.joined(separator: ", ")
                let xs = kfs.map(x).joined(separator: ", ")
                let ys = kfs.map(y).joined(separator: ", ")
                let pathMs = decimal(kfs.last?.tMs ?? timing.scaledDurationMs)
                let pathSeconds = decimal(kfs.last.map { $0.tMs / 1_000 } ?? durSec)
                let evaluator = pf.evaluator
                var progressStops: [String] = []
                for (a, b) in zip(pf.timingKnots, pf.timingKnots.dropFirst()) {
                    for index in 0..<4 {
                        let t = a.t + (b.t - a.t) * Double(index) / 4
                        if let s = evaluator.arcProgress(at: t) {
                            progressStops.append("\(String(format: "%.6f", s)) \(decimal(t * 100))%")
                        }
                    }
                }
                if let end = evaluator.arcProgress(at: 1) {
                    progressStops.append("\(decimal(end)) 100%")
                }
                let easing = progressStops.count >= 2 ? "linear(\(progressStops.joined(separator: ", ")))" : "linear"
                // Anchor the actual cubic, avoiding lookup-table roundoff at t = 0.
                let origin = pf.cubicSegments[0]
                let offsets = pf.cubicSegments.map { $0.scalingX(by: aspect, from: (origin.p0x, origin.p0y)) }
                let cssPath = svgPathData(for: offsets, scale: 100)
                let lastDistance = pf.fittedArcLength > 0 ? 100 : 0
                css = """
                /* The path starts at the layer origin. One pad height equals 100 CSS px. */
                .momo-path {
                  offset-path: path("\(cssPath)");
                  offset-anchor: 0px 0px;
                  offset-rotate: 0deg;
                  animation: momo-path \(pathMs)ms \(easing) both;
                }
                @keyframes momo-path {
                  from { offset-distance: 0%; }
                  to { offset-distance: \(lastDistance)%; }
                }
                """
                framer = """
                animate={{ x: [\(xs)], y: [\(ys)] }}
                transition={{ duration: \(pathSeconds), times: [\(times)], ease: "linear" }}
                """
                let swiftKeys = zip(kfs, kfs.dropFirst()).map { a, b in
                    let seconds = decimal((b.tMs - a.tMs) / 1_000)
                    return (x: "        LinearKeyframe(\(x(b)), duration: \(seconds))",
                            y: "        LinearKeyframe(\(y(b)), duration: \(seconds))")
                }
                swiftUI = """
                // One pad height equals 100 points.
                content.keyframeAnimator(initialValue: CGPoint(x: \(x(first)), y: \(y(first))), trigger: trigger) { view, position in
                    view.offset(x: position.x, y: position.y)
                } keyframes: { _ in
                    KeyframeTrack(\\.x) {
                \(swiftKeys.map(\.x).joined(separator: "\n"))
                    }
                    KeyframeTrack(\\.y) {
                \(swiftKeys.map(\.y).joined(separator: "\n"))
                    }
                }
                """
                reanimated = """
                const progress = useSharedValue(0);
                const pathStyle = useAnimatedStyle(() => ({
                  transform: [
                    { translateX: interpolate(progress.value, [\(times)], [\(xs)]) },
                    { translateY: interpolate(progress.value, [\(times)], [\(ys)]) },
                  ],
                }));
                // Run when playback starts.
                progress.value = 0;
                progress.value = withTiming(1, { duration: \(pathMs), easing: Easing.linear });
                """
                remotion = """
                const { fps } = useVideoConfig();
                const times = [\(times)].map(t => t * \(pathSeconds) * fps);
                const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" };
                const x = interpolate(frame, times, [\(xs)], clamp);
                const y = interpolate(frame, times, [\(ys)], clamp);
                """
                let aePositions = kfs.map { "[\(x($0)), \(y($0))]" }.joined(separator: ", ")
                let aeTimes = kfs.map { "t0 + \(decimal($0.tMs / 1_000))" }.joined(separator: ", ")
                ae = """
                // 2D Position property. One pad height equals 100 composition pixels.
                var times = [\(aeTimes)];
                var base = prop.valueAtTime(t0, false);
                var positions = [\(aePositions)];
                for (var i = 0; i < positions.length; i++) {
                  positions[i][0] += base[0];
                  positions[i][1] += base[1];
                }
                prop.setValuesAtTimes(times, positions);
                for (var i = 0; i < times.length; i++) {
                  var key = prop.nearestKeyIndex(times[i]);
                  prop.setInterpolationTypeAtKey(key, KeyframeInterpolationType.LINEAR, KeyframeInterpolationType.LINEAR);
                  prop.setSpatialAutoBezierAtKey(key, false);
                  prop.setSpatialContinuousAtKey(key, false);
                  prop.setSpatialTangentsAtKey(key, [0, 0], [0, 0]);
                }
                """
            } else {
                // Raw playback bypasses idealized floor contacts and decimation.
                let stops: [Keyframe1D]
                if model == .raw && rawCurve.count > 1 {
                    stops = rawCurve.map {
                        Keyframe1D(t: $0.t, tMs: $0.t * timing.scaledDurationMs,
                                   value: $0.value, velocity: $0.velocity)
                    }
                } else if model != .bounce && !fits.keyframes.isEmpty {
                    stops = fits.keyframes
                } else {
                    stops = bn.keyframes
                }
                let times = stops.map { ScalarPhysics.number($0.t, 4) }.joined(separator: ", ")
                let vals = stops.map { ScalarPhysics.number($0.value, 3) }.joined(separator: ", ")
                css = cssKeyframes(stops, durationMs: durMs)
                framer = """
                const progress = [\(vals)];
                animate={{ y: progress.map((p) => from + (to - from) * p) }}
                transition={{ duration: \(ScalarPhysics.number(durSec, 3)), times: [\(times)], ease: "linear" }}
                """
                swiftUI = swiftUIKeyframes(stops, durationSec: durSec)
                reanimated = """
                // Run t from 0 to 1 with withTiming(1, { duration: \(durMs), easing: Easing.linear })
                const progress = interpolate(t.value, [\(times)], [\(vals)], Extrapolation.CLAMP);
                """
                remotion = remotionKeyframes(stops, durationMs: timing.scaledDurationMs)
                ae = afterEffectsKeyframes(durationSec: durSec, keyframes: stops)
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
                format: "interpolate(frame, [0, %.6f * fps], [0, 1], { easing: Easing.bezier(%.3f, %.3f, %.3f, %.3f), extrapolateLeft: \"clamp\", extrapolateRight: \"clamp\" })",
                durSec, b.x1, b.y1, b.x2, b.y2
            )
            ae = afterEffectsBezier(durationSec: durSec, bezier: b)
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

    private struct PlaybackTrack {
        let delay: Double
        let origin: (x: Double, y: Double)?
        let points: [TransformKeyframe]
    }

    private static func playback(_ tracks: [PlaybackTrack], aspect: Double?) -> CodeSnippets {
        // Untagged transforms retain the old layer-relative sizing.
        // With a measured pad, use 100 display units per pad height.
        func offset(_ value: Double, horizontal: Bool) -> String {
            guard let aspect else { return percent(value) }
            return number(value * (horizontal ? aspect : 1) * 100) + "px"
        }
        let durationMs = tracks.map { $0.delay + ($0.points.last?.tMs ?? 0) }.max() ?? 0
        let css = tracks.enumerated().map { index, track in
            let name = "momo-track-\(index + 1)"
            let stops = track.points.map { point in
                "  \(percent(point.t)) { transform: translate(\(offset(point.x, horizontal: true)), \(offset(point.y, horizontal: false))) rotate(\(number(point.rotationDeg))deg) scale(\(number(point.scale))); }"
            }.joined(separator: "\n")
            let origin = track.origin.map { "  transform-origin: \(percent($0.x)) \(percent($0.y));\n" } ?? ""
            return """
            @keyframes \(name) {
            \(stops)
            }
            [data-momo-track="\(index + 1)"] {
            \(origin)  animation: \(name) \(number(track.points.last?.tMs ?? 0))ms linear \(number(track.delay))ms both;
            }
            """
        }.joined(separator: "\n\n")

        let framerTracks = tracks.map { track in
            let times = track.points.map { number($0.t) }.joined(separator: ", ")
            let xs = track.points.map { "\"\(offset($0.x, horizontal: true))\"" }.joined(separator: ", ")
            let ys = track.points.map { "\"\(offset($0.y, horizontal: false))\"" }.joined(separator: ", ")
            let scales = track.points.map { number($0.scale) }.joined(separator: ", ")
            let turns = track.points.map { number($0.rotationDeg) }.joined(separator: ", ")
            let origin = track.origin.map { ", style: { transformOrigin: \"\(percent($0.x)) \(percent($0.y))\" }" } ?? ""
            let delay = number(track.delay / 1000)
            let duration = number((track.points.last?.tMs ?? 0) / 1000)
            return """
              { animate: { x: [\(xs)], y: [\(ys)], scale: [\(scales)], rotate: [\(turns)] },
                transition: { ease: "linear", delay: \(delay), duration: \(duration), times: [\(times)] }\(origin) }
            """
        }.joined(separator: ",\n")

        let table = tracks.map { track in
            let rows = track.points.map { point in
                let values = [track.delay + point.tMs, point.x * (aspect ?? 1), point.y, point.scale, point.rotationDeg]
                return "    [\(values.map(number).joined(separator: ", "))]"
            }.joined(separator: ",\n")
            return "  [\n\(rows)\n  ]"
        }.joined(separator: ",\n")
        let origins = tracks.map { track in
            let origin = track.origin ?? (0.5, 0.5)
            return "[\(number(origin.x)), \(number(origin.y))]"
        }.joined(separator: ", ")

        let width = aspect == nil ? "width" : "100"
        let height = aspect == nil ? "height" : "100"
        let unit = aspect == nil ? "%" : "px"
        return CodeSnippets(
            css: css,
            framerMotion: """
            // Spread momoTracks[index] onto each motion element in onset order.
            const momoTracks = [
            \(framerTracks)
            ];
            """,
            swiftUI: """
            // Pass one row set and its origin to each track's view. Share a playback start Date.
            let momoTracks: [[[Double]]] = [
            \(table)
            ]
            let momoOrigins: [[Double]] = [\(origins)]

            func momoPlayback<Content: View>(
                _ content: Content, track: Int, startedAt: Date, width: CGFloat, height: CGFloat
            ) -> some View {
                TimelineView(.animation) { clock in
                    let rows = momoTracks[track]
                    let ms = clock.date.timeIntervalSince(startedAt) * 1000
                    let hi = rows.firstIndex { $0[0] > ms } ?? (rows.count - 1)
                    let a = rows[max(0, hi - 1)]
                    let b = rows[hi]
                    let f = max(0, min(1, (ms - a[0]) / max(0.000001, b[0] - a[0])))
                    let pose = zip(a, b).map { $0 + ($1 - $0) * f }
                    let origin = UnitPoint(x: momoOrigins[track][0], y: momoOrigins[track][1])
                    content
                        .scaleEffect(pose[3], anchor: origin)
                        .rotationEffect(.degrees(pose[4]), anchor: origin)
                        .offset(x: \(width) * pose[1], y: \(height) * pose[2])
                }
            }
            """,
            reanimated: """
            // Share one clock between the tracks. Pass each target's bounds to useMomoTrack.
            import { Easing, Extrapolation, interpolate, useAnimatedStyle, withTiming } from "react-native-reanimated";
            const momoTracks = [
            \(table)
            ];
            const momoOrigins = [\(origins)];

            // Start playback once: clock.value = withTiming(\(number(durationMs)), { duration: \(number(durationMs)), easing: Easing.linear });
            function useMomoTrack(index, clock, width, height) {
              const rows = momoTracks[index];
              const [ax, ay] = momoOrigins[index];
              const times = rows.map(row => row[0]);
              const values = [1, 2, 3, 4].map(channel => rows.map(row => row[channel]));
              return useAnimatedStyle(() => {
                const x = interpolate(clock.value, times, values[0], Extrapolation.CLAMP);
                const y = interpolate(clock.value, times, values[1], Extrapolation.CLAMP);
                const scale = interpolate(clock.value, times, values[2], Extrapolation.CLAMP);
                const rotate = interpolate(clock.value, times, values[3], Extrapolation.CLAMP);
                return {
                  transformOrigin: [ax * width, ay * height, 0],
                  transform: [{ translateX: x * \(width) }, { translateY: y * \(height) }, { rotate: rotate + "deg" }, { scale }],
                };
              });
            }
            """,
            remotion: """
            // In the component, pass useCurrentFrame() and useVideoConfig().fps to momoStyle.
            const momoTracks = [
            \(table)
            ];
            const momoOrigins = [\(origins)];

            function momoStyle(index, frame, fps) {
              const rows = momoTracks[index];
              const [ax, ay] = momoOrigins[index];
              const times = rows.map(row => row[0]);
              const read = channel => interpolate(frame * 1000 / fps, times, rows.map(row => row[channel]), {
                extrapolateLeft: "clamp", extrapolateRight: "clamp",
              });
              return {
                transformOrigin: (ax * 100) + "% " + (ay * 100) + "%",
                transform: "translate(" + (read(1) * 100) + "\(unit), " + (read(2) * 100) + "\(unit)) rotate(" + read(4) + "deg) scale(" + read(3) + ")",
              };
            }
            """,
            afterEffects: """
            // Pass unanimated 2D layers in onset order and an explicit start time in seconds.
            var momoTracks = [
            \(table)
            ];
            var momoOrigins = [\(origins)];

            function applyMomoTrack(layer, index, startTime) {
              var transform = layer.transform;
              var base = transform.position.value;
              var origin = transform.anchorPoint.value;
              var bounds = layer.sourceRectAtTime(startTime, false);
              var anchor = [bounds.left + bounds.width * momoOrigins[index][0], bounds.top + bounds.height * momoOrigins[index][1]];
              transform.anchorPoint.setValue(anchor);
              for (var i = 0; i < momoTracks[index].length; i++) {
                var row = momoTracks[index][i];
                var time = startTime + row[0] / 1000;
                transform.position.setValueAtTime(time, [base[0] + anchor[0] - origin[0] + row[1] * \(aspect == nil ? "bounds.width" : "100"),
                                                        base[1] + anchor[1] - origin[1] + row[2] * \(aspect == nil ? "bounds.height" : "100")]);
                transform.scale.setValueAtTime(time, [row[3] * 100, row[3] * 100]);
                transform.rotation.setValueAtTime(time, row[4]);
                for (var j = 0; j < 3; j++) {
                  var property = [transform.position, transform.scale, transform.rotation][j];
                  property.setInterpolationTypeAtKey(property.nearestKeyIndex(time), KeyframeInterpolationType.LINEAR, KeyframeInterpolationType.LINEAR);
                }
              }
            }
            """
        )
    }

    private static func number(_ value: Double) -> String {
        guard value.isFinite else { return "0.00000" }
        let clean = (value == 0 || abs(value) < 0.000005) ? 0.0 : value
        return String(format: "%.5f", clean)
    }

    private static func percent(_ value: Double) -> String {
        number(value * 100) + "%"
    }

    private static func afterEffectsBezier(durationSec: Double, bezier: BezierFit) -> String {
        let outInfluence = max(0.1, min(100.0, bezier.x1 * 100.0))
        let inInfluence = max(0.1, min(100.0, (1.0 - bezier.x2) * 100.0))
        let outSlope = bezier.y1 / (outInfluence / 100.0)
        let inSlope = (1.0 - bezier.y2) / (inInfluence / 100.0)
        return String(
            format: """
            // After Effects ExtendScript for a scalar property with two keys (%.3fs)
            var rate = (prop.keyValue(2) - prop.keyValue(1)) / (prop.keyTime(2) - prop.keyTime(1));
            var outEase = new KeyframeEase(rate * %.6f, %.1f);
            var inEase = new KeyframeEase(rate * %.6f, %.1f);
            prop.setInterpolationTypeAtKey(1, KeyframeInterpolationType.BEZIER);
            prop.setInterpolationTypeAtKey(2, KeyframeInterpolationType.BEZIER);
            prop.setTemporalEaseAtKey(1, [outEase], [outEase]);
            prop.setTemporalEaseAtKey(2, [inEase], [inEase]);
            """,
            durationSec, outSlope, outInfluence, inSlope, inInfluence
        )
    }

    /// A transition always starts at 0 and stops at 1. Motion that launches from the floor or ends in the air
    /// needs an animation, or the browser jumps on the first or last frame.
    private static func cssKeyframes(_ stops: [Keyframe1D], durationMs: Int) -> String {
        let linear = ScalarPhysics.cssLinear(stops)
        if let first = stops.first, let last = stops.last,
           abs(first.value) < 0.005, abs(last.value - 1) < 0.005 {
            return "transition: transform \(durationMs)ms \(linear);"
        }
        return """
        @keyframes momo-motion { from { transform: var(--momo-from); } to { transform: var(--momo-to); } }
        animation: momo-motion \(durationMs)ms \(linear) both;
        """
    }

    private static func remotionKeyframes(_ keyframes: [Keyframe1D], durationMs: Double) -> String {
        let seconds = keyframes.map { ScalarPhysics.number($0.t * durationMs / 1000.0, 4) }.joined(separator: ", ")
        let values = keyframes.map { ScalarPhysics.number($0.value, 3) }.joined(separator: ", ")
        return "interpolate(frame / fps, [\(seconds)], [\(values)], { extrapolateLeft: \"clamp\", extrapolateRight: \"clamp\" })"
    }

    private static func swiftUIKeyframes(_ keyframes: [Keyframe1D], durationSec: Double) -> String {
        // Round the running time, not each step, so contacts late in the motion stay on time.
        let times = keyframes.map { ($0.t * durationSec * 10_000).rounded() / 10_000 }
        let lines = keyframes.indices.dropFirst().map { i in
            "        LinearKeyframe(\(ScalarPhysics.number(keyframes[i].value, 3)), duration: \(ScalarPhysics.number(times[i] - times[i - 1], 4)))"
        }
        return """
        KeyframeAnimator(initialValue: \(ScalarPhysics.number(keyframes.first?.value ?? 0, 3)), trigger: play) { progress in
            content.offset(y: from + (to - from) * progress)
        } keyframes: { _ in
            KeyframeTrack {
        \(lines.joined(separator: "\n"))
            }
        }
        """
    }

    private static func afterEffectsKeyframes(durationSec: Double, keyframes: [Keyframe1D]) -> String {
        let lines = keyframes.map { kf in
            String(format: "prop.setValueAtTime(t0 + %.4f, startVal + delta * %.4f);", kf.t * durationSec, kf.value)
        }.joined(separator: "\n")
        return "// After Effects ExtendScript (\(keyframes.count) keyframes, \(MotionAnalysis.safeRoundedInt(durationSec * 1000))ms)\n" + lines
    }
}

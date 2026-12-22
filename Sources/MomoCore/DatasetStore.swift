import Foundation

public enum CaptureLabel: String, Codable, CaseIterable, Sendable, Identifiable {
    case freeform = "freeform"
    case easeOut = "ease_out"
    case easeInOut = "ease_in_out"
    case easeIn = "ease_in"
    case spring = "spring"
    case bounce = "bounce"
    case path = "path"
    case scale = "scale"
    case rotation = "rotation"
    case multi = "multi"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .freeform: return "Freeform"
        case .easeOut: return "Ease Out"
        case .easeInOut: return "Ease In-Out"
        case .easeIn: return "Ease In"
        case .spring: return "Spring"
        case .bounce: return "Bounce"
        case .path: return "Position Path"
        case .scale: return "Scale"
        case .rotation: return "Rotation"
        case .multi: return "Multi-Object"
        }
    }

    public var shortcutDigit: String {
        switch self {
        case .freeform: return "0"
        case .easeOut: return "1"
        case .easeInOut: return "2"
        case .easeIn: return "3"
        case .spring: return "4"
        case .bounce: return "5"
        case .path: return "6"
        case .scale: return "7"
        case .rotation: return "8"
        case .multi: return "9"
        }
    }

    /// The kind this label promises, or nil for a freeform capture, which promises nothing.
    public var expectedKind: MotionKind? {
        switch self {
        case .freeform: return nil
        case .easeOut, .easeInOut, .easeIn: return .easing
        case .spring: return .spring
        case .bounce: return .bounce
        case .path: return .path
        case .scale: return .scale
        case .rotation: return .rotation
        case .multi: return .multi
        }
    }

    public var expectedBezierFamily: String? {
        switch self {
        case .easeOut: return "Ease Out"
        case .easeInOut: return "Ease In-Out"
        case .easeIn: return "Ease In"
        default: return nil
        }
    }
}

public struct LabeledCapture: Codable, Sendable, Identifiable {
    public let id: String
    public let recordedAt: String
    public let label: CaptureLabel
    public let note: String
    public let frames: [TrackpadFrame]

    public init(
        id: String = MotionAnalyzer.generateShortTakeId(),
        recordedAt: String = MomoPaths.iso8601String(),
        label: CaptureLabel,
        note: String = "",
        frames: [TrackpadFrame]
    ) {
        self.id = id
        self.recordedAt = recordedAt
        self.label = label
        self.note = note
        self.frames = frames
    }
}

public struct DatasetStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func save(_ capture: LabeledCapture) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(capture)
        let filename = "\(capture.label.rawValue)_\(capture.id).json"
        let url = directory.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    public func delete(_ capture: LabeledCapture) {
        let filename = "\(capture.label.rawValue)_\(capture.id).json"
        let url = directory.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: url)
    }

    public func loadAll() -> [LabeledCapture] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        let items: [LabeledCapture] = urls
            .filter { $0.pathExtension == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(LabeledCapture.self, from: data)
            }
        return items.sorted { $0.recordedAt < $1.recordedAt }
    }

    public func countsByLabel() -> [CaptureLabel: Int] {
        var counts: [CaptureLabel: Int] = [:]
        for item in loadAll() {
            counts[item.label, default: 0] += 1
        }
        return counts
    }
}

extension GestureHarness {
    /// Evaluate every real human-recorded capture in a dataset directory against the current solver.
    ///
    /// A labeled capture passes only when the solver returns the labeled kind and easing family.
    /// A freeform capture has no right answer to compare with, so it passes only when the chosen model
    /// reproduces the recording within the limits in `FreeformQualityGate`.
    public static func runDataset(directory: URL) -> [HarnessCaseResult] {
        DatasetStore(directory: directory).loadAll().map(evaluate)
    }

    static func evaluate(_ cap: LabeledCapture) -> HarnessCaseResult {
        let title = cap.note.isEmpty
            ? "\(cap.label.displayTitle) (\(cap.id))"
            : "\(cap.label.displayTitle) — \(cap.note)"

        guard let analysis = MotionAnalyzer.analyze(frames: cap.frames, id: cap.id) else {
            return unanalyzedResult(cap, title: title)
        }

        guard let expectedKind = cap.label.expectedKind else {
            let gate = FreeformQualityGate.evaluate(analysis, frames: cap.frames)
            return HarnessCaseResult(
                name: "\(title) / \(gate.headline)",
                expectedKind: nil,
                actualKind: analysis.detectedKind,
                passed: gate.passed,
                analysis: analysis,
                notes: ([analysis.metrics.summary] + gate.checks.map(\.description)).joined(separator: " ")
            )
        }

        let familyMatch = cap.label.expectedBezierFamily.map { analysis.fits.bezier.family == $0 } ?? true
        let contactGate = FreeformQualityGate.usesMultipleContacts(analysis.detectedKind)
            ? FreeformQualityGate.evaluate(analysis, frames: cap.frames) : nil
        return HarnessCaseResult(
            name: title,
            expectedKind: expectedKind,
            actualKind: analysis.detectedKind,
            passed: analysis.detectedKind == expectedKind && familyMatch && (contactGate?.passed ?? true),
            analysis: analysis,
            notes: ([analysis.metrics.summary] + (contactGate?.checks.map(\.description) ?? [])).joined(separator: " ")
        )
    }

    /// A capture the solver cannot read counts as a failure instead of dropping out of the total.
    private static func unanalyzedResult(_ cap: LabeledCapture, title: String) -> HarnessCaseResult {
        // HarnessCaseResult requires a model for display, even on a failed analysis.
        let placeholder = PresetStore.builtInPresets[0].toAnalysis()
        return HarnessCaseResult(
            name: "\(title) / No Analysis",
            expectedKind: cap.label.expectedKind,
            actualKind: placeholder.detectedKind,
            passed: false,
            analysis: placeholder,
            notes: "The solver returned nothing for \(cap.frames.count) frames. The curve shown is a placeholder preset."
        )
    }
}

/// Scores an unlabeled capture by how closely the chosen model reproduces what the finger did.
///
/// Check each model against the raw contact geometry and timing as well as its fitted samples.
struct FreeformQualityGate {
    struct Check: CustomStringConvertible {
        let name: String
        let value: Double
        let limit: Double
        let unit: String
        /// NaN compares false, so a broken measurement fails.
        var passed: Bool { value <= limit }
        var description: String {
            String(format: "%@ %.1f%@ (limit %.1f%@).", name, value, unit, limit, unit)
        }
    }

    let checks: [Check]

    var passed: Bool { !checks.isEmpty && checks.allSatisfy(\.passed) }

    /// The failing checks, or the model's own error when everything passes.
    var headline: String {
        let failures = checks.filter { !$0.passed }
        let shown = failures.isEmpty ? Array(checks.prefix(1)) : failures
        return shown
            .map { String(format: "%@ %.1f%@, Limit %.1f%@", $0.name, $0.value, $0.unit, $0.limit, $0.unit) }
            .joined(separator: " / ")
    }

    static func evaluate(_ analysis: MotionAnalysis, frames: [TrackpadFrame]) -> FreeformQualityGate {
        var checks = modelChecks(analysis)
        if usesMultipleContacts(analysis.detectedKind) {
            checks += contactChecks(analysis, frames: frames)
        } else if (frames.map(\.touches.count).max() ?? 0) == 1 {
            // A tap before or after the stroke is not part of its travel.
            // Keep every moving run, including any that the solver omitted.
            let runs = SignalProcessor.extractTracks(from: frames)
            let samples = runs.count <= 1 ? frames.flatMap(\.touches) : runs.filter { run in
                extent(run.samples.map { ($0.x, $0.y) }) >= 0.01
            }.flatMap(\.samples).sorted { $0.tMs < $1.tMs }
            checks += windowChecks(analysis, samples: samples, captureStart: frames.map(\.tMs).min() ?? 0)
        }
        return FreeformQualityGate(checks: checks)
    }

    static func usesMultipleContacts(_ kind: MotionKind) -> Bool {
        switch kind {
        case .multi, .scale, .rotation, .transform: return true
        default: return false
        }
    }

    // MARK: - Model Error

    private static func modelChecks(_ analysis: MotionAnalysis) -> [Check] {
        let fits = analysis.fits
        let values = analysis.rawCurve.map(\.value)
        let range = max(1e-6, (values.max() ?? 1) - (values.min() ?? 0))

        switch analysis.detectedKind {
        case .easing:
            return [Check(name: "Easing Error", value: 100 * fits.bezier.rmse / range, limit: 5, unit: "%")]

        case .spring:
            // Looser than easing: human-performed springs and drawn spring waves idealize hand wobble into a clean oscillator
            return [Check(name: "Spring Error", value: 100 * fits.spring.rmse / range, limit: 18, unit: "%")]

        case .bounce:
            // Looser than easing: gravity arcs idealize a hand-drawn ball, and that cleanup is the point of the model
            return [
                Check(name: "Bounce Error", value: 100 * fits.bounce.rmse / range, limit: 12, unit: "%"),
                Check(name: "Missing Floor Impacts", value: fits.bounce.isFloorBounce ? 0 : 1, limit: 0, unit: "")
            ]

        case .path:
            guard let path = fits.path else { return [missingModel("Path")] }
            return [
                Check(name: "Path Timing Error", value: 100 * rmsError(path.sampledPoints, path.rawPoints), limit: 3, unit: "% of Pad"),
                Check(name: "Path Shape Error", value: 100 * path.maxSpatialError, limit: 2, unit: "% of Pad")
            ]

        case .scale, .rotation, .transform:
            guard let tf = fits.transform, tf.keyframes.count >= 2, tf.sampled.count >= 2 else {
                return [missingModel("Transform")]
            }
            var checks: [Check] = []
            if analysis.detectedKind != .rotation {
                let worst = tf.sampled.map { abs(interpolate(tf.keyframes, atMs: $0.tMs, \.scale) - $0.scale) / max(0.05, $0.scale) }.max()
                checks.append(Check(name: "Scale Error", value: 100 * (worst ?? .nan), limit: 6, unit: "%"))
            }
            if analysis.detectedKind != .scale {
                let worst = tf.sampled.map { abs(interpolate(tf.keyframes, atMs: $0.tMs, \.rotationDeg) - $0.rotationDeg) }.max()
                checks.append(Check(name: "Rotation Error", value: worst ?? .nan, limit: 5, unit: " deg"))
            }
            return checks

        case .multi:
            guard let multi = fits.multi, multi.objectCount >= 2,
                  multi.tracks.count == multi.objectCount,
                  multi.staggerDelaysMs.count == multi.objectCount else { return [missingModel("Multi-Object")] }
            let worstTrack = multi.tracks.map { rmsError($0.keyframes, $0.sampled) }.max() ?? .nan
            let latestOnset = multi.staggerDelaysMs.max() ?? .nan
            return [
                Check(name: "Track Error", value: 100 * worstTrack, limit: 3, unit: "% of Pad"),
                Check(name: "Latest Onset", value: latestOnset, limit: analysis.timing.rawDurationMs * analysis.timing.timeScale, unit: " ms")
            ]
        }
    }

    private static func missingModel(_ name: String) -> Check {
        Check(name: "Missing \(name) Model", value: 1, limit: 0, unit: "")
    }

    // MARK: - Raw Contacts

    private struct RawTrackError {
        let position: Double
        let onset: Double
        let end: Double
        let lostTravel: Double
        let taperError: Double
        let idleLead: Double
        let idleTail: Double
    }

    private static func contactChecks(_ analysis: MotionAnalysis, frames: [TrackpadFrame]) -> [Check] {
        let timing = analysis.timing
        let factor = timing.timeScale
        let times = frames.map(\.tMs)
        let rate = SignalProcessor.sampleRateHz(from: times)
        guard let captureStart = times.min(), factor.isFinite, factor > 0,
              let objects = analysis.fits.multi, objects.tracks.count == objects.staggerDelaysMs.count,
              objects.objectCount == objects.tracks.count else { return [missingModel("Contact Tracks")] }

        let isPair = analysis.detectedKind != .multi
        let observed = MultiGesture.contactsForFit(SignalProcessor.extractTracks(from: frames),
                                                   aspect: timing.padAspectRatio ?? 1)
        let expected = isPair ? observed : observed.filter { $0.onsetIndex != nil }
        guard expected.count >= 2, expected.count == objects.tracks.count,
              Dictionary(grouping: expected, by: \.id).mapValues(\.count) ==
                Dictionary(grouping: objects.tracks, by: \.fingerId).mapValues(\.count),
              let firstMotion = expected.filter({ $0.onsetIndex != nil }).map(\.onset).min() else {
            return [Check(name: "Missing or Extra Raw Contacts", value: 1, limit: 0, unit: "")]
        }
        guard !isPair || expected.count == 2 else { return [missingModel("Contact Pair")] }

        // A stagger begins with the first moving finger. A pair starts once both
        // fingers are present, so an auxiliary track can have a negative onset.
        let pairStart = max(firstMotion, expected.map(\.start).max() ?? firstMotion)
        let latestMotion = expected.map(\.motionEnd).max() ?? firstMotion
        let pairEnd = min(latestMotion, expected.map(\.end).min() ?? latestMotion)
        let reportedStart = captureStart + timing.trimmedLeadMs
        let reportedEnd = reportedStart + timing.durationMs
        let plannedStart = isPair ? pairStart : firstMotion
        let trackOrigin = reportedStart
        let plannedEnd = isPair ? pairEnd : latestMotion
        let clockTolerance = max(24, rate > 0 ? 2000 / rate : 24)

        let byID = Dictionary(grouping: expected, by: \.id)
        var matchedCounts: [Int: Int] = [:]
        var errors: [RawTrackError] = []
        var previousCrossings: [Double]?
        var staggerError: Double?
        var clockError = max(abs(reportedStart - plannedStart), abs(reportedEnd - plannedEnd))
        clockError = max(clockError, abs(timing.scaledDurationMs / factor - timing.durationMs))

        for (index, track) in objects.tracks.enumerated() {
            let occurrence = matchedCounts[track.fingerId, default: 0]
            guard let matches = byID[track.fingerId], matches.indices.contains(occurrence),
                  track.trackIndex == index, track.durationMs.isFinite, track.durationMs > 0,
                  track.onsetMs.isFinite, isPair || track.onsetMs >= 0, objects.staggerDelaysMs[index].isFinite,
                  index == 0 || track.onsetMs >= objects.tracks[index - 1].onsetMs,
                  validClock(track.sampled.map(\.tMs), duration: track.durationMs) else {
                return [missingModel("Contact Playback Clock")]
            }
            matchedCounts[track.fingerId] = occurrence + 1
            clockError = max(clockError, abs(objects.staggerDelaysMs[index] - track.onsetMs) / factor)
            let contact = matches[occurrence]
            if !isPair {
                let crossings = displacementTimes(contact.geometry)
                if let previousCrossings, let crossings {
                    let lags = zip(crossings, previousCrossings).map { $0 - $1 }.sorted()
                    // Only compare delays for translated copies of a stroke.
                    // A varying lag can be a real difference in speed.
                    if lags[4] - lags[0] <= clockTolerance {
                        let reported = (track.onsetMs - objects.tracks[index - 1].onsetMs) / factor
                        staggerError = max(staggerError ?? 0, abs(reported - lags[2]))
                    }
                }
                previousCrossings = crossings
            }
            let moving = contact.onsetIndex != nil
            let referenceStart = moving ? contact.onset : pairStart
            let referenceEnd = moving ? contact.motionEnd : pairEnd
            let start = trackOrigin + track.onsetMs / factor
            let end = start + track.durationMs / factor
            let rawWindow = contact.samples.filter { $0.tMs >= referenceStart && $0.tMs <= referenceEnd }
            guard rawWindow.count >= 2 else { return [missingModel("Measured Contact Window")] }

            let ts = track.sampled.map(\.tMs)
            let xs = track.sampled.map(\.x)
            let ys = track.sampled.map(\.y)
            let sum = rawWindow.reduce(0.0) { total, sample in
                let t = (sample.tMs - start) * factor
                let dx = interpolate(ts, xs, at: t) - sample.x
                let dy = interpolate(ts, ys, at: t) - sample.y
                return total + dx * dx + dy * dy
            }
            let rawExtent = extent(contact.samples.map { ($0.x, $0.y) })
            let keptExtent = extent(Array(zip(xs, ys)))
            // Compare spatial travel on a common clock that does not count each
            // frame-to-frame capacitive jitter as intended distance.
            let travelTimes = Array(stride(from: referenceStart, to: referenceEnd, by: 32)) + [referenceEnd]
            let rawTravel = travelLength(travelTimes.map { MultiGesture.position(in: contact.samples, at: $0) })
            let keptTravel = travelLength(travelTimes.map { time in
                let t = (time - start) * factor
                return (interpolate(ts, xs, at: t), interpolate(ts, ys, at: t))
            })
            let lostExtent = 1 - keptExtent / max(0.01, rawExtent)
            let lostArc = 1 - keptTravel / max(0.01, rawTravel)
            // The clock uses physical travel, independent of heading.
            let clockPoints = contact.geometry
            let clockExtent = extent(clockPoints.map { ($0.x, $0.y) })
            let startThreshold = max(0.004, min(0.01, clockExtent * 0.015))
            let firstMove = clockPoints.first {
                hypot($0.x - clockPoints[0].x, $0.y - clockPoints[0].y) > startThreshold
            }
            let taper = moving ? estimatedTaperEnd(clockPoints) : nil
            let lastMove = moving ? (taper ?? lastRawMovement(clockPoints)) : nil
            // A pivot anchor is supposed to be still. Only moving fingers have idle
            // lead/tail and travel coverage to score.
            errors.append(RawTrackError(
                position: sqrt(sum / Double(rawWindow.count)),
                onset: abs(start - referenceStart), end: abs(end - referenceEnd),
                lostTravel: moving ? max(0, lostExtent, lostArc) : 0,
                taperError: taper.map { abs(end - $0) } ?? 0,
                idleLead: moving ? max(0, (firstMove?.tMs ?? start) - start) : 0,
                idleTail: moving ? max(0, end - (lastMove ?? referenceStart)) : 0
            ))
        }

        var checks = [
            Check(name: "Raw Contact Position Error", value: 100 * (errors.map(\.position).max() ?? .nan), limit: 3, unit: "% of Pad"),
            Check(name: "Raw Contact Onset Error", value: errors.map(\.onset).max() ?? .nan, limit: clockTolerance, unit: " ms"),
            Check(name: "Raw Contact End Error", value: errors.map(\.end).max() ?? .nan, limit: clockTolerance, unit: " ms"),
            Check(name: "Raw Taper End Error", value: errors.map(\.taperError).max() ?? .nan, limit: 120, unit: " ms"),
            Check(name: "Raw Contact Lost Travel", value: 100 * (errors.map(\.lostTravel).max() ?? .nan), limit: 5, unit: "%"),
            Check(name: "Raw Contact Idle Lead", value: errors.map(\.idleLead).max() ?? .nan, limit: 120, unit: " ms"),
            Check(name: "Raw Contact Idle Tail", value: errors.map(\.idleTail).max() ?? .nan, limit: 120, unit: " ms"),
            Check(name: "Raw Contact Clock Error", value: clockError, limit: clockTolerance, unit: " ms")
        ]
        if let staggerError {
            checks.append(Check(name: "Raw Stagger Error", value: staggerError, limit: clockTolerance, unit: " ms"))
        }
        if isPair {
            checks += rawTransformChecks(analysis, contacts: expected, start: reportedStart, end: reportedEnd)
        }
        return checks
    }

    /// Compare the order of like strokes on the sensor clock, independently
    /// of the solver's start times. Ignore gestures that turn back.
    private static func displacementTimes(_ samples: [TouchSample]) -> [Double]? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let reach = hypot(last.x - first.x, last.y - first.y)
        guard reach >= 0.04 else { return nil }
        let travel = samples.map { hypot($0.x - first.x, $0.y - first.y) }
        var peak = 0.0
        for d in travel {
            peak = max(peak, d)
            if peak - d > max(0.004, 0.04 * reach) { return nil }
        }
        var times: [Double] = []
        for fraction in [0.15, 0.3, 0.5, 0.7, 0.85] {
            let level = fraction * reach
            guard let i = travel.firstIndex(where: { $0 >= level }), i > 0 else { return nil }
            let u = (level - travel[i - 1]) / (travel[i] - travel[i - 1])
            times.append(samples[i - 1].tMs + u * (samples[i].tMs - samples[i - 1].tMs))
        }
        return times
    }

    /// An independent clock for strong ease-outs. Measure when the remaining
    /// distance falls by successive factors of three. A rapid approach to
    /// the noise floor can still have hundreds of milliseconds to play.
    static func estimatedTaperEnd(_ samples: [TouchSample]) -> Double? {
        guard let last = samples.last, samples.count >= 10 else { return nil }
        let tail = samples.reversed().prefix(while: { $0.tMs >= last.tMs - 40 })
        let x = tail.reduce(0) { $0 + $1.x } / Double(tail.count)
        let y = tail.reduce(0) { $0 + $1.y } / Double(tail.count)
        let distance = samples.map { hypot($0.x - x, $0.y - y) }
        guard let reach = distance.max(), reach >= 0.045 else { return nil }
        func crossing(_ fraction: Double) -> Double? {
            let level = fraction * reach
            guard let i = distance.firstIndex(where: { $0 <= level }), i > 0 else { return nil }
            let f = (distance[i - 1] - level) / (distance[i - 1] - distance[i])
            return samples[i - 1].tMs + f * (samples[i].tMs - samples[i - 1].tMs)
        }
        guard let a = crossing(0.30), let b = crossing(0.10), let c = crossing(0.10 / 3),
              b - a >= 20, (0.68...1.25).contains((c - b) / (b - a)) else { return nil }
        // The ratio of successive intervals for an n-th power stop is
        // 3^(-1/n). Bound the extrapolation when the late crossing is noisy.
        let ratio = min(pow(3, -1 / 4.5), (c - b) / (b - a))
        let end = c + (c - a) * ratio * ratio / (1 - ratio * ratio)
        let power = -log(3.0) / log(ratio)
        for (i, point) in samples.enumerated() where point.tMs >= a {
            let expected = 0.30 * reach * pow(max(0, (end - point.tMs) / (end - a)), power)
            if abs(distance[i] - expected) > 0.0015 + 0.02 * reach { return nil }
        }
        return min(end, last.tMs)
    }

    private static func lastRawMovement(_ samples: [TouchSample]) -> Double? {
        guard let first = samples.first, let last = samples.last else { return nil }
        // A slow approach can spend a long time near its destination. Measure local
        // displacement instead of treating the whole neighborhood as stationary.
        let window = 48.0
        var motion: [(time: Double, distance: Double)] = []
        for sample in samples where sample.tMs >= first.tMs + window {
            let before = MultiGesture.position(in: samples, at: sample.tMs - window)
            motion.append((sample.tMs, hypot(sample.x - before.x, sample.y - before.y)))
        }
        guard !motion.isEmpty else { return last.tMs }
        let tail = motion.filter { $0.time >= last.tMs - 120 }.map(\.distance).sorted()
        let threshold = max(0.002, min(0.006, 2.5 * tail[tail.count / 2]))
        let strong = motion.last { $0.distance >= threshold }
        let stop = strong.map { $0.time - window * 0.5 } ?? first.tMs
        // Check slower motion on a wider baseline, independently of the
        // detector's short window. Resting jitter reverses inside this span.
        let origin = MultiGesture.position(in: samples, at: stop)
        guard hypot(last.x - origin.x, last.y - origin.y) > 0.012 else { return stop }
        for point in samples.reversed() where point.tMs > stop + 160 {
            let a = MultiGesture.position(in: samples, at: point.tMs - 160)
            let b = MultiGesture.position(in: samples, at: point.tMs - 80)
            let net = hypot(point.x - a.x, point.y - a.y)
            let arc = hypot(point.x - b.x, point.y - b.y) + hypot(b.x - a.x, b.y - a.y)
            if net > 0.0006 && net >= 0.95 * arc { return point.tMs - 80 }
        }
        return stop
    }

    private static func travelLength(_ points: [(x: Double, y: Double)]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { total, step in
            total + hypot(step.1.x - step.0.x, step.1.y - step.0.y)
        }
    }

    private static func validClock(_ times: [Double], duration: Double) -> Bool {
        guard let first = times.first, let last = times.last else { return false }
        return times.count >= 2 && abs(first) < 1e-6 && abs(last - duration) < 1e-5 &&
            zip(times, times.dropFirst()).allSatisfy { $0.isFinite && $1.isFinite && $0 < $1 }
    }

    private static func rawTransformChecks(
        _ analysis: MotionAnalysis, contacts: [MultiGesture.Contact], start: Double, end: Double
    ) -> [Check] {
        guard let fit = analysis.fits.transform,
              validClock(fit.sampled.map(\.tMs), duration: analysis.timing.scaledDurationMs),
              end > start else { return [missingModel("Transform Playback Clock")] }
        let a = contacts[0].samples
        let b = contacts[1].samples
        let rawTimes = Set((a + b).map(\.tMs).filter { $0 >= start && $0 <= end }).sorted()
        guard rawTimes.count >= 2 else { return [missingModel("Raw Transform Window")] }

        let pa0 = MultiGesture.position(in: a, at: start)
        let pb0 = MultiGesture.position(in: b, at: start)
        let baseX = (pa0.x + pb0.x) * 0.5
        let baseY = (pa0.y + pb0.y) * 0.5
        let aspect = analysis.timing.padAspectRatio ?? 1
        let baseDistance = hypot((pb0.x - pa0.x) * aspect, pb0.y - pa0.y)
        var lastAngle: Double?
        var crossedDegenerateDistance = false
        var rawRotation = 0.0
        var midpoint: [Double] = []
        var scale: [Double] = []
        var rotation: [Double] = []

        for t in [start] + rawTimes.filter({ $0 > start }) {
            let sample = fit.sample(at: (t - start) / (end - start))
            let pa = MultiGesture.position(in: a, at: t)
            let pb = MultiGesture.position(in: b, at: t)
            let distance = hypot((pb.x - pa.x) * aspect, pb.y - pa.y)
            let rawScale = max(0.35, 1 + 0.95 * log((distance + 0.10) / (baseDistance + 0.10)))
            let mx = (pa.x + pb.x) * 0.5 - baseX
            let my = (pa.y + pb.y) * 0.5 - baseY
            midpoint.append(hypot(mx - sample.x, my - sample.y))
            scale.append(abs(rawScale - sample.scale) / rawScale)
            if analysis.detectedKind == .scale { continue }
            if distance < 0.02 {
                crossedDegenerateDistance = true
                continue
            }
            let angle = atan2(pb.y - pa.y, (pb.x - pa.x) * aspect) * 180 / .pi
            if let lastAngle {
                // A collapsed separation has no observable direction. Follow the closest
                // axis on reappearance and otherwise keep the observed winding.
                let period = crossedDegenerateDistance ? 180.0 : 360.0
                rawRotation += (angle - lastAngle).remainder(dividingBy: period)
            }
            lastAngle = angle
            crossedDegenerateDistance = false
            rotation.append(rawRotation - sample.rotationDeg)
        }

        var checks = [
            Check(name: "Raw Pivot Error", value: 100 * hypot(baseX - fit.anchorX, baseY - fit.anchorY), limit: 3, unit: "% of Pad"),
            Check(name: "Raw Midpoint Error", value: 100 * rms(midpoint), limit: 3, unit: "% of Pad"),
            Check(name: "Raw Scale Error", value: 100 * rms(scale), limit: 6, unit: "%")
        ]
        if analysis.detectedKind != .scale {
            checks.append(Check(name: "Raw Rotation Error", value: rms(rotation), limit: 5, unit: " deg"))
        }
        return checks
    }

    private static func rms(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return .nan }
        return sqrt(values.reduce(0) { $0 + $1 * $1 } / Double(values.count))
    }

    // MARK: - Active Window

    /// Compares the trimmed window with the raw touches: how much of the gesture it lost, and how much rest it kept.
    private static func windowChecks(_ analysis: MotionAnalysis, samples: [TouchSample], captureStart: Double) -> [Check] {
        guard let first = samples.first, let last = samples.last,
              let path = analysis.fits.path, !path.rawPoints.isEmpty else { return [missingModel("Path")] }
        let rawExtent = extent(samples.map { ($0.x, $0.y) })
        let keptExtent = extent(path.rawPoints.map { ($0.x, $0.y) })
        guard rawExtent > 0.01 else { return [] }

        let moved = max(0.01, rawExtent * 0.03)
        let firstMoveMs = samples.first { hypot($0.x - first.x, $0.y - first.y) > moved }?.tMs ?? first.tMs
        let lastMoveMs = samples.last { hypot($0.x - last.x, $0.y - last.y) > moved }?.tMs ?? last.tMs
        let startMs = captureStart + analysis.timing.trimmedLeadMs
        let endMs = startMs + analysis.timing.durationMs

        var checks = [
            Check(name: "Lost Travel", value: 100 * max(0, 1 - keptExtent / rawExtent), limit: 5, unit: "%"),
            Check(name: "Idle Lead", value: max(0, firstMoveMs - startMs), limit: 200, unit: " ms"),
            Check(name: "Idle Tail", value: max(0, endMs - lastMoveMs), limit: 200, unit: " ms")
        ]
        if analysis.detectedKind == .easing {
            let points = CurveFitters.metricSamples(samples, width: analysis.timing.padAspectRatio ?? 1)
            checks += easingChecks(analysis.fits.bezier, samples: points, start: startMs, end: endMs)
        }
        return checks
    }

    // Score the rounded easing on the contact clock, independent of both
    // the fitted 2D path and the analyzer's filtered scalar projection.
    private static func easingChecks(
        _ fit: BezierFit, samples: [TouchSample], start: Double, end: Double
    ) -> [Check] {
        let a = MultiGesture.position(in: samples, at: start)
        let b = MultiGesture.position(in: samples, at: end)
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        let duration = end - start
        guard lengthSquared > 1e-6, duration > 0 else { return [missingModel("Easing Travel")] }
        func progress(_ time: Double) -> Double {
            let p = MultiGesture.position(in: samples, at: start + time)
            return ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared
        }
        let span = min(32, duration)
        var measured = 0.0, fitted = 0.0, error = 0.0
        var count = 0
        for sample in samples where sample.tMs >= start && sample.tMs <= end {
            count += 1
            let time = sample.tMs - start
            let delta = fit.value(at: time / duration) - progress(time)
            error += delta * delta
            let t = min(time, duration - span)
            measured = max(measured, abs(progress(t + span) - progress(t)))
            fitted = max(fitted, abs(fit.value(at: (t + span) / duration) - fit.value(at: t / duration)))
        }
        guard count >= 2 else { return [missingModel("Easing Samples")] }
        return [
            Check(name: "Raw Easing Error", value: 100 * sqrt(error / Double(count)), limit: 5, unit: "%"),
            Check(name: "Peak Speed Error", value: 100 * abs(fitted / max(measured, 1e-6) - 1), limit: 25, unit: "%")
        ]
    }

    private static func extent(_ points: [(Double, Double)]) -> Double {
        let xs = points.map(\.0)
        let ys = points.map(\.1)
        return hypot((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    // MARK: - Sampling

    /// RMS distance between a model and its reference at the reference's own timestamps, in pad units.
    private static func rmsError(_ model: [PathKeyframe2D], _ reference: [PathKeyframe2D]) -> Double {
        guard model.count >= 2, reference.count >= 2 else { return .nan }
        var sum = 0.0
        for point in reference {
            let (mx, my) = interpolateXY(model, atMs: point.tMs)
            let dx = mx - point.x
            let dy = my - point.y
            sum += dx * dx + dy * dy
        }
        return sqrt(sum / Double(reference.count))
    }

    private static func interpolateXY(_ points: [PathKeyframe2D], atMs tMs: Double) -> (Double, Double) {
        guard let next = points.firstIndex(where: { $0.tMs >= tMs }) else {
            guard let last = points.last else { return (.nan, .nan) }
            return (last.x, last.y)
        }
        guard next > 0 else { return (points[0].x, points[0].y) }
        let a = points[next - 1]
        let b = points[next]
        let u = (tMs - a.tMs) / max(1e-9, b.tMs - a.tMs)
        return (a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u)
    }

    private static func interpolate(_ points: [TransformKeyframe], atMs tMs: Double, _ value: (TransformKeyframe) -> Double) -> Double {
        guard let next = points.firstIndex(where: { $0.tMs >= tMs }) else {
            return points.last.map(value) ?? .nan
        }
        guard next > 0 else { return value(points[0]) }
        let a = points[next - 1]
        let b = points[next]
        let va = value(a)
        let vb = value(b)
        let u = (tMs - a.tMs) / max(1e-9, b.tMs - a.tMs)
        return va + (vb - va) * u
    }

    private static func interpolate(_ times: [Double], _ values: [Double], at tMs: Double) -> Double {
        guard let next = times.firstIndex(where: { $0 >= tMs }) else { return values.last ?? .nan }
        guard next > 0 else { return values[0] }
        let u = (tMs - times[next - 1]) / max(1e-9, times[next] - times[next - 1])
        return values[next - 1] + (values[next] - values[next - 1]) * u
    }
}

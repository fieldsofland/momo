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

    public var expectedKind: MotionKind {
        switch self {
        case .freeform: return .easing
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
        recordedAt: String = ISO8601DateFormatter().string(from: Date()),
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
    public static func runDataset(directory: URL) -> [HarnessCaseResult] {
        let store = DatasetStore(directory: directory)
        let captures = store.loadAll()

        return captures.compactMap { cap -> HarnessCaseResult? in
            guard let analysis = MotionAnalyzer.analyze(frames: cap.frames, id: cap.id) else {
                return nil
            }
            let kindMatch = analysis.detectedKind == cap.label.expectedKind
            let familyMatch: Bool
            if let expectedFam = cap.label.expectedBezierFamily {
                familyMatch = (analysis.fits.bezier.family == expectedFam)
            } else {
                familyMatch = true
            }
            let passed = kindMatch && familyMatch
            let title = cap.note.isEmpty
                ? "\(cap.label.displayTitle) (\(cap.id))"
                : "\(cap.label.displayTitle) — \(cap.note)"
            return HarnessCaseResult(
                name: title,
                expectedKind: cap.label.expectedKind,
                actualKind: analysis.detectedKind,
                passed: passed,
                analysis: analysis,
                notes: analysis.metrics.summary
            )
        }
    }
}

import Foundation

public enum OutputDeliveryMode: String, Codable, CaseIterable, Sendable {
    case autoPaste, copyOnly

    public var displayTitle: String {
        self == .autoPaste ? "Auto-Paste" : "Copy to Clipboard"
    }
}

public enum ClipboardCopyFormat: String, Codable, CaseIterable, Sendable {
    case promptChip, css, swiftUI, framerMotion, reanimated, json

    public var displayTitle: String {
        switch self {
        case .promptChip: "Prompt Chip"
        case .css: "CSS"
        case .swiftUI: "SwiftUI"
        case .framerMotion: "Framer"
        case .reanimated: "Reanimated"
        case .json: "JSON"
        }
    }
}

public struct MomoPreferences: Equatable, Sendable {
    public var deliveryMode: OutputDeliveryMode
    public var copyFormat: ClipboardCopyFormat

    public init(deliveryMode: OutputDeliveryMode = .copyOnly, copyFormat: ClipboardCopyFormat = .promptChip) {
        self.deliveryMode = deliveryMode
        self.copyFormat = copyFormat
    }

    public func formattedOutput(for analysis: MotionAnalysis) -> String {
        switch copyFormat {
        case .promptChip: analysis.promptReference
        case .css: analysis.snippets.css
        case .swiftUI: analysis.snippets.swiftUI
        case .framerMotion: analysis.snippets.framerMotion
        case .reanimated: analysis.snippets.reanimated
        case .json: analysis.compactAgentJSON
        }
    }

    public static func load(from url: URL = MomoConfig.url) -> Self {
        let values = try? MomoConfig.read(from: url)
        return Self(
            deliveryMode: (values?["deliveryMode"] as? String).flatMap(OutputDeliveryMode.init) ?? .copyOnly,
            copyFormat: (values?["copyFormat"] as? String).flatMap(ClipboardCopyFormat.init) ?? .promptChip
        )
    }

    public func save(to url: URL = MomoConfig.url) throws {
        try MomoConfig.update(["deliveryMode": deliveryMode.rawValue, "copyFormat": copyFormat.rawValue], at: url)
    }
}

/// Shared path and timestamp helpers honoring `HOME` environment overrides.
public enum MomoPaths {
    public static var homeDirectory: URL {
        if let envHome = ProcessInfo.processInfo.environment["HOME"], !envHome.isEmpty {
            return URL(fileURLWithPath: envHome, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public static var momoDirectory: URL {
        homeDirectory.appendingPathComponent(".momo", isDirectory: true)
    }

    /// Fast, thread-safe ISO-8601 timestamp matching `ISO8601DateFormatter().string(from:)`.
    public static func iso8601String(from date: Date = Date()) -> String {
        date.formatted(.iso8601)
    }
}

/// All settings share one JSON object. Preserve unknown fields, including non-string values.
public enum MomoConfig {
    public static var url: URL {
        MomoPaths.momoDirectory.appendingPathComponent("config.json")
    }
    private static let lock = NSLock()

    fileprivate static func read(from url: URL) throws -> [String: Any] {
        do {
            let data = try Data(contentsOf: url)
            guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return values
        } catch CocoaError.fileReadNoSuchFile {
            return [:]
        }
    }

    public static func string(for key: String, at url: URL = url) -> String? {
        try? read(from: url)[key] as? String
    }

    public static func update(_ changes: [String: String], at url: URL = url) throws {
        try lock.withLock {
            var values = try read(from: url)
            for (key, value) in changes { values[key] = value }
            let data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
    }
}

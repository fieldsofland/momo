import Foundation

public struct TakeStore: Sendable {
    public let directory: URL

    public init(directory: URL? = nil) {
        if let dir = directory {
            self.directory = dir
        } else {
            self.directory = MomoPaths.momoDirectory.appendingPathComponent("takes", isDirectory: true)
        }
    }

    private static func isValidId(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        return id.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x5F
                || byte == 0x2D
        }
    }

    public func save(_ analysis: MotionAnalysis) throws -> URL {
        guard Self.isValidId(analysis.id) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(analysis)
        let fileURL = directory.appendingPathComponent("\(analysis.id).json")
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    public func load(id: String) throws -> MotionAnalysis {
        guard Self.isValidId(id) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let fileURL = directory.appendingPathComponent("\(id).json")
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(MotionAnalysis.self, from: data)
    }

    public func list(limit: Int = 20) -> [MotionAnalysis] {
        let clampedLimit = max(0, limit)
        guard clampedLimit > 0 else { return [] }
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let jsonURLs = urls
            .filter { $0.pathExtension == "json" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
            .prefix(clampedLimit)

        let decoder = JSONDecoder()
        return jsonURLs.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(MotionAnalysis.self, from: data)
        }
    }
}

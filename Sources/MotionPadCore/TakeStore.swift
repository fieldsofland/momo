import Foundation

public struct TakeStore: Sendable {
    public let directory: URL

    public init(directory: URL? = nil) {
        if let dir = directory {
            self.directory = dir
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            self.directory = home.appendingPathComponent(".motionpad/takes", isDirectory: true)
        }
    }

    public func save(_ analysis: MotionAnalysis) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(analysis)
        let fileURL = directory.appendingPathComponent("\(analysis.id).json")
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    public func load(id: String) throws -> MotionAnalysis {
        let fileURL = directory.appendingPathComponent("\(id).json")
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(MotionAnalysis.self, from: data)
    }

    public func list(limit: Int = 20) -> [MotionAnalysis] {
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
            .prefix(limit)

        let decoder = JSONDecoder()
        return jsonURLs.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(MotionAnalysis.self, from: data)
        }
    }
}

import Foundation

/// A single easing curve or spring discovered while scanning a source repository.
public struct DiscoveredMotionToken: Codable, Sendable, Equatable {
    public let name: String
    public let model: FitModel
    public let bezier: BezierFit?
    public let spring: SpringFit?
    public let durationMs: Double?
    public let source: String
    public let notes: String?

    public init(
        name: String,
        model: FitModel,
        bezier: BezierFit?,
        spring: SpringFit?,
        durationMs: Double?,
        source: String,
        notes: String?
    ) {
        self.name = name
        self.model = model
        self.bezier = bezier
        self.spring = spring
        self.durationMs = durationMs
        self.source = source
        self.notes = notes
    }

    public func toPreset() -> MotionPreset {
        let family: String
        if model == .spring {
            family = "Spring"
        } else if let b = bezier {
            family = BezierControlPoints(x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2).family
        } else {
            family = "Easing"
        }
        return MotionPreset(
            id: "",
            name: name,
            family: family,
            model: model,
            durationMs: durationMs,
            bezier: bezier,
            spring: spring,
            isBuiltIn: false,
            source: source,
            notes: notes
        )
    }
}

/// Summary returned by scanning or importing motion tokens from a repository.
public struct CodebaseImportReport: Codable, Sendable, Equatable {
    public let rootPath: String
    public let filesScanned: Int
    public let discovered: [DiscoveredMotionToken]
    public let imported: [MotionPreset]
    public let skippedDuplicates: Int
    public let dryRun: Bool

    public var summaryText: String {
        if dryRun {
            if discovered.isEmpty {
                return "No easing curves or springs found in \(filesScanned) files."
            }
            return "Found \(discovered.count) motion token\(discovered.count == 1 ? "" : "s") across \(filesScanned) files."
        }
        if imported.isEmpty {
            if skippedDuplicates > 0 {
                return "All \(skippedDuplicates) found curves are already in Momo."
            }
            return "No easing curves or springs found."
        }
        let dupNote = skippedDuplicates > 0 ? " (\(skippedDuplicates) already saved)" : ""
        return "Imported \(imported.count) curve\(imported.count == 1 ? "" : "s")\(dupNote)."
    }
}

/// Scans a local codebase directory (CSS, SCSS, Tailwind, TS/JS, React Native / Reanimated,
/// Framer Motion, Remotion, SwiftUI, and W3C Design Tokens JSON) for easing curves and springs
/// and imports deduplicated presets straight into `PresetStore`.
public enum CodebaseMotionImporter {
    private static let ignoredDirectories: Set<String> = [
        ".git", ".hg", ".svn", "node_modules", ".build", "build", "dist", "out",
        ".next", ".nuxt", ".expo", ".turbo", ".cache", ".parcel-cache", ".vite",
        "DerivedData", "Pods", "Carthage", "vendor", "coverage", "__pycache__",
        ".venv", "venv", "storybook-static", ".storybook-out", ".xcodeproj", ".xcworkspace"
    ]

    private static let allowedExtensions: Set<String> = [
        "ts", "tsx", "js", "jsx", "mjs", "cjs",
        "css", "scss", "sass", "less",
        "swift", "json"
    ]

    private static let motionKeywords: [String] = [
        "ease", "easing", "curve", "bezier", "timing", "motion", "spring",
        "transition", "anim", "bounce", "snappy", "dease", "morph", "settle",
        "enter", "exit", "reveal", "stagger", "glide", "silk", "swift", "quart", "quint", "expo", "cubic"
    ]

    private static let nonMotionArrayKeywords: [String] = [
        "color", "colour", "rgb", "rgba", "hsl", "hsla", "hex", "fill", "stroke",
        "background", "bg", "border", "shadow", "rect", "frame", "inset", "padding",
        "margin", "size", "bounds", "matrix", "vec", "coord", "point", "pos",
        "viewport", "box", "radius", "radii", "rgba", "channel", "alpha", "weight",
        "version", "port", "ip", "date", "bbox"
    ]

    private static let nonMotionArrayKeywordSet: Set<String> = Set(nonMotionArrayKeywords)

    private static let maxFileBytes = 512 * 1024
    private static let maxFiles = 8000

    private struct Candidate: Sendable {
        let rawName: String?
        let model: FitModel
        let bezier: BezierControlPoints?
        let spring: SpringPhysics?
        let relativePath: String
        let lineNumber: Int
        let priority: Int
        let notes: String?

        var mathKey: String {
            if model == .spring, let s = spring {
                return "s:\(Int((s.stiffness / 2.0).rounded())):\(Int((s.damping * 2.0).rounded())):\(Int((s.mass * 20.0).rounded()))"
            } else if let b = bezier {
                return "b:\(Int((b.x1 * 200).rounded())):\(Int((b.y1 * 200).rounded())):\(Int((b.x2 * 200).rounded())):\(Int((b.y2 * 200).rounded()))"
            }
            return UUID().uuidString
        }
    }

    /// Scan a repository or folder and optionally import discovered curves and springs into `store`.
    public static func importDirectory(
        at url: URL,
        into store: PresetStore = PresetStore(),
        dryRun: Bool = false,
        maxResults: Int = 40
    ) throws -> CodebaseImportReport {
        let rootURL = url.resolvingSymlinksInPath().standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDir) else {
            throw NSError(domain: "CodebaseMotionImporter", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Path does not exist: \(rootURL.path)"
            ])
        }

        let files: [URL]
        if isDir.boolValue {
            files = collectSourceFiles(under: rootURL)
        } else {
            files = [rootURL]
        }

        let baseDir = isDir.boolValue ? rootURL : rootURL.deletingLastPathComponent()
        let resolvedBase = baseDir.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = resolvedBase.hasSuffix("/") ? resolvedBase : resolvedBase + "/"

        let allCandidates: [Candidate]
        if files.count > 1 {
            let slots = ParallelSlotStorage<[Candidate]>(repeating: [], count: files.count)
            DispatchQueue.concurrentPerform(iterations: files.count) { index in
                let fileURL = files[index]
                let relPath = relativePath(of: fileURL, rootPrefix: rootPrefix)
                guard let text = readSmallUTF8File(fileURL) else { return }
                let ext = fileURL.pathExtension.lowercased()
                let fileScore = filePriority(relativePath: relPath)
                slots[index] = extractCandidates(from: text, relativePath: relPath, fileExtension: ext, filePriority: fileScore)
            }
            var flattened: [Candidate] = []
            for index in 0..<files.count {
                flattened.append(contentsOf: slots[index])
            }
            allCandidates = flattened
        } else {
            var flattened: [Candidate] = []
            for fileURL in files {
                let relPath = relativePath(of: fileURL, rootPrefix: rootPrefix)
                guard let text = readSmallUTF8File(fileURL) else { continue }
                let ext = fileURL.pathExtension.lowercased()
                let fileScore = filePriority(relativePath: relPath)
                flattened.append(contentsOf: extractCandidates(from: text, relativePath: relPath, fileExtension: ext, filePriority: fileScore))
            }
            allCandidates = flattened
        }

        // Deduplicate by mathematical fingerprint, keeping the highest-priority named definition
        var bestByMath: [String: Candidate] = [:]
        for cand in allCandidates {
            if let existing = bestByMath[cand.mathKey] {
                if isBetter(cand, than: existing) {
                    bestByMath[cand.mathKey] = cand
                }
            } else {
                bestByMath[cand.mathKey] = cand
            }
        }

        let ranked = bestByMath.values
            .sorted(by: isBetter)
            .prefix(max(1, maxResults))

        let userPresets: [MotionPreset]
        if dryRun {
            userPresets = (try? store.readUserPresets()) ?? []
        } else {
            // Surface corrupt presets.json errors instead of swallowing them and reporting empty results.
            userPresets = try store.readUserPresets()
        }
        let existingPresets = PresetStore.builtInPresets + userPresets
        var usedNames = Set(existingPresets.map { PresetStore.key($0.name) })
        var discovered: [DiscoveredMotionToken] = []
        var toSave: [MotionPreset] = []
        var skippedDuplicates = 0

        for cand in ranked {
            let tokenName = resolveCleanName(for: cand, usedNames: &usedNames)
            let token = makeToken(from: cand, name: tokenName)
            discovered.append(token)

            if matchesAnyExisting(cand, in: existingPresets) {
                skippedDuplicates += 1
                continue
            }
            toSave.append(token.toPreset())
        }

        var imported: [MotionPreset] = []
        if !dryRun && !toSave.isEmpty {
            imported = try store.upsertAll(toSave)
        }

        return CodebaseImportReport(
            rootPath: rootURL.path,
            filesScanned: files.count,
            discovered: discovered,
            imported: imported,
            skippedDuplicates: skippedDuplicates,
            dryRun: dryRun
        )
    }

    // MARK: - File Discovery

    private static func collectSourceFiles(under root: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        var results: [URL] = []
        for case let item as URL in enumerator {
            let name = item.lastPathComponent
            if let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]) {
                if values.isDirectory == true {
                    if ignoredDirectories.contains(name) || (name.hasPrefix(".") && name != ".storybook") {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard values.isRegularFile == true else { continue }
                if let size = values.fileSize, size > maxFileBytes || size == 0 { continue }
            }

            let ext = item.pathExtension.lowercased()
            guard allowedExtensions.contains(ext) else { continue }
            if shouldSkipFileName(name, path: item.path) { continue }

            results.append(item)
        }
        results.sort { $0.path < $1.path }
        if results.count > maxFiles {
            results.removeSubrange(maxFiles...)
        }
        return results
    }

    private static func shouldSkipFileName(_ name: String, path: String) -> Bool {
        let lower = name.lowercased()
        let lowerPath = path.lowercased()
        if lower == "package-lock.json" || lower == "yarn.lock" || lower == "pnpm-lock.yaml"
            || lower == "tsconfig.json" || lower == "package.json" || lower == "composer.json"
            || lower == "presets.json" || lower == "recipes.json" {
            return true
        }
        if lower.hasSuffix(".min.js") || lower.hasSuffix(".min.css") || lower.hasSuffix(".d.ts")
            || lower.hasSuffix(".map") || lower.contains(".test.") || lower.contains(".spec.")
            || lower.hasSuffix("tests.swift") || lower.hasSuffix("test.swift")
            || lower.contains("snapshot") {
            return true
        }
        if lowerPath.contains("/__tests__/") || lowerPath.contains("/__mocks__/")
            || lowerPath.contains("/fixtures/") || lowerPath.contains("/tests/") {
            return true
        }
        return false
    }

    private static func relativePath(of file: URL, rootPrefix: String) -> String {
        let resolvedFile = file.resolvingSymlinksInPath().standardizedFileURL.path
        if resolvedFile.hasPrefix(rootPrefix) {
            return String(resolvedFile.dropFirst(rootPrefix.count))
        }
        return file.lastPathComponent
    }

    private static func readSmallUTF8File(_ url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true else {
            return nil
        }
        if let size = values.fileSize, size > maxFileBytes || size == 0 {
            return nil
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxFileBytes + 1),
              !data.isEmpty, data.count <= maxFileBytes else {
            return nil
        }
        guard var text = String(data: data, encoding: .utf8) else { return nil }
        if text.contains("\r") {
            text = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
        }
        return text
    }

    private static func filePriority(relativePath: String) -> Int {
        let lower = relativePath.lowercased()
        var score = 0
        if lower.contains("motion") || lower.contains("easing") || lower.contains("curve")
            || lower.contains("spring") || lower.contains("anim") {
            score += 40
        }
        if lower.contains("token") || lower.contains("theme") || lower.contains("design")
            || lower.contains("style") || lower.contains("variables") || lower.contains("constants") {
            score += 25
        }
        if lower.hasSuffix(".css") || lower.hasSuffix(".scss") || lower.hasSuffix("tokens.json") {
            score += 10
        }
        return score
    }

    // MARK: - Extraction

    private static func extractCandidates(
        from text: String,
        relativePath: String,
        fileExtension: String,
        filePriority: Int
    ) -> [Candidate] {
        var candidates: [Candidate] = []
        let isMotionFile = filePriority >= 40

        let fileMayHaveExplicitBezier = text.range(of: "bezier", options: .caseInsensitive) != nil
            || text.range(of: "timingcurve", options: .caseInsensitive) != nil
            || text.range(of: "controlpoints", options: .caseInsensitive) != nil
        let fileMayHaveArray = fileExtension != "swift" && text.contains("[")
        let fileMayHaveSwiftSpring = fileExtension == "swift" && text.contains("pring")

        // 1. Line-oriented extraction (fast, exact line numbers, handles CSS/SCSS/JS/TS/Swift/JSON)
        if fileMayHaveExplicitBezier || fileMayHaveArray || fileMayHaveSwiftSpring {
            let lines = text.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                let lineNum = idx + 1
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") {
                    continue
                }
                let prevLine = idx > 0 ? lines[idx - 1] : ""

                // 1a. Explicit cubic-bezier(...), Easing.bezier(...), timingCurve(...), controlPoints: ...
                if fileMayHaveExplicitBezier && (
                    line.range(of: "bezier", options: .caseInsensitive) != nil
                        || line.range(of: "timingcurve", options: .caseInsensitive) != nil
                        || line.range(of: "controlpoints", options: .caseInsensitive) != nil
                ) {
                    for match in extractExplicitBeziers(in: line) {
                        let rawName = extractIdentifierName(from: line, fallbackLine: prevLine)
                        let namedBonus = rawName != nil ? 30 : 0
                        candidates.append(Candidate(
                            rawName: rawName,
                            model: .bezier,
                            bezier: match,
                            spring: nil,
                            relativePath: relativePath,
                            lineNumber: lineNum,
                            priority: filePriority + 35 + namedBonus,
                            notes: nil
                        ))
                    }
                }

                // 1b. Named 4-number arrays in JS/TS/JSON: e.g. `easeOut: [0.22, 1, 0.36, 1]` (W3C `$value` handled below)
                if fileMayHaveArray,
                   line.contains("["),
                   !line.contains("\"$value\""),
                   let (rawName, pts) = extractNamedBezierArray(line: line, prevLine: prevLine, isMotionFile: isMotionFile) {
                    candidates.append(Candidate(
                        rawName: rawName,
                        model: .bezier,
                        bezier: pts,
                        spring: nil,
                        relativePath: relativePath,
                        lineNumber: lineNum,
                        priority: filePriority + 30 + (rawName != nil ? 25 : 0),
                        notes: nil
                    ))
                }

                // 1c. SwiftUI springs: `.spring(response: ..., dampingFraction: ...)`, `.spring(duration: ..., bounce: ...)`,
                //     `.interpolatingSpring(mass: ..., stiffness: ..., damping: ...)`
                if fileMayHaveSwiftSpring, line.contains("pring") {
                    if let spring = extractSwiftUISpring(in: line) {
                        let rawName = extractIdentifierName(from: line, fallbackLine: prevLine)
                        candidates.append(Candidate(
                            rawName: rawName,
                            model: .spring,
                            bezier: nil,
                            spring: spring,
                            relativePath: relativePath,
                            lineNumber: lineNum,
                            priority: filePriority + 32 + (rawName != nil ? 28 : 0),
                            notes: "Imported from SwiftUI spring"
                        ))
                    }
                }
            }
        }

        // 2. Multi-line JS/TS/JSON spring objects: `{ ... stiffness: 320, damping: 28 ... }`
        if fileExtension != "swift", text.contains("stiffness"), text.contains("damping") {
            candidates.append(contentsOf: extractObjectSprings(from: text, relativePath: relativePath, filePriority: filePriority))
        }

        // 3. W3C Design Tokens JSON (`"$type": "cubicBezier"` + `"$value": [...]`)
        if fileExtension == "json" {
            candidates.append(contentsOf: extractW3CDesignTokens(from: text, relativePath: relativePath, filePriority: filePriority))
        }

        return candidates
    }

    private static let explicitBezierRegexes: [NSRegularExpression] = {
        let num = #"([+-]?(?:\d+\.?\d*|\.\d+))"#
        let sep = #"\s*,\s*"#
        let patterns = [
            #"cubic-bezier\s*\(\s*"# + num + sep + num + sep + num + sep + num + #"\s*\)"#,
            #"(?:Easing\.)?bezier\s*\(\s*"# + num + sep + num + sep + num + sep + num + #"\s*\)"#,
            #"timingCurve\s*\(\s*"# + num + sep + num + sep + num + sep + num + #"(?:\s*,|\s*\))"#,
            #"controlPoints\s*:\s*"# + num + sep + num + sep + num + sep + num + #"\s*\)"#
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }()

    private static func extractExplicitBeziers(in line: String) -> [BezierControlPoints] {
        let ns = line as NSString
        let range = NSRange(location: 0, length: ns.length)
        var out: [BezierControlPoints] = []
        for regex in explicitBezierRegexes {
            for m in regex.matches(in: line, range: range) where m.numberOfRanges >= 5 {
                let vals = (1...4).compactMap { Double(ns.substring(with: m.range(at: $0))) }
                guard vals.count == 4 else { continue }
                let pts = BezierControlPoints(x1: vals[0], y1: vals[1], x2: vals[2], y2: vals[3])
                if pts.isValid && !isTrivialLinear(pts) {
                    out.append(pts)
                }
            }
        }
        return out
    }

    private static let arrayTupleRegex: NSRegularExpression? = {
        let num = #"([+-]?(?:\d+\.?\d*|\.\d+))"#
        let sep = #"\s*,\s*"#
        return try? NSRegularExpression(pattern: #"\[\s*"# + num + sep + num + sep + num + sep + num + #"\s*\]"#)
    }()

    private static func extractNamedBezierArray(line: String, prevLine: String, isMotionFile: Bool) -> (String?, BezierControlPoints)? {
        guard let regex = arrayTupleRegex else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 5 else { return nil }
        let vals = (1...4).compactMap { Double(ns.substring(with: m.range(at: $0))) }
        guard vals.count == 4 else { return nil }
        let pts = BezierControlPoints(x1: vals[0], y1: vals[1], x2: vals[2], y2: vals[3])
        guard pts.isValid, !isTrivialLinear(pts), pts.y1 >= -2.0, pts.y1 <= 3.0, pts.y2 >= -2.0, pts.y2 <= 3.0 else {
            return nil
        }

        // Guard against random 4-element arrays (colors, rects, padding, versions):
        // Require a motion-related identifier or motion file context, and exclude obvious non-motion identifier words.
        let rawName = extractIdentifierName(from: line, fallbackLine: prevLine)
        let nameWords = Set(
            formatTitleCaseName(rawName ?? "")
                .lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
        )
        if !nameWords.isDisjoint(with: nonMotionArrayKeywordSet) {
            return nil
        }
        let contextLower = ((rawName ?? "") + " " + line).lowercased()
        let hasMotionHint = motionKeywords.contains(where: { contextLower.contains($0) })
        guard hasMotionHint || isMotionFile else { return nil }
        // Require at least one fractional value so integer arrays like [0, 1, 1, 0] don't sneak in
        let hasFraction = vals.contains { abs($0 - $0.rounded()) > 1e-6 }
        guard hasFraction else { return nil }

        return (rawName, pts)
    }

    private static let swiftResponseSpringRegex = try? NSRegularExpression(
        pattern: #"spring\s*\([^)]*response\s*:\s*([+-]?(?:\d+\.?\d*|\.\d+))[^)]*dampingFraction\s*:\s*([+-]?(?:\d+\.?\d*|\.\d+))"#,
        options: []
    )
    private static let swiftBounceSpringRegex = try? NSRegularExpression(
        pattern: #"spring\s*\([^)]*duration\s*:\s*([+-]?(?:\d+\.?\d*|\.\d+))[^)]*bounce\s*:\s*([+-]?(?:\d+\.?\d*|\.\d+))"#,
        options: []
    )
    private static let swiftInterpSpringRegex = try? NSRegularExpression(
        pattern: #"interpolatingSpring\s*\(([^)]+)\)"#,
        options: []
    )

    private static func extractSwiftUISpring(in line: String) -> SpringPhysics? {
        let ns = line as NSString
        let range = NSRange(location: 0, length: ns.length)

        if let m = swiftResponseSpringRegex?.firstMatch(in: line, range: range),
           let response = Double(ns.substring(with: m.range(at: 1))),
           let dampingFraction = Double(ns.substring(with: m.range(at: 2))),
           response > 0.04, response <= 4.0, dampingFraction > 0.05, dampingFraction <= 3.0 {
            let s = SpringPhysics(response: response, dampingFraction: dampingFraction)
            return s.isValid ? s : nil
        }

        if let m = swiftBounceSpringRegex?.firstMatch(in: line, range: range),
           let duration = Double(ns.substring(with: m.range(at: 1))),
           let bounce = Double(ns.substring(with: m.range(at: 2))),
           duration > 0.04, duration <= 4.0, bounce > -0.95, bounce < 0.95 {
            let s = SpringPhysics(duration: duration, bounce: bounce)
            return s.isValid ? s : nil
        }

        if let m = swiftInterpSpringRegex?.firstMatch(in: line, range: range) {
            let args = ns.substring(with: m.range(at: 1))
            if let stiffness = labeledNumber("stiffness", in: args),
               let damping = labeledNumber("damping", in: args) {
                let mass = labeledNumber("mass", in: args) ?? 1.0
                let s = SpringPhysics(mass: mass, stiffness: stiffness, damping: damping)
                if isReasonableSpring(s) { return s }
            }
        }
        return nil
    }

    private static let objectSpringBlockRegex = try? NSRegularExpression(
        pattern: #"(?:(?:export\s+)?(?:const|let|var)\s+([A-Za-z_$][A-Za-z0-9_$]*)\s*(?::[^=]+)?=\s*|["']?([A-Za-z_$][A-Za-z0-9_$-]*)["']?\s*:\s*)\{([^{}]{6,260})\}"#,
        options: [.dotMatchesLineSeparators]
    )

    private static func extractObjectSprings(
        from text: String,
        relativePath: String,
        filePriority: Int
    ) -> [Candidate] {
        guard let regex = objectSpringBlockRegex else { return [] }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }

        let newlineOffsets = utf16NewlineOffsets(in: text)
        var out: [Candidate] = []
        for m in matches {
            let body = ns.substring(with: m.range(at: 3))
            guard let stiffness = labeledNumber("stiffness", in: body),
                  let damping = labeledNumber("damping", in: body) else { continue }
            let mass = labeledNumber("mass", in: body) ?? 1.0
            let velocity = labeledNumber("velocity", in: body) ?? labeledNumber("initialVelocity", in: body) ?? 0.0
            let spring = SpringPhysics(mass: mass, stiffness: stiffness, damping: damping, initialVelocity: velocity)
            guard isReasonableSpring(spring) else { continue }

            let nameRange = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            let rawName = nameRange.location != NSNotFound ? ns.substring(with: nameRange) : nil
            let lineNum = lineNumber(atUTF16Offset: m.range.location, newlineOffsets: newlineOffsets)

            out.append(Candidate(
                rawName: rawName,
                model: .spring,
                bezier: nil,
                spring: spring,
                relativePath: relativePath,
                lineNumber: lineNum,
                priority: filePriority + 34 + (rawName != nil ? 26 : 0),
                notes: nil
            ))
        }
        return out
    }

    private static func extractW3CDesignTokens(
        from text: String,
        relativePath: String,
        filePriority: Int
    ) -> [Candidate] {
        guard text.contains("cubicBezier") || text.contains("cubic-bezier"),
              let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        var out: [Candidate] = []
        var tokenOrdinal = 0

        func walk(_ node: [String: Any], path: [String]) {
            if let type = (node["$type"] ?? node["type"]) as? String,
               type.lowercased() == "cubicbezier" || type.lowercased() == "easing",
               let val = node["$value"] ?? node["value"] {
                let pts: BezierControlPoints?
                if let arr = val as? [NSNumber], arr.count == 4,
                   arr.allSatisfy({ CFGetTypeID($0) != CFBooleanGetTypeID() }) {
                    let p = BezierControlPoints(x1: arr[0].doubleValue, y1: arr[1].doubleValue, x2: arr[2].doubleValue, y2: arr[3].doubleValue)
                    pts = p.isValid ? p : nil
                } else if let str = val as? String {
                    pts = BezierControlPoints.parse(str)
                } else {
                    pts = nil
                }
                if let pts, !isTrivialLinear(pts) {
                    tokenOrdinal += 1
                    let name = path.suffix(2).joined(separator: " ")
                    out.append(Candidate(
                        rawName: name.isEmpty ? nil : name,
                        model: .bezier,
                        bezier: pts,
                        spring: nil,
                        relativePath: relativePath,
                        lineNumber: tokenOrdinal,
                        priority: filePriority + 70,
                        notes: "Imported from design tokens"
                    ))
                }
                return
            }

            for key in node.keys.sorted() {
                if let child = node[key] as? [String: Any] {
                    walk(child, path: path + [key])
                }
            }
        }

        walk(root, path: [])
        return out
    }

    // MARK: - Identifier & Number Parsing Helpers

    private static let identifierRegexes: [NSRegularExpression] = {
        let patterns = [
            // CSS custom property: --ease-out-expo:
            #"--([A-Za-z0-9_-]+)\s*:"#,
            // SCSS variable: $ease-snappy:
            #"\$([A-Za-z0-9_-]+)\s*:"#,
            // Swift static let / let / var name =
            #"\b(?:let|var)\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?::[^=]+)?="#,
            // JS/TS const/let/var name =
            #"\b(?:const|let|var)\s+([A-Za-z_$][A-Za-z0-9_$]*)\s*(?::[^=]+)?="#,
            // Object/JSON key: "snappy": or snappy:
            #"["']?([A-Za-z_$][A-Za-z0-9_$-]*)["']?\s*:"#
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0) }
    }()

    private static let genericKeys: Set<String> = [
        "transition", "animation", "timing", "timingfunction", "animationtimingfunction",
        "transitiontimingfunction", "ease", "easing", "value", "$value", "type", "$type",
        "description", "$description", "extensions", "$extensions", "default", "return",
        "spring", "config", "options", "style", "curve", "motion", "bezier"
    ]

    private static func extractIdentifierName(from line: String, fallbackLine: String) -> String? {
        for source in [line, fallbackLine] {
            let ns = source as NSString
            let range = NSRange(location: 0, length: ns.length)
            for regex in identifierRegexes {
                if let m = regex.firstMatch(in: source, range: range), m.numberOfRanges >= 2 {
                    let raw = ns.substring(with: m.range(at: 1))
                    if !genericKeys.contains(raw.lowercased()) && raw.count >= 2 {
                        return raw
                    }
                }
            }
        }
        return nil
    }

    private static let labeledNumberRegexes: [String: NSRegularExpression] = {
        let labels = ["stiffness", "damping", "mass", "velocity", "initialVelocity"]
        var map: [String: NSRegularExpression] = [:]
        for label in labels {
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: label) + #"\s*:\s*([+-]?(?:\d+\.?\d*|\.\d+))"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                map[label] = regex
            }
        }
        return map
    }()

    private static func labeledNumber(_ label: String, in text: String) -> Double? {
        let regex: NSRegularExpression
        if let cached = labeledNumberRegexes[label] {
            regex = cached
        } else {
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: label) + #"\s*:\s*([+-]?(?:\d+\.?\d*|\.\d+))"#
            guard let compiled = try? NSRegularExpression(pattern: pattern) else { return nil }
            regex = compiled
        }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return nil }
        return Double(ns.substring(with: m.range(at: 1)))
    }

    private static func utf16NewlineOffsets(in text: String) -> [Int] {
        var offsets: [Int] = []
        var idx = 0
        for codeUnit in text.utf16 {
            if codeUnit == 0x0A {
                offsets.append(idx)
            }
            idx += 1
        }
        return offsets
    }

    private static func lineNumber(atUTF16Offset offset: Int, newlineOffsets: [Int]) -> Int {
        var lo = 0
        var hi = newlineOffsets.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if newlineOffsets[mid] < offset {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo + 1
    }

    private static func isTrivialLinear(_ b: BezierControlPoints) -> Bool {
        abs(b.x1) < 1e-4 && abs(b.y1) < 1e-4 && abs(b.x2 - 1) < 1e-4 && abs(b.y2 - 1) < 1e-4
    }

    private static func isReasonableSpring(_ s: SpringPhysics) -> Bool {
        s.isValid && (15.0...3000.0).contains(s.stiffness) && (1.0...300.0).contains(s.damping) && (0.1...20.0).contains(s.mass)
    }

    private static func rank(_ c: Candidate) -> Int {
        var score = c.priority
        if let n = c.rawName, !genericKeys.contains(n.lowercased()) {
            score += 20
        }
        return score
    }

    private static func isBetter(_ a: Candidate, than b: Candidate) -> Bool {
        let ra = rank(a)
        let rb = rank(b)
        if ra != rb { return ra > rb }
        if a.relativePath != b.relativePath { return a.relativePath < b.relativePath }
        if a.lineNumber != b.lineNumber { return a.lineNumber < b.lineNumber }
        let na = a.rawName ?? ""
        let nb = b.rawName ?? ""
        if na != nb { return na < nb }
        return a.mathKey < b.mathKey
    }

    // MARK: - Formatting & Deduplication

    private static func resolveCleanName(for cand: Candidate, usedNames: inout Set<String>) -> String {
        let base: String
        if let raw = cand.rawName {
            let formatted = formatTitleCaseName(raw)
            base = formatted.isEmpty ? fallbackName(for: cand) : formatted
        } else {
            base = fallbackName(for: cand)
        }

        var candidateName = base
        if usedNames.contains(PresetStore.key(candidateName)) {
            let fileStem = URL(fileURLWithPath: cand.relativePath).deletingPathExtension().lastPathComponent
            let cleanStem = formatTitleCaseName(fileStem)
            if !cleanStem.isEmpty && !candidateName.lowercased().contains(cleanStem.lowercased()) {
                let qualified = "\(candidateName) (\(cleanStem))"
                if !usedNames.contains(PresetStore.key(qualified)) {
                    candidateName = qualified
                }
            }
        }
        var n = 2
        while usedNames.contains(PresetStore.key(candidateName)) {
            candidateName = "\(base) \(n)"
            n += 1
        }
        usedNames.insert(PresetStore.key(candidateName))
        return candidateName
    }

    private static func fallbackName(for cand: Candidate) -> String {
        let stem = URL(fileURLWithPath: cand.relativePath).deletingPathExtension().lastPathComponent
        let cleanStem = formatTitleCaseName(stem)
        let suffix = cand.model == .spring ? "Spring" : (cand.bezier?.family ?? "Curve")
        return cleanStem.isEmpty ? suffix : "\(cleanStem) \(suffix)"
    }

    /// Converts `--ease-out-expo`, `morphSpring`, `DEASE_2`, or `card_enter_curve` into clean Title Case.
    public static func formatTitleCaseName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_$")))
        if s.isEmpty { return "" }

        // Split camelCase and acronym boundaries before splitting on separators
        var expanded = ""
        let chars = Array(s)
        for i in chars.indices {
            let c = chars[i]
            if i > 0 {
                let prev = chars[i - 1]
                let next = (i + 1 < chars.count) ? chars[i + 1] : nil
                if (prev.isLowercase && c.isUppercase)
                    || (prev.isLetter && c.isNumber)
                    || (prev.isNumber && c.isLetter)
                    || (prev.isUppercase && c.isUppercase && next?.isLowercase == true) {
                    expanded.append(" ")
                }
            }
            expanded.append(c)
        }
        s = expanded

        let tokens = s
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !$0.isEmpty }

        guard !tokens.isEmpty else { return "" }
        let minorWords: Set<String> = ["in", "out", "to", "of", "for", "on", "at"]
        return tokens.enumerated().map { index, word -> String in
            let lower = word.lowercased()
            if lower == "ui" || lower == "ios" || lower == "css" || lower == "hud" {
                return lower.uppercased()
            }
            if index > 0 && index < tokens.count - 1 && minorWords.contains(lower) {
                return lower.prefix(1).uppercased() + lower.dropFirst()
            }
            return lower.prefix(1).uppercased() + lower.dropFirst()
        }.joined(separator: " ")
    }

    private static func matchesAnyExisting(_ cand: Candidate, in existing: [MotionPreset]) -> Bool {
        for preset in existing {
            if cand.model == .spring, preset.model == .spring,
               let cs = cand.spring, let ps = preset.spring {
                if abs(cs.stiffness - ps.stiffness) < 1.5
                    && abs(cs.damping - ps.damping) < 0.5
                    && abs(cs.mass - ps.mass) < 0.05 {
                    return true
                }
            } else if cand.model == .bezier, preset.model == .bezier,
                      let cb = cand.bezier, let pb = preset.bezier {
                if abs(cb.x1 - pb.x1) < 0.005
                    && abs(cb.y1 - pb.y1) < 0.005
                    && abs(cb.x2 - pb.x2) < 0.005
                    && abs(cb.y2 - pb.y2) < 0.005 {
                    return true
                }
            }
        }
        return false
    }

    private static func makeToken(from cand: Candidate, name: String) -> DiscoveredMotionToken {
        let source = "\(cand.relativePath):\(cand.lineNumber)"
        if cand.model == .spring, let s = cand.spring {
            let settle = round(s.settleDurationMs())
            let fit = SpringFit(
                mass: s.mass,
                stiffness: s.stiffness,
                damping: s.damping,
                initialVelocity: s.initialVelocity,
                dampingRatio: s.dampingRatio,
                response: s.response,
                bounce: s.bounce,
                rmse: 0,
                rSquared: 1.0
            )
            return DiscoveredMotionToken(
                name: name,
                model: .spring,
                bezier: nil,
                spring: fit,
                durationMs: settle,
                source: source,
                notes: cand.notes
            )
        } else {
            let pts = cand.bezier ?? BezierControlPoints(x1: 0.22, y1: 1, x2: 0.36, y2: 1)
            return DiscoveredMotionToken(
                name: name,
                model: .bezier,
                bezier: pts.fit,
                spring: nil,
                durationMs: nil,
                source: source,
                notes: cand.notes
            )
        }
    }
}

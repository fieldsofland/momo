import Foundation

/// Stdio JSON-RPC 2.0 Model Context Protocol (MCP) server for Momo.
/// All protocol frames are line-delimited JSON on stdout; diagnostics go to stderr.
public final class MCPServer: @unchecked Sendable {
    public typealias RecordMotionHandler = @Sendable (_ context: StageContext, _ timeScale: Double) throws -> MotionAnalysis

    private let recordHandler: RecordMotionHandler
    private let takeStore: TakeStore
    private let presetStore: PresetStore
    private let recipeStore: RecipeStore

    public init(
        takeStore: TakeStore = TakeStore(),
        presetStore: PresetStore = PresetStore(),
        recipeStore: RecipeStore = RecipeStore(),
        recordHandler: @escaping RecordMotionHandler
    ) {
        self.takeStore = takeStore
        self.presetStore = presetStore
        self.recipeStore = recipeStore
        self.recordHandler = recordHandler
    }

    /// Run blocking stdio loop until EOF.
    public func runStdio() {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if let response = handleMessageLine(trimmed) {
                if let out = (response + "\n").data(using: .utf8) {
                    FileHandle.standardOutput.write(out)
                }
            }
        }
    }

    private static let supportedProtocolVersions = ["2024-11-05", "2025-03-26", "2025-06-18"]
    private static let serverVersion = "0.2.0"

    /// Handle a single JSON-RPC request line (also directly unit-testable).
    public func handleMessageLine(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": NSNull(),
                "error": ["code": -32700, "message": "Parse error"]
            ])
        }
        guard let json = parsed as? [String: Any] else {
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": NSNull(),
                "error": ["code": -32600, "message": "Invalid Request"]
            ])
        }

        // Ignore incoming JSON-RPC responses (no method, carries result or error).
        if json["method"] == nil && (json["result"] != nil || json["error"] != nil) {
            return nil
        }

        let id = json["id"]
        // Notifications have no id and expect no response
        if id == nil {
            return nil
        }

        guard let method = json["method"] as? String, !method.isEmpty else {
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": id!,
                "error": ["code": -32600, "message": "Invalid Request"]
            ])
        }

        let params = json["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let requestedVersion = params["protocolVersion"] as? String
            let negotiatedVersion: String
            if let requestedVersion, Self.supportedProtocolVersions.contains(requestedVersion) {
                negotiatedVersion = requestedVersion
            } else {
                negotiatedVersion = Self.supportedProtocolVersions.last ?? "2025-06-18"
            }
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": id!,
                "result": [
                    "protocolVersion": negotiatedVersion,
                    "capabilities": [
                        "tools": [:]
                    ],
                    "serverInfo": [
                        "name": "momo",
                        "version": Self.serverVersion
                    ]
                ]
            ])

        case "ping":
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": id!,
                "result": [:]
            ])

        case "tools/list":
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": id!,
                "result": [
                    "tools": toolDefinitions()
                ]
            ])

        case "tools/call":
            return handleToolCall(id: id!, params: params)

        default:
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": id!,
                "error": [
                    "code": -32601,
                    "message": "Method not found: \(method)"
                ]
            ])
        }
    }

    private func handleToolCall(id: Any, params: [String: Any]) -> String {
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]

        switch name {
        case "record_motion":
            let ctxStr = (args["context"] as? String ?? "card").lowercased()
            let ctx = StageContext(rawValue: ctxStr) ?? .card
            let timeScale: Double
            if let rawScale = args["timeScale"], !(rawScale is NSNull) {
                guard let parsed = Self.jsonDouble(rawScale) else {
                    return toolResult(id: id, text: "timeScale must be a positive number no greater than \(Int(MotionAnalyzer.maximumTimeScale))", isError: true)
                }
                timeScale = parsed
            } else {
                timeScale = 1.0
            }
            guard timeScale > 0, timeScale <= MotionAnalyzer.maximumTimeScale else {
                return toolResult(id: id, text: "timeScale must be a positive number no greater than \(Int(MotionAnalyzer.maximumTimeScale))", isError: true)
            }
            do {
                let analysis = try recordHandler(ctx, timeScale)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let payload = try encoder.encode(analysis)
                let jsonStr = String(data: payload, encoding: .utf8) ?? "{}"
                return toolResult(id: id, text: jsonStr, isError: false)
            } catch {
                return toolResult(id: id, text: "Capture cancelled or failed: \(error.localizedDescription)", isError: true)
            }

        case "list_takes":
            let limit: Int
            if let rawLimit = args["limit"], !(rawLimit is NSNull) {
                guard let parsed = Self.jsonInt(rawLimit) else {
                    return toolResult(id: id, text: "limit must be an integer", isError: true)
                }
                limit = max(0, min(500, parsed))
            } else {
                limit = 15
            }
            let takes = takeStore.list(limit: limit)
            let compact: [[String: Any]] = takes.map { t in
                [
                    "id": t.id,
                    "createdAt": t.createdAt,
                    "detectedKind": t.detectedKind.rawValue,
                    "selectedModel": t.selectedModel.rawValue,
                    "context": t.context.rawValue,
                    "durationMs": decimal(t.timing.scaledDurationMs, places: 1),
                    "summary": t.metrics.summary
                ]
            }
            if let data = try? JSONSerialization.data(withJSONObject: compact, options: [.prettyPrinted, .sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                return toolResult(id: id, text: str, isError: false)
            }
            return toolResult(id: id, text: "[]", isError: false)

        case "get_take":
            guard let takeId = args["id"] as? String, !takeId.isEmpty else {
                return toolResult(id: id, text: "Missing required argument: id", isError: true)
            }
            do {
                // Preset chips carry a preset id, so resolve those here too
                let analysis = try presetStore.preset(id: takeId)?.toAnalysis() ?? takeStore.load(id: takeId)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(analysis)
                let str = String(data: data, encoding: .utf8) ?? "{}"
                return toolResult(id: id, text: str, isError: false)
            } catch {
                return toolResult(id: id, text: "Take not found: \(takeId)", isError: true)
            }

        case "analyze_motion":
            guard let framesObj = args["frames"] as? [Any],
                  JSONSerialization.isValidJSONObject(framesObj),
                  let framesData = try? JSONSerialization.data(withJSONObject: framesObj),
                  let frames = try? JSONDecoder().decode([TrackpadFrame].self, from: framesData) else {
                return toolResult(id: id, text: "Invalid or missing frames array", isError: true)
            }
            let ctx = (args["context"] as? String).flatMap { StageContext(rawValue: $0.lowercased()) }
            let timeScale: Double
            if let rawScale = args["timeScale"], !(rawScale is NSNull) {
                guard let parsed = Self.jsonDouble(rawScale) else {
                    return toolResult(id: id, text: "timeScale must be a positive number no greater than \(Int(MotionAnalyzer.maximumTimeScale))", isError: true)
                }
                timeScale = parsed
            } else {
                timeScale = 1.0
            }
            guard timeScale > 0, timeScale <= MotionAnalyzer.maximumTimeScale else {
                return toolResult(id: id, text: "timeScale must be a positive number no greater than \(Int(MotionAnalyzer.maximumTimeScale))", isError: true)
            }
            let aspectArg: Double?
            if let rawAspect = args["padAspectRatio"], !(rawAspect is NSNull) {
                guard let parsed = Self.jsonDouble(rawAspect), parsed > 0 else {
                    return toolResult(id: id, text: "padAspectRatio must be a positive number", isError: true)
                }
                aspectArg = parsed
            } else {
                aspectArg = nil
            }
            let analyzedFrames: [TrackpadFrame]
            if let aspectArg, aspectArg > 0 {
                analyzedFrames = frames.map {
                    TrackpadFrame(tMs: $0.tMs, touches: $0.touches, padAspectRatio: $0.padAspectRatio ?? aspectArg)
                }
            } else {
                analyzedFrames = frames
            }
            guard let analysis = MotionAnalyzer.analyze(frames: analyzedFrames, preferredContext: ctx, timeScale: timeScale) else {
                return toolResult(id: id, text: "Not enough touch samples to analyze motion", isError: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(analysis) else {
                return toolResult(id: id, text: "Could not encode the motion analysis", isError: true)
            }
            return toolResult(id: id, text: String(decoding: data, as: UTF8.self), isError: false)

        case "list_presets":
            do {
                // Surface an unreadable file instead of reporting an empty library
                let presets = PresetStore.builtInPresets + (try presetStore.readUserPresets())
                return toolResult(id: id, text: prettyJSON(presets.map { presetPayload($0) }), isError: false)
            } catch {
                return toolResult(id: id, text: error.localizedDescription, isError: true)
            }

        case "add_preset":
            do {
                let saved = try presetStore.upsert(PresetArguments(args).makePreset())
                let snippets = saved.preset.toAnalysis().snippets
                let payload: [String: Any] = [
                    "action": saved.created ? "created" : "updated",
                    "preset": presetPayload(saved.preset),
                    "promptReference": saved.preset.promptReference,
                    "snippets": [
                        "css": snippets.css,
                        "framerMotion": snippets.framerMotion,
                        "swiftUI": snippets.swiftUI,
                        "reanimated": snippets.reanimated,
                        "remotion": snippets.remotion,
                        "afterEffects": snippets.afterEffects
                    ]
                ]
                return toolResult(id: id, text: prettyJSON(payload), isError: false)
            } catch {
                return toolResult(id: id, text: "Could not save preset: \(error.localizedDescription)", isError: true)
            }

        case "delete_preset":
            let key = [args["id"], args["name"]]
                .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            guard let key else {
                return toolResult(id: id, text: "Missing required argument: id or name", isError: true)
            }
            do {
                let removed = try presetStore.delete(idOrName: key)
                return toolResult(id: id, text: prettyJSON(["deleted": presetPayload(removed)]), isError: false)
            } catch {
                return toolResult(id: id, text: "Could not delete preset: \(error.localizedDescription)", isError: true)
            }

        case "list_recipes":
            do {
                let recipes = try recipeStore.readRecipes()
                return toolResult(id: id, text: prettyJSON(recipes.map { recipePayload($0) }), isError: false)
            } catch {
                return toolResult(id: id, text: error.localizedDescription, isError: true)
            }

        case "add_recipe":
            do {
                let recipe = try parseRecipeArguments(args)
                let saved = try recipeStore.upsert(recipe)
                let payload: [String: Any] = [
                    "action": saved.created ? "created" : "updated",
                    "recipe": recipePayload(saved.recipe),
                    "promptReference": saved.recipe.promptReference,
                    "snippets": [
                        "css": saved.recipe.cssSnippet(),
                        "framerMotion": saved.recipe.framerMotionSnippet(),
                        "swiftUI": saved.recipe.swiftUISnippet(),
                        "reanimated": saved.recipe.reanimatedSnippet()
                    ]
                ]
                return toolResult(id: id, text: prettyJSON(payload), isError: false)
            } catch {
                return toolResult(id: id, text: "Could not save recipe: \(error.localizedDescription)", isError: true)
            }

        case "delete_recipe":
            let key = [args["id"], args["name"]]
                .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            guard let key else {
                return toolResult(id: id, text: "Missing required argument: id or name", isError: true)
            }
            do {
                let removed = try recipeStore.delete(idOrName: key)
                return toolResult(id: id, text: prettyJSON(["deleted": recipePayload(removed)]), isError: false)
            } catch {
                return toolResult(id: id, text: "Could not delete recipe: \(error.localizedDescription)", isError: true)
            }

        case "import_from_codebase":
            guard let rawPath = (args["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawPath.isEmpty else {
                return toolResult(id: id, text: "Missing required argument: path", isError: true)
            }
            let expanded = (rawPath as NSString).expandingTildeInPath
            let dryRun = (args["dryRun"] as? Bool) ?? false
            let maxResults: Int
            if let rawMax = args["maxResults"], !(rawMax is NSNull) {
                guard let parsed = Self.jsonInt(rawMax) else {
                    return toolResult(id: id, text: "maxResults must be an integer", isError: true)
                }
                maxResults = max(1, min(100, parsed))
            } else {
                maxResults = 40
            }
            do {
                let report = try CodebaseMotionImporter.importDirectory(
                    at: URL(fileURLWithPath: expanded),
                    into: presetStore,
                    dryRun: dryRun,
                    maxResults: maxResults
                )
                let discoveredPayload: [[String: Any]] = report.discovered.map { token in
                    var d: [String: Any] = [
                        "name": token.name,
                        "kind": token.model == .spring ? "spring" : "easing",
                        "source": token.source
                    ]
                    if let b = token.bezier {
                        d["css"] = b.css
                    }
                    if let s = token.spring {
                        d["stiffness"] = decimal(s.stiffness, places: 1)
                        d["damping"] = decimal(s.damping, places: 1)
                        d["mass"] = decimal(s.mass, places: 2)
                    }
                    return d
                }
                let payload: [String: Any] = [
                    "rootPath": report.rootPath,
                    "filesScanned": report.filesScanned,
                    "dryRun": report.dryRun,
                    "summary": report.summaryText,
                    "importedCount": report.imported.count,
                    "skippedDuplicates": report.skippedDuplicates,
                    "imported": report.imported.map { presetPayload($0) },
                    "discovered": discoveredPayload
                ]
                return toolResult(id: id, text: prettyJSON(payload), isError: false)
            } catch {
                return toolResult(id: id, text: "Codebase import failed: \(error.localizedDescription)", isError: true)
            }

        default:
            return toolResult(id: id, text: "Unknown tool: \(name)", isError: true)
        }
    }

    private func presetPayload(_ preset: MotionPreset) -> [String: Any] {
        var payload: [String: Any] = [
            "id": preset.id,
            "name": preset.name,
            "family": preset.family,
            "kind": preset.model == .spring ? "spring" : "easing",
            "isBuiltIn": preset.isBuiltIn,
            "promptReference": preset.promptReference
        ]
        if preset.durationMs != nil {
            payload["durationMs"] = decimal(preset.previewDurationMs, places: 1)
        }
        if preset.model == .spring, preset.spring != nil {
            let spring = preset.sanitizedSpring
            let physics = SpringPhysics(spring)
            payload["spring"] = [
                "stiffness": decimal(spring.stiffness),
                "damping": decimal(spring.damping),
                "mass": decimal(spring.mass),
                "initialVelocity": decimal(spring.initialVelocity),
                "response": decimal(physics.response),
                "dampingFraction": decimal(physics.dampingRatio),
                "bounce": decimal(physics.bounce),
                "settleDurationMs": decimal(physics.settleDurationMs(), places: 0)
            ]
        } else if preset.bezier != nil {
            let bezier = preset.sanitizedBezier
            payload["easing"] = [
                "cubicBezier": [bezier.x1, bezier.y1, bezier.x2, bezier.y2].map { decimal($0) },
                "css": bezier.css
            ]
        }
        if let source = preset.source { payload["source"] = source }
        if let notes = preset.notes { payload["notes"] = notes }
        return payload
    }

    private func recipePayload(_ recipe: MotionRecipe) -> [String: Any] {
        var payload: [String: Any] = [
            "schema": "momo.motion/v1",
            "id": recipe.id,
            "name": recipe.name,
            "subject": recipe.subject.rawValue,
            "role": recipe.role.rawValue,
            "direction": recipe.direction.rawValue,
            "curveName": recipe.curveName,
            "durationMs": decimal(recipe.durationMs, places: 0),
            "offsetPx": decimal(recipe.offsetPx, places: 1),
            "fromOpacity": decimal(recipe.fromOpacity, places: 2),
            "toOpacity": decimal(recipe.toOpacity, places: 2),
            "fromScale": decimal(recipe.fromScale, places: 2),
            "toScale": decimal(recipe.toScale, places: 2),
            "clippedMask": recipe.clippedMask,
            "promptReference": recipe.promptReference,
            "principles": [
                "preserveLayout": true,
                "transformOnly": recipe.subject != .accordion && recipe.subject != .morph,
                "repeat": recipe.role == .ambient ? "continuous" : (recipe.role == .emphasis ? "perInteraction" : "oncePerPresentation"),
                "reducedMotion": "instantFinalState"
            ]
        ]
        if let stagger = recipe.stagger, stagger.stepMs > 0 {
            payload["staggerMs"] = decimal(stagger.stepMs, places: 0)
            payload["stagger"] = [
                "stepMs": decimal(stagger.stepMs, places: 0),
                "maxTotalDelayMs": decimal(stagger.maxTotalDelayMs, places: 0),
                "order": stagger.order.rawValue,
                "capStrategy": stagger.capStrategy.rawValue,
                "overflow": stagger.overflow,
                "formula": stagger.formulaDescription
            ]
        }
        if let blur = recipe.blurPx { payload["blurPx"] = decimal(blur, places: 1) }
        if let b = recipe.bezier {
            payload["bezier"] = [b.x1, b.y1, b.x2, b.y2].map { decimal($0) }
            payload["css"] = b.css
        }
        if let notes = recipe.notes { payload["notes"] = notes }
        if let source = recipe.source { payload["source"] = source }
        return payload
    }

    private func parseRecipeArguments(_ args: [String: Any]) throws -> MotionRecipe {
        let name = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw RecipeStoreError.emptyName }
        let id = (args["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let legacyKind = (args["kind"] as? String).flatMap { raw in
            MotionRecipeKind(rawValue: raw) ?? MotionRecipeKind.allCases.first { $0.rawValue.lowercased() == raw.lowercased() }
        }
        let subject = (args["subject"] as? String).flatMap { raw in
            MotionSubject(rawValue: raw.lowercased())
        } ?? legacyKind?.defaultSubject ?? .card
        let role = (args["role"] as? String).flatMap { raw in
            MotionRole(rawValue: raw.lowercased())
        } ?? legacyKind?.defaultRole ?? {
            switch subject {
            case .button: return .emphasis
            case .tabs, .toggle, .icon, .morph, .accordion, .number, .progress, .carousel: return .transition
            case .shimmer: return .ambient
            default: return .entrance
            }
        }()

        let defaultDir: String = (subject == .modal || subject == .button || subject == .morph || subject == .icon || subject == .toggle || subject == .progress || subject == .shimmer) ? "none"
            : (role == .exit || subject == .toast || subject == .popover || subject == .accordion ? "down"
               : (subject == .tabs || subject == .drawer ? "right"
                  : (subject == .carousel ? "left" : "up")))
        let dirStr = (args["direction"] as? String ?? defaultDir).lowercased()
        let direction = MotionRecipeDirection(rawValue: dirStr) ?? .up

        func num(_ key: String) throws -> Double? {
            guard let raw = args[key], !(raw is NSNull) else { return nil }
            guard let value = Self.jsonDouble(raw) else {
                throw PresetArguments.Invalid("\(key) must be a number")
            }
            return value
        }

        // Resolve curve either by referencing an existing preset name or explicit cubic-bezier
        let requestedCurveName = (args["curveName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedCurveName = requestedCurveName?.isEmpty == false ? requestedCurveName! : "Dease 2"
        var bezier: BezierFit? = nil
        var spring: SpringFit? = nil

        if let rawBezier = args["bezier"], !(rawBezier is NSNull) {
            guard let arr = rawBezier as? [Any], arr.count == 4 else {
                throw PresetArguments.Invalid("bezier must be an array of 4 numbers [x1, y1, x2, y2]")
            }
            let nums = arr.compactMap { Self.jsonDouble($0) }
            guard nums.count == 4 else {
                throw PresetArguments.Invalid("bezier must contain 4 finite numbers [x1, y1, x2, y2]")
            }
            let points = BezierControlPoints(x1: nums[0], y1: nums[1], x2: nums[2], y2: nums[3])
            guard points.isValid else {
                throw PresetArguments.Invalid("Not a valid cubic-bezier. Expected four numbers with x1 and x2 between 0 and 1, and y1 and y2 between -5 and 5")
            }
            bezier = points.fit
        } else if let rawCSS = args["cubicBezier"], !(rawCSS is NSNull) {
            guard let cssStr = rawCSS as? String,
                  let parsed = BezierControlPoints.parse(cssStr),
                  parsed.isValid else {
                throw PresetArguments.Invalid("Not a valid cubic-bezier string")
            }
            bezier = parsed.fit
        } else if let requestedCurveName, !requestedCurveName.isEmpty,
                  let match = presetStore.allPresets().first(where: { PresetStore.key($0.name) == PresetStore.key(requestedCurveName) }) {
            resolvedCurveName = match.name
            bezier = match.bezier
            spring = match.spring
        }

        if bezier == nil && spring == nil {
            bezier = BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0)
        }

        let defaultDuration: Double = role == .exit ? 180 : (subject == .button ? 160 : (subject == .list ? 360 : 320))
        let defaultStep: Double? = subject == .list ? 100 : (subject == .grid || subject == .text ? 55 : nil)
        let stepMs = try num("staggerMs") ?? defaultStep
        let staggerSpec: StaggerSpec?
        if let stepMs, stepMs > 0 {
            let order = (args["staggerOrder"] as? String).flatMap { StaggerOrder(rawValue: $0) } ?? .reading
            let capStrategy = (args["capStrategy"] as? String).flatMap { StaggerCapStrategy(rawValue: $0) } ?? .compress
            let maxCap = try num("maxTotalDelayMs") ?? max(stepMs, subject == .list ? 600 : 420)
            staggerSpec = StaggerSpec(stepMs: stepMs, maxTotalDelayMs: maxCap, order: order, capStrategy: capStrategy)
        } else {
            staggerSpec = nil
        }

        let defaultOffset: Double = (subject == .modal || subject == .button || subject == .tabs) ? 0
            : (subject == .sheet ? 36 : (subject == .list ? 24 : 18))

        return MotionRecipe(
            id: id,
            name: name,
            subject: subject,
            role: role,
            kind: legacyKind,
            direction: direction,
            curveName: resolvedCurveName,
            bezier: bezier,
            spring: spring,
            durationMs: try num("durationMs") ?? defaultDuration,
            stagger: staggerSpec,
            offsetPx: try num("offsetPx") ?? defaultOffset,
            fromOpacity: try num("fromOpacity") ?? ((role == .exit || role == .emphasis || role == .transition) ? 1 : 0),
            toOpacity: try num("toOpacity") ?? (role == .exit ? 0 : (role == .emphasis ? 0.86 : 1)),
            fromScale: try num("fromScale") ?? (subject == .modal ? 0.94 : (subject == .grid || subject == .toast ? 0.96 : 1)),
            toScale: try num("toScale") ?? (role == .exit ? 0.98 : (subject == .button ? 0.96 : 1)),
            blurPx: try num("blurPx"),
            clippedMask: (args["clippedMask"] as? Bool) ?? (subject == .text || subject == .sheet),
            notes: args["notes"] as? String,
            source: args["source"] as? String
        )
    }

    private static func isJSONBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func jsonDouble(_ value: Any?) -> Double? {
        guard let value, !isJSONBoolean(value) else { return nil }
        if let d = value as? Double { return d.isFinite ? d : nil }
        if let i = value as? Int { return Double(i) }
        return nil
    }

    private static func jsonInt(_ value: Any?) -> Int? {
        guard let value, !isJSONBoolean(value) else { return nil }
        if let i = value as? Int { return i }
        if let d = value as? Double {
            return Int(exactly: d)
        }
        return nil
    }

    /// Rounded decimal that serializes as `0.36` rather than `0.35999999999999999`.
    /// Non-finite values return `NSNull()` so `JSONSerialization` never throws an exception.
    private func decimal(_ value: Double, places: Int = 4) -> Any {
        guard value.isFinite else { return NSNull() }
        let normalized = value == 0 ? 0.0 : value
        let dec = NSDecimalNumber(string: String(format: "%.\(places)f", normalized), locale: Locale(identifier: "en_US_POSIX"))
        return dec == NSDecimalNumber.notANumber ? NSNull() : dec
    }

    private func prettyJSON(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func toolResult(id: Any, text: String, isError: Bool) -> String {
        encodeJSON([
            "jsonrpc": "2.0",
            "id": id,
            "result": [
                "content": [
                    [
                        "type": "text",
                        "text": text
                    ]
                ],
                "isError": isError
            ]
        ])
    }

    private func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "record_motion",
                "description": "Pop up the native MacBook corner trackpad HUD so the user can physically perform an animation (easing swipe, spring/overshoot, bounce, 2D motion path, 2-finger pinch/rotate, or multi-finger choreography), preview it live in context, and return timing-accurate fitted curves, springs, keyframes, and code snippets.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "context": [
                            "type": "string",
                            "enum": ["card", "sheet", "modal", "list", "canvas", "path"],
                            "description": "Initial visual preview context shown in the floating HUD."
                        ],
                        "timeScale": [
                            "type": "number",
                            "maximum": MotionAnalyzer.maximumTimeScale,
                            "exclusiveMinimum": 0,
                            "description": "Optional duration multiplier (e.g. 0.5 for half duration, 1.0 for exact real-time performance)."
                        ]
                    ]
                ]
            ],
            [
                "name": "list_takes",
                "description": "List recent trackpad motion takes saved locally in ~/.momo/takes/.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "limit": [
                            "type": "integer",
                            "description": "Maximum number of recent takes to return (default 15)."
                        ]
                    ]
                ]
            ],
            [
                "name": "get_take",
                "description": "Retrieve the complete timing, curve/spring/keyframe fits, and code snippets for a saved take ID or preset ID.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": [
                            "type": "string",
                            "description": "Take ID from list_takes or record_motion, or a preset ID from list_presets."
                        ]
                    ],
                    "required": ["id"]
                ]
            ],
            [
                "name": "analyze_motion",
                "description": "Deterministically analyze raw TrackpadFrame samples into fitted cubic-bezier, spring, bounce/linear(), 2D path, 2-finger transform, and multi-finger tracks.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "frames": [
                            "type": "array",
                            "description": "Frames contain tMs and touches (id, tMs, x, y, vx, vy, size, state). Coordinates are normalized per axis. Set padAspectRatio on frames to the sensor width divided by height. Without it geometry uses square units."
                        ],
                        "context": [
                            "type": "string",
                            "enum": ["card", "sheet", "modal", "list", "canvas", "path"]
                        ],
                        "timeScale": [
                            "type": "number",
                            "maximum": MotionAnalyzer.maximumTimeScale,
                            "exclusiveMinimum": 0
                        ]
                    ],
                    "required": ["frames"]
                ]
            ],
            [
                "name": "list_presets",
                "description": "List every built-in and custom motion preset with its full easing or spring parameters, duration, and prompt reference.",
                "inputSchema": [
                    "type": "object",
                    "properties": [String: Any]()
                ]
            ],
            [
                "name": "add_preset",
                "description": "Import an easing curve or spring from any codebase into Momo, or update the custom preset with the same id or name (case-insensitive). It appears in the running HUD immediately. Easing: pass cubicBezier, bezier, or x1/y1/x2/y2. Spring: pass stiffness + damping, SwiftUI response + dampingFraction, or SwiftUI duration + bounce. Returns the saved preset, its prompt reference, and code snippets.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "name": [
                            "type": "string",
                            "description": "Preset name in Title Case, e.g. \"Modal Spring\"."
                        ],
                        "id": [
                            "type": "string",
                            "description": "Optional id of an existing custom preset to update or rename."
                        ],
                        "kind": [
                            "type": "string",
                            "enum": ["easing", "spring"],
                            "description": "Inferred from the other parameters when omitted."
                        ],
                        "cubicBezier": [
                            "type": "string",
                            "description": "\"cubic-bezier(0.22, 1, 0.36, 1)\", \"0.22, 1, 0.36, 1\", or a CSS keyword such as \"ease-out\"."
                        ],
                        "bezier": [
                            "type": "array",
                            "items": ["type": "number"],
                            "minItems": 4,
                            "maxItems": 4,
                            "description": "[x1, y1, x2, y2]"
                        ],
                        "x1": ["type": "number", "minimum": 0, "maximum": 1],
                        "y1": ["type": "number"],
                        "x2": ["type": "number", "minimum": 0, "maximum": 1],
                        "y2": ["type": "number"],
                        "stiffness": ["type": "number", "description": "Spring stiffness. Requires damping."],
                        "damping": ["type": "number", "description": "Spring damping coefficient. Requires stiffness."],
                        "mass": ["type": "number", "description": "Spring mass (default 1.0)."],
                        "initialVelocity": ["type": "number", "description": "Launch velocity in travel lengths per second (default 0.0)."],
                        "response": ["type": "number", "description": "SwiftUI spring response in seconds. Requires dampingFraction."],
                        "dampingFraction": ["type": "number", "description": "SwiftUI damping fraction (1.0 is critically damped). Requires response."],
                        "duration": ["type": "number", "description": "Seconds. With bounce, the SwiftUI perceptual spring duration. With a cubic-bezier, the animation duration."],
                        "bounce": ["type": "number", "description": "SwiftUI spring bounce between -1 and 1. Requires duration."],
                        "durationMs": ["type": "number", "description": "Optional playback duration in milliseconds. Omit for pure duration-free easing curves; springs default to their computed settle time."],
                        "source": ["type": "string", "description": "Where it came from, e.g. \"src/motion/tokens.ts:24\"."],
                        "notes": ["type": "string", "description": "Optional usage notes."]
                    ],
                    "required": ["name"]
                ]
            ],
            [
                "name": "delete_preset",
                "description": "Delete a custom preset by id or by case-insensitive name. Built-in presets cannot be deleted.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": ["type": "string", "description": "Preset id from list_presets. Takes precedence over name."],
                        "name": ["type": "string", "description": "Preset name."]
                    ]
                ]
            ],
            [
                "name": "list_recipes",
                "description": "List saved universal motion recipes (momo.motion/v1) bound to Momo's 19 predetermined animatable elements.",
                "inputSchema": [
                    "type": "object",
                    "properties": [String: Any]()
                ]
            ],
            [
                "name": "add_recipe",
                "description": "Add or update a universal motion principle bound to one of Momo's 19 predetermined animatable elements so it always renders a clean live preview. Stagger timing is count-agnostic and scales cleanly across 2 to 100+ items via stepMs and maxTotalDelayMs.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Motion recipe name in Title Case, e.g. \"Row Stagger\"."],
                        "id": ["type": "string", "description": "Optional id to update an existing recipe."],
                        "subject": ["type": "string", "enum": ["list", "text", "card", "grid", "sheet", "modal", "toast", "button", "tabs", "popover", "accordion", "morph", "number", "icon", "drawer", "carousel", "toggle", "progress", "shimmer"], "description": "Predetermined UI element specimen shown in the preview."],
                        "role": ["type": "string", "enum": ["entrance", "exit", "emphasis", "transition", "ambient"], "description": "Behavioral role of the motion."],
                        "direction": ["type": "string", "enum": ["up", "down", "left", "right", "none"]],
                        "curveName": ["type": "string", "description": "Saved curve preset name (e.g. \"Dease 2\", \"Fast Slow Fast\")."],
                        "cubicBezier": ["type": "string", "description": "Optional explicit cubic-bezier(...) override."],
                        "bezier": ["type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 4],
                        "durationMs": ["type": "number"],
                        "staggerMs": ["type": "number", "description": "Per-item step delay in ms for small counts."],
                        "maxTotalDelayMs": ["type": "number", "description": "Maximum total stagger spread across any item count (2 to 100+)."],
                        "staggerOrder": ["type": "string", "enum": ["reading", "reverse", "centerOut"]],
                        "capStrategy": ["type": "string", "enum": ["compress", "clamp", "viewportOnly"]],
                        "offsetPx": ["type": "number"],
                        "fromOpacity": ["type": "number"],
                        "toOpacity": ["type": "number"],
                        "fromScale": ["type": "number"],
                        "toScale": ["type": "number"],
                        "blurPx": ["type": "number"],
                        "clippedMask": ["type": "boolean"],
                        "notes": ["type": "string"],
                        "source": ["type": "string"]
                    ],
                    "required": ["name"]
                ]
            ],
            [
                "name": "delete_recipe",
                "description": "Delete a saved motion recipe by id or case-insensitive name.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": ["type": "string"],
                        "name": ["type": "string"]
                    ]
                ]
            ],
            [
                "name": "import_from_codebase",
                "description": "Scan a local codebase or token folder (CSS, SCSS, Tailwind, TS/JS, React Native Reanimated, Framer Motion, SwiftUI, and W3C Design Tokens JSON) to automatically discover and import easing curves and spring presets into Momo.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Absolute or ~/ path to a repository directory or source file."],
                        "dryRun": ["type": "boolean", "description": "When true, reports discovered curves and springs without modifying ~/.momo/presets.json."],
                        "maxResults": ["type": "integer", "description": "Maximum number of unique motion tokens to import (default 40)."]
                    ],
                    "required": ["path"]
                ]
            ]
        ]
    }

    private func encodeJSON(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

import Foundation

/// Stdio JSON-RPC 2.0 Model Context Protocol (MCP) server for Momo.
/// All protocol frames are line-delimited JSON on stdout; diagnostics go to stderr.
public final class MCPServer: @unchecked Sendable {
    public typealias RecordMotionHandler = @Sendable (_ context: StageContext, _ timeScale: Double) throws -> MotionAnalysis

    private let recordHandler: RecordMotionHandler
    private let takeStore: TakeStore
    private let presetStore: PresetStore

    public init(
        takeStore: TakeStore = TakeStore(),
        presetStore: PresetStore = PresetStore(),
        recordHandler: @escaping RecordMotionHandler
    ) {
        self.takeStore = takeStore
        self.presetStore = presetStore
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

    /// Handle a single JSON-RPC request line (also directly unit-testable).
    public func handleMessageLine(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": NSNull(),
                "error": ["code": -32700, "message": "Parse error"]
            ])
        }

        let method = json["method"] as? String ?? ""
        let id = json["id"]
        let params = json["params"] as? [String: Any] ?? [:]

        // Notifications have no id and expect no response
        if id == nil {
            return nil
        }

        switch method {
        case "initialize":
            let clientVersion = params["protocolVersion"] as? String ?? "2024-11-05"
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": id!,
                "result": [
                    "protocolVersion": clientVersion,
                    "capabilities": [
                        "tools": [:]
                    ],
                    "serverInfo": [
                        "name": "momo",
                        "version": "0.1.0"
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
            let timeScale = (args["timeScale"] as? Double) ?? 1.0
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
            let limit = (args["limit"] as? Int) ?? 15
            let takes = takeStore.list(limit: limit)
            let compact: [[String: Any]] = takes.map { t in
                [
                    "id": t.id,
                    "createdAt": t.createdAt,
                    "detectedKind": t.detectedKind.rawValue,
                    "selectedModel": t.selectedModel.rawValue,
                    "context": t.context.rawValue,
                    "durationMs": round(t.timing.scaledDurationMs * 10) / 10,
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
            guard let framesObj = args["frames"],
                  let framesData = try? JSONSerialization.data(withJSONObject: framesObj),
                  let frames = try? JSONDecoder().decode([TrackpadFrame].self, from: framesData) else {
                return toolResult(id: id, text: "Invalid or missing frames array", isError: true)
            }
            let ctx = (args["context"] as? String).flatMap { StageContext(rawValue: $0.lowercased()) }
            let timeScale = (args["timeScale"] as? Double) ?? 1.0
            guard timeScale > 0, timeScale <= MotionAnalyzer.maximumTimeScale else {
                return toolResult(id: id, text: "timeScale must be a positive number no greater than \(Int(MotionAnalyzer.maximumTimeScale))", isError: true)
            }
            guard let analysis = MotionAnalyzer.analyze(frames: frames, preferredContext: ctx, timeScale: timeScale) else {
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
        if let durationMs = preset.durationMs {
            payload["durationMs"] = decimal(durationMs, places: 1)
        }
        if preset.model == .spring, let spring = preset.spring {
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
        } else if let bezier = preset.bezier {
            payload["easing"] = [
                "cubicBezier": [bezier.x1, bezier.y1, bezier.x2, bezier.y2].map { decimal($0) },
                "css": bezier.css
            ]
        }
        if let source = preset.source { payload["source"] = source }
        if let notes = preset.notes { payload["notes"] = notes }
        return payload
    }

    /// Rounded decimal that serializes as `0.36` rather than `0.35999999999999999`.
    private func decimal(_ value: Double, places: Int = 4) -> NSDecimalNumber {
        NSDecimalNumber(string: String(format: "%.\(places)f", value), locale: Locale(identifier: "en_US_POSIX"))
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

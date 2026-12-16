import Foundation

/// Stdio JSON-RPC 2.0 Model Context Protocol (MCP) server for Momo.
/// All protocol frames are line-delimited JSON on stdout; diagnostics go to stderr.
public final class MCPServer: @unchecked Sendable {
    public typealias RecordMotionHandler = @Sendable (_ context: StageContext, _ timeScale: Double) throws -> MotionAnalysis

    private let recordHandler: RecordMotionHandler
    private let takeStore: TakeStore

    public init(
        takeStore: TakeStore = TakeStore(),
        recordHandler: @escaping RecordMotionHandler
    ) {
        self.takeStore = takeStore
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
                let analysis = try takeStore.load(id: takeId)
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

        default:
            return toolResult(id: id, text: "Unknown tool: \(name)", isError: true)
        }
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
                "description": "Retrieve the complete timing, curve/spring/keyframe fits, and code snippets for a saved take ID.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": [
                            "type": "string",
                            "description": "Take UUID from list_takes or record_motion."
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

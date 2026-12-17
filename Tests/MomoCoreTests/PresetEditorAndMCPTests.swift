import XCTest
import SwiftUI
@testable import MomoCore

final class PresetEditorAndMCPTests: XCTestCase {
    private var directory: URL!
    private var store: PresetStore!
    private var recipeStore: RecipeStore!
    private var server: MCPServer!

    override func setUpWithError() throws {
        // Every test writes to its own directory, never to ~/.momo
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("momo-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = PresetStore(fileURL: directory.appendingPathComponent("presets.json"))
        recipeStore = RecipeStore(fileURL: directory.appendingPathComponent("recipes.json"))
        server = MCPServer(
            takeStore: TakeStore(directory: directory.appendingPathComponent("takes")),
            presetStore: store,
            recipeStore: recipeStore,
            recordHandler: { _, _ in throw CancellationError() }
        )
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private let swiftOut = BezierControlPoints(x1: 0.22, y1: 1, x2: 0.36, y2: 1)

    // MARK: - Cubic-Bezier Parsing

    func testParsesCommonCubicBezierSpellings() {
        let accepted = [
            "cubic-bezier(0.22, 1, 0.36, 1)",
            "  cubic-bezier(.22,1,.36,1);  ",
            "0.22, 1, 0.36, 1",
            "0.22 1 0.36 1",
            "[0.22, 1, 0.36, 1]",
            "transition: transform 320ms cubic-bezier(0.22, 1, 0.36, 1);",
            "Easing.bezier(0.22, 1, 0.36, 1)",
            ".timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.3)"
        ]
        for text in accepted {
            XCTAssertEqual(BezierControlPoints.parse(text), swiftOut, text)
        }
        XCTAssertEqual(
            BezierControlPoints.parse("cubic-bezier(0.34, 1.56, 0.64, -0.2)"),
            BezierControlPoints(x1: 0.34, y1: 1.56, x2: 0.64, y2: -0.2)
        )
        XCTAssertEqual(BezierControlPoints.parse("ease-in-out"), BezierControlPoints(x1: 0.42, y1: 0, x2: 0.58, y2: 1))
    }

    func testRejectsTextThatIsNotACubicBezier() {
        let rejected = [
            "", "0.22", "Modal Spring", "0.22, 1, 0.36", "0.1, 0.2, 0.3, 0.4, 0.5",
            "cubic-bezier(1.2, 0, 0.5, 1)", "cubic-bezier(0.2, 0, -0.1, 1)", "cubic-bezier(a, b, c, d)",
            "cubic-bezier(0.2, 90, 0.4, 1)", "cubic-bezier(nan, 0, 0.5, 1)", "Sheet 1 2 3 4"
        ]
        for text in rejected {
            XCTAssertNil(BezierControlPoints.parse(text), text)
        }
    }

    func testBezierFamilyAndLosslessCSS() {
        func family(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> String {
            BezierControlPoints(x1: x1, y1: y1, x2: x2, y2: y2).family
        }
        XCTAssertEqual(family(0.22, 1, 0.36, 1), "Ease Out")
        XCTAssertEqual(family(0, 0, 0.58, 1), "Ease Out")
        XCTAssertEqual(family(0.55, 0, 0.85, 0.15), "Ease In")
        XCTAssertEqual(family(0.42, 0, 1, 1), "Ease In")
        XCTAssertEqual(family(0.65, 0, 0.35, 1), "Ease In-Out")
        XCTAssertEqual(family(0.34, 1.56, 0.64, 1), "Overshoot Out")
        XCTAssertEqual(family(0.36, 0, 0.66, -0.56), "Anticipate In")
        XCTAssertEqual(family(0, 0, 1, 1), "Linear")

        XCTAssertEqual(swiftOut.css, "cubic-bezier(0.22, 1.00, 0.36, 1.00)")
        XCTAssertEqual(BezierControlPoints(x1: 0.165, y1: 0.84, x2: 0.44, y2: 1).css, "cubic-bezier(0.165, 0.84, 0.44, 1)")
    }

    // MARK: - Spring Conversion

    func testSwiftUIParametersMatchAppleSpring() {
        let times = stride(from: 0.0, through: 1.2, by: 0.05)

        for (response, fraction) in [(0.35, 0.8), (0.5, 0.825), (0.4, 1.0), (0.3, 1.4)] {
            let ours = SpringPhysics(response: response, dampingFraction: fraction)
            let apple = Spring(response: response, dampingRatio: fraction)
            for t in times {
                XCTAssertEqual(ours.value(atSec: t), apple.value(target: 1.0, time: t), accuracy: 1e-6)
            }
            XCTAssertEqual(ours.response, response, accuracy: 1e-9)
            XCTAssertEqual(ours.dampingRatio, fraction, accuracy: 1e-9)
        }

        for (duration, bounce) in [(0.5, 0.0), (0.5, 0.3), (0.35, 0.15), (0.5, -0.3)] {
            let ours = SpringPhysics(duration: duration, bounce: bounce)
            let apple = Spring(duration: duration, bounce: bounce)
            for t in times {
                XCTAssertEqual(ours.value(atSec: t), apple.value(target: 1.0, time: t), accuracy: 1e-6)
            }
            XCTAssertEqual(ours.bounce, bounce, accuracy: 1e-9)
        }

        let known = SpringPhysics(response: 0.35, dampingFraction: 0.85)
        XCTAssertEqual(known.stiffness, 322.27, accuracy: 0.01)
        XCTAssertEqual(known.damping, 30.52, accuracy: 0.01)
        // Mass changes the parameters but not the motion
        let heavy = SpringPhysics(response: 0.35, dampingFraction: 0.85, mass: 2.5)
        XCTAssertEqual(heavy.value(atSec: 0.2), known.value(atSec: 0.2), accuracy: 1e-9)
    }

    func testSettleDurationIsTheLastTimeOutsideTolerance() {
        let springs = [
            SpringPhysics(stiffness: 380, damping: 29),
            SpringPhysics(stiffness: 280, damping: 17.5),
            SpringPhysics(mass: 0.2, stiffness: 1200, damping: 4),
            SpringPhysics(stiffness: 100, damping: 20),
            SpringPhysics(stiffness: 100, damping: 60),
            SpringPhysics(stiffness: 300, damping: 30, initialVelocity: 10),
            SpringPhysics(stiffness: 300, damping: 30, initialVelocity: -10)
        ]
        for spring in springs {
            let settle = spring.settleDurationMs() / 1000.0
            for i in 1...200 {
                let t = settle * (1.0 + Double(i) / 100.0)
                XCTAssertLessThanOrEqual(abs(spring.value(atSec: t) - 1.0), 0.0051, "\(spring) at \(t)")
            }
            let justBefore = stride(from: settle * 0.97, to: settle, by: settle * 0.001)
            XCTAssertTrue(justBefore.contains { abs(spring.value(atSec: $0) - 1.0) > 0.0045 }, "\(spring) overestimates settle")
        }
        // Weakest spring the editor allows still returns a finite, capped duration
        XCTAssertLessThanOrEqual(SpringPhysics(mass: 5, stiffness: 40, damping: 4).settleDurationMs(), 20_000)
    }

    // MARK: - Analysis

    func testSpringPresetAnalysisFollowsTheAnalyticSpring() {
        let springs = [
            SpringPhysics(stiffness: 280, damping: 17.5),
            SpringPhysics(stiffness: 400, damping: 26), // ~6% overshoot, inside the capture fitter's floor-snap band
            SpringPhysics(mass: 2, stiffness: 300, damping: 30, initialVelocity: -8),
            SpringPhysics(mass: 0.2, stiffness: 1200, damping: 4)
        ]
        for physics in springs {
            let preset = MotionPreset.spring(id: "custom_test", name: "Test", physics: physics)
            let analysis = preset.toAnalysis()
            let seconds = preset.previewDurationMs / 1000.0

            XCTAssertEqual(analysis.detectedKind, .spring)
            XCTAssertEqual(analysis.selectedModel, .spring)
            XCTAssertEqual(analysis.timing.scaledDurationMs, preset.durationMs)
            XCTAssertEqual(analysis.fits.spring, physics.fit)
            for point in analysis.rawCurve {
                XCTAssertEqual(point.value, physics.value(atSec: point.t * seconds), accuracy: 1e-9)
            }

            // Keyframes and CSS linear() must reproduce the real response, including overshoot
            for i in 0...300 {
                let t = Double(i) / 300.0
                let keyed = CurveMath.evalKeyframes1D(t: t, keyframes: analysis.fits.bounce.keyframes)
                XCTAssertEqual(keyed, physics.value(atSec: t * seconds), accuracy: 0.03, "\(physics) at \(t)")
            }
            let peak = (0...2000).map { physics.value(atSec: seconds * Double($0) / 2000.0) }.max()!
            XCTAssertEqual(analysis.metrics.overshootPercent, max(0, peak - 1) * 100, accuracy: 2.5)
            XCTAssertEqual(analysis.fits.bounce.keyframes.last?.value, 1.0)
            XCTAssertFalse(analysis.fits.bounce.isFloorBounce)
            XCTAssertTrue(analysis.snippets.css.contains("linear(0"))
            XCTAssertTrue(analysis.promptReference.contains("Spring stiffness="))
        }
    }

    func testSpringSnippetsCarryEveryParameter() {
        let plain = MotionPreset.spring(name: "Plain", physics: SpringPhysics(response: 0.35, dampingFraction: 0.85)).toAnalysis()
        XCTAssertEqual(plain.snippets.swiftUI, ".spring(response: 0.3500, dampingFraction: 0.8500)")

        let thrown = MotionPreset.spring(
            name: "Thrown",
            physics: SpringPhysics(mass: 2, stiffness: 300, damping: 30, initialVelocity: 4)
        ).toAnalysis()
        XCTAssertEqual(
            thrown.snippets.swiftUI,
            ".interpolatingSpring(mass: 2, stiffness: 300, damping: 30, initialVelocity: 4)"
        )
        XCTAssertTrue(thrown.snippets.framerMotion.contains("mass: 2, stiffness: 300, damping: 30, velocity: 4 * (to - from)"))
    }

    func testEasingPresetAnalysis() {
        // Duration-free easing preset (default modular curve)
        let pure = MotionPreset.easing(id: "custom_pure", name: "Sheet Pure", points: swiftOut)
        XCTAssertTrue(pure.isDurationFree)
        XCTAssertNil(pure.durationMs)
        XCTAssertEqual(pure.promptReference, "[motion: Ease Out cubic-bezier(0.22, 1.00, 0.36, 1.00) | id:custom_pure]")
        let pureAnalysis = pure.toAnalysis()
        XCTAssertEqual(pureAnalysis.snippets.css, "cubic-bezier(0.22, 1.00, 0.36, 1.00)")
        XCTAssertEqual(pureAnalysis.snippets.swiftUI, ".timingCurve(0.220, 1.000, 0.360, 1.000)")
        XCTAssertEqual(pureAnalysis.snippets.framerMotion, "ease: [0.220, 1.000, 0.360, 1.000]")
        XCTAssertEqual(pureAnalysis.snippets.reanimated, "Easing.bezier(0.220, 1.000, 0.360, 1.000)")

        // Explicitly duration-pinned easing preset still produces timed snippets
        let analysis = MotionPreset.easing(id: "custom_x", name: "Sheet Out", points: swiftOut, durationMs: 320).toAnalysis()
        XCTAssertEqual(analysis.detectedKind, .easing)
        XCTAssertEqual(analysis.promptReference, "[motion: Ease Out cubic-bezier(0.22, 1.00, 0.36, 1.00) 320ms | id:custom_x]")
        XCTAssertEqual(analysis.snippets.css, "transition: transform 320ms cubic-bezier(0.22, 1.00, 0.36, 1.00);")

        let quad = PresetStore.builtInPresets.first { $0.name == "Quad 75" }!
        XCTAssertTrue(quad.isDurationFree)
        XCTAssertTrue(quad.promptReference.contains("Ease In-Out"))
        XCTAssertFalse(quad.promptReference.contains("ms"))
    }

    // MARK: - Store

    func testUpsertMatchesByIdThenNameAndReloads() throws {
        let first = try store.upsert(.easing(name: "Sheet Out", points: swiftOut, durationMs: 320, source: "tokens.ts"))
        XCTAssertTrue(first.created)
        XCTAssertEqual(first.preset.id, "custom_sheet_out")
        try store.upsert(.spring(name: "Modal Spring", physics: SpringPhysics(stiffness: 300, damping: 30)))

        // Same name in another case updates in place and keeps the id
        let byName = try store.upsert(.easing(name: " sheet OUT ", points: swiftOut, durationMs: 500))
        XCTAssertFalse(byName.created)
        XCTAssertEqual(byName.preset.id, first.preset.id)
        XCTAssertEqual(byName.preset.name, "sheet OUT")
        XCTAssertEqual(byName.preset.source, "tokens.ts", "Updates keep metadata they do not mention")

        // Same id renames
        let renamed = try store.upsert(.easing(id: first.preset.id, name: "Drawer Out", points: swiftOut, durationMs: 410))
        XCTAssertFalse(renamed.created)

        let reloaded = PresetStore(fileURL: store.fileURL).loadUserPresets()
        XCTAssertEqual(reloaded.map(\.name), ["Modal Spring", "Drawer Out"])
        XCTAssertEqual(reloaded[1].durationMs, 410)
        XCTAssertEqual(reloaded[0].spring, SpringPhysics(stiffness: 300, damping: 30).fit)
        XCTAssertEqual(store.allPresets().count, PresetStore.builtInPresets.count + 2)
    }

    func testUpsertRejectsConflictsAndBuiltIns() throws {
        let a = try store.upsert(.easing(name: "A", points: swiftOut, durationMs: 200)).preset
        try store.upsert(.easing(name: "B", points: swiftOut, durationMs: 200))

        XCTAssertThrowsError(try store.upsert(.easing(id: a.id, name: "b", points: swiftOut, durationMs: 200))) {
            XCTAssertEqual($0 as? PresetStoreError, .nameInUse("b"))
        }
        XCTAssertThrowsError(try store.upsert(.easing(id: "preset_in_instant", name: "X", points: swiftOut, durationMs: 200)))
        XCTAssertThrowsError(try store.upsert(.easing(name: "  ", points: swiftOut, durationMs: 200))) {
            XCTAssertEqual($0 as? PresetStoreError, .emptyName)
        }
        XCTAssertEqual(store.loadUserPresets().map(\.name), ["B", "A"])
    }

    func testDeleteByIdOrName() throws {
        let a = try store.upsert(.easing(name: "A", points: swiftOut, durationMs: 200)).preset
        try store.upsert(.easing(name: "B", points: swiftOut, durationMs: 200))
        XCTAssertEqual(try store.delete(idOrName: a.id).name, "A")
        XCTAssertEqual(try store.delete(idOrName: "b").name, "B")
        XCTAssertTrue(store.loadUserPresets().isEmpty)
        XCTAssertThrowsError(try store.delete(idOrName: "B")) { XCTAssertEqual($0 as? PresetStoreError, .notFound("B")) }
        XCTAssertThrowsError(try store.delete(idOrName: "In Instant")) { XCTAssertEqual($0 as? PresetStoreError, .builtIn("In Instant")) }
    }

    func testUnreadableFileIsNeverOverwritten() throws {
        let broken = Data("[{ \"id\": ".utf8)
        try broken.write(to: store.fileURL)
        XCTAssertThrowsError(try store.upsert(.easing(name: "A", points: swiftOut, durationMs: 200)))
        XCTAssertThrowsError(try store.delete(idOrName: "A"))
        XCTAssertEqual(try Data(contentsOf: store.fileURL), broken)
    }

    func testReadsPresetsSavedBeforeSourceAndNotesExisted() throws {
        let legacy = """
        [{"id":"preset_mo_1","name":"Old","family":"Ease Out","model":"bezier","durationMs":300,"isBuiltIn":false,
          "bezier":{"x1":0.2,"y1":1,"x2":0.4,"y2":1,"family":"Ease Out","rmse":0,"rSquared":1,"css":"cubic-bezier(0.20, 1.00, 0.40, 1.00)"}}]
        """
        try Data(legacy.utf8).write(to: store.fileURL)
        XCTAssertEqual(store.loadUserPresets().map(\.name), ["Old"])
    }

    func testConcurrentSavesKeepEveryPreset() {
        let store = self.store!
        let points = swiftOut
        DispatchQueue.concurrentPerform(iterations: 24) { i in
            _ = try? store.upsert(.easing(name: "Curve \(i)", points: points, durationMs: 200))
        }
        XCTAssertEqual(store.loadUserPresets().count, 24)
    }

    func testUniqueNames() {
        let existing = [MotionPreset.easing(id: "1", name: "easing 1", points: swiftOut, durationMs: 1)]
        XCTAssertEqual(PresetStore.uniqueName(base: "Easing", existing: existing), "Easing 2")
        XCTAssertEqual(PresetStore.uniqueName(base: "Spring", existing: existing), "Spring 1")
    }

    func testWatcherReportsExternalSavesOnly() throws {
        let changes = Counter()
        let watcher = PresetFileWatcher(fileURL: store.fileURL) { changes.increment() }
        watcher.start()
        defer { watcher.stop() }

        // Unrelated file in the same directory
        try Data("{}".utf8).write(to: directory.appendingPathComponent("config.json"), options: .atomic)
        spin(0.3)
        XCTAssertEqual(changes.value, 0)

        // Created, atomically replaced, then edited in place
        try store.upsert(.easing(name: "A", points: swiftOut, durationMs: 200))
        spin(0.3)
        XCTAssertEqual(changes.value, 1)
        try store.upsert(.easing(name: "B", points: swiftOut, durationMs: 200))
        spin(0.3)
        XCTAssertEqual(changes.value, 2)
        let handle = try FileHandle(forWritingTo: store.fileURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n".utf8))
        try handle.close()
        spin(0.3)
        XCTAssertEqual(changes.value, 3)
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private final class Counter: @unchecked Sendable {
        private(set) var value = 0 // only touched on the main queue
        func increment() { value += 1 }
    }

    // MARK: - MCP

    private func request(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
        let reply = try XCTUnwrap(server.handleMessageLine(String(decoding: body, as: UTF8.self)))
        XCTAssertFalse(reply.contains("\n"), "Frames must stay on one line")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        return try XCTUnwrap(json["result"] as? [String: Any])
    }

    private func call(_ tool: String, _ arguments: [String: Any] = [:]) throws -> (text: String, isError: Bool) {
        let result = try request("tools/call", ["name": tool, "arguments": arguments])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        return (try XCTUnwrap(content.first?["text"] as? String), try XCTUnwrap(result["isError"] as? Bool))
    }

    private func callJSON(_ tool: String, _ arguments: [String: Any] = [:]) throws -> Any {
        let reply = try call(tool, arguments)
        XCTAssertFalse(reply.isError, reply.text)
        return try JSONSerialization.jsonObject(with: Data(reply.text.utf8))
    }

    func testToolsListExposesPresetTools() throws {
        let tools = try XCTUnwrap(request("tools/list")["tools"] as? [[String: Any]])
        let names = tools.compactMap { $0["name"] as? String }
        XCTAssertEqual(names, [
            "record_motion", "list_takes", "get_take", "analyze_motion",
            "list_presets", "add_preset", "delete_preset",
            "list_recipes", "add_recipe", "delete_recipe",
            "import_from_codebase"
        ])
        let add = try XCTUnwrap(tools.first { $0["name"] as? String == "add_preset" })
        let schema = try XCTUnwrap(add["inputSchema"] as? [String: Any])
        XCTAssertEqual(schema["required"] as? [String], ["name"])
    }

    func testAddEasingInEveryAcceptedForm() throws {
        let forms: [[String: Any]] = [
            ["cubicBezier": "cubic-bezier(0.22, 1, 0.36, 1)"],
            ["cubicBezier": "0.22, 1, 0.36, 1"],
            ["bezier": [0.22, 1, 0.36, 1]],
            ["x1": 0.22, "y1": 1, "x2": 0.36, "y2": 1],
            ["kind": "easing", "cubicBezier": "cubic-bezier(0.22, 1, 0.36, 1)"]
        ]
        for (i, form) in forms.enumerated() {
            let reply = try XCTUnwrap(callJSON("add_preset", form.merging(["name": "Sheet Out"]) { a, _ in a }) as? [String: Any])
            XCTAssertEqual(reply["action"] as? String, i == 0 ? "created" : "updated")
            let preset = try XCTUnwrap(reply["preset"] as? [String: Any])
            XCTAssertEqual(preset["kind"] as? String, "easing")
            XCTAssertNil(preset["durationMs"])
            XCTAssertEqual((preset["easing"] as? [String: Any])?["cubicBezier"] as? [Double], [0.22, 1, 0.36, 1])
            XCTAssertTrue((reply["promptReference"] as? String ?? "").contains("cubic-bezier(0.22, 1.00, 0.36, 1.00) | id:"))
            let snippets = try XCTUnwrap(reply["snippets"] as? [String: String])
            XCTAssertEqual(snippets["css"], "cubic-bezier(0.22, 1.00, 0.36, 1.00)")
            XCTAssertEqual(snippets["swiftUI"], ".timingCurve(0.220, 1.000, 0.360, 1.000)")
        }
        XCTAssertEqual(store.loadUserPresets().count, 1)
        XCTAssertEqual(store.loadUserPresets()[0].bezier?.x2, 0.36)

        let text = try call("add_preset", ["name": "Seconds", "bezier": [0.2, 0, 0, 1], "duration": 0.45]).text
        XCTAssertTrue(text.contains("\"durationMs\" : 450"), text)
        XCTAssertTrue(try call("list_presets").text.contains("0.36"), "Decimals must serialize without float noise")
        XCTAssertFalse(try call("list_presets").text.contains("0.3599"))
    }

    func testAddSpringInEveryAcceptedForm() throws {
        func addSpring(_ arguments: [String: Any]) throws -> MotionPreset {
            _ = try callJSON("add_preset", arguments)
            return try XCTUnwrap(store.loadUserPresets().first { $0.name == arguments["name"] as? String })
        }

        let physics = try addSpring(["name": "Physics", "stiffness": 300, "damping": 24, "mass": 1.5, "initialVelocity": 2])
        XCTAssertEqual(physics.model, .spring)
        XCTAssertEqual(physics.spring, SpringPhysics(mass: 1.5, stiffness: 300, damping: 24, initialVelocity: 2).fit)
        XCTAssertEqual(try XCTUnwrap(physics.durationMs), SpringPhysics(physics.spring!).settleDurationMs(), accuracy: 1)

        let response = try addSpring(["name": "Response", "response": 0.35, "dampingFraction": 0.85, "durationMs": 500])
        XCTAssertEqual(response.spring!.stiffness, 322.27, accuracy: 0.01)
        XCTAssertEqual(response.spring!.damping, 30.52, accuracy: 0.01)
        XCTAssertEqual(response.durationMs, 500)

        let bounce = try addSpring(["name": "Bounce", "kind": "spring", "duration": 0.5, "bounce": 0.3])
        XCTAssertEqual(bounce.spring!.stiffness, 157.91, accuracy: 0.01)
        XCTAssertEqual(bounce.spring!.dampingRatio, 0.7, accuracy: 1e-9)
    }

    func testAddPresetRejectsBadInputWithoutSaving() throws {
        let bad: [[String: Any]] = [
            ["cubicBezier": "0.22, 1, 0.36, 1"],
            ["name": "X"],
            ["name": "X", "kind": "wobble", "stiffness": 1, "damping": 1],
            ["name": "X", "cubicBezier": "cubic-bezier(1.4, 0, 0.2, 1)"],
            ["name": "X", "bezier": [0.1, 0.2, 0.3]],
            ["name": "X", "x1": 0.2, "y1": 0.4],
            ["name": "X", "stiffness": 300],
            ["name": "X", "stiffness": -5, "damping": 20],
            ["name": "X", "stiffness": 300, "damping": 20, "mass": 0],
            ["name": "X", "stiffness": 300, "damping": 20, "response": 0.3, "dampingFraction": 0.8],
            ["name": "X", "cubicBezier": "ease", "stiffness": 300, "damping": 20],
            ["name": "X", "response": 350, "dampingFraction": 0.8],
            ["name": "X", "response": 0, "dampingFraction": 0.8],
            ["name": "X", "duration": 0.4, "bounce": 1],
            ["name": "X", "stiffness": "stiff", "damping": 20],
            ["name": "X", "cubicBezier": "ease", "durationMs": 0]
        ]
        for arguments in bad {
            XCTAssertTrue(try call("add_preset", arguments).isError, "\(arguments)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    func testListGetAndDeleteEndToEnd() throws {
        _ = try callJSON("add_preset", ["name": "Sheet Out", "cubicBezier": "ease-out", "source": "src/motion.ts:4", "notes": "Sheets"])
        _ = try callJSON("add_preset", ["name": "Modal Spring", "response": 0.4, "dampingFraction": 0.7])

        let listed = try XCTUnwrap(callJSON("list_presets") as? [[String: Any]])
        XCTAssertEqual(listed.count, PresetStore.builtInPresets.count + 2)
        XCTAssertEqual(listed.filter { $0["isBuiltIn"] as? Bool == true }.count, PresetStore.builtInPresets.count)
        XCTAssertTrue(listed.allSatisfy { ($0["promptReference"] as? String)?.hasPrefix("[motion: ") == true })
        let sheet = try XCTUnwrap(listed.first { $0["name"] as? String == "Sheet Out" })
        XCTAssertEqual(sheet["source"] as? String, "src/motion.ts:4")
        XCTAssertEqual(sheet["notes"] as? String, "Sheets")
        let modal = try XCTUnwrap(listed.first { $0["name"] as? String == "Modal Spring" })
        XCTAssertEqual((modal["spring"] as? [String: Any])?["dampingFraction"] as? Double, 0.7)

        // A preset chip's id resolves through get_take
        let modalId = try XCTUnwrap(modal["id"] as? String)
        let analysis = try XCTUnwrap(callJSON("get_take", ["id": modalId]) as? [String: Any])
        XCTAssertEqual(analysis["detectedKind"] as? String, "spring")

        _ = try callJSON("delete_preset", ["id": modalId])
        _ = try callJSON("delete_preset", ["name": "sheet out"])
        XCTAssertTrue(store.loadUserPresets().isEmpty)
        XCTAssertTrue(try call("delete_preset", ["name": "Sheet Out"]).isError)
        XCTAssertTrue(try call("delete_preset", ["name": "In Instant"]).isError)
        XCTAssertTrue(try call("delete_preset").isError)
    }

    func testRecipeStoreAndMCPEndToEnd() throws {
        let initial = try XCTUnwrap(callJSON("list_recipes") as? [[String: Any]])
        XCTAssertEqual(initial.count, RecipeStore.defaultStarterRecipes.count)
        XCTAssertTrue(initial.contains { ($0["name"] as? String) == "Row Stagger" })

        let added = try XCTUnwrap(callJSON("add_recipe", [
            "name": "Hero Text Lift",
            "kind": "textReveal",
            "direction": "up",
            "curveName": "In Smooth",
            "durationMs": 420,
            "staggerMs": 60,
            "offsetPx": 20,
            "blurPx": 4,
            "clippedMask": true
        ]) as? [String: Any])
        XCTAssertEqual(added["action"] as? String, "created")
        let recipe = try XCTUnwrap(added["recipe"] as? [String: Any])
        XCTAssertEqual(recipe["curveName"] as? String, "In Smooth")
        XCTAssertEqual(recipe["staggerMs"] as? Double, 60)
        XCTAssertEqual(recipe["clippedMask"] as? Bool, true)
        let snippets = try XCTUnwrap(added["snippets"] as? [String: String])
        XCTAssertTrue((snippets["css"] ?? "").contains("animation-delay"))
        XCTAssertTrue((snippets["swiftUI"] ?? "").contains(".delay"))

        let deleted = try XCTUnwrap(callJSON("delete_recipe", ["name": "hero text lift"]) as? [String: Any])
        XCTAssertEqual((deleted["deleted"] as? [String: Any])?["name"] as? String, "Hero Text Lift")
        XCTAssertTrue(try call("delete_recipe", ["name": "Hero Text Lift"]).isError)
    }

    func testUniversalStaggerScalesFromTwoToOneHundredItemsAndCoversAllSubjects() throws {
        let spec = StaggerSpec(stepMs: 100, maxTotalDelayMs: 600, order: .reading, capStrategy: .compress)

        // Small counts keep exact 100ms steps
        XCTAssertEqual(spec.delayMs(index: 1, count: 2), 100, accuracy: 0.01)
        XCTAssertEqual(spec.delayMs(index: 3, count: 4), 300, accuracy: 0.01)
        XCTAssertEqual(spec.delayMs(index: 5, count: 6), 500, accuracy: 0.01)

        // Larger counts compress smoothly inside the 600ms total cap
        for count in [8, 10, 100] {
            let first = spec.delayMs(index: 0, count: count)
            let last = spec.delayMs(index: count - 1, count: count)
            XCTAssertEqual(first, 0, accuracy: 0.01)
            XCTAssertEqual(last, 600, accuracy: 0.01, "Count \(count) should cap cleanly at 600ms")
        }

        // Exported universal JSON must be count-agnostic (never hardcoding itemCount)
        let rowStagger = try XCTUnwrap(RecipeStore.defaultStarterRecipes.first { $0.id == "rcp_row_stagger" })
        let jsonData = Data(rowStagger.compactAgentJSON().utf8)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual(obj["schema"] as? String, "momo.motion/v1")
        XCTAssertEqual(obj["subject"] as? String, "list")
        XCTAssertNil(obj["itemCount"], "Universal motion spec must not hardcode itemCount")
        let staggerObj = try XCTUnwrap(obj["stagger"] as? [String: Any])
        XCTAssertEqual(staggerObj["maxTotalDelayMs"] as? Int, 600)
        XCTAssertEqual(staggerObj["capStrategy"] as? String, "compress")

        // Every predetermined subject can be added cleanly via MCP
        for subject in MotionSubject.allCases {
            let reply = try XCTUnwrap(callJSON("add_recipe", [
                "name": "Test \(subject.label)",
                "subject": subject.rawValue,
                "durationMs": 300
            ]) as? [String: Any])
            let saved = try XCTUnwrap(reply["recipe"] as? [String: Any])
            XCTAssertEqual(saved["subject"] as? String, subject.rawValue)
            XCTAssertNil(saved["itemCount"])
        }
    }
}

import Foundation
import XCTest
@testable import MomoCore

final class CodebaseMotionImporterTests: XCTestCase {
    private func makeTempDir(_ name: String = UUID().uuidString) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("momo-importer-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testExtractsCSSJSReactNativeSwiftUIAndDesignTokensWhileIgnoringNoise() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let src = root.appendingPathComponent("src/motion", isDirectory: true)
        let ignored = root.appendingPathComponent("node_modules/pkg", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ignored, withIntermediateDirectories: true)

        try """
        :root {
          --ease-out-expo: cubic-bezier(0.16, 1, 0.3, 1);
          --ease-snappy: cubic-bezier(0.2, 0, 0, 1);
          --linear: cubic-bezier(0, 0, 1, 1);
        }
        """.write(to: src.appendingPathComponent("tokens.css"), atomically: true, encoding: .utf8)

        try """
        export const easeDrawer = [0.32, 0.72, 0, 1] as const;
        export const rgbaColor = [0.2, 0.5, 0.8, 1];
        export const rectPadding = [0.25, 0.5, 0.25, 0.5];
        export const modalSpring = {
          type: 'spring',
          stiffness: 340,
          damping: 26,
          mass: 1.0,
        };
        export const reanimatedCurve = Easing.bezier(0.45, 0, 0.55, 1);
        """.write(to: src.appendingPathComponent("curves.ts"), atomically: true, encoding: .utf8)

        try """
        import SwiftUI
        enum AppMotion {
            static let sheetCurve = Animation.timingCurve(0.28, 0.11, 0.32, 1.0, duration: 0.34)
            static let cardBounce = Animation.spring(duration: 0.42, bounce: 0.25)
            static let tactileSnap = Animation.spring(response: 0.30, dampingFraction: 0.82)
        }
        """.write(to: src.appendingPathComponent("AppMotion.swift"), atomically: true, encoding: .utf8)

        try """
        {
          "motion": {
            "silkInOut": {
              "$type": "cubicBezier",
              "$value": [0.65, 0, 0.35, 1]
            }
          }
        }
        """.write(to: src.appendingPathComponent("design.tokens.json"), atomically: true, encoding: .utf8)

        // Should be ignored (inside node_modules)
        try ":root { --ignored-ease: cubic-bezier(0.11, 0.22, 0.33, 0.44); }"
            .write(to: ignored.appendingPathComponent("index.css"), atomically: true, encoding: .utf8)

        let storeDir = try makeTempDir("store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: storeDir) }
        let store = PresetStore(fileURL: storeDir.appendingPathComponent("presets.json"))

        let report = try CodebaseMotionImporter.importDirectory(at: root, into: store, dryRun: false)
        let names = Set(report.imported.map(\.name))

        XCTAssertTrue(names.contains("Ease Out Expo"), "Found: \(names)")
        XCTAssertTrue(names.contains("Ease Snappy"), "Found: \(names)")
        XCTAssertTrue(names.contains("Ease Drawer"), "Found: \(names)")
        XCTAssertTrue(names.contains("Modal Spring"), "Found: \(names)")
        XCTAssertTrue(names.contains("Reanimated Curve"), "Found: \(names)")
        XCTAssertTrue(names.contains("Sheet Curve"), "Found: \(names)")
        XCTAssertTrue(names.contains("Card Bounce"), "Found: \(names)")
        XCTAssertTrue(names.contains("Tactile Snap"), "Found: \(names)")
        XCTAssertTrue(names.contains("Motion Silk In Out") || names.contains("Silk In Out"), "Found: \(names)")

        // Noise and ignored directories must not be imported
        XCTAssertFalse(names.contains("Rgba Color"))
        XCTAssertFalse(names.contains("Rect Padding"))
        XCTAssertFalse(names.contains("Ignored Ease"))
        XCTAssertFalse(names.contains("Linear"))

        // Easing curves stay modular (duration-free), springs carry settle duration
        let easeOutExpo = try XCTUnwrap(report.imported.first { $0.name == "Ease Out Expo" })
        XCTAssertEqual(easeOutExpo.model, .bezier)
        XCTAssertNil(easeOutExpo.durationMs)
        XCTAssertEqual(easeOutExpo.source, "src/motion/tokens.css:2")

        let modalSpring = try XCTUnwrap(report.imported.first { $0.name == "Modal Spring" })
        XCTAssertEqual(modalSpring.model, .spring)
        XCTAssertNotNil(modalSpring.durationMs)
        XCTAssertEqual(modalSpring.spring?.stiffness ?? 0, 340, accuracy: 0.1)
        XCTAssertEqual(modalSpring.spring?.damping ?? 0, 26, accuracy: 0.1)

        // Re-importing the exact same repo is 100% idempotent
        let second = try CodebaseMotionImporter.importDirectory(at: root, into: store, dryRun: false)
        XCTAssertEqual(second.imported.count, 0)
        XCTAssertEqual(second.skippedDuplicates, report.imported.count)
    }

    func testMCPImportFromCodebaseToolWorksAndSupportsDryRun() throws {
        let root = try makeTempDir("mcp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try ":root { --brand-ease: cubic-bezier(0.19, 1, 0.22, 1); }"
            .write(to: root.appendingPathComponent("motion.css"), atomically: true, encoding: .utf8)

        let storeDir = try makeTempDir("mcp-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: storeDir) }
        let presetStore = PresetStore(fileURL: storeDir.appendingPathComponent("presets.json"))
        let server = MCPServer(
            takeStore: TakeStore(directory: storeDir.appendingPathComponent("takes")),
            presetStore: presetStore,
            recipeStore: RecipeStore(fileURL: storeDir.appendingPathComponent("recipes.json")),
            recordHandler: { _, _ in throw NSError(domain: "test", code: 1) }
        )

        func callTool(id: Int, args: [String: Any]) throws -> String {
            let msg: [String: Any] = [
                "jsonrpc": "2.0",
                "id": id,
                "method": "tools/call",
                "params": [
                    "name": "import_from_codebase",
                    "arguments": args
                ]
            ]
            let data = try JSONSerialization.data(withJSONObject: msg)
            return try XCTUnwrap(server.handleMessageLine(String(decoding: data, as: UTF8.self)))
        }

        let dryResp = try callTool(id: 1, args: ["path": root.path, "dryRun": true])
        XCTAssertTrue(dryResp.contains("Brand Ease"))
        XCTAssertEqual(try presetStore.readUserPresets().count, 0)

        let realResp = try callTool(id: 2, args: ["path": root.path, "dryRun": false])
        XCTAssertTrue(realResp.contains("Brand Ease"))
        let saved = try presetStore.readUserPresets()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.name, "Brand Ease")
    }
}

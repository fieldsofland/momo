import Foundation
import XCTest
@testable import MomoCore

final class SettingsAndClipboardTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var url: URL { directory.appendingPathComponent("config.json") }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testDefaultsAndIndependentFallbacks() throws {
        XCTAssertEqual(MomoPreferences.load(from: url), MomoPreferences(deliveryMode: .autoPaste, copyFormat: .promptChip))
        try MomoConfig.update(["deliveryMode": "unknown", "copyFormat": "swiftUI"], at: url)
        XCTAssertEqual(MomoPreferences.load(from: url), MomoPreferences(copyFormat: .swiftUI))
        try MomoConfig.update(["deliveryMode": "copyOnly", "copyFormat": "invalid"], at: url)
        XCTAssertEqual(MomoPreferences.load(from: url), MomoPreferences(deliveryMode: .copyOnly))
    }

    func testEveryDeliveryAndFormatRoundTripsWithoutLosingOtherSettings() throws {
        let analysis = try XCTUnwrap(PresetStore.builtInPresets.first).toAnalysis()
        let outputs: [ClipboardCopyFormat: String] = [
            .promptChip: analysis.promptReference, .css: analysis.snippets.css, .swiftUI: analysis.snippets.swiftUI,
            .framerMotion: analysis.snippets.framerMotion, .reanimated: analysis.snippets.reanimated, .json: analysis.compactAgentJSON
        ]
        let existing = #"{"finish":"silver","anchor":"topLeft","hotkey":"left_option","future":{"enabled":true,"count":7}}"#
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(existing.utf8).write(to: url)
        for mode in OutputDeliveryMode.allCases {
            for format in ClipboardCopyFormat.allCases {
                let preferences = MomoPreferences(deliveryMode: mode, copyFormat: format)
                try preferences.save(to: url)
                let loaded = MomoPreferences.load(from: url)
                XCTAssertEqual(loaded, preferences)
                XCTAssertEqual(loaded.formattedOutput(for: analysis), outputs[format])
                XCTAssertFalse(loaded.formattedOutput(for: analysis).isEmpty)
            }
        }
        XCTAssertEqual(MomoConfig.string(for: "finish", at: url), "silver")
        XCTAssertEqual(MomoConfig.string(for: "anchor", at: url), "topLeft")
        XCTAssertEqual(MomoConfig.string(for: "hotkey", at: url), "left_option")
        let saved = MomoPreferences.load(from: url)
        try MomoConfig.update(["finish": "midnight"], at: url)
        XCTAssertEqual(MomoPreferences.load(from: url), saved)
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(values["future"] as? NSDictionary, ["enabled": true, "count": 7])
    }

    func testInvalidConfigIsNeverOverwritten() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for invalid in ["{", "[]"] {
            let original = Data(invalid.utf8)
            try original.write(to: url)
            XCTAssertThrowsError(try MomoPreferences().save(to: url))
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }
}

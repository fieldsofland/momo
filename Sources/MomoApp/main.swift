import Foundation
import AppKit
import MomoCore

enum OutputFormat: String {
    case json
    case css
    case framer
    case swiftui
    case reanimated
    case remotion
    case ae
}

enum CLIError: LocalizedError {
    case captureCancelled
    case subprocessFailed(String)

    var errorDescription: String? {
        switch self {
        case .captureCancelled:
            return "User cancelled motion capture"
        case .subprocessFailed(let msg):
            return msg
        }
    }
}

func printUsage() {
    let usage = """
    Momo — Trackpad Motion Capture HUD, CLI & Local MCP Server

    Usage:
      momo [hud] [--standby] [--context card|sheet|modal|list|canvas|path]
          Launch the floating Wispr-style corner trackpad HUD.
          Hold Right Option to capture (Push-to-Talk).
          Double-tap Right Option (or Right Option + Space) for Hands-Free Lock.

      momo record [--context card|sheet|modal|list|canvas|path] [--format json|css|framer|swiftui|reanimated|remotion|ae] [--time-scale 1.0]
          One-shot capture: pops up the corner HUD, outputs fitted motion data to stdout on Return.

      momo mcp
          Start the local stdio MCP server (record_motion, list_takes, get_take, analyze_motion,
          list_presets, add_preset, delete_preset).

      momo list
          List recent saved takes in ~/.momo/takes/.

      momo show <id>
          Print the saved JSON for a take ID.

      momo import <path> [--dry-run] [--json] [--max <n>]
          Scan a repository or folder for easing curves and spring presets and import them into Momo.

      momo collect [--dir ./dataset]
          Open the Dev Dataset Collector window to rapidly record labeled raw trackpad captures.

      momo harness [--dataset ./dataset] [--html <output.html>]
          Run the curve classification & smoothing harness (synthetic or against your real captured dataset).
    """
    FileHandle.standardError.write((usage + "\n").data(using: .utf8)!)
}

func parseOption(_ flag: String, in args: [String]) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

@MainActor
private final class MomoAppDelegate: NSObject, NSApplicationDelegate {
    private let onReopen: @MainActor () -> Void

    init(onReopen: @escaping @MainActor () -> Void) {
        self.onReopen = onReopen
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        onReopen()
        return true
    }
}

@MainActor
func runHUDApp(oneShot: Bool, startInStandby: Bool, context: StageContext, timeScale: Double, format: OutputFormat) -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    let state = MomoState(oneShot: oneShot, initialContext: context, startInStandby: startInStandby)
    _ = timeScale
    let controller = HUDController(state: state)
    let appDelegate = MomoAppDelegate {
        if state.phase == .standby {
            state.openMenu()
        }
    }
    app.delegate = appDelegate

    var exitCode: Int32 = 0
    var committedAnalysis: MotionAnalysis? = nil

    state.onCommit = { analysis in
        committedAnalysis = analysis
        controller.close()
        app.stop(nil)
    }

    state.onCancel = {
        exitCode = 1
        controller.close()
        app.stop(nil)
    }

    controller.show()
    withExtendedLifetime(appDelegate) {
        app.run()
    }

    if let analysis = committedAnalysis {
        let output: String
        switch format {
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = (try? encoder.encode(analysis)) ?? Data()
            output = String(data: data, encoding: .utf8) ?? "{}"
        case .css:
            output = analysis.snippets.css
        case .framer:
            output = analysis.snippets.framerMotion
        case .swiftui:
            output = analysis.snippets.swiftUI
        case .reanimated:
            output = analysis.snippets.reanimated
        case .remotion:
            output = analysis.snippets.remotion
        case .ae:
            output = analysis.snippets.afterEffects
        }
        print(output)
    }

    return exitCode
}

func runMCPMode(executablePath: String) {
    let server = MCPServer { context, timeScale in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = [
            "record",
            "--context", context.rawValue,
            "--format", "json",
            "--time-scale", String(format: "%.3f", timeScale)
        ]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errText = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if errText.isEmpty {
                throw CLIError.captureCancelled
            }
            throw CLIError.subprocessFailed(errText)
        }

        return try JSONDecoder().decode(MotionAnalysis.self, from: stdoutData)
    }

    server.runStdio()
}

@MainActor
func runCollectorApp(directory: URL) -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let controller = CollectorController(directory: directory)
    controller.show()
    app.run()
    return 0
}

// MARK: - Main Entrypoint

let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
let command = args.first ?? "hud"

switch command {
case "-h", "--help", "help":
    printUsage()
    exit(0)

case "mcp":
    let execPath = CommandLine.arguments[0]
    runMCPMode(executablePath: execPath)
    exit(0)

case "list":
    let takes = TakeStore().list(limit: 20)
    if takes.isEmpty {
        print("No saved takes yet. Run `momo` or `momo record` to capture one.")
    } else {
        for t in takes {
            print("\(t.id)  [\(t.detectedKind.displayTitle) / \(Int(round(t.timing.scaledDurationMs))) ms]  \(t.metrics.summary)")
        }
    }
    exit(0)

case "show":
    guard args.count >= 2 else {
        FileHandle.standardError.write("Missing take ID. Usage: momo show <id>\n".data(using: .utf8)!)
        exit(1)
    }
    do {
        let take = try TakeStore().load(id: args[1])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(take)
        print(String(data: data, encoding: .utf8) ?? "{}")
        exit(0)
    } catch {
        FileHandle.standardError.write("Could not load take \(args[1]): \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }

case "import":
    guard args.count >= 2 else {
        FileHandle.standardError.write("Missing path. Usage: momo import <directory-or-file> [--dry-run] [--json] [--max <n>]\n".data(using: .utf8)!)
        exit(1)
    }
    let rawPath = (args[1] as NSString).expandingTildeInPath
    let targetURL = URL(fileURLWithPath: rawPath)
    let dryRun = args.contains("--dry-run")
    let asJSON = args.contains("--json")
    let maxResults = parseOption("--max", in: args).flatMap(Int.init) ?? 40
    do {
        let report = try CodebaseMotionImporter.importDirectory(
            at: targetURL,
            into: PresetStore(),
            dryRun: dryRun,
            maxResults: maxResults
        )
        if asJSON {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(report)
            print(String(data: data, encoding: .utf8) ?? "{}")
        } else {
            print(report.summaryText)
            let rows = dryRun ? report.discovered : report.imported.map {
                DiscoveredMotionToken(
                    name: $0.name,
                    model: $0.model,
                    bezier: $0.bezier,
                    spring: $0.spring,
                    durationMs: $0.durationMs,
                    source: $0.source ?? "",
                    notes: $0.notes
                )
            }
            for item in rows {
                let spec: String
                if item.model == .spring, let s = item.spring {
                    spec = "spring(stiffness: \(Int(round(s.stiffness))), damping: \(Int(round(s.damping))), mass: \(String(format: "%.1f", s.mass)))"
                } else if let b = item.bezier {
                    spec = b.css
                } else {
                    spec = ""
                }
                print("  \(item.name)  \(spec)  [\(item.source)]")
            }
        }
        exit(0)
    } catch {
        FileHandle.standardError.write("Import failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }

case "collect":
    let dirPath = parseOption("--dir", in: args) ?? FileManager.default.currentDirectoryPath + "/dataset"
    let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
    let code = MainActor.assumeIsolated {
        runCollectorApp(directory: dirURL)
    }
    exit(code)

case "snapshot-ui":
    let outPath = parseOption("--out", in: args) ?? FileManager.default.currentDirectoryPath + "/ui-snapshots"
    let dsPath = parseOption("--dataset", in: args)
    let outURL = URL(fileURLWithPath: outPath, isDirectory: true)
    let dsURL = dsPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
    let specs = MainActor.assumeIsolated {
        UISnapshotHarness.renderAll(outputDirectory: outURL, datasetDirectory: dsURL)
    }
    for s in specs {
        print("Rendered \(s.filename) — \(s.title)")
    }
    exit(0)

case "harness":
    let results: [HarnessCaseResult]
    if let datasetPath = parseOption("--dataset", in: args) {
        results = GestureHarness.runDataset(directory: URL(fileURLWithPath: datasetPath, isDirectory: true))
    } else {
        results = GestureHarness.runAll()
    }
    var failed = 0
    for r in results {
        let tag = r.passed ? "PASS" : "FAIL"
        if !r.passed { failed += 1 }
        print("[\(tag)] \(r.name) -> \(r.actualKind.displayTitle)  \(r.analysis.promptReference)")
    }
    print("Summary: \(results.count - failed) / \(results.count) passing")
    if let jsonOut = parseOption("--json-out", in: args) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let analyses = results.map(\.analysis)
        if let data = try? encoder.encode(analyses) {
            try? data.write(to: URL(fileURLWithPath: jsonOut))
            print("Wrote analyzed JSON array to \(jsonOut)")
        }
    }
    if let htmlPath = parseOption("--html", in: args) {
        let html = GestureHarness.renderHTMLReport(results: results)
        try? html.write(toFile: htmlPath, atomically: true, encoding: .utf8)
        print("Wrote visual harness report to \(htmlPath)")
    }
    exit(failed == 0 ? 0 : 1)

case "record":
    let ctxStr = parseOption("--context", in: args)?.lowercased() ?? "card"
    let ctx = StageContext(rawValue: ctxStr) ?? .card
    let fmtStr = parseOption("--format", in: args)?.lowercased() ?? "json"
    let fmt = OutputFormat(rawValue: fmtStr) ?? .json
    let timeScale = parseOption("--time-scale", in: args).flatMap(Double.init) ?? 1.0
    let code = MainActor.assumeIsolated {
        runHUDApp(oneShot: true, startInStandby: false, context: ctx, timeScale: timeScale, format: fmt)
    }
    exit(code)

case "hud":
    let ctxStr = parseOption("--context", in: args)?.lowercased() ?? "card"
    let ctx = StageContext(rawValue: ctxStr) ?? .card
    let standby = !args.contains("--open")
    let timeScale = parseOption("--time-scale", in: args).flatMap(Double.init) ?? 1.0
    let code = MainActor.assumeIsolated {
        runHUDApp(oneShot: false, startInStandby: standby, context: ctx, timeScale: timeScale, format: .json)
    }
    exit(code)

default:
    // Allow flags directly without "hud" subcommand
    if command.hasPrefix("-") {
        let ctxStr = parseOption("--context", in: args)?.lowercased() ?? "card"
        let ctx = StageContext(rawValue: ctxStr) ?? .card
        let standby = !args.contains("--open")
        let code = MainActor.assumeIsolated {
            runHUDApp(oneShot: false, startInStandby: standby, context: ctx, timeScale: 1.0, format: .json)
        }
        exit(code)
    }
    printUsage()
    exit(1)
}

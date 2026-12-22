import Foundation
import AppKit
import MachO
import os
import MomoCore

enum OutputFormat: String, CaseIterable {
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

func writeStderr(_ message: String) {
    if let data = message.data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

func writeStdout(_ message: String) {
    if let data = message.data(using: .utf8) {
        FileHandle.standardOutput.write(data)
    }
}

func printUsage(to handle: FileHandle = .standardOutput) {
    let usage = """
    Momo — Trackpad Motion Capture HUD, CLI & Local MCP Server

    Usage:
      momo [hud] [--standby | --open] [--context card|sheet|modal|list|canvas|path] [--time-scale <n>]
          Launch the floating corner trackpad HUD (defaults to standby pill).
          Hold Control + ~ (⌃~) to capture (Push-to-Talk).
          Tap Control + ~ to toggle the Curves & Motion drawer.
          Trigger + Space for Hands-Free Lock; Esc to cancel and collapse.

      momo record [--context card|sheet|modal|list|canvas|path] [--format json|css|framer|swiftui|reanimated|remotion|ae] [--time-scale <n>]
          One-shot capture: opens the corner HUD and outputs fitted motion data to stdout on Return.

      momo list
          List recent saved takes in ~/.momo/takes/.

      momo show <id>
          Print the saved JSON for a take ID.

      momo import <path> [--dry-run] [--json] [--max <n>]
          Scan a repository or folder for easing curves and spring presets and import them into Momo.

      momo harness [--dataset ./dataset] [--html <output.html>] [--json-out <output.json>]
          Run the curve classification & smoothing harness (synthetic or against a captured dataset).

      momo collect [--dir ./dataset]
          Open the Dev Dataset Collector window to rapidly record labeled raw trackpad captures.

      momo snapshot-ui [--out ./ui-snapshots] [--dataset ./dataset]
          Render @2x Retina offscreen PNG snapshots of all Momo HUD states and motion previews.

      momo mcp
          Start the local stdio MCP server exposing 11 tools:
          record_motion, list_takes, get_take, analyze_motion,
          list_presets, add_preset, delete_preset,
          list_recipes, add_recipe, delete_recipe, import_from_codebase.
    """
    if let data = (usage + "\n").data(using: .utf8) {
        handle.write(data)
    }
}

func failCLI(_ message: String, showUsage: Bool = false) -> Never {
    writeStderr("Error: \(message)\n")
    if showUsage {
        writeStderr("\n")
        printUsage(to: .standardError)
    }
    exit(1)
}

struct ParsedArgs {
    var options: [String: String] = [:]
    var flags: Set<String> = []
    var positionals: [String] = []
}

func parseCLIArgs(
    _ tokens: [String],
    valueOptions: Set<String>,
    boolFlags: Set<String>,
    allowPositionals: Bool
) -> ParsedArgs {
    var parsed = ParsedArgs()
    var i = 0
    while i < tokens.count {
        let token = tokens[i]
        if valueOptions.contains(token) {
            guard i + 1 < tokens.count else {
                failCLI("Missing value for option \(token).")
            }
            let next = tokens[i + 1]
            if next.hasPrefix("-") && !next.isEmpty {
                // Reject consuming another flag as an option value (allow negative numbers only when not a flag)
                if Double(next) == nil {
                    failCLI("Missing value for option \(token) (found flag \(next)).")
                }
            }
            parsed.options[token] = next
            i += 2
        } else if boolFlags.contains(token) {
            parsed.flags.insert(token)
            i += 1
        } else if token.hasPrefix("-") {
            failCLI("Unknown option \(token).", showUsage: true)
        } else {
            guard allowPositionals else {
                failCLI("Unexpected argument \(token).", showUsage: true)
            }
            parsed.positionals.append(token)
            i += 1
        }
    }
    return parsed
}

func parseContext(_ raw: String?) -> StageContext? {
    guard let raw else { return nil }
    guard let ctx = StageContext(rawValue: raw.lowercased()) else {
        let allowed = StageContext.allCases.map(\.rawValue).joined(separator: ", ")
        failCLI("Invalid --context '\(raw)'. Expected one of: \(allowed).")
    }
    return ctx
}

func parseOutputFormat(_ raw: String?) -> OutputFormat {
    guard let raw else { return .json }
    guard let fmt = OutputFormat(rawValue: raw.lowercased()) else {
        let allowed = OutputFormat.allCases.map(\.rawValue).joined(separator: ", ")
        failCLI("Invalid --format '\(raw)'. Expected one of: \(allowed).")
    }
    return fmt
}

func parseTimeScale(_ raw: String?) -> Double {
    guard let raw else { return 1.0 }
    guard let value = Double(raw), value.isFinite, value > 0 else {
        failCLI("Invalid --time-scale '\(raw)'. Expected a finite number greater than 0.")
    }
    return value
}

func parseMaxResults(_ raw: String?) -> Int {
    guard let raw else { return 40 }
    guard let value = Int(raw), value > 0 else {
        failCLI("Invalid --max '\(raw)'. Expected an integer greater than 0.")
    }
    return value
}

func resolveSelfExecutableURL() -> URL {
    if let url = Bundle.main.executableURL {
        return url.resolvingSymlinksInPath()
    }
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    if size > 0 {
        var buffer = [CChar](repeating: 0, count: Int(size))
        if _NSGetExecutablePath(&buffer, &size) == 0 {
            let path = buffer.withUnsafeBufferPointer { ptr in
                String(cString: ptr.baseAddress!)
            }
            return URL(fileURLWithPath: path).resolvingSymlinksInPath()
        }
    }
    return URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
}

@MainActor
private func stopAppSynchronously(_ app: NSApplication) {
    app.stop(nil)
    if let event = NSEvent.otherEvent(
        with: .applicationDefined,
        location: .zero,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: 0,
        context: nil,
        subtype: 0,
        data1: 0,
        data2: 0
    ) {
        app.postEvent(event, atStart: true)
    }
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

/// Non-blocking per-user single-instance file lock so starting `momo` while the Login Item
/// HUD is already active exits cleanly instead of spawning a duplicate corner pill.
private final class SingleInstanceLock {
    enum AcquisitionResult {
        case acquired(SingleInstanceLock)
        case alreadyRunning
        case failed(String)
    }

    private let fd: Int32

    private init(fd: Int32) {
        self.fd = fd
    }

    static func acquireHUDLock() -> AcquisitionResult {
        let dir = MomoPaths.momoDirectory
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return .failed("Could not create \(dir.path): \(error.localizedDescription)")
        }
        let lockPath = dir.appendingPathComponent(".hud.lock").path
        let fd = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            return .failed("Could not open \(lockPath): \(String(cString: strerror(errno)))")
        }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let err = errno
            close(fd)
            if err == EWOULDBLOCK || err == EAGAIN {
                return .alreadyRunning
            }
            return .failed("Could not lock \(lockPath): \(String(cString: strerror(err)))")
        }
        return .acquired(SingleInstanceLock(fd: fd))
    }

    deinit {
        flock(fd, LOCK_UN)
        close(fd)
    }
}

@MainActor
func runHUDApp(oneShot: Bool, startInStandby: Bool, context: StageContext?, timeScale: Double, format: OutputFormat) -> Int32 {
    var instanceLock: SingleInstanceLock? = nil
    if !oneShot {
        switch SingleInstanceLock.acquireHUDLock() {
        case .acquired(let acquired):
            instanceLock = acquired
        case .alreadyRunning:
            writeStderr("Momo HUD is already running.\n")
            return 0
        case .failed(let message):
            writeStderr("Error: \(message)\n")
            return 1
        }
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    let state = MomoState(
        oneShot: oneShot,
        initialContext: context,
        timeScale: timeScale,
        startInStandby: startInStandby
    )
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
        stopAppSynchronously(app)
    }

    state.onCancel = {
        exitCode = 1
        controller.close()
        stopAppSynchronously(app)
    }

    controller.show()

    // Ensure SIGTERM/SIGINT (e.g. during upgrade, Ctrl+C, or launchctl bootout) cleanly runs
    // controller.close() even if a modal NSOpenPanel is open, then exits immediately with the
    // standard signal exit code (128 + sig) so one-shot callers never misread cancellation as 0.
    signal(SIGTERM, SIG_IGN)
    signal(SIGINT, SIG_IGN)
    let makeTermSource: (Int32) -> DispatchSourceSignal = { sig in
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        src.setEventHandler {
            controller.close()
            exit(128 + sig)
        }
        src.resume()
        return src
    }
    let sigtermSource = makeTermSource(SIGTERM)
    let sigintSource = makeTermSource(SIGINT)

    withExtendedLifetime((appDelegate, instanceLock, sigtermSource, sigintSource)) {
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

func runMCPMode(executableURL: URL) {
    final class DataBox: @unchecked Sendable {
        var data = Data()
    }

    let server = MCPServer { context, timeScale in
        let process = Process()
        process.executableURL = executableURL
        process.arguments = [
            "record",
            "--context", context.rawValue,
            "--format", "json",
            "--time-scale", String(timeScale)
        ]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        let childPID = process.processIdentifier

        // Synchronized 180s watchdog: send SIGTERM first, then escalate to SIGKILL after 2s if still running
        // so a wedged child main queue can never stall the MCP server indefinitely.
        let timedOutLock = OSAllocatedUnfairLock(initialState: false)
        let watchdogQueue = DispatchQueue(label: "com.fieldsofland.momo.mcp.watchdog", qos: .utility)
        let watchdog = DispatchSource.makeTimerSource(queue: watchdogQueue)
        watchdog.schedule(deadline: .now() + .seconds(180))
        watchdog.setEventHandler {
            guard process.isRunning else { return }
            timedOutLock.withLock { $0 = true }
            process.terminate()
            watchdogQueue.asyncAfter(deadline: .now() + .seconds(2)) {
                if process.isRunning && childPID > 0 {
                    kill(childPID, SIGKILL)
                }
            }
        }
        watchdog.resume()
        defer { watchdog.cancel() }

        // Drain stderr concurrently so a verbose child can never fill the 64KB pipe buffer and deadlock.
        let stderrBox = DataBox()
        let stderrGroup = DispatchGroup()
        stderrGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            stderrBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            stderrGroup.leave()
        }

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        stderrGroup.wait()
        process.waitUntilExit()
        watchdog.cancel()

        if timedOutLock.withLock({ $0 }) {
            throw CLIError.subprocessFailed("Motion capture timed out after 180 seconds")
        }

        guard process.terminationStatus == 0 else {
            let errText = String(data: stderrBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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

let args = Array(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") })
let command = args.first ?? "hud"
let subArgs = args.count > 1 ? Array(args.dropFirst()) : []

switch command {
case "-h", "--help", "help":
    printUsage(to: .standardOutput)
    exit(0)

case "mcp":
    _ = parseCLIArgs(subArgs, valueOptions: [], boolFlags: [], allowPositionals: false)
    runMCPMode(executableURL: resolveSelfExecutableURL())
    exit(0)

case "list":
    _ = parseCLIArgs(subArgs, valueOptions: [], boolFlags: [], allowPositionals: false)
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
    let parsed = parseCLIArgs(subArgs, valueOptions: [], boolFlags: [], allowPositionals: true)
    guard parsed.positionals.count == 1 else {
        failCLI("Usage: momo show <id>")
    }
    let takeId = parsed.positionals[0]
    do {
        let take = try TakeStore().load(id: takeId)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(take)
        print(String(data: data, encoding: .utf8) ?? "{}")
        exit(0)
    } catch {
        writeStderr("Could not load take \(takeId): \(error.localizedDescription)\n")
        exit(1)
    }

case "import":
    let parsed = parseCLIArgs(
        subArgs,
        valueOptions: ["--max"],
        boolFlags: ["--dry-run", "--json"],
        allowPositionals: true
    )
    guard parsed.positionals.count == 1 else {
        failCLI("Usage: momo import <directory-or-file> [--dry-run] [--json] [--max <n>]")
    }
    let rawPath = (parsed.positionals[0] as NSString).expandingTildeInPath
    let targetURL = URL(fileURLWithPath: rawPath)
    let dryRun = parsed.flags.contains("--dry-run")
    let asJSON = parsed.flags.contains("--json")
    let maxResults = parseMaxResults(parsed.options["--max"])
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
        writeStderr("Import failed: \(error.localizedDescription)\n")
        exit(1)
    }

case "collect":
    let parsed = parseCLIArgs(subArgs, valueOptions: ["--dir"], boolFlags: [], allowPositionals: false)
    let dirPath = parsed.options["--dir"] ?? FileManager.default.currentDirectoryPath + "/dataset"
    let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
    let code = MainActor.assumeIsolated {
        runCollectorApp(directory: dirURL)
    }
    exit(code)

case "snapshot-ui":
    let parsed = parseCLIArgs(subArgs, valueOptions: ["--out", "--dataset"], boolFlags: [], allowPositionals: false)
    let outPath = parsed.options["--out"] ?? FileManager.default.currentDirectoryPath + "/ui-snapshots"
    let dsPath = parsed.options["--dataset"]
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
    let parsed = parseCLIArgs(subArgs, valueOptions: ["--dataset", "--html", "--json-out"], boolFlags: [], allowPositionals: false)
    let results: [HarnessCaseResult]
    if let datasetPath = parsed.options["--dataset"] {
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
    if let jsonOut = parsed.options["--json-out"] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let analyses = results.map(\.analysis)
        if let data = try? encoder.encode(analyses) {
            try? data.write(to: URL(fileURLWithPath: jsonOut))
            print("Wrote analyzed JSON array to \(jsonOut)")
        }
    }
    if let htmlPath = parsed.options["--html"] {
        let html = GestureHarness.renderHTMLReport(results: results)
        try? html.write(toFile: htmlPath, atomically: true, encoding: .utf8)
        print("Wrote visual harness report to \(htmlPath)")
    }
    exit(failed == 0 ? 0 : 1)

case "record":
    let parsed = parseCLIArgs(
        subArgs,
        valueOptions: ["--context", "--format", "--time-scale"],
        boolFlags: [],
        allowPositionals: false
    )
    let ctx = parseContext(parsed.options["--context"])
    let fmt = parseOutputFormat(parsed.options["--format"])
    let timeScale = parseTimeScale(parsed.options["--time-scale"])
    let code = MainActor.assumeIsolated {
        runHUDApp(oneShot: true, startInStandby: false, context: ctx, timeScale: timeScale, format: fmt)
    }
    exit(code)

case "hud":
    let parsed = parseCLIArgs(
        subArgs,
        valueOptions: ["--context", "--time-scale"],
        boolFlags: ["--standby", "--open"],
        allowPositionals: false
    )
    let ctx = parseContext(parsed.options["--context"])
    let standby = !parsed.flags.contains("--open")
    let timeScale = parseTimeScale(parsed.options["--time-scale"])
    let code = MainActor.assumeIsolated {
        runHUDApp(oneShot: false, startInStandby: standby, context: ctx, timeScale: timeScale, format: .json)
    }
    exit(code)

default:
    // Allow known HUD flags directly without the "hud" subcommand; reject any unknown flags.
    if command.hasPrefix("-") {
        let parsed = parseCLIArgs(
            args,
            valueOptions: ["--context", "--time-scale"],
            boolFlags: ["--standby", "--open"],
            allowPositionals: false
        )
        let ctx = parseContext(parsed.options["--context"])
        let standby = !parsed.flags.contains("--open")
        let timeScale = parseTimeScale(parsed.options["--time-scale"])
        let code = MainActor.assumeIsolated {
            runHUDApp(oneShot: false, startInStandby: standby, context: ctx, timeScale: timeScale, format: .json)
        }
        exit(code)
    }
    failCLI("Unknown command '\(command)'.", showUsage: true)
}

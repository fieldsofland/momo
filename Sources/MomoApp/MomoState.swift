import Foundation
import AppKit
import SwiftUI
import MomoCore

public enum MenuPage: String, Equatable, CaseIterable {
    case curves = "Curves"
    case motions = "Motion"
}

public enum HUDPhase: Equatable {
    case standby       // Tiny anodized pill waiting in the corner (~0% idle CPU)
    case armed         // Pure MacBook trackpad ready for finger touch
    case recording     // Live capture on trackpad glass
    case confirmed     // Brief clean replay + "Pasted" confirmation (Space to Redo, auto-collapses after push-to-talk)
    case menu          // Clean Curves & Motions paged drawer (opened via tap hotkey or clicking pill)
    case editor        // Easing & Spring curve editor (opened from the Curves page)
    case recipeEditor  // Motion Recipe editor (opened from the Motions page)
    case settings      // Settings panel (Delivery, Format, Finish, Trigger, Permissions)
}

public enum MotionCurves {
    /// Named easing curves (no springs in UI chrome)
    public static func dease(duration: Double) -> Animation {
        Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: duration)
    }
    public static let morphSpring = dease(duration: 0.30)
    public static let hoverSpring = dease(duration: 0.18)
    public static let contentReveal = dease(duration: 0.18)
    public static let contentExit = Animation.timingCurve(0.4, 0.0, 1.0, 1.0, duration: 0.10)
    public static let keycapPress = dease(duration: 0.065)
    public static let keycapRelease = dease(duration: 0.14)
    public static let keycapHover = dease(duration: 0.10)
    public static let tactilePress = dease(duration: 0.12)
}

public struct RecordedTake: Identifiable {
    public let id: String
    public let index: Int
    public let frames: [TrackpadFrame]
    public var analysis: MotionAnalysis
    public let isPreset: Bool
}

@MainActor
public final class MomoState: ObservableObject {
    @Published public var phase: HUDPhase = .armed
    @Published public var isHandsFreeLocked: Bool = false
    @Published public var isPushToTalkHeld: Bool = false
    @Published public var isAccessibilityGranted: Bool = HotkeyAndGestureGuard.isAccessibilityGranted
    @Published public var isHardwareTrackpadActive: Bool = false
    @Published public var hotkeyChoice: HotkeyChoice = HotkeyChoice.loadSaved()
    @Published public var finish: MacBookFinish = MacBookFinish.detectDefault()
    @Published public var anchor: ScreenAnchor = ScreenAnchor.loadSaved()
    @Published public var preferences = MomoPreferences.load()
    @Published public var isHoveringPill: Bool = false
    @Published public var isImportingCodebase: Bool = false
    @Published public var codebaseImportStatus: String = ""

    public var visibleCardSize: CGSize {
        switch phase {
        case .standby:
            if !copyFeedbackLabel.isEmpty {
                return CGSize(width: 98, height: 28)
            }
            return CGSize(width: isHoveringPill ? 74 : 44, height: 28)
        case .armed, .recording, .confirmed:
            return CGSize(width: 356, height: 234)
        case .menu:
            return CGSize(width: 272, height: 326)
        case .editor:
            return CGSize(width: 356, height: 336)
        case .recipeEditor:
            return CGSize(width: 356, height: 274)
        case .settings:
            return CGSize(width: 288, height: 356)
        }
    }

    public func setAnchor(_ newAnchor: ScreenAnchor) {
        anchor = newAnchor
        newAnchor.save()
    }

    // Live capture state
    @Published public var activeTouches: [TouchSample] = []
    @Published public var liveTrails: [Int: [TouchSample]] = [:]
    @Published public var liveElapsedMs: Double = 0
    @Published public var waitingForFingerLift: Bool = false
    /// Non-zero (3, 2, 1) during the pre-record countdown after clicking Redo or Draw, so the user can reposition their hand.
    @Published public var countdownStep: Int = 0
    @Published public var countdownProgress: Double = 0
    @Published public var savedCurrentTake: Bool = false

    // Latest analysis, presets & motion recipes
    @Published public var lastTake: RecordedTake? = nil
    @Published public var menuPage: MenuPage = .curves {
        didSet {
            if !isSwipingMenuPage {
                menuPageProgress = menuPage == .motions ? 1.0 : 0.0
            }
        }
    }
    /// Continuous 0...1 gesture-driven page position (0 = Curves, 1 = Motion; allows slight rubber-banding outside [0, 1]).
    @Published public var menuPageProgress: Double = 0.0
    @Published public var isSwipingMenuPage: Bool = false
    @Published public var presets: [MotionPreset]
    @Published public var activePresetId: String? = nil
    @Published public var hoveredPresetId: String? = nil
    @Published public var recipes: [MotionRecipe]
    @Published public var activeRecipeId: String? = nil
    @Published public var hoveredRecipeId: String? = nil
    @Published public var previewedRecipeId: String? = nil
    @Published public var isPreviewingRecipe: Bool = false
    @Published public var forcedRecipePreviewPhase: Double? = nil
    private var recipeHoverIntentTask: Task<Void, Never>? = nil
    @Published public var statusLine: String = ""
    @Published public var didAutoPaste: Bool = false

    // Replay, light-sweep & animated FactMachine checkmark clocks (0..1)
    @Published public var replayProgress: Double = 0
    @Published public var refineMorphProgress: Double = 0
    @Published public var specimenRevealProgress: Double = 0
    @Published public var copyFeedbackProgress: Double = 0
    @Published public var copyFeedbackLabel = ""
    @Published public var copiedPresetId: String?
    @Published public var copiedRecipeId: String?
    private var feedbackTask: Task<Void, Never>?

    public let isOneShotCapture: Bool
    public let initialContext: StageContext?
    public let timeScale: Double
    public var onCommit: ((MotionAnalysis) -> Void)?
    var onDeliverOutput: ((MotionAnalysis, OutputDeliveryMode) -> OutputDeliveryMode?)?
    var onDeliverRecipe: ((MotionRecipe, OutputDeliveryMode) -> OutputDeliveryMode?)?
    public var onHotkeyChanged: ((HotkeyChoice) -> Void)?
    public var onCancel: (() -> Void)?
    public var onSuppressionChanged: ((Bool) -> Void)?

    /// Working copies behind the curve & motion recipe editors
    public let editor = CurveEditorModel()
    public let recipeEditor = MotionRecipeEditorModel()

    private let capture = TrackpadCapture()
    private let presetStore: PresetStore
    private let recipeStore: RecipeStore
    private var presetWatcher: PresetFileWatcher? = nil
    private var recipeWatcher: PresetFileWatcher? = nil
    private var currentTakeFrames: [TrackpadFrame] = []
    private var recordingStartMs: Double? = nil
    private var hadAnyTouchesInTake: Bool = false
    private var latestTouchesWereEmpty: Bool = true
    private var armedReadyWallTime: TimeInterval = 0
    private var triggeredViaPushToTalk: Bool = false
    private var finishTimer: Timer? = nil
    private var replayTimer: Timer? = nil
    private var autoCollapseTask: Task<Void, Never>? = nil
    private var menuIdleTask: Task<Void, Never>? = nil
    private var countdownTask: Task<Void, Never>? = nil
    private var replayEpoch: TimeInterval = ProcessInfo.processInfo.systemUptime
    public let menuIdleTimeoutSeconds: TimeInterval = 30.0

    public var currentAnalysis: MotionAnalysis? {
        lastTake?.analysis
    }

    public init(
        oneShot: Bool,
        initialContext: StageContext? = nil,
        timeScale: Double = 1.0,
        startInStandby: Bool = false,
        presetStore: PresetStore = PresetStore(),
        recipeStore: RecipeStore = RecipeStore(),
        preloadedPresets: [MotionPreset]? = nil,
        preloadedRecipes: [MotionRecipe]? = nil
    ) {
        self.isOneShotCapture = oneShot
        self.initialContext = initialContext
        self.timeScale = (timeScale.isFinite && timeScale > 0) ? timeScale : 1.0
        self.presetStore = presetStore
        self.recipeStore = recipeStore
        self.presets = preloadedPresets ?? presetStore.allPresets()
        self.recipes = preloadedRecipes ?? recipeStore.allRecipes()
        self.phase = startInStandby ? .standby : .armed

        capture.onFrame = { [weak self] frame in
            Task { @MainActor [weak self] in
                self?.ingestFrame(frame)
            }
        }
    }

    public func startHardwareCapture() {
        // Presets and recipes saved by an MCP agent or another process show up without reopening the drawer
        let watcher = PresetFileWatcher(fileURL: presetStore.fileURL) { [weak self] in
            MainActor.assumeIsolated { self?.reloadPresets() }
        }
        watcher.start()
        presetWatcher = watcher
        let rWatcher = PresetFileWatcher(fileURL: recipeStore.fileURL) { [weak self] in
            MainActor.assumeIsolated { self?.reloadRecipes() }
        }
        rWatcher.start()
        recipeWatcher = rWatcher
        reloadPresets()
        reloadRecipes()
        syncHardwareAndTimersForPhase()
        updateSystemSuppression()
    }

    public func stopHardwareCapture() {
        clearCopyFeedback()
        recipeHoverIntentTask?.cancel()
        recipeHoverIntentTask = nil
        menuIdleTask?.cancel()
        menuIdleTask = nil
        countdownTask?.cancel()
        countdownTask = nil
        autoCollapseTask?.cancel()
        finishTimer?.invalidate()
        finishTimer = nil
        stopReplayClock()
        editor.stopPreview()
        presetWatcher?.stop()
        presetWatcher = nil
        recipeWatcher?.stop()
        recipeWatcher = nil
        capture.stop()
        isHardwareTrackpadActive = false
        onSuppressionChanged?(false)
    }

    public func refreshAccessibilityStatus() {
        let trusted = HotkeyAndGestureGuard.isAccessibilityGranted
        if isAccessibilityGranted != trusted {
            isAccessibilityGranted = trusted
        }
    }

    public func restartHardwareCaptureIfActive() {
        guard (phase == .armed && countdownStep == 0) || phase == .recording else { return }
        capture.stop()
        isHardwareTrackpadActive = capture.start()
    }

    public func selectFinish(_ newFinish: MacBookFinish) {
        finish = newFinish
        newFinish.save()
    }

    public func selectHotkey(_ choice: HotkeyChoice) {
        hotkeyChoice = choice
        onHotkeyChanged?(choice)
    }

    // MARK: - Trigger, Menu & Lock Controls

    /// Hold hotkey opens Draw hands-free so you can release the keyboard and perform 1- or multi-finger gestures.
    public func beginPushToTalk() {
        autoCollapseTask?.cancel()
        menuIdleTask?.cancel()
        countdownTask?.cancel()
        isPushToTalkHeld = true
        isHandsFreeLocked = true
        triggeredViaPushToTalk = true
        armForNewTake(requireCleanRelease: false)
    }

    public func endPushToTalk() {
        isPushToTalkHeld = false
        // If the user already drew while holding the key, finalize into Review immediately on release;
        // otherwise stay calmly armed so both hands are free for multi-finger trackpad gestures.
        if phase == .recording && hadAnyTouchesInTake {
            finalizeCurrentTake()
        }
    }

    public func openSettings() {
        clearCopyFeedback()
        menuIdleTask?.cancel()
        countdownTask?.cancel()
        countdownStep = 0
        refreshAccessibilityStatus()
        phase = .settings
        syncHardwareAndTimersForPhase()
        updateSystemSuppression()
    }

    public func openMenu() {
        clearCopyFeedback()
        autoCollapseTask?.cancel()
        countdownTask?.cancel()
        countdownStep = 0
        finishTimer?.invalidate()
        finishTimer = nil
        isHandsFreeLocked = false
        isPushToTalkHeld = false
        clearMenuHoverState()
        reloadPresets()
        reloadRecipes()
        phase = .menu
        syncHardwareAndTimersForPhase()
        updateSystemSuppression()
        touchMenuActivity()
    }

    /// Reset the 30-second inactivity timer whenever the user interacts with Curves or Motion.
    public func touchMenuActivity() {
        menuIdleTask?.cancel()
        guard phase == .menu, !isOneShotCapture else { return }
        let timeoutNs = UInt64(menuIdleTimeoutSeconds * 1_000_000_000)
        menuIdleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNs)
            guard !Task.isCancelled, let self, self.phase == .menu else { return }
            self.enterStandby()
        }
    }

    public func setMenuPage(_ page: MenuPage) {
        isSwipingMenuPage = false
        let target = page == .motions ? 1.0 : 0.0
        if menuPage != page {
            hoveredPresetId = nil
            setHoveredRecipe(nil)
            menuPage = page
        }
        menuPageProgress = target
        touchMenuActivity()
    }

    public func updateInteractiveMenuSwipe(progress: Double) {
        if !isSwipingMenuPage {
            isSwipingMenuPage = true
            hoveredPresetId = nil
            setHoveredRecipe(nil)
        }
        menuPageProgress = progress
        let nearest: MenuPage = progress >= 0.5 ? .motions : .curves
        if menuPage != nearest {
            menuPage = nearest
        }
        touchMenuActivity()
    }

    public func finishInteractiveMenuSwipe(to page: MenuPage, duration: Double = 0.24) {
        isSwipingMenuPage = false
        let target = page == .motions ? 1.0 : 0.0
        withAnimation(MotionCurves.dease(duration: duration)) {
            menuPage = page
            menuPageProgress = target
        }
        touchMenuActivity()
    }

    /// Hover-intent debounce so skimming quickly across Motion rows never triggers janky preview restarts.
    /// Row highlight updates immediately; the preview stage switches and animates only once the cursor settles.
    public func setHoveredRecipe(_ id: String?) {
        hoveredRecipeId = id
        if id != nil { touchMenuActivity() }
        recipeHoverIntentTask?.cancel()
        recipeHoverIntentTask = nil

        if let id {
            // If we are already settled on this exact recipe, resume gently after a short beat;
            // when switching to a different row, wait 180 ms so rapid fly-bys stay completely calm.
            let delayNs: UInt64 = (previewedRecipeId == id && isPreviewingRecipe) ? 0 : 180_000_000
            recipeHoverIntentTask = Task { @MainActor [weak self] in
                if delayNs > 0 {
                    try? await Task.sleep(nanoseconds: delayNs)
                }
                guard !Task.isCancelled, let self, self.hoveredRecipeId == id else { return }
                self.previewedRecipeId = id
                self.isPreviewingRecipe = true
            }
        } else {
            // Short grace window so crossing the 1 pt gap between two rows doesn't flicker the preview off.
            recipeHoverIntentTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled, let self, self.hoveredRecipeId == nil else { return }
                self.isPreviewingRecipe = false
            }
        }
    }

    public func setHandsFreeLock(_ locked: Bool) {
        autoCollapseTask?.cancel()
        isHandsFreeLocked = locked
        if locked {
            triggeredViaPushToTalk = true
            armForNewTake(requireCleanRelease: true)
        } else {
            if phase == .recording && hadAnyTouchesInTake {
                finalizeCurrentTake()
            } else {
                phase = isOneShotCapture ? .armed : .standby
                syncHardwareAndTimersForPhase()
                updateSystemSuppression()
            }
        }
    }

    public func armForNewTake(requireCleanRelease: Bool = true) {
        clearCopyFeedback()
        autoCollapseTask?.cancel()
        menuIdleTask?.cancel()
        countdownTask?.cancel()
        countdownStep = 0
        countdownProgress = 0
        savedCurrentTake = false
        finishTimer?.invalidate()
        finishTimer = nil
        currentTakeFrames.removeAll(keepingCapacity: true)
        activeTouches = []
        liveTrails = [:]
        activePresetId = nil
        recordingStartMs = nil
        hadAnyTouchesInTake = false
        liveElapsedMs = 0
        didAutoPaste = false

        waitingForFingerLift = requireCleanRelease && !latestTouchesWereEmpty
        armedReadyWallTime = ProcessInfo.processInfo.systemUptime + (requireCleanRelease ? 0.14 : 0.02)

        phase = .armed
        syncHardwareAndTimersForPhase()
        updateSystemSuppression()
    }

    /// Arm Draw after a crisp 3-2-1 countdown so clicking Redo or Draw gives time to lift off the button and get set.
    public func armWithCountdown(steps: Int = 3, stepDuration: TimeInterval = 0.45) {
        clearCopyFeedback()
        autoCollapseTask?.cancel()
        menuIdleTask?.cancel()
        countdownTask?.cancel()
        finishTimer?.invalidate()
        finishTimer = nil

        currentTakeFrames.removeAll(keepingCapacity: true)
        activeTouches = []
        liveTrails = [:]
        activePresetId = nil
        recordingStartMs = nil
        hadAnyTouchesInTake = false
        liveElapsedMs = 0
        didAutoPaste = false
        savedCurrentTake = false
        isHandsFreeLocked = true
        triggeredViaPushToTalk = false

        countdownStep = max(1, steps)
        countdownProgress = 0
        phase = .armed
        syncHardwareAndTimersForPhase()
        updateSystemSuppression()

        let totalSec = Double(max(1, steps)) * stepDuration
        let start = ProcessInfo.processInfo.systemUptime
        countdownTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.phase == .armed {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                if elapsed >= totalSec {
                    self.countdownStep = 0
                    self.countdownProgress = 1
                    self.waitingForFingerLift = !self.latestTouchesWereEmpty
                    self.armedReadyWallTime = ProcessInfo.processInfo.systemUptime + 0.06
                    self.syncHardwareAndTimersForPhase()
                    self.updateSystemSuppression()
                    return
                }
                let remainingSteps = max(1, steps - Int(elapsed / stepDuration))
                let stepFrac = (elapsed.truncatingRemainder(dividingBy: stepDuration)) / stepDuration
                self.countdownStep = remainingSteps
                self.countdownProgress = stepFrac
                try? await Task.sleep(for: .seconds(1.0 / 60.0))
            }
        }
    }

    public func handleEscape() {
        if phase == .editor {
            closeEditor()
            return
        }
        if phase == .recipeEditor {
            closeRecipeEditor()
            return
        }
        autoCollapseTask?.cancel()
        isHandsFreeLocked = false
        isPushToTalkHeld = false
        finishTimer?.invalidate()
        finishTimer = nil
        onSuppressionChanged?(false)

        if isOneShotCapture {
            onCancel?()
        } else {
            enterStandby()
        }
    }

    public func enterStandby() {
        autoCollapseTask?.cancel()
        menuIdleTask?.cancel()
        countdownTask?.cancel()
        countdownStep = 0
        isHandsFreeLocked = false
        isPushToTalkHeld = false
        finishTimer?.invalidate()
        finishTimer = nil
        if phase != .standby && !copyFeedbackLabel.isEmpty {
            // Carry the current frame into the pill without drawing the check a second time.
            runCopyFeedback(remaining: 0.70)
        }
        phase = .standby
        syncHardwareAndTimersForPhase()
        updateSystemSuppression()
    }

    // MARK: - Pointer Fallback Inside Trackpad

    public func injectPointerDrag(normalizedPoint: CGPoint, isEnded: Bool) {
        if phase == .standby || phase == .confirmed || phase == .menu || phase == .settings {
            triggeredViaPushToTalk = false
            armForNewTake(requireCleanRelease: false)
        }
        waitingForFingerLift = false
        armedReadyWallTime = 0
        if isEnded {
            capture.injectSyntheticFrame(touches: [])
        } else {
            let sample = TouchSample(
                id: 999,
                tMs: ProcessInfo.processInfo.systemUptime * 1000.0,
                x: Double(normalizedPoint.x),
                y: Double(normalizedPoint.y),
                vx: 0,
                vy: 0,
                size: 1.0,
                state: 5
            )
            capture.injectSyntheticFrame(touches: [sample])
        }
    }

    // MARK: - Presets

    public func pickAndPastePreset(_ preset: MotionPreset) {
        autoCollapseTask?.cancel()
        finishTimer?.invalidate()
        finishTimer = nil

        let analysis = preset.toAnalysis(context: initialContext ?? .card)
        lastTake = RecordedTake(id: preset.id, index: (lastTake?.index ?? 0) + 1, frames: [], analysis: analysis, isPreset: true)
        activePresetId = preset.id

        if isOneShotCapture {
            onSuppressionChanged?(false)
            onCommit?(analysis)
            return
        }

        deliver(analysis, presetId: preset.id)
    }

    public func saveLastTakeAsPreset() {
        guard let take = lastTake, !take.isPreset else { return }
        let analysis = take.analysis
        let familyLabel = primaryLabel(for: analysis)
        let name = PresetStore.uniqueName(base: familyLabel, existing: presetStore.allPresets())
        let isSpring = analysis.selectedModel == .spring
        let preset = MotionPreset(
            id: "preset_\(analysis.id)",
            name: name,
            family: familyLabel,
            model: isSpring ? .spring : .bezier,
            durationMs: isSpring ? round(analysis.timing.scaledDurationMs) : nil,
            bezier: analysis.fits.bezier,
            spring: analysis.fits.spring,
            isBuiltIn: false
        )
        try? presetStore.saveUserPreset(preset)
        reloadPresets()
        savedCurrentTake = true
        statusLine = "Saved \(name)"
        if phase == .confirmed && !isOneShotCapture {
            autoCollapseTask?.cancel()
            autoCollapseTask = nil
            clearCopyFeedback()
            copyFeedbackLabel = "Saved"
            runCopyFeedback(remaining: 0.65, collapseFromConfirmed: true)
        }
    }

    public func deleteUserPreset(_ preset: MotionPreset) {
        guard !preset.isBuiltIn else { return }
        try? presetStore.deleteUserPreset(id: preset.id)
        reloadPresets()
    }

    /// Pick up presets saved by the editor, an MCP agent, or a hand edit.
    public func reloadPresets() {
        // Keep the current list if the file is caught mid-edit or malformed
        guard let custom = try? presetStore.readUserPresets() else { return }
        let latest = PresetStore.builtInPresets + custom
        guard latest != presets else { return }
        presets = latest
        editor.updateExistingPresets(latest)
    }

    public func importFromCodebasePanel() {
        guard !isImportingCodebase else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Curves from Codebase"
        panel.message = "Choose a repository or folder to scan for easing curves and springs."
        panel.prompt = "Import"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.level = .statusBar

        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()
        guard response == .OK, let url = panel.url else { return }

        isImportingCodebase = true
        codebaseImportStatus = "Scanning \(url.lastPathComponent)..."
        let store = presetStore

        Task.detached(priority: .userInitiated) {
            do {
                let report = try CodebaseMotionImporter.importDirectory(at: url, into: store, dryRun: false)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isImportingCodebase = false
                    self.reloadPresets()
                    self.codebaseImportStatus = report.summaryText
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isImportingCodebase = false
                    self.codebaseImportStatus = "Import failed: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Curve Editor

    /// Open the editor for a custom preset, or for a new one when `preset` is nil.
    public func openEditor(_ preset: MotionPreset? = nil) {
        guard preset?.isBuiltIn != true else { return }
        autoCollapseTask?.cancel()
        finishTimer?.invalidate()
        finishTimer = nil
        isHandsFreeLocked = false
        isPushToTalkHeld = false
        hoveredPresetId = nil
        editor.begin(editing: preset, existing: presets)
        phase = .editor
        syncHardwareAndTimersForPhase()
        updateSystemSuppression()
    }

    public func closeEditor() {
        openMenu()
    }

    public func saveEditor() {
        // Commit whatever is still being typed before reading the values
        NSApp.keyWindow?.makeFirstResponder(nil)
        guard editor.canSave else { return }
        do {
            let saved = try presetStore.upsert(editor.makePreset()).preset
            openMenu()
            menuPage = .curves
            activePresetId = saved.id
            hoveredPresetId = saved.id
        } catch {
            editor.saveError = error.localizedDescription
        }
    }

    // MARK: - Motion Recipes (Motions Page)

    public func reloadRecipes() {
        guard let latest = try? recipeStore.readRecipes() else { return }
        guard latest != recipes else { return }
        recipes = latest
    }

    public func pickAndPasteRecipe(_ recipe: MotionRecipe) {
        autoCollapseTask?.cancel()
        finishTimer?.invalidate()
        finishTimer = nil
        activeRecipeId = recipe.id
        deliverRecipe(recipe)
    }

    public func deleteRecipe(_ recipe: MotionRecipe) {
        try? recipeStore.delete(id: recipe.id)
        reloadRecipes()
    }

    public func openRecipeEditor(_ recipe: MotionRecipe? = nil) {
        autoCollapseTask?.cancel()
        finishTimer?.invalidate()
        finishTimer = nil
        isHandsFreeLocked = false
        isPushToTalkHeld = false
        recipeHoverIntentTask?.cancel()
        recipeHoverIntentTask = nil
        hoveredRecipeId = nil
        isPreviewingRecipe = false
        recipeEditor.begin(editing: recipe, availableCurves: presets)
        phase = .recipeEditor
        syncHardwareAndTimersForPhase()
        updateSystemSuppression()
    }

    public func closeRecipeEditor() {
        openMenu()
        menuPage = .motions
    }

    public func saveRecipeEditor() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        guard recipeEditor.canSave else { return }
        do {
            let saved = try recipeStore.upsert(recipeEditor.makeRecipe()).recipe
            reloadRecipes()
            openMenu()
            menuPage = .motions
            activeRecipeId = saved.id
            hoveredRecipeId = saved.id
        } catch {
            recipeEditor.saveError = error.localizedDescription
        }
    }

    // MARK: - Frame Ingestion

    private func ingestFrame(_ frame: TrackpadFrame) {
        latestTouchesWereEmpty = frame.touches.isEmpty
        guard (phase == .armed && countdownStep == 0) || phase == .recording else { return }

        if phase == .armed && waitingForFingerLift {
            if frame.touches.isEmpty {
                waitingForFingerLift = false
                armedReadyWallTime = ProcessInfo.processInfo.systemUptime + 0.12
            }
            return
        }

        if phase == .armed && ProcessInfo.processInfo.systemUptime < armedReadyWallTime {
            return
        }

        if !frame.touches.isEmpty {
            finishTimer?.invalidate()
            finishTimer = nil

            if recordingStartMs == nil {
                recordingStartMs = frame.tMs
                phase = .recording
            }
            hadAnyTouchesInTake = true

            let t0 = recordingStartMs ?? frame.tMs
            let relMs = max(0.0, frame.tMs - t0)
            let relTouches = frame.touches.map { t in
                TouchSample(
                    id: t.id,
                    tMs: relMs,
                    x: t.x,
                    y: t.y,
                    vx: t.vx,
                    vy: t.vy,
                    size: t.size,
                    state: t.state
                )
            }
            currentTakeFrames.append(TrackpadFrame(tMs: relMs, touches: relTouches, padAspectRatio: frame.padAspectRatio))
            activeTouches = relTouches
            liveElapsedMs = relMs

            var updatedTrails = liveTrails
            for t in relTouches {
                var arr = updatedTrails[t.id] ?? []
                arr.append(t)
                if arr.count > 1200 { arr.removeFirst(arr.count - 1200) }
                updatedTrails[t.id] = arr
            }
            liveTrails = updatedTrails
        } else {
            activeTouches = []
            guard phase == .recording, hadAnyTouchesInTake else { return }

            if !isPushToTalkHeld {
                let graceSec = 0.28
                scheduleAutoFinalize(after: graceSec)
            }
        }
    }

    private func scheduleAutoFinalize(after seconds: TimeInterval) {
        finishTimer?.invalidate()
        finishTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                if self.phase == .recording && self.hadAnyTouchesInTake {
                    self.finalizeCurrentTake()
                }
            }
        }
    }

    public func finalizeCurrentTake() {
        finishTimer?.invalidate()
        finishTimer = nil

        let frames = currentTakeFrames
        let firstMs = frames.first?.tMs ?? 0
        let lastMs = frames.last?.tMs ?? 0
        let spanMs = lastMs - firstMs
        let tracks = SignalProcessor.extractTracks(from: frames)
        let maxTravel = tracks.map { tr -> Double in
            guard let a = tr.samples.first, let b = tr.samples.last else { return 0 }
            var total = 0.0
            for i in 1..<tr.samples.count {
                total += hypot(tr.samples[i].x - tr.samples[i - 1].x, tr.samples[i].y - tr.samples[i - 1].y)
            }
            return max(total, hypot(b.x - a.x, b.y - a.y))
        }.max() ?? 0.0

        let isIntentional = (frames.count >= 6 && spanMs >= 45 && maxTravel >= 0.028) || (tracks.count >= 2 && frames.count >= 5)
        guard isIntentional,
              let analysis = MotionAnalyzer.analyze(frames: frames, preferredContext: initialContext, timeScale: timeScale) else {
            currentTakeFrames.removeAll(keepingCapacity: true)
            liveTrails = [:]
            activeTouches = []
            recordingStartMs = nil
            hadAnyTouchesInTake = false
            liveElapsedMs = 0
            phase = .armed
            syncHardwareAndTimersForPhase()
            updateSystemSuppression()
            return
        }

        let nextIdx = (lastTake?.index ?? 0) + 1
        lastTake = RecordedTake(id: analysis.id, index: nextIdx, frames: frames, analysis: analysis, isPreset: false)
        activePresetId = nil
        isHandsFreeLocked = false

        Task.detached(priority: .utility) {
            _ = try? TakeStore().save(analysis)
        }

        phase = .confirmed
        resetReplayClock()
        syncHardwareAndTimersForPhase()
        updateSystemSuppression()
        // Stay open in Review so the user can inspect what Momo detected, Redo with a countdown, Save, or Copy when ready.
    }

    public func commitTake() {
        guard let analysis = currentAnalysis else { return }
        if isOneShotCapture {
            onSuppressionChanged?(false)
            onCommit?(analysis)
        } else {
            deliver(analysis)
            autoCollapseTask?.cancel()
            autoCollapseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 560_000_000)
                guard !Task.isCancelled, let self, self.phase == .confirmed else { return }
                self.enterStandby()
            }
        }
    }

    public func primaryLabel(for analysis: MotionAnalysis) -> String {
        switch analysis.detectedKind {
        case .easing:
            return analysis.fits.bezier.family
        case .spring:
            return "Spring"
        case .bounce:
            return "Bounce"
        case .path:
            return "Position Path"
        case .scale:
            return "Scale"
        case .rotation:
            return "Rotation"
        case .transform:
            return "Pinch & Rotate"
        case .multi:
            return "Multi-Object"
        }
    }

    // MARK: - Output Feedback

    private func deliver(_ analysis: MotionAnalysis, allowPaste: Bool = true, presetId: String? = nil) {
        clearCopyFeedback()
        let mode = allowPaste ? preferences.deliveryMode : .copyOnly
        guard let result = onDeliverOutput?(analysis, mode) else {
            statusLine = "Couldn’t copy motion"
            return
        }
        didAutoPaste = result == .autoPaste
        copyFeedbackLabel = didAutoPaste ? "Pasted" : "Copied"
        copiedPresetId = presetId
        let preset = presetId.flatMap { id in presets.first(where: { $0.id == id }) }
        if let preset, preset.isDurationFree {
            statusLine = "\(preset.name) / \(copyFeedbackLabel)"
        } else {
            statusLine = "\(primaryLabel(for: analysis)) / \(Int(round(analysis.timing.scaledDurationMs))) ms / \(copyFeedbackLabel)"
        }
        runCopyFeedback(remaining: presetId == nil ? 0.96 : 0.56)
    }

    private func deliverRecipe(_ recipe: MotionRecipe) {
        clearCopyFeedback()
        let mode = preferences.deliveryMode
        guard let result = onDeliverRecipe?(recipe, mode) else {
            statusLine = "Couldn’t copy motion"
            return
        }
        didAutoPaste = result == .autoPaste
        copyFeedbackLabel = didAutoPaste ? "Pasted" : "Copied"
        copiedRecipeId = recipe.id
        statusLine = "\(recipe.name) / \(copyFeedbackLabel)"
        runCopyFeedback(remaining: 0.56)
    }

    private func runCopyFeedback(remaining: TimeInterval, collapseFromConfirmed: Bool = false) {
        feedbackTask?.cancel()
        let start = ProcessInfo.processInfo.systemUptime
        let initial = copyFeedbackProgress
        feedbackTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                let progress = min(1, initial + elapsed / MotionCurves.clipboardDuration)
                if self.copyFeedbackProgress != progress { self.copyFeedbackProgress = progress }
                if elapsed >= remaining {
                    if collapseFromConfirmed && self.phase == .confirmed {
                        self.enterStandby()
                    } else if self.phase == .menu && (self.copiedPresetId != nil || self.copiedRecipeId != nil) {
                        self.enterStandby()
                    } else {
                        self.clearCopyFeedback()
                    }
                    return
                }
                let delay = progress < 1 ? 1.0 / 120 : remaining - elapsed
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func clearCopyFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        guard !copyFeedbackLabel.isEmpty else { return }
        copyFeedbackLabel = ""
        copiedPresetId = nil
        copiedRecipeId = nil
        copyFeedbackProgress = 0
    }

    // MARK: - Helpers & Low-CPU Gating

    private func clearMenuHoverState() {
        recipeHoverIntentTask?.cancel()
        recipeHoverIntentTask = nil
        if hoveredPresetId != nil { hoveredPresetId = nil }
        if hoveredRecipeId != nil { hoveredRecipeId = nil }
        if isPreviewingRecipe { isPreviewingRecipe = false }
    }

    private func syncHardwareAndTimersForPhase() {
        if phase != .editor { editor.stopPreview() }
        if phase != .menu { clearMenuHoverState() }
        switch phase {
        case .standby, .menu, .editor, .recipeEditor, .settings:
            capture.stop()
            isHardwareTrackpadActive = false
            stopReplayClock()
        case .armed:
            if countdownStep == 0 {
                if !isHardwareTrackpadActive {
                    isHardwareTrackpadActive = capture.start()
                }
            } else {
                capture.stop()
                isHardwareTrackpadActive = false
            }
            stopReplayClock()
        case .recording:
            if !isHardwareTrackpadActive {
                isHardwareTrackpadActive = capture.start()
            }
            stopReplayClock()
        case .confirmed:
            capture.stop()
            isHardwareTrackpadActive = false
            startReplayClock()
        }
    }

    private func updateSystemSuppression() {
        let shouldSuppress = (phase == .armed && countdownStep == 0) || phase == .recording
        onSuppressionChanged?(shouldSuppress)
    }

    private func startReplayClock() {
        guard replayTimer == nil else { return }
        replayEpoch = ProcessInfo.processInfo.systemUptime
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                self.tickReplayClock()
            }
        }
        timer.tolerance = 0.002
        replayTimer = timer
    }

    private func stopReplayClock() {
        replayTimer?.invalidate()
        replayTimer = nil
    }

    private func resetReplayClock() {
        replayEpoch = ProcessInfo.processInfo.systemUptime
        replayProgress = 0
        refineMorphProgress = 0
        specimenRevealProgress = 0
    }

    private func tickReplayClock() {
        guard phase == .confirmed, let analysis = currentAnalysis else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - replayEpoch

        // Phase 1 (0.04 -> 0.40s): Pure luminous light sweep straightening raw stroke into fitted curve along arc length
        let rawMorph = min(1.0, max(0.0, (elapsed - 0.04) / 0.36))
        let nextMorph = CurveMath.evalCubicBezier(x: rawMorph, x1: 0.28, y1: 0.08, x2: 0.24, y2: 1.0)
        if nextMorph != refineMorphProgress {
            refineMorphProgress = nextMorph
        }

        // Phase 2 (0.34 -> 0.64s): Contextual visual specimen fades in cleanly as guide recedes
        let rawReveal = min(1.0, max(0.0, (elapsed - 0.34) / 0.30))
        let nextReveal = CurveMath.evalCubicBezier(x: rawReveal, x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0)
        if nextReveal != specimenRevealProgress {
            specimenRevealProgress = nextReveal
        }

        // Phase 3 (continuous smooth specimen loop)
        let loopElapsed = max(0.0, elapsed - 0.36)
        let durSec = max(0.22, analysis.timing.scaledDurationMs / 1000.0)
        let cycleSec = durSec + 0.55
        let phaseInCycle = loopElapsed.truncatingRemainder(dividingBy: cycleSec)
        let nextReplay = min(1.0, phaseInCycle / durSec)
        if nextReplay != replayProgress {
            replayProgress = nextReplay
        }
    }
}

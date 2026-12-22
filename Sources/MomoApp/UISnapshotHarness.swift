import Foundation
import AppKit
import SwiftUI
import MomoCore

@MainActor
public enum UISnapshotHarness {
    public struct SnapshotSpec: Sendable {
        public let filename: String
        public let title: String
        public let subtitle: String
    }

    /// Render pixel-exact @2x Retina PNG snapshots of every real Momo HUD state
    /// (Standby Pill, Hover Pill, Armed, Locked, Live Recording, Confirmed Specimens, Presets Drawer, and all 5 Finishes).
    public static func renderAll(outputDirectory: URL, datasetDirectory: URL?) -> [SnapshotSpec] {
        // Initialize AppKit headless so SwiftUI fonts, SF Symbols, and CoreGraphics colors render identically to live runtime
        let _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        // Load only the 5 dataset captures referenced by snapshot specs (falling back to full load if filenames differ)
        let neededIds: Set<String> = ["mp_y52vqg", "mp_dekpba", "mp_83rucr", "mp_hdg5st", "mp_n893ne"]
        var framesById: [String: [TrackpadFrame]] = [:]
        if let dsDir = datasetDirectory {
            let decoder = JSONDecoder()
            if let urls = try? FileManager.default.contentsOfDirectory(at: dsDir, includingPropertiesForKeys: nil) {
                for url in urls where url.pathExtension == "json" {
                    let fname = url.lastPathComponent
                    guard neededIds.contains(where: { fname.contains($0) }) else { continue }
                    if let data = try? Data(contentsOf: url),
                       let cap = try? decoder.decode(LabeledCapture.self, from: data) {
                        framesById[cap.id] = cap.frames
                    }
                }
            }
            if framesById.count < neededIds.count {
                for cap in DatasetStore(directory: dsDir).loadAll() where neededIds.contains(cap.id) {
                    framesById[cap.id] = cap.frames
                }
            }
        }

        var analyzedCache: [String: (frames: [TrackpadFrame], analysis: MotionAnalysis)] = [:]
        func analyzeCapture(id: String) -> (frames: [TrackpadFrame], analysis: MotionAnalysis)? {
            if let cached = analyzedCache[id] {
                return cached
            }
            guard let frames = framesById[id], !frames.isEmpty,
                  let analysis = MotionAnalyzer.analyze(frames: frames, id: id) else {
                return nil
            }
            let entry = (frames, analysis)
            analyzedCache[id] = entry
            return entry
        }

        // Load presets & recipes once instead of re-reading disk 27 times
        let sharedPresetStore = PresetStore()
        let sharedRecipeStore = RecipeStore()
        let preloadedPresets = sharedPresetStore.allPresets()
        let preloadedRecipes = sharedRecipeStore.allRecipes()

        // Reuse a single offscreen borderless NSWindow so AppKit ScrollView, Menu, shadows,
        // and Retina backing scale render 100% identically to the live macOS app without per-shot window churn.
        let sharedWindow = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 420, height: 420),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        sharedWindow.isOpaque = true
        sharedWindow.appearance = NSAppearance(named: .darkAqua)
        sharedWindow.orderBack(nil)
        defer {
            sharedWindow.contentView = nil
            sharedWindow.orderOut(nil)
        }

        let encodeGroup = DispatchGroup()
        let encodeQueue = DispatchQueue.global(qos: .userInitiated)

        var results: [SnapshotSpec] = []

        func renderView<V: View>(
            _ view: V,
            stageW: CGFloat,
            stageH: CGFloat,
            settleSeconds: TimeInterval,
            filename: String,
            title: String,
            subtitle: String
        ) {
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: stageW, height: stageH)
            hosting.appearance = NSAppearance(named: .darkAqua)

            sharedWindow.setFrame(NSRect(x: -10000, y: -10000, width: stageW, height: stageH), display: false)
            sharedWindow.contentView = hosting

            // Flush SwiftUI layout + display pass cleanly
            hosting.layoutSubtreeIfNeeded()
            if settleSeconds > 0 {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: settleSeconds))
            } else {
                RunLoop.current.run(mode: .default, before: Date.distantPast)
            }
            hosting.layoutSubtreeIfNeeded()

            let scale: CGFloat = 2.0
            let pxW = Int(stageW * scale)
            let pxH = Int(stageH * scale)
            if let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pxW,
                pixelsHigh: pxH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) {
                rep.size = NSSize(width: stageW, height: stageH)
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                let outURL = outputDirectory.appendingPathComponent(filename)
                nonisolated(unsafe) let bitmap = rep
                encodeGroup.enter()
                encodeQueue.async {
                    if let png = bitmap.representation(using: .png, properties: [:]) {
                        try? png.write(to: outURL)
                    }
                    encodeGroup.leave()
                }
                results.append(SnapshotSpec(filename: filename, title: title, subtitle: subtitle))
            }
        }

        func captureState(
            filename: String,
            title: String,
            subtitle: String,
            configure: (MomoState) -> Void
        ) {
            let state = MomoState(
                oneShot: false,
                startInStandby: true,
                presetStore: sharedPresetStore,
                recipeStore: sharedRecipeStore,
                preloadedPresets: preloadedPresets,
                preloadedRecipes: preloadedRecipes
            )
            state.finish = .spaceBlack
            state.anchor = .bottomRight
            configure(state)

            let card = state.visibleCardSize
            let pad: CGFloat = state.phase == .standby ? 28 : 76
            let stageW = card.width + pad * 2
            let stageH = card.height + pad * 2

            let wrapped = ZStack {
                // Subtle macOS dark desktop backdrop so aluminum edge highlights & shadows read clearly
                LinearGradient(
                    colors: [
                        Color(red: 0.085, green: 0.090, blue: 0.112),
                        Color(red: 0.055, green: 0.058, blue: 0.072)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color.white.opacity(0.055), Color.clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: stageW * 0.85
                )

                HUDRootView(
                    state: state,
                    panelSize: CGSize(width: stageW, height: stageH),
                    shadowInset: pad
                )
            }
            .frame(width: stageW, height: stageH)
            .environment(\.colorScheme, .dark)

            // Editor views embed NSViewRepresentable controls that need a brief run-loop tick to attach & size.
            let settle: TimeInterval = (state.phase == .editor || state.phase == .recipeEditor) ? 0.025 : 0.0
            renderView(
                wrapped,
                stageW: stageW,
                stageH: stageH,
                settleSeconds: settle,
                filename: filename,
                title: title,
                subtitle: subtitle
            )
        }

        // 1. Standby Micro-Pill (quiet resting state)
        captureState(
            filename: "01_standby_pill.png",
            title: "Standby Micro-Pill",
            subtitle: "Quiet resting corner pill (108 x 28 pt, ~0% idle CPU)"
        ) { state in
            state.phase = .standby
            state.isHoveringPill = false
        }

        // 2. Standby Pill Hovered
        captureState(
            filename: "02_standby_pill_hover.png",
            title: "Standby Pill (Hovered)",
            subtitle: "Quiet Settings shortcut on hover; click pill opens Curves (74 x 28 pt)"
        ) { state in
            state.phase = .standby
            state.isHoveringPill = true
        }

        // 3. Armed / Push-to-Talk Ready
        captureState(
            filename: "03_armed_ready.png",
            title: "Armed / Ready to Draw",
            subtitle: "Anodized trackpad expanded (356 x 234 pt), waiting for touch"
        ) { state in
            state.phase = .armed
            state.isHandsFreeLocked = false
        }

        // 4. Redo Countdown Ring
        captureState(
            filename: "04_armed_locked.png",
            title: "Redo Countdown (Get Ready)",
            subtitle: "3-2-1 countdown before trackpad capture arms so you can lift off Redo and set your fingers"
        ) { state in
            state.phase = .armed
            state.countdownStep = 2
            state.countdownProgress = 0.35
        }

        // 5. Live Recording (Digital Touch Ink from real capture #25 at ~920ms)
        if let rec25 = analyzeCapture(id: "mp_y52vqg") {
            captureState(
                filename: "05_recording_live.png",
                title: "Live Digital Touch Ink (#25 at 920 ms)",
                subtitle: "Concentrated incandescent contact core, Gaussian bloom & heat-cooled trail"
            ) { state in
                state.phase = .recording
                let t0 = rec25.frames.first?.tMs ?? 0
                var trails: [Int: [TouchSample]] = [:]
                var lastTouches: [TouchSample] = []
                var elapsed = 0.0
                for fr in rec25.frames {
                    let rel = fr.tMs - t0
                    if rel > 920.0 { break }
                    let relTouches = fr.touches.map {
                        TouchSample(id: $0.id, tMs: rel, x: $0.x, y: $0.y, vx: $0.vx, vy: $0.vy, size: $0.size, state: $0.state)
                    }
                    for tc in relTouches {
                        trails[tc.id, default: []].append(tc)
                    }
                    if !relTouches.isEmpty {
                        lastTouches = relTouches
                        elapsed = rel
                    }
                }
                state.liveTrails = trails
                state.activeTouches = lastTouches
                state.liveElapsedMs = elapsed
            }
        }

        // 6. Confirmed: Easing Curve (#04) with animated checkmark + tactile keycaps
        if let take04 = analyzeCapture(id: "mp_dekpba") {
            captureState(
                filename: "06_confirmed_easing.png",
                title: "Review: Easing Curve (#04)",
                subtitle: "Recessed ms capsule + animated check morph + tactile macOS keycaps"
            ) { state in
                state.phase = .confirmed
                state.didAutoPaste = true
                state.copyFeedbackLabel = "Pasted"
                state.copyFeedbackProgress = 1.0
                state.refineMorphProgress = 1.0
                state.specimenRevealProgress = 1.0
                state.replayProgress = 0.42
                state.lastTake = RecordedTake(id: take04.analysis.id, index: 1, frames: take04.frames, analysis: take04.analysis, isPreset: false)
            }
        }

        // 7. Confirmed: Floor Bounce (#18)
        if let take18 = analyzeCapture(id: "mp_83rucr") {
            captureState(
                filename: "07_confirmed_bounce.png",
                title: "Review: Floor Bounce (#18)",
                subtitle: "Symmetric gravity parabolas + bouncing card specimen"
            ) { state in
                state.phase = .confirmed
                state.didAutoPaste = true
                state.refineMorphProgress = 1.0
                state.specimenRevealProgress = 1.0
                state.replayProgress = 0.34
                state.lastTake = RecordedTake(id: take18.analysis.id, index: 2, frames: take18.frames, analysis: take18.analysis, isPreset: false)
            }
        }

        // 8. Pure Light Sweep Mid-Reveal (60% sweep on #25)
        if let take25 = analyzeCapture(id: "mp_y52vqg") {
            captureState(
                filename: "08_confirmed_path.png",
                title: "Pure Light Sweep Reveal (#25 at 60%)",
                subtitle: "Traveling luminous front straightening raw hand ink into fitted Pen-tool cubics"
            ) { state in
                state.phase = .confirmed
                state.didAutoPaste = true
                state.refineMorphProgress = 0.60
                state.specimenRevealProgress = 0.0
                state.replayProgress = 0.0
                state.lastTake = RecordedTake(id: take25.analysis.id, index: 3, frames: take25.frames, analysis: take25.analysis, isPreset: false)
            }
        }

        // 9. Confirmed: 2-Finger Pinch Scale (#14)
        if let take14 = analyzeCapture(id: "mp_hdg5st") {
            captureState(
                filename: "09_confirmed_scale.png",
                title: "Review: 2-Finger Scale (#14)",
                subtitle: "Clean ms telemetry only (no 1.00x->2.23x clutter) + scaling specimen"
            ) { state in
                state.phase = .confirmed
                state.didAutoPaste = true
                state.copyFeedbackLabel = "Pasted"
                state.copyFeedbackProgress = 1.0
                state.refineMorphProgress = 1.0
                state.specimenRevealProgress = 1.0
                state.replayProgress = 0.65
                state.lastTake = RecordedTake(id: take14.analysis.id, index: 4, frames: take14.frames, analysis: take14.analysis, isPreset: false)
            }
        }

        // 10. Confirmed: 2-Finger Rotation (#11)
        if let take11 = analyzeCapture(id: "mp_n893ne") {
            captureState(
                filename: "10_confirmed_rotation.png",
                title: "Review: 2-Finger Rotation (#11)",
                subtitle: "Midpoint-normalized dial card specimen + quiet ms capsule"
            ) { state in
                state.phase = .confirmed
                state.didAutoPaste = true
                state.refineMorphProgress = 1.0
                state.specimenRevealProgress = 1.0
                state.replayProgress = 0.52
                state.lastTake = RecordedTake(id: take11.analysis.id, index: 5, frames: take11.frames, analysis: take11.analysis, isPreset: false)
            }
        }

        // 11. Presets Drawer Open (Divider-free etched glass tray + Silk In-Out hovered + HugeIcons Draw keycap)
        captureState(
            filename: "11_presets_drawer.png",
            title: "Cohesive Presets Drawer",
            subtitle: "Shared etched-glass tray, zero dividers, HugeIcons Draw keycap, Silk In-Out hovered"
        ) { state in
            state.phase = .menu
            if let silk = state.presets.first(where: { $0.name.localizedCaseInsensitiveContains("Silk") }) ?? state.presets.dropFirst(2).first {
                state.hoveredPresetId = silk.id
            }
        }

        // 12–15. Alternate MacBook Aluminum Finishes (Light-sweep reveal on #25 showing finish-adaptive luminous ink)
        let finishes: [(MacBookFinish, String)] = [
            (.dynamicBlack, "12a_finish_dynamic_black.png"),
            (.spaceGray, "12_finish_space_gray.png"),
            (.midnight, "13_finish_midnight.png"),
            (.silver, "14_finish_silver.png"),
            (.starlight, "15_finish_starlight.png")
        ]
        let demoTake = analyzeCapture(id: "mp_y52vqg")
        for (fin, fname) in finishes {
            captureState(
                filename: fname,
                title: "Finish: \(fin.displayTitle)",
                subtitle: "Finish-adaptive luminous ink, etched glass & tactile keycaps"
            ) { state in
                state.finish = fin
                if let tk = demoTake {
                    state.phase = .confirmed
                    state.didAutoPaste = true
                    state.copyFeedbackLabel = fin == .silver ? "Pasted" : ""
                    state.copyFeedbackProgress = 1.0
                    state.refineMorphProgress = 0.60
                    state.specimenRevealProgress = 0.0
                    state.replayProgress = 0.0
                    state.lastTake = RecordedTake(id: tk.analysis.id, index: 1, frames: tk.frames, analysis: tk.analysis, isPreset: false)
                } else {
                    state.phase = .armed
                }
            }
        }

        // 12b–12e. Dynamic Black (Flat OLED / Dynamic Island) across Standby, Curves, Motion & Settings
        captureState(
            filename: "12b_dynamic_black_pill.png",
            title: "Dynamic Black: Standby Pill",
            subtitle: "Flat #000000 Dynamic Island pill"
        ) { state in
            state.finish = .dynamicBlack
            state.phase = .standby
            state.isHoveringPill = false
        }

        captureState(
            filename: "12c_dynamic_black_curves.png",
            title: "Dynamic Black: Curves Drawer",
            subtitle: "Flat #000000 OLED drawer with crisp hairlines"
        ) { state in
            state.finish = .dynamicBlack
            state.phase = .menu
            state.menuPage = .curves
            state.hoveredPresetId = state.presets.first?.id
        }

        captureState(
            filename: "12d_dynamic_black_motion.png",
            title: "Dynamic Black: Motion Drawer",
            subtitle: "Flat #000000 OLED Motion page"
        ) { state in
            state.finish = .dynamicBlack
            state.phase = .menu
            state.menuPage = .motions
            if let first = state.recipes.first {
                state.hoveredRecipeId = first.id
                state.previewedRecipeId = first.id
            }
            state.forcedRecipePreviewPhase = 0.72
        }

        captureState(
            filename: "12e_dynamic_black_settings.png",
            title: "Dynamic Black: Settings",
            subtitle: "Flat #000000 OLED Settings"
        ) { state in
            state.finish = .dynamicBlack
            state.phase = .settings
        }

        // 16. Curve Editor: Easing with an overshooting handle mid-drag
        captureState(
            filename: "16_editor_easing.png",
            title: "Curve Editor: Easing",
            subtitle: "Draggable control points, exact numeric fields, and live preview rail (356 x 336 pt)"
        ) { state in
            state.phase = .editor
            state.editor.configureForSnapshot(
                .easing(name: "Sheet Overshoot", points: BezierControlPoints(x1: 0.34, y1: 1.42, x2: 0.64, y2: 1), durationMs: 420),
                progress: 0.30,
                activeHandle: .p1
            )
        }

        // 17. Curve Editor: Spring response with settle time
        captureState(
            filename: "17_editor_spring.png",
            title: "Curve Editor: Spring",
            subtitle: "Damped oscillator response, four tactile channels, and computed settle time"
        ) { state in
            state.phase = .editor
            state.editor.configureForSnapshot(
                .spring(name: "Modal Spring", physics: SpringPhysics(stiffness: 320, damping: 16)),
                progress: 0.26
            )
        }

        // 18. Settings Panel
        captureState(
            filename: "18_settings_panel.png",
            title: "Settings",
            subtitle: "Copy Only with the Prompt Chip format"
        ) { state in
            state.phase = .settings
            state.preferences = MomoPreferences(deliveryMode: .copyOnly)
            state.hotkeyChoice = .controlTilde
            state.isAccessibilityGranted = true
        }

        // 19. Copied Feedback Animation
        let sample = analyzeCapture(id: "mp_dekpba")
        captureState(
            filename: "19_copied_animation.png",
            title: "Copied",
            subtitle: "Clipboard check and sparks at 58% progress"
        ) { state in
            let analysis = sample?.analysis ?? PresetStore.builtInPresets[0].toAnalysis()
            state.phase = .confirmed
            state.preferences = MomoPreferences(deliveryMode: .copyOnly)
            state.lastTake = RecordedTake(id: analysis.id, index: 1, frames: sample?.frames ?? [],
                                          analysis: analysis, isPreset: sample == nil)
            state.refineMorphProgress = 1
            state.specimenRevealProgress = 1
            state.replayProgress = 0.42
            state.copyFeedbackLabel = "Copied"
            state.copyFeedbackProgress = 0.58
        }

        // 20. Motions Page: Row Stagger Hovered (Live Programmatic Preview at 52%)
        captureState(
            filename: "20_motions_stagger.png",
            title: "Motion Page: Row Stagger",
            subtitle: "Two-finger swipe page 2 with live programmatic hover preview (272 x 326 pt)"
        ) { state in
            state.phase = .menu
            state.menuPage = .motions
            state.hoveredRecipeId = "rcp_row_stagger"
            state.forcedRecipePreviewPhase = 0.52
        }

        // 21. Motions Page: Text Mask Reveal Hovered (at 48%)
        captureState(
            filename: "21_motions_text_reveal.png",
            title: "Motion Page: Text Mask Reveal",
            subtitle: "Masked line-by-line upward text reveal driven by Dease curve"
        ) { state in
            state.phase = .menu
            state.menuPage = .motions
            state.hoveredRecipeId = "rcp_text_mask"
            state.forcedRecipePreviewPhase = 0.48
        }

        // 22. Motion Recipe Editor
        captureState(
            filename: "22_recipe_editor.png",
            title: "Motion Recipe Editor",
            subtitle: "Pick any predetermined element, role, curve, and count-agnostic stagger"
        ) { state in
            state.phase = .recipeEditor
            state.recipeEditor.begin(editing: RecipeStore.defaultStarterRecipes.first, availableCurves: state.presets)
            state.forcedRecipePreviewPhase = 0.55
        }

        // 23-41. Predetermined Animatable Element Specimens (all 19 clean programmatic previews)
        let subjectSamples: [(MotionSubject, String?, MotionRole, MotionRecipeDirection, Double)] = [
            (.list, "rcp_row_stagger", .entrance, .up, 0.52),
            (.text, "rcp_text_mask", .entrance, .up, 0.50),
            (.card, "rcp_slide_entrance", .entrance, .up, 0.55),
            (.grid, "rcp_grid_stagger", .entrance, .up, 0.52),
            (.sheet, "rcp_sheet_rise", .entrance, .up, 0.58),
            (.modal, "rcp_modal_pop", .entrance, .none, 0.65),
            (.toast, "rcp_toast_drop", .entrance, .down, 0.62),
            (.button, "rcp_button_press", .emphasis, .none, 0.72),
            (.tabs, "rcp_tab_slide", .transition, .right, 0.52),
            (.popover, nil, .entrance, .down, 0.72),
            (.accordion, nil, .transition, .down, 0.74),
            (.morph, nil, .transition, .none, 0.68),
            (.number, nil, .transition, .up, 0.62),
            (.icon, nil, .transition, .none, 0.78),
            (.drawer, nil, .entrance, .right, 0.68),
            (.carousel, nil, .transition, .left, 0.55),
            (.toggle, nil, .transition, .right, 0.76),
            (.progress, nil, .transition, .right, 0.68),
            (.shimmer, nil, .ambient, .right, 0.48)
        ]
        for (idx, item) in subjectSamples.enumerated() {
            let (subject, recipeId, role, dir, phase) = item
            let num = 23 + idx
            let recipe = recipeId.flatMap { rid in RecipeStore.defaultStarterRecipes.first(where: { $0.id == rid }) }
                ?? MotionRecipe(
                    id: "preview_\(subject.rawValue)",
                    name: subject.label,
                    subject: subject,
                    role: role,
                    direction: dir,
                    durationMs: subject == .shimmer ? 1100 : 340,
                    offsetPx: subject == .drawer ? 38 : 14,
                    fromOpacity: role == .entrance ? 0 : 1,
                    toOpacity: 1,
                    clippedMask: subject == .accordion || subject == .drawer || subject == .shimmer
                )
            let stageW: CGFloat = 220
            let stageH: CGFloat = 104
            let preview = ZStack {
                Color(red: 0.068, green: 0.071, blue: 0.084)
                MotionRecipePreviewStage(
                    recipe: recipe,
                    finish: .spaceBlack,
                    isAnimating: false,
                    forcedPhase: phase
                )
                .padding(8)
            }
            .frame(width: stageW, height: stageH)
            .environment(\.colorScheme, .dark)

            let fname = String(format: "%02d_subject_%@.png", num, subject.rawValue)
            renderView(
                preview,
                stageW: stageW,
                stageH: stageH,
                settleSeconds: 0.0,
                filename: fname,
                title: "Element: \(subject.label)",
                subtitle: recipe.name
            )
        }

        encodeGroup.wait()
        return results
    }
}

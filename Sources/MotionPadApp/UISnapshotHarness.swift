import Foundation
import AppKit
import SwiftUI
import MotionPadCore

@MainActor
public enum UISnapshotHarness {
    public struct SnapshotSpec: Sendable {
        public let filename: String
        public let title: String
        public let subtitle: String
    }

    /// Render pixel-exact @2x Retina PNG snapshots of every real MotionPad HUD state
    /// (Standby Pill, Hover Pill, Armed, Locked, Live Recording, Confirmed Specimens, Presets Drawer, and all 5 Finishes).
    public static func renderAll(outputDirectory: URL, datasetDirectory: URL?) -> [SnapshotSpec] {
        // Initialize AppKit headless so SwiftUI fonts, SF Symbols, and CoreGraphics colors render identically to live runtime
        let _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        // Load real captures if available
        var framesById: [String: [TrackpadFrame]] = [:]
        if let dsDir = datasetDirectory {
            for cap in DatasetStore(directory: dsDir).loadAll() {
                framesById[cap.id] = cap.frames
            }
        }

        func analyzeCapture(id: String) -> (frames: [TrackpadFrame], analysis: MotionAnalysis)? {
            guard let frames = framesById[id], !frames.isEmpty,
                  let analysis = MotionAnalyzer.analyze(frames: frames, id: id) else {
                return nil
            }
            return (frames, analysis)
        }

        var results: [SnapshotSpec] = []

        func captureState(
            filename: String,
            title: String,
            subtitle: String,
            configure: (MotionPadState) -> Void
        ) {
            let state = MotionPadState(oneShot: false, startInStandby: true)
            state.finish = .spaceBlack
            state.anchor = .bottomRight
            configure(state)

            let card = state.visibleCardSize
            let pad: CGFloat = 28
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

            let hosting = NSHostingView(rootView: wrapped)
            hosting.frame = NSRect(x: 0, y: 0, width: stageW, height: stageH)
            hosting.appearance = NSAppearance(named: .darkAqua)

            // Host inside an offscreen borderless NSWindow so AppKit ScrollView, Menu, shadows,
            // and Retina backing scale render 100% identically to the live macOS app!
            let window = NSWindow(
                contentRect: NSRect(x: -10000, y: -10000, width: stageW, height: stageH),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.isOpaque = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = hosting
            window.orderBack(nil)

            // Flush SwiftUI layout + display pass cleanly
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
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
                if let png = rep.representation(using: .png, properties: [:]) {
                    let outURL = outputDirectory.appendingPathComponent(filename)
                    try? png.write(to: outURL)
                    results.append(SnapshotSpec(filename: filename, title: title, subtitle: subtitle))
                }
            }
            window.orderOut(nil)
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
            subtitle: "Reveals quick Draw & Presets actions on hover (142 x 28 pt)"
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

        // 4. Hands-Free Locked
        captureState(
            filename: "04_armed_locked.png",
            title: "Hands-Free Locked",
            subtitle: "Trigger + Space lock active for 2-hand animation"
        ) { state in
            state.phase = .armed
            state.isHandsFreeLocked = true
        }

        // 5. Live Recording (Mid-Stroke Ink from real capture #25)
        if let rec25 = analyzeCapture(id: "mp_y52vqg") {
            captureState(
                filename: "05_recording_live.png",
                title: "Live Recording (Mid-Stroke)",
                subtitle: "Active fingertip dot + live ink stroke while drawing (#25)"
            ) { state in
                state.phase = .recording
                let sliceEnd = max(5, Int(Double(rec25.frames.count) * 0.72))
                var trails: [Int: [TouchSample]] = [:]
                var lastTouches: [TouchSample] = []
                for fr in rec25.frames.prefix(sliceEnd) {
                    for tc in fr.touches {
                        trails[tc.id, default: []].append(tc)
                    }
                    if !fr.touches.isEmpty { lastTouches = fr.touches }
                }
                state.liveTrails = trails
                state.activeTouches = lastTouches
                state.liveElapsedMs = rec25.frames[sliceEnd - 1].tMs - rec25.frames[0].tMs
            }
        }

        // 6. Confirmed: Easing Curve (#04)
        if let take04 = analyzeCapture(id: "mp_dekpba") {
            captureState(
                filename: "06_confirmed_easing.png",
                title: "Review: Easing Curve (#04)",
                subtitle: "Morphed curve + sliding mini-modal specimen + Pasted badge"
            ) { state in
                state.phase = .confirmed
                state.didAutoPaste = true
                state.statusLine = "Pasted — Ease In-Out 1056 ms"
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
                state.statusLine = "Pasted — Floor Bounce 1752 ms"
                state.refineMorphProgress = 1.0
                state.specimenRevealProgress = 1.0
                state.replayProgress = 0.34
                state.lastTake = RecordedTake(id: take18.analysis.id, index: 2, frames: take18.frames, analysis: take18.analysis, isPreset: false)
            }
        }

        // 8. Confirmed: 2D Motion Path (#25)
        if let take25 = analyzeCapture(id: "mp_y52vqg") {
            captureState(
                filename: "08_confirmed_path.png",
                title: "Review: 2D Motion Path (#25)",
                subtitle: "Pen-tool smooth cubic path + floating mini-modal specimen"
            ) { state in
                state.phase = .confirmed
                state.didAutoPaste = true
                state.statusLine = "Pasted — Position Path 1496 ms"
                state.refineMorphProgress = 1.0
                state.specimenRevealProgress = 1.0
                state.replayProgress = 0.56
                state.lastTake = RecordedTake(id: take25.analysis.id, index: 3, frames: take25.frames, analysis: take25.analysis, isPreset: false)
            }
        }

        // 9. Confirmed: 2-Finger Pinch Scale (#14)
        if let take14 = analyzeCapture(id: "mp_hdg5st") {
            captureState(
                filename: "09_confirmed_scale.png",
                title: "Review: 2-Finger Scale (#14)",
                subtitle: "Scaling frame specimen expanding cleanly around midpoint"
            ) { state in
                state.phase = .confirmed
                state.didAutoPaste = true
                state.statusLine = "Pasted — Scale 1.00x->2.23x 812 ms"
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
                subtitle: "Midpoint-normalized dial card specimen"
            ) { state in
                state.phase = .confirmed
                state.didAutoPaste = true
                state.statusLine = "Pasted — Rotation -55 deg 1176 ms"
                state.refineMorphProgress = 1.0
                state.specimenRevealProgress = 1.0
                state.replayProgress = 0.52
                state.lastTake = RecordedTake(id: take11.analysis.id, index: 5, frames: take11.frames, analysis: take11.analysis, isPreset: false)
            }
        }

        // 11. Presets Drawer Open
        captureState(
            filename: "11_presets_drawer.png",
            title: "Presets Drawer (Menu)",
            subtitle: "Personal motion presets, finish swatches & trigger hotkey (272 x 286 pt)"
        ) { state in
            state.phase = .menu
        }

        // 12–15. Alternate MacBook Aluminum Finishes (Armed + Easing specimen)
        let finishes: [(MacBookFinish, String)] = [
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
                subtitle: "Anodized aluminum chassis & glass contrast"
            ) { state in
                state.finish = fin
                if let tk = demoTake {
                    state.phase = .confirmed
                    state.didAutoPaste = true
                    state.statusLine = "Pasted — Position Path 1496 ms"
                    state.refineMorphProgress = 1.0
                    state.specimenRevealProgress = 1.0
                    state.replayProgress = 0.45
                    state.lastTake = RecordedTake(id: tk.analysis.id, index: 1, frames: tk.frames, analysis: tk.analysis, isPreset: false)
                } else {
                    state.phase = .armed
                }
            }
        }

        return results
    }
}

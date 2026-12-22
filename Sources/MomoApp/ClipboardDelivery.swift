import AppKit
import MomoCore

struct RichClipboardPayload {
    let plainText: String
    let html: String?
    let rtf: Data?

    init(plainText: String, html: String? = nil, rtf: Data? = nil) {
        self.plainText = plainText
        self.html = html
        self.rtf = rtf
    }

    @MainActor
    static func build(
        for analysis: MotionAnalysis,
        preset: MotionPreset?,
        format: ClipboardCopyFormat,
        preferences: MomoPreferences
    ) -> RichClipboardPayload {
        guard format == .promptChip else {
            return RichClipboardPayload(plainText: preferences.formattedOutput(for: analysis))
        }

        let isPreset = preset != nil
        let isDurationFree = preset?.isDurationFree ?? false
        let ms: Int? = isDurationFree ? nil : Int(round(analysis.timing.scaledDurationMs))
        let title = preset?.name ?? displayTitle(for: analysis)
        let detail = parameterSummary(for: analysis)
        let idSuffix = isPreset ? nil : analysis.id

        let plainParts = [detail, ms.map { "\($0)ms" }, idSuffix].compactMap { $0 }.filter { !$0.isEmpty }
        let plainText = "\(title) (\(plainParts.joined(separator: " / ")))"

        let svg = miniCurveSVG(for: analysis)
        let escapedTitle = escapeHTML(title)
        let escapedDetail = escapeHTML(detail)
        let escapedId = idSuffix.map { " / \(escapeHTML($0))" } ?? ""
        let msHTML = ms.map {
            #"<span style="color:#656871;font-variant-numeric:tabular-nums;font-size:11px;font-weight:500;">\#($0) ms</span>"#
        } ?? ""
        let html = """
        <span style="display:inline-flex;align-items:center;gap:5px;padding:1.5px 7px 1.5px 5px;border-radius:6px;background:#ecece8;border:1px solid rgba(0,0,0,0.09);font-family:-apple-system,BlinkMacSystemFont,'SF Pro Text',sans-serif;font-size:12px;line-height:1.4;color:#1a1b1f;vertical-align:baseline;white-space:nowrap;">\(svg)<strong style="font-weight:600;color:#1a1b1f;">\(escapedTitle)</strong>\(msHTML)<span style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:10.5px;color:#777a83;">\(escapedDetail)\(escapedId)</span></span>
        """

        let rtf = buildRTF(title: title, ms: ms, detail: detail, id: idSuffix)
        return RichClipboardPayload(plainText: plainText, html: html, rtf: rtf)
    }

    @MainActor
    static func build(
        for recipe: MotionRecipe,
        format: ClipboardCopyFormat
    ) -> RichClipboardPayload {
        switch format {
        case .promptChip:
            let plainText = recipe.promptReference
            let title = recipe.name
            let ms = Int(round(recipe.durationMs))
            let detail = recipe.parameterSummary
            let svg = miniRecipeSVG(for: recipe.subject, role: recipe.role)
            let escapedTitle = escapeHTML(title)
            let escapedDetail = escapeHTML(detail)
            let html = """
            <span style="display:inline-flex;align-items:center;gap:5px;padding:1.5px 7px 1.5px 5px;border-radius:6px;background:#ecece8;border:1px solid rgba(0,0,0,0.09);font-family:-apple-system,BlinkMacSystemFont,'SF Pro Text',sans-serif;font-size:12px;line-height:1.4;color:#1a1b1f;vertical-align:baseline;white-space:nowrap;">\(svg)<strong style="font-weight:600;color:#1a1b1f;">\(escapedTitle)</strong><span style="color:#656871;font-variant-numeric:tabular-nums;font-size:11px;font-weight:500;">\(ms) ms</span><span style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:10.5px;color:#777a83;">\(escapedDetail)</span></span>
            """
            let rtf = buildRTF(title: title, ms: ms, detail: detail, id: nil)
            return RichClipboardPayload(plainText: plainText, html: html, rtf: rtf)
        case .json:
            return RichClipboardPayload(plainText: recipe.compactAgentJSON())
        case .css:
            return RichClipboardPayload(plainText: recipe.cssSnippet())
        case .framerMotion:
            return RichClipboardPayload(plainText: recipe.framerMotionSnippet())
        case .swiftUI:
            return RichClipboardPayload(plainText: recipe.swiftUISnippet())
        case .reanimated:
            return RichClipboardPayload(plainText: recipe.reanimatedSnippet())
        }
    }

    private static func miniRecipeSVG(for subject: MotionSubject, role: MotionRole) -> String {
        let d: String
        switch subject {
        case .list: d = "M 1.5 2.5 L 8.5 2.5 M 3.5 5.2 L 10.5 5.2 M 5.5 7.9 L 12.5 7.9"
        case .text: d = "M 2 3 L 11 3 M 2 6 L 8.5 6 M 1.5 8.8 L 12.5 8.8"
        case .card:
            d = role == .exit
                ? "M 2.5 2.5 L 11.5 2.5 M 7 4.2 L 7 8.5 M 5 6.8 L 7 8.5 L 9 6.8"
                : "M 2.5 2.5 L 11.5 2.5 M 7 8.5 L 7 4.5 M 5 6.3 L 7 4.5 L 9 6.3"
        case .grid: d = "M 2 2 H 5 V 4.5 H 2 Z M 6 2 H 9 V 4.5 H 6 Z M 10 2 H 12.5 V 4.5 H 10 Z M 2 6 H 5 V 8.5 H 2 Z M 6 6 H 9 V 8.5 H 6 Z"
        case .sheet: d = "M 2.5 1.5 H 11.5 V 8.8 H 2.5 Z M 4 5.2 H 10"
        case .modal: d = "M 2 1.5 H 12 V 8.5 H 2 Z M 4.8 3.6 H 9.2 V 6.4 H 4.8 Z"
        case .toast: d = "M 2 1.5 H 12 V 8.5 H 2 Z M 4.5 3.3 H 9.5"
        case .button: d = "M 2.5 2.5 H 11.5 V 7.5 H 2.5 Z M 5 5 H 9"
        case .tabs: d = "M 1.5 2.5 H 12.5 V 7.5 H 1.5 Z M 2.8 3.8 H 6.5 V 6.2 H 2.8 Z"
        case .popover: d = "M 8.5 1.5 H 12 V 3 H 8.5 Z M 3.5 4.2 H 12 V 9 H 3.5 Z"
        case .accordion: d = "M 2 2 H 12 V 4.5 H 2 Z M 2 5.5 H 12 V 8.8 H 2 Z"
        case .morph: d = "M 2 3.5 H 5.5 V 6.5 H 2 Z M 7.5 1.8 H 12.5 V 8.2 H 7.5 Z"
        case .number: d = "M 3 7.5 V 2.5 L 2 3.5 M 7 2.5 H 11 V 5 H 7 V 7.5 H 11"
        case .icon: d = "M 3 5.2 L 5.8 7.8 L 11 2.4"
        case .drawer: d = "M 2 1.5 H 12 V 8.5 H 2 Z M 2 1.5 H 5.8 V 8.5 H 2 Z"
        case .carousel: d = "M 1.2 3 H 3.5 V 7 H 1.2 Z M 4.8 2 H 9.2 V 8 H 4.8 Z M 10.5 3 H 12.8 V 7 H 10.5 Z"
        case .toggle: d = "M 2 2.5 H 12 V 7.5 H 2 Z M 8.8 5 A 1.5 1.5 0 1 0 8.8 4.99"
        case .progress: d = "M 2 5 H 12 M 2 5 H 8.5"
        case .shimmer: d = "M 2 3.5 H 12 M 2 6.8 H 9.5"
        }
        return ##"<svg width="14" height="10" viewBox="0 0 14 10" fill="none" style="flex-shrink:0;"><path d="\##(d)" stroke="#1e2024" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round"/></svg>"##
    }

    private static func displayTitle(for analysis: MotionAnalysis) -> String {
        switch analysis.detectedKind {
        case .easing: return analysis.fits.bezier.family
        case .spring: return "Spring"
        case .bounce: return "Bounce"
        case .path: return "Motion Path"
        case .rotation: return "Rotation"
        case .scale: return "Scale"
        case .transform: return "Transform"
        case .multi: return "Stagger"
        }
    }

    private static func parameterSummary(for analysis: MotionAnalysis) -> String {
        switch analysis.detectedKind {
        case .easing:
            let b = analysis.fits.bezier
            return String(format: "%.2f, %.2f, %.2f, %.2f", b.x1, b.y1, b.x2, b.y2)
        case .spring:
            let s = analysis.fits.spring
            return String(format: "stiffness %.0f, damping %.1f, mass %.1f", s.stiffness, s.damping, s.mass)
        case .bounce:
            let n = analysis.fits.bounce.bounceCount
            return n == 1 ? "1 bounce" : "\(n) bounces"
        case .path:
            let segs = analysis.fits.path?.cubicSegments.count ?? 0
            return segs > 0 ? "\(segs) cubics" : "2D path"
        case .rotation:
            let deg = analysis.fits.transform?.totalRotationDeg ?? 0
            return String(format: "%.0f°", deg)
        case .scale:
            let endScale = analysis.fits.transform?.endScale ?? 1.0
            return String(format: "%.2fx", endScale)
        case .transform:
            let endScale = analysis.fits.transform?.endScale ?? 1.0
            let deg = analysis.fits.transform?.totalRotationDeg ?? 0
            return String(format: "%.2fx, %.0f°", endScale, deg)
        case .multi:
            let count = analysis.fits.multi?.objectCount ?? 2
            return "\(count) tracks"
        }
    }

    private static func miniCurveSVG(for analysis: MotionAnalysis) -> String {
        var pts: [String] = []
        let steps = 16
        let durSec = max(0.15, analysis.timing.scaledDurationMs / 1000.0)
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let v: Double
            switch analysis.detectedKind {
            case .spring:
                let s = analysis.fits.spring
                v = CurveMath.evalSpring(tSec: t * durSec, mass: s.mass, stiffness: s.stiffness, damping: s.damping, initialVelocity: s.initialVelocity)
            case .bounce:
                v = CurveMath.evalKeyframes1D(t: t, keyframes: analysis.fits.bounce.keyframes)
            default:
                let b = analysis.fits.bezier
                v = CurveMath.evalCubicBezier(x: t, x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
            }
            let x = 1.0 + t * 12.0
            let y = 9.0 - max(-0.2, min(1.25, v)) * 7.5
            pts.append(String(format: "%.1f,%.1f", x, y))
        }
        let d = "M " + pts.joined(separator: " L ")
        return ##"<svg width="14" height="10" viewBox="0 0 14 10" fill="none" style="flex-shrink:0;"><path d="\##(d)" stroke="#1e2024" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>"##
    }

    @MainActor
    private static func buildRTF(title: String, ms: Int?, detail: String, id: String?) -> Data? {
        let out = NSMutableAttributedString()
        let bg = NSColor(calibratedRed: 0.93, green: 0.93, blue: 0.91, alpha: 1.0)
        let ink = NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.12, alpha: 1.0)
        let muted = NSColor(calibratedRed: 0.40, green: 0.41, blue: 0.44, alpha: 1.0)

        out.append(NSAttributedString(string: " \(title) ", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: ink,
            .backgroundColor: bg,
        ]))
        if let ms {
            out.append(NSAttributedString(string: "\(ms) ms ", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                .foregroundColor: muted,
                .backgroundColor: bg,
            ]))
        }
        let tail = id.map { "(\(detail) / \($0)) " } ?? "(\(detail)) "
        out.append(NSAttributedString(string: tail, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: muted,
            .backgroundColor: bg,
        ]))

        return try? out.data(
            from: NSRange(location: 0, length: out.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

@MainActor
final class ClipboardDelivery {
    private let board: NSPasteboard
    private var pendingRestore: (change: Int, items: [NSPasteboardItem])?

    init(board: NSPasteboard = .general) {
        self.board = board
    }

    /// Report what was dispatched. Without Accessibility the payload stays on the clipboard.
    func deliver(_ payload: RichClipboardPayload, mode: OutputDeliveryMode, previousApp: NSRunningApplication?) -> OutputDeliveryMode? {
        guard mode == .autoPaste, HotkeyAndGestureGuard.isAccessibilityGranted,
              !(NSApp.isActive && previousApp == nil),
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else {
            pendingRestore = nil
            return write(payload) ? .copyOnly : nil
        }

        if NSApp.isActive { previousApp?.activate(options: []) }
        return paste(payload) {
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    func deliver(_ text: String, mode: OutputDeliveryMode, previousApp: NSRunningApplication?) -> OutputDeliveryMode? {
        deliver(RichClipboardPayload(plainText: text), mode: mode, previousApp: previousApp)
    }

    func paste(_ payload: RichClipboardPayload, dispatch: @escaping @MainActor () -> Void) -> OutputDeliveryMode? {
        // A rapid second pick should restore the original items, not the first pick.
        let saved: [NSPasteboardItem]
        if let pendingRestore, pendingRestore.change == board.changeCount {
            saved = pendingRestore.items
        } else {
            saved = snapshot()
        }
        guard write(payload) else { return nil }
        let change = board.changeCount
        pendingRestore = (change, saved)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self else { return }
            guard self.board.changeCount == change else {
                if self.pendingRestore?.change == change { self.pendingRestore = nil }
                return
            }
            dispatch()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { [weak self] in
                guard let self, let pendingRestore = self.pendingRestore, pendingRestore.change == change else { return }
                self.pendingRestore = nil
                guard self.board.changeCount == change else { return }
                self.board.clearContents()
                if !pendingRestore.items.isEmpty { self.board.writeObjects(pendingRestore.items) }
            }
        }
        return .autoPaste
    }

    private func write(_ payload: RichClipboardPayload) -> Bool {
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(payload.plainText, forType: .string)
        if let html = payload.html {
            item.setString(html, forType: .html)
        }
        if let rtf = payload.rtf {
            item.setData(rtf, forType: .rtf)
        }
        return board.writeObjects([item])
    }

    private static let skippedMarkerTypes: Set<NSPasteboard.PasteboardType> = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
        NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
    ]

    private static let skippedPromiseTypes: Set<NSPasteboard.PasteboardType> = {
        var types: Set<NSPasteboard.PasteboardType> = [
            NSPasteboard.PasteboardType("com.apple.NSFilePromiseItemMetaData"),
            NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url"),
            NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type"),
            NSPasteboard.PasteboardType("com.apple.pasteboard.promised-suggested-file-name")
        ]
        for raw in NSFilePromiseReceiver.readableDraggedTypes {
            types.insert(NSPasteboard.PasteboardType(raw))
        }
        return types
    }()

    private static let snapshotByteBudget = 8 * 1024 * 1024

    // Materialize representations before clearContents invalidates the original items.
    private func snapshot() -> [NSPasteboardItem] {
        var result: [NSPasteboardItem] = []
        var totalBytes = 0

        for item in board.pasteboardItems ?? [] {
            let types = item.types
            if types.contains(where: { Self.skippedMarkerTypes.contains($0) }) {
                continue
            }

            let saved = NSPasteboardItem()
            var wroteAny = false
            for type in types {
                if Self.skippedPromiseTypes.contains(type)
                    || type.rawValue.contains("NSFilePromise")
                    || type.rawValue.contains("promised-file") {
                    continue
                }
                guard let data = item.data(forType: type) else { continue }
                guard totalBytes + data.count <= Self.snapshotByteBudget else { continue }
                totalBytes += data.count
                saved.setData(data, forType: type)
                wroteAny = true
            }
            if wroteAny {
                result.append(saved)
            }
        }
        return result
    }
}

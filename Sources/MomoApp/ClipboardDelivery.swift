import AppKit
import MomoCore

@MainActor
final class ClipboardDelivery {
    private let board: NSPasteboard
    private var pendingRestore: (change: Int, items: [NSPasteboardItem])?

    init(board: NSPasteboard = .general) {
        self.board = board
    }

    /// Report what was dispatched. Without Accessibility the text stays on the clipboard.
    func deliver(_ text: String, mode: OutputDeliveryMode, previousApp: NSRunningApplication?) -> OutputDeliveryMode? {
        guard mode == .autoPaste, HotkeyAndGestureGuard.isAccessibilityGranted,
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else {
            pendingRestore = nil
            return write(text) ? .copyOnly : nil
        }

        if NSApp.isActive { previousApp?.activate(options: []) }
        return paste(text) {
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    func paste(_ text: String, dispatch: @escaping @MainActor () -> Void) -> OutputDeliveryMode? {
        // A rapid second pick should restore the original items, not the first pick.
        let saved: [NSPasteboardItem]
        if let pendingRestore, pendingRestore.change == board.changeCount {
            saved = pendingRestore.items
        } else {
            saved = snapshot()
        }
        guard write(text) else { return nil }
        let change = board.changeCount
        pendingRestore = (change, saved)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [self] in
            guard board.changeCount == change else {
                if pendingRestore?.change == change { pendingRestore = nil }
                return
            }
            dispatch()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { [self] in
                guard let pendingRestore, pendingRestore.change == change else { return }
                self.pendingRestore = nil
                guard board.changeCount == change else { return }
                board.clearContents()
                if !pendingRestore.items.isEmpty { board.writeObjects(pendingRestore.items) }
            }
        }
        return .autoPaste
    }

    private func write(_ text: String) -> Bool {
        board.clearContents()
        return board.setString(text, forType: .string)
    }

    // Materialize representations before clearContents invalidates the original items.
    private func snapshot() -> [NSPasteboardItem] {
        (board.pasteboardItems ?? []).map { item in
            let saved = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { saved.setData(data, forType: type) }
            }
            return saved
        }
    }
}

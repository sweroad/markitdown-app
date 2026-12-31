// Provar meny och släppfunktion utan mus: swiftc Sources/App.swift Sources/Converter.swift tests/ui.swift
import AppKit

final class FakeDrag: NSObject, NSDraggingInfo {
    let board: NSPasteboard
    init(_ b: NSPasteboard) { board = b }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { board }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

@main enum UITest {
    @MainActor static func main() {
        let board = NSPasteboard(name: .init("ui-test"))
        board.clearContents()
        board.writeObjects([NSURL(fileURLWithPath: "/tmp/å 1.pdf"), NSURL(fileURLWithPath: "/tmp/b.docx")])
        let view = DropView(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        var got: [String] = []
        view.onDrop = { got = $0.map(\.lastPathComponent) }
        precondition(view.draggingEntered(FakeDrag(board)) == .copy)
        precondition(view.performDragOperation(FakeDrag(board)))
        precondition(got == ["å 1.pdf", "b.docx"], "\(got)")

        let app = AppDelegate(), menu = NSMenu()
        func show(_ m: NSMenu, _ indent: String) {
            for i in m.items {
                print(indent + (i.isSeparatorItem ? "---" : (i.state == .on ? "✓ " : "") + i.title + (i.isEnabled ? "" : " [grå]") + (i.keyEquivalent.isEmpty ? "" : " ⌃⌥" + i.keyEquivalent.uppercased())))
                if let s = i.submenu { show(s, indent + "    ") }
            }
        }
        app.menuNeedsUpdate(menu)
        show(menu, "")
        // Slå på och av en inställning via menyvalet.
        func item() -> NSMenuItem { app.menuNeedsUpdate(menu); return menu.items.first { $0.title == "Klistra in i Claude direkt" }! }
        let before = item().state
        var i = item(); NSApplication.shared.sendAction(i.action!, to: i.target, from: i)
        precondition(item().state != before)
        i = item(); NSApplication.shared.sendAction(i.action!, to: i.target, from: i)
        precondition(item().state == before)
        print("UI-TEST OK")
    }
}

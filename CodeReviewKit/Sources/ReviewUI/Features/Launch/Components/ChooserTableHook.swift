import AppKit
import SwiftUI

/// The chooser's `List` as AppKit holds it: one click on a row opens it, and the table draws no
/// highlight of its own — each card segment draws its row's, inside the card's shape.
///
/// No SwiftUI gesture sees a click inside a list row — the table's mouse tracking swallows it — so
/// the click arrives as the table's own single-click action, handed on to SwiftUI's first.
struct ChooserTableHook: NSViewRepresentable {
    /// The row this hook sits in, opened.
    var onClick: () -> Void

    func makeNSView(context: Context) -> HookView { HookView() }

    func updateNSView(_ view: HookView, context: Context) {
        view.onClick = onClick
        view.attach()
    }

    final class HookView: NSView {
        var onClick: () -> Void = {}

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func attach() {
            guard let table = sequence(first: superview, next: { $0?.superview }).lazy
                .compactMap({ $0 as? NSTableView }).first
            else { return }
            table.selectionHighlightStyle = .none
            guard !(table.target is RowClick) else { return }
            let click = RowClick(forwardingTo: table)
            table.target = click
            table.action = #selector(RowClick.clicked(_:))
        }
    }

    /// The table's single-click action, kept alive by the table it was installed on.
    @MainActor
    final class RowClick: NSObject {
        private weak var originalTarget: NSObject?
        private let originalAction: Selector?

        init(forwardingTo table: NSTableView) {
            originalTarget = table.target as? NSObject
            originalAction = table.action
            super.init()
            objc_setAssociatedObject(table, &RowClick.key, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }

        @objc func clicked(_ table: NSTableView) {
            if let originalAction { _ = originalTarget?.perform(originalAction, with: table) }
            // A double-click's second click: the first one already opened the row.
            guard (NSApp.currentEvent?.clickCount ?? 1) <= 1 else { return }
            open(row: table.clickedRow, in: table)
        }

        /// Reaches only a row that carries a hook — never a header, a tip or empty space.
        func open(row: Int, in table: NSTableView) {
            guard row >= 0,
                  let view = table.rowView(atRow: row, makeIfNecessary: false),
                  let hook = Self.hook(in: view)
            else { return }
            hook.onClick()
        }

        private static func hook(in view: NSView) -> HookView? {
            (view as? HookView) ?? view.subviews.lazy.compactMap(hook).first
        }

        private static var key: UInt8 = 0
    }
}

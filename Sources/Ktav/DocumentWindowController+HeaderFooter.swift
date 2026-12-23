import AppKit
import KtavCore

/// Header/footer commands that need the window: they act on the page with the insertion point.
/// The responder-chain entry points (`editHeader:`, `insertPageNumber:`…) are implemented by
/// `KtavDocument`, which validates them and forwards here.
extension DocumentWindowController {

    /// Insert ▸ Header ▸ Edit Header (or Footer): edit it in place on the current page. Switches
    /// to Print Layout first, as Word does.
    func beginEditingHeaderFooter(_ area: HeaderFooterArea) {
        if engine.mode != .page { setMode(.page) }
        if let e = engine.headerFooterEditing, e.slot.area == area {
            engine.beginHeaderFooterEditing(area, pageIndex: e.pageIndex)
        } else {
            engine.beginHeaderFooterEditing(area, pageIndex: engine.currentPageIndex())
        }
        refreshAll()
    }

    /// Close Header and Footer: back to the body.
    func endEditingHeaderFooter() {
        engine.endHeaderFooterEditing()
        refreshAll()
    }

    var isEditingHeaderFooter: Bool { engine.isEditingHeaderFooter }
}

import AppKit
import XCTest
@testable import Ktav

final class InterfaceTests: XCTestCase {
    private func capture(_ view: NSView, _ name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["KTAV_UI_OUT"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
    }

    func testGallerySelection() throws {
        _ = NSApplication.shared
        let gallery = TemplateGallery()
        let content = try XCTUnwrap(gallery.window?.contentView)
        content.layoutSubtreeIfNeeded()
        let cards = content.subviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
            .compactMap { $0 as? NSButton }.filter { $0.image != nil }
        XCTAssertEqual(cards.count, DocumentTemplate.allCases.count)
        for card in cards {
            card.performClick(nil)
            XCTAssertEqual(gallery.selected.rawValue, card.tag)
            XCTAssertEqual(cards.filter { $0.state == .on }.count, 1)
        }
        try capture(content, "gallery")
    }

    func testRibbonWidthsAndContext() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "KtavRibbonTab")
        defer { defaults.set(saved, forKey: "KtavRibbonTab") }
        let doc = KtavDocument()
        let wc = DocumentWindowController(document: doc)
        doc.addWindowController(wc)
        defer { wc.engine.detach() }
        let window = try XCTUnwrap(wc.window)
        let editor = wc.engine.textViews[0]
        window.makeFirstResponder(editor)
        let tabs = try XCTUnwrap(wc.ribbon.subviews.compactMap { $0 as? NSSegmentedControl }.first)
        XCTAssertEqual(tabs.segmentCount, 6)
        editor.insertTable(rows: 2, columns: 2)
        wc.refreshAll()
        XCTAssertEqual(tabs.segmentCount, 7)
        for width in [900, 1010, 1120, 1180, 900] {
            window.setContentSize(NSSize(width: width, height: 680))
            window.appearance = NSAppearance(named: width == 900 ? .darkAqua : .aqua)
            for index in 0..<tabs.segmentCount {
                tabs.selectedSegment = index
                tabs.sendAction(tabs.action, to: tabs.target)
                window.contentView?.layoutSubtreeIfNeeded()
                let row = try XCTUnwrap(wc.ribbon.subviews.compactMap { $0 as? NSStackView }
                    .first { !$0.isHidden && $0.frame.height == 32 })
                if index == 0 {
                    XCTAssertEqual(wc.ribbon.bounds.width, CGFloat(width), accuracy: 1)
                    let more = try XCTUnwrap(row.arrangedSubviews.first { $0.toolTip == L("More Formatting") } as? NSPopUpButton)
                    XCTAssertEqual(more.isHidden, width >= 1180)
                    let commands = more.itemArray.dropFirst().filter { !$0.isHidden }
                    XCTAssertEqual(commands.count, width < 1010 ? 8 : width < 1180 ? 5 : 0)
                    if width < 1010 {
                        let styles = try XCTUnwrap(commands.first?.submenu)
                        XCTAssertEqual(styles.items.first?.identifier?.rawValue, "applyStyleFromSender:")
                        XCTAssertNotNil(styles.items.first?.representedObject)
                    }
                }
                XCTAssertTrue(row.detachedViews.allSatisfy(\.isHidden), "Tab \(index), width \(width)")
                for view in row.arrangedSubviews where !view.isHidden {
                    XCTAssertTrue(wc.ribbon.bounds.contains(view.convert(view.bounds, to: wc.ribbon)), "Tab \(index) at \(width): \(view.toolTip ?? "") \(view.frame)")
                }
                try capture(wc.ribbon, "ribbon-\(width)-\(index)")
            }
        }
        editor.setSelectedRange(NSRange(location: doc.textStorage.length, length: 0))
        wc.refreshAll()
        XCTAssertEqual(tabs.segmentCount, 6)
        XCTAssertEqual(tabs.selectedSegment, 0)
    }
}

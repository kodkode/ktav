import AppKit
import KtavCore

final class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        // Allow window tabs (Window ▸ Merge All Windows) like other document apps.
        NSWindow.allowsAutomaticWindowTabbing = true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Warm the font lists off the critical path so the ribbon's font menu opens quickly.
        TextDefaults.warmHebrewCapableFamiliesInBackground()
        DispatchQueue.main.async {
            _ = FontMenus.families
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: - App-level actions

    @objc func showPreferences(_ sender: Any?) {
        PreferencesWindowController.shared.showWindow(sender)
        PreferencesWindowController.shared.window?.makeKeyAndOrderFront(sender)
    }

    @objc func showSpecialCharacters(_ sender: Any?) {
        SpecialCharactersPanel.shared.show()
    }

    @objc func showAboutKtav(_ sender: Any?) {
        let credits = NSAttributedString(
            string: L("A free word processor for macOS with full Hebrew (right-to-left) and English support.") +
                "\n\n" + L("Opens and saves Word (.docx), .doc, OpenDocument, RTF, HTML and plain text."),
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: isHebrewUI ? "כתב · Ktav" : "Ktav · כתב",
            .credits: credits,
        ])
    }

    @objc func showKeyboardShortcuts(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = L("Keyboard Shortcuts")
        let rows: [(String, String?)] = [
            (L("Right-to-left paragraph"), "⌃⌘→"),
            (L("Left-to-right paragraph"), "⌃⌘←"),
            (L("Right-to-left paragraph: Ctrl + Right Shift (like Word on Windows)"), nil),
            (L("Left-to-right paragraph: Ctrl + Left Shift (like Word on Windows)"), nil),
            (L("Bold / Italic / Underline"), "⌘B / ⌘I / ⌘U"),
            (L("Align left / center / right / justify"), "⌘L / ⌘E / ⌘R / ⌘J"),
            (L("Grow / shrink font"), "⇧⌘> / ⇧⌘<"),
            (L("Superscript / subscript"), "⇧⌘= / ⌘="),
            (L("Font… / Paragraph…"), "⌘D / ⌥⌘M"),
            (L("Page break"), "⌘↩"),
            (L("Line break"), "⇧↩"),
            (L("Insert link"), "⌘K"),
            (L("Search in the document / Find and replace"), "⌘F / ⌥⌘F"),
            (L("Search in Sidebar"), "⇧⌘F"),
            (L("Find next / previous"), "⌘G / ⇧⌘G"),
            (L("Heading 1…3"), "⌥⌘1…3"),
            (L("Normal style"), "⇧⌘N"),
            (L("Show formatting marks"), "⌘8"),
            (L("Print Layout / Draft"), "⌥⌘P / ⌥⌘N"),
            (L("Ruler / Ribbon"), "⌃⌘R / ⌥⌘R"),
            (L("Zoom in / out"), "⌃⌘= / ⌃⌘-"),
        ]
        // Keys are wrapped in a first-strong isolate so they keep their order inside Hebrew text.
        alert.informativeText = rows.map { row -> String in
            guard let keys = row.1 else { return row.0 }
            return "\(row.0):  \u{2068}\(keys)\u{2069}"
        }.joined(separator: "\n")
        alert.runModal()
    }

    @objc func openReadme(_ sender: Any?) {
        let name = isHebrewUI ? "README.he" : "README"
        if let url = Bundle.main.url(forResource: name, withExtension: "md") ??
            Bundle.main.url(forResource: "README", withExtension: "md") {
            NSWorkspace.shared.open(url)
        }
    }
}

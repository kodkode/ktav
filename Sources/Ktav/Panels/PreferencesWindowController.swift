import AppKit
import KtavCore

/// Ktav ▸ Settings.
final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    static let shared = PreferencesWindowController()

    private var settings: KtavSettings { .shared }
    private var language: NSPopUpButton!
    private var direction: NSPopUpButton!
    private var font: NSPopUpButton!
    private var fontSize: NSTextField!
    private var paper: NSPopUpButton!
    private var units: NSPopUpButton!
    private var ctrlShift: NSButton!
    private var spelling: NSButton!
    private var smartQuotes: NSButton!
    private var officeTheme: NSPopUpButton!

    private static let languages: [UILanguage] = [.system, .english, .hebrew]
    private static let directions: [DirectionPreference] = [.automatic, .rightToLeft, .leftToRight]
    private static let unitChoices: [MeasurementUnit] = [.centimeters, .inches]
    private static let themes: [OfficeTheme] = [.colorful, .lightGray]

    private init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                         styleMask: [.titled, .closable], backing: .buffered, defer: true)
        w.title = L("Settings")
        super.init(window: w)
        w.delegate = self
        build()
        if let content = w.contentView {
            content.layoutSubtreeIfNeeded()
            w.setContentSize(content.fittingSize)
        }
        w.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        let s = settings
        language = SheetController.popup([L("System default"), "English", "עברית"],
                                         selected: Self.languages.firstIndex(of: s.uiLanguage) ?? 0)
        language.target = self
        language.action = #selector(languageChanged(_:))

        direction = SheetController.popup([L("Automatic (by first letter)"), L("Right to Left (Hebrew)"), L("Left to Right (English)")],
                                          selected: Self.directions.firstIndex(of: s.defaultDirection) ?? 0)
        direction.target = self
        direction.action = #selector(changed(_:))

        font = NSPopUpButton(frame: .zero, pullsDown: false)
        let families = TextDefaults.hebrewCapableFamilies
        font.addItems(withTitles: families.isEmpty ? ["Arial"] : families)
        if font.item(withTitle: s.defaultFontFamily) == nil { font.addItem(withTitle: s.defaultFontFamily) }
        font.selectItem(withTitle: s.defaultFontFamily)
        font.target = self
        font.action = #selector(changed(_:))

        fontSize = SheetController.numberField(s.defaultFontSize, width: 50)
        fontSize.target = self
        fontSize.action = #selector(changed(_:))

        paper = SheetController.popup(PaperSize.allCases.map { $0.displayName },
                                      selected: PaperSize.allCases.firstIndex(of: s.defaultPaper) ?? 0)
        paper.target = self
        paper.action = #selector(changed(_:))

        units = SheetController.popup([L("Centimeters"), L("Inches")], selected: Self.unitChoices.firstIndex(of: s.units) ?? 0)
        units.target = self
        units.action = #selector(changed(_:))

        officeTheme = SheetController.popup([L("Colorful"), L("Light Gray")],
                                            selected: Self.themes.firstIndex(of: WordTheme.theme) ?? 0)
        officeTheme.target = self
        officeTheme.action = #selector(themeChanged(_:))

        ctrlShift = NSButton(checkboxWithTitle: L("Ctrl + Right/Left Shift switches paragraph direction (like Word on Windows)"),
                             target: self, action: #selector(changed(_:)))
        ctrlShift.state = s.ctrlShiftSwitchesDirection ? .on : .off
        spelling = NSButton(checkboxWithTitle: L("Check spelling while typing"), target: self, action: #selector(changed(_:)))
        spelling.state = s.spellCheck ? .on : .off
        smartQuotes = NSButton(checkboxWithTitle: L("Smart quotes and dashes (turn off for Hebrew ״ and ׳)"),
                               target: self, action: #selector(changed(_:)))
        smartQuotes.state = s.smartQuotes ? .on : .off

        let fontRow = NSStackView(views: [font, fontSize, SheetController.label(L("pt"))])
        fontRow.orientation = .horizontal
        fontRow.spacing = 6

        let grid = SheetController.grid([
            [SheetController.label(L("Interface language:")), language],
            [SheetController.label(L("Office theme:")), officeTheme],
            [SheetController.label(L("New paragraph direction:")), direction],
            [SheetController.label(L("Default font:")), fontRow],
            [SheetController.label(L("Default page size:")), paper],
            [SheetController.label(L("Measurement units:")), units],
            [NSView(), ctrlShift],
            [NSView(), spelling],
            [NSView(), smartQuotes],
        ])
        let note = NSTextField(wrappingLabelWithString: L("Font, direction and page size apply to new documents. A new interface language takes effect after Ktav restarts."))
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.preferredMaxLayoutWidth = 470

        let stack = NSStackView(views: [grid, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window?.contentView = stack
    }

    @objc private func changed(_ sender: Any?) {
        let s = settings
        s.defaultDirection = Self.directions[max(0, direction.indexOfSelectedItem)]
        if let f = font.titleOfSelectedItem { s.defaultFontFamily = f }
        if fontSize.doubleValue > 0 {
            s.defaultFontSize = fontSize.doubleValue
            // The size in force (sizes outside 6–144 pt are brought into that range).
            if fontSize.currentEditor() == nil, fontSize.doubleValue != s.defaultFontSize { fontSize.doubleValue = s.defaultFontSize }
        }
        s.defaultPaper = PaperSize.allCases[max(0, paper.indexOfSelectedItem)]
        s.units = Self.unitChoices[max(0, units.indexOfSelectedItem)]
        s.ctrlShiftSwitchesDirection = ctrlShift.state == .on
        s.spellCheck = spelling.state == .on
        s.smartQuotes = smartQuotes.state == .on
    }

    /// A font size typed without pressing Return is kept when the window closes (the field sends
    /// its action only on Return).
    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
        changed(nil)
        fontSize.abortEditing()   // text the field refused
        fontSize.doubleValue = settings.defaultFontSize
    }

    @objc private func themeChanged(_ sender: Any?) {
        WordTheme.setTheme(Self.themes[max(0, officeTheme.indexOfSelectedItem)])
    }

    @objc private func languageChanged(_ sender: Any?) {
        let lang = Self.languages[max(0, language.indexOfSelectedItem)]
        guard lang != settings.uiLanguage else { return }
        settings.uiLanguage = lang
        let alert = NSAlert()
        alert.messageText = L("Restart Ktav to change the interface language?")
        alert.informativeText = L("Your open documents will be saved automatically.")
        alert.addButton(withTitle: L("Restart Now"))
        alert.addButton(withTitle: L("Later"))
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Self.relaunch()
        }
    }

    /// Quits and starts Ktav again, reopening the saved documents. The helper waits until this
    /// process has really exited (a save prompt can delay quitting); if quitting is cancelled it
    /// gives up after a minute instead of relaunching unexpectedly later.
    static func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let documents = NSDocumentController.shared.documents.compactMap { $0.fileURL?.path }
        let script = """
            i=0
            while /bin/kill -0 \(pid) 2>/dev/null && [ $i -lt 300 ]; do /bin/sleep 0.2; i=$((i+1)); done
            /bin/kill -0 \(pid) 2>/dev/null || /usr/bin/open -a "$0" "$@"
            """
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", script, Bundle.main.bundlePath] + documents
        try? task.run()
        NSApp.terminate(nil)
    }
}

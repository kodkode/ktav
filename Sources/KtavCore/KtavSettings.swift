import Foundation

public enum DirectionPreference: String, CaseIterable, Codable, Sendable {
    case automatic      // decided by the first strong character of each paragraph (UBA P2/P3)
    case rightToLeft
    case leftToRight
}

public enum UILanguage: String, CaseIterable, Codable, Sendable {
    case system
    case english = "en"
    case hebrew = "he"
}

/// User preferences, persisted in UserDefaults.
public final class KtavSettings {
    public static let shared = KtavSettings(defaults: .standard)

    public enum Key {
        public static let fontFamily = "KtavDefaultFontFamily"
        public static let fontSize = "KtavDefaultFontSize"
        public static let direction = "KtavDefaultDirection"
        public static let paper = "KtavDefaultPaper"
        public static let units = "KtavUnits"
        public static let ctrlShift = "KtavCtrlShiftDirection"
        public static let smartQuotes = "KtavSmartQuotes"
        public static let spellCheck = "KtavSpellCheck"
        public static let uiLanguage = "KtavUILanguage"
        public static let showRuler = "KtavShowRuler"
        public static let defaultSaveFormat = "KtavDefaultSaveFormat"
        public static let officeTheme = "KtavOfficeTheme"
    }

    public let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        #if canImport(Darwin)
        let region = Locale.current.region?.identifier
        #else
        let region = Locale.current.regionCode
        #endif
        defaults.register(defaults: [
            Key.fontFamily: "Arial",
            Key.fontSize: 12.0,
            Key.direction: Self.isHebrewUser(region: region) ? DirectionPreference.rightToLeft.rawValue
                                                             : DirectionPreference.automatic.rawValue,
            Key.paper: PaperSize.defaultFor(regionCode: region).rawValue,
            Key.units: (region == "US" ? MeasurementUnit.inches : MeasurementUnit.centimeters).rawValue,
            Key.ctrlShift: true,
            Key.smartQuotes: false,
            Key.spellCheck: true,
            Key.uiLanguage: UILanguage.system.rawValue,
            Key.showRuler: true,
            Key.defaultSaveFormat: "docx",
        ])
    }

    /// A Hebrew writer: Hebrew is one of the Mac's preferred languages (system-wide, not Ktav's own
    /// interface override), or the Mac's region is Israel. Such users get right-to-left paragraphs
    /// by default, as in Hebrew Word; "Automatic" would turn a Hebrew sentence that starts with an
    /// English word into a left-to-right paragraph.
    public static func isHebrewUser(region: String?, systemLanguages: [String]? = nil) -> Bool {
        let languages = systemLanguages
            ?? (UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String])
            ?? Locale.preferredLanguages
        return region?.uppercased() == "IL" || languages.contains { $0.hasPrefix("he") || $0.hasPrefix("iw") }
    }

    public var defaultFontFamily: String {
        get { defaults.string(forKey: Key.fontFamily) ?? "Arial" }
        set { defaults.set(newValue, forKey: Key.fontFamily) }
    }
    public var defaultFontSize: Double {
        get { let v = defaults.double(forKey: Key.fontSize); return v > 0 ? v : 12 }
        set { defaults.set(max(6, min(144, newValue)), forKey: Key.fontSize) }
    }
    public var defaultDirection: DirectionPreference {
        get { DirectionPreference(rawValue: defaults.string(forKey: Key.direction) ?? "") ?? .automatic }
        set { defaults.set(newValue.rawValue, forKey: Key.direction) }
    }
    public var defaultPaper: PaperSize {
        get { PaperSize(rawValue: defaults.string(forKey: Key.paper) ?? "") ?? .a4 }
        set { defaults.set(newValue.rawValue, forKey: Key.paper) }
    }
    public var units: MeasurementUnit {
        get { MeasurementUnit(rawValue: defaults.string(forKey: Key.units) ?? "") ?? .centimeters }
        set { defaults.set(newValue.rawValue, forKey: Key.units) }
    }
    public var ctrlShiftSwitchesDirection: Bool {
        get { defaults.bool(forKey: Key.ctrlShift) }
        set { defaults.set(newValue, forKey: Key.ctrlShift) }
    }
    public var smartQuotes: Bool {
        get { defaults.bool(forKey: Key.smartQuotes) }
        set { defaults.set(newValue, forKey: Key.smartQuotes) }
    }
    public var spellCheck: Bool {
        get { defaults.bool(forKey: Key.spellCheck) }
        set { defaults.set(newValue, forKey: Key.spellCheck) }
    }
    public var showRuler: Bool {
        get { defaults.bool(forKey: Key.showRuler) }
        set { defaults.set(newValue, forKey: Key.showRuler) }
    }
    /// Window chrome colours, like Word's Office Theme setting: "colorful" (blue title bar and
    /// tabs) or "lightGray" (Word 365's light title bar).
    public var officeTheme: String {
        get { defaults.string(forKey: Key.officeTheme) ?? "colorful" }
        set { defaults.set(newValue, forKey: Key.officeTheme) }
    }

    /// Interface language. Changing it writes `AppleLanguages` for this app only; it takes effect
    /// on the next launch.
    public var uiLanguage: UILanguage {
        get { UILanguage(rawValue: defaults.string(forKey: Key.uiLanguage) ?? "") ?? .system }
        set {
            defaults.set(newValue.rawValue, forKey: Key.uiLanguage)
            switch newValue {
            case .system: defaults.removeObject(forKey: "AppleLanguages")
            case .english: defaults.set(["en"], forKey: "AppleLanguages")
            case .hebrew: defaults.set(["he"], forKey: "AppleLanguages")
            }
        }
    }

    public var defaultGeometry: PageGeometry { PageGeometry(paper: defaultPaper) }
}

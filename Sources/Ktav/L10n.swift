import Foundation

/// Localised UI string. Keys are the English text, so a missing translation falls back to English.
/// Translations live in Resources/<lang>.lproj/Localizable.strings.
func L(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}

/// True when the app is running with the Hebrew interface.
var isHebrewUI: Bool {
    Bundle.main.preferredLocalizations.first?.hasPrefix("he") ?? false
}

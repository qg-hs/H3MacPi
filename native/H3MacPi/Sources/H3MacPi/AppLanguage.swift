import Foundation

/// The app's UI language. The default is Simplified Chinese, whatever the
/// system language is; the choice is kept for the next launch.
enum AppLanguage: String, CaseIterable, Identifiable {
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-HK"
    case english = "en"

    static let defaultsKey = "H3MacPi.language"

    var id: String { rawValue }

    /// The names are shown in their own language, not translated.
    var label: String {
        switch self {
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        }
    }

    var locale: Locale { Locale(identifier: rawValue) }

    static var selected: AppLanguage {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
              let language = AppLanguage(rawValue: raw) else {
            return .simplifiedChinese
        }
        return language
    }

    /// Forces the bundle's language before any localized string is read.
    /// Call this first in the app's init.
    static func applyAtLaunch() {
        UserDefaults.standard.set([selected.rawValue], forKey: "AppleLanguages")
    }

    /// Saves the choice. The interface changes after the next launch.
    static func set(_ language: AppLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: defaultsKey)
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
    }
}

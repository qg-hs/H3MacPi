import Foundation

/// The helper's UI language. The default is Simplified Chinese, whatever
/// the system language is; the choice is kept for the next launch.
enum StudioLanguage: String, CaseIterable, Identifiable {
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-HK"
    case english = "en"

    static let defaultsKey = "H3PromptStudio.language"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        }
    }

    static var selected: StudioLanguage {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
              let language = StudioLanguage(rawValue: raw) else {
            return .simplifiedChinese
        }
        return language
    }

    static func applyAtLaunch() {
        UserDefaults.standard.set([selected.rawValue], forKey: "AppleLanguages")
    }

    static func set(_ language: StudioLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: defaultsKey)
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
    }
}

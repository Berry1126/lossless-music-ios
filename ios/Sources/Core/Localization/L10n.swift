import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case ja = "ja"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:
            return L10n.t("跟随系统", "システムに従う")
        case .zhHans:
            return "简体中文"
        case .ja:
            return "日本語"
        }
    }
}

enum L10n {
    static let storageKey = "dlmusic.language"

    static func resolvedLanguage() -> AppLanguage {
        let saved = UserDefaults.standard.string(forKey: storageKey) ?? AppLanguage.system.rawValue
        if saved == AppLanguage.ja.rawValue {
            return .ja
        }
        if saved == AppLanguage.zhHans.rawValue {
            return .zhHans
        }
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? ""
        if preferred.hasPrefix("ja") {
            return .ja
        }
        return .zhHans
    }

    static func t(_ zh: String, _ ja: String) -> String {
        resolvedLanguage() == .ja ? ja : zh
    }
}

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

private final class L10nCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: AppLanguage

    init() {
        self.cached = Self.resolveFromSystem()
    }

    static func resolveFromSystem(_ override: AppLanguage? = nil) -> AppLanguage {
        let lang = override ?? {
            let saved = UserDefaults.standard.string(forKey: L10n.storageKey) ?? AppLanguage.system.rawValue
            return AppLanguage(rawValue: saved) ?? .system
        }()
        if lang == .ja { return .ja }
        if lang == .zhHans { return .zhHans }
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? ""
        return preferred.hasPrefix("ja") ? .ja : .zhHans
    }

    func get() -> AppLanguage {
        lock.lock()
        let val = cached
        lock.unlock()
        return val
    }

    func set(_ language: AppLanguage) {
        let resolved = Self.resolveFromSystem(language)
        lock.lock()
        cached = resolved
        lock.unlock()
    }
}

enum L10n {
    static let storageKey = "dlmusic.language"
    private static let cache = L10nCache()

    static func setLanguage(_ language: AppLanguage) {
        cache.set(language)
    }

    static func resolvedLanguage() -> AppLanguage {
        cache.get()
    }

    static func t(_ zh: String, _ ja: String) -> String {
        cache.get() == .ja ? ja : zh
    }
}

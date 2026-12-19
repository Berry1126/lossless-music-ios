import Foundation

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private enum Keys {
        static let baseURL = "dlmusic.baseURL"
        static let preferredPlayQuality = "dlmusic.preferredPlayQuality"
        static let preferredDownloadQuality = "dlmusic.preferredDownloadQuality"
        static let autoSyncPlaybackState = "dlmusic.autoSyncPlaybackState"
        static let showTranslatedLyrics = "dlmusic.showTranslatedLyrics"
        static let lockScreenLyricsEnabled = "dlmusic.lockScreenLyricsEnabled"
        static let miniPlayerLyricsEnabled = "dlmusic.miniPlayerLyricsEnabled"
        static let aggressivePrebufferEnabled = "dlmusic.aggressivePrebufferEnabled"
        static let appLanguage = L10n.storageKey
    }

    @Published var baseURL: String {
        didSet {
            UserDefaults.standard.set(baseURL, forKey: Keys.baseURL)
            let val = baseURL
            Task { await APIClient.shared.setBaseURL(val) }
        }
    }

    @Published var preferredPlayQuality: String {
        didSet { UserDefaults.standard.set(preferredPlayQuality, forKey: Keys.preferredPlayQuality) }
    }

    @Published var preferredDownloadQuality: String {
        didSet { UserDefaults.standard.set(preferredDownloadQuality, forKey: Keys.preferredDownloadQuality) }
    }

    @Published var autoSyncPlaybackState: Bool {
        didSet { UserDefaults.standard.set(autoSyncPlaybackState, forKey: Keys.autoSyncPlaybackState) }
    }

    @Published var showTranslatedLyrics: Bool {
        didSet {
            UserDefaults.standard.set(showTranslatedLyrics, forKey: Keys.showTranslatedLyrics)
            AudioPlayerManager.shared.refreshNowPlayingInfo()
        }
    }

    @Published var lockScreenLyricsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(lockScreenLyricsEnabled, forKey: Keys.lockScreenLyricsEnabled)
            AudioPlayerManager.shared.refreshNowPlayingInfo()
        }
    }

    @Published var miniPlayerLyricsEnabled: Bool {
        didSet { UserDefaults.standard.set(miniPlayerLyricsEnabled, forKey: Keys.miniPlayerLyricsEnabled) }
    }

    @Published var aggressivePrebufferEnabled: Bool {
        didSet {
            UserDefaults.standard.set(aggressivePrebufferEnabled, forKey: Keys.aggressivePrebufferEnabled)
            if !aggressivePrebufferEnabled {
                AudioStreamCache.shared.cancelAllPrefetches()
            }
        }
    }

    @Published var appLanguage: AppLanguage {
        didSet {
            UserDefaults.standard.set(appLanguage.rawValue, forKey: Keys.appLanguage)
            L10n.setLanguage(appLanguage)
        }
    }

    private init() {
        let savedBase = UserDefaults.standard.string(forKey: Keys.baseURL) ?? RequestSigner.defaultBaseURL
        self.baseURL = savedBase.isEmpty ? RequestSigner.defaultBaseURL : savedBase
        self.preferredPlayQuality = UserDefaults.standard.string(forKey: Keys.preferredPlayQuality) ?? AudioQuality.sq.rawValue
        self.preferredDownloadQuality = UserDefaults.standard.string(forKey: Keys.preferredDownloadQuality) ?? AudioQuality.hires.rawValue
        if UserDefaults.standard.object(forKey: Keys.autoSyncPlaybackState) == nil {
            self.autoSyncPlaybackState = true
        } else {
            self.autoSyncPlaybackState = UserDefaults.standard.bool(forKey: Keys.autoSyncPlaybackState)
        }
        if UserDefaults.standard.object(forKey: Keys.showTranslatedLyrics) == nil {
            self.showTranslatedLyrics = true
        } else {
            self.showTranslatedLyrics = UserDefaults.standard.bool(forKey: Keys.showTranslatedLyrics)
        }
        if UserDefaults.standard.object(forKey: Keys.lockScreenLyricsEnabled) == nil {
            self.lockScreenLyricsEnabled = true
        } else {
            self.lockScreenLyricsEnabled = UserDefaults.standard.bool(forKey: Keys.lockScreenLyricsEnabled)
        }
        if UserDefaults.standard.object(forKey: Keys.miniPlayerLyricsEnabled) == nil {
            self.miniPlayerLyricsEnabled = true
        } else {
            self.miniPlayerLyricsEnabled = UserDefaults.standard.bool(forKey: Keys.miniPlayerLyricsEnabled)
        }
        if UserDefaults.standard.object(forKey: Keys.aggressivePrebufferEnabled) == nil {
            self.aggressivePrebufferEnabled = true
        } else {
            self.aggressivePrebufferEnabled = UserDefaults.standard.bool(forKey: Keys.aggressivePrebufferEnabled)
        }
        let savedLang = UserDefaults.standard.string(forKey: Keys.appLanguage) ?? AppLanguage.system.rawValue
        let initialLang = AppLanguage(rawValue: savedLang) ?? .system
        self.appLanguage = initialLang
        L10n.setLanguage(initialLang)
    }

    func resetBaseURL() {
        baseURL = RequestSigner.defaultBaseURL
    }
}

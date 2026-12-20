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
        static let streamCacheLimitGB = "dlmusic.streamCacheLimitGB"
        static let defaultSearchPlatform = "dlmusic.defaultSearchPlatform"
        static let appLanguage = L10n.storageKey
    }

    @Published var baseURL: String {
        didSet {
            guard baseURL != oldValue else { return }
            UserDefaults.standard.set(baseURL, forKey: Keys.baseURL)
            let val = baseURL
            Task { await APIClient.shared.setBaseURL(val) }
        }
    }

    @Published var preferredPlayQuality: String {
        didSet {
            guard preferredPlayQuality != oldValue else { return }
            UserDefaults.standard.set(preferredPlayQuality, forKey: Keys.preferredPlayQuality)
        }
    }

    @Published var preferredDownloadQuality: String {
        didSet {
            guard preferredDownloadQuality != oldValue else { return }
            UserDefaults.standard.set(preferredDownloadQuality, forKey: Keys.preferredDownloadQuality)
        }
    }

    @Published var autoSyncPlaybackState: Bool {
        didSet {
            guard autoSyncPlaybackState != oldValue else { return }
            UserDefaults.standard.set(autoSyncPlaybackState, forKey: Keys.autoSyncPlaybackState)
        }
    }

    @Published var showTranslatedLyrics: Bool {
        didSet {
            guard showTranslatedLyrics != oldValue else { return }
            UserDefaults.standard.set(showTranslatedLyrics, forKey: Keys.showTranslatedLyrics)
            AudioPlayerManager.shared.refreshNowPlayingInfo()
        }
    }

    @Published var lockScreenLyricsEnabled: Bool {
        didSet {
            guard lockScreenLyricsEnabled != oldValue else { return }
            UserDefaults.standard.set(lockScreenLyricsEnabled, forKey: Keys.lockScreenLyricsEnabled)
            AudioPlayerManager.shared.refreshNowPlayingInfo()
        }
    }

    @Published var miniPlayerLyricsEnabled: Bool {
        didSet {
            guard miniPlayerLyricsEnabled != oldValue else { return }
            UserDefaults.standard.set(miniPlayerLyricsEnabled, forKey: Keys.miniPlayerLyricsEnabled)
        }
    }

    @Published var aggressivePrebufferEnabled: Bool {
        didSet {
            guard aggressivePrebufferEnabled != oldValue else { return }
            UserDefaults.standard.set(aggressivePrebufferEnabled, forKey: Keys.aggressivePrebufferEnabled)
            if !aggressivePrebufferEnabled {
                AudioStreamCache.shared.cancelAllPrefetches()
            }
        }
    }

    @Published var streamCacheLimitGB: Int {
        didSet {
            guard streamCacheLimitGB != oldValue else { return }
            UserDefaults.standard.set(streamCacheLimitGB, forKey: Keys.streamCacheLimitGB)
            AudioStreamCache.shared.updateMaxCacheLimit(gb: streamCacheLimitGB)
        }
    }

    @Published var defaultSearchPlatform: MusicPlatform {
        didSet {
            guard defaultSearchPlatform != oldValue else { return }
            UserDefaults.standard.set(defaultSearchPlatform.rawValue, forKey: Keys.defaultSearchPlatform)
        }
    }

    @Published var appLanguage: AppLanguage {
        didSet {
            guard appLanguage != oldValue else { return }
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
        let initialCacheGB: Int
        if UserDefaults.standard.object(forKey: Keys.streamCacheLimitGB) == nil {
            initialCacheGB = 1
        } else {
            let stored = UserDefaults.standard.integer(forKey: Keys.streamCacheLimitGB)
            initialCacheGB = stored <= 0 ? 0 : min(10, stored)
        }
        self.streamCacheLimitGB = initialCacheGB
        AudioStreamCache.shared.updateMaxCacheLimit(gb: initialCacheGB)

        let savedSearchPlat = UserDefaults.standard.string(forKey: Keys.defaultSearchPlatform) ?? MusicPlatform.netease.rawValue
        self.defaultSearchPlatform = MusicPlatform(rawValue: savedSearchPlat) ?? .netease

        let savedLang = UserDefaults.standard.string(forKey: Keys.appLanguage) ?? AppLanguage.system.rawValue
        let initialLang = AppLanguage(rawValue: savedLang) ?? .system
        self.appLanguage = initialLang
        L10n.setLanguage(initialLang)
    }

    func resetBaseURL() {
        baseURL = RequestSigner.defaultBaseURL
    }
}

import Foundation

@MainActor
final class AuthStore: ObservableObject {
    static let shared = AuthStore()

    @Published private(set) var authMe: AuthMeData?
    @Published private(set) var user: UserDto?
    @Published private(set) var quota: QuotaDto?
    @Published private(set) var favoritesSet: Set<String> = []
    @Published private(set) var favoriteTracks: [TrackDto] = []
    @Published private(set) var playlists: [UserPlaylistDto] = []
    @Published private(set) var announcement: AnnouncementDto?
    @Published private(set) var platformStatus: PlatformStatusData?
    @Published private(set) var isLoading: Bool = false
    @Published var kickedBannerMessage: String?

    private let authSnapshotKey = "dlmusic.auth_me_snapshot_v1"

    var isAuthenticated: Bool {
        authMe?.authenticated == true || user != nil
    }

    private init() {
        CookieStore.shared.hydrateSharedCookieStorage()
        if let data = UserDefaults.standard.data(forKey: authSnapshotKey),
           let cached = try? JSONDecoder().decode(AuthMeData.self, from: data),
           cached.authenticated,
           cached.user != nil {
            self.authMe = cached
            self.user = cached.user
            self.quota = cached.quota
        }

        NotificationCenter.default.addObserver(
            forName: .dlAuthInvalidated,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let msg = note.userInfo?["message"] as? String
            Task { @MainActor in
                self?.handleAuthInvalidated(message: msg)
            }
        }
    }

    private func saveAuthSnapshot(_ me: AuthMeData?) {
        if let me = me, me.authenticated, me.user != nil,
           let encoded = try? JSONEncoder().encode(me) {
            UserDefaults.standard.set(encoded, forKey: authSnapshotKey)
        } else if me == nil || me?.authenticated == false {
            UserDefaults.standard.removeObject(forKey: authSnapshotKey)
        }
    }

    func bootstrap() async {
        isLoading = true
        defer { isLoading = false }
        CookieStore.shared.hydrateSharedCookieStorage()
        do {
            let data = try await APIClient.shared.bootstrap()
            if let authData = data.auth {
                authMe = authData
                user = authData.user
                quota = authData.quota
                saveAuthSnapshot(authData)
            } else {
                await refreshAuth()
            }
            if let ann = data.announcement { announcement = ann }
            if let ps = data.platformStatus { platformStatus = ps }
            if isAuthenticated {
                await refreshUserLibrary()
            }
        } catch {
            await refreshAuth()
        }
    }

    func refreshAuth() async {
        do {
            let me = try await APIClient.shared.authMe()
            authMe = me
            user = me.user
            quota = me.quota
            saveAuthSnapshot(me)
            if me.authenticated {
                await refreshUserLibrary()
            }
        } catch {
            // Keep existing state on transient error
        }
    }

    func refreshUserLibrary() async {
        async let favTask: Void = refreshFavorites()
        async let plTask: Void = refreshPlaylists()
        _ = await (favTask, plTask)
    }

    func refreshFavorites() async {
        do {
            let data = try await APIClient.shared.favorites()
            favoriteTracks = data.items
            var set = Set(data.keys)
            for item in data.items {
                set.insert(item.effectiveTrackKey)
            }
            favoritesSet = set
        } catch {
            // Optional when logged out
        }
    }

    func refreshPlaylists() async {
        do {
            let data = try await APIClient.shared.userPlaylists()
            playlists = data.items
        } catch {
            // Optional when logged out
        }
    }

    func refreshQuota() async {
        do {
            quota = try await APIClient.shared.userQuota()
        } catch {
            // Ignore
        }
    }

    func login(account: String, password: String) async throws {
        let data = try await APIClient.shared.login(account: account, password: password)
        user = data.user
        quota = data.quota
        kickedBannerMessage = nil
        await refreshAuth()
    }

    func register(account: String, password: String, inviteCode: String?, nickname: String?) async throws {
        let data = try await APIClient.shared.register(account: account, password: password, inviteCode: inviteCode, nickname: nickname)
        user = data.user
        quota = data.quota
        kickedBannerMessage = nil
        await refreshAuth()
    }

    func logout() async {
        _ = try? await APIClient.shared.logout()
        UserDefaults.standard.removeObject(forKey: authSnapshotKey)
        user = nil
        quota = nil
        favoriteTracks = []
        favoritesSet = []
        playlists = []
        if let existing = authMe {
            authMe = try? JSONDecoder().decode(
                AuthMeData.self,
                from: JSONEncoder().encode(["authenticated": false, "require_login": existing.requireLogin ?? false])
            )
        } else {
            authMe = nil
        }
        await refreshAuth()
    }

    func oauthLoginURL(provider: String) async -> URL? {
        let base = await APIClient.shared.currentBaseURL()
        let path: String
        switch provider.lowercased() {
        case "github":
            path = "/api/auth/github/login?client=android"
        case "linuxdo":
            path = "/api/auth/linuxdo/login?client=android"
        default:
            return nil
        }
        return URL(string: base + path)
    }

    func handleOAuthCallback(url: URL) async -> Bool {
        guard url.scheme?.lowercased() == "dlmusic",
              url.host?.lowercased() == "auth" else {
            return false
        }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let code = comps?.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            return false
        }
        do {
            let data = try await APIClient.shared.exchangeOAuth(code: code)
            user = data.user
            quota = data.quota
            kickedBannerMessage = nil
            await refreshAuth()
            return true
        } catch {
            kickedBannerMessage = L10n.t("OAuth 登录失败: \(error.localizedDescription)", "OAuth ログインに失敗しました: \(error.localizedDescription)")
            return false
        }
    }

    func isFavorite(_ track: TrackDto) -> Bool {
        let key = track.effectiveTrackKey
        return !key.isEmpty && favoritesSet.contains(key)
    }

    func toggleFavorite(_ track: TrackDto) async {
        let key = track.effectiveTrackKey
        let wasLiked = isFavorite(track)
        if wasLiked {
            favoritesSet.remove(key)
            favoriteTracks.removeAll { $0.effectiveTrackKey == key }
        } else if !key.isEmpty {
            favoritesSet.insert(key)
            favoriteTracks.insert(track, at: 0)
        }
        do {
            let res = try await APIClient.shared.toggleFavorite(track: track)
            if let liked = res.liked {
                if liked {
                    favoritesSet.insert(key)
                } else {
                    favoritesSet.remove(key)
                    favoriteTracks.removeAll { $0.effectiveTrackKey == key }
                }
            }
        } catch {
            await refreshFavorites()
        }
    }

    func isPlaylistCollected(platform: String, playlistId: String) -> Bool {
        let p = platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pid = playlistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !pid.isEmpty else { return false }
        return playlists.contains {
            ($0.sourcePlatform?.lowercased() == p) && ($0.sourcePlaylistId == pid)
        }
    }

    func toggleCollectPlaylist(
        title: String,
        platform: String,
        playlistId: String,
        cover: String?,
        description: String? = nil,
        tracks: [TrackDto]
    ) async throws -> Bool {
        let req = PlaylistToggleCollectRequest(
            title: title,
            sourcePlatform: platform,
            sourcePlaylistId: playlistId,
            sourceUrl: nil,
            cover: cover,
            description: description,
            tracks: tracks.map { $0.toPayload() }
        )
        let res = try await APIClient.shared.toggleCollectPlaylist(req)
        let pLower = (res.sourcePlatform ?? platform).lowercased()
        let pid = res.sourcePlaylistId ?? playlistId

        if res.collected == true {
            if let pl = res.playlist {
                playlists.removeAll { $0.id == pl.id }
                playlists.insert(pl, at: 0)
            } else {
                await refreshPlaylists()
            }
        } else if res.collected == false {
            playlists.removeAll {
                if let rid = res.playlistId, !rid.isEmpty, $0.id == rid {
                    return true
                }
                return ($0.sourcePlatform?.lowercased() == pLower) && ($0.sourcePlaylistId == pid)
            }
        } else {
            await refreshPlaylists()
        }
        return res.collected ?? isPlaylistCollected(platform: platform, playlistId: playlistId)
    }

    private func handleAuthInvalidated(message: String?) {
        UserDefaults.standard.removeObject(forKey: authSnapshotKey)
        user = nil
        quota = nil
        favoriteTracks = []
        favoritesSet = []
        playlists = []
        kickedBannerMessage = message ?? L10n.t("登录状态已失效，请重新登录", "ログイン状態が無効になりました。再度ログインしてください")
    }
}

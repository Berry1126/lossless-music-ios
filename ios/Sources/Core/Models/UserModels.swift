import Foundation

// MARK: - Auth & Bootstrap

struct LocalLoginRequest: Codable {
    let account: String
    let password: String
}

struct LocalRegisterRequest: Codable {
    let account: String
    let password: String
    let inviteCode: String?
    let nickname: String?

    enum CodingKeys: String, CodingKey {
        case account, password
        case inviteCode = "invite_code"
        case nickname
    }
}

struct AppOAuthExchangeRequest: Codable {
    let code: String
}

struct LogoutData: Codable {
    let loggedOut: Bool?

    enum CodingKeys: String, CodingKey {
        case loggedOut = "logged_out"
    }
}

struct DownloadStatRequest: Codable {
    let category: String
}

struct UserDto: Codable {
    let provider: String?
    let id: String?
    let username: String?
    let name: String?
    let avatar: String?
    let trustLevel: Int?
    let iat: Int64?
    let exp: Int64?

    var displayName: String {
        if let n = name, !n.isEmpty { return n }
        if let u = username, !u.isEmpty { return u }
        return "音乐用户"
    }

    enum CodingKeys: String, CodingKey {
        case provider, id, username, name, avatar
        case trustLevel = "trust_level"
        case iat, exp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.decodeLossyStringIfPresent(forKey: .provider)
        id = c.decodeLossyStringIfPresent(forKey: .id)
        username = c.decodeLossyStringIfPresent(forKey: .username)
        name = c.decodeLossyStringIfPresent(forKey: .name)
        avatar = c.decodeLossyStringIfPresent(forKey: .avatar)
        trustLevel = c.decodeLossyIntIfPresent(forKey: .trustLevel)
        iat = try? c.decodeIfPresent(Int64.self, forKey: .iat)
        exp = try? c.decodeIfPresent(Int64.self, forKey: .exp)
    }
}

struct AuthProviderItemDto: Codable {
    let name: String?
    let enabled: Bool?
    let configured: Bool?
    let adminEnabled: Bool?
    let loginUrl: String?
    let inviteRequired: Bool?
    let registerEnabled: Bool?

    enum CodingKeys: String, CodingKey {
        case name, enabled, configured
        case adminEnabled = "admin_enabled"
        case loginUrl = "login_url"
        case inviteRequired = "invite_required"
        case registerEnabled = "register_enabled"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.decodeLossyStringIfPresent(forKey: .name)
        enabled = c.decodeLossyBoolIfPresent(forKey: .enabled)
        configured = c.decodeLossyBoolIfPresent(forKey: .configured)
        adminEnabled = c.decodeLossyBoolIfPresent(forKey: .adminEnabled)
        loginUrl = c.decodeLossyStringIfPresent(forKey: .loginUrl)
        inviteRequired = c.decodeLossyBoolIfPresent(forKey: .inviteRequired)
        registerEnabled = c.decodeLossyBoolIfPresent(forKey: .registerEnabled)
    }
}

struct AuthProvidersDto: Codable {
    let linuxdo: AuthProviderItemDto?
    let github: AuthProviderItemDto?
    let local: AuthProviderItemDto?
    let invite: AuthProviderItemDto?
}

struct PlayQuotaDto: Codable {
    let used: Int?
    let limit: Int?
    let remaining: Int?
    let day: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        used = c.decodeLossyIntIfPresent(forKey: .used)
        limit = c.decodeLossyIntIfPresent(forKey: .limit)
        remaining = c.decodeLossyIntIfPresent(forKey: .remaining)
        day = c.decodeLossyStringIfPresent(forKey: .day)
    }

    enum CodingKeys: String, CodingKey {
        case used, limit, remaining, day
    }
}

struct LosslessPlayQuotaDto: Codable {
    let used: Int?
    let limit: Int?
    let remaining: Int?
    let day: String?
    let unlimited: Bool?
    let isVipContributor: Bool?
    let isOverride: Bool?

    enum CodingKeys: String, CodingKey {
        case used, limit, remaining, day, unlimited
        case isVipContributor = "is_vip_contributor"
        case isOverride = "is_override"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        used = c.decodeLossyIntIfPresent(forKey: .used)
        limit = c.decodeLossyIntIfPresent(forKey: .limit)
        remaining = c.decodeLossyIntIfPresent(forKey: .remaining)
        day = c.decodeLossyStringIfPresent(forKey: .day)
        unlimited = c.decodeLossyBoolIfPresent(forKey: .unlimited)
        isVipContributor = c.decodeLossyBoolIfPresent(forKey: .isVipContributor)
        isOverride = c.decodeLossyBoolIfPresent(forKey: .isOverride)
    }
}

struct QuotaDto: Codable {
    let used: Int?
    let limit: Int?
    let remaining: Int?
    let day: String?
    let isOverride: Bool?
    let isVipContributor: Bool?
    let losslessPlayQuota: LosslessPlayQuotaDto?
    let batchMaxTracks: Int?
    let playlistLimit: Int?

    enum CodingKeys: String, CodingKey {
        case used, limit, remaining, day
        case isOverride = "is_override"
        case isVipContributor = "is_vip_contributor"
        case losslessPlayQuota = "lossless_play_quota"
        case batchMaxTracks = "batch_max_tracks"
        case playlistLimit = "playlist_limit"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        used = c.decodeLossyIntIfPresent(forKey: .used)
        limit = c.decodeLossyIntIfPresent(forKey: .limit)
        remaining = c.decodeLossyIntIfPresent(forKey: .remaining)
        day = c.decodeLossyStringIfPresent(forKey: .day)
        isOverride = c.decodeLossyBoolIfPresent(forKey: .isOverride)
        isVipContributor = c.decodeLossyBoolIfPresent(forKey: .isVipContributor)
        losslessPlayQuota = try? c.decodeIfPresent(LosslessPlayQuotaDto.self, forKey: .losslessPlayQuota)
        batchMaxTracks = c.decodeLossyIntIfPresent(forKey: .batchMaxTracks)
        playlistLimit = c.decodeLossyIntIfPresent(forKey: .playlistLimit)
    }
}

struct AuthMeData: Codable {
    let authenticated: Bool
    let requireLogin: Bool?
    let banned: Bool?
    let user: UserDto?
    let quota: QuotaDto?
    let providers: AuthProvidersDto?

    enum CodingKeys: String, CodingKey {
        case authenticated
        case requireLogin = "require_login"
        case banned, user, quota, providers
    }

    init(
        authenticated: Bool,
        requireLogin: Bool? = nil,
        banned: Bool? = nil,
        user: UserDto? = nil,
        quota: QuotaDto? = nil,
        providers: AuthProvidersDto? = nil
    ) {
        self.authenticated = authenticated
        self.requireLogin = requireLogin
        self.banned = banned
        self.user = user
        self.quota = quota
        self.providers = providers
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        authenticated = c.decodeLossyBoolIfPresent(forKey: .authenticated) ?? false
        requireLogin = c.decodeLossyBoolIfPresent(forKey: .requireLogin)
        banned = c.decodeLossyBoolIfPresent(forKey: .banned)
        user = try? c.decodeIfPresent(UserDto.self, forKey: .user)
        quota = try? c.decodeIfPresent(QuotaDto.self, forKey: .quota)
        providers = try? c.decodeIfPresent(AuthProvidersDto.self, forKey: .providers)
    }
}

struct AuthLoginData: Codable {
    let user: UserDto?
    let quota: QuotaDto?
}

struct AnnouncementDto: Codable {
    let enabled: Bool?
    let title: String?
    let content: String?
    let version: String?
    let updatedAt: String?

    init(enabled: Bool?, title: String?, content: String?, version: String?, updatedAt: String?) {
        self.enabled = enabled
        self.title = title
        self.content = content
        self.version = version
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case enabled, title, content, version
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.decodeLossyBoolIfPresent(forKey: .enabled)
        title = c.decodeLossyStringIfPresent(forKey: .title)
        content = c.decodeLossyStringIfPresent(forKey: .content)
        version = c.decodeLossyStringIfPresent(forKey: .version)
        updatedAt = c.decodeLossyStringIfPresent(forKey: .updatedAt)
    }
}

struct IosPolicyDto: Codable {
    let minSupportedVersionCode: Int?
    let forceUpdate: Bool?
    let allowLegacyAndroidProto: Bool?
    let updateUrl: String?

    enum CodingKeys: String, CodingKey {
        case minSupportedVersionCode = "min_supported_version_code"
        case forceUpdate = "force_update"
        case allowLegacyAndroidProto = "allow_legacy_android_proto"
        case updateUrl = "update_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        minSupportedVersionCode = c.decodeLossyIntIfPresent(forKey: .minSupportedVersionCode)
        forceUpdate = c.decodeLossyBoolIfPresent(forKey: .forceUpdate)
        allowLegacyAndroidProto = c.decodeLossyBoolIfPresent(forKey: .allowLegacyAndroidProto)
        updateUrl = c.decodeLossyStringIfPresent(forKey: .updateUrl)
    }
}

struct IosFeatureFlagDto: Codable {
    let key: String
    let type: String?
    let boolValue: Bool?
    let numberValue: Double?
    let stringValue: String?
    let note: String?

    enum CodingKeys: String, CodingKey {
        case key, type, value, note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.decodeLossyStringIfPresent(forKey: .key) ?? ""
        type = c.decodeLossyStringIfPresent(forKey: .type)
        note = c.decodeLossyStringIfPresent(forKey: .note)

        if let b = try? c.decodeIfPresent(Bool.self, forKey: .value) {
            boolValue = b
            numberValue = b ? 1 : 0
            stringValue = b ? "true" : "false"
        } else if let i = try? c.decodeIfPresent(Int.self, forKey: .value) {
            numberValue = Double(i)
            boolValue = i != 0
            stringValue = String(i)
        } else if let d = try? c.decodeIfPresent(Double.self, forKey: .value), d.isFinite {
            numberValue = d
            boolValue = d != 0
            stringValue = String(d)
        } else if let s = try? c.decodeIfPresent(String.self, forKey: .value) {
            stringValue = s
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            boolValue = (lower == "true" || lower == "1" || lower == "yes") ? true : ((lower == "false" || lower == "0" || lower == "no") ? false : nil)
            numberValue = Double(s)
        } else {
            boolValue = nil
            numberValue = nil
            stringValue = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encodeIfPresent(type, forKey: .type)
        try c.encodeIfPresent(note, forKey: .note)
        if type == "bool", let b = boolValue {
            try c.encode(b, forKey: .value)
        } else if type == "number", let d = numberValue {
            try c.encode(d, forKey: .value)
        } else if let s = stringValue {
            try c.encode(s, forKey: .value)
        }
    }
}

struct IosRemoteConfigDto: Codable {
    let maintenanceEnabled: Bool?
    let maintenanceMessage: String?
    let minIosOsVersion: String?
    let testflightUrl: String?
    let ipaDownloadUrl: String?
    let defaultPlatform: String?
    let announcementMode: String?
    let featureFlags: [IosFeatureFlagDto]
    let updatedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case maintenanceEnabled = "maintenance_enabled"
        case maintenanceMessage = "maintenance_message"
        case minIosOsVersion = "min_ios_os_version"
        case testflightUrl = "testflight_url"
        case ipaDownloadUrl = "ipa_download_url"
        case defaultPlatform = "default_platform"
        case announcementMode = "announcement_mode"
        case featureFlags = "feature_flags"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maintenanceEnabled = c.decodeLossyBoolIfPresent(forKey: .maintenanceEnabled)
        maintenanceMessage = c.decodeLossyStringIfPresent(forKey: .maintenanceMessage)
        minIosOsVersion = c.decodeLossyStringIfPresent(forKey: .minIosOsVersion)
        testflightUrl = c.decodeLossyStringIfPresent(forKey: .testflightUrl)
        ipaDownloadUrl = c.decodeLossyStringIfPresent(forKey: .ipaDownloadUrl)
        defaultPlatform = c.decodeLossyStringIfPresent(forKey: .defaultPlatform)
        announcementMode = c.decodeLossyStringIfPresent(forKey: .announcementMode)
        featureFlags = (try? c.decodeIfPresent([IosFeatureFlagDto].self, forKey: .featureFlags)) ?? []
        updatedAt = try? c.decodeIfPresent(Int64.self, forKey: .updatedAt)
    }
}

struct IosAnnouncementDto: Codable, Equatable {
    let enabled: Bool?
    let title: String?
    let content: String?
    let version: String?
    let displayMode: String?
    let updatedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case enabled, title, content, version
        case displayMode = "display_mode"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.decodeLossyBoolIfPresent(forKey: .enabled)
        title = c.decodeLossyStringIfPresent(forKey: .title)
        content = c.decodeLossyStringIfPresent(forKey: .content)
        version = c.decodeLossyStringIfPresent(forKey: .version)
        displayMode = c.decodeLossyStringIfPresent(forKey: .displayMode)
        updatedAt = try? c.decodeIfPresent(Int64.self, forKey: .updatedAt)
    }

    var signature: String {
        let v = version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let t = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let u = updatedAt ?? 0
        return "\(v)|\(u)|\(t)"
    }

    func toAnnouncementDto() -> AnnouncementDto {
        var formattedDate: String? = nil
        if let ts = updatedAt, ts > 0 {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd HH:mm"
            formattedDate = df.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
        }
        return AnnouncementDto(
            enabled: enabled,
            title: title,
            content: content,
            version: version,
            updatedAt: formattedDate
        )
    }
}

struct IosConfigData: Codable {
    let iosPolicy: IosPolicyDto?
    let remoteConfig: IosRemoteConfigDto?
    let announcement: IosAnnouncementDto?

    enum CodingKeys: String, CodingKey {
        case iosPolicy = "ios_policy"
        case remoteConfig = "remote_config"
        case announcement
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        iosPolicy = try? c.decodeIfPresent(IosPolicyDto.self, forKey: .iosPolicy)
        remoteConfig = try? c.decodeIfPresent(IosRemoteConfigDto.self, forKey: .remoteConfig)
        announcement = try? c.decodeIfPresent(IosAnnouncementDto.self, forKey: .announcement)
    }
}

struct AppInfoData: Codable {
    let iosPolicy: IosPolicyDto?

    enum CodingKeys: String, CodingKey {
        case iosPolicy = "ios_policy"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        iosPolicy = try? c.decodeIfPresent(IosPolicyDto.self, forKey: .iosPolicy)
    }
}

struct PlatformSwitchDto: Codable, Identifiable {
    let platform: String
    let name: String?
    let enabled: Bool?
    let reason: String?
    let updatedAt: String?
    let updatedBy: String?

    var id: String { platform }

    enum CodingKeys: String, CodingKey {
        case platform, name, enabled, reason
        case updatedAt = "updated_at"
        case updatedBy = "updated_by"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.decodeLossyStringIfPresent(forKey: .platform) ?? ""
        name = c.decodeLossyStringIfPresent(forKey: .name)
        enabled = c.decodeLossyBoolIfPresent(forKey: .enabled)
        reason = c.decodeLossyStringIfPresent(forKey: .reason)
        updatedAt = c.decodeLossyStringIfPresent(forKey: .updatedAt)
        updatedBy = c.decodeLossyStringIfPresent(forKey: .updatedBy)
    }
}

struct PlatformStatusData: Codable {
    let platforms: [PlatformSwitchDto]?
    let enabledPlatforms: [String]?
    let subtitle: String?

    enum CodingKeys: String, CodingKey {
        case platforms
        case enabledPlatforms = "enabled_platforms"
        case subtitle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let dict = try? c.decodeIfPresent([String: PlatformSwitchDto].self, forKey: .platforms) {
            platforms = dict.keys.sorted().compactMap { dict[$0] }
        } else if let arr = try? c.decodeIfPresent([PlatformSwitchDto].self, forKey: .platforms) {
            platforms = arr
        } else {
            platforms = nil
        }
        enabledPlatforms = try? c.decodeIfPresent([String].self, forKey: .enabledPlatforms)
        subtitle = c.decodeLossyStringIfPresent(forKey: .subtitle)
    }
}

struct VipExpiryNoticeDto: Codable, Identifiable {
    let id: String
    let platform: String?
    let platformName: String?
    let accountLabel: String?
    let expiredAt: String?
    let accountId: String?

    enum CodingKeys: String, CodingKey {
        case id, platform
        case platformName = "platform_name"
        case accountLabel = "account_label"
        case expiredAt = "expired_at"
        case accountId = "account_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeLossyStringIfPresent(forKey: .id) ?? UUID().uuidString
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        platformName = c.decodeLossyStringIfPresent(forKey: .platformName)
        accountLabel = c.decodeLossyStringIfPresent(forKey: .accountLabel)
        expiredAt = c.decodeLossyStringIfPresent(forKey: .expiredAt)
        accountId = c.decodeLossyStringIfPresent(forKey: .accountId)
    }
}

struct BootstrapData: Codable {
    let token: String?
    let auth: AuthMeData?
    let platformStatus: PlatformStatusData?
    let announcement: AnnouncementDto?
    let communityPool: CommunityPoolData?
    let vipExpiryNotices: [VipExpiryNoticeDto]?
    let cfEdgeIps: [String]?

    enum CodingKeys: String, CodingKey {
        case token, auth
        case platformStatus = "platform_status"
        case announcement
        case communityPool = "community_pool"
        case vipExpiryNotices = "vip_expiry_notices"
        case cfEdgeIps = "cf_edge_ips"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = c.decodeLossyStringIfPresent(forKey: .token)
        auth = try? c.decodeIfPresent(AuthMeData.self, forKey: .auth)
        platformStatus = try? c.decodeIfPresent(PlatformStatusData.self, forKey: .platformStatus)
        announcement = try? c.decodeIfPresent(AnnouncementDto.self, forKey: .announcement)
        communityPool = try? c.decodeIfPresent(CommunityPoolData.self, forKey: .communityPool)
        vipExpiryNotices = try? c.decodeIfPresent([VipExpiryNoticeDto].self, forKey: .vipExpiryNotices)
        cfEdgeIps = try? c.decodeIfPresent([String].self, forKey: .cfEdgeIps)
    }
}

// MARK: - Profile, Quota, Favorites, Playlists, History

struct QuotaCheckRequest: Codable {
    let trackKey: String?
    let platform: String?
    let songId: String?
    let url: String?
    let title: String?
    let artist: String?
    let quality: String?

    enum CodingKeys: String, CodingKey {
        case trackKey = "track_key"
        case platform
        case songId = "song_id"
        case url, title, artist, quality
    }
}

struct QuotaCheckData: Codable {
    let quota: QuotaDto?
    let trackKey: String?

    enum CodingKeys: String, CodingKey {
        case quota
        case trackKey = "track_key"
    }
}

struct UserProfileDetailDto: Codable {
    let userKey: String?
    let provider: String?
    let username: String?
    let name: String?
    let avatar: String?
    let trustLevel: Int?
    let isVipContributor: Bool?
    let createdAt: String?
    let lastLoginAt: String?
    let accountType: String?
    let canChangePassword: Bool?
    let hasLocalAccount: Bool?
    let boundAccount: String?
    let boundAccountType: String?
    let canBindLocalAccount: Bool?

    enum CodingKeys: String, CodingKey {
        case userKey = "user_key"
        case provider, username, name, avatar
        case trustLevel = "trust_level"
        case isVipContributor = "is_vip_contributor"
        case createdAt = "created_at"
        case lastLoginAt = "last_login_at"
        case accountType = "account_type"
        case canChangePassword = "can_change_password"
        case hasLocalAccount = "has_local_account"
        case boundAccount = "bound_account"
        case boundAccountType = "bound_account_type"
        case canBindLocalAccount = "can_bind_local_account"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userKey = c.decodeLossyStringIfPresent(forKey: .userKey)
        provider = c.decodeLossyStringIfPresent(forKey: .provider)
        username = c.decodeLossyStringIfPresent(forKey: .username)
        name = c.decodeLossyStringIfPresent(forKey: .name)
        avatar = c.decodeLossyStringIfPresent(forKey: .avatar)
        trustLevel = c.decodeLossyIntIfPresent(forKey: .trustLevel)
        isVipContributor = c.decodeLossyBoolIfPresent(forKey: .isVipContributor)
        createdAt = c.decodeLossyStringIfPresent(forKey: .createdAt)
        lastLoginAt = c.decodeLossyStringIfPresent(forKey: .lastLoginAt)
        accountType = c.decodeLossyStringIfPresent(forKey: .accountType)
        canChangePassword = c.decodeLossyBoolIfPresent(forKey: .canChangePassword)
        hasLocalAccount = c.decodeLossyBoolIfPresent(forKey: .hasLocalAccount)
        boundAccount = c.decodeLossyStringIfPresent(forKey: .boundAccount)
        boundAccountType = c.decodeLossyStringIfPresent(forKey: .boundAccountType)
        canBindLocalAccount = c.decodeLossyBoolIfPresent(forKey: .canBindLocalAccount)
    }
}

struct UserStatsDto: Codable {
    let favoritesCount: Int?
    let playlistsCount: Int?
    let playTracksCount: Int?
    let totalPlays: Int?
    let totalDownloads: Int?

    enum CodingKeys: String, CodingKey {
        case favoritesCount = "favorites_count"
        case playlistsCount = "playlists_count"
        case playTracksCount = "play_tracks_count"
        case totalPlays = "total_plays"
        case totalDownloads = "total_downloads"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        favoritesCount = c.decodeLossyIntIfPresent(forKey: .favoritesCount)
        playlistsCount = c.decodeLossyIntIfPresent(forKey: .playlistsCount)
        playTracksCount = c.decodeLossyIntIfPresent(forKey: .playTracksCount)
        totalPlays = c.decodeLossyIntIfPresent(forKey: .totalPlays)
        totalDownloads = c.decodeLossyIntIfPresent(forKey: .totalDownloads)
    }
}

struct RecentDownloadLogDto: Codable, Identifiable {
    let id: String
    let day: String?
    let trackKey: String?
    let title: String?
    let artist: String?
    let platform: String?
    let quality: String?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, day
        case trackKey = "track_key"
        case title, artist, platform, quality
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeLossyStringIfPresent(forKey: .id) ?? UUID().uuidString
        day = c.decodeLossyStringIfPresent(forKey: .day)
        trackKey = c.decodeLossyStringIfPresent(forKey: .trackKey)
        title = c.decodeLossyStringIfPresent(forKey: .title)
        artist = c.decodeLossyStringIfPresent(forKey: .artist)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        quality = c.decodeLossyStringIfPresent(forKey: .quality)
        createdAt = c.decodeLossyStringIfPresent(forKey: .createdAt)
    }
}

struct UserProfileBundle: Codable {
    let profile: UserProfileDetailDto?
    let quota: QuotaDto?
    let stats: UserStatsDto?
    let recentDownloads: [RecentDownloadLogDto]?

    enum CodingKeys: String, CodingKey {
        case profile, quota, stats
        case recentDownloads = "recent_downloads"
    }
}

struct FavoritesListData: Codable {
    let items: [TrackDto]
    let keys: [String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([TrackDto].self, forKey: .items)) ?? []
        keys = (try? c.decodeIfPresent([String].self, forKey: .keys)) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case items, keys
    }
}

struct FavoriteToggleData: Codable {
    let liked: Bool?
    let trackKey: String?
    let count: Int?
    let track: TrackDto?

    enum CodingKeys: String, CodingKey {
        case liked
        case trackKey = "track_key"
        case count, track
    }
}

struct PlayHistoryListData: Codable {
    let items: [TrackDto]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([TrackDto].self, forKey: .items)) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case items
    }
}

struct SearchHistoryItemDto: Codable, Identifiable {
    let keyword: String
    let platform: String?
    let searchCount: Int?
    let updatedAt: String?

    var id: String { keyword }

    enum CodingKeys: String, CodingKey {
        case keyword, platform
        case searchCount = "search_count"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keyword = c.decodeLossyStringIfPresent(forKey: .keyword) ?? ""
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        searchCount = c.decodeLossyIntIfPresent(forKey: .searchCount)
        updatedAt = c.decodeLossyStringIfPresent(forKey: .updatedAt)
    }
}

struct SearchHistoryListData: Codable {
    let items: [SearchHistoryItemDto]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([SearchHistoryItemDto].self, forKey: .items)) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case items
    }
}

struct DeletedCountData: Codable {
    let deleted: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deleted = c.decodeLossyIntIfPresent(forKey: .deleted)
    }

    enum CodingKeys: String, CodingKey {
        case deleted
    }
}

struct CloudPlaybackStateDto: Codable {
    let userKey: String?
    let currentTrack: TrackDto?
    let queue: [TrackDto]?
    let queueIndex: Int?
    let positionSec: Double?
    let playMode: String?
    let deviceName: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case userKey = "user_key"
        case currentTrack = "current_track"
        case queue
        case queueIndex = "queue_index"
        case positionSec = "position_sec"
        case playMode = "play_mode"
        case deviceName = "device_name"
        case updatedAt = "updated_at"
    }
}

struct CloudPlaybackStateUpdateRequest: Codable {
    let currentTrack: TrackPayload?
    let queue: [TrackPayload]?
    let queueIndex: Int?
    let positionSec: Double?
    let playMode: String?
    let deviceName: String?

    enum CodingKeys: String, CodingKey {
        case currentTrack = "current_track"
        case queue
        case queueIndex = "queue_index"
        case positionSec = "position_sec"
        case playMode = "play_mode"
        case deviceName = "device_name"
    }
}

struct UserPlaylistDto: Codable, Identifiable {
    let id: String
    let name: String
    let description: String?
    let cover: String?
    let trackCount: Int?
    let sourceUrl: String?
    let sourcePlatform: String?
    let sourcePlaylistId: String?
    let lastSyncedAt: String?
    let canSync: Bool?
    let createdAt: String?
    let updatedAt: String?
    let isPublic: Bool?
    let shareSlug: String?
    let shareUrl: String?

    enum CodingKeys: String, CodingKey {
        case id, name, description, cover
        case trackCount = "track_count"
        case sourceUrl = "source_url"
        case sourcePlatform = "source_platform"
        case sourcePlaylistId = "source_playlist_id"
        case lastSyncedAt = "last_synced_at"
        case canSync = "can_sync"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case isPublic = "is_public"
        case shareSlug = "share_slug"
        case shareUrl = "share_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeLossyStringIfPresent(forKey: .id) ?? UUID().uuidString
        name = c.decodeLossyStringIfPresent(forKey: .name) ?? "未命名歌单"
        description = c.decodeLossyStringIfPresent(forKey: .description)
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
        trackCount = c.decodeLossyIntIfPresent(forKey: .trackCount)
        sourceUrl = c.decodeLossyStringIfPresent(forKey: .sourceUrl)
        sourcePlatform = c.decodeLossyStringIfPresent(forKey: .sourcePlatform)
        sourcePlaylistId = c.decodeLossyStringIfPresent(forKey: .sourcePlaylistId)
        lastSyncedAt = c.decodeLossyStringIfPresent(forKey: .lastSyncedAt)
        canSync = c.decodeLossyBoolIfPresent(forKey: .canSync)
        createdAt = c.decodeLossyStringIfPresent(forKey: .createdAt)
        updatedAt = c.decodeLossyStringIfPresent(forKey: .updatedAt)
        isPublic = c.decodeLossyBoolIfPresent(forKey: .isPublic)
        shareSlug = c.decodeLossyStringIfPresent(forKey: .shareSlug)
        shareUrl = c.decodeLossyStringIfPresent(forKey: .shareUrl)
    }
}

struct UserPlaylistsData: Codable {
    let items: [UserPlaylistDto]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([UserPlaylistDto].self, forKey: .items)) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case items
    }
}

struct UserPlaylistDetailData: Codable {
    let playlist: UserPlaylistDto?
    let tracks: [TrackDto]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playlist = try? c.decodeIfPresent(UserPlaylistDto.self, forKey: .playlist)
        tracks = (try? c.decodeIfPresent([TrackDto].self, forKey: .tracks)) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case playlist, tracks
    }
}

struct PlaylistCreateRequest: Codable {
    let name: String
    let description: String
}

struct PlaylistUpdateRequest: Codable {
    let name: String
    let description: String
}

struct PlaylistDeleteData: Codable {
    let deleted: Bool?
    let id: String?
}

struct PlaylistTracksAddRequest: Codable {
    let track: TrackPayload?
    let tracks: [TrackPayload]?
}

struct PlaylistTracksAddData: Codable {
    let playlistId: String?
    let added: Int?
    let trackCount: Int?

    enum CodingKeys: String, CodingKey {
        case playlistId = "playlist_id"
        case added
        case trackCount = "track_count"
    }
}

struct PlaylistToggleCollectRequest: Codable {
    let title: String
    let sourcePlatform: String
    let sourcePlaylistId: String
    let sourceUrl: String?
    let cover: String?
    let description: String?
    let tracks: [TrackPayload]

    enum CodingKeys: String, CodingKey {
        case title
        case sourcePlatform = "source_platform"
        case sourcePlaylistId = "source_playlist_id"
        case sourceUrl = "source_url"
        case cover, description, tracks
    }
}

struct PlaylistToggleCollectData: Codable {
    let collected: Bool?
    let playlistId: String?
    let playlist: UserPlaylistDto?
    let sourcePlatform: String?
    let sourcePlaylistId: String?

    enum CodingKeys: String, CodingKey {
        case collected
        case playlistId = "playlist_id"
        case playlist
        case sourcePlatform = "source_platform"
        case sourcePlaylistId = "source_playlist_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collected = c.decodeLossyBoolIfPresent(forKey: .collected)
        playlistId = c.decodeLossyStringIfPresent(forKey: .playlistId)
        playlist = try? c.decodeIfPresent(UserPlaylistDto.self, forKey: .playlist)
        sourcePlatform = c.decodeLossyStringIfPresent(forKey: .sourcePlatform)
        sourcePlaylistId = c.decodeLossyStringIfPresent(forKey: .sourcePlaylistId)
    }
}

struct PlaylistTrackRemoveData: Codable {
    let playlistId: String?
    let removed: Int?
    let trackCount: Int?

    enum CodingKeys: String, CodingKey {
        case playlistId = "playlist_id"
        case removed
        case trackCount = "track_count"
    }
}

struct PlaylistImportRequest: Codable {
    let url: String
    let name: String?
    let description: String?
}

struct PlaylistImportData: Codable {
    let playlist: UserPlaylistDto?
    let added: Int?
    let total: Int?
    let sourcePlatform: String?
    let sourceTitle: String?

    enum CodingKeys: String, CodingKey {
        case playlist, added, total
        case sourcePlatform = "source_platform"
        case sourceTitle = "source_title"
    }
}

struct PlaylistSyncRequest: Codable {
    let url: String?
}

struct PlaylistSyncData: Codable {
    let playlist: UserPlaylistDto?
    let tracks: [TrackDto]?
    let added: Int?
    let removed: Int?
    let total: Int?
    let unchanged: Int?
    let syncedAt: String?
    let sourcePlatform: String?
    let autoResolved: Int?

    enum CodingKeys: String, CodingKey {
        case playlist, tracks, added, removed, total, unchanged
        case syncedAt = "synced_at"
        case sourcePlatform = "source_platform"
        case autoResolved = "auto_resolved"
    }
}

struct PlaylistShareRequest: Codable {
    let isPublic: Bool

    enum CodingKeys: String, CodingKey {
        case isPublic = "is_public"
    }
}

struct PlaylistShareData: Codable {
    let playlistId: String?
    let isPublic: Bool?
    let shareSlug: String?
    let shareUrl: String?

    enum CodingKeys: String, CodingKey {
        case playlistId = "playlist_id"
        case isPublic = "is_public"
        case shareSlug = "share_slug"
        case shareUrl = "share_url"
    }
}

struct PlaylistHealStartRequest: Codable {
    let preferredQuality: String?
    let maxTracks: Int?

    enum CodingKeys: String, CodingKey {
        case preferredQuality = "preferred_quality"
        case maxTracks = "max_tracks"
    }
}

struct PlaylistHealStartData: Codable {
    let jobId: String
    let playlistId: String?
    let total: Int?
    let status: String?

    enum CodingKeys: String, CodingKey {
        case jobId = "job_id"
        case playlistId = "playlist_id"
        case total, status
    }
}

struct PlaylistHealReplacementDto: Codable {
    let oldTrackKey: String?
    let trackKey: String?
    let platform: String?
    let songId: String?
    let title: String?
    let artist: String?
    let album: String?
    let cover: String?
    let duration: Double?
    let url: String?
    let streamUrl: String?
    let quality: String?
    let format: String?
    let source: String?

    enum CodingKeys: String, CodingKey {
        case oldTrackKey = "old_track_key"
        case trackKey = "track_key"
        case platform
        case songId = "song_id"
        case title, artist, album, cover, duration, url
        case streamUrl = "stream_url"
        case quality, format, source
    }
}

struct PlaylistHealItemDto: Codable, Identifiable {
    let index: Int
    let originalTrackKey: String?
    let originalPlatform: String?
    let originalSongId: String?
    let title: String?
    let artist: String?
    let status: String?
    let quality: String?
    let reason: String?
    let replacement: PlaylistHealReplacementDto?

    var id: String { "\(index)-\(originalTrackKey ?? title ?? "")" }

    enum CodingKeys: String, CodingKey {
        case index
        case originalTrackKey = "original_track_key"
        case originalPlatform = "original_platform"
        case originalSongId = "original_song_id"
        case title, artist, status, quality, reason, replacement
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = c.decodeLossyIntIfPresent(forKey: .index) ?? 0
        originalTrackKey = c.decodeLossyStringIfPresent(forKey: .originalTrackKey)
        originalPlatform = c.decodeLossyStringIfPresent(forKey: .originalPlatform)
        originalSongId = c.decodeLossyStringIfPresent(forKey: .originalSongId)
        title = c.decodeLossyStringIfPresent(forKey: .title)
        artist = c.decodeLossyStringIfPresent(forKey: .artist)
        status = c.decodeLossyStringIfPresent(forKey: .status)
        quality = c.decodeLossyStringIfPresent(forKey: .quality)
        reason = c.decodeLossyStringIfPresent(forKey: .reason)
        replacement = try? c.decodeIfPresent(PlaylistHealReplacementDto.self, forKey: .replacement)
    }
}

struct PlaylistHealProgressData: Codable {
    let jobId: String
    let playlistId: String?
    let status: String?
    let total: Int?
    let scanned: Int?
    let completed: Bool?
    let healthyCount: Int?
    let healedCount: Int?
    let unhealedCount: Int?
    let items: [PlaylistHealItemDto]?
    let replacements: [PlaylistHealReplacementDto]?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case jobId = "job_id"
        case playlistId = "playlist_id"
        case status, total, scanned, completed
        case healthyCount = "healthy_count"
        case healedCount = "healed_count"
        case unhealedCount = "unhealed_count"
        case items, replacements, error
    }
}

struct PlaylistHealApplyRequest: Codable {
    let jobId: String
    let replacements: [PlaylistHealReplacementDto]

    enum CodingKeys: String, CodingKey {
        case jobId = "job_id"
        case replacements
    }
}

struct PlaylistHealApplyData: Codable {
    let playlistId: String?
    let rebound: Int?
    let skipped: Int?
    let deduplicated: Int?
    let total: Int?

    enum CodingKeys: String, CodingKey {
        case playlistId = "playlist_id"
        case rebound, skipped, deduplicated, total
    }
}

// MARK: - Insights & OpenSubsonic

struct InsightTopArtistDto: Codable, Identifiable {
    let artist: String
    let playCount: Int?
    let trackCount: Int?
    let cover: String?

    var id: String { artist }

    enum CodingKeys: String, CodingKey {
        case artist
        case playCount = "play_count"
        case trackCount = "track_count"
        case cover
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artist = c.decodeLossyStringIfPresent(forKey: .artist) ?? ""
        playCount = c.decodeLossyIntIfPresent(forKey: .playCount)
        trackCount = c.decodeLossyIntIfPresent(forKey: .trackCount)
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
    }
}

struct InsightPlatformBreakdownDto: Codable, Identifiable {
    let platform: String
    let plays: Int?
    let downloads: Int?
    let share: Double?

    var id: String { platform }

    enum CodingKeys: String, CodingKey {
        case platform, plays, downloads, share
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.decodeLossyStringIfPresent(forKey: .platform) ?? "unknown"
        plays = c.decodeLossyIntIfPresent(forKey: .plays)
        downloads = c.decodeLossyIntIfPresent(forKey: .downloads)
        share = c.decodeLossyDoubleIfPresent(forKey: .share)
    }
}

struct UserInsightsData: Codable {
    let userKey: String?
    let rangeKey: String?
    let sinceTs: String?
    let generatedAt: String?
    let totalPlays: Int?
    let uniqueTracksPlayed: Int?
    let totalDownloads: Int?
    let estimatedHours: Double?
    let losslessRatio: Double?
    let losslessDownloads: Int?
    let losslessPlays: Int?
    let favoritesCount: Int?
    let playlistsCount: Int?
    let topArtists: [InsightTopArtistDto]?
    let topTracks: [TrackDto]?
    let platformBreakdown: [InsightPlatformBreakdownDto]?

    enum CodingKeys: String, CodingKey {
        case userKey = "user_key"
        case rangeKey = "range_key"
        case sinceTs = "since_ts"
        case generatedAt = "generated_at"
        case totalPlays = "total_plays"
        case uniqueTracksPlayed = "unique_tracks_played"
        case totalDownloads = "total_downloads"
        case estimatedHours = "estimated_hours"
        case losslessRatio = "lossless_ratio"
        case losslessDownloads = "lossless_downloads"
        case losslessPlays = "lossless_plays"
        case favoritesCount = "favorites_count"
        case playlistsCount = "playlists_count"
        case topArtists = "top_artists"
        case topTracks = "top_tracks"
        case platformBreakdown = "platform_breakdown"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userKey = c.decodeLossyStringIfPresent(forKey: .userKey)
        rangeKey = c.decodeLossyStringIfPresent(forKey: .rangeKey)
        sinceTs = c.decodeLossyStringIfPresent(forKey: .sinceTs)
        generatedAt = c.decodeLossyStringIfPresent(forKey: .generatedAt)
        totalPlays = c.decodeLossyIntIfPresent(forKey: .totalPlays)
        uniqueTracksPlayed = c.decodeLossyIntIfPresent(forKey: .uniqueTracksPlayed)
        totalDownloads = c.decodeLossyIntIfPresent(forKey: .totalDownloads)
        estimatedHours = c.decodeLossyDoubleIfPresent(forKey: .estimatedHours)
        losslessRatio = c.decodeLossyDoubleIfPresent(forKey: .losslessRatio)
        losslessDownloads = c.decodeLossyIntIfPresent(forKey: .losslessDownloads)
        losslessPlays = c.decodeLossyIntIfPresent(forKey: .losslessPlays)
        favoritesCount = c.decodeLossyIntIfPresent(forKey: .favoritesCount)
        playlistsCount = c.decodeLossyIntIfPresent(forKey: .playlistsCount)
        topArtists = try? c.decodeIfPresent([InsightTopArtistDto].self, forKey: .topArtists)
        topTracks = try? c.decodeIfPresent([TrackDto].self, forKey: .topTracks)
        platformBreakdown = try? c.decodeIfPresent([InsightPlatformBreakdownDto].self, forKey: .platformBreakdown)
    }
}

struct SubsonicTokenData: Codable {
    let userKey: String?
    let token: String?
    let createdAt: String?
    let updatedAt: String?
    let rotated: Bool?
    let username: String?
    let serverUrl: String?

    enum CodingKeys: String, CodingKey {
        case userKey = "user_key"
        case token
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case rotated, username
        case serverUrl = "server_url"
    }
}

struct SubsonicTokenRevokeData: Codable {
    let revoked: Bool?
}

// MARK: - Community Pool & VIP Contribution

struct PlatformScarcityDto: Codable, Identifiable {
    let platform: String
    let name: String?
    let activeVipCount: Int?
    let demandCount: Int?
    let demandShare: Double?
    let demandPerVip: Double?
    let scarcityLevel: String?
    let scarcityScore: Double?
    let urgent: Bool?
    let badge: String?
    let recommended: Bool?

    var id: String { platform }

    enum CodingKeys: String, CodingKey {
        case platform, name
        case activeVipCount = "active_vip_count"
        case demandCount = "demand_count"
        case demandShare = "demand_share"
        case demandPerVip = "demand_per_vip"
        case scarcityLevel = "scarcity_level"
        case scarcityScore = "scarcity_score"
        case urgent, badge, recommended
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.decodeLossyStringIfPresent(forKey: .platform) ?? ""
        name = c.decodeLossyStringIfPresent(forKey: .name)
        activeVipCount = c.decodeLossyIntIfPresent(forKey: .activeVipCount)
        demandCount = c.decodeLossyIntIfPresent(forKey: .demandCount)
        demandShare = c.decodeLossyDoubleIfPresent(forKey: .demandShare)
        demandPerVip = c.decodeLossyDoubleIfPresent(forKey: .demandPerVip)
        scarcityLevel = c.decodeLossyStringIfPresent(forKey: .scarcityLevel)
        scarcityScore = c.decodeLossyDoubleIfPresent(forKey: .scarcityScore)
        urgent = c.decodeLossyBoolIfPresent(forKey: .urgent)
        badge = c.decodeLossyStringIfPresent(forKey: .badge)
        recommended = c.decodeLossyBoolIfPresent(forKey: .recommended)
    }
}

struct VipScarcitySummaryDto: Codable {
    let platforms: [PlatformScarcityDto]?
    let mostNeeded: [String]?
    let urgentPlatforms: [String]?
    let totalActiveVip: Int?

    enum CodingKeys: String, CodingKey {
        case platforms
        case mostNeeded = "most_needed"
        case urgentPlatforms = "urgent_platforms"
        case totalActiveVip = "total_active_vip"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let dict = try? c.decodeIfPresent([String: PlatformScarcityDto].self, forKey: .platforms) {
            platforms = dict.keys.sorted().compactMap { dict[$0] }
        } else if let arr = try? c.decodeIfPresent([PlatformScarcityDto].self, forKey: .platforms) {
            platforms = arr
        } else {
            platforms = nil
        }
        if let arr = try? c.decodeIfPresent([String].self, forKey: .mostNeeded) {
            mostNeeded = arr
        } else if let single = c.decodeLossyStringIfPresent(forKey: .mostNeeded) {
            mostNeeded = [single]
        } else {
            mostNeeded = nil
        }
        urgentPlatforms = try? c.decodeIfPresent([String].self, forKey: .urgentPlatforms)
        totalActiveVip = c.decodeLossyIntIfPresent(forKey: .totalActiveVip)
    }
}

struct CommunityPoolData: Codable {
    let platforms: [String: Int]?
    let total: Int?
    let scarcity: VipScarcitySummaryDto?

    enum CodingKeys: String, CodingKey {
        case platforms, total, scarcity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let map = try? c.decodeIfPresent([String: Int].self, forKey: .platforms) {
            platforms = map
        } else if let dmap = try? c.decodeIfPresent([String: Double].self, forKey: .platforms) {
            platforms = dmap.compactMapValues { $0.isFinite ? Int(exactly: $0.rounded(.towardZero)) : nil }
        } else {
            platforms = nil
        }
        total = c.decodeLossyIntIfPresent(forKey: .total)
        scarcity = try? c.decodeIfPresent(VipScarcitySummaryDto.self, forKey: .scarcity)
    }
}

struct ContributorDto: Codable, Identifiable {
    let userKey: String?
    let userId: String?
    let uid: String?
    let name: String?
    let avatar: String?
    let provider: String?
    let trustLevel: Int?
    let platforms: [String]?
    let platformCounts: [String: Int]?
    let accountsCount: Int?
    let activeCount: Int?
    let latestAt: String?
    let isAnonymous: Bool?
    let isSelf: Bool?

    var id: String { userKey ?? userId ?? uid ?? name ?? UUID().uuidString }

    enum CodingKeys: String, CodingKey {
        case userKey = "user_key"
        case userId = "user_id"
        case uid, name, avatar, provider
        case trustLevel = "trust_level"
        case platforms
        case platformCounts = "platform_counts"
        case accountsCount = "accounts_count"
        case activeCount = "active_count"
        case latestAt = "latest_at"
        case isAnonymous = "is_anonymous"
        case isSelf = "is_self"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userKey = c.decodeLossyStringIfPresent(forKey: .userKey)
        userId = c.decodeLossyStringIfPresent(forKey: .userId)
        uid = c.decodeLossyStringIfPresent(forKey: .uid)
        name = c.decodeLossyStringIfPresent(forKey: .name)
        avatar = c.decodeLossyStringIfPresent(forKey: .avatar)
        provider = c.decodeLossyStringIfPresent(forKey: .provider)
        trustLevel = c.decodeLossyIntIfPresent(forKey: .trustLevel)
        platforms = try? c.decodeIfPresent([String].self, forKey: .platforms)
        platformCounts = try? c.decodeIfPresent([String: Int].self, forKey: .platformCounts)
        accountsCount = c.decodeLossyIntIfPresent(forKey: .accountsCount)
        activeCount = c.decodeLossyIntIfPresent(forKey: .activeCount)
        latestAt = c.decodeLossyStringIfPresent(forKey: .latestAt)
        isAnonymous = c.decodeLossyBoolIfPresent(forKey: .isAnonymous)
        isSelf = c.decodeLossyBoolIfPresent(forKey: .isSelf)
    }
}

struct CommunityContributorsData: Codable {
    let contributors: [ContributorDto]
    let contributorsCount: Int?

    enum CodingKeys: String, CodingKey {
        case contributors
        case contributorsCount = "contributors_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        contributors = (try? c.decodeIfPresent([ContributorDto].self, forKey: .contributors)) ?? []
        contributorsCount = c.decodeLossyIntIfPresent(forKey: .contributorsCount)
    }
}

struct ContributedVipAccountDto: Codable, Identifiable {
    let accountId: String
    let platform: String?
    let platformName: String?
    let accountLabel: String?
    let vipLevel: String?
    let status: String?
    let isActive: Bool?
    let isAnonymous: Bool?
    let contributedCount: Int?
    let contributedDays: Int?
    let createdAt: String?
    let updatedAt: String?

    var id: String { accountId }

    enum CodingKeys: String, CodingKey {
        case accountId = "account_id"
        case platform
        case platformName = "platform_name"
        case accountLabel = "account_label"
        case vipLevel = "vip_level"
        case status
        case isActive = "is_active"
        case isAnonymous = "is_anonymous"
        case contributedCount = "contributed_count"
        case contributedDays = "contributed_days"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accountId = c.decodeLossyStringIfPresent(forKey: .accountId) ?? UUID().uuidString
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        platformName = c.decodeLossyStringIfPresent(forKey: .platformName)
        accountLabel = c.decodeLossyStringIfPresent(forKey: .accountLabel)
        vipLevel = c.decodeLossyStringIfPresent(forKey: .vipLevel)
        status = c.decodeLossyStringIfPresent(forKey: .status)
        isActive = c.decodeLossyBoolIfPresent(forKey: .isActive)
        isAnonymous = c.decodeLossyBoolIfPresent(forKey: .isAnonymous)
        contributedCount = c.decodeLossyIntIfPresent(forKey: .contributedCount)
        contributedDays = c.decodeLossyIntIfPresent(forKey: .contributedDays)
        createdAt = c.decodeLossyStringIfPresent(forKey: .createdAt)
        updatedAt = c.decodeLossyStringIfPresent(forKey: .updatedAt)
    }
}

struct PoolRefreshStatusDto: Codable {
    let lastRunAt: String?
    let status: String?
    let summary: String?

    enum CodingKeys: String, CodingKey {
        case lastRunAt = "last_run_at"
        case status, summary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastRunAt = c.decodeLossyStringIfPresent(forKey: .lastRunAt)
        status = c.decodeLossyStringIfPresent(forKey: .status)
        summary = c.decodeLossyStringIfPresent(forKey: .summary)
    }
}

struct MyContributionHealthData: Codable {
    let userKey: String?
    let isVipContributor: Bool?
    let activeCount: Int?
    let totalAccounts: Int?
    let activePlatforms: [String]?
    let contributedDays: Int?
    let totalContributions: Int?
    let isAnonymous: Bool?
    let accounts: [ContributedVipAccountDto]?
    let expiryNotices: [VipExpiryNoticeDto]?
    let lastRefreshStatus: PoolRefreshStatusDto?

    enum CodingKeys: String, CodingKey {
        case userKey = "user_key"
        case isVipContributor = "is_vip_contributor"
        case activeCount = "active_count"
        case totalAccounts = "total_accounts"
        case activePlatforms = "active_platforms"
        case contributedDays = "contributed_days"
        case totalContributions = "total_contributions"
        case isAnonymous = "is_anonymous"
        case accounts
        case expiryNotices = "expiry_notices"
        case lastRefreshStatus = "last_refresh_status"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userKey = c.decodeLossyStringIfPresent(forKey: .userKey)
        isVipContributor = c.decodeLossyBoolIfPresent(forKey: .isVipContributor)
        activeCount = c.decodeLossyIntIfPresent(forKey: .activeCount)
        totalAccounts = c.decodeLossyIntIfPresent(forKey: .totalAccounts)
        activePlatforms = try? c.decodeIfPresent([String].self, forKey: .activePlatforms)
        contributedDays = c.decodeLossyIntIfPresent(forKey: .contributedDays)
        totalContributions = c.decodeLossyIntIfPresent(forKey: .totalContributions)
        isAnonymous = c.decodeLossyBoolIfPresent(forKey: .isAnonymous)
        accounts = try? c.decodeIfPresent([ContributedVipAccountDto].self, forKey: .accounts)
        expiryNotices = try? c.decodeIfPresent([VipExpiryNoticeDto].self, forKey: .expiryNotices)
        lastRefreshStatus = try? c.decodeIfPresent(PoolRefreshStatusDto.self, forKey: .lastRefreshStatus)
    }
}

struct QrCreateData: Codable {
    let sessionId: String
    let platform: String?
    let qrImage: String?
    let tip: String?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case platform
        case qrImage = "qr_image"
        case tip
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = c.decodeLossyStringIfPresent(forKey: .sessionId) ?? ""
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        qrImage = c.decodeLossyStringIfPresent(forKey: .qrImage)
        tip = c.decodeLossyStringIfPresent(forKey: .tip)
    }
}

struct QrSavedInfoDto: Codable {
    let platform: String?
    let count: Int?
    let action: String?
    let accountId: String?
    let accountLabel: String?

    enum CodingKeys: String, CodingKey {
        case platform, count, action
        case accountId = "account_id"
        case accountLabel = "account_label"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        count = c.decodeLossyIntIfPresent(forKey: .count)
        action = c.decodeLossyStringIfPresent(forKey: .action)
        accountId = c.decodeLossyStringIfPresent(forKey: .accountId)
        accountLabel = c.decodeLossyStringIfPresent(forKey: .accountLabel)
    }
}

struct QrPollData: Codable {
    let status: String
    let message: String?
    let saved: QrSavedInfoDto?

    enum CodingKeys: String, CodingKey {
        case status, message, saved
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.decodeLossyStringIfPresent(forKey: .status) ?? ""
        message = c.decodeLossyStringIfPresent(forKey: .message)
        saved = try? c.decodeIfPresent(QrSavedInfoDto.self, forKey: .saved)
    }
}

struct ShareCookieRequest: Codable {
    let platform: String
    let cookie: String
    let isAnonymous: Bool

    enum CodingKeys: String, CodingKey {
        case platform, cookie
        case isAnonymous = "is_anonymous"
    }
}

struct ShareCookieData: Codable {
    let platform: String?
    let action: String?
    let count: Int?
    let vipLevel: String?
    let accountLabel: String?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case platform, action, count
        case vipLevel = "vip_level"
        case accountLabel = "account_label"
        case message
    }
}

struct ToggleAnonymityRequest: Codable {
    let isAnonymous: Bool

    enum CodingKeys: String, CodingKey {
        case isAnonymous = "is_anonymous"
    }
}

struct ToggleAnonymityData: Codable {
    let userKey: String?
    let isAnonymous: Bool?
    let updatedCount: Int?

    enum CodingKeys: String, CodingKey {
        case userKey = "user_key"
        case isAnonymous = "is_anonymous"
        case updatedCount = "updated_count"
    }
}

// MARK: - Local Downloaded File

struct LocalAudioFile: Codable, Identifiable, Equatable {
    let id: String
    let trackKey: String
    let title: String
    let artist: String
    let album: String?
    let platform: String?
    let songId: String?
    let quality: String
    let format: String
    let fileName: String
    let fileSizeBytes: Int64
    let coverUrl: String?
    let downloadedAt: Date

    func toTrackDto(localURL: URL) -> TrackDto {
        TrackDto(
            trackKey: trackKey,
            rawId: songId,
            songId: songId,
            title: title,
            artist: artist,
            album: album,
            cover: coverUrl,
            platform: platform,
            url: localURL.absoluteString,
            quality: quality
        )
    }
}

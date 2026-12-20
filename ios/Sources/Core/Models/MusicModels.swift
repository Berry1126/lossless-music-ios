import Foundation

enum AudioQuality: String, CaseIterable, Identifiable {
    case atmos
    case master
    case jymaster
    case hires
    case sq
    case hq
    case pq

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .atmos: return L10n.t("杜比全景声", "Dolby Atmos")
        case .master: return L10n.t("至臻母带", "至高マスター")
        case .jymaster: return L10n.t("超清母带", "超高音質マスター")
        case .hires: return "Hi-Res"
        case .sq: return L10n.t("SQ 无损", "SQ ロスレス")
        case .hq: return L10n.t("HQ 高品", "HQ 高音質")
        case .pq: return L10n.t("标准", "標準")
        }
    }

    var shortBadge: String {
        switch self {
        case .atmos: return "ATMOS"
        case .master: return "MASTER"
        case .jymaster: return "JY"
        case .hires: return "HR"
        case .sq: return "SQ"
        case .hq: return "HQ"
        case .pq: return "PQ"
        }
    }

    static var selectablePlayQualities: [AudioQuality] {
        [.hires, .sq, .hq, .pq]
    }

    static var selectableDownloadQualities: [AudioQuality] {
        [.master, .hires, .sq, .hq, .pq]
    }
}

enum MusicPlatform: String, CaseIterable, Identifiable {
    case all
    case netease
    case qqmusic
    case kugou
    case kuwo
    case migu
    case bilibili

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: return L10n.t("全平台", "全プラットフォーム")
        case .netease: return L10n.t("网易云", "網易雲音楽")
        case .qqmusic: return L10n.t("QQ音乐", "QQ音楽")
        case .kugou: return L10n.t("酷狗", "Kugou")
        case .kuwo: return L10n.t("酷我", "Kuwo")
        case .migu: return L10n.t("咪咕", "Migu")
        case .bilibili: return L10n.t("B站", "Bilibili")
        }
    }

    static func label(for raw: String?) -> String {
        guard let raw = raw?.lowercased(), !raw.isEmpty else { return L10n.t("未知", "不明") }
        switch raw {
        case "netease", "neteasemusic", "163": return L10n.t("网易云", "網易雲")
        case "qq", "qqmusic", "qqmusic_wx": return L10n.t("QQ音乐", "QQ音楽")
        case "kugou", "kugoumusic": return L10n.t("酷狗", "Kugou")
        case "kuwo": return L10n.t("酷我", "Kuwo")
        case "migu": return L10n.t("咪咕", "Migu")
        case "bilibili", "bili": return L10n.t("B站", "Bilibili")
        case "apple", "apple_music", "applemusic": return "Apple"
        default: return raw.uppercased()
        }
    }
}

struct TrackDto: Codable, Identifiable, Equatable, Hashable {
    let trackKey: String?
    let rawId: String?
    let songId: String?
    let rank: Int?
    let title: String
    let artist: String?
    let author: String?
    let album: String?
    let cover: String?
    let duration: Double?
    let platform: String?
    let platformLabel: String?
    let url: String?
    let isVip: Bool?
    let createdAt: String?
    let addedAt: String?
    let playCount: Int?
    let lastPlayedAt: String?
    let mediaMid: String?
    let albumId: String?
    let recommendSource: String?
    let quality: String?
    let addedBy: String?

    var id: String {
        let k = effectiveTrackKey
        if !k.isEmpty { return k }
        return "\(title)-\(displayArtist)-\(platform ?? "")"
    }

    var effectiveSongId: String {
        if let s = songId, !s.isEmpty { return s }
        if let r = rawId, !r.isEmpty { return r }
        return ""
    }

    var effectiveTrackKey: String {
        if let k = trackKey, !k.isEmpty { return k }
        let p = platform ?? ""
        let sid = effectiveSongId
        if !p.isEmpty && !sid.isEmpty { return "\(p):\(sid)" }
        return sid
    }

    var displayArtist: String {
        if let a = artist, !a.isEmpty { return a }
        if let au = author, !au.isEmpty { return au }
        return L10n.t("未知歌手", "不明なアーティスト")
    }

    var displayPlatform: String {
        if let l = platformLabel, !l.isEmpty { return l }
        return MusicPlatform.label(for: platform)
    }

    enum CodingKeys: String, CodingKey {
        case trackKey = "track_key"
        case rawId = "id"
        case songId = "song_id"
        case rank, title, artist, author, album, cover, duration, platform
        case platformLabel = "platform_label"
        case url
        case isVip = "is_vip"
        case createdAt = "created_at"
        case addedAt = "added_at"
        case playCount = "play_count"
        case lastPlayedAt = "last_played_at"
        case mediaMid = "media_mid"
        case albumId = "album_id"
        case recommendSource = "recommend_source"
        case quality
        case addedBy = "added_by"
    }

    init(
        trackKey: String? = nil,
        rawId: String? = nil,
        songId: String? = nil,
        rank: Int? = nil,
        title: String,
        artist: String? = nil,
        author: String? = nil,
        album: String? = nil,
        cover: String? = nil,
        duration: Double? = nil,
        platform: String? = nil,
        platformLabel: String? = nil,
        url: String? = nil,
        isVip: Bool? = nil,
        createdAt: String? = nil,
        addedAt: String? = nil,
        playCount: Int? = nil,
        lastPlayedAt: String? = nil,
        mediaMid: String? = nil,
        albumId: String? = nil,
        recommendSource: String? = nil,
        quality: String? = nil,
        addedBy: String? = nil
    ) {
        self.trackKey = trackKey
        self.rawId = rawId
        self.songId = songId
        self.rank = rank
        self.title = title
        self.artist = artist
        self.author = author
        self.album = album
        self.cover = cover
        self.duration = duration
        self.platform = platform
        self.platformLabel = platformLabel
        self.url = url
        self.isVip = isVip
        self.createdAt = createdAt
        self.addedAt = addedAt
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
        self.mediaMid = mediaMid
        self.albumId = albumId
        self.recommendSource = recommendSource
        self.quality = quality
        self.addedBy = addedBy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackKey = c.decodeLossyStringIfPresent(forKey: .trackKey)
        rawId = c.decodeLossyStringIfPresent(forKey: .rawId)
        songId = c.decodeLossyStringIfPresent(forKey: .songId)
        rank = c.decodeLossyIntIfPresent(forKey: .rank)
        title = c.decodeLossyStringIfPresent(forKey: .title) ?? "未知曲目"
        artist = c.decodeLossyStringIfPresent(forKey: .artist)
        author = c.decodeLossyStringIfPresent(forKey: .author)
        album = c.decodeLossyStringIfPresent(forKey: .album)
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
        duration = c.decodeLossyDoubleIfPresent(forKey: .duration)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        platformLabel = c.decodeLossyStringIfPresent(forKey: .platformLabel)
        url = c.decodeLossyStringIfPresent(forKey: .url)
        isVip = c.decodeLossyBoolIfPresent(forKey: .isVip)
        createdAt = c.decodeLossyStringIfPresent(forKey: .createdAt)
        addedAt = c.decodeLossyStringIfPresent(forKey: .addedAt)
        playCount = c.decodeLossyIntIfPresent(forKey: .playCount)
        lastPlayedAt = c.decodeLossyStringIfPresent(forKey: .lastPlayedAt)
        mediaMid = c.decodeLossyStringIfPresent(forKey: .mediaMid)
        albumId = c.decodeLossyStringIfPresent(forKey: .albumId)
        recommendSource = c.decodeLossyStringIfPresent(forKey: .recommendSource)
        quality = c.decodeLossyStringIfPresent(forKey: .quality)
        addedBy = c.decodeLossyStringIfPresent(forKey: .addedBy)
    }

    func toPayload() -> TrackPayload {
        TrackPayload(
            trackKey: effectiveTrackKey,
            title: title,
            artist: artist ?? author,
            author: author ?? artist,
            album: album,
            platform: platform,
            songId: effectiveSongId,
            id: rawId ?? effectiveSongId,
            url: url,
            cover: cover,
            duration: duration,
            mediaMid: mediaMid,
            albumId: albumId
        )
    }
}

struct TrackPayload: Codable {
    let trackKey: String?
    let title: String?
    let artist: String?
    let author: String?
    let album: String?
    let platform: String?
    let songId: String?
    let id: String?
    let url: String?
    let cover: String?
    let duration: Double?
    let mediaMid: String?
    let albumId: String?

    enum CodingKeys: String, CodingKey {
        case trackKey = "track_key"
        case title, artist, author, album, platform
        case songId = "song_id"
        case id, url, cover, duration
        case mediaMid = "media_mid"
        case albumId = "album_id"
    }
}

struct AudioQualityOptionDto: Codable, Identifiable {
    let quality: String?
    let label: String?
    let format: String?
    let url: String?
    let size: String?
    let lazy: Bool?
    let songId: String?
    let mediaMid: String?
    let platform: String?
    let backupUrls: [String]?
    let playbackToken: String?
    let downloadToken: String?

    var id: String { "\(quality ?? "")-\(format ?? "")-\(songId ?? "")" }

    enum CodingKeys: String, CodingKey {
        case quality, label, format, url, size, lazy
        case songId = "song_id"
        case mediaMid = "media_mid"
        case platform
        case backupUrls = "backup_urls"
        case playbackToken = "playback_token"
        case downloadToken = "download_token"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quality = c.decodeLossyStringIfPresent(forKey: .quality)
        label = c.decodeLossyStringIfPresent(forKey: .label)
        format = c.decodeLossyStringIfPresent(forKey: .format)
        url = c.decodeLossyStringIfPresent(forKey: .url)
        size = c.decodeLossyStringIfPresent(forKey: .size)
        lazy = c.decodeLossyBoolIfPresent(forKey: .lazy)
        songId = c.decodeLossyStringIfPresent(forKey: .songId)
        mediaMid = c.decodeLossyStringIfPresent(forKey: .mediaMid)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        backupUrls = try? c.decodeIfPresent([String].self, forKey: .backupUrls)
        playbackToken = c.decodeLossyStringIfPresent(forKey: .playbackToken)
        downloadToken = c.decodeLossyStringIfPresent(forKey: .downloadToken)
    }
}

struct MusicResolveRequest: Codable {
    let platform: String
    let songId: String
    let quality: String?
    let mediaMid: String?
    let title: String?
    let author: String?
    let artist: String?
    let album: String?
    let cover: String?
    let lyrics: String?
    let nameFmt: String?
    let format: String?
    let forPlay: Bool?
    let prefetch: Bool?

    enum CodingKeys: String, CodingKey {
        case platform
        case songId = "song_id"
        case quality
        case mediaMid = "media_mid"
        case title, author, artist, album, cover, lyrics
        case nameFmt = "name_fmt"
        case format
        case forPlay = "for_play"
        case prefetch
    }
}

struct ResolvedMusicData: Codable {
    let url: String?
    let format: String?
    let quality: String?
    let filename: String?
    let size: String?
    let backupUrls: [String]?
    let playbackToken: String?
    let downloadToken: String?
    let quota: QuotaDto?
    let playQuota: PlayQuotaDto?
    let losslessPlayDowngraded: Bool?
    let losslessPlayQuota: LosslessPlayQuotaDto?
    let mediaMid: String?
    let albumId: String?
    let resolvedPlatform: String?
    let resolvedSongId: String?
    let source: String?
    let fallback: Bool?
    let yrc: String?
    let romalrc: String?

    enum CodingKeys: String, CodingKey {
        case url, format, quality, filename, size
        case backupUrls = "backup_urls"
        case playbackToken = "playback_token"
        case downloadToken = "download_token"
        case quota
        case playQuota = "play_quota"
        case losslessPlayDowngraded = "lossless_play_downgraded"
        case losslessPlayQuota = "lossless_play_quota"
        case mediaMid = "media_mid"
        case albumId = "album_id"
        case resolvedPlatform = "resolved_platform"
        case resolvedSongId = "resolved_song_id"
        case source, fallback, yrc, romalrc
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = c.decodeLossyStringIfPresent(forKey: .url)
        format = c.decodeLossyStringIfPresent(forKey: .format)
        quality = c.decodeLossyStringIfPresent(forKey: .quality)
        filename = c.decodeLossyStringIfPresent(forKey: .filename)
        size = c.decodeLossyStringIfPresent(forKey: .size)
        backupUrls = try? c.decodeIfPresent([String].self, forKey: .backupUrls)
        playbackToken = c.decodeLossyStringIfPresent(forKey: .playbackToken)
        downloadToken = c.decodeLossyStringIfPresent(forKey: .downloadToken)
        quota = try? c.decodeIfPresent(QuotaDto.self, forKey: .quota)
        playQuota = try? c.decodeIfPresent(PlayQuotaDto.self, forKey: .playQuota)
        losslessPlayDowngraded = c.decodeLossyBoolIfPresent(forKey: .losslessPlayDowngraded)
        losslessPlayQuota = try? c.decodeIfPresent(LosslessPlayQuotaDto.self, forKey: .losslessPlayQuota)
        mediaMid = c.decodeLossyStringIfPresent(forKey: .mediaMid)
        albumId = c.decodeLossyStringIfPresent(forKey: .albumId)
        resolvedPlatform = c.decodeLossyStringIfPresent(forKey: .resolvedPlatform)
        resolvedSongId = c.decodeLossyStringIfPresent(forKey: .resolvedSongId)
        source = c.decodeLossyStringIfPresent(forKey: .source)
        fallback = c.decodeLossyBoolIfPresent(forKey: .fallback)
        yrc = c.decodeLossyStringIfPresent(forKey: .yrc)
        romalrc = c.decodeLossyStringIfPresent(forKey: .romalrc)
    }
}

struct ParseRequest: Codable {
    let text: String?
    let url: String?
    let cookie: String?
    let preferredQuality: String?

    enum CodingKeys: String, CodingKey {
        case text, url, cookie
        case preferredQuality = "preferred_quality"
    }
}

struct ParsedTrackData: Codable {
    let title: String?
    let author: String?
    let artist: String?
    let avatar: String?
    let cover: String?
    let type: String?
    let audioUrl: String?
    let platform: String?
    let songId: String?
    let mediaMid: String?
    let album: String?
    let albumId: String?
    let duration: Double?
    let quality: String?
    let format: String?
    let source: String?
    let lyric: String?
    let tlyric: String?
    let yrc: String?
    let romalrc: String?
    let backupUrls: [String]?
    let audioQualities: [AudioQualityOptionDto]?
    let playbackToken: String?
    let downloadToken: String?
    let losslessPlayDowngraded: Bool?
    let fromCache: Bool?
    let parseTimeMs: Int?

    enum CodingKeys: String, CodingKey {
        case title, author, artist, avatar, cover, type
        case audioUrl = "audio_url"
        case platform
        case songId = "song_id"
        case mediaMid = "media_mid"
        case album
        case albumId = "album_id"
        case duration, quality, format, source, lyric, tlyric, yrc, romalrc
        case backupUrls = "backup_urls"
        case audioQualities = "audio_qualities"
        case playbackToken = "playback_token"
        case downloadToken = "download_token"
        case losslessPlayDowngraded = "lossless_play_downgraded"
        case fromCache = "from_cache"
        case parseTimeMs = "parse_time_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.decodeLossyStringIfPresent(forKey: .title)
        author = c.decodeLossyStringIfPresent(forKey: .author)
        artist = c.decodeLossyStringIfPresent(forKey: .artist)
        avatar = c.decodeLossyStringIfPresent(forKey: .avatar)
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
        type = c.decodeLossyStringIfPresent(forKey: .type)
        audioUrl = c.decodeLossyStringIfPresent(forKey: .audioUrl)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        songId = c.decodeLossyStringIfPresent(forKey: .songId)
        mediaMid = c.decodeLossyStringIfPresent(forKey: .mediaMid)
        album = c.decodeLossyStringIfPresent(forKey: .album)
        albumId = c.decodeLossyStringIfPresent(forKey: .albumId)
        duration = c.decodeLossyDoubleIfPresent(forKey: .duration)
        quality = c.decodeLossyStringIfPresent(forKey: .quality)
        format = c.decodeLossyStringIfPresent(forKey: .format)
        source = c.decodeLossyStringIfPresent(forKey: .source)
        lyric = c.decodeLossyStringIfPresent(forKey: .lyric)
        tlyric = c.decodeLossyStringIfPresent(forKey: .tlyric)
        yrc = c.decodeLossyStringIfPresent(forKey: .yrc)
        romalrc = c.decodeLossyStringIfPresent(forKey: .romalrc)
        backupUrls = try? c.decodeIfPresent([String].self, forKey: .backupUrls)
        audioQualities = try? c.decodeIfPresent([AudioQualityOptionDto].self, forKey: .audioQualities)
        playbackToken = c.decodeLossyStringIfPresent(forKey: .playbackToken)
        downloadToken = c.decodeLossyStringIfPresent(forKey: .downloadToken)
        losslessPlayDowngraded = c.decodeLossyBoolIfPresent(forKey: .losslessPlayDowngraded)
        fromCache = c.decodeLossyBoolIfPresent(forKey: .fromCache)
        parseTimeMs = c.decodeLossyIntIfPresent(forKey: .parseTimeMs)
    }

    func toTrackDto() -> TrackDto {
        let computedKey: String?
        if let p = platform, !p.isEmpty, let s = songId, !s.isEmpty {
            computedKey = "\(p):\(s)"
        } else {
            computedKey = songId
        }
        return TrackDto(
            trackKey: computedKey,
            rawId: songId,
            songId: songId,
            title: title ?? "未知曲目",
            artist: artist ?? author,
            author: author ?? artist,
            album: album,
            cover: cover ?? avatar,
            duration: duration,
            platform: platform,
            url: audioUrl,
            mediaMid: mediaMid,
            albumId: albumId,
            quality: quality
        )
    }
}

struct SearchResultData: Codable {
    let query: String?
    let platform: String?
    let fromCache: Bool?
    let items: [TrackDto]

    enum CodingKeys: String, CodingKey {
        case query, platform
        case fromCache = "from_cache"
        case items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        query = c.decodeLossyStringIfPresent(forKey: .query)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        fromCache = c.decodeLossyBoolIfPresent(forKey: .fromCache)
        items = (try? c.decodeIfPresent([TrackDto].self, forKey: .items)) ?? []
    }
}

struct CuratedPlaylistDto: Codable, Identifiable {
    let platform: String?
    let platformLabel: String?
    let playlistId: String
    let title: String
    let cover: String?
    let playCount: String?
    let trackCount: Int?
    let creator: String?
    let description: String?
    let sourceUrl: String?

    var id: String { "\(platform ?? ""):\(playlistId)" }

    enum CodingKeys: String, CodingKey {
        case platform
        case platformLabel = "platform_label"
        case playlistId = "playlist_id"
        case title, cover
        case playCount = "play_count"
        case trackCount = "track_count"
        case creator, description
        case sourceUrl = "source_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        platformLabel = c.decodeLossyStringIfPresent(forKey: .platformLabel)
        playlistId = c.decodeLossyStringIfPresent(forKey: .playlistId) ?? UUID().uuidString
        title = c.decodeLossyStringIfPresent(forKey: .title) ?? "未命名歌单"
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
        playCount = c.decodeLossyStringIfPresent(forKey: .playCount)
        trackCount = c.decodeLossyIntIfPresent(forKey: .trackCount)
        creator = c.decodeLossyStringIfPresent(forKey: .creator)
        description = c.decodeLossyStringIfPresent(forKey: .description)
        sourceUrl = c.decodeLossyStringIfPresent(forKey: .sourceUrl)
    }
}

struct PlaylistSearchData: Codable {
    let query: String?
    let total: Int?
    let items: [CuratedPlaylistDto]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        query = c.decodeLossyStringIfPresent(forKey: .query)
        total = c.decodeLossyIntIfPresent(forKey: .total)
        items = (try? c.decodeIfPresent([CuratedPlaylistDto].self, forKey: .items)) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case query, total, items
    }
}

struct ChartPreviewTrackDto: Codable {
    let title: String?
    let artist: String?
}

struct ChartMetaDto: Codable, Identifiable {
    let key: String
    let platform: String?
    let platformLabel: String?
    let upstreamId: String?
    let title: String
    let subtitle: String?
    let badge: String?
    let gradient: [String]?
    let accentGradient: [String]?
    let cover: String?
    let previewTracks: [ChartPreviewTrackDto]?

    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key, platform
        case platformLabel = "platform_label"
        case upstreamId = "upstream_id"
        case title, subtitle, badge, gradient
        case accentGradient = "accent_gradient"
        case cover
        case previewTracks = "preview_tracks"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.decodeLossyStringIfPresent(forKey: .key) ?? UUID().uuidString
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        platformLabel = c.decodeLossyStringIfPresent(forKey: .platformLabel)
        upstreamId = c.decodeLossyStringIfPresent(forKey: .upstreamId)
        title = c.decodeLossyStringIfPresent(forKey: .title) ?? "榜单"
        subtitle = c.decodeLossyStringIfPresent(forKey: .subtitle)
        badge = c.decodeLossyStringIfPresent(forKey: .badge)
        gradient = try? c.decodeIfPresent([String].self, forKey: .gradient)
        accentGradient = try? c.decodeIfPresent([String].self, forKey: .accentGradient)
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
        previewTracks = try? c.decodeIfPresent([ChartPreviewTrackDto].self, forKey: .previewTracks)
    }
}

struct DiscoverHomeData: Codable {
    let source: String?
    let category: String?
    let categories: [String]?
    let charts: [ChartMetaDto]
    let playlists: [CuratedPlaylistDto]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = c.decodeLossyStringIfPresent(forKey: .source)
        category = c.decodeLossyStringIfPresent(forKey: .category)
        categories = try? c.decodeIfPresent([String].self, forKey: .categories)
        charts = (try? c.decodeIfPresent([ChartMetaDto].self, forKey: .charts)) ?? []
        playlists = (try? c.decodeIfPresent([CuratedPlaylistDto].self, forKey: .playlists)) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case source, category, categories, charts, playlists
    }
}

struct ChartDetailData: Codable {
    let chart: ChartMetaDto?
    let cover: String?
    let total: Int?
    let offset: Int?
    let limit: Int?
    let hasMore: Bool?
    let items: [TrackDto]

    enum CodingKeys: String, CodingKey {
        case chart, cover, total, offset, limit
        case hasMore = "has_more"
        case items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chart = try? c.decodeIfPresent(ChartMetaDto.self, forKey: .chart)
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
        total = c.decodeLossyIntIfPresent(forKey: .total)
        offset = c.decodeLossyIntIfPresent(forKey: .offset)
        limit = c.decodeLossyIntIfPresent(forKey: .limit)
        hasMore = c.decodeLossyBoolIfPresent(forKey: .hasMore)
        items = (try? c.decodeIfPresent([TrackDto].self, forKey: .items)) ?? []
    }
}

struct PlaylistExtractData: Codable {
    let platform: String?
    let playlistId: String?
    let title: String?
    let cover: String?
    let total: Int?
    let sourceUrl: String?
    let items: [TrackDto]
    let isAlbum: Bool?
    let albumId: String?

    enum CodingKeys: String, CodingKey {
        case platform
        case playlistId = "playlist_id"
        case title, cover, total
        case sourceUrl = "source_url"
        case items
        case isAlbum = "is_album"
        case albumId = "album_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        playlistId = c.decodeLossyStringIfPresent(forKey: .playlistId)
        title = c.decodeLossyStringIfPresent(forKey: .title)
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
        total = c.decodeLossyIntIfPresent(forKey: .total)
        sourceUrl = c.decodeLossyStringIfPresent(forKey: .sourceUrl)
        items = (try? c.decodeIfPresent([TrackDto].self, forKey: .items)) ?? []
        isAlbum = c.decodeLossyBoolIfPresent(forKey: .isAlbum)
        albumId = c.decodeLossyStringIfPresent(forKey: .albumId)
    }
}

struct AlbumDetailData: Codable {
    let platform: String?
    let albumId: String?
    let title: String?
    let artist: String?
    let cover: String?
    let publishTime: String?
    let description: String?
    let company: String?
    let total: Int?
    let sourceUrl: String?
    let tracks: [TrackDto]

    enum CodingKeys: String, CodingKey {
        case platform
        case albumId = "album_id"
        case title, artist, cover
        case publishTime = "publish_time"
        case description, company, total
        case sourceUrl = "source_url"
        case tracks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        albumId = c.decodeLossyStringIfPresent(forKey: .albumId)
        title = c.decodeLossyStringIfPresent(forKey: .title)
        artist = c.decodeLossyStringIfPresent(forKey: .artist)
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
        publishTime = c.decodeLossyStringIfPresent(forKey: .publishTime)
        description = c.decodeLossyStringIfPresent(forKey: .description)
        company = c.decodeLossyStringIfPresent(forKey: .company)
        total = c.decodeLossyIntIfPresent(forKey: .total)
        sourceUrl = c.decodeLossyStringIfPresent(forKey: .sourceUrl)
        tracks = (try? c.decodeIfPresent([TrackDto].self, forKey: .tracks)) ?? []
    }
}

struct ArtistDto: Codable, Identifiable {
    let platform: String?
    let artistId: String
    let name: String
    let avatar: String?
    let songCount: Int?
    let albumCount: Int?
    let fansCount: Int?
    let description: String?
    let url: String?

    var id: String { "\(platform ?? ""):\(artistId)" }

    enum CodingKeys: String, CodingKey {
        case platform
        case artistId = "artist_id"
        case name, avatar
        case songCount = "song_count"
        case albumCount = "album_count"
        case fansCount = "fans_count"
        case description, url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        artistId = c.decodeLossyStringIfPresent(forKey: .artistId) ?? UUID().uuidString
        name = c.decodeLossyStringIfPresent(forKey: .name) ?? "歌手"
        avatar = c.decodeLossyStringIfPresent(forKey: .avatar)
        songCount = c.decodeLossyIntIfPresent(forKey: .songCount)
        albumCount = c.decodeLossyIntIfPresent(forKey: .albumCount)
        fansCount = c.decodeLossyIntIfPresent(forKey: .fansCount)
        description = c.decodeLossyStringIfPresent(forKey: .description)
        url = c.decodeLossyStringIfPresent(forKey: .url)
    }
}

struct ArtistAreaOption: Codable, Identifiable {
    let key: String
    let label: String
    var id: String { key }
}

struct HotArtistsData: Codable {
    let area: String?
    let platform: String?
    let offset: Int?
    let limit: Int?
    let total: Int?
    let hasMore: Bool?
    let areas: [ArtistAreaOption]?
    let items: [ArtistDto]

    enum CodingKeys: String, CodingKey {
        case area, platform, offset, limit, total
        case hasMore = "has_more"
        case areas, items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        area = c.decodeLossyStringIfPresent(forKey: .area)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        offset = c.decodeLossyIntIfPresent(forKey: .offset)
        limit = c.decodeLossyIntIfPresent(forKey: .limit)
        total = c.decodeLossyIntIfPresent(forKey: .total)
        hasMore = c.decodeLossyBoolIfPresent(forKey: .hasMore)
        areas = try? c.decodeIfPresent([ArtistAreaOption].self, forKey: .areas)
        items = (try? c.decodeIfPresent([ArtistDto].self, forKey: .items)) ?? []
    }
}

struct ArtistDetailData: Codable {
    let artist: ArtistDto?
    let tracks: [TrackDto]
    let total: Int?
    let mode: String?
    let offset: Int?
    let limit: Int?
    let hasMore: Bool?
    let totalSongs: Int?

    enum CodingKeys: String, CodingKey {
        case artist, tracks, total, mode, offset, limit
        case hasMore = "has_more"
        case totalSongs = "total_songs"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artist = try? c.decodeIfPresent(ArtistDto.self, forKey: .artist)
        tracks = (try? c.decodeIfPresent([TrackDto].self, forKey: .tracks)) ?? []
        total = c.decodeLossyIntIfPresent(forKey: .total)
        mode = c.decodeLossyStringIfPresent(forKey: .mode)
        offset = c.decodeLossyIntIfPresent(forKey: .offset)
        limit = c.decodeLossyIntIfPresent(forKey: .limit)
        hasMore = c.decodeLossyBoolIfPresent(forKey: .hasMore)
        totalSongs = c.decodeLossyIntIfPresent(forKey: .totalSongs)
    }
}

struct ArtistSearchData: Codable {
    let query: String?
    let total: Int?
    let items: [ArtistDto]

    enum CodingKeys: String, CodingKey {
        case query, total, items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        query = c.decodeLossyStringIfPresent(forKey: .query)
        total = c.decodeLossyIntIfPresent(forKey: .total)
        items = (try? c.decodeIfPresent([ArtistDto].self, forKey: .items)) ?? []
    }
}

struct LyricData: Codable {
    let lyrics: String?
    let tlyric: String?
    let platform: String?
    let songId: String?
    let yrc: String?
    let romalrc: String?

    enum CodingKeys: String, CodingKey {
        case lyrics, tlyric, platform
        case songId = "song_id"
        case yrc, romalrc
    }
}

struct CommentReplyDto: Codable {
    let nickname: String?
    let content: String?
}

struct CommentItemDto: Codable, Identifiable {
    let commentId: String
    let nickname: String?
    let avatarUrl: String?
    let content: String?
    let likedCount: Int?
    let timeMs: Int64?
    let timeDisplay: String?
    let location: String?
    let replied: [CommentReplyDto]?

    var id: String { commentId }

    enum CodingKeys: String, CodingKey {
        case commentId = "comment_id"
        case nickname
        case avatarUrl = "avatar_url"
        case content
        case likedCount = "liked_count"
        case timeMs = "time_ms"
        case timeDisplay = "time_display"
        case location, replied
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        commentId = c.decodeLossyStringIfPresent(forKey: .commentId) ?? UUID().uuidString
        nickname = c.decodeLossyStringIfPresent(forKey: .nickname)
        avatarUrl = c.decodeLossyStringIfPresent(forKey: .avatarUrl)
        content = c.decodeLossyStringIfPresent(forKey: .content)
        likedCount = c.decodeLossyIntIfPresent(forKey: .likedCount)
        timeMs = c.decodeLossyInt64IfPresent(forKey: .timeMs)
        timeDisplay = c.decodeLossyStringIfPresent(forKey: .timeDisplay)
        location = c.decodeLossyStringIfPresent(forKey: .location)
        replied = try? c.decodeIfPresent([CommentReplyDto].self, forKey: .replied)
    }
}

struct TrackCommentsData: Codable {
    let platform: String?
    let platformName: String?
    let songId: String?
    let total: Int?
    let page: Int?
    let hasMore: Bool?
    let hotComments: [CommentItemDto]
    let comments: [CommentItemDto]
    let unsupportedReason: String?

    enum CodingKeys: String, CodingKey {
        case platform
        case platformName = "platform_name"
        case songId = "song_id"
        case total, page
        case hasMore = "has_more"
        case hotComments = "hot_comments"
        case comments
        case unsupportedReason = "unsupported_reason"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        platformName = c.decodeLossyStringIfPresent(forKey: .platformName)
        songId = c.decodeLossyStringIfPresent(forKey: .songId)
        total = c.decodeLossyIntIfPresent(forKey: .total)
        page = c.decodeLossyIntIfPresent(forKey: .page)
        hasMore = c.decodeLossyBoolIfPresent(forKey: .hasMore)
        hotComments = (try? c.decodeIfPresent([CommentItemDto].self, forKey: .hotComments)) ?? []
        comments = (try? c.decodeIfPresent([CommentItemDto].self, forKey: .comments)) ?? []
        unsupportedReason = c.decodeLossyStringIfPresent(forKey: .unsupportedReason)
    }
}

struct SwitchSourceRequest: Codable {
    let title: String
    let artist: String
    let excludePlatform: String?
    let limit: Int

    enum CodingKeys: String, CodingKey {
        case title, artist
        case excludePlatform = "exclude_platform"
        case limit
    }
}

struct SwitchSourceData: Codable {
    let items: [TrackDto]
    let platforms: [String]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([TrackDto].self, forKey: .items)) ?? []
        platforms = try? c.decodeIfPresent([String].self, forKey: .platforms)
    }

    enum CodingKeys: String, CodingKey {
        case items, platforms
    }
}

struct SimilarRecommendSeedDto: Codable {
    let trackKey: String?
    let title: String?
    let artist: String?
    let platform: String?

    enum CodingKeys: String, CodingKey {
        case trackKey = "track_key"
        case title, artist, platform
    }
}

struct SimilarRecommendData: Codable {
    let items: [TrackDto]
    let total: Int?
    let seed: SimilarRecommendSeedDto?
    let sources: [String]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([TrackDto].self, forKey: .items)) ?? []
        total = c.decodeLossyIntIfPresent(forKey: .total)
        seed = try? c.decodeIfPresent(SimilarRecommendSeedDto.self, forKey: .seed)
        sources = try? c.decodeIfPresent([String].self, forKey: .sources)
    }

    enum CodingKeys: String, CodingKey {
        case items, total, seed, sources
    }
}

import Foundation

struct ListenRoomCreateRequest: Codable {
    let name: String?
    let track: ListenRoomTrackDto?
    let collaborative: Bool?
    let roomId: String?
    let maxMembers: Int?

    enum CodingKeys: String, CodingKey {
        case name, track, collaborative
        case roomId = "room_id"
        case maxMembers = "max_members"
    }
}

struct ListenRoomTrackDto: Codable, Identifiable {
    let trackKey: String?
    let title: String
    let artist: String?
    let album: String?
    let platform: String?
    let songId: String?
    let url: String?
    let cover: String?
    let duration: Double?
    let quality: String?
    let addedBy: String?
    let mediaMid: String?
    let albumId: String?

    var id: String { trackKey ?? "\(title)-\(songId ?? UUID().uuidString)" }

    enum CodingKeys: String, CodingKey {
        case trackKey = "track_key"
        case title, artist, album, platform
        case songId = "song_id"
        case url, cover, duration, quality
        case addedBy = "added_by"
        case mediaMid = "media_mid"
        case albumId = "album_id"
    }

    init(from track: TrackDto) {
        self.trackKey = track.effectiveTrackKey
        self.title = track.title
        self.artist = track.displayArtist
        self.album = track.album
        self.platform = track.platform
        self.songId = track.effectiveSongId
        self.url = track.url
        self.cover = track.cover
        self.duration = track.duration
        self.quality = track.quality
        self.addedBy = track.addedBy
        self.mediaMid = track.mediaMid
        self.albumId = track.albumId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackKey = c.decodeLossyStringIfPresent(forKey: .trackKey)
        title = c.decodeLossyStringIfPresent(forKey: .title) ?? "未知曲目"
        artist = c.decodeLossyStringIfPresent(forKey: .artist)
        album = c.decodeLossyStringIfPresent(forKey: .album)
        platform = c.decodeLossyStringIfPresent(forKey: .platform)
        songId = c.decodeLossyStringIfPresent(forKey: .songId)
        url = c.decodeLossyStringIfPresent(forKey: .url)
        cover = c.decodeLossyStringIfPresent(forKey: .cover)
        duration = c.decodeLossyDoubleIfPresent(forKey: .duration)
        quality = c.decodeLossyStringIfPresent(forKey: .quality)
        addedBy = c.decodeLossyStringIfPresent(forKey: .addedBy)
        mediaMid = c.decodeLossyStringIfPresent(forKey: .mediaMid)
        albumId = c.decodeLossyStringIfPresent(forKey: .albumId)
    }

    func toTrackDto() -> TrackDto {
        TrackDto(
            trackKey: trackKey,
            rawId: songId,
            songId: songId,
            title: title,
            artist: artist,
            album: album,
            cover: cover,
            duration: duration,
            platform: platform,
            url: url,
            mediaMid: mediaMid,
            albumId: albumId,
            quality: quality,
            addedBy: addedBy
        )
    }
}

struct ListenRoomMemberDto: Codable, Identifiable {
    let id: String
    let userKey: String?
    let name: String?
    let avatar: String?
    let role: String?
    let joinedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case userKey = "user_key"
        case name, avatar, role
        case joinedAt = "joined_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeLossyStringIfPresent(forKey: .id) ?? UUID().uuidString
        userKey = c.decodeLossyStringIfPresent(forKey: .userKey)
        name = c.decodeLossyStringIfPresent(forKey: .name)
        avatar = c.decodeLossyStringIfPresent(forKey: .avatar)
        role = c.decodeLossyStringIfPresent(forKey: .role)
        joinedAt = c.decodeLossyStringIfPresent(forKey: .joinedAt)
    }
}

struct ListenRoomPlaybackDto: Codable {
    let playing: Bool?
    let positionSec: Double?
    let track: ListenRoomTrackDto?
    let serverTs: Double?
    let updatedBy: String?

    enum CodingKeys: String, CodingKey {
        case playing
        case positionSec = "position_sec"
        case track
        case serverTs = "server_ts"
        case updatedBy = "updated_by"
    }
}

struct ListenRoomChatMessageDto: Codable, Identifiable {
    let id: String
    let user: String?
    let userKey: String?
    let avatar: String?
    let text: String?
    let ts: Double?

    enum CodingKeys: String, CodingKey {
        case id, user
        case userKey = "user_key"
        case avatar, text, ts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeLossyStringIfPresent(forKey: .id) ?? UUID().uuidString
        user = c.decodeLossyStringIfPresent(forKey: .user)
        userKey = c.decodeLossyStringIfPresent(forKey: .userKey)
        avatar = c.decodeLossyStringIfPresent(forKey: .avatar)
        text = c.decodeLossyStringIfPresent(forKey: .text)
        ts = c.decodeLossyDoubleIfPresent(forKey: .ts)
    }
}

struct ListenRoomStateData: Codable {
    let roomId: String
    let name: String?
    let collaborative: Bool?
    let inviteUrl: String?
    let role: String?
    let you: ListenRoomMemberDto?
    let members: [ListenRoomMemberDto]?
    let queue: [ListenRoomTrackDto]?
    let chat: [ListenRoomChatMessageDto]?
    let playback: ListenRoomPlaybackDto?
    let serverTs: Double?

    enum CodingKeys: String, CodingKey {
        case roomId = "room_id"
        case name, collaborative
        case inviteUrl = "invite_url"
        case role, you, members, queue, chat, playback
        case serverTs = "server_ts"
    }
}

// MARK: - Outbound WebSocket Messages

struct WsChatSendMessage: Codable {
    let type = "chat"
    let text: String
}

struct WsPingMessage: Codable {
    let type = "ping"
    let t0: Int64
}

struct WsPlaybackControlMessage: Codable {
    let type = "playback"
    let positionSec: Double
    let track: ListenRoomTrackDto?
    let playing: Bool
    let clientTs: Int64

    enum CodingKeys: String, CodingKey {
        case type
        case positionSec = "position_sec"
        case track, playing
        case clientTs = "client_ts"
    }
}

struct WsQueueAddMessage: Codable {
    let type = "queue_add"
    let track: ListenRoomTrackDto
}

struct WsQueueRemoveByIndexMessage: Codable {
    let type = "queue_remove"
    let index: Int
}

struct WsQueueReorderMessage: Codable {
    let type = "queue_reorder"
    let fromIndex: Int
    let toIndex: Int

    enum CodingKeys: String, CodingKey {
        case type
        case fromIndex = "from_index"
        case toIndex = "to_index"
    }
}

struct WsSyncRequestMessage: Codable {
    let type = "sync"
}

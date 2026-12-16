import SwiftUI

struct ArtworkImage: View {
    let urlString: String?
    var size: CGFloat = 52
    var cornerRadius: CGFloat = 8

    var body: some View {
        Group {
            if let urlStr = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
               !urlStr.isEmpty,
               let url = URL(string: urlStr) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure, .empty:
                        placeholder
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.35), Color.purple.opacity(0.25)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: max(14, size * 0.36)))
                .foregroundColor(.white.opacity(0.85))
        }
    }
}

struct QualityBadge: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(badgeColor.opacity(0.16))
            .foregroundColor(badgeColor)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private var badgeColor: Color {
        switch text.lowercased() {
        case "master", "jymaster", "atmos":
            return .orange
        case "hires", "hr":
            return .purple
        case "sq", "flac":
            return .accentColor
        default:
            return .secondary
        }
    }
}

struct PlatformBadge: View {
    let platform: String?

    var body: some View {
        Text(MusicPlatform.label(for: platform))
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.secondary.opacity(0.14))
            .foregroundColor(.secondary)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

struct TrackRowView: View {
    let track: TrackDto
    var index: Int? = nil
    var onTap: () -> Void
    var onAddToPlaylist: ((TrackDto) -> Void)? = nil

    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: AppSettings

    private var isCurrent: Bool {
        player.currentTrack?.id == track.id
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if let index = index {
                    Text("\(index + 1)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundColor(isCurrent ? .accentColor : .secondary)
                        .frame(width: 24, alignment: .center)
                }

                ArtworkImage(urlString: track.cover, size: 48, cornerRadius: 8)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.body.weight(isCurrent ? .semibold : .regular))
                            .foregroundColor(isCurrent ? .accentColor : .primary)
                            .lineLimit(1)
                        if track.isVip == true {
                            QualityBadge(text: "VIP")
                        }
                        if downloads.localFile(for: track) != nil {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.caption2)
                                .foregroundColor(.green)
                        }
                    }

                    HStack(spacing: 6) {
                        PlatformBadge(platform: track.platform)
                        Text(track.displayArtist)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        if let album = track.album, !album.isEmpty {
                            Text("· \(album)")
                                .font(.caption)
                                .foregroundColor(.secondary.opacity(0.8))
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 4)

                if let progress = downloads.activeProgress[track.effectiveTrackKey] {
                    ProgressView(value: progress)
                        .progressViewStyle(.circular)
                        .frame(width: 22, height: 22)
                } else {
                    Menu {
                        Button {
                            onTap()
                        } label: {
                            Label(L10n.t("立即播放", "今すぐ再生"), systemImage: "play.fill")
                        }

                        Button {
                            player.playNext(track: track)
                        } label: {
                            Label(L10n.t("下一首播放", "次に再生"), systemImage: "text.insert")
                        }

                        Button {
                            player.enqueue(track: track)
                        } label: {
                            Label(L10n.t("添加到播放队列", "再生キューに追加"), systemImage: "text.badge.plus")
                        }

                        Button {
                            Task { await auth.toggleFavorite(track) }
                        } label: {
                            Label(
                                auth.isFavorite(track) ? L10n.t("取消喜欢", "お気に入り解除") : L10n.t("喜欢", "お気に入り"),
                                systemImage: auth.isFavorite(track) ? "heart.slash" : "heart"
                            )
                        }

                        if let onAddToPlaylist = onAddToPlaylist {
                            Button {
                                onAddToPlaylist(track)
                            } label: {
                                Label(L10n.t("收藏到歌单", "プレイリストに追加"), systemImage: "folder.badge.plus")
                            }
                        }

                        Divider()

                        Button {
                            downloads.startDownload(track: track, quality: settings.preferredDownloadQuality)
                        } label: {
                            Label(L10n.t("下载 (\(settings.preferredDownloadQuality.uppercased()))", "ダウンロード (\(settings.preferredDownloadQuality.uppercased()))"), systemImage: "arrow.down.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body)
                            .foregroundColor(.secondary)
                            .frame(width: 30, height: 30)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct MiniPlayerBar: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var settings: AppSettings
    @Binding var showFullPlayer: Bool

    var body: some View {
        if let track = player.currentTrack {
            let lyricText = player.currentLyricLine?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let showLiveLyric = settings.miniPlayerLyricsEnabled && player.isPlaying && !lyricText.isEmpty
            let primaryLine = showLiveLyric ? lyricText : track.title
            let secondaryLine = showLiveLyric ? "\(track.title) · \(track.displayArtist)" : track.displayArtist

            VStack(spacing: 0) {
                GeometryReader { geo in
                    let pct = player.duration > 0 ? min(1, max(0, player.currentTime / player.duration)) : 0
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: geo.size.width * pct, height: 2)
                }
                .frame(height: 2)

                HStack(spacing: 12) {
                    ArtworkImage(urlString: track.cover, size: 42, cornerRadius: 6)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(primaryLine)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .animation(.easeInOut(duration: 0.2), value: primaryLine)
                        HStack(spacing: 6) {
                            Text(secondaryLine)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            QualityBadge(text: player.activeQuality)
                        }
                    }

                    Spacer()

                    if player.isLoading {
                        ProgressView()
                            .frame(width: 32, height: 32)
                    } else {
                        Button {
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .frame(width: 34, height: 34)
                        }
                    }

                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.body)
                            .frame(width: 32, height: 32)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .onTapGesture {
                showFullPlayer = true
            }
        }
    }
}

struct AddToPlaylistSheet: View {
    let track: TrackDto
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @State private var statusMessage: String?
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            List {
                if !auth.isAuthenticated {
                    Text(L10n.t("请先在「我的」页面登录后再收藏到歌单", "「マイページ」でログインしてからプレイリストに追加してください"))
                        .foregroundColor(.secondary)
                } else if auth.playlists.isEmpty {
                    Text(L10n.t("暂无自建歌单，请在「音乐库」中新建歌单", "マイプレイリストがありません。「ライブラリ」から新規作成してください"))
                        .foregroundColor(.secondary)
                } else {
                    ForEach(auth.playlists) { playlist in
                        Button {
                            add(to: playlist)
                        } label: {
                            HStack {
                                ArtworkImage(urlString: playlist.cover, size: 44, cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                        .font(.body.weight(.medium))
                                    Text(L10n.t("\(playlist.trackCount ?? 0) 首", "\(playlist.trackCount ?? 0) 曲"))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if isSubmitting {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(isSubmitting)
                    }
                }

                if let statusMessage = statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundColor(.accentColor)
                }
            }
            .navigationTitle(L10n.t("添加到歌单", "プレイリストに追加"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
            }
            .task {
                if auth.isAuthenticated {
                    await auth.refreshPlaylists()
                }
            }
        }
    }

    private func add(to playlist: UserPlaylistDto) {
        isSubmitting = true
        statusMessage = nil
        Task {
            defer { isSubmitting = false }
            do {
                _ = try await APIClient.shared.addTracksToPlaylist(id: playlist.id, tracks: [track])
                await auth.refreshPlaylists()
                dismiss()
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }
}

func formatDuration(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "00:00" }
    let total = Int(seconds)
    let m = total / 60
    let s = total % 60
    return String(format: "%02d:%02d", m, s)
}

func formatByteSize(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.allowedUnits = [.useMB, .useKB]
    formatter.countStyle = .file
    return formatter.string(fromByteCount: bytes)
}

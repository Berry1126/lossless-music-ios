import SwiftUI

extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&int) else { return nil }
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b, a) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF, 255)
        case 8:
            (a, r, g, b) = ((int >> 24) & 0xFF, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            return nil
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: Double(a) / 255.0
        )
    }
}

struct EmptyStateView: View {
    let systemImage: String
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 38, weight: .light))
                .foregroundColor(.secondary.opacity(0.65))
            Text(title)
                .font(.headline)
                .foregroundColor(.primary)
                .multilineTextAlignment(.center)
            if let subtitle = subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle = actionTitle, let action = action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }
}

struct ArtworkImage: View {
    let urlString: String?
    var size: CGFloat = 52
    var cornerRadius: CGFloat = 8
    var borderOpacity: Double = 0.08

    @Environment(\.displayScale) private var displayScale
    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    private var cacheTaskKey: String {
        let trimmed = urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "\(trimmed)#\(Int(size.rounded()))"
    }

    var body: some View {
        let syncCached = ImageCache.shared.cachedImage(
            urlString: urlString,
            targetPointSize: size,
            scale: displayScale
        )
        let displayImage = (loadedKey == cacheTaskKey ? loadedImage : nil) ?? syncCached

        Group {
            if let image = displayImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(borderOpacity), lineWidth: 0.5)
        )
        .task(id: cacheTaskKey) {
            let key = cacheTaskKey
            let trimmed = urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else {
                if loadedImage != nil || loadedKey != key {
                    loadedImage = nil
                    loadedKey = key
                }
                return
            }
            if let cached = ImageCache.shared.cachedImage(
                urlString: trimmed,
                targetPointSize: size,
                scale: displayScale
            ) {
                if loadedKey != key || loadedImage !== cached {
                    loadedImage = cached
                    loadedKey = key
                }
                return
            }
            let img = await ImageCache.shared.loadImage(
                urlString: trimmed,
                targetPointSize: size,
                scale: displayScale
            )
            if !Task.isCancelled {
                loadedImage = img
                loadedKey = key
            }
        }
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

struct FlexibleArtworkImage: View {
    let urlString: String?
    var targetSize: CGFloat = 180
    var cornerRadius: CGFloat = 10

    @Environment(\.displayScale) private var displayScale
    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    private var cacheTaskKey: String {
        let trimmed = urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "\(trimmed)#\(Int(targetSize.rounded()))"
    }

    var body: some View {
        let syncCached = ImageCache.shared.cachedImage(
            urlString: urlString,
            targetPointSize: targetSize,
            scale: displayScale
        )
        let displayImage = (loadedKey == cacheTaskKey ? loadedImage : nil) ?? syncCached

        Color.clear
            .overlay {
                if let image = displayImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.35), Color.purple.opacity(0.25)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Image(systemName: "music.note")
                            .font(.system(size: 28))
                            .foregroundColor(.white.opacity(0.85))
                    }
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        .task(id: cacheTaskKey) {
            let key = cacheTaskKey
            let trimmed = urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else {
                if loadedImage != nil || loadedKey != key {
                    loadedImage = nil
                    loadedKey = key
                }
                return
            }
            if let cached = ImageCache.shared.cachedImage(
                urlString: trimmed,
                targetPointSize: targetSize,
                scale: displayScale
            ) {
                if loadedKey != key || loadedImage !== cached {
                    loadedImage = cached
                    loadedKey = key
                }
                return
            }
            let img = await ImageCache.shared.loadImage(
                urlString: trimmed,
                targetPointSize: targetSize,
                scale: displayScale
            )
            if !Task.isCancelled {
                loadedImage = img
                loadedKey = key
            }
        }
    }
}

struct QualityBadge: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(badgeColor.opacity(isVip ? 0.18 : 0.16))
            .foregroundColor(badgeColor)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(isVip ? badgeColor.opacity(0.30) : Color.clear, lineWidth: 0.5)
            )
            .fixedSize()
    }

    private var isVip: Bool {
        text.lowercased() == "vip"
    }

    private var badgeColor: Color {
        switch text.lowercased() {
        case "master", "jymaster", "atmos":
            return .orange
        case "hires", "hr":
            return .purple
        case "sq", "flac":
            return .accentColor
        case "vip":
            return Color(red: 0.96, green: 0.72, blue: 0.20)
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
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.secondary.opacity(0.14))
            .foregroundColor(.secondary)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .fixedSize()
    }
}

private struct TrackRowDownloadedBadge: View {
    let track: TrackDto
    @EnvironmentObject private var downloads: DownloadManager

    var body: some View {
        if downloads.localFile(for: track) != nil {
            Image(systemName: "arrow.down.circle.fill")
                .font(.caption2)
                .foregroundColor(.green)
                .fixedSize()
        }
    }
}

private struct TrackRowTrailingActionView: View {
    let track: TrackDto
    let onTap: () -> Void
    let onAddToPlaylist: ((TrackDto) -> Void)?

    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        if let progress = downloads.activeProgress[track.effectiveTrackKey] {
            ProgressView(value: progress)
                .progressViewStyle(.circular)
                .frame(width: 22, height: 22)
                .frame(width: 40, height: 40)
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
                    Label(
                        L10n.t("下载 (\(settings.preferredDownloadQuality.uppercased()))", "ダウンロード (\(settings.preferredDownloadQuality.uppercased()))"),
                        systemImage: "arrow.down.circle"
                    )
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundColor(.secondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct PlaylistDownloadButton: View {
    let tracks: [TrackDto]
    var hasMoreTracks = false

    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Button {
            downloads.startPlaylistDownload(tracks: tracks, quality: settings.preferredDownloadQuality)
        } label: {
            Label(
                hasMoreTracks ? L10n.t("下载已加载曲目", "読み込み済みの曲をダウンロード") : L10n.t("下载全部", "すべてダウンロード"),
                systemImage: "arrow.down.circle"
            )
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.bordered)
        .disabled(!tracks.contains { !downloads.isDownloading($0) && downloads.localFile(for: $0) == nil })
    }
}

struct TrackRowView: View {
    let track: TrackDto
    var index: Int? = nil
    var onTap: () -> Void
    var onAddToPlaylist: ((TrackDto) -> Void)? = nil

    @EnvironmentObject private var player: AudioPlayerManager

    private var isCurrent: Bool {
        player.currentTrack?.id == track.id
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if let index = index {
                    if isCurrent {
                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.accentColor)
                            .frame(width: 26, alignment: .center)
                    } else {
                        Text("\(index + 1)")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 26, alignment: .center)
                    }
                }

                ArtworkImage(urlString: track.cover, size: 48, cornerRadius: 8)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.body.weight(isCurrent ? .semibold : .regular))
                            .foregroundColor(isCurrent ? .accentColor : .primary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        if track.isVip == true {
                            QualityBadge(text: "VIP")
                                .fixedSize()
                        }
                        TrackRowDownloadedBadge(track: track)
                            .fixedSize()
                    }

                    HStack(spacing: 6) {
                        PlatformBadge(platform: track.platform)
                            .fixedSize()
                        Text(track.displayArtist)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        if let album = track.album, !album.isEmpty {
                            Text("· \(album)")
                                .font(.caption)
                                .foregroundColor(.secondary.opacity(0.75))
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 4)

                TrackRowTrailingActionView(
                    track: track,
                    onTap: onTap,
                    onAddToPlaylist: onAddToPlaylist
                )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isCurrent ? Color.accentColor.opacity(0.11) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isCurrent ? Color.accentColor.opacity(0.24) : Color.clear, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct MiniPlayerProgressBar: View {
    @ObservedObject private var progress = PlaybackProgressStore.shared

    var body: some View {
        GeometryReader { geo in
            let dur = max(progress.duration, 0)
            let playedPct = dur > 0 ? min(1, max(0, progress.currentTime / dur)) : 0
            let bufferedPct = dur > 0 ? min(1, max(playedPct, progress.bufferedTime / dur)) : 0
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.secondary.opacity(0.16))
                Rectangle()
                    .fill(Color.accentColor.opacity(0.32))
                    .frame(width: geo.size.width * bufferedPct)
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: geo.size.width * playedPct)
            }
            .frame(height: 3)
        }
        .frame(height: 3)
    }
}

private struct MiniPlayerTitleView: View {
    let track: TrackDto
    let isPlaying: Bool
    let activeQuality: String

    @ObservedObject private var lyricStore = ActiveLyricStore.shared
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        let lyricText = lyricStore.currentLyricLine?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let showLiveLyric = settings.miniPlayerLyricsEnabled && isPlaying && !lyricText.isEmpty
        let primaryLine = showLiveLyric ? lyricText : track.title
        let secondaryLine = showLiveLyric ? "\(track.title) · \(track.displayArtist)" : track.displayArtist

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
                    .layoutPriority(1)
                QualityBadge(text: activeQuality)
                    .fixedSize()
            }
        }
    }
}

struct MiniPlayerBar: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Binding var showFullPlayer: Bool

    var body: some View {
        if let track = player.currentTrack {
            VStack(spacing: 0) {
                MiniPlayerProgressBar()

                HStack(spacing: 10) {
                    ArtworkImage(urlString: track.cover, size: 42, cornerRadius: 8, borderOpacity: 0.12)

                    MiniPlayerTitleView(
                        track: track,
                        isPlaying: player.isPlaying,
                        activeQuality: player.activeQuality
                    )

                    Spacer(minLength: 4)

                    HStack(spacing: 2) {
                        if player.isLoading || player.isBuffering {
                            ProgressView()
                                .frame(width: 38, height: 38)
                        } else {
                            Button {
                                player.togglePlayPause()
                            } label: {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundColor(.primary)
                                    .frame(width: 38, height: 38)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            player.next()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.primary)
                                .frame(width: 38, height: 38)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .background {
                ZStack {
                    Color(.secondarySystemBackground).opacity(0.26)
                    Rectangle().fill(.ultraThinMaterial)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.26), radius: 14, y: 6)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .onTapGesture {
                showFullPlayer = true
            }
            .gesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { value in
                        if value.translation.height < -28 && abs(value.translation.height) > abs(value.translation.width) {
                            showFullPlayer = true
                        }
                    }
            )
        }
    }
}

struct AddToPlaylistSheet: View {
    let track: TrackDto
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var submittingPlaylistId: String?
    @State private var showCreatePlaylistSheet = false
    @State private var newPlaylistName = ""
    @State private var newPlaylistDesc = ""
    @State private var isCreatingPlaylist = false
    @State private var isActive = true
    @State private var didMutatePlaylists = false

    private var isBusy: Bool {
        submittingPlaylistId != nil || isCreatingPlaylist
    }

    var body: some View {
        NavigationStack {
            List {
                if !auth.isAuthenticated {
                    Text(L10n.t("请先在「我的」页面登录后再收藏到歌单", "「マイページ」でログインしてからプレイリストに追加してください"))
                        .foregroundColor(.secondary)
                } else if auth.playlists.isEmpty {
                    Text(L10n.t("暂无自建歌单，可点击右上角「+」新建歌单", "マイプレイリストがありません。右上の「+」から新規作成できます"))
                        .foregroundColor(.secondary)
                } else {
                    ForEach(auth.playlists) { playlist in
                        Button {
                            add(to: playlist)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(urlString: playlist.cover, size: 44, cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                        .font(.body.weight(.medium))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Text(L10n.t("\(playlist.trackCount ?? 0) 首", "\(playlist.trackCount ?? 0) 曲"))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if submittingPlaylistId == playlist.id {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(isBusy)
                    }
                }

                if let statusMessage = statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundColor(statusIsError ? .red : .accentColor)
                }
            }
            .navigationTitle(L10n.t("添加到歌单", "プレイリストに追加"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
                if auth.isAuthenticated {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            showCreatePlaylistSheet = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .disabled(isBusy)
                    }
                }
            }
            .sheet(isPresented: $showCreatePlaylistSheet) {
                NavigationStack {
                    Form {
                        TextField(L10n.t("歌单名称", "プレイリスト名"), text: $newPlaylistName)
                        TextField(L10n.t("简介 (可选)", "説明 (任意)"), text: $newPlaylistDesc)
                    }
                    .navigationTitle(L10n.t("新建歌单", "新規プレイリスト"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L10n.t("取消", "キャンセル")) {
                                showCreatePlaylistSheet = false
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L10n.t("创建", "作成")) {
                                createPlaylist()
                            }
                            .disabled(newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy)
                        }
                    }
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            .onAppear { isActive = true }
            .onDisappear { isActive = false }
            .task {
                if auth.isAuthenticated && !didMutatePlaylists {
                    await auth.refreshPlaylists()
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func createPlaylist() {
        guard !isBusy else { return }
        let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let desc = newPlaylistDesc.trimmingCharacters(in: .whitespacesAndNewlines)
        isCreatingPlaylist = true
        didMutatePlaylists = true
        showCreatePlaylistSheet = false
        statusMessage = nil
        statusIsError = false
        Task {
            defer { isCreatingPlaylist = false }
            do {
                _ = try await APIClient.shared.createPlaylist(name: name, description: desc)
                newPlaylistName = ""
                newPlaylistDesc = ""
                await auth.refreshPlaylists()
                if isActive {
                    statusMessage = L10n.t("已创建歌单「\(name)」，点击即可添加歌曲", "プレイリスト「\(name)」を作成しました。タップして曲を追加できます")
                    statusIsError = false
                }
            } catch {
                if isCancelledError(error) { return }
                if isActive {
                    statusMessage = error.localizedDescription
                    statusIsError = true
                }
            }
        }
    }

    private func add(to playlist: UserPlaylistDto) {
        guard !isBusy else { return }
        submittingPlaylistId = playlist.id
        didMutatePlaylists = true
        statusMessage = nil
        statusIsError = false
        Task {
            defer { submittingPlaylistId = nil }
            do {
                _ = try await APIClient.shared.addTracksToPlaylist(id: playlist.id, tracks: [track])
                await auth.refreshPlaylists()
                if isActive {
                    dismiss()
                }
            } catch {
                if isCancelledError(error) { return }
                if isActive {
                    statusMessage = error.localizedDescription
                    statusIsError = true
                }
            }
        }
    }

    private func isCancelledError(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}

func formatDuration(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "00:00" }
    let total = Int(seconds)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
}

private let sharedByteCountFormatter: ByteCountFormatter = {
    let formatter = ByteCountFormatter()
    formatter.allowedUnits = [.useGB, .useMB, .useKB]
    formatter.countStyle = .file
    return formatter
}()

func formatByteSize(_ bytes: Int64) -> String {
    sharedByteCountFormatter.string(fromByteCount: bytes)
}

struct MarkdownBodyView: View {
    let text: String

    private struct StyledText {
        let attributed: AttributedString?
        let raw: String

        func makeText() -> Text {
            if let attributed = attributed {
                return Text(attributed)
            }
            return Text(raw)
        }
    }

    private enum Block: Identifiable {
        case heading(id: Int, level: Int, content: StyledText)
        case bullet(id: Int, content: StyledText)
        case orderedItem(id: Int, marker: String, content: StyledText)
        case quote(id: Int, content: StyledText)
        case codeBlock(id: Int, text: String)
        case paragraph(id: Int, content: StyledText)
        case divider(id: Int)

        var id: Int {
            switch self {
            case .heading(let id, _, _),
                 .bullet(let id, _),
                 .orderedItem(let id, _, _),
                 .quote(let id, _),
                 .codeBlock(let id, _),
                 .paragraph(let id, _),
                 .divider(let id):
                return id
            }
        }
    }

    private final class CachedBlocks {
        let blocks: [Block]
        init(blocks: [Block]) {
            self.blocks = blocks
        }
    }

    private static let blockCache: NSCache<NSString, CachedBlocks> = {
        let cache = NSCache<NSString, CachedBlocks>()
        cache.countLimit = 40
        return cache
    }()

    private static func parsedBlocks(for text: String) -> [Block] {
        let key = text as NSString
        if let cached = blockCache.object(forKey: key) {
            return cached.blocks
        }

        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var result: [Block] = []
        var inCodeFence = false
        var codeStartIdx = 0
        var codeBuffer: [String] = []

        for (idx, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if inCodeFence {
                    result.append(.codeBlock(id: codeStartIdx, text: codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll(keepingCapacity: true)
                    inCodeFence = false
                } else {
                    inCodeFence = true
                    codeStartIdx = idx
                }
                continue
            }

            if inCodeFence {
                codeBuffer.append(rawLine)
                continue
            }

            if trimmed.isEmpty {
                continue
            }

            if isHorizontalRule(trimmed) {
                result.append(.divider(id: idx))
            } else if let heading = parseHeading(trimmed) {
                result.append(.heading(id: idx, level: heading.level, content: makeStyledText(heading.text)))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                result.append(.bullet(id: idx, content: makeStyledText(String(trimmed.dropFirst(2)))))
            } else if trimmed.hasPrefix("• ") {
                result.append(.bullet(id: idx, content: makeStyledText(String(trimmed.dropFirst(2)))))
            } else if let ordered = parseOrderedItem(trimmed) {
                result.append(.orderedItem(id: idx, marker: ordered.marker, content: makeStyledText(ordered.text)))
            } else if trimmed.hasPrefix("> ") {
                result.append(.quote(id: idx, content: makeStyledText(String(trimmed.dropFirst(2)))))
            } else if trimmed == ">" {
                continue
            } else {
                result.append(.paragraph(id: idx, content: makeStyledText(trimmed)))
            }
        }

        if inCodeFence && !codeBuffer.isEmpty {
            result.append(.codeBlock(id: codeStartIdx, text: codeBuffer.joined(separator: "\n")))
        }

        blockCache.setObject(CachedBlocks(blocks: result), forKey: key)
        return result
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 3, let first = compact.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        var count = 0
        var index = trimmed.startIndex
        while index < trimmed.endIndex && trimmed[index] == "#" && count < 6 {
            count += 1
            index = trimmed.index(after: index)
        }
        guard count > 0, index < trimmed.endIndex, trimmed[index] == " " else { return nil }
        let rest = trimmed[index...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : (level: count, text: rest)
    }

    private static func parseOrderedItem(_ trimmed: String) -> (marker: String, text: String)? {
        guard let dotIndex = trimmed.firstIndex(of: ".") else { return nil }
        let digits = trimmed[..<dotIndex]
        guard !digits.isEmpty, digits.count <= 4, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        let afterDot = trimmed.index(after: dotIndex)
        guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " else { return nil }
        let rest = trimmed[afterDot...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : (marker: "\(digits).", text: rest)
    }

    private static func makeStyledText(_ raw: String) -> StyledText {
        let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        )
        return StyledText(attributed: attributed, raw: raw)
    }

    var body: some View {
        let blocks = Self.parsedBlocks(for: text)
        VStack(alignment: .leading, spacing: 5) {
            ForEach(blocks) { block in
                switch block {
                case .divider:
                    Divider().padding(.vertical, 3)
                case .heading(_, let level, let content):
                    content.makeText()
                        .font(headingFont(for: level))
                        .foregroundColor(.primary)
                        .padding(.top, level <= 2 ? 4 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                case .bullet(_, let content):
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(.secondary)
                        content.makeText()
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .orderedItem(_, let marker, let content):
                    HStack(alignment: .top, spacing: 6) {
                        Text(marker)
                            .font(.footnote.monospacedDigit().weight(.semibold))
                            .foregroundColor(.secondary)
                        content.makeText()
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .quote(_, let content):
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color.accentColor.opacity(0.5))
                            .frame(width: 3)
                        content.makeText()
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                case .codeBlock(_, let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.primary.opacity(0.88))
                            .padding(8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                case .paragraph(_, let content):
                    content.makeText()
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1: return .title3.bold()
        case 2: return .headline
        case 3: return .subheadline.weight(.semibold)
        default: return .footnote.weight(.semibold)
        }
    }
}

private struct MiniPlayerBottomSpacer: View {
    @EnvironmentObject private var player: AudioPlayerManager

    var body: some View {
        if player.currentTrack != nil {
            Color.clear
                .frame(height: 82)
                .allowsHitTesting(false)
        }
    }
}

private struct MiniPlayerBottomInsetModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBottomSpacer()
            }
    }
}

extension View {
    func miniPlayerBottomInset() -> some View {
        modifier(MiniPlayerBottomInsetModifier())
    }
}

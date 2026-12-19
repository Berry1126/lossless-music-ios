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

    @Environment(\.displayScale) private var displayScale
    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    private var cacheTaskKey: String {
        "\(urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")#\(Int(size))"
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
        .task(id: cacheTaskKey) {
            let key = cacheTaskKey
            if let cached = ImageCache.shared.cachedImage(
                urlString: urlString,
                targetPointSize: size,
                scale: displayScale
            ) {
                loadedImage = cached
                loadedKey = key
                return
            }
            let img = await ImageCache.shared.loadImage(
                urlString: urlString,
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
        "\(urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")#\(Int(targetSize))"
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
        .task(id: cacheTaskKey) {
            let key = cacheTaskKey
            if let cached = ImageCache.shared.cachedImage(
                urlString: urlString,
                targetPointSize: targetSize,
                scale: displayScale
            ) {
                loadedImage = cached
                loadedKey = key
                return
            }
            let img = await ImageCache.shared.loadImage(
                urlString: urlString,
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
                    if isCurrent {
                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.accentColor)
                            .frame(width: 24, alignment: .center)
                    } else {
                        Text("\(index + 1)")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 24, alignment: .center)
                    }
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
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isCurrent ? Color.accentColor.opacity(0.08) : Color.clear)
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
                    .fill(Color.accentColor.opacity(0.28))
                    .frame(width: geo.size.width * bufferedPct)
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: geo.size.width * playedPct)
            }
            .frame(height: 2.5)
        }
        .frame(height: 2.5)
    }
}

private struct MiniPlayerTitleView: View {
    let track: TrackDto
    let isPlaying: Bool
    let activeQuality: String
    let miniPlayerLyricsEnabled: Bool

    @ObservedObject private var lyricStore = ActiveLyricStore.shared

    var body: some View {
        let lyricText = lyricStore.currentLyricLine?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let showLiveLyric = miniPlayerLyricsEnabled && isPlaying && !lyricText.isEmpty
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
                QualityBadge(text: activeQuality)
            }
        }
    }
}

struct MiniPlayerBar: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var settings: AppSettings
    @Binding var showFullPlayer: Bool

    var body: some View {
        if let track = player.currentTrack {
            VStack(spacing: 0) {
                MiniPlayerProgressBar()

                HStack(spacing: 12) {
                    ArtworkImage(urlString: track.cover, size: 42, cornerRadius: 8)

                    MiniPlayerTitleView(
                        track: track,
                        isPlaying: player.isPlaying,
                        activeQuality: player.activeQuality,
                        miniPlayerLyricsEnabled: settings.miniPlayerLyricsEnabled
                    )

                    Spacer()

                    if player.isLoading || player.isBuffering {
                        ProgressView()
                            .frame(width: 34, height: 34)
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
                .padding(.vertical, 9)
            }
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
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
    @State private var isSubmitting = false
    @State private var showCreatePlaylistSheet = false
    @State private var newPlaylistName = ""
    @State private var newPlaylistDesc = ""
    @State private var isCreatingPlaylist = false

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
                        .disabled(isSubmitting || isCreatingPlaylist)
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
                if auth.isAuthenticated {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            showCreatePlaylistSheet = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .disabled(isSubmitting || isCreatingPlaylist)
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
                            .disabled(newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreatingPlaylist)
                        }
                    }
                }
            }
            .task {
                if auth.isAuthenticated {
                    await auth.refreshPlaylists()
                }
            }
        }
    }

    private func createPlaylist() {
        let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let desc = newPlaylistDesc.trimmingCharacters(in: .whitespacesAndNewlines)
        isCreatingPlaylist = true
        showCreatePlaylistSheet = false
        statusMessage = nil
        Task {
            defer { isCreatingPlaylist = false }
            do {
                _ = try await APIClient.shared.createPlaylist(name: name, description: desc)
                newPlaylistName = ""
                newPlaylistDesc = ""
                await auth.refreshPlaylists()
                statusMessage = L10n.t("已创建歌单「\(name)」，点击即可添加歌曲", "プレイリスト「\(name)」を作成しました。タップして曲を追加できます")
            } catch {
                statusMessage = error.localizedDescription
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

    private enum Block: Identifiable {
        case heading(id: Int, level: Int, text: String)
        case bullet(id: Int, text: String)
        case paragraph(id: Int, text: String)
        case divider(id: Int)

        var id: Int {
            switch self {
            case .heading(let id, _, _),
                 .bullet(let id, _),
                 .paragraph(let id, _),
                 .divider(let id):
                return id
            }
        }
    }

    private var blocks: [Block] {
        var result: [Block] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        for (idx, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                result.append(.divider(id: idx))
            } else if trimmed.hasPrefix("### ") {
                result.append(.heading(id: idx, level: 3, text: String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                result.append(.heading(id: idx, level: 2, text: String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                result.append(.heading(id: idx, level: 1, text: String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                result.append(.bullet(id: idx, text: String(trimmed.dropFirst(2))))
            } else {
                result.append(.paragraph(id: idx, text: trimmed))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(blocks) { block in
                switch block {
                case .divider:
                    Divider().padding(.vertical, 3)
                case .heading(_, let level, let content):
                    inlineMarkdownText(content)
                        .font(level == 1 ? .title3.bold() : (level == 2 ? .headline : .subheadline.weight(.semibold)))
                        .foregroundColor(.primary)
                        .padding(.top, level == 3 ? 2 : 4)
                        .fixedSize(horizontal: false, vertical: true)
                case .bullet(_, let content):
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(.secondary)
                        inlineMarkdownText(content)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .paragraph(_, let content):
                    inlineMarkdownText(content)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inlineMarkdownText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

private struct MiniPlayerBottomInsetModifier: ViewModifier {
    @EnvironmentObject private var player: AudioPlayerManager

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if player.currentTrack != nil {
                    Color.clear
                        .frame(height: 82)
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func miniPlayerBottomInset() -> some View {
        modifier(MiniPlayerBottomInsetModifier())
    }
}

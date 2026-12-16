import SwiftUI

struct NowPlayingView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: AppSettings

    @State private var showLyrics = false
    @State private var showQueueSheet = false
    @State private var showQualitySheet = false
    @State private var showSwitchSourceSheet = false
    @State private var showCommentsSheet = false
    @State private var showPlaylistSheet = false
    @State private var isDraggingSlider = false
    @State private var sliderValue: Double = 0

    var body: some View {
        ZStack {
            backgroundLayer

            VStack(spacing: 16) {
                topBar

                if let track = player.currentTrack {
                    if showLyrics {
                        lyricsSection
                    } else {
                        artworkSection(track: track)
                    }

                    trackMetadataRow(track: track)
                    progressSection
                    transportSection
                    bottomActionsBar(track: track)
                } else {
                    Spacer()
                    Text(L10n.t("当前没有播放中的曲目", "現在再生中の曲はありません"))
                        .foregroundColor(.white.opacity(0.75))
                    Spacer()
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
        .sheet(isPresented: $showQueueSheet) {
            PlayQueueSheet()
        }
        .sheet(isPresented: $showQualitySheet) {
            QualitySelectorSheet()
        }
        .sheet(isPresented: $showSwitchSourceSheet) {
            if let track = player.currentTrack {
                SwitchSourceSheet(track: track)
            }
        }
        .sheet(isPresented: $showCommentsSheet) {
            if let track = player.currentTrack {
                TrackCommentsSheet(track: track)
            }
        }
        .sheet(isPresented: $showPlaylistSheet) {
            if let track = player.currentTrack {
                AddToPlaylistSheet(track: track)
            }
        }
    }

    private var backgroundLayer: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let cover = player.currentTrack?.cover, let url = URL(string: cover) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 55)
                            .opacity(0.48)
                            .ignoresSafeArea()
                    }
                }
            }
            LinearGradient(
                colors: [Color.black.opacity(0.45), Color.black.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
            }

            Spacer()

            VStack(spacing: 2) {
                Text(showLyrics ? L10n.t("歌词", "歌詞") : L10n.t("正在播放", "再生中"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.75))
                if let fmt = player.activeFormat {
                    Text("\(player.activeQuality.uppercased()) · \(fmt.uppercased())")
                        .font(.caption2.monospaced())
                        .foregroundColor(.white.opacity(0.6))
                }
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showLyrics.toggle()
                }
            } label: {
                Image(systemName: showLyrics ? "photo" : "quote.bubble")
                    .font(.body)
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
            }
        }
    }

    private func artworkSection(track: TrackDto) -> some View {
        VStack {
            Spacer(minLength: 8)
            ArtworkImage(urlString: track.cover, size: 280, cornerRadius: 18)
                .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
                .onTapGesture {
                    withAnimation { showLyrics = true }
                }
            Spacer(minLength: 8)
        }
        .frame(maxHeight: .infinity)
    }

    private var lyricsSection: some View {
        Group {
            if player.lyrics.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "text.quote")
                        .font(.largeTitle)
                        .foregroundColor(.white.opacity(0.45))
                    Text(L10n.t("暂无歌词", "歌詞がありません"))
                        .foregroundColor(.white.opacity(0.65))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let activeIdx = LyricsParser.activeIndex(in: player.lyrics, at: player.currentTime)
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 14) {
                            ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { idx, line in
                                let isActive = idx == activeIdx
                                VStack(spacing: 4) {
                                    Text(line.text)
                                        .font(isActive ? .title3.bold() : .body)
                                        .foregroundColor(isActive ? .white : .white.opacity(0.48))
                                        .multilineTextAlignment(.center)
                                    if settings.showTranslatedLyrics, let trans = line.translation, !trans.isEmpty {
                                        Text(trans)
                                            .font(.caption)
                                            .foregroundColor(isActive ? .white.opacity(0.85) : .white.opacity(0.38))
                                            .multilineTextAlignment(.center)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .id(line.id)
                                .onTapGesture {
                                    player.seek(to: line.time)
                                }
                            }
                        }
                        .padding(.vertical, 36)
                    }
                    .onChange(of: activeIdx) { newIdx in
                        if let i = newIdx, i < player.lyrics.count {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                proxy.scrollTo(player.lyrics[i].id, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func trackMetadataRow(track: TrackDto) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.title3.bold())
                    .foregroundColor(.white)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(track.displayArtist)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.75))
                        .lineLimit(1)
                    PlatformBadge(platform: track.platform)
                }
                if let err = player.errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red.opacity(0.9))
                        .lineLimit(2)
                }
            }
            Spacer()
            Button {
                Task { await auth.toggleFavorite(track) }
            } label: {
                Image(systemName: auth.isFavorite(track) ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundColor(auth.isFavorite(track) ? .red : .white.opacity(0.85))
            }
        }
    }

    private var progressSection: some View {
        VStack(spacing: 4) {
            let maxVal = max(player.duration, 1)
            Slider(
                value: Binding(
                    get: { isDraggingSlider ? sliderValue : min(player.currentTime, maxVal) },
                    set: { val in
                        isDraggingSlider = true
                        sliderValue = val
                    }
                ),
                in: 0...maxVal,
                onEditingChanged: { editing in
                    if !editing {
                        player.seek(to: sliderValue)
                        isDraggingSlider = false
                    }
                }
            )
            .tint(.white)

            HStack {
                Text(formatDuration(isDraggingSlider ? sliderValue : player.currentTime))
                Spacer()
                Text(formatDuration(player.duration))
            }
            .font(.caption2.monospacedDigit())
            .foregroundColor(.white.opacity(0.65))
        }
    }

    private var transportSection: some View {
        HStack(spacing: 28) {
            Button {
                player.playMode = player.playMode.nextMode()
            } label: {
                Image(systemName: player.playMode.iconName)
                    .font(.title3)
                    .foregroundColor(.white.opacity(0.85))
            }

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2)
                    .foregroundColor(.white)
            }

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 64, height: 64)
                    if player.isLoading {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2)
                            .foregroundColor(.black)
                    }
                }
            }

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
                    .foregroundColor(.white)
            }

            Button {
                showQueueSheet = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .foregroundColor(.white.opacity(0.85))
            }
        }
        .padding(.vertical, 4)
    }

    private func bottomActionsBar(track: TrackDto) -> some View {
        HStack {
            Button {
                showQualitySheet = true
            } label: {
                Label(player.activeQuality.uppercased(), systemImage: "hifispeaker")
                    .font(.caption.weight(.semibold))
            }
            Spacer()
            Button {
                showSwitchSourceSheet = true
            } label: {
                Label(L10n.t("换源", "音源切替"), systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
            }
            Spacer()
            Button {
                downloads.startDownload(track: track, quality: settings.preferredDownloadQuality)
            } label: {
                Label(
                    downloads.localFile(for: track) != nil ? L10n.t("已下载", "保存済") : L10n.t("下载", "保存"),
                    systemImage: downloads.localFile(for: track) != nil ? "checkmark.circle.fill" : "arrow.down.circle"
                )
                .font(.caption)
            }
            Spacer()
            Button {
                showCommentsSheet = true
            } label: {
                Label(L10n.t("评论", "コメント"), systemImage: "text.bubble")
                    .font(.caption)
            }
            Spacer()
            Button {
                showPlaylistSheet = true
            } label: {
                Label(L10n.t("歌单", "リスト"), systemImage: "folder.badge.plus")
                    .font(.caption)
            }
        }
        .foregroundColor(.white.opacity(0.85))
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

struct PlayQueueSheet: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.element.id) { idx, track in
                    Button {
                        player.playAt(index: idx)
                    } label: {
                        HStack {
                            Text("\(idx + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.body.weight(idx == player.currentIndex ? .bold : .regular))
                                    .foregroundColor(idx == player.currentIndex ? .accentColor : .primary)
                                Text(track.displayArtist)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            PlatformBadge(platform: track.platform)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    player.removeFromQueue(at: offsets)
                }
            }
            .navigationTitle(L10n.t("播放队列 (\(player.queue.count))", "再生キュー (\(player.queue.count))"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button(L10n.t("清空", "消去")) {
                        player.stop()
                        dismiss()
                    }
                }
            }
        }
    }
}

struct QualitySelectorSheet: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(AudioQuality.allCases) { q in
                    Button {
                        player.switchQuality(q.rawValue)
                        dismiss()
                    } label: {
                        HStack {
                            Text(q.displayName)
                            Spacer()
                            QualityBadge(text: q.shortBadge)
                            if player.activeQuality.lowercased() == q.rawValue {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.accentColor)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle(L10n.t("切换播放音质", "再生音質を変更"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
            }
        }
    }
}

struct SwitchSourceSheet: View {
    let track: TrackDto
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [TrackDto] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView(L10n.t("正在全网匹配替代音源...", "代替音源を検索中..."))
                } else if let errorMessage = errorMessage {
                    Text(errorMessage).foregroundColor(.secondary)
                } else if candidates.isEmpty {
                    Text(L10n.t("未找到可用的替代音源", "利用可能な代替音源が見つかりません")).foregroundColor(.secondary)
                } else {
                    ForEach(candidates) { item in
                        Button {
                            player.switchToTrack(item)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(urlString: item.cover, size: 46, cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.body.weight(.medium))
                                    HStack(spacing: 6) {
                                        PlatformBadge(platform: item.platform)
                                        Text(item.displayArtist)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle(L10n.t("切换音源", "音源を切り替え"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
            }
            .task {
                isLoading = true
                defer { isLoading = false }
                do {
                    let res = try await APIClient.shared.switchSource(
                        title: track.title,
                        artist: track.displayArtist,
                        excludePlatform: track.platform,
                        limit: 20
                    )
                    candidates = res.items
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

struct TrackCommentsSheet: View {
    let track: TrackDto
    @Environment(\.dismiss) private var dismiss
    @State private var data: TrackCommentsData?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView(L10n.t("加载评论...", "コメントを読み込み中..."))
                } else if let reason = data?.unsupportedReason, !reason.isEmpty {
                    Text(reason).foregroundColor(.secondary)
                } else if let errorMessage = errorMessage {
                    Text(errorMessage).foregroundColor(.secondary)
                } else if let data = data {
                    if !data.hotComments.isEmpty {
                        Section(L10n.t("热门评论", "人気コメント")) {
                            ForEach(data.hotComments) { item in
                                commentRow(item)
                            }
                        }
                    }
                    Section(L10n.t("最新评论 (\(data.total ?? data.comments.count))", "最新コメント (\(data.total ?? data.comments.count))")) {
                        ForEach(data.comments) { item in
                            commentRow(item)
                        }
                    }
                }
            }
            .navigationTitle(L10n.t("歌曲评论", "コメント"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
            }
            .task {
                isLoading = true
                defer { isLoading = false }
                do {
                    data = try await APIClient.shared.fetchComments(
                        platform: track.platform ?? "netease",
                        songId: track.effectiveSongId
                    )
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func commentRow(_ item: CommentItemDto) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ArtworkImage(urlString: item.avatarUrl, size: 28, cornerRadius: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.nickname ?? L10n.t("匿名用户", "匿名ユーザー"))
                        .font(.caption.weight(.semibold))
                    if let t = item.timeDisplay, !t.isEmpty {
                        Text(t)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                if let likes = item.likedCount {
                    Label("\(likes)", systemImage: "hand.thumbsup")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            Text(item.content ?? "")
                .font(.subheadline)
        }
        .padding(.vertical, 4)
    }
}

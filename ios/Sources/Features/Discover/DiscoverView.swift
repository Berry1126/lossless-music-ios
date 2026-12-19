import SwiftUI

struct DiscoverView: View {
    @EnvironmentObject private var auth: AuthStore
    @ObservedObject private var updateService = AppUpdateService.shared

    @State private var homeData: DiscoverHomeData?
    @State private var hotArtists: [ArtistDto] = []
    @State private var selectedCategory: String?
    @State private var isLoading = false
    @State private var isRefreshingBatch = false
    @State private var discoverSeed = 1
    @State private var errorMessage: String?
    @State private var selectedAnnouncement: AnnouncementDto?
    @State private var showUpdatesSheet = false
    @State private var dismissedUpdateTag: String?

    private var activeIosAnnouncement: AnnouncementDto? {
        guard let iosAnn = updateService.iosAnnouncement,
              iosAnn.enabled == true,
              let content = iosAnn.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            return nil
        }
        let mode = {
            let m = iosAnn.displayMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            if !m.isEmpty { return m }
            return (updateService.remoteConfig?.announcementMode ?? "popup").lowercased()
        }()
        guard mode != "silent" else { return nil }
        return iosAnn.toAnnouncementDto()
    }

    private var shouldShowGlobalAnnouncement: Bool {
        guard let ann = auth.announcement, ann.enabled == true,
              let content = ann.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            return false
        }
        if let iosAnn = activeIosAnnouncement,
           (iosAnn.title ?? "") == (ann.title ?? ""),
           (iosAnn.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == content {
            return false
        }
        return true
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if updateService.maintenanceEnabled {
                        maintenanceBanner(
                            message: updateService.maintenanceMessage
                                ?? L10n.t("服务端正在维护中，部分功能可能暂时不可用。", "現在サーバーメンテナンス中のため、一部機能が利用できない場合があります。")
                        )
                    }

                    if updateService.hasUpdate,
                       let latest = updateService.latestRelease,
                       dismissedUpdateTag != latest.tagName {
                        updateAvailableBanner(release: latest)
                    }

                    if let iosAnn = activeIosAnnouncement,
                       let content = iosAnn.content?.trimmingCharacters(in: .whitespacesAndNewlines) {
                        announcementCard(
                            title: iosAnn.title ?? L10n.t("iOS 专属公告", "iOS お知らせ"),
                            content: content,
                            announcement: iosAnn
                        )
                    }

                    if shouldShowGlobalAnnouncement,
                       let ann = auth.announcement,
                       let content = ann.content?.trimmingCharacters(in: .whitespacesAndNewlines) {
                        announcementCard(
                            title: ann.title ?? L10n.t("系统公告", "お知らせ"),
                            content: content,
                            announcement: ann
                        )
                    }

                    if let categories = homeData?.categories, !categories.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                categoryChip(title: L10n.t("全部", "すべて"), isSelected: selectedCategory == nil) {
                                    selectedCategory = nil
                                    discoverSeed = 1
                                    Task { await loadHome(refresh: false) }
                                }
                                ForEach(categories, id: \.self) { cat in
                                    categoryChip(title: cat, isSelected: selectedCategory == cat) {
                                        selectedCategory = cat
                                        discoverSeed = 1
                                        Task { await loadHome(refresh: false) }
                                    }
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    if let charts = homeData?.charts, !charts.isEmpty {
                        sectionHeader(title: L10n.t("热门榜单", "人気チャート"))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(charts) { chart in
                                    NavigationLink {
                                        ChartDetailView(chart: chart)
                                    } label: {
                                        chartCard(chart)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    if let playlists = homeData?.playlists, !playlists.isEmpty {
                        HStack {
                            Text(L10n.t("精选歌单", "おすすめプレイリスト"))
                                .font(.title3.bold())
                            Spacer()
                            Button {
                                Task { await shuffleDiscoverBatch() }
                            } label: {
                                HStack(spacing: 4) {
                                    if isRefreshingBatch {
                                        ProgressView()
                                            .scaleEffect(0.75)
                                    } else {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                            .font(.caption.weight(.semibold))
                                    }
                                    Text(L10n.t("换一批", "入れ替え"))
                                        .font(.subheadline.weight(.medium))
                                }
                                .foregroundColor(.accentColor)
                            }
                            .buttonStyle(.plain)
                            .disabled(isRefreshingBatch)
                        }
                        .padding(.horizontal)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
                            ForEach(playlists) { pl in
                                NavigationLink {
                                    RemotePlaylistDetailView(
                                        title: pl.title,
                                        platform: pl.platform ?? "netease",
                                        playlistId: pl.playlistId,
                                        cover: pl.cover
                                    )
                                } label: {
                                    playlistGridCard(pl)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }

                    if !hotArtists.isEmpty {
                        HStack {
                            Text(L10n.t("热门歌手", "人気アーティスト"))
                                .font(.title3.bold())
                            Spacer()
                            NavigationLink(L10n.t("全部", "すべて")) {
                                HotArtistsView()
                            }
                            .font(.subheadline)
                        }
                        .padding(.horizontal)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(hotArtists.prefix(12)) { artist in
                                    NavigationLink {
                                        ArtistDetailView(artist: artist)
                                    } label: {
                                        VStack(spacing: 6) {
                                            ArtworkImage(urlString: artist.avatar, size: 72, cornerRadius: 36)
                                            Text(artist.name)
                                                .font(.caption.weight(.medium))
                                                .lineLimit(1)
                                                .frame(width: 76)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    if isLoading && homeData == nil {
                        ProgressView(L10n.t("正在加载发现页...", "読み込み中..."))
                            .frame(maxWidth: .infinity, minHeight: 200)
                    } else if let errorMessage = errorMessage, homeData == nil {
                        VStack(spacing: 10) {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            Button(L10n.t("重试", "再試行")) {
                                Task { await loadAll() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                .padding(.top, 8)
            }
            .miniPlayerBottomInset()
            .navigationTitle(L10n.t("发现音乐", "音楽を発見"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        discoverSeed += 1
                        Task { await loadHome(refresh: true, seed: "\(discoverSeed)") }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .refreshable {
                await loadAll()
            }
            .task {
                if homeData == nil {
                    if let snapHome = APIClient.loadCachedDiscoverHomeSnapshot() {
                        homeData = snapHome
                    }
                    if hotArtists.isEmpty, let snapArtists = APIClient.loadCachedHotArtistsSnapshot() {
                        hotArtists = snapArtists
                    }
                    await loadAll()
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { selectedAnnouncement != nil },
                    set: { if !$0 { selectedAnnouncement = nil } }
                )
            ) {
                if let ann = selectedAnnouncement {
                    AnnouncementDetailSheet(announcement: ann)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $showUpdatesSheet) {
                NavigationStack {
                    AppUpdatesView(isSheet: true)
                }
            }
        }
    }

    private func loadAll() async {
        async let h: Void = loadHome(refresh: false)
        async let a: Void = loadHotArtists()
        _ = await (h, a)
    }

    private func loadHome(refresh: Bool, seed: String? = nil) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            homeData = try await APIClient.shared.discoverHome(
                source: "all",
                category: selectedCategory ?? "全部",
                limit: 20,
                refresh: refresh,
                seed: seed
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func shuffleDiscoverBatch() async {
        guard !isRefreshingBatch else { return }
        discoverSeed += 1
        isRefreshingBatch = true
        defer { isRefreshingBatch = false }
        do {
            let next = try await APIClient.shared.discoverHome(
                source: "all",
                category: selectedCategory ?? "全部",
                limit: 20,
                refresh: true,
                seed: "\(discoverSeed)"
            )
            homeData = next
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadHotArtists() async {
        if let res = try? await APIClient.shared.hotArtists(limit: 16, offset: 0) {
            hotArtists = res.items
        }
    }

    private func sectionHeader(title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .padding(.horizontal)
    }

    private func maintenanceBanner(message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .foregroundColor(.orange)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("服务维护公告", "メンテナンスのお知らせ"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                Text(message)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(Color.orange.opacity(0.12))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.orange.opacity(0.32), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal)
    }

    private func announcementCard(title: String, content: String, announcement: AnnouncementDto) -> some View {
        Button {
            selectedAnnouncement = announcement
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "megaphone.fill")
                        .foregroundColor(.accentColor)
                    Text(title)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Spacer()
                    HStack(spacing: 3) {
                        Text(L10n.t("查看全文", "全文を見る"))
                            .font(.caption2.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundColor(.accentColor)
                }
                Text(content)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.accentColor.opacity(0.09))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }

    private func updateAvailableBanner(release: GitHubReleaseDto) -> some View {
        HStack(spacing: 10) {
            Button {
                showUpdatesSheet = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.app.fill")
                        .font(.title3)
                        .foregroundColor(.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("发现新版本 \(release.tagName)", "新バージョン \(release.tagName) が利用可能"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                        Text(L10n.t("点击查看更新说明并下载", "タップして更新内容を確認・ダウンロード"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                dismissedUpdateTag = release.tagName
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Color.green.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal)
    }

    private func categoryChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.14))
                .foregroundColor(isSelected ? .white : .primary)
                .clipShape(Capsule())
        }
    }

    private func chartCard(_ chart: ChartMetaDto) -> some View {
        let hexColors = (chart.accentGradient ?? chart.gradient ?? []).compactMap { Color(hex: $0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ArtworkImage(urlString: chart.cover, size: 56, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 3) {
                    Text(chart.title)
                        .font(.headline)
                        .lineLimit(1)
                    if let sub = chart.subtitle ?? chart.platformLabel, !sub.isEmpty {
                        Text(sub)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    if let badge = chart.badge, !badge.isEmpty {
                        QualityBadge(text: badge)
                    }
                }
            }
            if let previews = chart.previewTracks, !previews.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(previews.prefix(3).enumerated()), id: \.offset) { idx, item in
                        HStack(spacing: 6) {
                            Text("\(idx + 1)")
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundColor(idx == 0 ? .accentColor : .secondary)
                                .frame(width: 12, alignment: .leading)
                            Text("\(item.title ?? "") - \(item.artist ?? "")")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 232, alignment: .leading)
        .background {
            ZStack {
                Color(.secondarySystemBackground)
                if hexColors.count >= 2 {
                    LinearGradient(
                        colors: hexColors.map { $0.opacity(0.16) },
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }

    private func playlistGridCard(_ pl: CuratedPlaylistDto) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        FlexibleArtworkImage(urlString: pl.cover, targetSize: 180, cornerRadius: 10)
                    }
                if let playCount = pl.playCount, !playCount.isEmpty {
                    Label(playCount, systemImage: "headphones")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                        .padding(6)
                }
            }

            Text(pl.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 36, alignment: .topLeading)

            HStack(spacing: 4) {
                PlatformBadge(platform: pl.platform)
                if let count = pl.trackCount {
                    Text(L10n.t("\(count)首", "\(count)曲"))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
    }
}

struct ChartDetailView: View {
    let chart: ChartMetaDto
    @State private var tracks: [TrackDto] = []
    @State private var isLoading = false
    @State private var isRefreshingBatch = false
    @State private var discoverSeed = 1
    @State private var errorMessage: String?
    @State private var sheetTrack: TrackDto?

    var body: some View {
        List {
            if !tracks.isEmpty {
                Button {
                    if let first = tracks.first {
                        AudioPlayerManager.shared.play(track: first, in: tracks)
                    }
                } label: {
                    Label(L10n.t("播放全部 (\(tracks.count) 首)", "すべて再生 (\(tracks.count) 曲)"), systemImage: "play.circle.fill")
                        .font(.headline)
                        .foregroundColor(.accentColor)
                }
            }

            ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                TrackRowView(
                    track: track,
                    index: idx,
                    onTap: { AudioPlayerManager.shared.play(track: track, in: tracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(chart.title)
        .overlay {
            if isLoading && tracks.isEmpty {
                ProgressView(L10n.t("加载榜单...", "チャートを読み込み中..."))
            } else if let errorMessage = errorMessage, tracks.isEmpty {
                Text(errorMessage).foregroundColor(.secondary)
            }
        }
        .sheet(item: $sheetTrack) { t in
            AddToPlaylistSheet(track: t)
        }
        .task {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let res = try await APIClient.shared.chartDetail(chartKey: chart.key, limit: 100, offset: 0)
            tracks = res.items
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct RemotePlaylistDetailView: View {
    let title: String
    let platform: String
    let playlistId: String
    let cover: String?

    @EnvironmentObject private var auth: AuthStore
    @State private var tracks: [TrackDto] = []
    @State private var displayTitle: String = ""
    @State private var isLoading = false
    @State private var isTogglingCollect = false
    @State private var collectMessage: String?
    @State private var errorMessage: String?
    @State private var sheetTrack: TrackDto?

    private var isCollected: Bool {
        auth.isPlaylistCollected(platform: platform, playlistId: playlistId)
    }

    var body: some View {
        List {
            if let collectMessage = collectMessage, !collectMessage.isEmpty {
                Section {
                    Text(collectMessage)
                        .font(.footnote)
                        .foregroundColor(.accentColor)
                }
            }

            if !tracks.isEmpty {
                Button {
                    if let first = tracks.first {
                        AudioPlayerManager.shared.play(track: first, in: tracks)
                    }
                } label: {
                    Label(L10n.t("播放全部 (\(tracks.count) 首)", "すべて再生 (\(tracks.count) 曲)"), systemImage: "play.circle.fill")
                        .font(.headline)
                        .foregroundColor(.accentColor)
                }
            }

            ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                TrackRowView(
                    track: track,
                    index: idx,
                    onTap: { AudioPlayerManager.shared.play(track: track, in: tracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(displayTitle.isEmpty ? title : displayTitle)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    toggleCollect()
                } label: {
                    if isTogglingCollect {
                        ProgressView()
                    } else {
                        Image(systemName: isCollected ? "heart.fill" : "heart")
                            .foregroundColor(isCollected ? .red : .primary)
                    }
                }
                .disabled(isTogglingCollect)
            }
        }
        .overlay {
            if isLoading && tracks.isEmpty {
                ProgressView(L10n.t("加载歌单...", "プレイリストを読み込み中..."))
            } else if let errorMessage = errorMessage, tracks.isEmpty {
                Text(errorMessage).foregroundColor(.secondary)
            }
        }
        .sheet(item: $sheetTrack) { t in
            AddToPlaylistSheet(track: t)
        }
        .task {
            isLoading = true
            defer { isLoading = false }
            do {
                let res = try await APIClient.shared.discoverPlaylist(platform: platform, playlistId: playlistId, limit: 200)
                tracks = res.items
                if let t = res.title, !t.isEmpty {
                    displayTitle = t
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func toggleCollect() {
        guard auth.isAuthenticated else {
            collectMessage = L10n.t("请先在「我的」页面登录后再收藏歌单", "「マイページ」でログインしてからプレイリストをお気に入り登録してください")
            return
        }
        isTogglingCollect = true
        collectMessage = nil
        Task {
            defer { isTogglingCollect = false }
            do {
                let collected = try await auth.toggleCollectPlaylist(
                    title: displayTitle.isEmpty ? title : displayTitle,
                    platform: platform,
                    playlistId: playlistId,
                    cover: cover,
                    tracks: tracks
                )
                collectMessage = collected
                    ? L10n.t("已收藏到「我的歌单」", "「マイプレイリスト」にお気に入り登録しました")
                    : L10n.t("已取消收藏该歌单", "お気に入り登録を解除しました")
            } catch {
                collectMessage = error.localizedDescription
            }
        }
    }
}

struct HotArtistsView: View {
    @State private var artists: [ArtistDto] = []
    @State private var areas: [ArtistAreaOption] = []
    @State private var selectedArea: String?
    @State private var isLoading = false

    var body: some View {
        List {
            if !areas.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(areas) { area in
                            Button(area.label) {
                                selectedArea = area.key
                                Task { await load() }
                            }
                            .buttonStyle(.bordered)
                            .tint(selectedArea == area.key ? .accentColor : .secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            ForEach(artists) { artist in
                NavigationLink {
                    ArtistDetailView(artist: artist)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkImage(urlString: artist.avatar, size: 48, cornerRadius: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(artist.name)
                                .font(.body.weight(.medium))
                            PlatformBadge(platform: artist.platform)
                        }
                    }
                }
            }
        }
        .miniPlayerBottomInset()
        .navigationTitle(L10n.t("热门歌手", "人気アーティスト"))
        .overlay {
            if isLoading && artists.isEmpty {
                ProgressView()
            }
        }
        .task {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await APIClient.shared.hotArtists(area: selectedArea, limit: 50, offset: 0) {
            artists = res.items
            if let a = res.areas, !a.isEmpty { areas = a }
        }
    }
}

struct ArtistDetailView: View {
    let artist: ArtistDto
    @State private var tracks: [TrackDto] = []
    @State private var detailArtist: ArtistDto?
    @State private var isLoading = false
    @State private var sheetTrack: TrackDto?

    var body: some View {
        List {
            if let info = detailArtist ?? Optional(artist) {
                HStack(spacing: 14) {
                    ArtworkImage(urlString: info.avatar, size: 70, cornerRadius: 35)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.name)
                            .font(.title3.bold())
                        if let desc = info.description, !desc.isEmpty {
                            Text(desc)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(3)
                        }
                    }
                }
                .padding(.vertical, 6)
            }

            if !tracks.isEmpty {
                Button {
                    if let first = tracks.first {
                        AudioPlayerManager.shared.play(track: first, in: tracks)
                    }
                } label: {
                    Label(L10n.t("播放全部 (\(tracks.count) 首)", "すべて再生 (\(tracks.count) 曲)"), systemImage: "play.circle.fill")
                        .font(.headline)
                        .foregroundColor(.accentColor)
                }
            }

            ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                TrackRowView(
                    track: track,
                    index: idx,
                    onTap: { AudioPlayerManager.shared.play(track: track, in: tracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(artist.name)
        .overlay {
            if isLoading && tracks.isEmpty {
                ProgressView()
            }
        }
        .sheet(item: $sheetTrack) { t in
            AddToPlaylistSheet(track: t)
        }
        .task {
            isLoading = true
            defer { isLoading = false }
            if let res = try? await APIClient.shared.artistDetail(
                platform: artist.platform ?? "netease",
                artistId: artist.artistId,
                name: artist.name,
                mode: "songs",
                limit: 50
            ) {
                detailArtist = res.artist
                tracks = res.tracks
            }
        }
    }
}

struct AlbumDetailView: View {
    let platform: String
    let albumId: String
    let fallbackTitle: String

    @State private var detail: AlbumDetailData?
    @State private var isLoading = false
    @State private var sheetTrack: TrackDto?

    var body: some View {
        List {
            if let detail = detail {
                HStack(spacing: 14) {
                    ArtworkImage(urlString: detail.cover, size: 80, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(detail.title ?? fallbackTitle)
                            .font(.headline)
                        Text(detail.artist ?? "")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        if let pub = detail.publishTime, !pub.isEmpty {
                            Text(pub)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.vertical, 6)

                if !detail.tracks.isEmpty {
                    Button {
                        if let first = detail.tracks.first {
                            AudioPlayerManager.shared.play(track: first, in: detail.tracks)
                        }
                    } label: {
                        Label(L10n.t("播放全部 (\(detail.tracks.count) 首)", "すべて再生 (\(detail.tracks.count) 曲)"), systemImage: "play.circle.fill")
                            .font(.headline)
                            .foregroundColor(.accentColor)
                    }
                }

                ForEach(Array(detail.tracks.enumerated()), id: \.offset) { idx, track in
                    TrackRowView(
                        track: track,
                        index: idx,
                        onTap: { AudioPlayerManager.shared.play(track: track, in: detail.tracks) },
                        onAddToPlaylist: { sheetTrack = $0 }
                    )
                }
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(detail?.title ?? fallbackTitle)
        .overlay {
            if isLoading && detail == nil {
                ProgressView()
            }
        }
        .sheet(item: $sheetTrack) { t in
            AddToPlaylistSheet(track: t)
        }
        .task {
            isLoading = true
            defer { isLoading = false }
            detail = try? await APIClient.shared.albumDetail(platform: platform, albumId: albumId)
        }
    }
}

struct AnnouncementDetailSheet: View {
    let announcement: AnnouncementDto
    @Environment(\.dismiss) private var dismiss

    private var titleText: String {
        let t = announcement.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? L10n.t("系统公告", "お知らせ") : t
    }

    private var contentText: String {
        announcement.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var metadataLine: String? {
        var parts: [String] = []
        if let ver = announcement.version?.trimmingCharacters(in: .whitespacesAndNewlines), !ver.isEmpty {
            parts.append("v\(ver)")
        }
        if let updated = announcement.updatedAt?.trimmingCharacters(in: .whitespacesAndNewlines), !updated.isEmpty {
            parts.append(updated)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(titleText)
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let meta = metadataLine {
                        Text(meta)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Divider()

                    if let attributed = try? AttributedString(
                        markdown: contentText,
                        options: AttributedString.MarkdownParsingOptions(
                            interpretedSyntax: .inlineOnlyPreservingWhitespace
                        )
                    ) {
                        Text(attributed)
                            .font(.body)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(contentText)
                            .font(.body)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(20)
            }
            .navigationTitle(L10n.t("公告详情", "お知らせ詳細"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) {
                        dismiss()
                    }
                }
            }
        }
    }
}

import SwiftUI

struct DiscoverView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var player: AudioPlayerManager

    @State private var homeData: DiscoverHomeData?
    @State private var hotArtists: [ArtistDto] = []
    @State private var selectedCategory: String?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if let ann = auth.announcement, ann.enabled == true,
                       let content = ann.content, !content.isEmpty {
                        announcementCard(title: ann.title ?? L10n.t("系统公告", "お知らせ"), content: content)
                    }

                    if let categories = homeData?.categories, !categories.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                categoryChip(title: L10n.t("全部", "すべて"), isSelected: selectedCategory == nil) {
                                    selectedCategory = nil
                                    Task { await loadHome(refresh: false) }
                                }
                                ForEach(categories, id: \.self) { cat in
                                    categoryChip(title: cat, isSelected: selectedCategory == cat) {
                                        selectedCategory = cat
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
                        sectionHeader(title: L10n.t("精选歌单", "おすすめプレイリスト"))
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

                    Spacer(minLength: 80)
                }
                .padding(.top, 8)
            }
            .navigationTitle(L10n.t("发现音乐", "音楽を発見"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await loadHome(refresh: true) }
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
                    await loadAll()
                }
            }
        }
    }

    private func loadAll() async {
        async let h: Void = loadHome(refresh: false)
        async let a: Void = loadHotArtists()
        _ = await (h, a)
    }

    private func loadHome(refresh: Bool) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            homeData = try await APIClient.shared.discoverHome(category: selectedCategory, limit: 20, refresh: refresh)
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

    private func announcementCard(title: String, content: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "megaphone.fill")
                    .foregroundColor(.accentColor)
                Text(title)
                    .font(.subheadline.bold())
            }
            Text(content)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.accentColor.opacity(0.09))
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
            GeometryReader { geo in
                ZStack(alignment: .bottomTrailing) {
                    ArtworkImage(urlString: pl.cover, size: geo.size.width, cornerRadius: 10)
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
            }
            .aspectRatio(1, contentMode: .fit)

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
    @EnvironmentObject private var player: AudioPlayerManager
    @State private var tracks: [TrackDto] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var sheetTrack: TrackDto?

    var body: some View {
        List {
            if !tracks.isEmpty {
                Button {
                    if let first = tracks.first {
                        player.play(track: first, in: tracks)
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
                    onTap: { player.play(track: track, in: tracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }

            Color.clear.frame(height: 80).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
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

    @EnvironmentObject private var player: AudioPlayerManager
    @State private var tracks: [TrackDto] = []
    @State private var displayTitle: String = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var sheetTrack: TrackDto?

    var body: some View {
        List {
            if !tracks.isEmpty {
                Button {
                    if let first = tracks.first {
                        player.play(track: first, in: tracks)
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
                    onTap: { player.play(track: track, in: tracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }

            Color.clear.frame(height: 80).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationTitle(displayTitle.isEmpty ? title : displayTitle)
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

            Color.clear.frame(height: 80).listRowSeparator(.hidden)
        }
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
    @EnvironmentObject private var player: AudioPlayerManager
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
                        player.play(track: first, in: tracks)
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
                    onTap: { player.play(track: track, in: tracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }

            Color.clear.frame(height: 80).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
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

    @EnvironmentObject private var player: AudioPlayerManager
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
                            player.play(track: first, in: detail.tracks)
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
                        onTap: { player.play(track: track, in: detail.tracks) },
                        onAddToPlaylist: { sheetTrack = $0 }
                    )
                }

                Color.clear.frame(height: 80).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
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

import SwiftUI

enum SearchSegment: String, CaseIterable, Identifiable {
    case songs
    case playlists
    case artists
    case parse

    var id: String { rawValue }

    var title: String {
        switch self {
        case .songs: return L10n.t("歌曲", "楽曲")
        case .playlists: return L10n.t("歌单", "プレイリスト")
        case .artists: return L10n.t("歌手", "アーティスト")
        case .parse: return L10n.t("链接解析", "リンク解析")
        }
    }
}

private struct SearchIndexedTrack: Identifiable {
    let id: String
    let index: Int
    let track: TrackDto
}

private func makeSearchIndexedTracks(_ tracks: [TrackDto]) -> [SearchIndexedTrack] {
    var counts: [String: Int] = [:]
    counts.reserveCapacity(tracks.count)
    return tracks.enumerated().map { idx, track in
        let base = track.id
        let occ = counts[base, default: 0]
        counts[base] = occ + 1
        return SearchIndexedTrack(id: "\(base)#\(occ)", index: idx, track: track)
    }
}

private struct SearchUniqueItem<Value>: Identifiable {
    let id: String
    let value: Value
}

private func makeSearchUniqueItems<Value>(_ items: [Value], key: (Value) -> String) -> [SearchUniqueItem<Value>] {
    var counts: [String: Int] = [:]
    counts.reserveCapacity(items.count)
    return items.map { item in
        let base = key(item)
        let occ = counts[base, default: 0]
        counts[base] = occ + 1
        return SearchUniqueItem(id: "\(base)#\(occ)", value: item)
    }
}

private func isSearchCancellationError(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let urlError = error as? URLError, urlError.code == .cancelled { return true }
    return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
}

struct SearchView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var settings: AppSettings

    @State private var query = ""
    @State private var selectedPlatform: MusicPlatform = AppSettings.shared.defaultSearchPlatform
    @State private var segment: SearchSegment = .songs

    @State private var trackResults: [TrackDto] = []
    @State private var playlistResults: [CuratedPlaylistDto] = []
    @State private var artistResults: [ArtistDto] = []
    @State private var parsedTrack: ParsedTrackData?
    @State private var historyItems: [SearchHistoryItemDto] = []

    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?
    @State private var sheetTrack: TrackDto?
    @State private var searchTask: Task<Void, Never>?
    @State private var searchRequestId = 0
    @State private var historyRequestId = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker(L10n.t("搜索类型", "検索対象"), selection: $segment) {
                    ForEach(SearchSegment.allCases) { seg in
                        Text(seg.title).tag(seg)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if segment != .parse {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(MusicPlatform.allCases) { plat in
                                Button {
                                    let isSame = selectedPlatform == plat
                                    selectedPlatform = plat
                                    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !trimmed.isEmpty && (!isSame || errorMessage != nil || !hasSearched) {
                                        triggerSearch()
                                    }
                                } label: {
                                    Text(plat.displayName)
                                        .font(.caption.weight(selectedPlatform == plat ? .semibold : .regular))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(selectedPlatform == plat ? Color.accentColor : Color.secondary.opacity(0.14))
                                        .foregroundColor(selectedPlatform == plat ? .white : .primary)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                if isSearching {
                    ProgressView(L10n.t("搜索中...", "検索中..."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage = errorMessage {
                    VStack(spacing: 8) {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Button(L10n.t("重试", "再試行")) {
                            triggerSearch()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    resultsContent
                }
            }
            .navigationTitle(L10n.t("搜索", "検索"))
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: segment == .parse
                    ? L10n.t("粘贴歌曲/分享链接或口令...", "楽曲URLや共有テキストを貼り付け...")
                    : L10n.t("搜索歌曲、歌手、专辑、歌单...", "曲名、アーティスト、アルバム、プレイリストを検索...")
            )
            .onSubmit(of: .search) {
                triggerSearch()
            }
            .onChange(of: query) { newQuery in
                let trimmed = newQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    searchTask?.cancel()
                    searchTask = nil
                    searchRequestId += 1
                    isSearching = false
                    hasSearched = false
                    errorMessage = nil
                    trackResults = []
                    playlistResults = []
                    artistResults = []
                    parsedTrack = nil
                }
            }
            .onChange(of: segment) { _ in
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    triggerSearch()
                } else {
                    searchTask?.cancel()
                    searchTask = nil
                    searchRequestId += 1
                    isSearching = false
                    errorMessage = nil
                    hasSearched = false
                }
            }
            .onChange(of: settings.defaultSearchPlatform) { newPlatform in
                selectedPlatform = newPlatform
            }
            .onDisappear {
                searchTask?.cancel()
                searchTask = nil
                isSearching = false
            }
            .sheet(item: $sheetTrack) { t in
                AddToPlaylistSheet(track: t)
            }
            .task {
                if auth.isAuthenticated {
                    await loadSearchHistory()
                }
            }
        }
    }

    @ViewBuilder
    private var resultsContent: some View {
        switch segment {
        case .songs:
            if trackResults.isEmpty && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchHistoryView
            } else if trackResults.isEmpty && hasSearched {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: L10n.t("未找到相关歌曲", "該当する楽曲が見つかりません"),
                    subtitle: L10n.t("尝试更换关键词或切换全平台搜索", "別のキーワードや全プラットフォーム検索をお試しください")
                )
                .frame(maxHeight: .infinity)
            } else {
                let rows = makeSearchIndexedTracks(trackResults)
                List {
                    ForEach(rows) { item in
                        TrackRowView(
                            track: item.track,
                            index: item.index,
                            onTap: { AudioPlayerManager.shared.play(track: item.track, in: trackResults) },
                            onAddToPlaylist: { sheetTrack = $0 }
                        )
                    }
                }
                .listStyle(.plain)
                .miniPlayerBottomInset()
            }

        case .playlists:
            if playlistResults.isEmpty && hasSearched {
                EmptyStateView(
                    systemImage: "music.note.list",
                    title: L10n.t("未找到相关歌单", "該当するプレイリストが見つかりません")
                )
                .frame(maxHeight: .infinity)
            } else {
                let items = makeSearchUniqueItems(playlistResults) { $0.id }
                List {
                    ForEach(items) { entry in
                        let pl = entry.value
                        NavigationLink {
                            RemotePlaylistDetailView(
                                title: pl.title,
                                platform: pl.platform ?? "netease",
                                playlistId: pl.playlistId,
                                cover: pl.cover
                            )
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(urlString: pl.cover, size: 54, cornerRadius: 8)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(pl.title)
                                        .font(.body.weight(.medium))
                                        .lineLimit(2)
                                    HStack(spacing: 6) {
                                        PlatformBadge(platform: pl.platform)
                                        if let c = pl.trackCount {
                                            Text(L10n.t("\(c) 首", "\(c) 曲"))
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        }
                                        if let creator = pl.creator, !creator.isEmpty {
                                            Text(creator)
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .miniPlayerBottomInset()
            }

        case .artists:
            if artistResults.isEmpty && hasSearched {
                EmptyStateView(
                    systemImage: "person.wave.2",
                    title: L10n.t("未找到相关歌手", "該当するアーティストが見つかりません")
                )
                .frame(maxHeight: .infinity)
            } else {
                let items = makeSearchUniqueItems(artistResults) { $0.id }
                List {
                    ForEach(items) { entry in
                        let artist = entry.value
                        NavigationLink {
                            ArtistDetailView(artist: artist)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(urlString: artist.avatar, size: 50, cornerRadius: 25)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(artist.name)
                                        .font(.body.weight(.medium))
                                    PlatformBadge(platform: artist.platform)
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .miniPlayerBottomInset()
            }

        case .parse:
            List {
                if let parsed = parsedTrack {
                    let dto = parsed.toTrackDto()
                    Section(L10n.t("解析结果", "解析結果")) {
                        TrackRowView(
                            track: dto,
                            onTap: { AudioPlayerManager.shared.play(track: dto) },
                            onAddToPlaylist: { sheetTrack = $0 }
                        )
                        if let q = parsed.quality {
                            LabeledContent(L10n.t("音质", "音質"), value: q.uppercased())
                        }
                        if let f = parsed.format {
                            LabeledContent(L10n.t("格式", "形式"), value: f.uppercased())
                        }
                        if let ms = parsed.parseTimeMs {
                            LabeledContent(L10n.t("耗时", "所要時間"), value: "\(ms) ms")
                        }
                    }
                } else {
                    Section {
                        Text(L10n.t("在顶部搜索框粘贴网易云 / QQ音乐 / 酷狗 / 酷我 / B站链接或分享口令后按搜索即可解析。", "上部の検索欄に網易雲 / QQ音楽 / Kugou / Kuwo / Bilibili のリンクまたは共有テキストを貼り付けて検索すると解析されます。"))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .miniPlayerBottomInset()
        }
    }

    private var searchHistoryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !historyItems.isEmpty {
                    HStack {
                        Text(L10n.t("搜索历史", "検索履歴"))
                            .font(.headline)
                        Spacer()
                        Button(L10n.t("清空", "消去")) {
                            historyRequestId += 1
                            let previous = historyItems
                            historyItems = []
                            Task {
                                do {
                                    _ = try await APIClient.shared.deleteSearchHistory()
                                } catch {
                                    historyItems = previous
                                }
                            }
                        }
                        .font(.caption)
                    }
                    .padding(.horizontal)

                    let uniqueHistory = makeSearchUniqueItems(historyItems) { $0.id }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(uniqueHistory) { entry in
                            let item = entry.value
                            Button {
                                query = item.keyword
                                triggerSearch()
                            } label: {
                                Text(item.keyword)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                } else {
                    Text(L10n.t("输入关键词开始搜索多平台无损音乐", "キーワードを入力して各プラットフォームのロスレス楽曲を検索"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 60)
                }
            }
            .padding(.top, 12)
        }
        .miniPlayerBottomInset()
    }

    private func triggerSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchTask?.cancel()
        searchTask = Task {
            await performSearch()
        }
    }

    private func loadSearchHistory() async {
        historyRequestId += 1
        let reqId = historyRequestId
        if let res = try? await APIClient.shared.searchHistory(),
           !Task.isCancelled,
           reqId == historyRequestId {
            historyItems = res.items
        }
    }

    private func performSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        searchRequestId += 1
        let reqId = searchRequestId
        let targetSegment = segment
        let targetPlatform = selectedPlatform.rawValue
        let preferredQuality = settings.preferredPlayQuality
        let isAuthed = auth.isAuthenticated

        isSearching = true
        hasSearched = true
        errorMessage = nil
        defer {
            if reqId == searchRequestId {
                isSearching = false
            }
        }

        do {
            switch targetSegment {
            case .songs:
                let res = try await APIClient.shared.searchMusic(query: trimmed, platform: targetPlatform, limit: 40)
                guard !Task.isCancelled, reqId == searchRequestId else { return }
                trackResults = res.items
            case .playlists:
                let res = try await APIClient.shared.searchPlaylists(query: trimmed, platform: targetPlatform, limit: 30)
                guard !Task.isCancelled, reqId == searchRequestId else { return }
                playlistResults = res.items
            case .artists:
                let res = try await APIClient.shared.searchArtists(query: trimmed, platform: targetPlatform, limit: 30)
                guard !Task.isCancelled, reqId == searchRequestId else { return }
                artistResults = res.items
            case .parse:
                let parsed = try await APIClient.shared.parseLink(text: trimmed, preferredQuality: preferredQuality)
                guard !Task.isCancelled, reqId == searchRequestId else { return }
                parsedTrack = parsed
            }
            if reqId == searchRequestId {
                isSearching = false
            }
            if isAuthed, !Task.isCancelled, reqId == searchRequestId {
                Task { await loadSearchHistory() }
            }
        } catch {
            guard !Task.isCancelled, reqId == searchRequestId, !isSearchCancellationError(error) else { return }
            errorMessage = error.localizedDescription
        }
    }
}

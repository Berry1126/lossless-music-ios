import SwiftUI
import UIKit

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

private struct SearchTagFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let itemWidth = maxWidth.isFinite ? min(size.width, maxWidth) : size.width
            if x > 0 && maxWidth.isFinite && x + itemWidth > maxWidth {
                y += rowHeight + verticalSpacing
                x = 0
                rowHeight = 0
            }
            maxX = max(maxX, x + itemWidth)
            x += itemWidth + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let maxWidth = bounds.width
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let itemWidth = maxWidth > 0 ? min(size.width, maxWidth) : size.width
            if x > bounds.minX && x + itemWidth > bounds.maxX {
                y += rowHeight + verticalSpacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: itemWidth, height: size.height)
            )
            x += itemWidth + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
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
    @State private var parseNotice: String?
    @State private var showClearHistoryConfirm = false
    @State private var sheetTrack: TrackDto?
    @State private var searchTask: Task<Void, Never>?
    @State private var searchRequestId = 0
    @State private var historyRequestId = 0

    private let parseSupportedPlatforms: [String] = [
        "netease", "qqmusic", "kugou", "kuwo", "bilibili"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    Picker(L10n.t("搜索类型", "検索対象"), selection: $segment) {
                        ForEach(SearchSegment.allCases) { seg in
                            Text(seg.title).tag(seg)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    if segment != .parse {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(MusicPlatform.allCases) { plat in
                                    let isSelected = selectedPlatform == plat
                                    Button {
                                        let isSame = selectedPlatform == plat
                                        selectedPlatform = plat
                                        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                                        if !trimmed.isEmpty && (!isSame || errorMessage != nil || !hasSearched) {
                                            triggerSearch()
                                        }
                                    } label: {
                                        Text(plat.displayName)
                                            .font(.footnote.weight(isSelected ? .semibold : .medium))
                                            .lineLimit(1)
                                            .padding(.horizontal, 13)
                                            .frame(minHeight: 32)
                                            .background(isSelected ? Color.accentColor : Color(.secondarySystemBackground))
                                            .foregroundColor(isSelected ? .white : .primary)
                                            .overlay(
                                                Capsule()
                                                    .stroke(isSelected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 0.75)
                                            )
                                            .clipShape(Capsule())
                                            .shadow(color: isSelected ? Color.accentColor.opacity(0.24) : .clear, radius: 5, y: 2)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 1)
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 10)

                Divider()
                    .opacity(0.45)

                if isSearching {
                    ProgressView(segment == .parse ? L10n.t("解析中...", "解析中...") : L10n.t("搜索中...", "検索中..."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage = errorMessage {
                    EmptyStateView(
                        systemImage: "exclamationmark.triangle",
                        title: segment == .parse ? L10n.t("解析失败", "解析に失敗しました") : L10n.t("搜索失败", "検索に失敗しました"),
                        subtitle: errorMessage,
                        actionTitle: L10n.t("重试", "再試行"),
                        action: { triggerSearch() }
                    )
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
                if !trimmed.isEmpty {
                    parseNotice = nil
                }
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
                parseNotice = nil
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
            .confirmationDialog(
                L10n.t("确定清空全部搜索历史？", "検索履歴をすべて消去しますか？"),
                isPresented: $showClearHistoryConfirm,
                titleVisibility: .visible
            ) {
                Button(L10n.t("清空历史", "すべて消去"), role: .destructive) {
                    clearSearchHistory()
                }
                Button(L10n.t("取消", "キャンセル"), role: .cancel) {}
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
                    subtitle: L10n.t("尝试更换关键词或切换全平台搜索", "別のキーワードや全プラットフォーム検索をお試しください"),
                    actionTitle: selectedPlatform == .all ? nil : L10n.t("全平台搜索", "全プラットフォームで検索"),
                    action: selectedPlatform == .all ? nil : {
                        selectedPlatform = .all
                        triggerSearch()
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            if playlistResults.isEmpty && !hasSearched {
                EmptyStateView(
                    systemImage: "music.note.list",
                    title: L10n.t("搜索歌单", "プレイリストを検索"),
                    subtitle: L10n.t("输入歌单关键词或风格标签开始探索", "プレイリスト名やジャンルで検索できます")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if playlistResults.isEmpty && hasSearched {
                EmptyStateView(
                    systemImage: "music.note.list",
                    title: L10n.t("未找到相关歌单", "該当するプレイリストが見つかりません"),
                    subtitle: L10n.t("尝试更换关键词或切换全平台搜索", "別のキーワードや全プラットフォーム検索をお試しください"),
                    actionTitle: selectedPlatform == .all ? nil : L10n.t("全平台搜索", "全プラットフォームで検索"),
                    action: selectedPlatform == .all ? nil : {
                        selectedPlatform = .all
                        triggerSearch()
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                                ArtworkImage(urlString: pl.cover, size: 54, cornerRadius: 10)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                                    )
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
                            .padding(.vertical, 2)
                        }
                    }
                }
                .listStyle(.plain)
                .miniPlayerBottomInset()
            }

        case .artists:
            if artistResults.isEmpty && !hasSearched {
                EmptyStateView(
                    systemImage: "person.wave.2",
                    title: L10n.t("搜索歌手", "アーティストを検索"),
                    subtitle: L10n.t("输入歌手姓名查看热门歌曲与详情", "アーティスト名で人気曲や詳細を検索できます")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if artistResults.isEmpty && hasSearched {
                EmptyStateView(
                    systemImage: "person.wave.2",
                    title: L10n.t("未找到相关歌手", "該当するアーティストが見つかりません"),
                    subtitle: L10n.t("尝试更换关键词或切换全平台搜索", "別のキーワードや全プラットフォーム検索をお試しください"),
                    actionTitle: selectedPlatform == .all ? nil : L10n.t("全平台搜索", "全プラットフォームで検索"),
                    action: selectedPlatform == .all ? nil : {
                        selectedPlatform = .all
                        triggerSearch()
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                                    .overlay(
                                        Circle()
                                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                                    )
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(artist.name)
                                        .font(.body.weight(.medium))
                                    PlatformBadge(platform: artist.platform)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .listStyle(.plain)
                .miniPlayerBottomInset()
            }

        case .parse:
            linkParseView
        }
    }

    private var linkParseView: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "link")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.accentColor)
                            .frame(width: 32, height: 32)
                            .background(Color.accentColor.opacity(0.15))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.t("链接与口令解析", "リンク・共有テキスト解析"))
                                .font(.subheadline.weight(.bold))
                            Text(L10n.t("支持一键粘贴并直接播放无损音源", "ワンタップ貼り付けでロスレス音源を直接再生"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(parseSupportedPlatforms, id: \.self) { plat in
                                PlatformBadge(platform: plat)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            pasteAndParse()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.on.clipboard.fill")
                                    .font(.subheadline.weight(.semibold))
                                Text(L10n.t("粘贴并解析", "ペーストして解析"))
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Color.accentColor)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        if hasQuery {
                            Button {
                                triggerSearch()
                            } label: {
                                Image(systemName: "arrow.right.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(.accentColor)
                                    .frame(width: 44, height: 42)
                                    .background(Color.accentColor.opacity(0.14))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let parseNotice = parseNotice, !parseNotice.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.caption)
                                .foregroundColor(.orange)
                            Text(parseNotice)
                                .font(.caption)
                                .foregroundColor(.orange)
                        }
                    }
                }
                .padding(14)
                .background(Color(.secondarySystemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                if let parsed = parsedTrack {
                    parsedTrackPreviewCard(parsed)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 16)
        }
        .miniPlayerBottomInset()
    }

    private func parsedTrackPreviewCard(_ parsed: ParsedTrackData) -> some View {
        let dto = parsed.toTrackDto()
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.green)
                Text(L10n.t("解析成功", "解析完了"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.green)
                Spacer()
                if let cached = parsed.fromCache, cached {
                    Text(L10n.t("缓存", "キャッシュ"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.16))
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 12) {
                ArtworkImage(urlString: dto.cover, size: 70, cornerRadius: 10)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                    )
                VStack(alignment: .leading, spacing: 5) {
                    Text(dto.title)
                        .font(.headline)
                        .foregroundColor(.primary)
                        .lineLimit(2)
                    Text(dto.displayArtist)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        PlatformBadge(platform: dto.platform)
                        if let q = parsed.quality, !q.isEmpty {
                            QualityBadge(text: q)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if parsed.quality != nil || parsed.format != nil || parsed.parseTimeMs != nil {
                HStack(spacing: 8) {
                    parsedMetricCell(
                        label: L10n.t("音质", "音質"),
                        value: (parsed.quality ?? "-").uppercased()
                    )
                    parsedMetricCell(
                        label: L10n.t("格式", "形式"),
                        value: (parsed.format ?? "-").uppercased()
                    )
                    parsedMetricCell(
                        label: L10n.t("耗时", "所要時間"),
                        value: parsed.parseTimeMs.map { "\($0) ms" } ?? "-"
                    )
                }
            }

            HStack(spacing: 8) {
                Button {
                    AudioPlayerManager.shared.play(track: dto)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.subheadline.weight(.bold))
                        Text(L10n.t("立即播放", "今すぐ再生"))
                            .font(.subheadline.weight(.bold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Color.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    sheetTrack = dto
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.badge.plus")
                            .font(.subheadline.weight(.semibold))
                        Text(L10n.t("收藏", "追加"))
                            .font(.footnote.weight(.semibold))
                    }
                    .foregroundColor(.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 42)
                    .background(Color(.tertiarySystemBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    AudioPlayerManager.shared.enqueue(track: dto)
                } label: {
                    Image(systemName: "text.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                        .frame(width: 42, height: 42)
                        .background(Color(.tertiarySystemBackground))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.accentColor.opacity(0.28), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func parsedMetricCell(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.secondary)
            Text(value)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundColor(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemBackground).opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var searchHistoryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !historyItems.isEmpty {
                    HStack {
                        Text(L10n.t("搜索历史", "検索履歴"))
                            .font(.headline)
                        Spacer()
                        Button {
                            showClearHistoryConfirm = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "trash")
                                    .font(.caption2.weight(.semibold))
                                Text(L10n.t("清空", "消去"))
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)

                    let uniqueHistory = makeSearchUniqueItems(historyItems) { $0.id }
                    SearchTagFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(uniqueHistory) { entry in
                            let item = entry.value
                            Button {
                                query = item.keyword
                                triggerSearch()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "clock.arrow.circlepath")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                    Text(item.keyword)
                                        .font(.subheadline)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(.secondarySystemBackground))
                                .overlay(
                                    Capsule()
                                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                                )
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    EmptyStateView(
                        systemImage: "magnifyingglass",
                        title: L10n.t("搜索无损音乐", "ロスレス楽曲を検索"),
                        subtitle: L10n.t("输入关键词开始搜索多平台无损音乐", "キーワードを入力して各プラットフォームのロスレス楽曲を検索")
                    )
                    .padding(.top, 24)
                }
            }
            .padding(.top, 14)
        }
        .miniPlayerBottomInset()
    }

    private func pasteAndParse() {
        let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else {
            parseNotice = L10n.t("剪贴板中没有文本", "クリップボードにテキストがありません")
            return
        }
        parseNotice = nil
        query = raw
        triggerSearch()
    }

    private func clearSearchHistory() {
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

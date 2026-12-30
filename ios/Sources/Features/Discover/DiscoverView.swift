import SwiftUI

private struct DiscoverIndexedTrack: Identifiable {
    let id: String
    let index: Int
    let track: TrackDto
}

private func makeDiscoverIndexedTracks(_ tracks: [TrackDto]) -> [DiscoverIndexedTrack] {
    var counts: [String: Int] = [:]
    counts.reserveCapacity(tracks.count)
    return tracks.enumerated().map { idx, track in
        let base = track.id
        let occ = counts[base, default: 0]
        counts[base] = occ + 1
        return DiscoverIndexedTrack(id: "\(base)#\(occ)", index: idx, track: track)
    }
}

private struct DiscoverUniqueItem<Value>: Identifiable {
    let id: String
    let value: Value
}

private func makeDiscoverUniqueItems<Value>(_ items: [Value], key: (Value) -> String) -> [DiscoverUniqueItem<Value>] {
    var counts: [String: Int] = [:]
    counts.reserveCapacity(items.count)
    return items.map { item in
        let base = key(item)
        let occ = counts[base, default: 0]
        counts[base] = occ + 1
        return DiscoverUniqueItem(id: "\(base)#\(occ)", value: item)
    }
}

private struct AnnouncementSheetItem: Identifiable {
    let id: String
    let announcement: AnnouncementDto

    init(_ announcement: AnnouncementDto) {
        self.announcement = announcement
        let ver = announcement.version ?? ""
        let upd = announcement.updatedAt ?? ""
        let ttl = announcement.title ?? ""
        self.id = "\(ver)|\(upd)|\(ttl)|\(UUID().uuidString)"
    }
}

private func isDiscoverCancellationError(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let urlError = error as? URLError, urlError.code == .cancelled { return true }
    return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
}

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
    @State private var selectedAnnouncementItem: AnnouncementSheetItem?
    @State private var showUpdatesSheet = false
    @State private var dismissedUpdateTag: String?
    @State private var homeLoadTask: Task<Void, Never>?
    @State private var homeRequestId = 0
    @State private var artistsRequestId = 0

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

    private var activeAnnouncements: [AnnouncementDto] {
        var result: [AnnouncementDto] = []
        if let iosAnn = activeIosAnnouncement {
            result.append(iosAnn)
        }
        if shouldShowGlobalAnnouncement, let ann = auth.announcement {
            result.append(ann)
        }
        return result
    }

    private var hasAnyTopBanner: Bool {
        let showUpdate = updateService.hasUpdate
            && updateService.latestRelease != nil
            && dismissedUpdateTag != updateService.latestRelease?.tagName
        return updateService.maintenanceEnabled || showUpdate || !activeAnnouncements.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if hasAnyTopBanner {
                        unifiedTopBanners
                    }

                    if let categories = homeData?.categories, !categories.isEmpty {
                        let categoryItems = makeDiscoverUniqueItems(categories) { $0 }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                categoryChip(title: L10n.t("全部", "すべて"), isSelected: selectedCategory == nil) {
                                    guard selectedCategory != nil else { return }
                                    selectedCategory = nil
                                    discoverSeed = 1
                                    startHomeLoad(refresh: false)
                                }
                                ForEach(categoryItems) { item in
                                    let cat = item.value
                                    categoryChip(title: cat, isSelected: selectedCategory == cat) {
                                        guard selectedCategory != cat else { return }
                                        selectedCategory = cat
                                        discoverSeed = 1
                                        startHomeLoad(refresh: false)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 2)
                        }
                    }

                    if let charts = homeData?.charts, !charts.isEmpty {
                        let chartItems = makeDiscoverUniqueItems(charts) { $0.id }
                        VStack(alignment: .leading, spacing: 10) {
                            sectionHeader(title: L10n.t("热门榜单", "人気チャート"))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(chartItems) { item in
                                        let chart = item.value
                                        NavigationLink {
                                            ChartDetailView(chart: chart)
                                        } label: {
                                            chartCard(chart)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 2)
                            }
                        }
                    }

                    if let playlists = homeData?.playlists, !playlists.isEmpty {
                        let playlistItems = makeDiscoverUniqueItems(playlists) { $0.id }
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .center) {
                                Text(L10n.t("精选歌单", "おすすめプレイリスト"))
                                    .font(.title3.bold())
                                Spacer()
                                Button {
                                    startShuffleDiscoverBatch()
                                } label: {
                                    HStack(spacing: 5) {
                                        if isRefreshingBatch {
                                            ProgressView()
                                                .scaleEffect(0.72)
                                                .frame(width: 12, height: 12)
                                        } else {
                                            Image(systemName: "arrow.triangle.2.circlepath")
                                                .font(.caption.weight(.semibold))
                                        }
                                        Text(L10n.t("换一批", "入れ替え"))
                                            .font(.footnote.weight(.semibold))
                                    }
                                    .foregroundColor(.accentColor)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: 30)
                                    .background(Color.accentColor.opacity(0.14))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(isRefreshingBatch)
                            }
                            .padding(.horizontal, 16)

                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: 12, alignment: .top),
                                    GridItem(.flexible(), spacing: 12, alignment: .top)
                                ],
                                spacing: 16
                            ) {
                                ForEach(playlistItems) { item in
                                    let pl = item.value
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
                            .padding(.horizontal, 16)
                        }
                    }

                    if !hotArtists.isEmpty {
                        let artistItems = makeDiscoverUniqueItems(Array(hotArtists.prefix(12))) { $0.id }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .center) {
                                Text(L10n.t("热门歌手", "人気アーティスト"))
                                    .font(.title3.bold())
                                Spacer()
                                NavigationLink {
                                    HotArtistsView()
                                } label: {
                                    HStack(spacing: 3) {
                                        Text(L10n.t("全部", "すべて"))
                                            .font(.footnote.weight(.semibold))
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundColor(.accentColor)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.accentColor.opacity(0.12))
                                    .clipShape(Capsule())
                                }
                            }
                            .padding(.horizontal, 16)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(artistItems) { item in
                                        let artist = item.value
                                        NavigationLink {
                                            ArtistDetailView(artist: artist)
                                        } label: {
                                            VStack(spacing: 6) {
                                                ArtworkImage(urlString: artist.avatar, size: 72, cornerRadius: 36)
                                                    .overlay(
                                                        Circle()
                                                            .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
                                                    )
                                                Text(artist.name)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundColor(.primary)
                                                    .lineLimit(1)
                                                    .frame(width: 78)
                                                Text(MusicPlatform.label(for: artist.platform))
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundColor(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }

                    if isLoading && homeData == nil {
                        ProgressView(L10n.t("正在加载发现页...", "読み込み中..."))
                            .frame(maxWidth: .infinity, minHeight: 220)
                    } else if let errorMessage = errorMessage, homeData == nil {
                        EmptyStateView(
                            systemImage: "exclamationmark.triangle",
                            title: L10n.t("加载失败", "読み込みに失敗しました"),
                            subtitle: errorMessage,
                            actionTitle: L10n.t("重试", "再試行"),
                            action: { Task { await loadAll() } }
                        )
                        .frame(maxWidth: .infinity, minHeight: 220)
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 12)
            }
            .miniPlayerBottomInset()
            .navigationTitle(L10n.t("发现音乐", "音楽を発見"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        discoverSeed += 1
                        startHomeLoad(refresh: true, seed: "\(discoverSeed)")
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.body.weight(.medium))
                    }
                }
            }
            .refreshable {
                await loadAll()
            }
            .onDisappear {
                homeLoadTask?.cancel()
                homeLoadTask = nil
                isLoading = false
                isRefreshingBatch = false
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
            .sheet(item: $selectedAnnouncementItem) { item in
                AnnouncementDetailSheet(announcement: item.announcement)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showUpdatesSheet) {
                NavigationStack {
                    AppUpdatesView(isSheet: true)
                }
            }
        }
    }

    private func loadAll() async {
        homeLoadTask?.cancel()
        homeLoadTask = nil
        isRefreshingBatch = false
        async let h: Void = loadHome(refresh: false)
        async let a: Void = loadHotArtists()
        _ = await (h, a)
    }

    private func startHomeLoad(refresh: Bool, seed: String? = nil) {
        homeLoadTask?.cancel()
        isRefreshingBatch = false
        homeLoadTask = Task {
            await loadHome(refresh: refresh, seed: seed)
        }
    }

    private func startShuffleDiscoverBatch() {
        guard !isRefreshingBatch else { return }
        homeLoadTask?.cancel()
        homeLoadTask = Task {
            await shuffleDiscoverBatch()
        }
    }

    private func loadHome(refresh: Bool, seed: String? = nil) async {
        homeRequestId += 1
        let reqId = homeRequestId
        let category = selectedCategory ?? "全部"
        isLoading = true
        errorMessage = nil
        defer {
            if reqId == homeRequestId {
                isLoading = false
            }
        }
        do {
            let next = try await APIClient.shared.discoverHome(
                source: "all",
                category: category,
                limit: 20,
                refresh: refresh,
                seed: seed
            )
            guard !Task.isCancelled, reqId == homeRequestId else { return }
            homeData = next
        } catch {
            guard !Task.isCancelled, reqId == homeRequestId, !isDiscoverCancellationError(error) else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func shuffleDiscoverBatch() async {
        guard !isRefreshingBatch else { return }
        homeRequestId += 1
        let reqId = homeRequestId
        discoverSeed += 1
        let seed = "\(discoverSeed)"
        let category = selectedCategory ?? "全部"
        isRefreshingBatch = true
        defer {
            if reqId == homeRequestId {
                isRefreshingBatch = false
            }
        }
        do {
            let next = try await APIClient.shared.discoverHome(
                source: "all",
                category: category,
                limit: 20,
                refresh: true,
                seed: seed
            )
            guard !Task.isCancelled, reqId == homeRequestId else { return }
            homeData = next
            errorMessage = nil
        } catch {
            guard !Task.isCancelled, reqId == homeRequestId, !isDiscoverCancellationError(error) else { return }
            if homeData == nil {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadHotArtists() async {
        artistsRequestId += 1
        let reqId = artistsRequestId
        do {
            let res = try await APIClient.shared.hotArtists(limit: 16, offset: 0)
            guard !Task.isCancelled, reqId == artistsRequestId else { return }
            hotArtists = res.items
        } catch {
            // Keep existing or snapshot artists on transient/cancelled error
        }
    }

    private func sectionHeader(title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .padding(.horizontal, 16)
    }

    private var unifiedTopBanners: some View {
        VStack(spacing: 0) {
            if updateService.maintenanceEnabled {
                compactMaintenanceRow(
                    message: updateService.maintenanceMessage
                        ?? L10n.t("服务端正在维护中，部分功能可能暂时不可用。", "現在サーバーメンテナンス中のため、一部機能が利用できない場合があります。")
                )
            }

            if updateService.hasUpdate,
               let latest = updateService.latestRelease,
               dismissedUpdateTag != latest.tagName {
                if updateService.maintenanceEnabled {
                    Divider().opacity(0.45).padding(.leading, 40)
                }
                compactUpdateRow(release: latest)
            }

            if let primaryAnnouncement = activeAnnouncements.first {
                let showDivider = updateService.maintenanceEnabled
                    || (updateService.hasUpdate
                        && updateService.latestRelease != nil
                        && dismissedUpdateTag != updateService.latestRelease?.tagName)
                if showDivider {
                    Divider().opacity(0.45).padding(.leading, 40)
                }
                compactAnnouncementRow(
                    announcement: primaryAnnouncement,
                    extraCount: max(0, activeAnnouncements.count - 1)
                )
            }
        }
        .background(Color(.secondarySystemBackground))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    updateService.maintenanceEnabled
                        ? Color.orange.opacity(0.32)
                        : Color.primary.opacity(0.08),
                    lineWidth: 0.75
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
    }

    private func compactMaintenanceRow(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.caption.weight(.semibold))
                .foregroundColor(.orange)
                .frame(width: 24, height: 24)
                .background(Color.orange.opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundColor(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(L10n.t("维护中", "メンテ"))
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.orange)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.orange.opacity(0.15))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.07))
    }

    private func compactUpdateRow(release: GitHubReleaseDto) -> some View {
        HStack(spacing: 8) {
            Button {
                selectedAnnouncementItem = nil
                showUpdatesSheet = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.app.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.green)
                        .frame(width: 24, height: 24)
                        .background(Color.green.opacity(0.16))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text(L10n.t("发现新版本 \(release.tagName)", "新バージョン \(release.tagName)"))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(L10n.t("查看", "詳細"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.14))
                        .clipShape(Capsule())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                dismissedUpdateTag = release.tagName
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .background(Color.green.opacity(0.05))
    }

    private func compactAnnouncementRow(announcement: AnnouncementDto, extraCount: Int) -> some View {
        let title = announcement.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = announcement.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let headline = (title?.isEmpty == false ? title! : content)
        return Button {
            showUpdatesSheet = false
            selectedAnnouncementItem = AnnouncementSheetItem(announcement)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "megaphone.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.accentColor)
                    .frame(width: 24, height: 24)
                    .background(Color.accentColor.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(headline)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    if title?.isEmpty == false && !content.isEmpty {
                        Text(content)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if extraCount > 0 {
                    Text("+\(extraCount)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14))
                        .clipShape(Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func categoryChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                .lineLimit(1)
                .padding(.horizontal, 15)
                .frame(minHeight: 34)
                .background(isSelected ? Color.accentColor : Color(.secondarySystemBackground))
                .foregroundColor(isSelected ? .white : .primary)
                .overlay(
                    Capsule()
                        .stroke(isSelected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 0.75)
                )
                .clipShape(Capsule())
                .shadow(color: isSelected ? Color.accentColor.opacity(0.26) : .clear, radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func chartCard(_ chart: ChartMetaDto) -> some View {
        let hexColors = (chart.accentGradient ?? chart.gradient ?? []).compactMap { Color(hex: $0) }
        let borderColor = hexColors.first?.opacity(0.28) ?? Color.primary.opacity(0.09)
        let previews = Array((chart.previewTracks ?? []).prefix(3))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ArtworkImage(urlString: chart.cover, size: 54, cornerRadius: 10)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(chart.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    if let sub = chart.subtitle ?? chart.platformLabel, !sub.isEmpty {
                        Text(sub)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 5) {
                        if let badge = chart.badge, !badge.isEmpty {
                            QualityBadge(text: badge)
                        } else if let plat = chart.platform, !plat.isEmpty {
                            PlatformBadge(platform: plat)
                        }
                    }
                }
                Spacer(minLength: 2)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary.opacity(0.7))
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<3, id: \.self) { idx in
                    if idx < previews.count {
                        let item = previews[idx]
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
                    } else {
                        Text(" ")
                            .font(.caption2)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 248, alignment: .topLeading)
        .frame(minHeight: 142, alignment: .topLeading)
        .background {
            ZStack {
                Color(.secondarySystemBackground)
                if hexColors.count >= 2 {
                    LinearGradient(
                        colors: hexColors.map { $0.opacity(0.18) },
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(borderColor, lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
    }

    private func playlistGridCard(_ pl: CuratedPlaylistDto) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottom) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        FlexibleArtworkImage(urlString: pl.cover, targetSize: 180, cornerRadius: 12)
                    }

                LinearGradient(
                    colors: [Color.clear, Color.clear, Color.black.opacity(0.68)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .allowsHitTesting(false)

                HStack(spacing: 4) {
                    Text(MusicPlatform.label(for: pl.platform))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white.opacity(0.95))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.42))
                        .clipShape(Capsule())
                        .lineLimit(1)

                    Spacer(minLength: 4)

                if let playCount = pl.playCount, !playCount.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "headphones")
                            .font(.system(size: 9, weight: .semibold))
                        Text(playCount)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.48))
                    .clipShape(Capsule())
                    .fixedSize()
                }
                }
                .padding(7)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )

            Text(pl.title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)

            HStack(spacing: 5) {
                if let count = pl.trackCount {
                    Text(L10n.t("\(count)首", "\(count)曲"))
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.secondary)
                }
                if let creator = pl.creator, !creator.isEmpty {
                    Text("· \(creator)")
                        .font(.caption2)
                        .foregroundColor(.secondary.opacity(0.85))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct DiscoverDetailHeroHeader: View {
    let coverURL: String?
    var isCircular: Bool = false
    let title: String
    var subtitle: String? = nil
    var platform: String? = nil
    var badge: String? = nil
    var metaText: String? = nil
    var gradientColors: [Color] = []
    let trackCount: Int
    let onPlayAll: () -> Void
    var onShuffle: (() -> Void)? = nil
    var secondaryButtonTitle: String? = nil
    var secondaryButtonIcon: String? = nil
    var secondaryButtonActive: Bool = false
    var secondaryButtonBusy: Bool = false
    var onSecondaryAction: (() -> Void)? = nil

    private var backdropColors: [Color] {
        if gradientColors.count >= 2 {
            return gradientColors.map { $0.opacity(0.28) } + [Color(.systemBackground)]
        }
        return [Color.accentColor.opacity(0.24), Color.purple.opacity(0.10), Color(.systemBackground)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                ArtworkImage(
                    urlString: coverURL,
                    size: isCircular ? 84 : 96,
                    cornerRadius: isCircular ? 42 : 14
                )
                .overlay(
                    Group {
                        if isCircular {
                            Circle().stroke(Color.white.opacity(0.16), lineWidth: 0.75)
                        } else {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
                        }
                    }
                )
                .shadow(color: .black.opacity(0.28), radius: 10, y: 4)

                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.title3.bold())
                        .foregroundColor(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    if let subtitle = subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }

                    HStack(spacing: 6) {
                        if let platform = platform, !platform.isEmpty {
                            PlatformBadge(platform: platform)
                        }
                        if let badge = badge, !badge.isEmpty {
                            QualityBadge(text: badge)
                        }
                        if let metaText = metaText, !metaText.isEmpty {
                            Text(metaText)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if trackCount > 0 {
                HStack(spacing: 10) {
                    Button(action: onPlayAll) {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill")
                                .font(.subheadline.weight(.bold))
                            Text(L10n.t("播放全部 (\(trackCount) 首)", "すべて再生 (\(trackCount) 曲)"))
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: Color.accentColor.opacity(0.32), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)

                    if let onSecondaryAction = onSecondaryAction,
                       let icon = secondaryButtonIcon {
                        Button(action: onSecondaryAction) {
                            HStack(spacing: 5) {
                                if secondaryButtonBusy {
                                    ProgressView()
                                        .scaleEffect(0.8)
                                } else {
                                    Image(systemName: icon)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(secondaryButtonActive ? .red : .primary)
                                }
                                if let secTitle = secondaryButtonTitle, !secTitle.isEmpty {
                                    Text(secTitle)
                                        .font(.footnote.weight(.semibold))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, secondaryButtonTitle == nil ? 0 : 14)
                            .frame(minWidth: 46, minHeight: 44)
                            .background(Color(.secondarySystemBackground))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(secondaryButtonBusy)
                    } else if let onShuffle = onShuffle {
                        Button(action: onShuffle) {
                            Image(systemName: "shuffle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.primary)
                                .frame(width: 46, height: 44)
                                .background(Color(.secondarySystemBackground))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: backdropColors,
                startPoint: .topLeading,
                endPoint: .bottom
            )
        )
    }
}

struct ChartDetailView: View {
    let chart: ChartMetaDto
    @State private var tracks: [TrackDto] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var sheetTrack: TrackDto?

    var body: some View {
        let rows = makeDiscoverIndexedTracks(tracks)
        let hexColors = (chart.accentGradient ?? chart.gradient ?? []).compactMap { Color(hex: $0) }
        List {
            DiscoverDetailHeroHeader(
                coverURL: chart.cover,
                title: chart.title,
                subtitle: chart.subtitle ?? chart.platformLabel,
                platform: chart.platform,
                badge: chart.badge,
                metaText: tracks.isEmpty ? nil : L10n.t("\(tracks.count) 首歌曲", "\(tracks.count) 曲"),
                gradientColors: hexColors,
                trackCount: tracks.count,
                onPlayAll: {
                    if let first = tracks.first {
                        AudioPlayerManager.shared.play(track: first, in: tracks)
                    }
                },
                onShuffle: {
                    let shuffled = tracks.shuffled()
                    if let first = shuffled.first {
                        AudioPlayerManager.shared.play(track: first, in: shuffled)
                    }
                }
            )
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            ForEach(rows) { item in
                TrackRowView(
                    track: item.track,
                    index: item.index,
                    onTap: { AudioPlayerManager.shared.play(track: item.track, in: tracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(chart.title)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isLoading && tracks.isEmpty {
                ProgressView(L10n.t("加载榜单...", "チャートを読み込み中..."))
            } else if let errorMessage = errorMessage, tracks.isEmpty {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: L10n.t("榜单加载失败", "チャートを読み込めません"),
                    subtitle: errorMessage,
                    actionTitle: L10n.t("重试", "再試行"),
                    action: { Task { await load() } }
                )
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
        errorMessage = nil
        defer { isLoading = false }
        do {
            let res = try await APIClient.shared.chartDetail(chartKey: chart.key, limit: 100, offset: 0)
            guard !Task.isCancelled else { return }
            tracks = res.items
        } catch {
            guard !Task.isCancelled, !isDiscoverCancellationError(error) else { return }
            errorMessage = error.localizedDescription
        }
    }
}

struct RemotePlaylistDetailView: View {
    private static let trackLimit = 200

    let title: String
    let platform: String
    let playlistId: String
    let cover: String?

    @EnvironmentObject private var auth: AuthStore
    @State private var tracks: [TrackDto] = []
    @State private var totalTrackCount: Int?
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
        let rows = makeDiscoverIndexedTracks(tracks)
        let resolvedTitle = displayTitle.isEmpty ? title : displayTitle
        List {
            DiscoverDetailHeroHeader(
                coverURL: cover,
                title: resolvedTitle,
                platform: platform,
                metaText: tracks.isEmpty ? nil : L10n.t("共 \(tracks.count) 首无损曲目", "全 \(tracks.count) 曲"),
                trackCount: tracks.count,
                onPlayAll: {
                    if let first = tracks.first {
                        AudioPlayerManager.shared.play(track: first, in: tracks)
                    }
                },
                secondaryButtonIcon: isCollected ? "heart.fill" : "heart",
                secondaryButtonActive: isCollected,
                secondaryButtonBusy: isTogglingCollect,
                onSecondaryAction: { toggleCollect() }
            )
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if !tracks.isEmpty {
                PlaylistDownloadButton(
                    tracks: tracks,
                    hasMoreTracks: totalTrackCount.map { $0 > tracks.count } ?? (tracks.count >= Self.trackLimit)
                )
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 6, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            if let collectMessage = collectMessage, !collectMessage.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: isCollected ? "checkmark.circle.fill" : "info.circle.fill")
                        .font(.caption)
                        .foregroundColor(.accentColor)
                    Text(collectMessage)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.accentColor)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 6, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            ForEach(rows) { item in
                TrackRowView(
                    track: item.track,
                    index: item.index,
                    onTap: { AudioPlayerManager.shared.play(track: item.track, in: tracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(resolvedTitle)
        .navigationBarTitleDisplayMode(.inline)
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
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: L10n.t("歌单加载失败", "プレイリストを読み込めません"),
                    subtitle: errorMessage,
                    actionTitle: L10n.t("重试", "再試行"),
                    action: { Task { await loadPlaylist() } }
                )
            }
        }
        .sheet(item: $sheetTrack) { t in
            AddToPlaylistSheet(track: t)
        }
        .task {
            await loadPlaylist()
        }
    }

    private func loadPlaylist() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let res = try await APIClient.shared.discoverPlaylist(platform: platform, playlistId: playlistId, limit: Self.trackLimit)
            guard !Task.isCancelled else { return }
            tracks = res.items
            totalTrackCount = res.total
            if let t = res.title, !t.isEmpty {
                displayTitle = t
            }
        } catch {
            guard !Task.isCancelled, !isDiscoverCancellationError(error) else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func toggleCollect() {
        guard !isTogglingCollect else { return }
        guard auth.isAuthenticated else {
            collectMessage = L10n.t("请先在「我的」页面登录后再收藏歌单", "「マイページ」でログインしてからプレイリストをお気に入り登録してください")
            return
        }
        isTogglingCollect = true
        collectMessage = nil
        let targetTitle = displayTitle.isEmpty ? title : displayTitle
        let snapshotTracks = tracks
        Task {
            defer { isTogglingCollect = false }
            do {
                let collected = try await auth.toggleCollectPlaylist(
                    title: targetTitle,
                    platform: platform,
                    playlistId: playlistId,
                    cover: cover,
                    tracks: snapshotTracks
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
    @State private var loadTask: Task<Void, Never>?
    @State private var loadRequestId = 0

    var body: some View {
        let artistItems = makeDiscoverUniqueItems(artists) { $0.id }
        List {
            if !areas.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(areas) { area in
                            let isSelected = selectedArea == area.key
                            Button {
                                guard selectedArea != area.key else { return }
                                selectedArea = area.key
                                startLoad()
                            } label: {
                                Text(area.label)
                                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 32)
                                    .background(isSelected ? Color.accentColor : Color(.secondarySystemBackground))
                                    .foregroundColor(isSelected ? .white : .primary)
                                    .overlay(
                                        Capsule()
                                            .stroke(isSelected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 0.75)
                                    )
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 16)
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            }

            ForEach(artistItems) { item in
                let artist = item.value
                NavigationLink {
                    ArtistDetailView(artist: artist)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkImage(urlString: artist.avatar, size: 48, cornerRadius: 24)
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
        .navigationTitle(L10n.t("热门歌手", "人気アーティスト"))
        .overlay {
            if isLoading && artists.isEmpty {
                ProgressView()
            }
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
        }
        .task {
            await load()
        }
    }

    private func startLoad() {
        loadTask?.cancel()
        loadTask = Task {
            await load()
        }
    }

    private func load() async {
        loadRequestId += 1
        let reqId = loadRequestId
        let area = selectedArea
        isLoading = true
        defer {
            if reqId == loadRequestId {
                isLoading = false
            }
        }
        do {
            let res = try await APIClient.shared.hotArtists(area: area, limit: 50, offset: 0)
            guard !Task.isCancelled, reqId == loadRequestId else { return }
            artists = res.items
            if let a = res.areas, !a.isEmpty { areas = a }
        } catch {
            // Keep existing items on cancellation or transient error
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
        let rows = makeDiscoverIndexedTracks(tracks)
        let info = detailArtist ?? artist
        List {
            DiscoverDetailHeroHeader(
                coverURL: info.avatar,
                isCircular: true,
                title: info.name,
                subtitle: info.description,
                platform: info.platform,
                metaText: tracks.isEmpty ? nil : L10n.t("\(tracks.count) 首热门", "人気 \(tracks.count) 曲"),
                trackCount: tracks.count,
                onPlayAll: {
                    if let first = tracks.first {
                        AudioPlayerManager.shared.play(track: first, in: tracks)
                    }
                },
                onShuffle: {
                    let shuffled = tracks.shuffled()
                    if let first = shuffled.first {
                        AudioPlayerManager.shared.play(track: first, in: shuffled)
                    }
                }
            )
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            ForEach(rows) { item in
                TrackRowView(
                    track: item.track,
                    index: item.index,
                    onTap: { AudioPlayerManager.shared.play(track: item.track, in: tracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(artist.name)
        .navigationBarTitleDisplayMode(.inline)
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
            ), !Task.isCancelled {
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
                let rows = makeDiscoverIndexedTracks(detail.tracks)
                DiscoverDetailHeroHeader(
                    coverURL: detail.cover,
                    title: detail.title ?? fallbackTitle,
                    subtitle: detail.artist,
                    platform: detail.platform ?? platform,
                    metaText: detail.publishTime,
                    trackCount: detail.tracks.count,
                    onPlayAll: {
                        if let first = detail.tracks.first {
                            AudioPlayerManager.shared.play(track: first, in: detail.tracks)
                        }
                    },
                    onShuffle: {
                        let shuffled = detail.tracks.shuffled()
                        if let first = shuffled.first {
                            AudioPlayerManager.shared.play(track: first, in: shuffled)
                        }
                    }
                )
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

                ForEach(rows) { item in
                    TrackRowView(
                        track: item.track,
                        index: item.index,
                        onTap: { AudioPlayerManager.shared.play(track: item.track, in: detail.tracks) },
                        onAddToPlaylist: { sheetTrack = $0 }
                    )
                }
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(detail?.title ?? fallbackTitle)
        .navigationBarTitleDisplayMode(.inline)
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
            let loaded = try? await APIClient.shared.albumDetail(platform: platform, albumId: albumId)
            if !Task.isCancelled, let loaded = loaded {
                detail = loaded
            }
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

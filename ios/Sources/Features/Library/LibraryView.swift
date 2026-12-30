import SwiftUI

private struct LibraryIndexedTrack: Identifiable {
    let id: String
    let index: Int
    let track: TrackDto
}

private func makeLibraryIndexedTracks(_ tracks: [TrackDto]) -> [LibraryIndexedTrack] {
    var counts: [String: Int] = [:]
    counts.reserveCapacity(tracks.count)
    return tracks.enumerated().map { idx, track in
        let base = track.id
        let occ = counts[base, default: 0]
        counts[base] = occ + 1
        return LibraryIndexedTrack(id: "\(base)#\(occ)", index: idx, track: track)
    }
}

private struct LibraryDownloadCountLabel: View {
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        Text(L10n.t("\(downloads.downloadedFiles.count) 首", "\(downloads.downloadedFiles.count) 曲"))
            .font(.subheadline)
            .foregroundColor(.secondary)
            .monospacedDigit()
    }
}

private struct LibraryRoomStatusLabel: View {
    @ObservedObject private var roomClient = ListenRoomClient.shared

    var body: some View {
        if roomClient.isConnected {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
                Text(L10n.t("在线 \(roomClient.members.count)", "参加中 \(roomClient.members.count)"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.green)
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.green.opacity(0.14))
            .clipShape(Capsule())
        } else {
            Text(L10n.t("同步听歌", "同時再生"))
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
    }
}

private struct LibraryIconBadge: View {
    let systemImage: String
    let color: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 28, height: 28)
            .background(color)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

private func isCollectedPlaylist(_ playlist: UserPlaylistDto) -> Bool {
    let platform = playlist.sourcePlatform?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let url = playlist.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return !platform.isEmpty || !url.isEmpty
}

private func isLibraryCancellationError(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let urlError = error as? URLError, urlError.code == .cancelled { return true }
    return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
}

struct LibraryView: View {
    @EnvironmentObject private var auth: AuthStore

    @State private var showAuthSheet = false
    @State private var showCreateSheet = false
    @State private var showImportSheet = false
    @State private var newPlaylistName = ""
    @State private var newPlaylistDesc = ""
    @State private var importURL = ""
    @State private var importName = ""
    @State private var isCreatingPlaylist = false
    @State private var isImportingPlaylist = false
    @State private var statusMessage: String?

    private var ownPlaylists: [UserPlaylistDto] {
        auth.playlists.filter { !isCollectedPlaylist($0) }
    }

    private var collectedPlaylists: [UserPlaylistDto] {
        auth.playlists.filter { isCollectedPlaylist($0) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section(L10n.t("本地与快捷入口", "ローカルとクイックアクセス")) {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        HStack(spacing: 12) {
                            LibraryIconBadge(systemImage: "arrow.down.circle.fill", color: .green)
                            Text(L10n.t("本地下载", "ダウンロード済み"))
                                .font(.body)
                            Spacer()
                            LibraryDownloadCountLabel()
                        }
                        .padding(.vertical, 2)
                    }

                    NavigationLink {
                        FavoritesListView()
                    } label: {
                        HStack(spacing: 12) {
                            LibraryIconBadge(systemImage: "heart.fill", color: .pink)
                            Text(L10n.t("我喜欢的音乐", "お気に入り"))
                                .font(.body)
                            Spacer()
                            Text(L10n.t("\(auth.favoriteTracks.count) 首", "\(auth.favoriteTracks.count) 曲"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        .padding(.vertical, 2)
                    }

                    NavigationLink {
                        PlayHistoryView()
                    } label: {
                        HStack(spacing: 12) {
                            LibraryIconBadge(systemImage: "clock.arrow.circlepath", color: .orange)
                            Text(L10n.t("最近播放", "再生履歴"))
                                .font(.body)
                            Spacer()
                            Text(L10n.t("查看", "履歴"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 2)
                    }

                    NavigationLink {
                        ListenRoomView()
                    } label: {
                        HStack(spacing: 12) {
                            LibraryIconBadge(systemImage: "person.2.wave.2.fill", color: .accentColor)
                            Text(L10n.t("一起听歌房", "一緒に聴くルーム"))
                                .font(.body)
                            Spacer()
                            LibraryRoomStatusLabel()
                        }
                        .padding(.vertical, 2)
                    }
                }

                if !auth.isAuthenticated {
                    Section(L10n.t("云端歌单", "クラウドプレイリスト")) {
                        EmptyStateView(
                            systemImage: "music.note.list",
                            title: L10n.t("登录同步你的音乐库", "ログインしてライブラリを同期"),
                            subtitle: L10n.t("登录后可同步云端歌单、我喜欢的音乐与播放历史", "ログインするとクラウドのプレイリスト・お気に入り・再生履歴を同期できます"),
                            actionTitle: L10n.t("立即登录", "ログイン"),
                            action: { showAuthSheet = true }
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        if ownPlaylists.isEmpty {
                            VStack(spacing: 12) {
                                Text(L10n.t("还没有自建歌单，创建一个来整理你的收藏吧", "作成したプレイリストがまだありません"))
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                    .multilineTextAlignment(.center)
                                HStack(spacing: 10) {
                                    Button {
                                        showCreateSheet = true
                                    } label: {
                                        Label(L10n.t("新建歌单", "新規作成"), systemImage: "plus")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)

                                    Button {
                                        showImportSheet = true
                                    } label: {
                                        Label(L10n.t("导入歌单", "取り込み"), systemImage: "link.badge.plus")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        } else {
                            let myList = ownPlaylists
                            ForEach(myList) { playlist in
                                playlistRow(playlist)
                            }
                            .onDelete { offsets in
                                deletePlaylists(from: myList, at: offsets)
                            }
                        }
                    } header: {
                        HStack {
                            Text(L10n.t("我的歌单", "マイプレイリスト"))
                            if !ownPlaylists.isEmpty {
                                Text("\(ownPlaylists.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button {
                                Task { await auth.refreshPlaylists() }
                            } label: {
                                Label(L10n.t("刷新", "更新"), systemImage: "arrow.clockwise")
                                    .font(.caption)
                            }
                        }
                    }

                    if !collectedPlaylists.isEmpty {
                        Section {
                            let importedList = collectedPlaylists
                            ForEach(importedList) { playlist in
                                playlistRow(playlist)
                            }
                            .onDelete { offsets in
                                deletePlaylists(from: importedList, at: offsets)
                            }
                        } header: {
                            HStack {
                                Text(L10n.t("收藏与导入歌单", "コレクション / 取り込み済み"))
                                Text("\(collectedPlaylists.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                if let statusMessage = statusMessage {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .foregroundColor(.accentColor)
                            Text(statusMessage)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .miniPlayerBottomInset()
            .navigationTitle(L10n.t("音乐库", "ライブラリ"))
            .toolbar {
                if auth.isAuthenticated {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            Button {
                                showCreateSheet = true
                            } label: {
                                Label(L10n.t("新建歌单", "新規プレイリスト"), systemImage: "plus")
                            }
                            Button {
                                showImportSheet = true
                            } label: {
                                Label(L10n.t("链接导入歌单", "リンクから取り込み"), systemImage: "link.badge.plus")
                            }
                        } label: {
                            Image(systemName: "plus")
                        }
                    }
                }
            }
            .refreshable {
                if auth.isAuthenticated {
                    await auth.refreshUserLibrary()
                }
            }
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
            .sheet(isPresented: $showCreateSheet) {
                NavigationStack {
                    Form {
                        TextField(L10n.t("歌单名称", "プレイリスト名"), text: $newPlaylistName)
                        TextField(L10n.t("简介 (可选)", "説明 (任意)"), text: $newPlaylistDesc)
                    }
                    .navigationTitle(L10n.t("新建歌单", "新規プレイリスト"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L10n.t("取消", "キャンセル")) { showCreateSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L10n.t("创建", "作成")) {
                                let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                                let desc = newPlaylistDesc.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty, !isCreatingPlaylist else { return }
                                isCreatingPlaylist = true
                                newPlaylistName = ""
                                newPlaylistDesc = ""
                                showCreateSheet = false
                                Task {
                                    defer { isCreatingPlaylist = false }
                                    do {
                                        _ = try await APIClient.shared.createPlaylist(name: name, description: desc)
                                        statusMessage = L10n.t("已创建歌单「\(name)」", "プレイリスト「\(name)」を作成しました")
                                        await auth.refreshPlaylists()
                                    } catch {
                                        statusMessage = error.localizedDescription
                                    }
                                }
                            }
                            .disabled(newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreatingPlaylist)
                        }
                    }
                }
            }
            .sheet(isPresented: $showImportSheet) {
                NavigationStack {
                    Form {
                        Section(L10n.t("外部歌单链接", "外部プレイリストURL")) {
                            TextField(L10n.t("网易云 / QQ音乐 / 酷狗 / Apple Music / Spotify 歌单链接", "網易雲 / QQ音楽 / Kugou / Apple Music / Spotify のURL"), text: $importURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            TextField(L10n.t("自定义名称 (可选)", "カスタム名 (任意)"), text: $importName)
                        }
                    }
                    .navigationTitle(L10n.t("导入歌单", "プレイリストを取り込み"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L10n.t("取消", "キャンセル")) { showImportSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L10n.t("导入", "取り込む")) {
                                let urlStr = importURL.trimmingCharacters(in: .whitespacesAndNewlines)
                                let customName = importName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !urlStr.isEmpty, !isImportingPlaylist else { return }
                                isImportingPlaylist = true
                                importURL = ""
                                importName = ""
                                showImportSheet = false
                                Task {
                                    defer { isImportingPlaylist = false }
                                    do {
                                        let res = try await APIClient.shared.importPlaylist(
                                            url: urlStr,
                                            name: customName.isEmpty ? nil : customName
                                        )
                                        let count = res.added ?? res.total ?? 0
                                        statusMessage = L10n.t("已导入 \(count) 首曲目", "\(count) 曲を取り込みました")
                                        await auth.refreshPlaylists()
                                    } catch {
                                        statusMessage = L10n.t("导入失败: \(error.localizedDescription)", "取り込み失敗: \(error.localizedDescription)")
                                    }
                                }
                            }
                            .disabled(importURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImportingPlaylist)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func playlistRow(_ playlist: UserPlaylistDto) -> some View {
        NavigationLink {
            PlaylistDetailView(playlist: playlist)
        } label: {
            HStack(spacing: 12) {
                ArtworkImage(urlString: playlist.cover, size: 48, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(playlist.name)
                        .font(.body.weight(.medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(L10n.t("\(playlist.trackCount ?? 0) 首", "\(playlist.trackCount ?? 0) 曲"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                        if let plat = playlist.sourcePlatform, !plat.isEmpty {
                            PlatformBadge(platform: plat)
                        }
                        if playlist.canSync == true || !(playlist.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 9, weight: .semibold))
                                Text(L10n.t("可同步", "同期可"))
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundColor(.accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                        if playlist.isPublic == true {
                            QualityBadge(text: L10n.t("公开", "公開"))
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func deletePlaylists(from list: [UserPlaylistDto], at offsets: IndexSet) {
        let targets = offsets.compactMap { idx -> UserPlaylistDto? in
            guard list.indices.contains(idx) else { return nil }
            return list[idx]
        }
        guard !targets.isEmpty else { return }
        Task {
            var firstError: String?
            for target in targets {
                do {
                    _ = try await APIClient.shared.deletePlaylist(id: target.id)
                } catch {
                    if firstError == nil {
                        firstError = error.localizedDescription
                    }
                }
            }
            if let firstError = firstError {
                statusMessage = firstError
            }
            await auth.refreshPlaylists()
        }
    }
}

struct FavoritesListView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var sheetTrack: TrackDto?

    var body: some View {
        let rows = makeLibraryIndexedTracks(auth.favoriteTracks)
        List {
            if !auth.favoriteTracks.isEmpty {
                VStack(spacing: 14) {
                    HStack(spacing: 14) {
                        ZStack {
                            LinearGradient(
                                colors: [Color.pink, Color.red.opacity(0.8)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Image(systemName: "heart.fill")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundColor(.white)
                        }
                        .frame(width: 80, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 5) {
                            Text(L10n.t("我喜欢的音乐", "お気に入り"))
                                .font(.title3.weight(.bold))
                            Text(L10n.t("收藏的跨平台无损曲目", "クロスプラットフォームのお気に入り楽曲"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                            Text(L10n.t("\(auth.favoriteTracks.count) 首曲目", "\(auth.favoriteTracks.count) 曲"))
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            if let first = auth.favoriteTracks.first {
                                AudioPlayerManager.shared.play(track: first, in: auth.favoriteTracks)
                            }
                        } label: {
                            Label(L10n.t("全部播放", "すべて再生"), systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            let shuffled = auth.favoriteTracks.shuffled()
                            if let first = shuffled.first {
                                AudioPlayerManager.shared.playMode = .shuffle
                                AudioPlayerManager.shared.play(track: first, in: shuffled)
                            }
                        } label: {
                            Label(L10n.t("随机播放", "シャッフル"), systemImage: "shuffle")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            ForEach(rows) { item in
                TrackRowView(
                    track: item.track,
                    index: item.index,
                    onTap: { AudioPlayerManager.shared.play(track: item.track, in: auth.favoriteTracks) },
                    onAddToPlaylist: { sheetTrack = $0 }
                )
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(L10n.t("我喜欢的音乐", "お気に入り"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if auth.favoriteTracks.isEmpty {
                EmptyStateView(
                    systemImage: "heart",
                    title: L10n.t("暂无喜欢的音乐", "お気に入りがありません"),
                    subtitle: L10n.t("在播放或列表中点击爱心，收藏你喜爱的无损曲目", "再生画面や一覧のハートをタップするとここに追加されます")
                )
            }
        }
        .refreshable {
            await auth.refreshFavorites()
        }
        .sheet(item: $sheetTrack) { t in
            AddToPlaylistSheet(track: t)
        }
        .task {
            if auth.isAuthenticated {
                await auth.refreshFavorites()
            }
        }
    }
}

struct PlayHistoryView: View {
    @State private var tracks: [TrackDto] = []
    @State private var isLoading = false
    @State private var sheetTrack: TrackDto?

    var body: some View {
        let rows = makeLibraryIndexedTracks(tracks)
        List {
            if !tracks.isEmpty {
                VStack(spacing: 12) {
                    HStack(spacing: 14) {
                        ZStack {
                            LinearGradient(
                                colors: [Color.orange, Color.orange.opacity(0.75)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundColor(.white)
                        }
                        .frame(width: 68, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.t("最近播放", "再生履歴"))
                                .font(.title3.weight(.bold))
                            Text(L10n.t("共 \(tracks.count) 条播放记录", "再生履歴 \(tracks.count) 曲"))
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            if let first = tracks.first {
                                AudioPlayerManager.shared.play(track: first, in: tracks)
                            }
                        } label: {
                            Label(L10n.t("全部播放", "すべて再生"), systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            let shuffled = tracks.shuffled()
                            if let first = shuffled.first {
                                AudioPlayerManager.shared.playMode = .shuffle
                                AudioPlayerManager.shared.play(track: first, in: shuffled)
                            }
                        } label: {
                            Label(L10n.t("随机播放", "シャッフル"), systemImage: "shuffle")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .listRowInsets(EdgeInsets())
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
            .onDelete { offsets in
                let targetKeys = offsets.compactMap { idx -> String? in
                    guard tracks.indices.contains(idx) else { return nil }
                    return tracks[idx].effectiveTrackKey
                }
                guard !targetKeys.isEmpty else { return }
                tracks.remove(atOffsets: offsets)
                Task {
                    var failed = false
                    for key in targetKeys {
                        do {
                            _ = try await APIClient.shared.deletePlayHistory(trackKey: key)
                        } catch {
                            failed = true
                        }
                    }
                    if failed {
                        await loadHistory()
                    }
                }
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomInset()
        .navigationTitle(L10n.t("最近播放", "再生履歴"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !tracks.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L10n.t("清空", "消去"), role: .destructive) {
                        let previous = tracks
                        tracks = []
                        Task {
                            do {
                                _ = try await APIClient.shared.deletePlayHistory()
                            } catch {
                                tracks = previous
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if isLoading && tracks.isEmpty {
                ProgressView()
            } else if !isLoading && tracks.isEmpty {
                EmptyStateView(
                    systemImage: "clock",
                    title: L10n.t("暂无播放记录", "再生履歴がありません"),
                    subtitle: L10n.t("播放过的歌曲会自动记录在这里，左滑可删除单条记录", "再生した楽曲が自動的に記録されます。左スワイプで個別削除できます")
                )
            }
        }
        .refreshable {
            await loadHistory()
        }
        .sheet(item: $sheetTrack) { t in
            AddToPlaylistSheet(track: t)
        }
        .task {
            await loadHistory()
        }
    }

    private func loadHistory() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let res = try await APIClient.shared.playHistory()
            guard !Task.isCancelled else { return }
            tracks = res.items
        } catch {
            if isLibraryCancellationError(error) { return }
        }
    }
}

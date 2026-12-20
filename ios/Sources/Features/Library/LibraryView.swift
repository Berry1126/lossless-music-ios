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
            .foregroundColor(.secondary)
    }
}

private func isLibraryCancellationError(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let urlError = error as? URLError, urlError.code == .cancelled { return true }
    return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
}

struct LibraryView: View {
    @EnvironmentObject private var auth: AuthStore

    @State private var showCreateSheet = false
    @State private var showImportSheet = false
    @State private var newPlaylistName = ""
    @State private var newPlaylistDesc = ""
    @State private var importURL = ""
    @State private var importName = ""
    @State private var isCreatingPlaylist = false
    @State private var isImportingPlaylist = false
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section(L10n.t("本地与快捷入口", "ローカルとクイックアクセス")) {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        Label {
                            HStack {
                                Text(L10n.t("本地下载", "ダウンロード済み"))
                                Spacer()
                                LibraryDownloadCountLabel()
                            }
                        } icon: {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundColor(.green)
                        }
                    }

                    NavigationLink {
                        FavoritesListView()
                    } label: {
                        Label {
                            HStack {
                                Text(L10n.t("我喜欢的音乐", "お気に入り"))
                                Spacer()
                                Text(L10n.t("\(auth.favoriteTracks.count) 首", "\(auth.favoriteTracks.count) 曲"))
                                    .foregroundColor(.secondary)
                            }
                        } icon: {
                            Image(systemName: "heart.fill")
                                .foregroundColor(.red)
                        }
                    }

                    NavigationLink {
                        PlayHistoryView()
                    } label: {
                        Label(L10n.t("最近播放", "再生履歴"), systemImage: "clock.arrow.circlepath")
                    }

                    NavigationLink {
                        ListenRoomView()
                    } label: {
                        Label(L10n.t("一起听歌房", "一緒に聴くルーム"), systemImage: "person.2.wave.2.fill")
                    }
                }

                Section {
                    if !auth.isAuthenticated {
                        Text(L10n.t("登录后可同步云端歌单、收藏与播放历史", "ログインするとクラウドのプレイリスト・お気に入り・再生履歴を同期できます"))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else if auth.playlists.isEmpty {
                        Text(L10n.t("暂无自建歌单，点击右上角「+」创建或导入外部歌单", "プレイリストがありません。右上の「+」から作成または外部リンクを取り込めます"))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(auth.playlists) { playlist in
                            NavigationLink {
                                PlaylistDetailView(playlist: playlist)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkImage(urlString: playlist.cover, size: 50, cornerRadius: 8)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(playlist.name)
                                            .font(.body.weight(.medium))
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            Text(L10n.t("\(playlist.trackCount ?? 0) 首", "\(playlist.trackCount ?? 0) 曲"))
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                            if let plat = playlist.sourcePlatform, !plat.isEmpty {
                                                PlatformBadge(platform: plat)
                                            }
                                            if playlist.isPublic == true {
                                                QualityBadge(text: L10n.t("公开", "公開"))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .onDelete { offsets in
                            let targets = offsets.compactMap { idx -> UserPlaylistDto? in
                                guard auth.playlists.indices.contains(idx) else { return nil }
                                return auth.playlists[idx]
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
                } header: {
                    HStack {
                        Text(L10n.t("我的歌单", "マイプレイリスト"))
                        Spacer()
                        if auth.isAuthenticated {
                            Button(L10n.t("刷新", "更新")) {
                                Task { await auth.refreshPlaylists() }
                            }
                            .font(.caption)
                        }
                    }
                }

                if let statusMessage = statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
            }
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
                            TextField(L10n.t("网易云 / QQ音乐 / 酷狗 / Apple Music 歌单链接", "網易雲 / QQ音楽 / Kugou / Apple Music のURL"), text: $importURL)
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
}

struct FavoritesListView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var sheetTrack: TrackDto?

    var body: some View {
        let rows = makeLibraryIndexedTracks(auth.favoriteTracks)
        List {
            if !auth.favoriteTracks.isEmpty {
                Button {
                    if let first = auth.favoriteTracks.first {
                        AudioPlayerManager.shared.play(track: first, in: auth.favoriteTracks)
                    }
                } label: {
                    Label(L10n.t("播放全部 (\(auth.favoriteTracks.count) 首)", "すべて再生 (\(auth.favoriteTracks.count) 曲)"), systemImage: "play.circle.fill")
                        .font(.headline)
                        .foregroundColor(.accentColor)
                }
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
        .toolbar {
            if !tracks.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L10n.t("清空", "消去")) {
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
                Text(L10n.t("暂无播放记录", "再生履歴がありません")).foregroundColor(.secondary)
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

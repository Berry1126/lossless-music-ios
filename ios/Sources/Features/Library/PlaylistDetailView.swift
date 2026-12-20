import SwiftUI

private struct PlaylistIndexedTrack: Identifiable {
    let id: String
    let index: Int
    let track: TrackDto
}

private func makePlaylistIndexedTracks(_ tracks: [TrackDto]) -> [PlaylistIndexedTrack] {
    var counts: [String: Int] = [:]
    counts.reserveCapacity(tracks.count)
    return tracks.enumerated().map { idx, track in
        let base = track.id
        let occ = counts[base, default: 0]
        counts[base] = occ + 1
        return PlaylistIndexedTrack(id: "\(base)#\(occ)", index: idx, track: track)
    }
}

private func isPlaylistCancellationError(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let urlError = error as? URLError, urlError.code == .cancelled { return true }
    return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
}

struct PlaylistDetailView: View {
    let playlist: UserPlaylistDto
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var settings: AppSettings

    @State private var currentPlaylist: UserPlaylistDto?
    @State private var tracks: [TrackDto] = []
    @State private var isLoading = false
    @State private var isSyncing = false
    @State private var isUpdatingShare = false
    @State private var statusMessage: String?

    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showHealSheet = false
    @State private var sheetTrack: TrackDto?

    private var activePlaylist: UserPlaylistDto {
        currentPlaylist ?? playlist
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    ArtworkImage(urlString: activePlaylist.cover, size: 76, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(activePlaylist.name)
                            .font(.headline)
                        if let desc = activePlaylist.description, !desc.isEmpty {
                            Text(desc)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                        Text(L10n.t("\(tracks.count) 首曲目", "\(tracks.count) 曲"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 4)

                if !tracks.isEmpty {
                    Button {
                        if let first = tracks.first {
                            AudioPlayerManager.shared.play(track: first, in: tracks)
                        }
                    } label: {
                        Label(L10n.t("播放全部", "すべて再生"), systemImage: "play.circle.fill")
                            .font(.headline)
                            .foregroundColor(.accentColor)
                    }
                }
            }

            if let statusMessage = statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundColor(.accentColor)
                }
            }

            Section {
                let rows = makePlaylistIndexedTracks(tracks)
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
                    let targetPlaylistId = activePlaylist.id
                    tracks.remove(atOffsets: offsets)
                    Task {
                        var firstError: String?
                        for key in targetKeys {
                            do {
                                _ = try await APIClient.shared.removeTrackFromPlaylist(id: targetPlaylistId, trackKey: key)
                            } catch {
                                if firstError == nil {
                                    firstError = error.localizedDescription
                                }
                            }
                        }
                        if let firstError = firstError {
                            statusMessage = firstError
                            await loadTracks()
                        }
                        await auth.refreshPlaylists()
                    }
                }
            }
        }
        .miniPlayerBottomInset()
        .navigationTitle(activePlaylist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    if activePlaylist.canSync == true || !(activePlaylist.sourceUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                        Button {
                            syncPlaylist()
                        } label: {
                            Label(L10n.t("同步原歌单", "元プレイリストと同期"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(isSyncing)
                    }

                    Button {
                        showHealSheet = true
                    } label: {
                        Label(L10n.t("自动修复灰歌 / 换无损", "再生不可曲修復 / ロスレス置換"), systemImage: "wand.and.stars")
                    }

                    Button {
                        renameText = activePlaylist.name
                        showRenameAlert = true
                    } label: {
                        Label(L10n.t("重命名", "名前を変更"), systemImage: "pencil")
                    }

                    Button {
                        toggleShare()
                    } label: {
                        Label(
                            activePlaylist.isPublic == true ? L10n.t("设为私密歌单", "非公開にする") : L10n.t("公开分享歌单", "公開して共有"),
                            systemImage: activePlaylist.isPublic == true ? "lock" : "square.and.arrow.up"
                        )
                    }
                    .disabled(isUpdatingShare)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .overlay {
            if isLoading && tracks.isEmpty {
                ProgressView(L10n.t("加载歌单...", "プレイリストを読み込み中..."))
            }
        }
        .refreshable {
            await loadTracks()
        }
        .alert(L10n.t("重命名歌单", "プレイリスト名を変更"), isPresented: $showRenameAlert) {
            TextField(L10n.t("新名称", "新しい名前"), text: $renameText)
            Button(L10n.t("取消", "キャンセル"), role: .cancel) {}
            Button(L10n.t("保存", "保存")) {
                let nextName = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !nextName.isEmpty else { return }
                let targetId = activePlaylist.id
                let desc = activePlaylist.description ?? ""
                Task {
                    do {
                        let updated = try await APIClient.shared.updatePlaylist(
                            id: targetId,
                            name: nextName,
                            description: desc
                        )
                        currentPlaylist = updated
                        statusMessage = L10n.t("已重命名为「\(nextName)」", "「\(nextName)」に変更しました")
                        await auth.refreshPlaylists()
                    } catch {
                        statusMessage = error.localizedDescription
                    }
                }
            }
        }
        .sheet(isPresented: $showHealSheet) {
            PlaylistHealSheet(playlistId: activePlaylist.id, preferredQuality: settings.preferredPlayQuality) {
                Task {
                    await loadTracks()
                    await auth.refreshPlaylists()
                }
            }
        }
        .sheet(item: $sheetTrack) { t in
            AddToPlaylistSheet(track: t)
        }
        .task {
            await loadTracks()
        }
    }

    private func loadTracks() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let detail = try await APIClient.shared.playlistTracks(id: playlist.id)
            guard !Task.isCancelled else { return }
            if let pl = detail.playlist {
                currentPlaylist = pl
            }
            tracks = detail.tracks
        } catch {
            guard !Task.isCancelled, !isPlaylistCancellationError(error) else { return }
            statusMessage = error.localizedDescription
        }
    }

    private func syncPlaylist() {
        guard !isSyncing else { return }
        isSyncing = true
        let targetId = activePlaylist.id
        let sourceURL = activePlaylist.sourceUrl
        statusMessage = L10n.t("正在同步外部歌单...", "外部プレイリストを同期中...")
        Task {
            defer { isSyncing = false }
            do {
                let res = try await APIClient.shared.syncPlaylist(id: targetId, url: sourceURL)
                if let pl = res.playlist { currentPlaylist = pl }
                if let list = res.tracks { tracks = list }
                let added = res.added ?? 0
                let removed = res.removed ?? 0
                statusMessage = L10n.t("同步完成: 新增 \(added) 首, 移除 \(removed) 首", "同期完了: 追加 \(added) 曲, 削除 \(removed) 曲")
                await auth.refreshPlaylists()
            } catch {
                statusMessage = L10n.t("同步失败: \(error.localizedDescription)", "同期失敗: \(error.localizedDescription)")
            }
        }
    }

    private func toggleShare() {
        guard !isUpdatingShare else { return }
        isUpdatingShare = true
        let targetId = activePlaylist.id
        let nextPublic = !(activePlaylist.isPublic ?? false)
        Task {
            defer { isUpdatingShare = false }
            do {
                let res = try await APIClient.shared.sharePlaylist(id: targetId, isPublic: nextPublic)
                let shareTarget = res.shareUrl ?? res.shareSlug ?? ""
                statusMessage = res.isPublic == true
                    ? L10n.t("已设为公开分享: \(shareTarget)", "公開設定にしました: \(shareTarget)")
                    : L10n.t("已改为私密歌单", "非公開に設定しました")
                await loadTracks()
                await auth.refreshPlaylists()
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }
}

struct PlaylistHealSheet: View {
    let playlistId: String
    let preferredQuality: String
    let onApplied: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var progress: PlaylistHealProgressData?
    @State private var isRunning = false
    @State private var isApplying = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let err = errorMessage {
                    Text(err).foregroundColor(.red)
                }
                if let p = progress {
                    Section(L10n.t("扫描进度", "スキャン進捗")) {
                        LabeledContent(L10n.t("状态", "ステータス"), value: p.status ?? (p.completed == true ? L10n.t("已完成", "完了") : L10n.t("进行中", "進行中")))
                        LabeledContent(L10n.t("已扫描", "スキャン済"), value: "\(p.scanned ?? 0) / \(p.total ?? 0)")
                        LabeledContent(L10n.t("健康曲目", "正常な曲"), value: "\(p.healthyCount ?? 0)")
                        LabeledContent(L10n.t("可修复替代", "修復可能"), value: "\(p.healedCount ?? 0)")
                        LabeledContent(L10n.t("未找到替代", "代替なし"), value: "\(p.unhealedCount ?? 0)")
                    }

                    if let replacements = p.replacements, !replacements.isEmpty {
                        Section(L10n.t("待应用替换 (\(replacements.count))", "置換候補 (\(replacements.count))")) {
                            ForEach(Array(replacements.enumerated()), id: \.offset) { idx, rep in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(rep.title ?? "") - \(rep.artist ?? "")")
                                        .font(.subheadline.weight(.medium))
                                    HStack(spacing: 6) {
                                        PlatformBadge(platform: rep.platform)
                                        if let q = rep.quality { QualityBadge(text: q) }
                                    }
                                }
                                .id("\(idx)-\(rep.oldTrackKey ?? rep.trackKey ?? rep.title ?? "")")
                            }
                        }
                    }
                } else if isRunning {
                    ProgressView(L10n.t("正在排查灰歌与低码率曲目...", "再生不可曲・低音質曲を検査中..."))
                }
            }
            .navigationTitle(L10n.t("歌单音质修复", "プレイリスト音質修復"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
                if let p = progress, p.completed == true, let reps = p.replacements, !reps.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isApplying ? L10n.t("应用中...", "適用中...") : L10n.t("应用修复", "修復を適用")) {
                            applyHeal(jobId: p.jobId, replacements: reps)
                        }
                        .disabled(isApplying)
                    }
                }
            }
            .task {
                await startHeal()
            }
        }
    }

    private func startHeal() async {
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        do {
            let start = try await APIClient.shared.startPlaylistHeal(id: playlistId, preferredQuality: preferredQuality)
            guard !Task.isCancelled else { return }
            while !Task.isCancelled {
                let p = try await APIClient.shared.healProgress(jobId: start.jobId)
                guard !Task.isCancelled else { return }
                progress = p
                if p.completed == true || p.status == "failed" || p.status == "error" {
                    if let err = p.error, !err.isEmpty {
                        errorMessage = err
                    }
                    break
                }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
        } catch {
            guard !Task.isCancelled, !isPlaylistCancellationError(error) else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func applyHeal(jobId: String, replacements: [PlaylistHealReplacementDto]) {
        guard !isApplying else { return }
        isApplying = true
        Task {
            defer { isApplying = false }
            do {
                _ = try await APIClient.shared.applyPlaylistHeal(id: playlistId, jobId: jobId, replacements: replacements)
                onApplied()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

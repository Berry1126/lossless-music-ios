import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject private var downloads: DownloadManager

    private var totalSizeBytes: Int64 {
        downloads.downloadedFiles.reduce(0) { $0 + max(0, $1.fileSizeBytes) }
    }

    var body: some View {
        List {
            if !downloads.downloadedFiles.isEmpty {
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        ZStack {
                            LinearGradient(
                                colors: [Color.green, Color.teal.opacity(0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundColor(.white)
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.t("\(downloads.downloadedFiles.count) 首本地歌曲", "ローカル楽曲 \(downloads.downloadedFiles.count) 曲"))
                                .font(.headline)
                                .monospacedDigit()
                            HStack(spacing: 6) {
                                Image(systemName: "internaldrive")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Text(L10n.t("共占用 \(formatByteSize(totalSizeBytes))", "合計 \(formatByteSize(totalSizeBytes))"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .monospacedDigit()
                            }
                        }

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            let tracks = downloads.downloadedFiles.map { item in
                                item.toTrackDto(localURL: downloads.fileURL(for: item))
                            }
                            if let first = tracks.first {
                                AudioPlayerManager.shared.play(track: first, in: tracks)
                            }
                        } label: {
                            Label(L10n.t("播放全部", "すべて再生"), systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            let tracks = downloads.downloadedFiles.map { item in
                                item.toTrackDto(localURL: downloads.fileURL(for: item))
                            }.shuffled()
                            if let first = tracks.first {
                                AudioPlayerManager.shared.playMode = .shuffle
                                AudioPlayerManager.shared.play(track: first, in: tracks)
                            }
                        } label: {
                            Label(L10n.t("随机播放", "シャッフル"), systemImage: "shuffle")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 6)
            }

            if !downloads.activeDownloads.isEmpty {
                let activeItems = downloads.activeDownloads.values.sorted {
                    if $0.isQueued != $1.isQueued { return !$0.isQueued }
                    if $0.title != $1.title { return $0.title < $1.title }
                    return $0.trackKey < $1.trackKey
                }
                Section(L10n.t("下载队列 (\(activeItems.count))", "ダウンロードキュー (\(activeItems.count))")) {
                    ForEach(activeItems) { info in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(info.title)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    QualityBadge(text: info.quality)
                                }
                                Text(info.artist)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                if info.isQueued {
                                    Text(L10n.t("等待下载", "ダウンロード待ち"))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(.secondary)
                                } else {
                                    HStack(spacing: 8) {
                                        ProgressView(value: max(0, min(1, info.progress)))
                                            .tint(.accentColor)
                                        Text("\(Int((max(0, min(1, info.progress))) * 100))%")
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .foregroundColor(.secondary)
                                            .frame(width: 34, alignment: .trailing)
                                    }
                                }
                            }

                            Button {
                                downloads.cancelDownload(trackKey: info.trackKey)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(.secondary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L10n.t("取消下载", "ダウンロードをキャンセル"))
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 6))
                    }
                }
            }

            if let err = downloads.lastError {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }
            }

            if !downloads.downloadedFiles.isEmpty {
                Section(L10n.t("已下载 (\(downloads.downloadedFiles.count))", "ダウンロード済み (\(downloads.downloadedFiles.count))")) {
                    ForEach(downloads.downloadedFiles) { file in
                        let fileURL = downloads.fileURL(for: file)
                        HStack(spacing: 12) {
                            Button {
                                let tracks = downloads.downloadedFiles.map { item in
                                    item.toTrackDto(localURL: downloads.fileURL(for: item))
                                }
                                AudioPlayerManager.shared.play(track: file.toTrackDto(localURL: fileURL), in: tracks)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkImage(urlString: file.coverUrl, size: 48, cornerRadius: 8)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(file.title)
                                            .font(.body.weight(.medium))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            QualityBadge(text: file.format)
                                            Text(file.artist)
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                            Text("· \(formatByteSize(file.fileSizeBytes))")
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                                .monospacedDigit()
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            ShareLink(item: fileURL) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.body)
                                    .foregroundColor(.accentColor)
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { offsets in
                        let targets = offsets.compactMap { idx -> LocalAudioFile? in
                            guard downloads.downloadedFiles.indices.contains(idx) else { return nil }
                            return downloads.downloadedFiles[idx]
                        }
                        for file in targets {
                            downloads.delete(file)
                        }
                    }
                }
            } else if downloads.activeDownloads.isEmpty {
                EmptyStateView(
                    systemImage: "arrow.down.circle",
                    title: L10n.t("暂无本地下载", "ローカル楽曲はありません"),
                    subtitle: L10n.t("下载的无损 FLAC / MP3 歌曲会显示在这里，并可在「文件」App 中访问", "ダウンロードした FLAC / MP3 楽曲はここに表示され、「ファイル」アプリからもアクセスできます")
                )
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .miniPlayerBottomInset()
        .navigationTitle(L10n.t("本地下载", "ローカルダウンロード"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !downloads.downloadedFiles.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L10n.t("全部删除", "すべて削除"), role: .destructive) {
                        downloads.clearAll()
                    }
                }
            }
        }
    }
}

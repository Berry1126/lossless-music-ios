import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var player: AudioPlayerManager

    var body: some View {
        List {
            if !downloads.activeDownloads.isEmpty {
                let activeItems = downloads.activeDownloads.values.sorted { $0.title < $1.title }
                Section(L10n.t("正在下载", "ダウンロード中")) {
                    ForEach(activeItems) { info in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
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
                                ProgressView(value: info.progress)
                            }

                            Text("\(Int(info.progress * 100))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 34, alignment: .trailing)

                            Button {
                                downloads.cancelDownload(trackKey: info.trackKey)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if let err = downloads.lastError {
                Section {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }

            Section(L10n.t("已下载 (\(downloads.downloadedFiles.count))", "ダウンロード済み (\(downloads.downloadedFiles.count))")) {
                if downloads.downloadedFiles.isEmpty {
                    EmptyStateView(
                        systemImage: "arrow.down.circle",
                        title: L10n.t("暂无本地下载", "ローカル楽曲はありません"),
                        subtitle: L10n.t("下载的无损 FLAC / MP3 歌曲会显示在这里，并可在「文件」App 中访问", "ダウンロードした FLAC / MP3 楽曲はここに表示され、「ファイル」アプリからもアクセスできます")
                    )
                    .listRowSeparator(.hidden)
                } else {
                    let tracks = downloads.downloadedFiles.map { file in
                        file.toTrackDto(localURL: downloads.fileURL(for: file))
                    }
                    ForEach(downloads.downloadedFiles) { file in
                        let fileURL = downloads.fileURL(for: file)
                        HStack(spacing: 12) {
                            Button {
                                player.play(track: file.toTrackDto(localURL: fileURL), in: tracks)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkImage(urlString: file.coverUrl, size: 48, cornerRadius: 8)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(file.title)
                                            .font(.body.weight(.medium))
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
                                        }
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            ShareLink(item: fileURL) {
                                Image(systemName: "square.and.arrow.up")
                                    .foregroundColor(.accentColor)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            downloads.delete(downloads.downloadedFiles[idx])
                        }
                    }
                }
            }

            Color.clear.frame(height: 80).listRowSeparator(.hidden)
        }
        .navigationTitle(L10n.t("本地下载", "ローカルダウンロード"))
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

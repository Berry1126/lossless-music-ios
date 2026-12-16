import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var player: AudioPlayerManager

    var body: some View {
        List {
            if !downloads.activeProgress.isEmpty {
                Section(L10n.t("正在下载", "ダウンロード中")) {
                    ForEach(Array(downloads.activeProgress.keys.sorted()), id: \.self) { key in
                        HStack {
                            Text(key)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            ProgressView(value: downloads.activeProgress[key] ?? 0)
                                .frame(width: 100)
                            Button {
                                downloads.cancelDownload(trackKey: key)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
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
                    Text(L10n.t("下载的无损 FLAC / MP3 歌曲会显示在这里，并可在「文件」App 中访问", "ダウンロードした FLAC / MP3 楽曲はここに表示され、「ファイル」アプリからもアクセスできます"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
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

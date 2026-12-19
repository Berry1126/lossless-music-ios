import SwiftUI
import CoreImage
import UIKit

struct ProfileView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var settings: AppSettings

    @State private var showAuthSheet = false
    @State private var profileBundle: UserProfileBundle?
    @State private var statusMessage: String?
    @State private var didLoadInitialProfile = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    accountHeaderCard

                    if let quota = profileBundle?.quota ?? auth.quota {
                        settingsCard(title: L10n.t("每日配额", "1日のクォータ")) {
                            cardValueRow(
                                label: L10n.t("下载配额", "ダウンロード残り"),
                                value: "\(quota.remaining ?? 0) / \(quota.limit ?? 0)"
                            )
                            if let playQ = quota.losslessPlayQuota {
                                Divider().padding(.leading, 16)
                                if playQ.unlimited == true {
                                    cardValueRow(
                                        label: L10n.t("无损播放", "ロスレス再生"),
                                        value: L10n.t("不限量", "無制限")
                                    )
                                } else {
                                    cardValueRow(
                                        label: L10n.t("无损播放剩余", "ロスレス再生残り"),
                                        value: "\(playQ.remaining ?? 0) / \(playQ.limit ?? 0)"
                                    )
                                }
                            }
                            if quota.isVipContributor == true {
                                Divider().padding(.leading, 16)
                                HStack(spacing: 10) {
                                    Image(systemName: "crown.fill")
                                        .foregroundColor(.orange)
                                        .frame(width: 22)
                                    Text(L10n.t("社区 VIP 贡献者", "コミュニティVIP貢献者"))
                                        .foregroundColor(.orange)
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            }
                        }
                    }

                    if auth.isAuthenticated {
                        settingsCard(title: L10n.t("云端功能", "クラウド機能")) {
                            NavigationLink {
                                UserInsightsView()
                            } label: {
                                settingsNavRow(
                                    title: L10n.t("听歌数据报告", "再生レポート"),
                                    systemImage: "chart.bar.xaxis"
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().padding(.leading, 48)

                            NavigationLink {
                                OpenSubsonicView()
                            } label: {
                                settingsNavRow(
                                    title: L10n.t("OpenSubsonic 第三方接入", "OpenSubsonic 外部連携"),
                                    systemImage: "server.rack"
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().padding(.leading, 48)

                            NavigationLink {
                                CommunityPoolView()
                            } label: {
                                settingsNavRow(
                                    title: L10n.t("社区 VIP 共享池", "コミュニティVIP共有プール"),
                                    systemImage: "person.3.fill"
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    settingsCard(title: L10n.t("音频与播放设置", "オーディオと再生設定")) {
                        cardPickerRow(
                            label: L10n.t("默认播放音质", "デフォルト再生音質"),
                            selection: $settings.preferredPlayQuality
                        ) {
                            ForEach(AudioQuality.selectablePlayQualities) { q in
                                Text(q.displayName).tag(q.rawValue)
                            }
                        }
                        Divider().padding(.leading, 16)
                        cardPickerRow(
                            label: L10n.t("默认下载音质", "デフォルト保存音質"),
                            selection: $settings.preferredDownloadQuality
                        ) {
                            ForEach(AudioQuality.selectableDownloadQualities) { q in
                                Text(q.displayName).tag(q.rawValue)
                            }
                        }
                        Divider().padding(.leading, 16)
                        cardToggleRow(
                            label: L10n.t("锁屏/蓝牙曲名显示歌词", "ロック画面・Bluetooth曲名に歌詞表示"),
                            isOn: $settings.lockScreenLyricsEnabled
                        )
                        Divider().padding(.leading, 16)
                        cardToggleRow(
                            label: L10n.t("迷你播放器显示实时歌词", "ミニプレイヤーにリアルタイム歌詞表示"),
                            isOn: $settings.miniPlayerLyricsEnabled
                        )
                        Divider().padding(.leading, 16)
                        cardToggleRow(
                            label: L10n.t("歌词显示译文/音译", "歌詞の翻訳・ルビを表示"),
                            isOn: $settings.showTranslatedLyrics
                        )
                        Divider().padding(.leading, 16)
                        cardToggleRow(
                            label: L10n.t("同步云端播放状态", "クラウド再生状態を同期"),
                            isOn: $settings.autoSyncPlaybackState
                        )
                        Divider().padding(.leading, 16)
                        cardToggleRow(
                            label: L10n.t("提前缓冲与预加载下一首", "再生中の先読みバッファと次曲プリロード"),
                            isOn: $settings.aggressivePrebufferEnabled
                        )
                    }

                    settingsCard(title: L10n.t("界面语言", "言語設定")) {
                        cardPickerRow(
                            label: L10n.t("语言", "言語"),
                            selection: $settings.appLanguage
                        ) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                    }

                    ProfileCacheSectionCard {
                        statusMessage = L10n.t("已清空流媒体缓存", "ストリームキャッシュを消去しました")
                    }

                    if let statusMessage = statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                    }

                    settingsCard(title: L10n.t("关于", "アプリ情報")) {
                        cardValueRow(
                            label: L10n.t("版本", "バージョン"),
                            value: AppUpdateService.currentDisplayVersion
                        )
                        Divider().padding(.leading, 16)
                        NavigationLink {
                            AppUpdatesView()
                        } label: {
                            ProfileUpdatesNavRow()
                        }
                        .buttonStyle(.plain)
                    }

                    if auth.isAuthenticated {
                        settingsCard {
                            Button(role: .destructive) {
                                Task {
                                    await auth.logout()
                                    profileBundle = nil
                                }
                            } label: {
                                Text(L10n.t("退出登录", "ログアウト"))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 13)
                                    .contentShape(Rectangle())
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .miniPlayerBottomInset()
            .navigationTitle(L10n.t("我的", "マイページ"))
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
            .refreshable {
                AudioStreamCache.shared.refreshCacheSize()
                await auth.refreshAuth()
                if auth.isAuthenticated {
                    profileBundle = try? await APIClient.shared.userProfile()
                }
            }
            .onChange(of: auth.isAuthenticated) { authenticated in
                if authenticated {
                    Task {
                        profileBundle = try? await APIClient.shared.userProfile()
                    }
                } else {
                    profileBundle = nil
                }
            }
            .task {
                guard !didLoadInitialProfile else { return }
                didLoadInitialProfile = true
                AudioStreamCache.shared.refreshCacheSize()
                if auth.isAuthenticated {
                    profileBundle = try? await APIClient.shared.userProfile()
                } else if !auth.isLoading {
                    await auth.refreshAuth()
                    if auth.isAuthenticated {
                        profileBundle = try? await APIClient.shared.userProfile()
                    }
                }
            }
        }
    }

    private func settingsCard<Content: View>(
        title: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = title, !title.isEmpty {
                Text(title)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 16)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func cardValueRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .foregroundColor(.primary)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
    }

    private func cardToggleRow(label: String, isOn: Binding<Bool>) -> some View {
        Toggle(label, isOn: isOn)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
    }

    private func cardPickerRow<SelectionValue: Hashable, Content: View>(
        label: String,
        selection: Binding<SelectionValue>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack {
            Text(label)
                .foregroundColor(.primary)
            Spacer()
            Picker(label, selection: selection, content: content)
                .labelsHidden()
                .pickerStyle(.menu)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
    }

    private func settingsNavRow(title: String, systemImage: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .foregroundColor(.accentColor)
                .frame(width: 22)
            Text(title)
                .foregroundColor(.primary)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(Color(.tertiaryLabel))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var accountHeaderCard: some View {
        settingsCard {
            if let user = auth.user {
                HStack(spacing: 14) {
                    ArtworkImage(urlString: user.avatar, size: 58, cornerRadius: 29)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(user.displayName)
                            .font(.title3.bold())
                        HStack(spacing: 6) {
                            if let p = user.provider {
                                PlatformBadge(platform: p)
                            }
                            if let lvl = user.trustLevel {
                                Text("TL\(lvl)")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15))
                                    .foregroundColor(.accentColor)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                Button {
                    showAuthSheet = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.largeTitle)
                            .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.t("点击登录 / 注册", "ログイン / 新規登録"))
                                .font(.headline)
                                .foregroundColor(.primary)
                            Text(L10n.t("支持本地账号、GitHub、LinuxDo 登录", "ローカルアカウント、GitHub、LinuxDo に対応"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Color(.tertiaryLabel))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct ProfileCacheSectionCard: View {
    @ObservedObject private var streamCache = AudioStreamCache.shared
    let onCleared: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("存储与缓存", "ストレージとキャッシュ"))
                .font(.footnote)
                .foregroundColor(.secondary)
                .padding(.horizontal, 16)

            VStack(spacing: 0) {
                HStack {
                    Text(L10n.t("流媒体音频缓存", "ストリームキャッシュ"))
                        .foregroundColor(.primary)
                    Spacer()
                    Text(streamCache.formattedCacheSize)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 44)

                Divider().padding(.leading, 16)

                Button(role: .destructive) {
                    streamCache.clearCache()
                    onCleared()
                } label: {
                    Text(L10n.t("清空流媒体缓存", "ストリームキャッシュを消去"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct ProfileUpdatesNavRow: View {
    @ObservedObject private var updateService = AppUpdateService.shared

    var body: some View {
        HStack(spacing: 8) {
            Text(L10n.t("更新信息与日志", "アップデート情報"))
                .foregroundColor(.primary)
            Spacer()
            if updateService.hasUpdate, let latestTag = updateService.latestRelease?.tagName {
                Text(L10n.t("新版本 \(latestTag)", "新着 \(latestTag)"))
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green)
                    .clipShape(Capsule())
            } else if updateService.isChecking {
                ProgressView()
                    .scaleEffect(0.8)
            } else if let latestTag = updateService.latestRelease?.tagName {
                Text(latestTag)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(Color(.tertiaryLabel))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

struct UserInsightsView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @State private var insights: UserInsightsData?
    @State private var range = "30d"
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                Picker(L10n.t("时间范围", "期間"), selection: $range) {
                    Text(L10n.t("7天", "7日")).tag("7d")
                    Text(L10n.t("30天", "30日")).tag("30d")
                    Text(L10n.t("全部", "全期間")).tag("all")
                }
                .pickerStyle(.segmented)
                .onChange(of: range) { _ in
                    Task { await load() }
                }
            }

            if let errorMessage = errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundColor(.red)
                        Button(L10n.t("重试", "再試行")) {
                            Task { await load() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else if let data = insights {
                Section(L10n.t("总览", "概要")) {
                    LabeledContent(L10n.t("累计播放", "累計再生"), value: L10n.t("\(data.totalPlays ?? 0) 次", "\(data.totalPlays ?? 0) 回"))
                    LabeledContent(L10n.t("不同曲目", "ユニーク曲数"), value: L10n.t("\(data.uniqueTracksPlayed ?? 0) 首", "\(data.uniqueTracksPlayed ?? 0) 曲"))
                    LabeledContent(L10n.t("累计下载", "累計ダウンロード"), value: L10n.t("\(data.totalDownloads ?? 0) 次", "\(data.totalDownloads ?? 0) 回"))
                    if let hours = data.estimatedHours {
                        LabeledContent(L10n.t("预估听歌时长", "推定再生時間"), value: String(format: "%.1f h", hours))
                    }
                    if let ratio = data.losslessRatio {
                        LabeledContent(L10n.t("无损占比", "ロスレス比率"), value: String(format: "%.1f%%", ratio * 100))
                    }
                    if let favs = data.favoritesCount {
                        LabeledContent(L10n.t("收藏曲目", "お気に入り"), value: L10n.t("\(favs) 首", "\(favs) 曲"))
                    }
                    if let pls = data.playlistsCount {
                        LabeledContent(L10n.t("歌单数量", "プレイリスト数"), value: "\(pls)")
                    }
                }

                if let artists = data.topArtists, !artists.isEmpty {
                    Section(L10n.t("常听歌手", "よく聴くアーティスト")) {
                        ForEach(Array(artists.prefix(10).enumerated()), id: \.offset) { idx, item in
                            HStack(spacing: 10) {
                                Text("\(idx + 1)")
                                    .font(.caption.monospacedDigit().bold())
                                    .foregroundColor(.secondary)
                                    .frame(width: 20)
                                ArtworkImage(urlString: item.cover, size: 40, cornerRadius: 20)
                                Text(item.artist)
                                    .lineLimit(1)
                                Spacer()
                                Text(L10n.t("\(item.playCount ?? 0) 次", "\(item.playCount ?? 0) 回"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                if let tracks = data.topTracks, !tracks.isEmpty {
                    Section(L10n.t("常听曲目", "よく聴く楽曲")) {
                        ForEach(Array(tracks.prefix(15).enumerated()), id: \.offset) { idx, track in
                            TrackRowView(
                                track: track,
                                index: idx,
                                onTap: { player.play(track: track, in: tracks) }
                            )
                        }
                    }
                }

                if let breakdown = data.platformBreakdown, !breakdown.isEmpty {
                    Section(L10n.t("平台分布", "プラットフォーム内訳")) {
                        ForEach(Array(breakdown.enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(MusicPlatform.label(for: item.platform))
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text(L10n.t("播放 \(item.plays ?? 0) · 下载 \(item.downloads ?? 0)", "再生 \(item.plays ?? 0) · 保存 \(item.downloads ?? 0)"))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                if let share = item.share {
                                    ProgressView(value: min(1.0, max(0.0, share)))
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            } else if isLoading {
                Section {
                    HStack {
                        Spacer()
                        ProgressView(L10n.t("加载听歌数据...", "再生レポートを読み込み中..."))
                        Spacer()
                    }
                }
            } else {
                Section {
                    EmptyStateView(
                        systemImage: "chart.bar.xaxis",
                        title: L10n.t("暂无听歌数据", "再生データがありません")
                    )
                    .listRowSeparator(.hidden)
                }
            }
        }
        .miniPlayerBottomInset()
        .navigationTitle(L10n.t("听歌数据", "再生レポート"))
        .refreshable {
            await load()
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            insights = try await APIClient.shared.userInsights(range: range)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct OpenSubsonicView: View {
    @State private var tokenData: SubsonicTokenData?
    @State private var isLoading = false
    @State private var message: String?

    var body: some View {
        List {
            if let data = tokenData {
                Section(L10n.t("接入信息", "接続情報")) {
                    if let url = data.serverUrl {
                        LabeledContent(L10n.t("服务器地址", "サーバーURL"), value: url)
                    }
                    if let uname = data.username {
                        LabeledContent(L10n.t("用户名", "ユーザー名"), value: uname)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("专属 Token (密码)", "専用トークン (パスワード)"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(data.token ?? L10n.t("未生成", "未生成"))
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                }
                Section {
                    if let t = data.token, !t.isEmpty {
                        Button(L10n.t("复制 Token", "トークンをコピー")) {
                            UIPasteboard.general.string = t
                            message = L10n.t("已复制 Token 到剪贴板", "トークンをクリップボードにコピーしました")
                        }
                    }
                    Button(L10n.t("生成 / 轮换 Token", "トークンを生成 / ローテーション")) {
                        Task {
                            tokenData = try? await APIClient.shared.rotateSubsonicToken()
                            message = L10n.t("OpenSubsonic 专属凭据已轮换", "OpenSubsonic トークンを更新しました")
                        }
                    }
                    Button(L10n.t("吊销 Token", "トークンを失効させる"), role: .destructive) {
                        Task {
                            _ = try? await APIClient.shared.revokeSubsonicToken()
                            tokenData = try? await APIClient.shared.subsonicToken()
                            message = L10n.t("已吊销", "失効しました")
                        }
                    }
                }
            } else if isLoading {
                ProgressView()
            }
            if let message = message {
                Text(message).font(.caption).foregroundColor(.secondary)
            }
        }
        .miniPlayerBottomInset()
        .navigationTitle("OpenSubsonic")
        .task {
            isLoading = true
            defer { isLoading = false }
            tokenData = try? await APIClient.shared.subsonicToken()
        }
    }
}

struct CommunityPoolView: View {
    @EnvironmentObject private var auth: AuthStore

    @State private var pool: CommunityPoolData?
    @State private var myHealth: MyContributionHealthData?
    @State private var isLoading = false
    @State private var loadError: String?

    @State private var activeQrSession: QrCreateData?
    @State private var activeQrPlatform: String?
    @State private var extractedQrURL: String?
    @State private var qrStatusText: String?
    @State private var isCreatingQr = false
    @State private var showQrFallback = false
    @State private var pollTask: Task<Void, Never>?

    @State private var showManualCookie = false
    @State private var selectedPlatform = "qqmusic"
    @State private var cookieInput = ""
    @State private var isAnonymous = false
    @State private var statusMessage: String?

    var body: some View {
        List {
            if let loadError = loadError, pool == nil {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(loadError)
                            .font(.subheadline)
                            .foregroundColor(.red)
                        Button(L10n.t("重试", "再試行")) {
                            Task { await reloadAll() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else if isLoading && pool == nil {
                Section {
                    HStack {
                        Spacer()
                        ProgressView(L10n.t("正在获取共享池状态...", "共有プール情報を取得中..."))
                        Spacer()
                    }
                }
            }

            if let pool = pool {
                Section(L10n.t("共享池概况", "共有プールの状況")) {
                    LabeledContent(L10n.t("可用 VIP 账号总计", "有効なVIPアカウント総数"), value: "\(pool.total ?? 0)")
                    if let map = pool.platforms {
                        ForEach(map.keys.sorted(), id: \.self) { k in
                            LabeledContent(MusicPlatform.label(for: k), value: "\(map[k] ?? 0)")
                        }
                    }
                    if let scarcityList = pool.scarcity?.platforms, !scarcityList.isEmpty {
                        ForEach(scarcityList) { item in
                            HStack {
                                Text(item.name ?? MusicPlatform.label(for: item.platform))
                                    .font(.caption.weight(.medium))
                                Spacer()
                                if let badge = item.badge, !badge.isEmpty {
                                    Text(badge)
                                        .font(.caption2)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background((item.recommended == true || item.urgent == true ? Color.orange : Color.accentColor).opacity(0.16))
                                        .foregroundColor(item.recommended == true || item.urgent == true ? .orange : .accentColor)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }
            }

            if let h = myHealth {
                Section(L10n.t("我的贡献", "自分の貢献")) {
                    LabeledContent(L10n.t("活跃贡献账号", "有効な貢献アカウント"), value: "\(h.activeCount ?? 0) / \(h.totalAccounts ?? 0)")
                    LabeledContent(L10n.t("贡献天数", "貢献日数"), value: L10n.t("\(h.contributedDays ?? 0) 天", "\(h.contributedDays ?? 0) 日"))
                    if let totalContrib = h.totalContributions {
                        LabeledContent(L10n.t("累计贡献次数", "累計貢献回数"), value: "\(totalContrib)")
                    }
                    if let accounts = h.accounts, !accounts.isEmpty {
                        ForEach(accounts) { acc in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(acc.platformName ?? MusicPlatform.label(for: acc.platform)) · \(acc.accountLabel ?? acc.accountId)")
                                        .font(.subheadline.weight(.medium))
                                    if let lvl = acc.vipLevel, !lvl.isEmpty {
                                        Text(lvl)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                Spacer()
                                Text(acc.isActive == true ? L10n.t("在线", "有効") : (acc.status ?? L10n.t("离线", "無効")))
                                    .font(.caption2.bold())
                                    .foregroundColor(acc.isActive == true ? .green : .orange)
                            }
                        }
                    }
                }
            }

            Section {
                Text(L10n.t("无需扫码截图，点击下方按钮将直接拉起对应 App 完成授权并自动回传状态。", "QRスクショ不要で、下のボタンから各アプリを直接起動してログイン連携できます。"))
                    .font(.caption)
                    .foregroundColor(.secondary)

                oneTapButton(platform: "qqmusic", title: L10n.t("QQ 音乐 (QQ 一键授权)", "QQ音楽 (QQアプリでログイン)"), systemImage: "message.circle.fill", tint: .blue)
                oneTapButton(platform: "neteasemusic", title: L10n.t("网易云音乐 (一键跳转授权)", "網易雲音楽 (アプリでログイン)"), systemImage: "music.note.circle.fill", tint: .red)
                oneTapButton(platform: "kugou", title: L10n.t("酷狗音乐 (一键跳转授权)", "Kugou (アプリでログイン)"), systemImage: "headphones.circle.fill", tint: .cyan)
                oneTapButton(platform: "qqmusic_wx", title: L10n.t("QQ 音乐 (微信授权)", "QQ音楽 (WeChatでログイン)"), systemImage: "bubble.left.and.bubble.right.fill", tint: .green)

                if let qrStatusText = qrStatusText {
                    HStack(spacing: 8) {
                        if pollTask != nil {
                            ProgressView()
                        }
                        Text(qrStatusText)
                            .font(.caption)
                            .foregroundColor(.accentColor)
                    }
                }

                if let qrURL = extractedQrURL {
                    HStack {
                        Button(L10n.t("重新跳转授权", "もう一度アプリを開く")) {
                            if let plat = activeQrPlatform {
                                _ = openLoginViaAppScheme(platform: plat, qrURLString: qrURL)
                            }
                        }
                        .font(.caption)

                        if activeQrPlatform == "neteasemusic",
                           let scanURL = URL(string: "orpheus://scancode"),
                           UIApplication.shared.canOpenURL(scanURL) {
                            Spacer()
                            Button(L10n.t("打开扫一扫", "スキャナー起動")) {
                                UIApplication.shared.open(scanURL)
                            }
                            .font(.caption)
                        }

                        Spacer()

                        Button(L10n.t("复制授权链接", "リンクをコピー")) {
                            UIPasteboard.general.string = qrURL
                            statusMessage = L10n.t("已复制授权链接", "認証リンクをコピーしました")
                        }
                        .font(.caption)
                    }
                }

                if let imgB64 = activeQrSession?.qrImage, let uiImage = decodeBase64Image(imgB64) {
                    DisclosureGroup(L10n.t("查看二维码备用", "QRコードを表示 (予備)"), isExpanded: $showQrFallback) {
                        HStack {
                            Spacer()
                            Image(uiImage: uiImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 190, height: 190)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .font(.caption)
                }
            } header: {
                Text(L10n.t("一键跳转 App 授权共享 VIP", "アプリでワンタップログインしてVIP共有"))
            }

            Section {
                DisclosureGroup(L10n.t("手动粘贴 Cookie 共享", "Cookie手動入力で共有"), isExpanded: $showManualCookie) {
                    Picker(L10n.t("平台", "プラットフォーム"), selection: $selectedPlatform) {
                        Text(L10n.t("QQ音乐", "QQ音楽")).tag("qqmusic")
                        Text(L10n.t("网易云音乐", "網易雲音楽")).tag("neteasemusic")
                        Text(L10n.t("酷狗音乐", "Kugou")).tag("kugou")
                    }
                    TextField(L10n.t("粘贴平台 Cookie", "プラットフォームのCookieを貼り付け"), text: $cookieInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle(L10n.t("匿名贡献", "匿名で貢献"), isOn: $isAnonymous)
                    Button(L10n.t("提交 Cookie", "Cookieを送信")) {
                        Task {
                            do {
                                let res = try await APIClient.shared.shareCookie(
                                    platform: selectedPlatform,
                                    cookie: cookieInput,
                                    isAnonymous: isAnonymous
                                )
                                cookieInput = ""
                                statusMessage = res.message ?? L10n.t("提交成功", "送信しました")
                                await reloadAll()
                                await auth.refreshQuota()
                            } catch {
                                statusMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(cookieInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if let msg = statusMessage {
                Section {
                    Text(msg).font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .miniPlayerBottomInset()
        .navigationTitle(L10n.t("社区 VIP 共享池", "コミュニティVIP共有プール"))
        .refreshable {
            await reloadAll()
        }
        .task {
            await reloadAll()
        }
        .onDisappear {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    private func oneTapButton(platform: String, title: String, systemImage: String, tint: Color) -> some View {
        Button {
            startOneTapLogin(platform: platform)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundColor(tint)
                    .font(.title3)
                Text(title)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if isCreatingQr && activeQrPlatform == platform {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .disabled(isCreatingQr)
    }

    private func reloadAll() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            async let poolReq = APIClient.shared.communityPool()
            let loadedPool = try await poolReq
            pool = loadedPool
        } catch {
            loadError = error.localizedDescription
        }
        if auth.isAuthenticated {
            myHealth = try? await APIClient.shared.communityMyHealth()
        }
    }

    private func startOneTapLogin(platform: String) {
        pollTask?.cancel()
        pollTask = nil
        isCreatingQr = true
        activeQrPlatform = platform
        extractedQrURL = nil
        activeQrSession = nil
        qrStatusText = L10n.t("正在创建授权会话...", "認証セッションを作成中...")

        Task {
            defer { isCreatingQr = false }
            do {
                let session = try await APIClient.shared.createCommunityQr(platform: platform)
                activeQrSession = session
                guard !session.sessionId.isEmpty else {
                    qrStatusText = L10n.t("未获取到有效会话 ID", "有効なセッションIDを取得できませんでした")
                    return
                }

                if let b64 = session.qrImage, let payloadURL = extractQRCodePayload(fromBase64: b64) {
                    extractedQrURL = payloadURL
                    let opened = openLoginViaAppScheme(platform: platform, qrURLString: payloadURL)
                    if opened {
                        qrStatusText = L10n.t("已跳转授权页面，正在等待确认结果...", "アプリを起動しました。承認を待機中...")
                    } else {
                        showQrFallback = true
                        qrStatusText = L10n.t("未能自动拉起 App，请点击“复制授权链接”或使用二维码完成授权...", "自動起動できないため、リンクコピーまたはQRコードをご利用ください...")
                    }
                } else {
                    showQrFallback = true
                    qrStatusText = session.tip ?? L10n.t("请使用二维码或稍后重试，正在轮询结果...", "QRコードで確認してください。結果を待機中...")
                }

                startPolling(platform: platform, sessionId: session.sessionId)
            } catch {
                qrStatusText = L10n.t("发起失败: \(error.localizedDescription)", "開始に失敗しました: \(error.localizedDescription)")
            }
        }
    }

    private func startPolling(platform: String, sessionId: String) {
        pollTask?.cancel()
        pollTask = Task {
            for _ in 0..<90 {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                do {
                    let res = try await APIClient.shared.pollCommunityQr(platform: platform, sessionId: sessionId)
                    let st = res.status.lowercased()
                    if st == "success" || st == "confirmed" || st == "done" {
                        qrStatusText = res.message ?? L10n.t("授权贡献 VIP 成功！", "VIP共有アカウントの連携が完了しました！")
                        statusMessage = res.saved?.accountLabel.map { L10n.t("已绑定贡献账号: \($0)", "連携アカウント: \($0)") } ?? qrStatusText
                        pollTask = nil
                        await reloadAll()
                        await auth.refreshQuota()
                        await auth.refreshAuth()
                        return
                    } else if st == "expired" || st == "failed" || st == "rejected" || st == "timeout" || st == "used" || st == "canceled" || st == "cancelled" {
                        qrStatusText = res.message ?? L10n.t("授权已过期或已拒绝 (\(st))", "セッションが期限切れまたは拒否されました (\(st))")
                        pollTask = nil
                        return
                    } else if st == "scanned" {
                        qrStatusText = res.message ?? L10n.t("已确认打开，请在 App 内点击确认登录...", "読み取り済みです。アプリ内で承認してください...")
                    }
                } catch {
                    // Continue polling on transient network error
                }
            }
            qrStatusText = L10n.t("等待授权超时，请重新点击发起。", "タイムアウトしました。再度お試しください。")
            pollTask = nil
        }
    }

    private func decodeBase64Image(_ raw: String) -> UIImage? {
        let cleaned: String
        if let comma = raw.firstIndex(of: ",") {
            cleaned = String(raw[raw.index(after: comma)...])
        } else {
            cleaned = raw
        }
        guard let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return UIImage(data: data)
    }

    private func percentEncodeURIComponent(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func detectQR(in ciImage: CIImage) -> String? {
        guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else {
            return nil
        }
        let features = detector.features(in: ciImage)
        for feature in features {
            if let qr = feature as? CIQRCodeFeature,
               let msg = qr.messageString?.trimmingCharacters(in: .whitespacesAndNewlines),
               !msg.isEmpty {
                return msg
            }
        }
        return nil
    }

    private func extractQRCodePayload(fromBase64 raw: String) -> String? {
        let cleaned: String
        if let comma = raw.firstIndex(of: ",") {
            cleaned = String(raw[raw.index(after: comma)...])
        } else {
            cleaned = raw
        }
        guard let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else {
            return nil
        }

        if let uiImg = UIImage(data: data) {
            let canvasSize = CGSize(width: 600, height: 600)
            let padding: CGFloat = 48
            let renderer = UIGraphicsImageRenderer(size: canvasSize)
            let rendered = renderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: canvasSize))
                ctx.cgContext.interpolationQuality = .none
                uiImg.draw(in: CGRect(
                    x: padding,
                    y: padding,
                    width: canvasSize.width - padding * 2,
                    height: canvasSize.height - padding * 2
                ))
            }
            if let ci = CIImage(image: rendered),
               let payload = detectQR(in: ci) {
                return payload
            }
        }

        if let rawCI = CIImage(data: data),
           let payload = detectQR(in: rawCI) {
            return payload
        }
        return nil
    }

    @discardableResult
    private func openLoginViaAppScheme(platform: String, qrURLString: String) -> Bool {
        let lowerPlat = platform.lowercased()
        let encodedURL = percentEncodeURIComponent(qrURLString)

        var candidateURLs: [URL] = []

        if lowerPlat == "qqmusic" {
            let b64 = Data(qrURLString.utf8).base64EncodedString()
            let encB64 = percentEncodeURIComponent(b64)
            if let mqq = URL(string: "mqqapi://forward/url?url_prefix=\(encB64)&version=1&src_type=web"),
               UIApplication.shared.canOpenURL(mqq) {
                candidateURLs.append(mqq)
            }
            if let direct = URL(string: qrURLString) {
                candidateURLs.append(direct)
            }
        } else if lowerPlat == "neteasemusic" || lowerPlat == "netease" {
            let orpheusStr = "orpheus://openurl?url=\(encodedURL)"
            if let orpheus = URL(string: orpheusStr),
               UIApplication.shared.canOpenURL(orpheus) {
                candidateURLs.append(orpheus)
            }
            let encodedScheme = percentEncodeURIComponent(orpheusStr)
            if let universal = URL(string: "https://m.music.163.com/m/applink/?scheme=\(encodedScheme)") {
                candidateURLs.append(universal)
            }
            if let direct = URL(string: qrURLString) {
                candidateURLs.append(direct)
            }
        } else if lowerPlat == "qqmusic_wx" {
            if let wx = URL(string: "weixin://dl/scan"),
               UIApplication.shared.canOpenURL(wx) {
                candidateURLs.append(wx)
            }
            if let direct = URL(string: qrURLString) {
                candidateURLs.append(direct)
            }
        } else if lowerPlat == "kugou" {
            if let direct = URL(string: qrURLString) {
                candidateURLs.append(direct)
            }
            if let kg = URL(string: "kugouurl://"), UIApplication.shared.canOpenURL(kg) {
                candidateURLs.append(kg)
            }
        } else if let direct = URL(string: qrURLString) {
            candidateURLs.append(direct)
        }

        guard let target = candidateURLs.first else {
            return false
        }
        UIApplication.shared.open(target)
        return true
    }
}

struct AppUpdatesView: View {
    var isSheet: Bool = false

    @ObservedObject private var updateService = AppUpdateService.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section(L10n.t("版本状态", "バージョン状態")) {
                LabeledContent(L10n.t("当前版本", "現在のバージョン"), value: AppUpdateService.currentDisplayVersion)
                LabeledContent(
                    L10n.t("最新版本", "最新バージョン"),
                    value: updateService.latestRelease?.tagName ?? "-"
                )
                LabeledContent(
                    L10n.t("状态", "ステータス"),
                    value: updateService.hasUpdate
                        ? L10n.t("有新版本可用", "新しいバージョンがあります")
                        : L10n.t("当前已是最新版本", "最新バージョンを使用中です")
                )

                if updateService.hasUpdate,
                   let latest = updateService.latestRelease,
                   let downloadURL = latest.ipaDownloadURL {
                    Button {
                        openURL(downloadURL)
                    } label: {
                        Label(
                            L10n.t("下载最新 IPA / 前往发布页", "最新 IPA をダウンロード / リリースを開く"),
                            systemImage: "arrow.down.circle.fill"
                        )
                    }
                }

                Button {
                    Task { await updateService.checkForUpdates(force: true) }
                } label: {
                    HStack {
                        Label(L10n.t("检查更新", "アップデートを確認"), systemImage: "arrow.clockwise")
                        Spacer()
                        if updateService.isChecking {
                            ProgressView()
                        }
                    }
                }
                .disabled(updateService.isChecking)

                if let err = updateService.errorMessage, !err.isEmpty {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }

            Section(L10n.t("版本更新日志", "更新履歴")) {
                if updateService.releases.isEmpty && updateService.isChecking {
                    HStack {
                        Spacer()
                        ProgressView(L10n.t("正在获取更新日志...", "更新履歴を読み込み中..."))
                        Spacer()
                    }
                    .padding(.vertical, 12)
                } else if updateService.releases.isEmpty {
                    Text(L10n.t("暂无更新记录，可下拉刷新重试", "更新履歴がありません。下に引いて再読み込みしてください"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(Array(updateService.releases.enumerated()), id: \.element.id) { idx, release in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text(release.tagName)
                                    .font(.headline)
                                if idx == 0 {
                                    Text(L10n.t("最新", "最新"))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor)
                                        .clipShape(Capsule())
                                }
                                if AppUpdateService.normalizedVersionString(release.tagName) == AppUpdateService.normalizedVersionString(AppUpdateService.currentVersion) {
                                    Text(L10n.t("当前", "現在"))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.16))
                                        .clipShape(Capsule())
                                }
                                Spacer()
                                if let date = release.formattedPublishedDate {
                                    Text(date)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }

                            if let title = release.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !title.isEmpty,
                               title != release.tagName {
                                Text(title)
                                    .font(.subheadline.weight(.medium))
                            }

                            if let body = release.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
                                Text(body)
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            if let pageURL = URL(string: release.htmlUrl) {
                                Button {
                                    openURL(pageURL)
                                } label: {
                                    Text(L10n.t("在 GitHub 查看", "GitHub で見る"))
                                        .font(.caption.weight(.medium))
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .miniPlayerBottomInset()
        .navigationTitle(L10n.t("更新信息", "アップデート情報"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
            }
        }
        .refreshable {
            await updateService.checkForUpdates(force: true)
        }
        .task {
            await updateService.checkForUpdates(force: false)
        }
    }
}

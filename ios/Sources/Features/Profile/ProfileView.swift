import SwiftUI

struct ProfileView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var streamCache = AudioStreamCache.shared

    @State private var showAuthSheet = false
    @State private var profileBundle: UserProfileBundle?
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            List {
                accountHeaderSection

                if let quota = profileBundle?.quota ?? auth.quota {
                    Section(L10n.t("每日配额", "1日のクォータ")) {
                        LabeledContent(L10n.t("下载配额", "ダウンロード残り"), value: "\(quota.remaining ?? 0) / \(quota.limit ?? 0)")
                        if let playQ = quota.losslessPlayQuota {
                            if playQ.unlimited == true {
                                LabeledContent(L10n.t("无损播放", "ロスレス再生"), value: L10n.t("不限量", "無制限"))
                            } else {
                                LabeledContent(L10n.t("无损播放剩余", "ロスレス再生残り"), value: "\(playQ.remaining ?? 0) / \(playQ.limit ?? 0)")
                            }
                        }
                        if quota.isVipContributor == true {
                            Label(L10n.t("社区 VIP 贡献者", "コミュニティVIP貢献者"), systemImage: "crown.fill")
                                .foregroundColor(.orange)
                        }
                    }
                }

                if auth.isAuthenticated {
                    Section(L10n.t("云端功能", "クラウド機能")) {
                        NavigationLink {
                            UserInsightsView()
                        } label: {
                            Label(L10n.t("听歌数据报告", "再生レポート"), systemImage: "chart.bar.xaxis")
                        }
                        NavigationLink {
                            OpenSubsonicView()
                        } label: {
                            Label(L10n.t("OpenSubsonic 第三方接入", "OpenSubsonic 外部連携"), systemImage: "server.rack")
                        }
                        NavigationLink {
                            CommunityPoolView()
                        } label: {
                            Label(L10n.t("社区 VIP 共享池", "コミュニティVIP共有プール"), systemImage: "person.3.fill")
                        }
                    }
                }

                Section(L10n.t("音频与播放设置", "オーディオと再生設定")) {
                    Picker(L10n.t("默认播放音质", "デフォルト再生音質"), selection: $settings.preferredPlayQuality) {
                        ForEach(AudioQuality.selectablePlayQualities) { q in
                            Text(q.displayName).tag(q.rawValue)
                        }
                    }
                    Picker(L10n.t("默认下载音质", "デフォルト保存音質"), selection: $settings.preferredDownloadQuality) {
                        ForEach(AudioQuality.selectableDownloadQualities) { q in
                            Text(q.displayName).tag(q.rawValue)
                        }
                    }
                    Toggle(L10n.t("锁屏/蓝牙曲名显示歌词", "ロック画面・Bluetooth曲名に歌詞表示"), isOn: $settings.lockScreenLyricsEnabled)
                    Toggle(L10n.t("迷你播放器显示实时歌词", "ミニプレイヤーにリアルタイム歌詞表示"), isOn: $settings.miniPlayerLyricsEnabled)
                    Toggle(L10n.t("歌词显示译文/音译", "歌詞の翻訳・ルビを表示"), isOn: $settings.showTranslatedLyrics)
                    Toggle(L10n.t("同步云端播放状态", "クラウド再生状態を同期"), isOn: $settings.autoSyncPlaybackState)
                    Toggle(L10n.t("提前缓冲与预加载下一首", "再生中の先読みバッファと次曲プリロード"), isOn: $settings.aggressivePrebufferEnabled)
                }

                Section(L10n.t("界面语言", "言語設定")) {
                    Picker(L10n.t("语言", "言語"), selection: $settings.appLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                }

                Section(L10n.t("服务器与存储", "サーバーとストレージ")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("后端接口地址", "バックエンドAPI URL"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("https://dl.74520.xyz", text: $settings.baseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }
                    Button(L10n.t("恢复默认地址 (dl.74520.xyz)", "デフォルトURLに戻す (dl.74520.xyz)")) {
                        settings.resetBaseURL()
                    }
                    Button(L10n.t("刷新服务器状态与凭证", "サーバーステータスとトークンを更新")) {
                        Task {
                            await auth.bootstrap()
                            statusMessage = L10n.t("已刷新", "更新しました")
                        }
                    }
                    LabeledContent(L10n.t("流媒体音频缓存", "ストリームキャッシュ"), value: streamCache.formattedCacheSize)
                    Button(L10n.t("清空流媒体缓存", "ストリームキャッシュを消去"), role: .destructive) {
                        streamCache.clearCache()
                        statusMessage = L10n.t("已清空流媒体缓存", "ストリームキャッシュを消去しました")
                    }
                }

                if let statusMessage = statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section(L10n.t("关于", "アプリ情報")) {
                    LabeledContent(L10n.t("版本", "バージョン"), value: "1.0.1 (46)")
                }

                if auth.isAuthenticated {
                    Section {
                        Button(L10n.t("退出登录", "ログアウト"), role: .destructive) {
                            Task {
                                await auth.logout()
                                profileBundle = nil
                            }
                        }
                    }
                }

                Color.clear.frame(height: 70).listRowSeparator(.hidden)
            }
            .navigationTitle(L10n.t("我的", "マイページ"))
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
            .refreshable {
                await auth.refreshAuth()
                if auth.isAuthenticated {
                    profileBundle = try? await APIClient.shared.userProfile()
                }
            }
            .task {
                streamCache.refreshCacheSize()
                if auth.isAuthenticated {
                    profileBundle = try? await APIClient.shared.userProfile()
                }
            }
        }
    }

    private var accountHeaderSection: some View {
        Section {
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
                .padding(.vertical, 4)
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
                            Text(L10n.t("支持本地账号、GitHub、LinuxDo 登录", "ローカルアカウント、GitHub、LinuxDo に対応"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct UserInsightsView: View {
    @State private var insights: UserInsightsData?
    @State private var range = "30d"
    @State private var isLoading = false

    var body: some View {
        List {
            Picker(L10n.t("时间范围", "期間"), selection: $range) {
                Text(L10n.t("7天", "7日")).tag("7d")
                Text(L10n.t("30天", "30日")).tag("30d")
                Text(L10n.t("全部", "全期間")).tag("all")
            }
            .pickerStyle(.segmented)
            .onChange(of: range) { _ in
                Task { await load() }
            }

            if let data = insights {
                Section(L10n.t("总览", "概要")) {
                    LabeledContent(L10n.t("累计播放", "累計再生"), value: L10n.t("\(data.totalPlays ?? 0) 次", "\(data.totalPlays ?? 0) 回"))
                    LabeledContent(L10n.t("不同曲目", "ユニーク曲数"), value: L10n.t("\(data.uniqueTracksPlayed ?? 0) 首", "\(data.uniqueTracksPlayed ?? 0) 曲"))
                    LabeledContent(L10n.t("累计下载", "累計ダウンロード"), value: L10n.t("\(data.totalDownloads ?? 0) 次", "\(data.totalDownloads ?? 0) 回"))
                    if let ratio = data.losslessRatio {
                        LabeledContent(L10n.t("无损占比", "ロスレス比率"), value: String(format: "%.1f%%", ratio * 100))
                    }
                }

                if let artists = data.topArtists, !artists.isEmpty {
                    Section(L10n.t("常听歌手", "よく聴くアーティスト")) {
                        ForEach(artists.prefix(10)) { item in
                            HStack {
                                ArtworkImage(urlString: item.cover, size: 40, cornerRadius: 20)
                                Text(item.artist)
                                Spacer()
                                Text(L10n.t("\(item.playCount ?? 0) 次", "\(item.playCount ?? 0) 回"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            } else if isLoading {
                ProgressView()
            }
        }
        .navigationTitle(L10n.t("听歌数据", "再生レポート"))
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        insights = try? await APIClient.shared.userInsights(range: range)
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
        .navigationTitle("OpenSubsonic")
        .task {
            isLoading = true
            defer { isLoading = false }
            tokenData = try? await APIClient.shared.subsonicToken()
        }
    }
}

struct CommunityPoolView: View {
    @State private var pool: CommunityPoolData?
    @State private var myHealth: MyContributionHealthData?
    @State private var selectedPlatform = "qqmusic"
    @State private var cookieInput = ""
    @State private var isAnonymous = false
    @State private var statusMessage: String?

    var body: some View {
        List {
            if let pool = pool {
                Section(L10n.t("共享池概况", "共有プールの状況")) {
                    LabeledContent(L10n.t("可用 VIP 账号总计", "有効なVIPアカウント総数"), value: "\(pool.total ?? 0)")
                    if let map = pool.platforms {
                        ForEach(map.keys.sorted(), id: \.self) { k in
                            LabeledContent(MusicPlatform.label(for: k), value: "\(map[k] ?? 0)")
                        }
                    }
                }
            }

            if let h = myHealth {
                Section(L10n.t("我的贡献", "自分の貢献")) {
                    LabeledContent(L10n.t("活跃贡献账号", "有効な貢献アカウント"), value: "\(h.activeCount ?? 0) / \(h.totalAccounts ?? 0)")
                    LabeledContent(L10n.t("贡献天数", "貢献日数"), value: L10n.t("\(h.contributedDays ?? 0) 天", "\(h.contributedDays ?? 0) 日"))
                }
            }

            Section(L10n.t("分享 Cookie 贡献池", "Cookieを共有して貢献")) {
                Picker(L10n.t("平台", "プラットフォーム"), selection: $selectedPlatform) {
                    Text(L10n.t("QQ音乐", "QQ音楽")).tag("qqmusic")
                    Text(L10n.t("网易云音乐", "網易雲音楽")).tag("netease")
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
                            myHealth = try? await APIClient.shared.communityMyHealth()
                            pool = try? await APIClient.shared.communityPool()
                        } catch {
                            statusMessage = error.localizedDescription
                        }
                    }
                }
                .disabled(cookieInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let msg = statusMessage {
                Text(msg).font(.caption).foregroundColor(.secondary)
            }
        }
        .navigationTitle(L10n.t("社区 VIP 共享池", "コミュニティVIP共有プール"))
        .task {
            pool = try? await APIClient.shared.communityPool()
            myHealth = try? await APIClient.shared.communityMyHealth()
        }
    }
}

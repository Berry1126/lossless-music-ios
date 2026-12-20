import SwiftUI
import CoreImage
import Photos
import UIKit

private struct ProfileIndexedTrack: Identifiable {
    let id: String
    let index: Int
    let track: TrackDto
}

private func makeProfileIndexedTracks(_ tracks: [TrackDto]) -> [ProfileIndexedTrack] {
    var counts: [String: Int] = [:]
    counts.reserveCapacity(tracks.count)
    return tracks.enumerated().map { idx, track in
        let base = track.id
        let occ = counts[base, default: 0]
        counts[base] = occ + 1
        return ProfileIndexedTrack(id: "\(base)#\(occ)", index: idx, track: track)
    }
}

private func isProfileCancellationError(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let urlError = error as? URLError, urlError.code == .cancelled { return true }
    return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
}

private func decodeProfileBase64Data(_ raw: String) -> Data? {
    let cleaned: String
    if let comma = raw.firstIndex(of: ",") {
        cleaned = String(raw[raw.index(after: comma)...])
    } else {
        cleaned = raw
    }
    return Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters)
}

private func renderPaddedProfileQRImage(from uiImg: UIImage) -> UIImage {
    let canvasSize = CGSize(width: 600, height: 600)
    let padding: CGFloat = 48
    let renderer = UIGraphicsImageRenderer(size: canvasSize)
    return renderer.image { ctx in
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
}

private func detectProfileQRPayload(in ciImage: CIImage) -> String? {
    guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else {
        return nil
    }
    for feature in detector.features(in: ciImage) {
        if let qr = feature as? CIQRCodeFeature,
           let msg = qr.messageString?.trimmingCharacters(in: .whitespacesAndNewlines),
           !msg.isEmpty {
            return msg
        }
    }
    return nil
}

private func extractProfileQRPayload(from data: Data) -> String? {
    if let uiImg = UIImage(data: data) {
        let rendered = renderPaddedProfileQRImage(from: uiImg)
        if let ci = CIImage(image: rendered),
           let payload = detectProfileQRPayload(in: ci) {
            return payload
        }
    }
    if let rawCI = CIImage(data: data),
       let payload = detectProfileQRPayload(in: rawCI) {
        return payload
    }
    return nil
}

struct ProfileView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var settings: AppSettings

    @State private var showAuthSheet = false
    @State private var profileBundle: UserProfileBundle?
    @State private var statusMessage: String?
    @State private var didLoadInitialProfile = false
    @State private var profileLoadTask: Task<Void, Never>?
    @State private var profileRequestId = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    accountHeaderCard

                    if let quota = profileBundle?.quota ?? auth.quota {
                        dailyQuotaCard(quota: quota)
                    }

                    if auth.isAuthenticated {
                        settingsCard(title: L10n.t("云端功能", "クラウド機能")) {
                            NavigationLink {
                                UserInsightsView()
                            } label: {
                                settingsNavRow(
                                    title: L10n.t("听歌数据报告", "再生レポート"),
                                    systemImage: "chart.bar.xaxis",
                                    iconTint: .accentColor
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().padding(.leading, 56)

                            NavigationLink {
                                OpenSubsonicView()
                            } label: {
                                settingsNavRow(
                                    title: L10n.t("OpenSubsonic 第三方接入", "OpenSubsonic 外部連携"),
                                    systemImage: "server.rack",
                                    iconTint: .teal
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().padding(.leading, 56)

                            NavigationLink {
                                CommunityPoolView()
                            } label: {
                                settingsNavRow(
                                    title: L10n.t("社区 VIP 共享池", "コミュニティVIP共有プール"),
                                    systemImage: "person.3.fill",
                                    iconTint: .orange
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
                        cardPickerRow(
                            label: L10n.t("默认搜索平台", "デフォルト検索プラットフォーム"),
                            selection: $settings.defaultSearchPlatform
                        ) {
                            ForEach(MusicPlatform.allCases) { plat in
                                Text(plat.displayName).tag(plat)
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
                        HStack(spacing: 12) {
                            profileIconBadge(systemImage: "info.circle.fill", tint: .secondary)
                            Text(L10n.t("版本", "バージョン"))
                                .foregroundColor(.primary)
                            Spacer()
                            Text(AppUpdateService.currentDisplayVersion)
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(minHeight: 46)
                        Divider().padding(.leading, 56)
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
                                profileLoadTask?.cancel()
                                profileLoadTask = nil
                                profileRequestId += 1
                                profileBundle = nil
                                Task {
                                    await auth.logout()
                                    profileBundle = nil
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Spacer()
                                    Image(systemName: "rectangle.portrait.and.arrow.right")
                                        .font(.subheadline.weight(.semibold))
                                    Text(L10n.t("退出登录", "ログアウト"))
                                        .font(.body.weight(.medium))
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                                .frame(minHeight: 46)
                                .contentShape(Rectangle())
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
            .miniPlayerBottomInset()
            .background(Color(.systemGroupedBackground))
            .navigationTitle(L10n.t("我的", "マイページ"))
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
            .refreshable {
                profileLoadTask?.cancel()
                profileLoadTask = nil
                AudioStreamCache.shared.refreshCacheSize()
                await auth.refreshAuth()
                if auth.isAuthenticated {
                    await loadProfile()
                } else {
                    profileRequestId += 1
                    profileBundle = nil
                }
            }
            .onChange(of: auth.isAuthenticated) { authenticated in
                if authenticated {
                    startProfileLoad()
                } else {
                    profileLoadTask?.cancel()
                    profileLoadTask = nil
                    profileRequestId += 1
                    profileBundle = nil
                }
            }
            .onDisappear {
                profileLoadTask?.cancel()
                profileLoadTask = nil
            }
            .task {
                guard !didLoadInitialProfile else { return }
                didLoadInitialProfile = true
                AudioStreamCache.shared.refreshCacheSize()
                if auth.isAuthenticated {
                    await loadProfile()
                } else if !auth.isLoading {
                    await auth.refreshAuth()
                    if auth.isAuthenticated {
                        await loadProfile()
                    }
                }
            }
        }
    }

    private func startProfileLoad() {
        profileLoadTask?.cancel()
        profileLoadTask = Task {
            await loadProfile()
        }
    }

    private func loadProfile() async {
        profileRequestId += 1
        let reqId = profileRequestId
        do {
            let bundle = try await APIClient.shared.userProfile()
            guard !Task.isCancelled, reqId == profileRequestId, auth.isAuthenticated else { return }
            profileBundle = bundle
        } catch {
            // Keep existing profile bundle on transient/cancelled error
        }
    }

    private func settingsCard<Content: View>(
        title: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = title, !title.isEmpty {
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 16)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
            )
        }
    }

    private func profileIconBadge(systemImage: String, tint: Color) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(tint)
            .frame(width: 28, height: 28)
            .background(tint.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func dailyQuotaCard(quota: QuotaDto) -> some View {
        let dlLimit = max(0, quota.limit ?? 0)
        let dlRemaining = max(0, min(dlLimit, quota.remaining ?? 0))
        let dlFraction = dlLimit > 0 ? Double(dlRemaining) / Double(dlLimit) : 0
        let dlTint: Color = (dlLimit > 0 && dlFraction < 0.2) ? .orange : .accentColor

        return settingsCard(title: L10n.t("每日配额", "1日のクォータ")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.subheadline)
                        .foregroundColor(dlTint)
                    Text(L10n.t("下载配额", "ダウンロード残り"))
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text("\(quota.remaining ?? 0) / \(quota.limit ?? 0)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(dlTint)
                        .monospacedDigit()
                }
                if dlLimit > 0 {
                    ProgressView(value: Double(dlRemaining), total: Double(dlLimit))
                        .tint(dlTint)
                        .scaleEffect(x: 1, y: 1.25, anchor: .center)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if let playQ = quota.losslessPlayQuota {
                Divider().padding(.leading, 16)
                if playQ.unlimited == true {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.subheadline)
                            .foregroundColor(.purple)
                        Text(L10n.t("无损播放", "ロスレス再生"))
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.primary)
                        Spacer()
                        Text(L10n.t("不限量", "無制限"))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.purple)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.purple.opacity(0.15))
                            .clipShape(Capsule())
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                } else {
                    let playLimit = max(0, playQ.limit ?? 0)
                    let playRemaining = max(0, min(playLimit, playQ.remaining ?? 0))
                    let playFraction = playLimit > 0 ? Double(playRemaining) / Double(playLimit) : 0
                    let playTint: Color = (playLimit > 0 && playFraction < 0.2) ? .orange : .purple
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "waveform")
                                .font(.subheadline)
                                .foregroundColor(playTint)
                            Text(L10n.t("无损播放剩余", "ロスレス再生残り"))
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Text("\(playQ.remaining ?? 0) / \(playQ.limit ?? 0)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(playTint)
                                .monospacedDigit()
                        }
                        if playLimit > 0 {
                            ProgressView(value: Double(playRemaining), total: Double(playLimit))
                                .tint(playTint)
                                .scaleEffect(x: 1, y: 1.25, anchor: .center)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }

            if quota.isVipContributor == true {
                Divider().padding(.leading, 16)
                HStack(spacing: 10) {
                    profileIconBadge(systemImage: "crown.fill", tint: .orange)
                    Text(L10n.t("社区 VIP 贡献者", "コミュニティVIP貢献者"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.orange)
                    Spacer()
                    Text(L10n.t("已激活", "有効"))
                        .font(.caption2.bold())
                        .foregroundColor(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.15))
                        .clipShape(Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    private func cardValueRow(label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
    }

    private func cardToggleRow(label: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(label)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .tint(.accentColor)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 46)
    }

    private func cardPickerRow<SelectionValue: Hashable, Content: View>(
        label: String,
        selection: Binding<SelectionValue>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 6)
            Picker(label, selection: selection, content: content)
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 46)
    }

    private func settingsNavRow(title: String, systemImage: String, iconTint: Color = .accentColor) -> some View {
        HStack(spacing: 12) {
            profileIconBadge(systemImage: systemImage, tint: iconTint)
            Text(title)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(Color(.tertiaryLabel))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }

    private var accountHeaderCard: some View {
        let isVip = (profileBundle?.quota ?? auth.quota)?.isVipContributor == true
        return settingsCard {
            if let user = auth.user {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: isVip
                                        ? [.orange, .yellow, .orange.opacity(0.7)]
                                        : [.accentColor, .purple],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 2.5
                            )
                            .frame(width: 66, height: 66)
                        ArtworkImage(urlString: user.avatar, size: 58, cornerRadius: 29)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(user.displayName)
                                .font(.title3.bold())
                                .lineLimit(1)
                            if isVip {
                                Image(systemName: "crown.fill")
                                    .font(.caption)
                                    .foregroundColor(.orange)
                            }
                        }
                        if let uname = user.username, !uname.isEmpty, uname != user.displayName {
                            Text("@\(uname)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        HStack(spacing: 6) {
                            if let p = user.provider {
                                PlatformBadge(platform: p)
                            }
                            if let lvl = user.trustLevel {
                                Text("TL\(lvl)")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.16))
                                    .foregroundColor(.accentColor)
                                    .clipShape(Capsule())
                            }
                            if isVip {
                                Text(L10n.t("VIP 贡献者", "VIP 貢献者"))
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.16))
                                    .foregroundColor(.orange)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            } else {
                Button {
                    showAuthSheet = true
                } label: {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [.accentColor.opacity(0.28), .purple.opacity(0.20)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 54, height: 54)
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.title2.weight(.semibold))
                                .foregroundColor(.accentColor)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.t("登录 / 注册账号", "ログイン / 新規登録"))
                                .font(.headline)
                                .foregroundColor(.primary)
                            Text(L10n.t("支持本地账号、GitHub、LinuxDo", "ローカル、GitHub、LinuxDo に対応"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Text(L10n.t("登录", "開始"))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.accentColor)
                            .clipShape(Capsule())
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct ProfileCacheSectionCard: View {
    @ObservedObject private var streamCache = AudioStreamCache.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var sliderValue: Double = 1
    let onCleared: () -> Void

    private func sliderStep(from limitGB: Int) -> Double {
        limitGB <= 0 ? 11.0 : Double(min(10, max(1, limitGB)))
    }

    private func limitLabel(for step: Int) -> String {
        step >= 11 ? L10n.t("无限制", "無制限") : "\(step) GB"
    }

    private func commitLimit() {
        let step = Int(sliderValue.rounded())
        let targetGB = step >= 11 ? 0 : min(10, max(1, step))
        if settings.streamCacheLimitGB != targetGB {
            settings.streamCacheLimitGB = targetGB
        }
    }

    var body: some View {
        let displayStep = Int(sliderValue.rounded())
        let isUnlimited = displayStep >= 11
        let limitBytes = Double(displayStep) * 1_073_741_824.0
        let usedBytes = Double(max(0, streamCache.totalCacheBytes))
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("存储与缓存", "ストレージとキャッシュ"))
                .font(.footnote.weight(.medium))
                .foregroundColor(.secondary)
                .padding(.horizontal, 16)

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.blue)
                            .frame(width: 28, height: 28)
                            .background(Color.blue.opacity(0.15))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        Text(L10n.t("流媒体音频缓存", "ストリームキャッシュ"))
                            .foregroundColor(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Text("\(streamCache.formattedCacheSize) / \(limitLabel(for: displayStep))")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                    if !isUnlimited && limitBytes > 0 {
                        ProgressView(value: min(usedBytes, limitBytes), total: limitBytes)
                            .tint(usedBytes / limitBytes > 0.85 ? .orange : .blue)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 46)

                Divider().padding(.leading, 16)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.t("缓存容量上限", "キャッシュ上限"))
                            .foregroundColor(.primary)
                        Spacer()
                        Text(limitLabel(for: displayStep))
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.accentColor)
                            .monospacedDigit()
                    }
                    Slider(
                        value: $sliderValue,
                        in: 1...11,
                        step: 1,
                        onEditingChanged: { editing in
                            if !editing {
                                commitLimit()
                            }
                        }
                    )
                    .tint(.accentColor)
                    HStack {
                        Text("1 GB")
                        Spacer()
                        Text("5 GB")
                        Spacer()
                        Text("10 GB")
                        Spacer()
                        Text(L10n.t("无限制", "無制限"))
                    }
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().padding(.leading, 16)

                Button(role: .destructive) {
                    streamCache.clearCache()
                    onCleared()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "trash")
                            .font(.subheadline.weight(.semibold))
                        Text(L10n.t("清空流媒体缓存", "ストリームキャッシュを消去"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
            )
        }
        .onAppear {
            sliderValue = sliderStep(from: settings.streamCacheLimitGB)
        }
        .onChange(of: settings.streamCacheLimitGB) { newVal in
            let expected = sliderStep(from: newVal)
            if abs(sliderValue - expected) > 0.1 {
                sliderValue = expected
            }
        }
    }
}

private struct ProfileUpdatesNavRow: View {
    @ObservedObject private var updateService = AppUpdateService.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.green)
                .frame(width: 28, height: 28)
                .background(Color.green.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(L10n.t("更新信息与日志", "アップデート情報"))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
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
                    .monospacedDigit()
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(Color(.tertiaryLabel))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }
}

struct UserInsightsView: View {
    @State private var insights: UserInsightsData?
    @State private var range = "30d"
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loadTask: Task<Void, Never>?
    @State private var loadRequestId = 0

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
                    startLoad()
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if let errorMessage = errorMessage {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundColor(.red)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(L10n.t("重试", "再試行")) {
                                startLoad()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } else if let data = insights {
                Section {
                    VStack(spacing: 10) {
                        let gridCols = [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ]
                        LazyVGrid(columns: gridCols, spacing: 10) {
                            insightMetricCard(
                                title: L10n.t("累计播放", "累計再生"),
                                value: "\(data.totalPlays ?? 0)",
                                unit: L10n.t("次", "回"),
                                systemImage: "play.circle.fill",
                                tint: .accentColor
                            )
                            insightMetricCard(
                                title: L10n.t("不同曲目", "ユニーク曲数"),
                                value: "\(data.uniqueTracksPlayed ?? 0)",
                                unit: L10n.t("首", "曲"),
                                systemImage: "music.note.list",
                                tint: .purple
                            )
                            insightMetricCard(
                                title: L10n.t("累计下载", "累計保存"),
                                value: "\(data.totalDownloads ?? 0)",
                                unit: L10n.t("次", "回"),
                                systemImage: "arrow.down.circle.fill",
                                tint: .blue
                            )
                            insightMetricCard(
                                title: L10n.t("预估时长", "推定再生時間"),
                                value: data.estimatedHours.map { String(format: "%.1f", $0) } ?? "-",
                                unit: "h",
                                systemImage: "clock.fill",
                                tint: .orange
                            )
                        }

                        if data.losslessRatio != nil || data.favoritesCount != nil || data.playlistsCount != nil {
                            HStack(spacing: 8) {
                                if let ratio = data.losslessRatio {
                                    insightStatPill(
                                        label: L10n.t("无损占比", "ロスレス"),
                                        value: String(format: "%.1f%%", ratio * 100),
                                        tint: .green
                                    )
                                }
                                if let favs = data.favoritesCount {
                                    insightStatPill(
                                        label: L10n.t("收藏", "お気に入り"),
                                        value: L10n.t("\(favs) 首", "\(favs) 曲"),
                                        tint: .pink
                                    )
                                }
                                if let pls = data.playlistsCount {
                                    insightStatPill(
                                        label: L10n.t("歌单", "リスト"),
                                        value: "\(pls)",
                                        tint: .teal
                                    )
                                }
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
                } header: {
                    Text(L10n.t("总览", "概要"))
                }

                if let artists = data.topArtists, !artists.isEmpty {
                    Section(L10n.t("常听歌手", "よく聴くアーティスト")) {
                        ForEach(Array(artists.prefix(10).enumerated()), id: \.offset) { idx, item in
                            HStack(spacing: 12) {
                                Text("\(idx + 1)")
                                    .font(.caption.monospacedDigit().bold())
                                    .foregroundColor(idx < 3 ? .white : .secondary)
                                    .frame(width: 22, height: 22)
                                    .background(idx == 0 ? Color.orange : (idx == 1 ? Color.accentColor : (idx == 2 ? Color.purple : Color.secondary.opacity(0.14))))
                                    .clipShape(Circle())
                                ArtworkImage(urlString: item.cover, size: 40, cornerRadius: 20)
                                Text(item.artist)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Spacer()
                                Text(L10n.t("\(item.playCount ?? 0) 次", "\(item.playCount ?? 0) 回"))
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.secondary)
                                    .monospacedDigit()
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                if let tracks = data.topTracks, !tracks.isEmpty {
                    let rows = makeProfileIndexedTracks(Array(tracks.prefix(15)))
                    Section(L10n.t("常听曲目", "よく聴く楽曲")) {
                        ForEach(rows) { item in
                            TrackRowView(
                                track: item.track,
                                index: item.index,
                                onTap: { AudioPlayerManager.shared.play(track: item.track, in: tracks) }
                            )
                        }
                    }
                }

                if let breakdown = data.platformBreakdown, !breakdown.isEmpty {
                    Section(L10n.t("平台分布", "プラットフォーム内訳")) {
                        ForEach(Array(breakdown.enumerated()), id: \.offset) { _, item in
                            let share = item.share.map { min(1.0, max(0.0, $0)) }
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(MusicPlatform.label(for: item.platform))
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    if let share = share {
                                        Text(String(format: "%.0f%%", share * 100))
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.accentColor)
                                            .monospacedDigit()
                                    }
                                    Text(L10n.t("播放 \(item.plays ?? 0) · 下载 \(item.downloads ?? 0)", "再生 \(item.plays ?? 0) · 保存 \(item.downloads ?? 0)"))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .monospacedDigit()
                                }
                                if let share = share {
                                    ProgressView(value: share)
                                        .tint(.accentColor)
                                }
                            }
                            .padding(.vertical, 3)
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
            loadTask?.cancel()
            loadTask = nil
            await load()
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
            isLoading = false
        }
        .task { await load() }
    }

    private func insightMetricCard(
        title: String,
        value: String,
        unit: String,
        systemImage: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(tint)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.title2.bold())
                    .foregroundColor(.primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(unit)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
        )
    }

    private func insightStatPill(label: String, value: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.bold())
                .foregroundColor(tint)
                .monospacedDigit()
                .lineLimit(1)
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(tint.opacity(0.22), lineWidth: 0.75)
        )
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
        let targetRange = range
        isLoading = true
        errorMessage = nil
        defer {
            if reqId == loadRequestId {
                isLoading = false
            }
        }
        do {
            let loaded = try await APIClient.shared.userInsights(range: targetRange)
            guard !Task.isCancelled, reqId == loadRequestId else { return }
            insights = loaded
        } catch {
            guard !Task.isCancelled, reqId == loadRequestId, !isProfileCancellationError(error) else { return }
            errorMessage = error.localizedDescription
        }
    }
}

struct OpenSubsonicView: View {
    @State private var tokenData: SubsonicTokenData?
    @State private var isLoading = false
    @State private var isMutating = false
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
                        guard !isMutating else { return }
                        isMutating = true
                        Task {
                            defer { isMutating = false }
                            do {
                                tokenData = try await APIClient.shared.rotateSubsonicToken()
                                message = L10n.t("OpenSubsonic 专属凭据已轮换", "OpenSubsonic トークンを更新しました")
                            } catch {
                                message = error.localizedDescription
                            }
                        }
                    }
                    .disabled(isMutating)
                    Button(L10n.t("吊销 Token", "トークンを失効させる"), role: .destructive) {
                        guard !isMutating else { return }
                        isMutating = true
                        Task {
                            defer { isMutating = false }
                            do {
                                _ = try await APIClient.shared.revokeSubsonicToken()
                                tokenData = try? await APIClient.shared.subsonicToken()
                                message = L10n.t("已吊销", "失効しました")
                            } catch {
                                message = error.localizedDescription
                            }
                        }
                    }
                    .disabled(isMutating)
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

private final class CommunityNoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private enum AppLoginLaunchResult {
    case directNativeConfirm(appName: String)
    case savedToPhotosAndOpenedScanner(appName: String)
    case openedScannerOnly(appName: String)
    case fallbackOnly
}

struct CommunityPoolView: View {
    @EnvironmentObject private var auth: AuthStore

    @State private var pool: CommunityPoolData?
    @State private var myHealth: MyContributionHealthData?
    @State private var isLoading = false
    @State private var loadError: String?

    @State private var activeQrSession: QrCreateData?
    @State private var activeQrUIImage: UIImage?
    @State private var activeQrPlatform: String?
    @State private var extractedQrURL: String?
    @State private var qrStatusText: String?
    @State private var isCreatingQr = false
    @State private var showQrFallback = false
    @State private var isViewVisible = false
    @State private var qrLaunchTask: Task<Void, Never>?
    @State private var pollTask: Task<Void, Never>?
    @State private var activePollToken: UUID?
    @State private var reloadRequestId = 0

    @State private var showManualCookie = false
    @State private var selectedPlatform = "qqmusic"
    @State private var cookieInput = ""
    @State private var isAnonymous = false
    @State private var isSubmittingCookie = false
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
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center, spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [.accentColor.opacity(0.28), .purple.opacity(0.22)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 48, height: 48)
                                Image(systemName: "person.3.fill")
                                    .font(.headline)
                                    .foregroundColor(.accentColor)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.t("可用 VIP 账号总计", "有効なVIPアカウント総数"))
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.secondary)
                                Text("\(pool.total ?? 0)")
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                    .foregroundColor(.primary)
                                    .monospacedDigit()
                            }
                            Spacer()
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 7, height: 7)
                                Text(L10n.t("在线", "稼働中"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.green)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.14))
                            .clipShape(Capsule())
                        }

                        if let map = pool.platforms, !map.isEmpty {
                            HStack(spacing: 8) {
                                ForEach(map.keys.sorted(), id: \.self) { k in
                                    VStack(spacing: 2) {
                                        Text("\(map[k] ?? 0)")
                                            .font(.headline.bold())
                                            .foregroundColor(.primary)
                                            .monospacedDigit()
                                        Text(MusicPlatform.label(for: k))
                                            .font(.caption2.weight(.medium))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .padding(.horizontal, 6)
                                    .background(Color.primary.opacity(0.05))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }

                        if let scarcityList = pool.scarcity?.platforms, !scarcityList.isEmpty {
                            VStack(spacing: 6) {
                                ForEach(scarcityList) { item in
                                    let isUrgent = item.recommended == true || item.urgent == true
                                    HStack(spacing: 8) {
                                        Image(systemName: isUrgent ? "bolt.fill" : "sparkles")
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(isUrgent ? .orange : .accentColor)
                                        Text(item.name ?? MusicPlatform.label(for: item.platform))
                                            .font(.caption.weight(.medium))
                                            .foregroundColor(.primary)
                                        Spacer()
                                        if let badge = item.badge, !badge.isEmpty {
                                            Text(badge)
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background((isUrgent ? Color.orange : Color.accentColor).opacity(0.16))
                                                .foregroundColor(isUrgent ? .orange : .accentColor)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background((isUrgent ? Color.orange : Color.accentColor).opacity(0.08))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }

            if let h = myHealth {
                Section(L10n.t("我的贡献", "自分の貢献")) {
                    HStack(spacing: 8) {
                        contributionPill(
                            label: L10n.t("活跃账号", "有効アカウント"),
                            value: "\(h.activeCount ?? 0)/\(h.totalAccounts ?? 0)",
                            tint: .green
                        )
                        contributionPill(
                            label: L10n.t("贡献天数", "貢献日数"),
                            value: L10n.t("\(h.contributedDays ?? 0)天", "\(h.contributedDays ?? 0)日"),
                            tint: .orange
                        )
                        if let totalContrib = h.totalContributions {
                            contributionPill(
                                label: L10n.t("累计贡献", "累計貢献"),
                                value: "\(totalContrib)",
                                tint: .accentColor
                            )
                        }
                    }
                    .padding(.vertical, 4)
                    if let accounts = h.accounts, !accounts.isEmpty {
                        ForEach(accounts) { acc in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(acc.platformName ?? MusicPlatform.label(for: acc.platform)) · \(acc.accountLabel ?? acc.accountId)")
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    if let lvl = acc.vipLevel, !lvl.isEmpty {
                                        Text(lvl)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                Spacer()
                                let active = acc.isActive == true
                                Text(active ? L10n.t("在线", "有効") : (acc.status ?? L10n.t("离线", "無効")))
                                    .font(.caption2.bold())
                                    .foregroundColor(active ? .green : .orange)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background((active ? Color.green : Color.orange).opacity(0.15))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }

            Section {
                Text(L10n.t("QQ 与酷狗支持直接拉起原生确认登录页；网易云与微信因官方防钓鱼限制，将自动保存高清二维码到相册并打开扫一扫（选相册识别即可）。", "QQとKugouはアプリのネイティブ確認画面を直接起動します。網易雲とWeChatは公式仕様により、QR画像を写真に自動保存してスキャナーを起動します（アルバムから選択して承認）。"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 2)

                oneTapButton(
                    platform: "qqmusic",
                    title: L10n.t("QQ 音乐", "QQ音楽"),
                    subtitle: L10n.t("原生确认", "ネイティブ確認"),
                    systemImage: "message.circle.fill",
                    tint: .blue
                )
                oneTapButton(
                    platform: "neteasemusic",
                    title: L10n.t("网易云音乐", "網易雲音楽"),
                    subtitle: L10n.t("保存二维码+扫一扫", "QR自動保存+スキャン"),
                    systemImage: "record.circle.fill",
                    tint: .red
                )
                oneTapButton(
                    platform: "kugou",
                    title: L10n.t("酷狗音乐", "Kugou"),
                    subtitle: L10n.t("原生确认", "ネイティブ確認"),
                    systemImage: "headphones.circle.fill",
                    tint: .cyan
                )
                oneTapButton(
                    platform: "qqmusic_wx",
                    title: L10n.t("QQ 音乐 (微信)", "QQ音楽 (WeChat)"),
                    subtitle: L10n.t("保存二维码+扫一扫", "QR自動保存+スキャン"),
                    systemImage: "bubble.left.and.bubble.right.fill",
                    tint: .green
                )

                if let qrStatusText = qrStatusText {
                    HStack(alignment: .center, spacing: 10) {
                        if pollTask != nil {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.accentColor)
                        } else {
                            Image(systemName: "info.circle.fill")
                                .foregroundColor(.accentColor)
                        }
                        Text(qrStatusText)
                            .font(.caption.weight(.medium))
                            .foregroundColor(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.accentColor.opacity(0.25), lineWidth: 0.75)
                    )
                    .padding(.vertical, 2)
                }

                if activeQrSession != nil || extractedQrURL != nil {
                    HStack(spacing: 8) {
                        Button {
                            guard !isCreatingQr, let plat = activeQrPlatform else { return }
                            let uiImage = activeQrUIImage
                            let qrURL = extractedQrURL
                            Task {
                                let result = await launchPlatformLogin(platform: plat, qrURLString: qrURL, qrImage: uiImage)
                                guard isViewVisible else { return }
                                applyLaunchResult(result)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.clockwise")
                                Text(L10n.t("重新跳转", "もう一度開く"))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.accentColor)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .padding(.horizontal, 6)
                            .background(Color.accentColor.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.borderless)
                        .disabled(isCreatingQr)

                        if let uiImage = activeQrUIImage {
                            Button {
                                Task {
                                    let saved = await saveQRImageToPhotos(uiImage)
                                    guard isViewVisible else { return }
                                    statusMessage = saved
                                        ? L10n.t("已保存高清二维码到相册", "高画質QRコードを写真に保存しました")
                                        : L10n.t("保存失败，请在系统设置中允许写入相册权限", "保存できませんでした。設定で写真への追加権限を許可してください")
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "square.and.arrow.down")
                                    Text(L10n.t("保存二维码", "QR保存"))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .padding(.horizontal, 6)
                                .background(Color.primary.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.borderless)
                        }

                        if let qrURL = extractedQrURL {
                            Button {
                                UIPasteboard.general.string = qrURL
                                statusMessage = L10n.t("已复制授权链接", "認証リンクをコピーしました")
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.on.doc")
                                    Text(L10n.t("复制链接", "リンクコピー"))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .padding(.horizontal, 6)
                                .background(Color.primary.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 2)
                }

                if let uiImage = activeQrUIImage {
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
                    Button(isSubmittingCookie ? L10n.t("提交中...", "送信中...") : L10n.t("提交 Cookie", "Cookieを送信")) {
                        let plat = selectedPlatform
                        let cookie = cookieInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        let anon = isAnonymous
                        guard !cookie.isEmpty, !isSubmittingCookie else { return }
                        isSubmittingCookie = true
                        Task {
                            defer { isSubmittingCookie = false }
                            do {
                                let res = try await APIClient.shared.shareCookie(
                                    platform: plat,
                                    cookie: cookie,
                                    isAnonymous: anon
                                )
                                guard isViewVisible else { return }
                                cookieInput = ""
                                statusMessage = res.message ?? L10n.t("提交成功", "送信しました")
                                await reloadAll()
                                await auth.refreshQuota()
                            } catch {
                                guard isViewVisible else { return }
                                statusMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(isSubmittingCookie || cookieInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
        .onAppear {
            isViewVisible = true
        }
        .task {
            await reloadAll()
        }
        .onDisappear {
            isViewVisible = false
            qrLaunchTask?.cancel()
            qrLaunchTask = nil
            pollTask?.cancel()
            pollTask = nil
            activePollToken = nil
            isCreatingQr = false
        }
    }

    private func contributionPill(label: String, value: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline.bold())
                .foregroundColor(tint)
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(tint.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func oneTapButton(
        platform: String,
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color
    ) -> some View {
        Button {
            startOneTapLogin(platform: platform)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(tint)
                        .lineLimit(1)
                }
                Spacer()
                if isCreatingQr && activeQrPlatform == platform {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.subheadline)
                        .foregroundColor(Color(.tertiaryLabel))
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .disabled(isCreatingQr)
    }

    private func reloadAll() async {
        reloadRequestId += 1
        let reqId = reloadRequestId
        let isAuthed = auth.isAuthenticated
        isLoading = true
        loadError = nil
        defer {
            if reqId == reloadRequestId {
                isLoading = false
            }
        }
        do {
            let loadedPool = try await APIClient.shared.communityPool()
            guard !Task.isCancelled, reqId == reloadRequestId else { return }
            pool = loadedPool
        } catch {
            guard !Task.isCancelled, reqId == reloadRequestId, !isProfileCancellationError(error) else { return }
            loadError = error.localizedDescription
        }
        if isAuthed, !Task.isCancelled, reqId == reloadRequestId {
            let health = try? await APIClient.shared.communityMyHealth()
            if !Task.isCancelled, reqId == reloadRequestId {
                myHealth = health
            }
        }
    }

    private func startOneTapLogin(platform: String) {
        qrLaunchTask?.cancel()
        qrLaunchTask = nil
        pollTask?.cancel()
        pollTask = nil
        activePollToken = nil

        isCreatingQr = true
        activeQrPlatform = platform
        extractedQrURL = nil
        activeQrSession = nil
        activeQrUIImage = nil
        qrStatusText = L10n.t("正在创建授权会话...", "認証セッションを作成中...")

        qrLaunchTask = Task {
            defer { isCreatingQr = false }
            do {
                let session = try await APIClient.shared.createCommunityQr(platform: platform)
                guard !Task.isCancelled, isViewVisible else { return }
                activeQrSession = session
                guard !session.sessionId.isEmpty else {
                    qrStatusText = L10n.t("未获取到有效会话 ID", "有効なセッションIDを取得できませんでした")
                    return
                }

                let qrData = session.qrImage.flatMap { decodeProfileBase64Data($0) }
                let uiImage = qrData.flatMap { UIImage(data: $0) }
                activeQrUIImage = uiImage

                let payloadURL: String?
                if let qrData = qrData {
                    payloadURL = await Task.detached(priority: .userInitiated) {
                        extractProfileQRPayload(from: qrData)
                    }.value
                } else {
                    payloadURL = nil
                }
                guard !Task.isCancelled, isViewVisible else { return }
                extractedQrURL = payloadURL

                if payloadURL != nil || uiImage != nil {
                    let result = await launchPlatformLogin(platform: platform, qrURLString: payloadURL, qrImage: uiImage)
                    guard !Task.isCancelled, isViewVisible else { return }
                    applyLaunchResult(result)
                } else {
                    showQrFallback = true
                    qrStatusText = session.tip ?? L10n.t("请使用二维码或稍后重试，正在轮询结果...", "QRコードで確認してください。結果を待機中...")
                }

                guard !Task.isCancelled, isViewVisible else { return }
                startPolling(platform: platform, sessionId: session.sessionId)
            } catch {
                guard !Task.isCancelled, isViewVisible, !isProfileCancellationError(error) else { return }
                qrStatusText = L10n.t("发起失败: \(error.localizedDescription)", "開始に失敗しました: \(error.localizedDescription)")
            }
        }
    }

    private func startPolling(platform: String, sessionId: String) {
        pollTask?.cancel()
        guard isViewVisible else {
            pollTask = nil
            activePollToken = nil
            return
        }
        let token = UUID()
        activePollToken = token
        pollTask = Task {
            for _ in 0..<90 {
                if Task.isCancelled || !isViewVisible || activePollToken != token { return }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled || !isViewVisible || activePollToken != token { return }
                do {
                    let res = try await APIClient.shared.pollCommunityQr(platform: platform, sessionId: sessionId)
                    guard !Task.isCancelled, isViewVisible, activePollToken == token else { return }
                    let st = res.status.lowercased()
                    if st == "success" || st == "confirmed" || st == "done" {
                        qrStatusText = res.message ?? L10n.t("授权贡献 VIP 成功！", "VIP共有アカウントの連携が完了しました！")
                        statusMessage = res.saved?.accountLabel.map { L10n.t("已绑定贡献账号: \($0)", "連携アカウント: \($0)") } ?? qrStatusText
                        pollTask = nil
                        activePollToken = nil
                        await reloadAll()
                        await auth.refreshQuota()
                        await auth.refreshAuth()
                        return
                    } else if st == "expired" || st == "failed" || st == "rejected" || st == "timeout" || st == "used" || st == "canceled" || st == "cancelled" {
                        qrStatusText = res.message ?? L10n.t("授权已过期或已拒绝 (\(st))", "セッションが期限切れまたは拒否されました (\(st))")
                        pollTask = nil
                        activePollToken = nil
                        return
                    } else if st == "scanned" {
                        qrStatusText = res.message ?? L10n.t("已确认打开，请在 App 内点击确认登录...", "読み取り済みです。アプリ内で承認してください...")
                    }
                } catch {
                    // Continue polling on transient network error
                }
            }
            guard !Task.isCancelled, isViewVisible, activePollToken == token else { return }
            qrStatusText = L10n.t("等待授权超时，请重新点击发起。", "タイムアウトしました。再度お試しください。")
            pollTask = nil
            activePollToken = nil
        }
    }

    private func percentEncodeURIComponent(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func saveQRImageToPhotos(_ image: UIImage) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return false
        }
        let padded = renderPaddedProfileQRImage(from: image)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: padded)
            }
            return true
        } catch {
            return false
        }
    }

    private func jsonString(_ object: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func resolveQQMusicShortURL(_ raw: String) async -> String {
        guard let startURL = URL(string: raw),
              startURL.scheme?.lowercased() == "https",
              startURL.host?.lowercased() == "c6.y.qq.com",
              startURL.path == "/base/fcgi-bin/u" else {
            return raw
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config, delegate: CommunityNoRedirectDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var currentURL = startURL
        for _ in 0..<3 {
            var request = URLRequest(url: currentURL)
            request.httpMethod = "GET"
            do {
                let (_, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      [301, 302, 303, 307, 308].contains(http.statusCode),
                      let location = http.value(forHTTPHeaderField: "Location"),
                      let nextURL = URL(string: location, relativeTo: currentURL)?.absoluteURL else {
                    break
                }
                let nextScheme = nextURL.scheme?.lowercased() ?? ""
                let nextHost = nextURL.host?.lowercased() ?? ""
                let nextPath = nextURL.path
                if (nextScheme == "qqmusic" && nextHost == "qq.com" && nextPath == "/other/openid") ||
                   (nextScheme == "https" && nextHost == "y.qq.com" && nextPath.contains("/qr_code_login/authorize")) {
                    return nextURL.absoluteString
                }
                currentURL = nextURL
            } catch {
                break
            }
        }
        return raw
    }

    private func applyLaunchResult(_ result: AppLoginLaunchResult) {
        switch result {
        case .directNativeConfirm(let appName):
            showQrFallback = false
            qrStatusText = L10n.t(
                "已打开 \(appName) 确认登录页，请在 App 内点击确认登录...",
                "\(appName)の確認画面を開きました。アプリ内で承認してください..."
            )
        case .savedToPhotosAndOpenedScanner(let appName):
            showQrFallback = true
            qrStatusText = L10n.t(
                "二维码已保存到相册并打开 \(appName) 扫一扫，请选择相册中最新二维码确认登录...",
                "QRを写真に保存し\(appName)のスキャナーを開きました。アルバムから最新画像を選んで承認してください..."
            )
        case .openedScannerOnly(let appName):
            showQrFallback = true
            qrStatusText = L10n.t(
                "已打开 \(appName) 扫一扫（未授予相册写入权限，请截图下方二维码或直接扫码）...",
                "\(appName)のスキャナーを開きました（写真保存権限がないため下のQRをスクショして読み込んでください）..."
            )
        case .fallbackOnly:
            showQrFallback = true
            qrStatusText = L10n.t(
                "未检测到对应 App，请保存或扫描下方二维码完成授权...",
                "対象アプリを検出できませんでした。下のQRコードを保存またはスキャンして承認してください..."
            )
        }
    }

    private func launchPlatformLogin(platform: String, qrURLString: String?, qrImage: UIImage?) async -> AppLoginLaunchResult {
        let lowerPlat = platform.lowercased()

        if lowerPlat == "qqmusic" {
            if let qrURLString = qrURLString {
                let effectiveURL = await resolveQQMusicShortURL(qrURLString)
                let parsed = URL(string: effectiveURL)
                let scheme = parsed?.scheme?.lowercased() ?? ""
                let host = parsed?.host?.lowercased() ?? ""
                let path = parsed?.path ?? ""

                // Subcase A: QQ Music App QR payload (qqmusic:// or y.qq.com/m/client/qr_code_login/authorize.html)
                if scheme == "qqmusic", let u = parsed, UIApplication.shared.canOpenURL(u),
                   await UIApplication.shared.open(u, options: [:]) {
                    return .directNativeConfirm(appName: L10n.t("QQ 音乐", "QQ音楽"))
                }
                if host == "y.qq.com", path.contains("/qr_code_login/authorize"),
                   let payload = jsonString(["url": effectiveURL, "_from_outside": "1"]),
                   let url = URL(string: "qqmusic://qq.com/ui/openUrl?p=\(percentEncodeURIComponent(payload))"),
                   UIApplication.shared.canOpenURL(url),
                   await UIApplication.shared.open(url, options: [:]) {
                    return .directNativeConfirm(appName: L10n.t("QQ 音乐", "QQ音楽"))
                }

                // Subcase B: Mobile QQ ptlogin2 / txz.qq.com native confirm dialog
                let encQR = percentEncodeURIComponent(effectiveURL)
                let encCB = percentEncodeURIComponent("dlmusic://")
                for wtScheme in ["wtloginmqq3", "wtloginmqq2", "wtloginmqq"] {
                    if let url = URL(string: "\(wtScheme)://ptlogin/qlogin?qrcode=\(encQR)&schemacallback=\(encCB)"),
                       UIApplication.shared.canOpenURL(url),
                       await UIApplication.shared.open(url, options: [:]) {
                        return .directNativeConfirm(appName: "QQ")
                    }
                }
            }

            if let scanURL = URL(string: "mqqapi://qrcode/scan_qrcode?version=1&src_type=app"),
               UIApplication.shared.canOpenURL(scanURL) {
                let saved: Bool
                if let qrImage = qrImage {
                    saved = await saveQRImageToPhotos(qrImage)
                } else {
                    saved = false
                }
                if await UIApplication.shared.open(scanURL, options: [:]) {
                    return saved
                        ? .savedToPhotosAndOpenedScanner(appName: "QQ")
                        : .openedScannerOnly(appName: "QQ")
                }
            }
            return .fallbackOnly
        }

        if lowerPlat == "kugou" {
            if let qrURLString = qrURLString {
                let inner: [String: Any] = ["url": qrURLString, "title": "扫码结果"]
                let outer: [String: Any] = ["cmd": "303", "jsonStr": inner, "type": 9, "action": 0]
                if let outerJSON = jsonString(outer),
                   let url = URL(string: "kugouurl://start.weixin?\(percentEncodeURIComponent(outerJSON))"),
                   UIApplication.shared.canOpenURL(url),
                   await UIApplication.shared.open(url, options: [:]) {
                    return .directNativeConfirm(appName: L10n.t("酷狗音乐", "Kugou"))
                }
                if let innerJSON = jsonString(inner),
                   let uLink = URL(string: "https://mo.kugou.com/universal/?Type=9&Action=0&Json=\(percentEncodeURIComponent(innerJSON))"),
                   await UIApplication.shared.open(uLink, options: [.universalLinksOnly: true]) {
                    return .directNativeConfirm(appName: L10n.t("酷狗音乐", "Kugou"))
                }
            }
            return .fallbackOnly
        }

        if lowerPlat == "neteasemusic" || lowerPlat == "netease" {
            let saved: Bool
            if let qrImage = qrImage {
                saved = await saveQRImageToPhotos(qrImage)
            } else {
                saved = false
            }
            for candidate in ["orpheus://scancode", "orpheus://"] {
                if let url = URL(string: candidate),
                   UIApplication.shared.canOpenURL(url),
                   await UIApplication.shared.open(url, options: [:]) {
                    let name = L10n.t("网易云音乐", "網易雲音楽")
                    return saved
                        ? .savedToPhotosAndOpenedScanner(appName: name)
                        : .openedScannerOnly(appName: name)
                }
            }
            return .fallbackOnly
        }

        if lowerPlat == "qqmusic_wx" {
            let saved: Bool
            if let qrImage = qrImage {
                saved = await saveQRImageToPhotos(qrImage)
            } else {
                saved = false
            }
            if let url = URL(string: "weixin://dl/scan"),
               UIApplication.shared.canOpenURL(url),
               await UIApplication.shared.open(url, options: [:]) {
                let name = L10n.t("微信", "WeChat")
                return saved
                    ? .savedToPhotosAndOpenedScanner(appName: name)
                    : .openedScannerOnly(appName: name)
            }
            return .fallbackOnly
        }

        return .fallbackOnly
    }
}

struct AppUpdatesView: View {
    var isSheet: Bool = false

    @ObservedObject private var updateService = AppUpdateService.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if updateService.maintenanceEnabled {
                Section(L10n.t("服务维护公告", "メンテナンスのお知らせ")) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                            .padding(.top, 2)
                        Text(
                            updateService.maintenanceMessage
                                ?? L10n.t("服务端正在维护中，部分功能可能暂时不可用。", "現在サーバーメンテナンス中のため、一部機能が利用できない場合があります。")
                        )
                        .font(.subheadline)
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section(L10n.t("版本状态", "バージョン状態")) {
                LabeledContent(L10n.t("当前版本", "現在のバージョン"), value: AppUpdateService.currentDisplayVersion)
                    .monospacedDigit()
                LabeledContent(
                    L10n.t("最新版本", "最新バージョン"),
                    value: updateService.latestRelease?.tagName ?? "-"
                )
                .monospacedDigit()
                HStack {
                    Text(L10n.t("状态", "ステータス"))
                    Spacer()
                    let hasUpdate = updateService.hasUpdate
                    Text(hasUpdate
                        ? L10n.t("有新版本可用", "新バージョンあり")
                        : L10n.t("当前已是最新版本", "最新バージョン"))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(hasUpdate ? .green : .secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background((hasUpdate ? Color.green : Color.secondary).opacity(0.15))
                        .clipShape(Capsule())
                }

                if let tfURL = updateService.testFlightURL {
                    Button {
                        openURL(tfURL)
                    } label: {
                        Label(
                            L10n.t("通过 TestFlight 更新", "TestFlight で更新"),
                            systemImage: "paperplane.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                    }
                }

                if updateService.hasUpdate,
                   let downloadURL = updateService.preferredDownloadURL ?? updateService.latestRelease?.ipaDownloadURL {
                    Button {
                        openURL(downloadURL)
                    } label: {
                        Label(
                            L10n.t("下载最新 IPA / 前往发布页", "最新 IPA をダウンロード / リリースを開く"),
                            systemImage: "arrow.down.circle.fill"
                        )
                        .font(.subheadline.weight(.semibold))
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
                                MarkdownBodyView(text: body)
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

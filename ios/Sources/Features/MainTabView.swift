import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var settings: AppSettings
    @State private var selectedTab = 0
    @State private var showFullPlayer = false

    var body: some View {
        TabView(selection: $selectedTab) {
            DiscoverView()
                .tabItem {
                    Label(L10n.t("发现", "発見"), systemImage: "sparkles")
                }
                .tag(0)

            SearchView()
                .tabItem {
                    Label(L10n.t("搜索", "検索"), systemImage: "magnifyingglass")
                }
                .tag(1)

            LibraryView()
                .tabItem {
                    Label(L10n.t("音乐库", "ライブラリ"), systemImage: "music.note.list")
                }
                .tag(2)

            ProfileView()
                .tabItem {
                    Label(L10n.t("我的", "マイページ"), systemImage: "person.crop.circle")
                }
                .tag(3)
        }
        .id(settings.appLanguage)
        .safeAreaInset(edge: .bottom) {
            MiniPlayerInsetHost(showFullPlayer: $showFullPlayer)
        }
        .fullScreenCover(isPresented: $showFullPlayer) {
            NowPlayingView()
        }
        .alert(
            L10n.t("登录状态提示", "ログイン通知"),
            isPresented: Binding(
                get: { auth.kickedBannerMessage != nil },
                set: { if !$0 { auth.kickedBannerMessage = nil } }
            )
        ) {
            Button(L10n.t("确定", "OK"), role: .cancel) {
                auth.kickedBannerMessage = nil
            }
        } message: {
            Text(auth.kickedBannerMessage ?? "")
        }
        .modifier(ForceUpdateAlertHost())
    }
}

private struct MiniPlayerInsetHost: View {
    @ObservedObject private var player = AudioPlayerManager.shared
    @Binding var showFullPlayer: Bool

    var body: some View {
        if player.currentTrack != nil {
            MiniPlayerBar(showFullPlayer: $showFullPlayer)
                .padding(.bottom, 58)
        }
    }
}

private struct ForceUpdateAlertHost: ViewModifier {
    @ObservedObject private var updateService = AppUpdateService.shared
    @Environment(\.openURL) private var openURL
    @State private var dismissedMaintenance = false

    func body(content: Content) -> some View {
        content
            .alert(
                L10n.t("需要更新版本", "アップデートが必要です"),
                isPresented: Binding(
                    get: { updateService.forceUpdateRequired },
                    set: { _ in }
                )
            ) {
                Button(L10n.t("前往更新", "アップデートを開く")) {
                    if let url = updateService.resolvedForceUpdateURL {
                        openURL(url)
                    }
                }
            } message: {
                Text(
                    updateService.forceUpdateMessage
                        ?? L10n.t("当前 iOS 版本过低，请更新至最新版本后继续使用。", "現在の iOS バージョンは古いため、最新バージョンへ更新してください。")
                )
            }
            .alert(
                L10n.t("服务维护公告", "メンテナンスのお知らせ"),
                isPresented: Binding(
                    get: {
                        !updateService.forceUpdateRequired &&
                        updateService.maintenanceEnabled &&
                        !dismissedMaintenance
                    },
                    set: { if !$0 { dismissedMaintenance = true } }
                )
            ) {
                Button(L10n.t("知道了", "閉じる"), role: .cancel) {
                    dismissedMaintenance = true
                }
            } message: {
                Text(
                    updateService.maintenanceMessage
                        ?? L10n.t("服务端正在维护中，部分功能可能暂时不可用。", "現在サーバーメンテナンス中のため、一部機能が利用できない場合があります。")
                )
            }
            .sheet(
                isPresented: Binding(
                    get: { !updateService.forceUpdateRequired && updateService.pendingPopupAnnouncement != nil },
                    set: { isShown in
                        if !isShown {
                            updateService.markPopupAnnouncementSeen()
                        }
                    }
                )
            ) {
                if let ann = updateService.pendingPopupAnnouncement {
                    AnnouncementDetailSheet(announcement: ann.toAnnouncementDto())
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
            }
    }
}

import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var player: AudioPlayerManager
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
            if player.currentTrack != nil {
                MiniPlayerBar(showFullPlayer: $showFullPlayer)
                    .padding(.bottom, 52)
            }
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
    }
}

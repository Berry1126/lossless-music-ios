import SwiftUI

@main
struct LosslessMusicApp: App {
    @StateObject private var settings = AppSettings.shared
    @StateObject private var authStore = AuthStore.shared
    @StateObject private var playerManager = AudioPlayerManager.shared
    @StateObject private var downloadManager = DownloadManager.shared
    @StateObject private var roomClient = ListenRoomClient.shared

    init() {
        CookieStore.shared.hydrateSharedCookieStorage()
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(settings)
                .environmentObject(authStore)
                .environmentObject(playerManager)
                .environmentObject(downloadManager)
                .environmentObject(roomClient)
                .task {
                    await authStore.bootstrap()
                }
                .onOpenURL { url in
                    Task {
                        _ = await authStore.handleOAuthCallback(url: url)
                    }
                }
        }
    }
}

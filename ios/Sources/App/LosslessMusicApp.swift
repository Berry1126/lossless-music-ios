import SwiftUI

@main
struct LosslessMusicApp: App {
    init() {
        CookieStore.shared.hydrateSharedCookieStorage()
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(AppSettings.shared)
                .environmentObject(AuthStore.shared)
                .environmentObject(AudioPlayerManager.shared)
                .environmentObject(PlaybackProgressStore.shared)
                .environmentObject(ActiveLyricStore.shared)
                .environmentObject(DownloadManager.shared)
                .environmentObject(ListenRoomClient.shared)
                .modifier(AppLifecycleHost())
                .onOpenURL { url in
                    let auth = AuthStore.shared
                    Task {
                        _ = await auth.handleOAuthCallback(url: url)
                    }
                }
        }
    }
}

private struct AppLifecycleHost: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var hasBootstrapped = false
    @State private var lastBackgroundedAt: Date?

    func body(content: Content) -> some View {
        content
            .task {
                guard !hasBootstrapped else { return }
                hasBootstrapped = true
                let auth = AuthStore.shared
                let updater = AppUpdateService.shared
                async let bootstrapTask: Void = auth.bootstrap()
                async let updateTask: Void = updater.checkForUpdates(force: false)
                _ = await (bootstrapTask, updateTask)
            }
            .onChange(of: scenePhase) { newPhase in
                switch newPhase {
                case .background:
                    lastBackgroundedAt = Date()
                    ImageCache.shared.cleanupDiskCache()
                case .active:
                    guard let bgAt = lastBackgroundedAt else { return }
                    let elapsed = Date().timeIntervalSince(bgAt)
                    lastBackgroundedAt = nil
                    guard elapsed >= 60 else { return }
                    CookieStore.shared.hydrateSharedCookieStorage()
                    let auth = AuthStore.shared
                    let updater = AppUpdateService.shared
                    let shouldRefreshQuota = auth.isAuthenticated
                    Task {
                        if shouldRefreshQuota {
                            async let updateTask: Void = updater.checkForUpdates(force: false)
                            async let quotaTask: Void = auth.refreshQuota()
                            _ = await (updateTask, quotaTask)
                        } else {
                            await updater.checkForUpdates(force: false)
                        }
                    }
                default:
                    break
                }
            }
    }
}

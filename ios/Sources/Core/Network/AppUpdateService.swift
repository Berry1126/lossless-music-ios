import Foundation

private enum ReleaseDateParser {
    private static let lock = NSLock()
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoStandard = ISO8601DateFormatter()
    private static let displayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func formatDateString(_ raw: String?) -> String? {
        guard let raw = raw, !raw.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let date = isoFractional.date(from: raw) ?? isoStandard.date(from: raw) {
            return displayFormatter.string(from: date)
        }
        return String(raw.prefix(10))
    }
}

struct GitHubReleaseAssetDto: Codable, Identifiable {
    let id: Int
    let name: String
    let browserDownloadUrl: String
    let size: Int64?

    enum CodingKeys: String, CodingKey {
        case id, name, size
        case browserDownloadUrl = "browser_download_url"
    }
}

struct GitHubReleaseDto: Codable, Identifiable {
    let id: Int
    let tagName: String
    let name: String?
    let body: String?
    let htmlUrl: String
    let publishedAt: String?
    let draft: Bool?
    let prerelease: Bool?
    let assets: [GitHubReleaseAssetDto]?

    enum CodingKeys: String, CodingKey {
        case id, name, body, draft, prerelease, assets
        case tagName = "tag_name"
        case htmlUrl = "html_url"
        case publishedAt = "published_at"
    }

    var ipaDownloadURL: URL? {
        if let ipa = assets?.first(where: { $0.name.lowercased().hasSuffix(".ipa") }),
           let url = URL(string: ipa.browserDownloadUrl) {
            return url
        }
        return URL(string: htmlUrl)
    }

    var formattedPublishedDate: String? {
        ReleaseDateParser.formatDateString(publishedAt)
    }
}

@MainActor
final class AppUpdateService: ObservableObject {
    static let shared = AppUpdateService()

    private static let releasesEndpoint = URL(string: "https://api.github.com/repos/Berry1126/lossless-music-ios/releases?per_page=10")!
    private static let defaultUpdateURL = "https://github.com/Berry1126/lossless-music-ios/releases"
    private static let seenPopupAnnouncementKey = "dlmusic.seen_ios_announcement_sig_v1"

    @Published private(set) var releases: [GitHubReleaseDto] = []
    @Published private(set) var latestRelease: GitHubReleaseDto?
    @Published private(set) var hasUpdate: Bool = false
    @Published private(set) var isChecking: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var lastCheckedAt: Date?

    @Published private(set) var iosPolicy: IosPolicyDto?
    @Published private(set) var remoteConfig: IosRemoteConfigDto?
    @Published private(set) var iosAnnouncement: IosAnnouncementDto?
    @Published private(set) var pendingPopupAnnouncement: IosAnnouncementDto?
    @Published private(set) var maintenanceEnabled: Bool = false
    @Published private(set) var maintenanceMessage: String?
    @Published private(set) var forceUpdateRequired: Bool = false
    @Published private(set) var forceUpdateMessage: String?
    @Published private(set) var forceUpdateURL: String?

    var testFlightURL: URL? {
        guard let raw = remoteConfig?.testflightUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    var preferredDownloadURL: URL? {
        if let tf = testFlightURL {
            return tf
        }
        if let raw = remoteConfig?.ipaDownloadUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let url = URL(string: raw) {
            return url
        }
        if let dl = latestRelease?.ipaDownloadURL {
            return dl
        }
        return resolvedForceUpdateURL
    }

    func featureFlagBool(_ key: String, default defaultValue: Bool = false) -> Bool {
        guard let flag = remoteConfig?.featureFlags.first(where: { $0.key == key }),
              let val = flag.boolValue else {
            return defaultValue
        }
        return val
    }

    func featureFlagString(_ key: String) -> String? {
        remoteConfig?.featureFlags.first(where: { $0.key == key })?.stringValue
    }

    func markPopupAnnouncementSeen() {
        if let sig = pendingPopupAnnouncement?.signature ?? iosAnnouncement?.signature, !sig.isEmpty {
            UserDefaults.standard.set(sig, forKey: Self.seenPopupAnnouncementKey)
        }
        pendingPopupAnnouncement = nil
    }

    var resolvedForceUpdateURL: URL? {
        if let raw = forceUpdateURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let url = URL(string: raw) {
            return url
        }
        if let raw = iosPolicy?.updateUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let url = URL(string: raw) {
            return url
        }
        if let dl = latestRelease?.ipaDownloadURL {
            return dl
        }
        return URL(string: Self.defaultUpdateURL)
    }

    private init() {
        NotificationCenter.default.addObserver(
            forName: .dlForceUpdateRequired,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let msg = note.userInfo?["message"] as? String
            let url = note.userInfo?["updateUrl"] as? String
            Task { @MainActor in
                self?.applyForceUpdateSignal(message: msg, updateURL: url)
            }
        }
    }

    private func applyForceUpdateSignal(message: String?, updateURL: String?) {
        forceUpdateRequired = true
        if let message = message, !message.isEmpty {
            forceUpdateMessage = message
        } else if forceUpdateMessage == nil {
            forceUpdateMessage = L10n.t("当前 iOS 版本过低，请更新至最新版本后继续使用。", "現在の iOS バージョンは古いため、最新バージョンへ更新してください。")
        }
        if let updateURL = updateURL, !updateURL.isEmpty {
            forceUpdateURL = updateURL
        } else if forceUpdateURL == nil {
            forceUpdateURL = Self.defaultUpdateURL
        }
    }

    private func applyIosConfig(_ config: IosConfigData) {
        if let policy = config.iosPolicy {
            applyIosPolicy(policy)
        }
        if let rc = config.remoteConfig {
            remoteConfig = rc
            maintenanceEnabled = rc.maintenanceEnabled == true
            let msg = rc.maintenanceMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            maintenanceMessage = msg.isEmpty ? nil : msg
        }
        if let ann = config.announcement {
            iosAnnouncement = ann
            let content = ann.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let effectiveMode = {
                let m = ann.displayMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
                if !m.isEmpty { return m }
                return (config.remoteConfig?.announcementMode ?? "popup").lowercased()
            }()
            if ann.enabled == true && !content.isEmpty && effectiveMode == "popup" {
                let seenSig = UserDefaults.standard.string(forKey: Self.seenPopupAnnouncementKey)
                if seenSig != ann.signature {
                    pendingPopupAnnouncement = ann
                }
            }
        }
    }

    private func applyIosPolicy(_ policy: IosPolicyDto?) {
        iosPolicy = policy
        guard let policy = policy else { return }
        let minCode = policy.minSupportedVersionCode ?? 0
        let localCode = RequestSigner.appVersionCode
        if policy.forceUpdate == true && minCode > 0 && localCode < minCode {
            applyForceUpdateSignal(
                message: L10n.t("当前版本 (\(localCode)) 低于服务端最低要求 (\(minCode))，请更新至最新版本。", "現在のバージョン (\(localCode)) は最低要件 (\(minCode)) を下回っています。最新版へ更新してください。"),
                updateURL: policy.updateUrl
            )
        }
    }

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.7"
    }

    static var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "48"
    }

    static var currentDisplayVersion: String {
        "\(currentVersion) (\(currentBuild))"
    }

    static func normalizedVersionString(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        return s
    }

    static func isVersion(_ remote: String, newerThan local: String) -> Bool {
        let rParts = normalizedVersionString(remote)
            .split(separator: ".")
            .map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        let lParts = normalizedVersionString(local)
            .split(separator: ".")
            .map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        let count = max(rParts.count, lParts.count)
        for idx in 0..<count {
            let rv = idx < rParts.count ? rParts[idx] : 0
            let lv = idx < lParts.count ? lParts[idx] : 0
            if rv != lv {
                return rv > lv
            }
        }
        return false
    }

    func checkForUpdates(force: Bool = false) async {
        if isChecking { return }
        if !force,
           let last = lastCheckedAt,
           Date().timeIntervalSince(last) < 600,
           !releases.isEmpty {
            return
        }

        isChecking = true
        if force {
            errorMessage = nil
        }
        defer { isChecking = false }

        let endpoint = Self.releasesEndpoint
        let currentVer = Self.currentVersion

        async let configTask: (config: IosConfigData?, fallbackPolicy: IosPolicyDto?) = {
            if let cfg = try? await APIClient.shared.iosConfig() {
                return (cfg, nil)
            }
            let policy = (try? await APIClient.shared.appInfo())?.iosPolicy
            return (nil, policy)
        }()
        async let releasesTask: Result<[GitHubReleaseDto], Error> = {
            do {
                var request = URLRequest(url: endpoint)
                request.timeoutInterval = 15
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("LosslessMusic-iOS/\(currentVer)", forHTTPHeaderField: "User-Agent")

                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }
                let decoded = try JSONDecoder().decode([GitHubReleaseDto].self, from: data)
                return .success(decoded.filter { $0.draft != true })
            } catch {
                return .failure(error)
            }
        }()

        let (configResult, releasesResult) = await (configTask, releasesTask)
        if let cfg = configResult.config {
            applyIosConfig(cfg)
        } else if let fetchedPolicy = configResult.fallbackPolicy {
            applyIosPolicy(fetchedPolicy)
        }

        switch releasesResult {
        case .success(let published):
            releases = published
            latestRelease = published.first
            if let latest = latestRelease {
                hasUpdate = Self.isVersion(latest.tagName, newerThan: Self.currentVersion)
            } else {
                hasUpdate = false
            }
            lastCheckedAt = Date()
            errorMessage = nil
        case .failure(let error):
            if force || releases.isEmpty {
                errorMessage = L10n.t("获取更新信息失败：\(error.localizedDescription)", "アップデート情報の取得に失敗しました：\(error.localizedDescription)")
            }
        }
    }
}

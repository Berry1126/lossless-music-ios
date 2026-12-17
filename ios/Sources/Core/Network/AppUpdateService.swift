import Foundation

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
        guard let raw = publishedAt, !raw.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: raw) ?? ISO8601DateFormatter().date(from: raw) {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            return df.string(from: date)
        }
        return String(raw.prefix(10))
    }
}

@MainActor
final class AppUpdateService: ObservableObject {
    static let shared = AppUpdateService()

    private static let releasesEndpoint = URL(string: "https://api.github.com/repos/Berry1126/lossless-music-ios/releases?per_page=10")!

    @Published private(set) var releases: [GitHubReleaseDto] = []
    @Published private(set) var latestRelease: GitHubReleaseDto?
    @Published private(set) var hasUpdate: Bool = false
    @Published private(set) var isChecking: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var lastCheckedAt: Date?

    private init() {}

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.5"
    }

    static var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "46"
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

        do {
            var request = URLRequest(url: Self.releasesEndpoint)
            request.timeoutInterval = 15
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("LosslessMusic-iOS/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            let decoded = try JSONDecoder().decode([GitHubReleaseDto].self, from: data)
            let published = decoded.filter { $0.draft != true }
            releases = published
            latestRelease = published.first
            if let latest = latestRelease {
                hasUpdate = Self.isVersion(latest.tagName, newerThan: Self.currentVersion)
            } else {
                hasUpdate = false
            }
            lastCheckedAt = Date()
            errorMessage = nil
        } catch {
            if force || releases.isEmpty {
                errorMessage = L10n.t("获取更新信息失败：\(error.localizedDescription)", "アップデート情報の取得に失敗しました：\(error.localizedDescription)")
            }
        }
    }
}

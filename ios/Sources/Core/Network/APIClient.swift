import Foundation

extension Notification.Name {
    static let dlAuthInvalidated = Notification.Name("com.dlmusic.lossless.authInvalidated")
    static let dlForceUpdateRequired = Notification.Name("com.dlmusic.lossless.forceUpdateRequired")
}

enum APIError: LocalizedError {
    case invalidURL(String)
    case invalidResponse
    case httpStatus(Int, String)
    case server(String)
    case decoding(String)
    case unauthorized(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return L10n.t("无效请求地址: \(url)", "無効なリクエストURL: \(url)")
        case .invalidResponse:
            return L10n.t("服务器返回了无效响应", "サーバーから無効なレスポンスが返されました")
        case .httpStatus(let code, let message):
            return message.isEmpty ? L10n.t("网络请求失败 (HTTP \(code))", "通信エラー (HTTP \(code))") : message
        case .server(let message):
            return message
        case .decoding(let detail):
            return L10n.t("数据解析失败: \(detail)", "データ解析に失敗しました: \(detail)")
        case .unauthorized(let message):
            return message
        }
    }
}

actor APIClient {
    static let shared = APIClient()

    private struct CachedEntry {
        let data: Data
        let expiresAt: TimeInterval
    }

    private let session: URLSession
    private var cachedTokens: [String: String] = [:]
    private var inFlightTokenTask: Task<String, Error>?
    private var responseCache: [String: CachedEntry] = [:]
    private let maxResponseCacheEntries = 120
    private let baseURLKey = "dlmusic.baseURL"
    private static let snapshotIOQueue = DispatchQueue(label: "com.dlmusic.lossless.apisnapshot.io", qos: .utility)

    private static let snapshotDirectory: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent("APISnapshots", isDirectory: true)
        var dirVar = dir
        try? FileManager.default.createDirectory(at: dirVar, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dirVar.setResourceValues(values)
        return dir
    }()

    nonisolated static func loadCachedDiscoverHomeSnapshot() -> DiscoverHomeData? {
        let url = snapshotDirectory.appendingPathComponent("discover_home_default.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decodeResponse(data: data, statusCode: 200)
    }

    nonisolated static func loadCachedHotArtistsSnapshot() -> [ArtistDto]? {
        let url = snapshotDirectory.appendingPathComponent("hot_artists_default.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        let parsed: HotArtistsData? = try? decodeResponse(data: data, statusCode: 200)
        return parsed?.items
    }

    private static func saveSnapshot(data: Data, fileName: String) {
        let dest = snapshotDirectory.appendingPathComponent(fileName)
        snapshotIOQueue.async {
            try? data.write(to: dest, options: .atomic)
        }
    }

    private static let unsignedPaths: Set<String> = [
        "/api/token",
        "/api/health",
        "/api/edge/cf-ips",
        "/api/app/info",
        "/api/ios/config",
        "/api/ios/announcement"
    ]

    private static let authExcluded401Paths: Set<String> = [
        "/api/auth/login",
        "/api/auth/register",
        "/api/auth/me"
    ]

    private static let retryKeywords: [String] = [
        "凭证", "签名", "过期", "校验", "重放", "时间", "token", "timestamp", "replay"
    ]

    private init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpShouldSetCookies = true
        config.httpMaximumConnectionsPerHost = 12
        config.requestCachePolicy = .useProtocolCachePolicy
        config.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 128 * 1024 * 1024,
            directory: nil
        )
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: config)
    }

    func currentBaseURL() -> String {
        let saved = UserDefaults.standard.string(forKey: baseURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if saved.isEmpty {
            return RequestSigner.defaultBaseURL
        }
        return normalizeBaseURL(saved)
    }

    func currentHost() -> String {
        URL(string: currentBaseURL())?.host ?? RequestSigner.defaultHost
    }

    func setBaseURL(_ newValue: String) {
        let normalized = normalizeBaseURL(newValue)
        UserDefaults.standard.set(normalized, forKey: baseURLKey)
    }

    private func normalizeBaseURL(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") {
            value.removeLast()
        }
        if value.isEmpty {
            return RequestSigner.defaultBaseURL
        }
        if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") {
            value = "https://" + value
        }
        return value
    }

    func getClientToken(forceRefresh: Bool = false) async throws -> String {
        let host = currentHost()
        if !forceRefresh {
            if let mem = cachedTokens[host], !mem.isEmpty {
                return mem
            }
            if let stored = CookieStore.shared.loadClientToken(for: host), !stored.isEmpty {
                cachedTokens[host] = stored
                return stored
            }
        }

        if let existingTask = inFlightTokenTask, !forceRefresh {
            return try await existingTask.value
        }

        let base = currentBaseURL()
        let task = Task<String, Error> {
            let urlString = base + "/api/token"
            guard let url = URL(string: urlString) else {
                throw APIError.invalidURL(urlString)
            }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue(RequestSigner.appClient, forHTTPHeaderField: "X-App-Client")
            request.setValue("\(RequestSigner.appVersionCode)", forHTTPHeaderField: "X-App-Version-Code")

            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIError.invalidResponse
            }
            CookieStore.shared.syncCookies(from: httpResponse, url: url)

            if httpResponse.statusCode == 426 {
                Self.postForceUpdateNotification(from: data)
            }

            guard (200...299).contains(httpResponse.statusCode) else {
                throw APIError.httpStatus(httpResponse.statusCode, Self.extractErrorMessageStatic(from: data) ?? L10n.t("获取签名凭证失败", "署名トークンの取得に失敗しました"))
            }

            if let tokenResp = try? JSONDecoder().decode(TokenResponse.self, from: data),
               let token = tokenResp.token, !token.isEmpty {
                return token
            }
            if let env = try? JSONDecoder().decode(ApiEnvelope<TokenResponse>.self, from: data),
               let token = env.token ?? env.data?.token, !token.isEmpty {
                return token
            }
            throw APIError.server(L10n.t("未能从 /api/token 获取有效凭证", "/api/token から有効なトークンを取得できませんでした"))
        }

        inFlightTokenTask = task
        do {
            let token = try await task.value
            inFlightTokenTask = nil
            cachedTokens[host] = token
            CookieStore.shared.saveClientToken(token, for: host)
            return token
        } catch {
            inFlightTokenTask = nil
            throw error
        }
    }

    func signedHeadersForURL(_ url: URL, method: String = "GET") async -> [String: String] {
        let path = encodedPath(for: url)
        let token = try? await getClientToken(forceRefresh: false)
        return RequestSigner.signedHeaders(token: token, method: method, path: path)
    }

    private func encodedPath(for url: URL) -> String {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let p = comps?.percentEncodedPath ?? url.path
        return p.isEmpty ? "/" : p
    }

    func rawRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem]? = nil,
        bodyData: Data? = nil,
        contentType: String? = "application/json"
    ) async throws -> (Data, HTTPURLResponse) {
        let base = currentBaseURL()
        guard var components = URLComponents(string: base + path) else {
            throw APIError.invalidURL(base + path)
        }
        if let queryItems = queryItems, !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw APIError.invalidURL(base + path)
        }

        let normalizedPath = encodedPath(for: url)
        let host = currentHost()

        func buildURLRequest(withToken token: String?) -> URLRequest {
            var req = URLRequest(url: url)
            req.httpMethod = method
            if let bodyData = bodyData {
                req.httpBody = bodyData
                if let contentType = contentType {
                    req.setValue(contentType, forHTTPHeaderField: "Content-Type")
                }
            }
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let headers = RequestSigner.signedHeaders(token: token, method: method, path: normalizedPath)
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
            if req.value(forHTTPHeaderField: "Cookie") == nil,
               let cookie = CookieStore.shared.cookieHeader(for: url) {
                req.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
            return req
        }

        let needsSigning = !Self.unsignedPaths.contains(normalizedPath) && !normalizedPath.hasPrefix("/apk/")
        var activeToken: String? = nil
        if needsSigning {
            if normalizedPath == "/api/bootstrap" || normalizedPath.hasPrefix("/ws/") {
                activeToken = cachedTokens[host] ?? CookieStore.shared.loadClientToken(for: host)
                if activeToken == nil && normalizedPath == "/api/bootstrap" {
                    activeToken = try? await getClientToken(forceRefresh: false)
                }
            } else {
                activeToken = try await getClientToken(forceRefresh: false)
            }
        }

        var req = buildURLRequest(withToken: activeToken)
        var (data, response) = try await session.data(for: req)
        guard var httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }

        if needsSigning && httpResponse.statusCode == 403 && headerValue("X-Internal-Cf-Edge-Blocked", in: httpResponse) == nil {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            let lower = bodyText.lowercased()
            let shouldRetry = bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                Self.retryKeywords.contains(where: { lower.contains($0) })
            if shouldRetry {
                if let refreshed = try? await getClientToken(forceRefresh: true), !refreshed.isEmpty {
                    req = buildURLRequest(withToken: refreshed)
                    let retryResult = try await session.data(for: req)
                    if let retryHttp = retryResult.1 as? HTTPURLResponse {
                        data = retryResult.0
                        httpResponse = retryHttp
                    }
                }
            }
        }

        CookieStore.shared.syncCookies(from: httpResponse, url: url)
        handleAuthSideEffects(httpResponse: httpResponse, data: data, path: normalizedPath, host: host)
        return (data, httpResponse)
    }

    private func headerValue(_ name: String, in response: HTTPURLResponse) -> String? {
        for (k, v) in response.allHeaderFields {
            if let keyStr = k as? String, keyStr.caseInsensitiveCompare(name) == .orderedSame {
                return "\(v)"
            }
        }
        return nil
    }

    private func handleAuthSideEffects(httpResponse: HTTPURLResponse, data: Data, path: String, host: String) {
        if httpResponse.statusCode == 426 {
            Self.postForceUpdateNotification(from: data)
            return
        }
        if let kicked = headerValue("X-Auth-Kicked", in: httpResponse), !kicked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            CookieStore.shared.clearCookies(for: host)
            let msg = Self.extractErrorMessageStatic(from: data) ?? L10n.t("检测到账号在多地异地并发，已强制下线，请重新登录", "複数端末での同時ログインが検出されたためログアウトされました。再ログインしてください")
            NotificationCenter.default.post(name: .dlAuthInvalidated, object: nil, userInfo: ["message": msg, "kicked": true])
            return
        }
        if httpResponse.statusCode == 401 && !Self.authExcluded401Paths.contains(path) {
            CookieStore.shared.clearCookies(for: host)
            let msg = Self.extractErrorMessageStatic(from: data) ?? L10n.t("登录状态已失效，请重新登录", "ログインセッションの有効期限が切れました。再ログインしてください")
            NotificationCenter.default.post(name: .dlAuthInvalidated, object: nil, userInfo: ["message": msg, "kicked": false])
        }
    }

    nonisolated private static func postForceUpdateNotification(from data: Data) {
        var updateURL = ""
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let direct = obj["update_url"] as? String, !direct.isEmpty {
                updateURL = direct
            } else if let nestedData = obj["data"] as? [String: Any] {
                if let nestedUrl = nestedData["update_url"] as? String, !nestedUrl.isEmpty {
                    updateURL = nestedUrl
                } else if let iosPolicy = nestedData["ios_policy"] as? [String: Any],
                          let policyUrl = iosPolicy["update_url"] as? String, !policyUrl.isEmpty {
                    updateURL = policyUrl
                }
            }
        }
        let msg = extractErrorMessageStatic(from: data)
            ?? L10n.t("当前 iOS 版本过低，请更新至最新版本后继续使用。", "現在の iOS バージョンは古いため、最新バージョンへ更新してください。")
        var info: [String: Any] = ["message": msg]
        if !updateURL.isEmpty {
            info["updateUrl"] = updateURL
        }
        NotificationCenter.default.post(name: .dlForceUpdateRequired, object: nil, userInfo: info)
    }

    nonisolated private static func extractErrorMessageStatic(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["msg", "detail", "message", "error"] {
                if let s = obj[key] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return s
                }
            }
        }
        return nil
    }

    private func extractErrorMessage(from data: Data) -> String? {
        Self.extractErrorMessageStatic(from: data)
    }

    private func cachedData(for key: String) -> Data? {
        let now = Date().timeIntervalSinceReferenceDate
        guard let entry = responseCache[key] else { return nil }
        if entry.expiresAt > now {
            return entry.data
        }
        responseCache.removeValue(forKey: key)
        return nil
    }

    private func storeCachedData(_ data: Data, for key: String, ttl: TimeInterval) {
        let now = Date().timeIntervalSinceReferenceDate
        if responseCache.count >= maxResponseCacheEntries {
            responseCache = responseCache.filter { $0.value.expiresAt > now }
            if responseCache.count >= maxResponseCacheEntries {
                let oldestKeys = responseCache.sorted { $0.value.expiresAt < $1.value.expiresAt }.prefix(24).map { $0.key }
                for k in oldestKeys {
                    responseCache.removeValue(forKey: k)
                }
            }
        }
        responseCache[key] = CachedEntry(data: data, expiresAt: now + ttl)
    }

    func invalidateResolvedMusic(platform: String, songId: String, quality: String) {
        let prefix = "resolve|\(platform.lowercased())|\(songId)|\(quality.lowercased())|"
        responseCache = responseCache.filter { !$0.key.hasPrefix(prefix) }
    }

    nonisolated private static func decodeResponse<T: Decodable>(data: Data, statusCode: Int) throws -> T {
        let decoder = JSONDecoder()

        if let envelope = try? decoder.decode(ApiEnvelope<T>.self, from: data) {
            let code = envelope.code ?? 0
            let isSuccessCode = code == 0 || code == 200
            if (200...299).contains(statusCode) && isSuccessCode {
                if let payload = envelope.data {
                    return payload
                }
            }
            if let message = envelope.msg ?? envelope.detail, !message.isEmpty, !(isSuccessCode && (200...299).contains(statusCode)) {
                if statusCode == 401 {
                    throw APIError.unauthorized(message)
                }
                throw APIError.server(message)
            }
        }

        guard (200...299).contains(statusCode) else {
            let msg = extractErrorMessageStatic(from: data) ?? L10n.t("请求失败 (\(statusCode))", "リクエスト失敗 (\(statusCode))")
            if statusCode == 401 {
                throw APIError.unauthorized(msg)
            }
            throw APIError.httpStatus(statusCode, msg)
        }

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            if let serverMsg = extractErrorMessageStatic(from: data) {
                throw APIError.server(serverMsg)
            }
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func decodeOffActorIfNeeded<T: Decodable>(data: Data, statusCode: Int) async throws -> T {
        if data.count > 16384 {
            return try await Task.detached(priority: .userInitiated) {
                try Self.decodeResponse(data: data, statusCode: statusCode)
            }.value
        }
        return try Self.decodeResponse(data: data, statusCode: statusCode)
    }

    func request<T: Decodable>(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem]? = nil,
        body: Data? = nil
    ) async throws -> T {
        let (data, httpResponse) = try await rawRequest(method: method, path: path, queryItems: queryItems, bodyData: body)
        return try await decodeOffActorIfNeeded(data: data, statusCode: httpResponse.statusCode)
    }

    private func cachedRequest<T: Decodable>(
        cacheKey: String,
        ttl: TimeInterval,
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem]? = nil,
        body: Data? = nil,
        forceRefresh: Bool = false,
        snapshotFile: String? = nil
    ) async throws -> T {
        if !forceRefresh, let cached = cachedData(for: cacheKey) {
            return try await decodeOffActorIfNeeded(data: cached, statusCode: 200)
        }
        let (data, httpResponse) = try await rawRequest(method: method, path: path, queryItems: queryItems, bodyData: body)
        let decoded: T = try await decodeOffActorIfNeeded(data: data, statusCode: httpResponse.statusCode)
        if (200...299).contains(httpResponse.statusCode) {
            storeCachedData(data, for: cacheKey, ttl: ttl)
            if let snapshotFile = snapshotFile {
                Self.saveSnapshot(data: data, fileName: snapshotFile)
            }
        }
        return decoded
    }

    func requestEncodable<B: Encodable, T: Decodable>(
        method: String = "POST",
        path: String,
        queryItems: [URLQueryItem]? = nil,
        body: B
    ) async throws -> T {
        let data = try JSONEncoder().encode(body)
        return try await request(method: method, path: path, queryItems: queryItems, body: data)
    }

    // MARK: - Auth & Bootstrap

    func bootstrap() async throws -> BootstrapData {
        let data: BootstrapData = try await request(method: "GET", path: "/api/bootstrap")
        if let token = data.token, !token.isEmpty {
            let host = currentHost()
            cachedTokens[host] = token
            CookieStore.shared.saveClientToken(token, for: host)
        }
        return data
    }

    func authMe() async throws -> AuthMeData {
        try await request(method: "GET", path: "/api/auth/me")
    }

    func login(account: String, password: String) async throws -> AuthLoginData {
        try await requestEncodable(method: "POST", path: "/api/auth/login", body: LocalLoginRequest(account: account, password: password))
    }

    func register(account: String, password: String, inviteCode: String?, nickname: String?) async throws -> AuthLoginData {
        try await requestEncodable(
            method: "POST",
            path: "/api/auth/register",
            body: LocalRegisterRequest(account: account, password: password, inviteCode: inviteCode, nickname: nickname)
        )
    }

    func logout() async throws -> LogoutData {
        let res: LogoutData = try await request(method: "POST", path: "/api/auth/logout")
        CookieStore.shared.clearCookies(for: currentHost())
        return res
    }

    func exchangeOAuth(code: String) async throws -> AuthLoginData {
        try await requestEncodable(method: "POST", path: "/api/auth/app-exchange", body: AppOAuthExchangeRequest(code: code))
    }

    func platformStatus() async throws -> PlatformStatusData {
        try await request(method: "GET", path: "/api/platform/status")
    }

    func announcement() async throws -> AnnouncementDto {
        try await request(method: "GET", path: "/api/announcement")
    }

    func appInfo() async throws -> AppInfoData {
        try await request(method: "GET", path: "/api/app/info")
    }

    func iosConfig() async throws -> IosConfigData {
        try await request(method: "GET", path: "/api/ios/config")
    }

    // MARK: - Discover & Music Catalog

    func discoverHome(
        source: String? = nil,
        category: String? = nil,
        limit: Int = 20,
        refresh: Bool = false,
        seed: String? = nil
    ) async throws -> DiscoverHomeData {
        let resolvedSource = (source?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? source! : "all"
        let resolvedCategory = (category?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? category! : "全部"
        var items: [URLQueryItem] = [
            URLQueryItem(name: "source", value: resolvedSource),
            URLQueryItem(name: "category", value: resolvedCategory),
            URLQueryItem(name: "limit", value: "\(limit)")
        ]
        if refresh {
            items.append(URLQueryItem(name: "refresh", value: "1"))
        }
        if let seed = seed, !seed.isEmpty {
            items.append(URLQueryItem(name: "seed", value: seed))
        }
        let isDefault = (resolvedSource == "all") && (resolvedCategory == "全部") && (seed?.isEmpty != false)
        let key = "discover|\(resolvedSource)|\(resolvedCategory)|\(limit)|\(seed ?? "")"
        return try await cachedRequest(
            cacheKey: key,
            ttl: 300,
            path: "/api/music/discover/home",
            queryItems: items,
            forceRefresh: refresh,
            snapshotFile: (isDefault && !refresh) ? "discover_home_default.json" : nil
        )
    }

    func chartDetail(chartKey: String, limit: Int = 100, offset: Int = 0) async throws -> ChartDetailData {
        let encoded = chartKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? chartKey
        return try await cachedRequest(
            cacheKey: "chart|\(chartKey)|\(limit)|\(offset)",
            ttl: 180,
            path: "/api/music/discover/chart/\(encoded)",
            queryItems: [
                URLQueryItem(name: "limit", value: "\(limit)"),
                URLQueryItem(name: "offset", value: "\(offset)")
            ]
        )
    }

    func discoverPlaylist(platform: String, playlistId: String, limit: Int = 100) async throws -> PlaylistExtractData {
        try await cachedRequest(
            cacheKey: "dpl|\(platform)|\(playlistId)|\(limit)",
            ttl: 180,
            path: "/api/music/discover/playlist",
            queryItems: [
                URLQueryItem(name: "platform", value: platform),
                URLQueryItem(name: "playlist_id", value: playlistId),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
        )
    }

    func albumDetail(platform: String, albumId: String) async throws -> AlbumDetailData {
        let p = platform.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? platform
        let a = albumId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? albumId
        return try await cachedRequest(
            cacheKey: "album|\(platform)|\(albumId)",
            ttl: 180,
            path: "/api/music/album/\(p)/\(a)"
        )
    }

    func hotArtists(area: String? = nil, platform: String? = nil, limit: Int = 30, offset: Int = 0) async throws -> HotArtistsData {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "offset", value: "\(offset)")
        ]
        if let area = area, !area.isEmpty { items.append(URLQueryItem(name: "area", value: area)) }
        if let platform = platform, !platform.isEmpty { items.append(URLQueryItem(name: "platform", value: platform)) }
        let isDefault = offset == 0 && (area?.isEmpty != false) && (platform?.isEmpty != false)
        return try await cachedRequest(
            cacheKey: "hot_artists|\(area ?? "")|\(platform ?? "")|\(limit)|\(offset)",
            ttl: 300,
            path: "/api/music/artists/hot",
            queryItems: items,
            snapshotFile: isDefault ? "hot_artists_default.json" : nil
        )
    }

    func artistDetail(
        platform: String,
        artistId: String? = nil,
        name: String? = nil,
        mode: String = "songs",
        limit: Int = 50,
        offset: Int = 0
    ) async throws -> ArtistDetailData {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "platform", value: platform),
            URLQueryItem(name: "mode", value: mode),
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "offset", value: "\(offset)")
        ]
        if let artistId = artistId, !artistId.isEmpty { items.append(URLQueryItem(name: "artist_id", value: artistId)) }
        if let name = name, !name.isEmpty { items.append(URLQueryItem(name: "name", value: name)) }
        return try await cachedRequest(
            cacheKey: "artist|\(platform)|\(artistId ?? "")|\(name ?? "")|\(mode)|\(limit)|\(offset)",
            ttl: 180,
            path: "/api/music/artist/detail",
            queryItems: items
        )
    }

    func searchArtists(query: String, platform: String = "all", limit: Int = 30) async throws -> ArtistSearchData {
        try await request(
            method: "GET",
            path: "/api/music/artists/search",
            queryItems: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "platform", value: platform),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
        )
    }

    // MARK: - Search, Parse, Resolve & Playback

    func searchMusic(query: String, platform: String = "all", limit: Int = 30) async throws -> SearchResultData {
        try await request(
            method: "GET",
            path: "/api/music/search",
            queryItems: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "platform", value: platform),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
        )
    }

    func searchPlaylists(query: String, platform: String = "all", limit: Int = 20) async throws -> PlaylistSearchData {
        try await request(
            method: "GET",
            path: "/api/music/playlists/search",
            queryItems: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "platform", value: platform),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
        )
    }

    func extractPlaylist(url: String, limit: Int = 200) async throws -> PlaylistExtractData {
        try await request(
            method: "GET",
            path: "/api/music/playlist",
            queryItems: [
                URLQueryItem(name: "url", value: url),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
        )
    }

    func parseLink(text: String, preferredQuality: String? = nil) async throws -> ParsedTrackData {
        try await requestEncodable(
            method: "POST",
            path: "/api/parse",
            body: ParseRequest(text: text, url: text, cookie: nil, preferredQuality: preferredQuality)
        )
    }

    func resolveMusic(_ req: MusicResolveRequest) async throws -> ResolvedMusicData {
        let q = (req.quality ?? "").lowercased()
        let key = "resolve|\(req.platform.lowercased())|\(req.songId)|\(q)|\(req.mediaMid ?? "")"
        if req.prefetch != true {
            let bodyData = try JSONEncoder().encode(req)
            return try await cachedRequest(
                cacheKey: key,
                ttl: 90,
                method: "POST",
                path: "/api/music/resolve",
                body: bodyData
            )
        }
        return try await requestEncodable(method: "POST", path: "/api/music/resolve", body: req)
    }

    func switchSource(title: String, artist: String, excludePlatform: String? = nil, limit: Int = 15) async throws -> SwitchSourceData {
        try await requestEncodable(
            method: "POST",
            path: "/api/music/switch-source",
            body: SwitchSourceRequest(title: title, artist: artist, excludePlatform: excludePlatform, limit: limit)
        )
    }

    func fetchLyrics(platform: String, songId: String, title: String? = nil, artist: String? = nil) async throws -> LyricData {
        var items = [
            URLQueryItem(name: "platform", value: platform),
            URLQueryItem(name: "song_id", value: songId)
        ]
        if let title = title { items.append(URLQueryItem(name: "title", value: title)) }
        if let artist = artist { items.append(URLQueryItem(name: "artist", value: artist)) }
        return try await cachedRequest(
            cacheKey: "lyric|\(platform.lowercased())|\(songId)",
            ttl: 600,
            path: "/api/music/lyric",
            queryItems: items
        )
    }

    func fetchComments(platform: String, songId: String, page: Int = 1, limit: Int = 20) async throws -> TrackCommentsData {
        try await request(
            method: "GET",
            path: "/api/music/comments",
            queryItems: [
                URLQueryItem(name: "platform", value: platform),
                URLQueryItem(name: "song_id", value: songId),
                URLQueryItem(name: "page", value: "\(page)"),
                URLQueryItem(name: "limit", value: "\(limit)")
            ]
        )
    }

    func similarRecommend(trackKey: String?, title: String?, artist: String?, platform: String?, limit: Int = 20) async throws -> SimilarRecommendData {
        var items = [URLQueryItem(name: "limit", value: "\(limit)")]
        if let trackKey = trackKey { items.append(URLQueryItem(name: "track_key", value: trackKey)) }
        if let title = title { items.append(URLQueryItem(name: "title", value: title)) }
        if let artist = artist { items.append(URLQueryItem(name: "artist", value: artist)) }
        if let platform = platform { items.append(URLQueryItem(name: "platform", value: platform)) }
        return try await request(method: "GET", path: "/api/music/recommend/similar", queryItems: items)
    }

    func reportDownloadStat(category: String = "audio") async throws {
        let _: [String: String] = try await requestEncodable(
            method: "POST",
            path: "/api/stats/download",
            body: DownloadStatRequest(category: category)
        )
    }

    // MARK: - User Library, Playlists, History & Quota

    func userProfile() async throws -> UserProfileBundle {
        try await request(method: "GET", path: "/api/user/profile")
    }

    func userQuota() async throws -> QuotaDto {
        try await request(method: "GET", path: "/api/user/quota")
    }

    func checkDownloadQuota(_ req: QuotaCheckRequest) async throws -> QuotaCheckData {
        try await requestEncodable(method: "POST", path: "/api/user/download-quota/check", body: req)
    }

    func favorites() async throws -> FavoritesListData {
        try await request(method: "GET", path: "/api/user/favorites")
    }

    func toggleFavorite(track: TrackDto) async throws -> FavoriteToggleData {
        try await requestEncodable(method: "POST", path: "/api/user/favorites/toggle", body: track.toPayload())
    }

    func playHistory() async throws -> PlayHistoryListData {
        try await request(method: "GET", path: "/api/user/play-history")
    }

    func recordPlayHistory(track: TrackDto) async throws {
        let _: PlayHistoryListData = try await requestEncodable(method: "POST", path: "/api/user/play-history", body: track.toPayload())
    }

    func deletePlayHistory(trackKey: String? = nil) async throws -> DeletedCountData {
        var items: [URLQueryItem]? = nil
        if let trackKey = trackKey { items = [URLQueryItem(name: "track_key", value: trackKey)] }
        return try await request(method: "DELETE", path: "/api/user/play-history", queryItems: items)
    }

    func searchHistory() async throws -> SearchHistoryListData {
        try await request(method: "GET", path: "/api/user/search-history")
    }

    func deleteSearchHistory(keyword: String? = nil) async throws -> DeletedCountData {
        var items: [URLQueryItem]? = nil
        if let keyword = keyword { items = [URLQueryItem(name: "keyword", value: keyword)] }
        return try await request(method: "DELETE", path: "/api/user/search-history", queryItems: items)
    }

    func getPlaybackState() async throws -> CloudPlaybackStateDto {
        try await request(method: "GET", path: "/api/user/playback-state")
    }

    func updatePlaybackState(_ req: CloudPlaybackStateUpdateRequest) async throws -> CloudPlaybackStateDto {
        try await requestEncodable(method: "PUT", path: "/api/user/playback-state", body: req)
    }

    func userPlaylists() async throws -> UserPlaylistsData {
        try await request(method: "GET", path: "/api/user/playlists")
    }

    func createPlaylist(name: String, description: String = "") async throws -> UserPlaylistDto {
        try await requestEncodable(method: "POST", path: "/api/user/playlists", body: PlaylistCreateRequest(name: name, description: description))
    }

    func updatePlaylist(id: String, name: String, description: String = "") async throws -> UserPlaylistDto {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try await requestEncodable(method: "PUT", path: "/api/user/playlists/\(encoded)", body: PlaylistUpdateRequest(name: name, description: description))
    }

    func deletePlaylist(id: String) async throws -> PlaylistDeleteData {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try await request(method: "DELETE", path: "/api/user/playlists/\(encoded)")
    }

    func playlistTracks(id: String) async throws -> UserPlaylistDetailData {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try await request(method: "GET", path: "/api/user/playlists/\(encoded)/tracks")
    }

    func addTracksToPlaylist(id: String, tracks: [TrackDto]) async throws -> PlaylistTracksAddData {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let payloads = tracks.map { $0.toPayload() }
        let req = PlaylistTracksAddRequest(track: payloads.count == 1 ? payloads.first : nil, tracks: payloads)
        return try await requestEncodable(method: "POST", path: "/api/user/playlists/\(encoded)/tracks", body: req)
    }

    func removeTrackFromPlaylist(id: String, trackKey: String) async throws -> PlaylistTrackRemoveData {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try await request(
            method: "DELETE",
            path: "/api/user/playlists/\(encoded)/tracks",
            queryItems: [URLQueryItem(name: "track_key", value: trackKey)]
        )
    }

    func importPlaylist(url: String, name: String? = nil, description: String? = nil) async throws -> PlaylistImportData {
        try await requestEncodable(method: "POST", path: "/api/user/playlists/import", body: PlaylistImportRequest(url: url, name: name, description: description))
    }

    func toggleCollectPlaylist(_ req: PlaylistToggleCollectRequest) async throws -> PlaylistToggleCollectData {
        try await requestEncodable(method: "POST", path: "/api/user/playlists/toggle-collect", body: req)
    }

    func syncPlaylist(id: String, url: String? = nil) async throws -> PlaylistSyncData {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try await requestEncodable(method: "POST", path: "/api/user/playlists/\(encoded)/sync", body: PlaylistSyncRequest(url: url))
    }

    func sharePlaylist(id: String, isPublic: Bool) async throws -> PlaylistShareData {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try await requestEncodable(method: "PUT", path: "/api/user/playlists/\(encoded)/share", body: PlaylistShareRequest(isPublic: isPublic))
    }

    func startPlaylistHeal(id: String, preferredQuality: String = "sq") async throws -> PlaylistHealStartData {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try await requestEncodable(
            method: "POST",
            path: "/api/user/playlists/\(encoded)/heal/start",
            body: PlaylistHealStartRequest(preferredQuality: preferredQuality, maxTracks: 200)
        )
    }

    func healProgress(jobId: String) async throws -> PlaylistHealProgressData {
        let encoded = jobId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? jobId
        return try await request(method: "GET", path: "/api/user/playlists/heal/progress/\(encoded)")
    }

    func applyPlaylistHeal(id: String, jobId: String, replacements: [PlaylistHealReplacementDto]) async throws -> PlaylistHealApplyData {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try await requestEncodable(
            method: "POST",
            path: "/api/user/playlists/\(encoded)/heal/apply",
            body: PlaylistHealApplyRequest(jobId: jobId, replacements: replacements)
        )
    }

    func userInsights(range: String = "30d") async throws -> UserInsightsData {
        try await request(method: "GET", path: "/api/user/insights", queryItems: [URLQueryItem(name: "range", value: range)])
    }

    func subsonicToken() async throws -> SubsonicTokenData {
        try await request(method: "GET", path: "/api/user/subsonic-token")
    }

    func rotateSubsonicToken() async throws -> SubsonicTokenData {
        try await request(method: "POST", path: "/api/user/subsonic-token")
    }

    func revokeSubsonicToken() async throws -> SubsonicTokenRevokeData {
        try await request(method: "DELETE", path: "/api/user/subsonic-token")
    }

    // MARK: - Community & Rooms

    func communityPool() async throws -> CommunityPoolData {
        try await request(method: "GET", path: "/api/community/pool")
    }

    func communityContributors() async throws -> CommunityContributorsData {
        try await request(method: "GET", path: "/api/community/contributors")
    }

    func communityMyHealth() async throws -> MyContributionHealthData {
        try await request(method: "GET", path: "/api/community/my-health")
    }

    func shareCookie(platform: String, cookie: String, isAnonymous: Bool = false) async throws -> ShareCookieData {
        try await requestEncodable(
            method: "POST",
            path: "/api/community/share-cookie",
            body: ShareCookieRequest(platform: platform, cookie: cookie, isAnonymous: isAnonymous)
        )
    }

    func toggleAnonymity(isAnonymous: Bool) async throws -> ToggleAnonymityData {
        try await requestEncodable(
            method: "POST",
            path: "/api/community/toggle-anonymity",
            body: ToggleAnonymityRequest(isAnonymous: isAnonymous)
        )
    }

    func createCommunityQr(platform: String) async throws -> QrCreateData {
        try await request(
            method: "POST",
            path: "/api/community/qr/create",
            queryItems: [URLQueryItem(name: "platform", value: platform)]
        )
    }

    func pollCommunityQr(platform: String, sessionId: String) async throws -> QrPollData {
        try await request(
            method: "GET",
            path: "/api/community/qr/poll",
            queryItems: [
                URLQueryItem(name: "platform", value: platform),
                URLQueryItem(name: "session_id", value: sessionId)
            ]
        )
    }

    func createRoom(_ req: ListenRoomCreateRequest) async throws -> ListenRoomStateData {
        try await requestEncodable(method: "POST", path: "/api/rooms", body: req)
    }
}

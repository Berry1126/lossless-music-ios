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
        let byteCount: Int
        let expiresAt: TimeInterval
        var lastAccessedAt: TimeInterval
    }

    private struct InFlightTokenEntry {
        let id: UUID
        let isForceRefresh: Bool
        let task: Task<String, Error>
    }

    private let session: URLSession
    private var cachedTokens: [String: String] = [:]
    private var inFlightTokenTasks: [String: InFlightTokenEntry] = [:]
    private var responseCache: [String: CachedEntry] = [:]
    private var responseCacheBytes: Int = 0
    private var cacheGeneration: UInt64 = 0
    private let maxResponseCacheEntries = 120
    private let maxResponseCacheBytes = 8 * 1024 * 1024
    private let maxSingleCacheEntryBytes = 2 * 1024 * 1024
    private let baseURLKey = "dlmusic.baseURL"
    private var cachedBaseURL: String?
    private var cachedHost: String?
    private static let snapshotFileNames = ["discover_home_default.json", "hot_artists_default.json"]
    private static let snapshotIOQueue = DispatchQueue(label: "com.dlmusic.lossless.apisnapshot.io", qos: .utility)
    private static let urlPathSegmentAllowed: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#;&=+%")
        return allowed
    }()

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

    private static func removeDiskSnapshots() {
        let dir = snapshotDirectory
        let files = snapshotFileNames
        snapshotIOQueue.async {
            for name in files {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
            }
        }
    }

    private func encodePathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: Self.urlPathSegmentAllowed) ?? value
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
        if let cachedBaseURL = cachedBaseURL {
            return cachedBaseURL
        }
        let saved = UserDefaults.standard.string(forKey: baseURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolved = saved.isEmpty ? RequestSigner.defaultBaseURL : normalizeBaseURL(saved)
        cachedBaseURL = resolved
        cachedHost = URL(string: resolved)?.host ?? RequestSigner.defaultHost
        return resolved
    }

    func currentHost() -> String {
        if let cachedHost = cachedHost {
            return cachedHost
        }
        let resolved = currentBaseURL()
        let host = URL(string: resolved)?.host ?? RequestSigner.defaultHost
        cachedHost = host
        return host
    }

    func setBaseURL(_ newValue: String) {
        let previous = cachedBaseURL ?? currentBaseURL()
        let normalized = normalizeBaseURL(newValue)
        UserDefaults.standard.set(normalized, forKey: baseURLKey)
        cachedBaseURL = normalized
        cachedHost = URL(string: normalized)?.host ?? RequestSigner.defaultHost
        if normalized != previous {
            for entry in inFlightTokenTasks.values {
                entry.task.cancel()
            }
            inFlightTokenTasks.removeAll()
            cachedTokens.removeAll()
            invalidateAllCaches(clearSnapshots: true)
        }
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
        let base = currentBaseURL()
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

        let tokenKey = "\(base)|\(host)"
        if let existing = inFlightTokenTasks[tokenKey],
           (!forceRefresh || existing.isForceRefresh) {
            return try await existing.task.value
        }

        let gen = cacheGeneration
        let taskId = UUID()
        let sessionRef = session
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

            let (data, response) = try await sessionRef.data(for: request)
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

        inFlightTokenTasks[tokenKey] = InFlightTokenEntry(id: taskId, isForceRefresh: forceRefresh, task: task)
        do {
            let token = try await task.value
            if inFlightTokenTasks[tokenKey]?.id == taskId {
                inFlightTokenTasks.removeValue(forKey: tokenKey)
            }
            if gen == cacheGeneration {
                cachedTokens[host] = token
                CookieStore.shared.saveClientToken(token, for: host)
            }
            return token
        } catch {
            if inFlightTokenTasks[tokenKey]?.id == taskId {
                inFlightTokenTasks.removeValue(forKey: tokenKey)
            }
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
            cachedTokens.removeValue(forKey: host)
            invalidateAllCaches(clearSnapshots: true)
            let msg = Self.extractErrorMessageStatic(from: data) ?? L10n.t("检测到账号在多地异地并发，已强制下线，请重新登录", "複数端末での同時ログインが検出されたためログアウトされました。再ログインしてください")
            Task { @MainActor in
                NotificationCenter.default.post(name: .dlAuthInvalidated, object: nil, userInfo: ["message": msg, "kicked": true])
            }
            return
        }
        if httpResponse.statusCode == 401 && !Self.authExcluded401Paths.contains(path) {
            CookieStore.shared.clearCookies(for: host)
            cachedTokens.removeValue(forKey: host)
            invalidateAllCaches(clearSnapshots: true)
            let msg = Self.extractErrorMessageStatic(from: data) ?? L10n.t("登录状态已失效，请重新登录", "ログインセッションの有効期限が切れました。再ログインしてください")
            Task { @MainActor in
                NotificationCenter.default.post(name: .dlAuthInvalidated, object: nil, userInfo: ["message": msg, "kicked": false])
            }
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
        let resolvedURL = updateURL
        Task { @MainActor in
            var info: [String: Any] = ["message": msg]
            if !resolvedURL.isEmpty {
                info["updateUrl"] = resolvedURL
            }
            NotificationCenter.default.post(name: .dlForceUpdateRequired, object: nil, userInfo: info)
        }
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
        let now = ProcessInfo.processInfo.systemUptime
        guard var entry = responseCache[key] else { return nil }
        if entry.expiresAt > now {
            entry.lastAccessedAt = now
            responseCache[key] = entry
            return entry.data
        }
        responseCache.removeValue(forKey: key)
        responseCacheBytes = max(0, responseCacheBytes - entry.byteCount)
        return nil
    }

    private func storeCachedData(_ data: Data, for key: String, ttl: TimeInterval) {
        guard ttl > 0, data.count <= maxSingleCacheEntryBytes else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let existing = responseCache.removeValue(forKey: key) {
            responseCacheBytes = max(0, responseCacheBytes - existing.byteCount)
        }
        if responseCache.count >= maxResponseCacheEntries || responseCacheBytes + data.count > maxResponseCacheBytes {
            var remaining: [String: CachedEntry] = [:]
            var bytes = 0
            remaining.reserveCapacity(responseCache.count)
            for (k, v) in responseCache where v.expiresAt > now {
                remaining[k] = v
                bytes += v.byteCount
            }
            responseCache = remaining
            responseCacheBytes = bytes

            if responseCache.count >= maxResponseCacheEntries || responseCacheBytes + data.count > maxResponseCacheBytes {
                let ordered = responseCache.sorted { $0.value.lastAccessedAt < $1.value.lastAccessedAt }
                for (k, v) in ordered {
                    if responseCache.count < maxResponseCacheEntries && responseCacheBytes + data.count <= maxResponseCacheBytes {
                        break
                    }
                    responseCache.removeValue(forKey: k)
                    responseCacheBytes = max(0, responseCacheBytes - v.byteCount)
                }
            }
        }
        let entry = CachedEntry(data: data, byteCount: data.count, expiresAt: now + ttl, lastAccessedAt: now)
        responseCache[key] = entry
        responseCacheBytes += data.count
    }

    func clearResponseCache() {
        invalidateAllCaches(clearSnapshots: false)
    }

    func clearDiskSnapshots() {
        Self.removeDiskSnapshots()
    }

    private func invalidateAllCaches(clearSnapshots: Bool) {
        cacheGeneration &+= 1
        responseCache.removeAll()
        responseCacheBytes = 0
        if clearSnapshots {
            Self.removeDiskSnapshots()
        }
    }

    private func invalidateCaches(prefixes: [String], clearSnapshots: Bool = false) {
        guard !prefixes.isEmpty else {
            if clearSnapshots { Self.removeDiskSnapshots() }
            return
        }
        let keysToRemove = responseCache.keys.filter { key in
            let withoutHost: Substring
            if let pipeIdx = key.firstIndex(of: "|") {
                withoutHost = key[key.index(after: pipeIdx)...]
            } else {
                withoutHost = key[...]
            }
            return prefixes.contains { prefix in
                withoutHost.hasPrefix(prefix) || key.hasPrefix(prefix)
            }
        }
        for key in keysToRemove {
            if let removed = responseCache.removeValue(forKey: key) {
                responseCacheBytes = max(0, responseCacheBytes - removed.byteCount)
            }
        }
        if clearSnapshots {
            cacheGeneration &+= 1
            Self.removeDiskSnapshots()
        }
    }

    func invalidateResolvedMusic(platform: String, songId: String, quality: String) {
        let prefix = "resolve|\(platform.lowercased())|\(songId)|\(quality.lowercased())|"
        invalidateCaches(prefixes: [prefix])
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
        let scopedKey = "\(currentHost())|\(cacheKey)"
        if !forceRefresh, let cached = cachedData(for: scopedKey) {
            return try await decodeOffActorIfNeeded(data: cached, statusCode: 200)
        }
        let gen = cacheGeneration
        let (data, httpResponse) = try await rawRequest(method: method, path: path, queryItems: queryItems, bodyData: body)
        let decoded: T = try await decodeOffActorIfNeeded(data: data, statusCode: httpResponse.statusCode)
        if (200...299).contains(httpResponse.statusCode) && gen == cacheGeneration {
            storeCachedData(data, for: scopedKey, ttl: ttl)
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
        let res: AuthLoginData = try await requestEncodable(method: "POST", path: "/api/auth/login", body: LocalLoginRequest(account: account, password: password))
        invalidateAllCaches(clearSnapshots: false)
        return res
    }

    func register(account: String, password: String, inviteCode: String?, nickname: String?) async throws -> AuthLoginData {
        let res: AuthLoginData = try await requestEncodable(
            method: "POST",
            path: "/api/auth/register",
            body: LocalRegisterRequest(account: account, password: password, inviteCode: inviteCode, nickname: nickname)
        )
        invalidateAllCaches(clearSnapshots: false)
        return res
    }

    func logout() async throws -> LogoutData {
        let host = currentHost()
        defer {
            CookieStore.shared.clearCookies(for: host)
            cachedTokens.removeValue(forKey: host)
            for entry in inFlightTokenTasks.values {
                entry.task.cancel()
            }
            inFlightTokenTasks.removeAll()
            invalidateAllCaches(clearSnapshots: true)
        }
        return try await request(method: "POST", path: "/api/auth/logout")
    }

    func exchangeOAuth(code: String) async throws -> AuthLoginData {
        let res: AuthLoginData = try await requestEncodable(method: "POST", path: "/api/auth/app-exchange", body: AppOAuthExchangeRequest(code: code))
        invalidateAllCaches(clearSnapshots: false)
        return res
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
        let encoded = encodePathSegment(chartKey)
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
        let p = encodePathSegment(platform)
        let a = encodePathSegment(albumId)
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
        let res: FavoriteToggleData = try await requestEncodable(method: "POST", path: "/api/user/favorites/toggle", body: track.toPayload())
        invalidateCaches(prefixes: ["favorites|", "profile|"])
        return res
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
        let res: UserPlaylistDto = try await requestEncodable(method: "POST", path: "/api/user/playlists", body: PlaylistCreateRequest(name: name, description: description))
        invalidateCaches(prefixes: ["playlists|", "playlist|", "profile|"])
        return res
    }

    func updatePlaylist(id: String, name: String, description: String = "") async throws -> UserPlaylistDto {
        let encoded = encodePathSegment(id)
        let res: UserPlaylistDto = try await requestEncodable(method: "PUT", path: "/api/user/playlists/\(encoded)", body: PlaylistUpdateRequest(name: name, description: description))
        invalidateCaches(prefixes: ["playlists|", "playlist|", "profile|"])
        return res
    }

    func deletePlaylist(id: String) async throws -> PlaylistDeleteData {
        let encoded = encodePathSegment(id)
        let res: PlaylistDeleteData = try await request(method: "DELETE", path: "/api/user/playlists/\(encoded)")
        invalidateCaches(prefixes: ["playlists|", "playlist|", "profile|"])
        return res
    }

    func playlistTracks(id: String) async throws -> UserPlaylistDetailData {
        let encoded = encodePathSegment(id)
        return try await request(method: "GET", path: "/api/user/playlists/\(encoded)/tracks")
    }

    func addTracksToPlaylist(id: String, tracks: [TrackDto]) async throws -> PlaylistTracksAddData {
        let encoded = encodePathSegment(id)
        let payloads = tracks.map { $0.toPayload() }
        let req = PlaylistTracksAddRequest(track: payloads.count == 1 ? payloads.first : nil, tracks: payloads)
        let res: PlaylistTracksAddData = try await requestEncodable(method: "POST", path: "/api/user/playlists/\(encoded)/tracks", body: req)
        invalidateCaches(prefixes: ["playlists|", "playlist|", "profile|"])
        return res
    }

    func removeTrackFromPlaylist(id: String, trackKey: String) async throws -> PlaylistTrackRemoveData {
        let encoded = encodePathSegment(id)
        let res: PlaylistTrackRemoveData = try await request(
            method: "DELETE",
            path: "/api/user/playlists/\(encoded)/tracks",
            queryItems: [URLQueryItem(name: "track_key", value: trackKey)]
        )
        invalidateCaches(prefixes: ["playlists|", "playlist|", "profile|"])
        return res
    }

    func importPlaylist(url: String, name: String? = nil, description: String? = nil) async throws -> PlaylistImportData {
        let res: PlaylistImportData = try await requestEncodable(method: "POST", path: "/api/user/playlists/import", body: PlaylistImportRequest(url: url, name: name, description: description))
        invalidateCaches(prefixes: ["playlists|", "playlist|", "profile|"])
        return res
    }

    func toggleCollectPlaylist(_ req: PlaylistToggleCollectRequest) async throws -> PlaylistToggleCollectData {
        let res: PlaylistToggleCollectData = try await requestEncodable(method: "POST", path: "/api/user/playlists/toggle-collect", body: req)
        invalidateCaches(prefixes: ["playlists|", "playlist|", "profile|", "dpl|"])
        return res
    }

    func syncPlaylist(id: String, url: String? = nil) async throws -> PlaylistSyncData {
        let encoded = encodePathSegment(id)
        let res: PlaylistSyncData = try await requestEncodable(method: "POST", path: "/api/user/playlists/\(encoded)/sync", body: PlaylistSyncRequest(url: url))
        invalidateCaches(prefixes: ["playlists|", "playlist|", "profile|"])
        return res
    }

    func sharePlaylist(id: String, isPublic: Bool) async throws -> PlaylistShareData {
        let encoded = encodePathSegment(id)
        let res: PlaylistShareData = try await requestEncodable(method: "PUT", path: "/api/user/playlists/\(encoded)/share", body: PlaylistShareRequest(isPublic: isPublic))
        invalidateCaches(prefixes: ["playlists|", "playlist|"])
        return res
    }

    func startPlaylistHeal(id: String, preferredQuality: String = "sq") async throws -> PlaylistHealStartData {
        let encoded = encodePathSegment(id)
        return try await requestEncodable(
            method: "POST",
            path: "/api/user/playlists/\(encoded)/heal/start",
            body: PlaylistHealStartRequest(preferredQuality: preferredQuality, maxTracks: 200)
        )
    }

    func healProgress(jobId: String) async throws -> PlaylistHealProgressData {
        let encoded = encodePathSegment(jobId)
        return try await request(method: "GET", path: "/api/user/playlists/heal/progress/\(encoded)")
    }

    func applyPlaylistHeal(id: String, jobId: String, replacements: [PlaylistHealReplacementDto]) async throws -> PlaylistHealApplyData {
        let encoded = encodePathSegment(id)
        let res: PlaylistHealApplyData = try await requestEncodable(
            method: "POST",
            path: "/api/user/playlists/\(encoded)/heal/apply",
            body: PlaylistHealApplyRequest(jobId: jobId, replacements: replacements)
        )
        invalidateCaches(prefixes: ["playlists|", "playlist|", "resolve|"])
        return res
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
        let res: ShareCookieData = try await requestEncodable(
            method: "POST",
            path: "/api/community/share-cookie",
            body: ShareCookieRequest(platform: platform, cookie: cookie, isAnonymous: isAnonymous)
        )
        invalidateCaches(prefixes: ["resolve|", "community|", "discover|"], clearSnapshots: true)
        return res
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

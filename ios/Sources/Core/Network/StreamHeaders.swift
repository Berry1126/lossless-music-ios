import Foundation

enum StreamHeaders {
    static let mobileUserAgent = "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36"

    private static let hostReferers: [(suffix: String, referer: String)] = [
        ("qq.com", "https://y.qq.com/"),
        ("gtimg.cn", "https://y.qq.com/"),
        ("gtimg.com", "https://y.qq.com/"),
        ("163.com", "https://music.163.com/"),
        ("126.net", "https://music.163.com/"),
        ("127.net", "https://music.163.com/"),
        ("kugou.com", "https://www.kugou.com/"),
        ("kugou.net", "https://www.kugou.com/"),
        ("bilibili.com", "https://www.bilibili.com/"),
        ("bilivideo.com", "https://www.bilibili.com/"),
        ("bilivideo.cn", "https://www.bilibili.com/"),
        ("biliapi.net", "https://www.bilibili.com/")
    ]

    static func referer(for urlString: String, explicitReferer: String? = nil) -> String? {
        if let explicitReferer = explicitReferer?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicitReferer.isEmpty {
            return explicitReferer
        }
        if urlString.contains("dl.stream.qqmusic.qq.com") {
            return "https://y.qq.com/"
        }
        guard let url = URL(string: urlString),
              let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) else {
            return nil
        }
        for entry in hostReferers {
            if host == entry.suffix || host.hasSuffix(".\(entry.suffix)") {
                return entry.referer
            }
        }
        return nil
    }

    static func upstreamHTTPHeaders(for urlString: String, explicitReferer: String? = nil) -> [String: String] {
        var headers: [String: String] = [
            "User-Agent": mobileUserAgent,
            "Accept-Encoding": "identity"
        ]
        if let ref = referer(for: urlString, explicitReferer: explicitReferer) {
            headers["Referer"] = ref
        }
        return headers
    }

    static func buildDownloadProxyURL(
        baseURL: String,
        token: String,
        filename: String? = nil,
        inline: Bool,
        embedTags: Bool = true,
        trackKey: String? = nil
    ) -> URL? {
        let trimmedBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path: String
        if let filename = filename?.trimmingCharacters(in: .whitespacesAndNewlines), !filename.isEmpty {
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#;&=+%"))
            let encoded = filename.addingPercentEncoding(withAllowedCharacters: allowed) ?? filename
            path = "/api/download/\(encoded)"
        } else {
            path = "/api/download"
        }

        guard var components = URLComponents(string: trimmedBase + path) else {
            return nil
        }
        var items = [
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "inline", value: inline ? "true" : "false")
        ]
        if embedTags && !inline {
            items.append(URLQueryItem(name: "embed_tags", value: "true"))
        }
        if let trackKey = trackKey?.trimmingCharacters(in: .whitespacesAndNewlines), !trackKey.isEmpty {
            items.append(URLQueryItem(name: "track_key", value: trackKey))
        }
        components.queryItems = items
        return components.url
    }
}

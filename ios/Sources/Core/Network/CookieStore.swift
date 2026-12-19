import Foundation
import Security

private struct StoredCookieRecord: Codable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let expiresTimestamp: Double?
    let isSecure: Bool
    let isHTTPOnly: Bool
}

final class CookieStore {
    static let shared = CookieStore()

    private let service = "com.dlmusic.lossless.ios.keystore"
    private let cookiesAccount = "dl_music_secure_cookies_v1"
    private let tokenAccountPrefix = "dl_music_client_token_"
    private let fallbackCookiesKey = "dl_music_fallback_cookies_v1"
    private let fallbackTokenPrefix = "dl_music_fallback_token_"
    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.dlmusic.lossless.cookiestore.io", qos: .utility)

    private init() {
        hydrateSharedCookieStorage()
    }

    func hydrateSharedCookieStorage() {
        let records = loadCookieRecords()
        let now = Date()
        let existing = HTTPCookieStorage.shared.cookies ?? []
        for record in records {
            if let exp = record.expiresTimestamp, Date(timeIntervalSince1970: exp) <= now {
                continue
            }
            let hasNewer = existing.contains { c in
                c.name == record.name &&
                c.domain.caseInsensitiveCompare(record.domain) == .orderedSame &&
                c.path == record.path &&
                (c.expiresDate == nil || c.expiresDate! > now)
            }
            if hasNewer {
                continue
            }
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: record.name,
                .value: record.value,
                .domain: record.domain,
                .path: record.path
            ]
            if let exp = record.expiresTimestamp {
                props[.expires] = Date(timeIntervalSince1970: exp)
            }
            if record.isSecure {
                props[.secure] = "TRUE"
            }
            if let cookie = HTTPCookie(properties: props) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }

    func persistCookiesFromSharedStorage(for host: String? = nil) {
        let allCookies = HTTPCookieStorage.shared.cookies ?? []
        let now = Date()
        let filtered = allCookies.filter { cookie in
            if let exp = cookie.expiresDate, exp <= now {
                return false
            }
            if let host = host, !host.isEmpty {
                let cDomain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                let target = host.lowercased()
                return target == cDomain || target.hasSuffix(".\(cDomain)")
            }
            return true
        }
        let records = filtered.map { cookie in
            StoredCookieRecord(
                name: cookie.name,
                value: cookie.value,
                domain: cookie.domain,
                path: cookie.path,
                expiresTimestamp: cookie.expiresDate?.timeIntervalSince1970,
                isSecure: cookie.isSecure,
                isHTTPOnly: cookie.isHTTPOnly
            )
        }
        ioQueue.async { [weak self] in
            guard let self = self, let data = try? JSONEncoder().encode(records) else { return }
            self.saveKeychainData(data, account: self.cookiesAccount, fallbackKey: self.fallbackCookiesKey)
        }
    }

    func syncCookies(from response: HTTPURLResponse, url: URL) {
        guard let fields = response.allHeaderFields as? [String: String] else { return }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        guard !cookies.isEmpty else { return }
        for cookie in cookies {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
        persistCookiesFromSharedStorage()
    }

    func cookieHeader(for url: URL) -> String? {
        let cookies = HTTPCookieStorage.shared.cookies(for: url) ?? []
        let valid = cookies.filter { cookie in
            if let exp = cookie.expiresDate {
                return exp > Date()
            }
            return true
        }
        guard !valid.isEmpty else { return nil }
        return valid.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    func clearCookies(for host: String) {
        let target = host.lowercased()
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        for cookie in cookies {
            let cDomain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            if target == cDomain || target.hasSuffix(".\(cDomain)") || cDomain.isEmpty {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        deleteKeychainData(account: cookiesAccount, fallbackKey: fallbackCookiesKey)
        persistCookiesFromSharedStorage()
    }

    func saveClientToken(_ token: String, for host: String) {
        guard let data = token.data(using: .utf8) else { return }
        let normalized = host.lowercased()
        saveKeychainData(data, account: tokenAccountPrefix + normalized, fallbackKey: fallbackTokenPrefix + normalized)
    }

    func loadClientToken(for host: String) -> String? {
        let normalized = host.lowercased()
        guard let data = loadKeychainData(account: tokenAccountPrefix + normalized, fallbackKey: fallbackTokenPrefix + normalized) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func clearClientToken(for host: String) {
        let normalized = host.lowercased()
        deleteKeychainData(account: tokenAccountPrefix + normalized, fallbackKey: fallbackTokenPrefix + normalized)
    }

    private func loadCookieRecords() -> [StoredCookieRecord] {
        guard let data = loadKeychainData(account: cookiesAccount, fallbackKey: fallbackCookiesKey),
              let records = try? JSONDecoder().decode([StoredCookieRecord].self, from: data) else {
            return []
        }
        return records
    }

    private func saveKeychainData(_ data: Data, account: String, fallbackKey: String) {
        lock.lock()
        defer { lock.unlock() }

        UserDefaults.standard.set(data, forKey: fallbackKey)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func loadKeychainData(account: String, fallbackKey: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return data
        }
        return UserDefaults.standard.data(forKey: fallbackKey)
    }

    private func deleteKeychainData(account: String, fallbackKey: String) {
        lock.lock()
        defer { lock.unlock() }

        UserDefaults.standard.removeObject(forKey: fallbackKey)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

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
    private let lock = NSLock()

    private init() {
        hydrateSharedCookieStorage()
    }

    func hydrateSharedCookieStorage() {
        let records = loadCookieRecords()
        let now = Date()
        for record in records {
            if let exp = record.expiresTimestamp, Date(timeIntervalSince1970: exp) <= now {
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
        if let data = try? JSONEncoder().encode(records) {
            saveKeychainData(data, account: cookiesAccount)
        }
    }

    func syncCookies(from response: HTTPURLResponse, url: URL) {
        if let fields = response.allHeaderFields as? [String: String] {
            let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
            for cookie in cookies {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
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
        persistCookiesFromSharedStorage()
    }

    func saveClientToken(_ token: String, for host: String) {
        guard let data = token.data(using: .utf8) else { return }
        saveKeychainData(data, account: tokenAccountPrefix + host.lowercased())
    }

    func loadClientToken(for host: String) -> String? {
        guard let data = loadKeychainData(account: tokenAccountPrefix + host.lowercased()) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func clearClientToken(for host: String) {
        deleteKeychainData(account: tokenAccountPrefix + host.lowercased())
    }

    private func loadCookieRecords() -> [StoredCookieRecord] {
        guard let data = loadKeychainData(account: cookiesAccount),
              let records = try? JSONDecoder().decode([StoredCookieRecord].self, from: data) else {
            return []
        }
        return records
    }

    private func saveKeychainData(_ data: Data, account: String) {
        lock.lock()
        defer { lock.unlock() }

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

    private func loadKeychainData(account: String) -> Data? {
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
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    private func deleteKeychainData(account: String) {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

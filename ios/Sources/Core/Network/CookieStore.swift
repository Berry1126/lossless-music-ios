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
    private var hasLoadedCookies = false
    private var cachedCookieRecords: [StoredCookieRecord] = []
    private var lastPersistedCookiesData: Data?
    private var cachedTokenData: [String: Data] = [:]
    private var cookieGeneration: UInt64 = 0

    private init() {
        hydrateSharedCookieStorage()
    }

    func hydrateSharedCookieStorage() {
        let records: [StoredCookieRecord]
        lock.lock()
        if hasLoadedCookies {
            records = cachedCookieRecords
            lock.unlock()
        } else {
            lock.unlock()
            let loaded = loadCookieRecords()
            lock.lock()
            if !hasLoadedCookies {
                cachedCookieRecords = loaded
                hasLoadedCookies = true
            }
            records = cachedCookieRecords
            lock.unlock()
        }

        guard !records.isEmpty else { return }
        let now = Date()
        let existing = HTTPCookieStorage.shared.cookies ?? []
        for record in records {
            if let exp = record.expiresTimestamp, Date(timeIntervalSince1970: exp) <= now {
                continue
            }
            let hasNewer = existing.contains { c in
                guard c.name == record.name,
                      c.domain.caseInsensitiveCompare(record.domain) == .orderedSame,
                      c.path == record.path else {
                    return false
                }
                if let exp = c.expiresDate {
                    return exp > now
                }
                return true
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
        let normalizedHost = host?.lowercased()
        let filtered = allCookies.filter { cookie in
            if let exp = cookie.expiresDate, exp <= now {
                return false
            }
            if let target = normalizedHost, !target.isEmpty {
                let cDomain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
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
        lock.lock()
        let gen = cookieGeneration
        cachedCookieRecords = records
        hasLoadedCookies = true
        lock.unlock()

        ioQueue.async { [weak self] in
            guard let self = self,
                  let data = try? JSONEncoder().encode(records) else { return }
            self.saveKeychainData(
                data,
                account: self.cookiesAccount,
                fallbackKey: self.fallbackCookiesKey,
                expectedCookieGeneration: gen
            )
        }
    }

    func syncCookies(from response: HTTPURLResponse, url: URL) {
        var fields: [String: String] = [:]
        fields.reserveCapacity(response.allHeaderFields.count)
        for (k, v) in response.allHeaderFields {
            if let ks = k as? String {
                fields[ks] = "\(v)"
            }
        }
        guard !fields.isEmpty else { return }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        guard !cookies.isEmpty else { return }

        let existing = HTTPCookieStorage.shared.cookies(for: url) ?? []
        var changed = false
        for cookie in cookies {
            let matchesExisting = existing.contains { old in
                old.name == cookie.name &&
                old.value == cookie.value &&
                old.domain.caseInsensitiveCompare(cookie.domain) == .orderedSame &&
                old.path == cookie.path &&
                old.isSecure == cookie.isSecure &&
                old.expiresDate == cookie.expiresDate
            }
            if !matchesExisting {
                HTTPCookieStorage.shared.setCookie(cookie)
                changed = true
            }
        }
        if changed {
            persistCookiesFromSharedStorage()
        }
    }

    func cookieHeader(for url: URL) -> String? {
        let cookies = HTTPCookieStorage.shared.cookies(for: url) ?? []
        let now = Date()
        let valid = cookies.filter { cookie in
            if let exp = cookie.expiresDate {
                return exp > now
            }
            return true
        }
        guard !valid.isEmpty else { return nil }
        return valid.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    func clearCookies(for host: String) {
        let target = host.lowercased()
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        var remainingCount = 0
        for cookie in cookies {
            let cDomain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            if target == cDomain || target.hasSuffix(".\(cDomain)") || cDomain.isEmpty {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            } else {
                remainingCount += 1
            }
        }
        lock.lock()
        cookieGeneration &+= 1
        lastPersistedCookiesData = nil
        cachedCookieRecords = []
        hasLoadedCookies = true
        lock.unlock()

        deleteKeychainData(account: cookiesAccount, fallbackKey: fallbackCookiesKey)
        if remainingCount > 0 {
            persistCookiesFromSharedStorage()
        }
    }

    func saveClientToken(_ token: String, for host: String) {
        guard let data = token.data(using: .utf8) else { return }
        let normalized = host.lowercased()
        lock.lock()
        if cachedTokenData[normalized] == data {
            lock.unlock()
            return
        }
        cachedTokenData[normalized] = data
        lock.unlock()
        saveKeychainData(data, account: tokenAccountPrefix + normalized, fallbackKey: fallbackTokenPrefix + normalized)
    }

    func loadClientToken(for host: String) -> String? {
        let normalized = host.lowercased()
        lock.lock()
        if let cached = cachedTokenData[normalized] {
            lock.unlock()
            return String(data: cached, encoding: .utf8)
        }
        lock.unlock()

        guard let data = loadKeychainData(account: tokenAccountPrefix + normalized, fallbackKey: fallbackTokenPrefix + normalized) else {
            return nil
        }
        lock.lock()
        cachedTokenData[normalized] = data
        lock.unlock()
        return String(data: data, encoding: .utf8)
    }

    func clearClientToken(for host: String) {
        let normalized = host.lowercased()
        lock.lock()
        cachedTokenData.removeValue(forKey: normalized)
        lock.unlock()
        deleteKeychainData(account: tokenAccountPrefix + normalized, fallbackKey: fallbackTokenPrefix + normalized)
    }

    private func loadCookieRecords() -> [StoredCookieRecord] {
        guard let data = loadKeychainData(account: cookiesAccount, fallbackKey: fallbackCookiesKey),
              let records = try? JSONDecoder().decode([StoredCookieRecord].self, from: data) else {
            return []
        }
        lock.lock()
        lastPersistedCookiesData = data
        lock.unlock()
        return records
    }

    private func saveKeychainData(_ data: Data, account: String, fallbackKey: String, expectedCookieGeneration: UInt64? = nil) {
        lock.lock()
        defer { lock.unlock() }

        if let expected = expectedCookieGeneration {
            if expected != cookieGeneration || data == lastPersistedCookiesData {
                return
            }
            lastPersistedCookiesData = data
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        var status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        if status == errSecSuccess {
            if UserDefaults.standard.object(forKey: fallbackKey) != nil {
                UserDefaults.standard.removeObject(forKey: fallbackKey)
            }
        } else {
            UserDefaults.standard.set(data, forKey: fallbackKey)
        }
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

import Foundation
import CryptoKit
import Security

enum RequestSigner {
    static let defaultBaseURL = "https://dl.74520.xyz"
    static let defaultHost = "dl.74520.xyz"
    static let appClient = "ios"
    static var appVersionCode: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
    }

    private static let encodedProofBytes: [UInt8] = [
        15, 16, 224, 193, 206, 174, 181, 144, 156, 109, 113, 121, 71, 58, 54, 5,
        29, 211, 235, 159, 224, 233, 135, 198, 98, 44, 70, 4, 34, 111, 11, 75,
        239, 170, 157, 141, 170
    ]

    static let proofKey: String = {
        var decoded = [UInt8](repeating: 0, count: encodedProofBytes.count)
        for i in 0..<encodedProofBytes.count {
            decoded[i] = encodedProofBytes[i] ^ UInt8((i * 17 + 107) & 0xFF)
        }
        return String(bytes: decoded, encoding: .utf8) ?? ""
    }()

    private static let nonceAlphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")

    static func generateNonce(length: Int = 16) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        let status = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        if status == errSecSuccess {
            return String(bytes.map { nonceAlphabet[Int($0) % nonceAlphabet.count] })
        }
        return String((0..<length).map { _ in nonceAlphabet.randomElement() ?? "a" })
    }

    static func hmacSHA256Hex(key: String, message: String) -> String {
        let symmetricKey = SymmetricKey(data: Data(key.utf8))
        let signature = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: symmetricKey)
        return signature.map { String(format: "%02x", $0) }.joined()
    }

    static func signRequest(token: String, method: String, path: String, timestamp: Int64, nonce: String) -> String {
        let trimmedMethod = method.trimmingCharacters(in: .whitespacesAndNewlines)
        let upperMethod = trimmedMethod.isEmpty ? "GET" : trimmedMethod.uppercased()
        let normalizedPath = path.isEmpty ? "/" : path
        let payload = "\(upperMethod)\n\(normalizedPath)\n\(timestamp)\n\(nonce)"
        return hmacSHA256Hex(key: token, message: payload)
    }

    static func signAppProof(token: String, timestamp: Int64, nonce: String, versionCode: Int = appVersionCode) -> String {
        let payload = "\(appClient)\n\(versionCode)\n\(token)\n\(timestamp)\n\(nonce)"
        return hmacSHA256Hex(key: proofKey, message: payload)
    }

    static func signedHeaders(token: String?, method: String, path: String, timestamp: Int64? = nil, nonce: String? = nil) -> [String: String] {
        var headers: [String: String] = [
            "X-App-Client": appClient,
            "X-App-Version-Code": "\(appVersionCode)"
        ]
        guard let token = token?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            return headers
        }
        let ts = timestamp ?? Int64(Date().timeIntervalSince1970)
        let n = nonce ?? generateNonce()
        headers["X-Client-Token"] = token
        headers["X-Request-Time"] = "\(ts)"
        headers["X-Request-Nonce"] = n
        headers["X-Request-Sign"] = signRequest(token: token, method: method, path: path, timestamp: ts, nonce: n)
        headers["X-App-Proof"] = signAppProof(token: token, timestamp: ts, nonce: n)
        return headers
    }
}

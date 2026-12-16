import Foundation

struct ApiEnvelope<T: Decodable>: Decodable {
    let code: Int?
    let msg: String?
    let data: T?
    let token: String?
    let detail: String?

    enum CodingKeys: String, CodingKey {
        case code, msg, data, token, detail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.decodeLossyIntIfPresent(forKey: .code)
        msg = c.decodeLossyStringIfPresent(forKey: .msg)
        data = try? c.decodeIfPresent(T.self, forKey: .data)
        token = c.decodeLossyStringIfPresent(forKey: .token)
        detail = c.decodeLossyStringIfPresent(forKey: .detail)
    }
}

struct TokenResponse: Codable {
    let code: Int?
    let token: String?

    enum CodingKeys: String, CodingKey {
        case code, token
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.decodeLossyIntIfPresent(forKey: .code)
        token = c.decodeLossyStringIfPresent(forKey: .token)
    }
}

extension KeyedDecodingContainer {
    func decodeLossyStringIfPresent(forKey key: Key) -> String? {
        if let v = try? decodeIfPresent(String.self, forKey: key) {
            return v
        }
        if let v = try? decodeIfPresent(Int64.self, forKey: key) {
            return String(v)
        }
        if let v = try? decodeIfPresent(Double.self, forKey: key) {
            if v.truncatingRemainder(dividingBy: 1) == 0 {
                return String(Int64(v))
            }
            return String(v)
        }
        if let v = try? decodeIfPresent(Bool.self, forKey: key) {
            return v ? "true" : "false"
        }
        return nil
    }

    func decodeLossyIntIfPresent(forKey key: Key) -> Int? {
        if let v = try? decodeIfPresent(Int.self, forKey: key) {
            return v
        }
        if let v = try? decodeIfPresent(Double.self, forKey: key) {
            return Int(v)
        }
        if let v = try? decodeIfPresent(String.self, forKey: key) {
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = Int(trimmed) { return i }
            if let d = Double(trimmed) { return Int(d) }
        }
        if let v = try? decodeIfPresent(Bool.self, forKey: key) {
            return v ? 1 : 0
        }
        return nil
    }

    func decodeLossyDoubleIfPresent(forKey key: Key) -> Double? {
        if let v = try? decodeIfPresent(Double.self, forKey: key) {
            return v
        }
        if let v = try? decodeIfPresent(Int.self, forKey: key) {
            return Double(v)
        }
        if let v = try? decodeIfPresent(String.self, forKey: key) {
            return Double(v.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    func decodeLossyBoolIfPresent(forKey key: Key) -> Bool? {
        if let v = try? decodeIfPresent(Bool.self, forKey: key) {
            return v
        }
        if let v = try? decodeIfPresent(Int.self, forKey: key) {
            return v != 0
        }
        if let v = try? decodeIfPresent(String.self, forKey: key) {
            let lower = v.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["1", "true", "yes"].contains(lower) { return true }
            if ["0", "false", "no"].contains(lower) { return false }
        }
        return nil
    }
}

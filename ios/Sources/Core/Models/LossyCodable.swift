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
        guard contains(key), (try? decodeNil(forKey: key)) != true else {
            return nil
        }
        if let v = try? decode(String.self, forKey: key) {
            return v
        }
        if let v = try? decode(Int64.self, forKey: key) {
            return String(v)
        }
        if let v = try? decode(Double.self, forKey: key), v.isFinite {
            if v.truncatingRemainder(dividingBy: 1) == 0, let intVal = Int64(exactly: v) {
                return String(intVal)
            }
            return String(v)
        }
        if let v = try? decode(Bool.self, forKey: key) {
            return v ? "true" : "false"
        }
        return nil
    }

    func decodeLossyIntIfPresent(forKey key: Key) -> Int? {
        guard contains(key), (try? decodeNil(forKey: key)) != true else {
            return nil
        }
        if let v = try? decode(Int.self, forKey: key) {
            return v
        }
        if let v = try? decode(Double.self, forKey: key), v.isFinite,
           let i = Int(exactly: v.rounded(.towardZero)) {
            return i
        }
        if let v = try? decode(String.self, forKey: key) {
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = Int(trimmed) { return i }
            if let d = Double(trimmed), d.isFinite,
               let i = Int(exactly: d.rounded(.towardZero)) {
                return i
            }
        }
        if let v = try? decode(Bool.self, forKey: key) {
            return v ? 1 : 0
        }
        return nil
    }

    func decodeLossyInt64IfPresent(forKey key: Key) -> Int64? {
        guard contains(key), (try? decodeNil(forKey: key)) != true else {
            return nil
        }
        if let v = try? decode(Int64.self, forKey: key) {
            return v
        }
        if let v = try? decode(Double.self, forKey: key), v.isFinite,
           let i = Int64(exactly: v.rounded(.towardZero)) {
            return i
        }
        if let v = try? decode(String.self, forKey: key) {
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = Int64(trimmed) { return i }
            if let d = Double(trimmed), d.isFinite,
               let i = Int64(exactly: d.rounded(.towardZero)) {
                return i
            }
        }
        if let v = try? decode(Bool.self, forKey: key) {
            return v ? 1 : 0
        }
        return nil
    }

    func decodeLossyDoubleIfPresent(forKey key: Key) -> Double? {
        guard contains(key), (try? decodeNil(forKey: key)) != true else {
            return nil
        }
        if let v = try? decode(Double.self, forKey: key), v.isFinite {
            return v
        }
        if let v = try? decode(Int64.self, forKey: key) {
            return Double(v)
        }
        if let v = try? decode(String.self, forKey: key) {
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if let d = Double(trimmed), d.isFinite {
                return d
            }
        }
        return nil
    }

    func decodeLossyBoolIfPresent(forKey key: Key) -> Bool? {
        guard contains(key), (try? decodeNil(forKey: key)) != true else {
            return nil
        }
        if let v = try? decode(Bool.self, forKey: key) {
            return v
        }
        if let v = try? decode(Int64.self, forKey: key) {
            return v != 0
        }
        if let v = try? decode(Double.self, forKey: key), v.isFinite {
            return v != 0
        }
        if let v = try? decode(String.self, forKey: key) {
            let lower = v.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["1", "true", "yes"].contains(lower) { return true }
            if ["0", "false", "no"].contains(lower) { return false }
        }
        return nil
    }
}

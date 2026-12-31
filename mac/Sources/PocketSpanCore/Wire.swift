import CryptoKit
import Foundation

public enum Wire {
    public static let version = 1
    public static let maxFrame = 4 * 1024 * 1024
    public static let maxFrameBeforeAuth = 4096
    public static let maxText = 1024 * 1024
    static let jsonFrame: UInt8 = 1

    public static func encode(_ m: Message) throws -> Data {
        let body = try JSONEncoder().encode(m)
        var n = UInt32(body.count + 1).bigEndian
        var out = Data(bytes: &n, count: 4)
        out.append(jsonFrame)
        out.append(body)
        return out
    }

    /// Возвращает nil, если длина недопустима.
    static func frameLength(_ header: Data, authorized: Bool) -> Int? {
        guard header.count == 4 else { return nil }
        let n = header.reduce(0) { $0 << 8 | Int($1) }
        return n >= 2 && n <= (authorized ? maxFrame : maxFrameBeforeAuth) ? n : nil
    }

    static func decode(_ frame: Data) -> Message? {
        guard frame.first == jsonFrame else { return nil }
        return try? JSONDecoder().decode(Message.self, from: Data(frame.dropFirst()))
    }
}

public struct Message: Codable, Equatable {
    public var t: String
    public var v: Int?
    public var id: String?
    public var text: String?
    public var sensitive: Bool?
    public var secret: String?
    public var name: String?
    public var code: String?

    public init(_ t: String, v: Int? = nil, id: String? = nil, text: String? = nil, sensitive: Bool? = nil,
                secret: String? = nil, name: String? = nil, code: String? = nil) {
        self.t = t; self.v = v; self.id = id; self.text = text; self.sensitive = sensitive
        self.secret = secret; self.name = name; self.code = code
    }
}

public extension Data {
    var base64url: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(base64url s: String) {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        self.init(base64Encoded: t)
    }
    var hex: String { map { String(format: "%02x", $0) }.joined() }
    var sha256: Data { Data(SHA256.hash(data: self)) }
}

/// Одноразовое приглашение к сопряжению, которое показывается QR-кодом.
public struct PairingOffer: Equatable {
    public let hosts: [String]
    public let port: UInt16
    public let fingerprint: Data
    public let secret: Data
    public let name: String
    public let expires: Date

    public var uri: String {
        var c = URLComponents()
        c.scheme = "pocketspan"; c.host = "pair"
        c.queryItems = [
            .init(name: "v", value: String(Wire.version)), .init(name: "h", value: hosts.joined(separator: ",")),
            .init(name: "p", value: String(port)), .init(name: "f", value: fingerprint.base64url),
            .init(name: "s", value: secret.base64url), .init(name: "n", value: name),
        ]
        return c.string!
    }
}

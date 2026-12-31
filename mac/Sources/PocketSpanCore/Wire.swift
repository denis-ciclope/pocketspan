import CryptoKit
import Foundation

/// One protocol message, with binary data attached if `data` is set. A field of the wrong type reads as nil.
public struct Message {
    public let t: String
    public let fields: [String: Any]
    public let data: Data?

    public init(_ t: String, _ values: [String: Any] = [:], data: Data? = nil) {
        self.t = t; self.data = data
        fields = values.merging(["t": t]) { $1 }
    }

    init?(fields: [String: Any], data: Data? = nil) {
        guard let t = fields["t"] as? String else { return nil }
        self.t = t; self.fields = fields; self.data = data
    }

    public func str(_ name: String) -> String? { fields[name] as? String }
    public func int(_ name: String) -> Int? { Self.int(fields[name]) }
    public func bool(_ name: String) -> Bool? { fields[name].flatMap { Self.isBool($0) ? $0 as? Bool : nil } }
    /// Reads an object of numbers, such as `modules`.
    public func ints(_ name: String) -> [String: Int]? {
        (fields[name] as? [String: Any])?.compactMapValues(Self.int)
    }

    private static func int(_ v: Any?) -> Int? { v.flatMap { isBool($0) ? nil : $0 as? Int } }
    /// Foundation reads JSON `true` and `1` as the same kind of object, so they are told apart here.
    private static func isBool(_ v: Any) -> Bool { CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID() }
}

/// Message framing, see docs/PROTOCOL.md.
public enum Wire {
    public static let version = 2
    /// The oldest protocol this program still talks to.
    public static let minVersion = 2
    static let maxFrame = 4 * 1024 * 1024
    static let maxFrameBeforeAuth = 4096
    private static let jsonFrame: UInt8 = 1
    private static let dataFrame: UInt8 = 2

    static func encode(_ m: Message) throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: m.fields)
        guard let data = m.data else { return size(body.count + 1) + [jsonFrame] + body }
        return size(5 + body.count + data.count) + [dataFrame] + size(body.count) + body + data
    }

    private static func size(_ n: Int) -> Data {
        var big = UInt32(n).bigEndian
        return Data(bytes: &big, count: 4)
    }

    /// Returns nil if the length is not allowed.
    static func frameLength(_ header: Data, authorized: Bool) -> Int? {
        guard header.count == 4 else { return nil }
        let n = header.reduce(0) { $0 << 8 | Int($1) }
        return n >= 2 && n <= (authorized ? maxFrame : maxFrameBeforeAuth) ? n : nil
    }

    /// `frame` is everything after the length.
    static func decode(_ frame: Data) -> Message? {
        switch frame.first {
        case jsonFrame: return parse(Data(frame.dropFirst()), nil)
        case dataFrame:
            let content = Data(frame.dropFirst())
            guard content.count >= 4 else { return nil }
            let n = content.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard n <= content.count - 4 else { return nil }
            return parse(content.subdata(in: 4..<4 + n), content.subdata(in: 4 + n..<content.count))
        default: return nil
        }
    }

    private static func parse(_ body: Data, _ data: Data?) -> Message? {
        guard let text = String(data: body, encoding: .utf8),
              let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
        return Message(fields: o, data: data)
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

/// A one-time invitation to pair, shown as a QR code.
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

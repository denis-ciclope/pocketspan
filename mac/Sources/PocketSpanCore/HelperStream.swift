import Foundation

/// Splits the helper's output into records. The format is described in clipboard-helper/…/Main.java.
struct HelperStream {
    enum Record: Equatable { case heartbeat, clip(Clip) }
    struct Broken: Error {}

    private static let magic = Data("PSH1".utf8)
    private static let maxRecord = ClipboardModule.maxImage + 256
    private var buffer = Data()
    private var started = false

    mutating func add(_ d: Data) throws -> [Record] {
        buffer.append(d)
        if !started {
            guard buffer.count >= 4 else { return [] }
            guard buffer.prefix(4) == Self.magic else { throw Broken() }
            buffer = Data(buffer.dropFirst(4))
            started = true
        }
        var out: [Record] = []
        while buffer.count >= 5 {
            let kind = buffer[buffer.startIndex]
            let n = buffer.dropFirst().prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard n <= Self.maxRecord else { throw Broken() }
            guard buffer.count >= 5 + n else { break }
            let content = Data(buffer.dropFirst(5).prefix(n))
            buffer = Data(buffer.dropFirst(5 + n))
            if let r = Self.record(kind, content) { out.append(r) }
        }
        return out
    }

    private static func record(_ kind: UInt8, _ c: Data) -> Record? {
        switch kind {
        case UInt8(ascii: "H"): return .heartbeat
        case UInt8(ascii: "T"):
            guard c.count <= ClipboardModule.maxText, let s = String(data: c, encoding: .utf8) else { return nil }
            return .clip(.text(s))
        case UInt8(ascii: "I"):
            guard let n = c.first.map(Int.init), c.count > 1 + n,
                  let mime = String(data: c.dropFirst().prefix(n), encoding: .utf8),
                  ClipboardModule.imageTypes.contains(mime) else { return nil }
            return .clip(.image(mime: mime, data: Data(c.dropFirst(1 + n))))
        default: return nil
        }
    }
}

import Foundation

public enum SendResult { case sent, unavailable, tooLong, noAnswer }

/// Something that was copied.
public enum Clip: Equatable {
    case text(String)
    case image(mime: String, data: Data)
}

/// Puts text and images on the other device's clipboard.
public final class ClipboardModule: Module {
    public static let maxText = 1024 * 1024
    public static let maxImage = 20 * 1024 * 1024
    public static let imageTypes: Set<String> = ["image/png", "image/jpeg", "image/webp", "image/gif"]
    private static let chunk = 256 * 1024

    public let name = "clipboard"
    /// 2 added images.
    public let version = 2
    public let messages: Set<String> = ["clipboard.set", "clipboard.image", "clipboard.chunk", "clipboard.ack"]
    public let permissions: [String] = []

    struct IncomingText: Equatable { let id: String; let text: String; let sensitive: Bool }
    struct IncomingImage: Equatable { let id: String; let mime: String; let size: Int; let sensitive: Bool }

    private let queue: DispatchQueue
    private let apply: (Clip, Bool) -> Void
    private var send: ((Message) -> Void)?
    private var peerVersion = 0
    private var waiting: [String: (SendResult) -> Void] = [:]
    private var partial: (info: IncomingImage, data: Data)?

    /// `apply` puts what was received on this device's clipboard; the flag says whether it is a secret.
    public init(queue: DispatchQueue, apply: @escaping (Clip, Bool) -> Void) {
        self.queue = queue; self.apply = apply
    }

    public func connected(peerVersion: Int, send: @escaping (Message) -> Void) {
        self.send = send; self.peerVersion = peerVersion
    }

    public func disconnected() {
        send = nil
        partial = nil
        let lost = waiting.values
        waiting = [:]
        lost.forEach { $0(.noAnswer) }
    }

    /// Can be called from any queue. `done` gets `.sent` once the other device has it on its clipboard.
    public func send(_ clip: Clip, sensitive: Bool, done: @escaping (SendResult) -> Void) {
        queue.async {
            guard let send = self.send else { return done(.unavailable) }
            let id = UUID().uuidString
            var timeout = 5.0
            switch clip {
            case .text(let text):
                guard text.utf8.count <= Self.maxText else { return done(.tooLong) }
                self.waiting[id] = done
                send(Message("clipboard.set", ["id": id, "text": text, "sensitive": sensitive]))
            case .image(let mime, let data):
                guard self.peerVersion >= 2, Self.imageTypes.contains(mime), !data.isEmpty else { return done(.unavailable) }
                guard data.count <= Self.maxImage else { return done(.tooLong) }
                self.waiting[id] = done
                timeout = 30
                send(Message("clipboard.image", ["id": id, "mime": mime, "size": data.count, "sensitive": sensitive]))
                for from in stride(from: 0, to: data.count, by: Self.chunk) {
                    let part = data.dropFirst(from).prefix(Self.chunk)
                    send(Message("clipboard.chunk", ["id": id], data: Data(part)))
                }
            }
            self.queue.asyncAfter(deadline: .now() + timeout) { self.waiting.removeValue(forKey: id)?(.noAnswer) }
        }
    }

    public func receive(_ m: Message) {
        switch m.t {
        case "clipboard.ack":
            if let id = m.str("id") { waiting.removeValue(forKey: id)?(.sent) }
        case "clipboard.set":
            guard let c = Self.parseText(m) else { return }
            partial = nil // something newer was copied
            accept(c.id, .text(c.text), c.sensitive)
        case "clipboard.image":
            partial = Self.parseImage(m).map { ($0, Data(capacity: $0.size)) }
        case "clipboard.chunk":
            guard let p = partial, let d = m.data, m.str("id") == p.info.id else { return }
            guard d.count <= p.info.size - p.data.count else { partial = nil; return }
            partial!.data.append(d)
            guard partial!.data.count == p.info.size else { return }
            let data = partial!.data
            partial = nil
            accept(p.info.id, .image(mime: p.info.mime, data: data), p.info.sensitive)
        default: break
        }
    }

    private func accept(_ id: String, _ clip: Clip, _ sensitive: Bool) {
        apply(clip, sensitive)
        send?(Message("clipboard.ack", ["id": id]))
    }

    static func parseText(_ m: Message) -> IncomingText? {
        guard let id = m.str("id"), let text = m.str("text"), text.utf8.count <= maxText,
              let secret = sensitive(m) else { return nil }
        return IncomingText(id: id, text: text, sensitive: secret)
    }

    static func parseImage(_ m: Message) -> IncomingImage? {
        guard let id = m.str("id"), let mime = m.str("mime"), imageTypes.contains(mime),
              let size = m.int("size"), (1...maxImage).contains(size), let secret = sensitive(m) else { return nil }
        return IncomingImage(id: id, mime: mime, size: size, sensitive: secret)
    }

    private static func sensitive(_ m: Message) -> Bool? { m.fields["sensitive"] == nil ? false : m.bool("sensitive") }
}

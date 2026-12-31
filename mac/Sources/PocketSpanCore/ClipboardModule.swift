import Foundation

public enum SendResult { case sent, unavailable, tooLong, noAnswer }

/// Sends text to the other device's clipboard.
public final class ClipboardModule: Module {
    public static let maxBytes = 1024 * 1024
    public let name = "clipboard"
    public let version = 1
    public let messages: Set<String> = ["clipboard.set", "clipboard.ack"]
    public let permissions: [String] = []

    struct Incoming: Equatable { let id: String; let text: String; let sensitive: Bool }

    private let queue: DispatchQueue
    private let apply: (String, Bool) -> Void
    private var send: ((Message) -> Void)?
    private var waiting: [String: (SendResult) -> Void] = [:]

    /// `apply` puts received text on this device's clipboard; the flag says whether it is a secret.
    public init(queue: DispatchQueue, apply: @escaping (String, Bool) -> Void) {
        self.queue = queue; self.apply = apply
    }

    public func connected(peerVersion: Int, send: @escaping (Message) -> Void) { self.send = send }

    public func disconnected() {
        send = nil
        let lost = waiting.values
        waiting = [:]
        lost.forEach { $0(.noAnswer) }
    }

    /// Can be called from any queue. `done` gets `.sent` once the other device has the text on its clipboard.
    public func send(_ text: String, sensitive: Bool, done: @escaping (SendResult) -> Void) {
        queue.async {
            guard let send = self.send else { return done(.unavailable) }
            guard text.utf8.count <= Self.maxBytes else { return done(.tooLong) }
            let id = UUID().uuidString
            self.waiting[id] = done
            send(Message("clipboard.set", ["id": id, "text": text, "sensitive": sensitive]))
            self.queue.asyncAfter(deadline: .now() + 5) { self.waiting.removeValue(forKey: id)?(.noAnswer) }
        }
    }

    public func receive(_ m: Message) {
        if m.t == "clipboard.ack" {
            if let id = m.str("id") { waiting.removeValue(forKey: id)?(.sent) }
            return
        }
        guard let c = Self.parse(m) else { return }
        apply(c.text, c.sensitive)
        send?(Message("clipboard.ack", ["id": c.id]))
    }

    static func parse(_ m: Message) -> Incoming? {
        guard let id = m.str("id"), let text = m.str("text"), text.utf8.count <= maxBytes else { return nil }
        if m.fields["sensitive"] == nil { return Incoming(id: id, text: text, sensitive: false) }
        return m.bool("sensitive").map { Incoming(id: id, text: text, sensitive: $0) }
    }
}

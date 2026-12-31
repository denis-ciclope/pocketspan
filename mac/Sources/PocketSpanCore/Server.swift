import Foundation
import Network
import Security

public struct Peer: Codable, Equatable {
    public let fingerprint: Data
    public let name: String
}

/// Remembers the paired phone. The fingerprint is not a secret.
public protocol PeerStore: AnyObject {
    var peer: Peer? { get set }
}

/// Accepts the phone's connection. All state lives on `queue`, which the modules share.
public final class LinkServer: @unchecked Sendable {
    public enum Event {
        case listening(port: UInt16)
        case failed(String)
        case connected(name: String)
        case disconnected
        case paired(name: String)
        case pairingEnded
        /// A module was turned on or off here or on the phone.
        case modulesChanged
    }

    /// Called on `queue`.
    public var onEvent: ((Event) -> Void)?

    private final class Session {
        let conn: NWConnection
        var fingerprint: Data?
        var authorized = false
        var lastSeen = Date()
        init(_ c: NWConnection) { conn = c }
    }

    private struct Pairing {
        let secret: Data
        let expires: Date
        var failures = 0
    }

    private let q: DispatchQueue
    private let host: ModuleHost
    private let identity: Identity
    private let store: PeerStore
    private let name: String
    private let preferredPort: UInt16
    private let advertise: Bool
    private var listener: NWListener?
    private var port: UInt16 = 0
    private var sessions: [ObjectIdentifier: Session] = [:]
    private var current: Session?
    private var pairing: Pairing?
    private var watchdog: DispatchSourceTimer?

    public init(identity: Identity, store: PeerStore, name: String, queue: DispatchQueue, host: ModuleHost,
                port: UInt16 = 47321, advertise: Bool = true) {
        q = queue; self.host = host
        self.identity = identity; self.store = store; self.name = name
        preferredPort = port; self.advertise = advertise
    }

    // MARK: Control

    public func start() { q.async { self.listen(on: self.preferredPort) } }

    public func stop() { q.sync { self.shutdown() } }

    /// Old connections are dead after the Mac wakes up, so everything is opened again.
    public func restart() { q.async { self.shutdown(); self.listen(on: self.preferredPort) } }

    public func beginPairing(ttl: TimeInterval = 120) -> PairingOffer? {
        q.sync {
            guard port != 0 else { return nil }
            var secret = Data(count: 32)
            guard secret.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess
            else { return nil }
            let expires = Date().addingTimeInterval(ttl)
            pairing = Pairing(secret: secret, expires: expires)
            q.asyncAfter(deadline: .now() + ttl) { [weak self] in
                if self?.pairing?.secret == secret { self?.endPairing() }
            }
            return PairingOffer(hosts: Self.localAddresses(), port: port, fingerprint: identity.fingerprint,
                                secret: secret, name: name, expires: expires)
        }
    }

    public func cancelPairing() { q.async { if self.pairing != nil { self.endPairing() } } }

    public func forgetPeer() {
        q.async {
            self.store.peer = nil
            self.sessions.values.forEach { self.close($0) }
        }
    }

    public func setModule(_ name: String, enabled: Bool) {
        q.async { self.host.setEnabled(name, enabled); self.onEvent?(.modulesChanged) }
    }

    /// Whether the module is on at the phone. Nil while there is no connection.
    public func phoneHas(_ module: String) -> Bool? { q.sync { host.peerHas(module) } }

    // MARK: Accepting connections

    private func parameters() -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let o = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(o, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(o, .TLSv13)
        sec_protocol_options_set_local_identity(o, sec_identity_create(identity.identity)!)
        sec_protocol_options_set_peer_authentication_required(o, true)
        sec_protocol_options_set_tls_resumption_enabled(o, false)
        sec_protocol_options_set_tls_tickets_enabled(o, false)
        sec_protocol_options_set_verify_block(o, { [weak self] meta, _, complete in
            guard let self, let fp = Self.fingerprint(meta) else { return complete(false) }
            complete(self.store.peer?.fingerprint == fp || self.pairingActive)
        }, q)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 60
        let p = NWParameters(tls: tls, tcp: tcp)
        p.allowLocalEndpointReuse = true
        return p
    }

    private func listen(on wanted: UInt16) {
        do {
            let l = try NWListener(using: parameters(), on: wanted == 0 ? .any : NWEndpoint.Port(rawValue: wanted)!)
            if advertise {
                l.service = NWListener.Service(name: "PocketSpan", type: "_pocketspan._tcp",
                                               txtRecord: NWTXTRecord(["id": identity.fingerprint.prefix(8).hex]))
            }
            l.stateUpdateHandler = { [weak self, weak l] state in
                guard let self, let l, self.listener === l else { return }
                switch state {
                case .ready:
                    self.port = l.port?.rawValue ?? 0
                    self.onEvent?(.listening(port: self.port))
                case .failed(let e), .waiting(let e):
                    l.cancel()
                    self.listener = nil
                    self.port = 0
                    if case .posix(.EADDRINUSE) = e, wanted != 0 { return self.listen(on: 0) }
                    self.onEvent?(.failed(e.localizedDescription))
                    self.q.asyncAfter(deadline: .now() + 5) { if self.listener == nil, self.watchdog != nil { self.listen(on: self.preferredPort) } }
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] in self?.accept($0) }
            listener = l
            startWatchdog()
            l.start(queue: q)
        } catch {
            onEvent?(.failed(error.localizedDescription))
        }
    }

    private func shutdown() {
        watchdog?.cancel(); watchdog = nil
        listener?.cancel(); listener = nil
        port = 0
        if pairing != nil { endPairing() }
        sessions.values.forEach { close($0) }
    }

    private func startWatchdog() {
        guard watchdog == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 20, repeating: 20, leeway: .seconds(5))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            for s in self.sessions.values where Date().timeIntervalSince(s.lastSeen) > 100 { self.close(s) }
        }
        t.resume()
        watchdog = t
    }

    private func accept(_ c: NWConnection) {
        guard sessions.values.filter({ !$0.authorized }).count < 8 else { return c.cancel() }
        let s = Session(c)
        sessions[ObjectIdentifier(s)] = s
        c.stateUpdateHandler = { [weak self, weak s] state in
            guard let self, let s else { return }
            switch state {
            case .ready:
                guard let m = c.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
                      let fp = Self.fingerprint(m.securityProtocolMetadata) else { return self.close(s) }
                s.fingerprint = fp
                self.readHeader(s)
            case .failed, .cancelled, .waiting: self.close(s)
            default: break
            }
        }
        q.asyncAfter(deadline: .now() + 10) { [weak self, weak s] in
            if let s, !s.authorized { self?.close(s) }
        }
        c.start(queue: q)
    }

    private func close(_ s: Session) {
        guard sessions.removeValue(forKey: ObjectIdentifier(s)) != nil else { return }
        s.conn.stateUpdateHandler = nil
        s.conn.cancel()
        if current === s {
            current = nil
            host.disconnect()
            onEvent?(.disconnected)
        }
    }

    // MARK: Reading and answering

    private func readHeader(_ s: Session) {
        s.conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] d, _, _, err in
            guard let self else { return }
            guard err == nil, let d, let n = Wire.frameLength(d, authorized: s.authorized) else { return self.close(s) }
            s.conn.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] d, _, _, err in
                guard let self else { return }
                guard err == nil, let d, d.count == n, let m = Wire.decode(d) else { return self.close(s) }
                s.lastSeen = Date()
                self.handle(m, s)
                if self.sessions[ObjectIdentifier(s)] != nil { self.readHeader(s) }
            }
        }
    }

    private func handle(_ m: Message, _ s: Session) {
        guard s.authorized else { return authorize(m, s) }
        if m.t == "link.ping" { return send(Message("link.pong"), to: s) }
        host.receive(m)
        if m.t == "link.modules" { onEvent?(.modulesChanged) }
    }

    private func authorize(_ m: Message, _ s: Session) {
        guard let v = m.int("v"), v >= Wire.minVersion else { return refuse(s, "version") }
        let phone = String((m.str("name") ?? "Phone").prefix(64))
        switch m.t {
        case "link.pair":
            guard pairingActive, let p = pairing, let given = m.str("secret").flatMap({ Data(base64url: $0) }),
                  Self.sameBytes(given, p.secret), let fp = s.fingerprint else {
                pairing?.failures += 1
                if let p = pairing, p.failures >= 5 { endPairing() }
                return refuse(s, "bad_secret")
            }
            endPairing()
            store.peer = Peer(fingerprint: fp, name: phone)
            onEvent?(.paired(name: phone))
            promote(s, phone, "link.paired", m)
        case "link.hello":
            guard let fp = s.fingerprint, store.peer?.fingerprint == fp else { return refuse(s, "not_paired") }
            promote(s, phone, "link.welcome", m)
        default: close(s)
        }
    }

    private func promote(_ s: Session, _ phone: String, _ reply: String, _ hello: Message) {
        s.authorized = true
        for other in sessions.values where other !== s && other.authorized { close(other) }
        current = s
        send(Message(reply, ["v": Wire.version, "name": name, "modules": host.advertised]), to: s)
        host.connect(peerModules: hello.ints("modules") ?? [:]) { [weak self, weak s] in
            if let self, let s { self.send($0, to: s) }
        }
        onEvent?(.connected(name: phone))
    }

    private func refuse(_ s: Session, _ code: String) {
        guard let d = try? Wire.encode(Message("link.error", ["code": code])) else { return close(s) }
        s.conn.send(content: d, completion: .contentProcessed { [weak self] _ in self?.close(s) })
    }

    private func send(_ m: Message, to s: Session) {
        guard let d = try? Wire.encode(m) else { return }
        s.conn.send(content: d, completion: .contentProcessed { [weak self] e in if e != nil { self?.close(s) } })
    }

    // MARK: Helpers

    private var pairingActive: Bool { pairing.map { $0.expires > Date() } ?? false }

    private func endPairing() { pairing = nil; onEvent?(.pairingEnded) }

    private static func sameBytes(_ a: Data, _ b: Data) -> Bool {
        a.count == b.count && zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func fingerprint(_ meta: sec_protocol_metadata_t) -> Data? {
        var leaf: Data?
        sec_protocol_metadata_access_peer_certificate_chain(meta) { c in
            if leaf == nil { leaf = SecCertificateCopyData(sec_certificate_copy_ref(c).takeRetainedValue()) as Data }
        }
        return leaf?.sha256
    }

    static func localAddresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var out: [String] = []
        for p in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let i = p?.pointee, let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET),
                  i.ifa_flags & UInt32(IFF_UP) != 0, String(cString: i.ifa_name).hasPrefix("en") else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: buf)
                if !ip.hasPrefix("169.254.") { out.append(ip) }
            }
        }
        return out
    }
}

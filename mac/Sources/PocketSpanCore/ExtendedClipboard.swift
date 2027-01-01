import Foundation
import Network

/// Optional: reads the phone's clipboard through a helper started with adb, because Android does not let
/// ordinary apps read it in the background. Everything else works without it.
public final class ExtendedClipboard: @unchecked Sendable {
    public enum Status: Equatable { case off, noAdb, notPaired, noPhone, severalPhones, starting, running }

    /// Both are called on an internal queue.
    public var onStatus: ((Status) -> Void)?
    public var onClip: ((Clip) -> Void)?

    private let q = DispatchQueue(label: "pocketspan.extended-clipboard")
    private let jar: URL
    /// The model name the paired phone gave, such as "Pixel 9".
    private let phoneModel: () -> String?
    private var enabled = false
    private var status = Status.off
    private var process: Process?
    private var stream = HelperStream()
    private var attempt = 0
    private var pause = 2.0
    private var lastHeard = Date.distantPast
    /// adb's own search does not see the network when an app starts it, so the phone is found here.
    private var browser: NWBrowser?
    private var services: [NWEndpoint] = []
    /// Hardware serial of the phone in use, to find it again when its address changes.
    private var serial: String? {
        get { UserDefaults.standard.string(forKey: "adb.serial") }
        set { UserDefaults.standard.set(newValue, forKey: "adb.serial") }
    }

    /// adb's background service, used only by PocketSpan. A shared one can outlive the app that started it, and then
    /// macOS may keep it away from the local network until somebody restarts it. This one the app restarts itself.
    private var server: Process?
    private static let serverPort: UInt16 = 47322

    private static let remoteJar = "/data/local/tmp/pocketspan-helper.jar"
    private static let mainClass = "dev.pocketspan.helper.Main"

    public init(jar: URL, phoneModel: @escaping () -> String?) { self.jar = jar; self.phoneModel = phoneModel }

    public func setEnabled(_ on: Bool) {
        q.async {
            guard on != self.enabled else { return }
            self.enabled = on
            self.stopProcess()
            if on {
                self.pause = 2
                self.browse()
                self.schedule(1)
            } else {
                self.browser?.cancel()
                self.browser = nil
                self.attempt += 1
                self.stopServer()
                self.set(.off)
            }
        }
    }

    /// The Mac woke up: the old adb connection is most likely dead.
    public func restart() {
        q.async {
            self.stopServer()
            guard self.enabled else { return }
            self.stopProcess()
            self.pause = 2
            self.browse()
            self.schedule(2)
        }
    }

    /// The phone has just appeared on the network, so this is a good moment to try.
    public func phoneAppeared() {
        q.async {
            guard self.enabled else { return }
            if self.process != nil {
                guard Date().timeIntervalSince(self.lastHeard) > 90 else { return }
                self.stopProcess()
            }
            self.pause = 2
            self.schedule(0)
        }
    }

    /// Call when the app quits, so that no helper is left on the phone.
    public func stop() { q.sync { enabled = false; attempt += 1; stopProcess(); stopServer() } }

    private func set(_ s: Status) {
        guard s != status else { return }
        status = s
        onStatus?(s)
    }

    private func schedule(_ delay: Double) {
        attempt += 1
        let mine = attempt
        q.asyncAfter(deadline: .now() + delay) { if self.attempt == mine, self.enabled, self.process == nil { self.launch() } }
    }

    private func retry(_ s: Status) {
        set(s)
        schedule(pause)
        pause = min(pause * 2, 30)
    }

    // MARK: Finding the phone

    private func launch() {
        guard let adb = Self.findAdb() else { return retry(.noAdb) }
        guard let model = phoneModel() else { return retry(.notPaired) }
        guard startServer(adb) else { return retry(.noPhone) }
        var phones = find(model, adb)
        if phones.isEmpty {
            let seen = reconnect(adb)
            phones = find(model, adb)
            // The app itself reaches the phone and adb does not: next time with a fresh service.
            if seen, phones.isEmpty { stopServer() }
        }
        guard let phone = phones.first else { return retry(.noPhone) }
        guard Set(phones.map(\.serial)).count == 1 else { return retry(.severalPhones) }
        serial = phone.serial
        set(.starting)
        guard Self.run(adb, ["-s", phone.id, "push", jar.path, Self.remoteJar]) != nil else { return retry(.noPhone) }
        // The brackets keep pkill from matching its own command line.
        _ = Self.run(adb, ["-s", phone.id, "shell", "pkill -f '[d]ev.pocketspan.helper.Main'; true"])
        start(adb, phone.id)
    }

    /// Phones that are ready, have the same model as the paired one, and have PocketSpan installed.
    private func find(_ model: String, _ adb: URL) -> [(id: String, serial: String)] {
        let lines = Self.run(adb, ["devices"])?.split(separator: "\n").dropFirst() ?? []
        return lines.compactMap { line in
            let f = line.split(separator: "\t").map(String.init)
            guard f.count == 2, f[1] == "device",
                  let r = Self.run(adb, ["-s", f[0], "shell",
                      "getprop ro.product.model; getprop ro.serialno; pm path dev.pocketspan | head -1"]) else { return nil }
            let a = r.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard a.count == 3, a[0] == model, a[2].hasPrefix("package:") else { return nil }
            return (f[0], a[1])
        }
    }

    /// Watches for phones that have wireless debugging on, and tries again as soon as one shows up.
    private func browse() {
        browser?.cancel()
        services = []
        let b = NWBrowser(for: .bonjour(type: "_adb-tls-connect._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self, weak b] results, _ in
            guard let self, let b, self.browser === b else { return }
            self.services = results.map(\.endpoint)
            if self.process == nil, !self.services.isEmpty { self.pause = 2; self.schedule(0.5) }
        }
        browser = b
        b.start(queue: q)
    }

    /// Only a phone that was paired with this Mac for debugging lets it in.
    /// Says whether the phone answered on the network.
    private func reconnect(_ adb: URL) -> Bool {
        var seen = false
        for s in services {
            guard case .service(let name, _, _, _) = s, serial.map({ name.hasPrefix("adb-\($0)-") }) ?? name.hasPrefix("adb-"),
                  let address = Self.resolve(s) else { continue }
            seen = true
            _ = Self.run(adb, ["connect", address])
        }
        return seen
    }

    /// Turns a Bonjour name into "address:port".
    private static func resolve(_ service: NWEndpoint) -> String? {
        let p = NWParameters.tcp
        (p.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let c = NWConnection(to: service, using: p), done = DispatchSemaphore(value: 0)
        c.stateUpdateHandler = { if case .ready = $0 { done.signal() } }
        c.start(queue: .global())
        defer { c.cancel() }
        guard done.wait(timeout: .now() + 4) == .success,
              case .hostPort(.ipv4(let ip), let port)? = c.currentPath?.remoteEndpoint else { return nil }
        return ip.rawValue.map(String.init).joined(separator: ".") + ":\(port.rawValue)"
    }

    // MARK: Running the helper

    private func start(_ adb: URL, _ id: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = adb
        p.arguments = ["-P", "\(Self.serverPort)", "-s", id, "exec-out", "CLASSPATH=\(Self.remoteJar) exec app_process / \(Self.mainClass) 2>/dev/null"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        stream = HelperStream()
        lastHeard = Date()
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak p] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            self?.q.async { if let self, let p, self.process === p { d.isEmpty ? self.ended() : self.read(d) } }
        }
        do { try p.run() } catch { return retry(.noAdb) }
        process = p
    }

    private func read(_ d: Data) {
        lastHeard = Date()
        do {
            for r in try stream.add(d) {
                if status != .running { pause = 2; set(.running) }
                if case .clip(let c) = r { onClip?(c) }
            }
        } catch { ended() }
    }

    private func ended() {
        stopProcess()
        if enabled { retry(.noPhone) }
    }

    private func stopProcess() {
        guard let p = process else { return }
        process = nil
        (p.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        p.terminate()
    }

    // MARK: adb

    private func startServer(_ adb: URL) -> Bool {
        if let server, server.isRunning { return true }
        // Left over from a PocketSpan that did not quit properly.
        if Self.serverAnswers() { _ = Self.run(adb, ["kill-server"]) }
        let p = Process()
        p.executableURL = adb
        p.arguments = ["-P", "\(Self.serverPort)", "nodaemon", "server"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        server = p
        // Commands must wait for it, otherwise adb starts one more service of its own.
        for _ in 0..<50 where p.isRunning {
            if Self.serverAnswers() { return true }
            usleep(100_000)
        }
        stopServer()
        return false
    }

    private func stopServer() {
        guard let p = server else { return }
        server = nil
        guard p.isRunning else { return }
        p.terminate()
        for _ in 0..<20 where p.isRunning { usleep(50_000) }
    }

    private static func serverAnswers() -> Bool {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        defer { close(s) }
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = serverPort.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    static func findAdb() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/Library/Android/sdk/platform-tools/adb", "/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
            .first(where: FileManager.default.isExecutableFile).map { URL(fileURLWithPath: $0) }
    }

    /// Returns the output, or nil if the command failed or took too long.
    private static func run(_ exe: URL, _ args: [String], timeout: Double = 10) -> String? {
        let p = Process(), pipe = Pipe(), done = DispatchSemaphore(value: 0)
        p.executableURL = exe
        p.arguments = ["-P", "\(serverPort)"] + args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        var out = Data()
        guard (try? p.run()) != nil else { return nil }
        DispatchQueue.global().async { out = pipe.fileHandleForReading.readDataToEndOfFile(); done.signal() }
        guard done.wait(timeout: .now() + timeout) == .success else { p.terminate(); return nil }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: out, as: UTF8.self) : nil
    }
}

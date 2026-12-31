import Foundation

/// One feature. See docs/ADDING_MODULE.md.
/// Every call comes on the queue that owns `ModuleHost`.
public protocol Module: AnyObject {
    /// Also the prefix of its messages: `clipboard` owns `clipboard.set`.
    var name: String { get }
    var version: Int { get }
    var messages: Set<String> { get }
    /// System permissions the module cannot work without.
    var permissions: [String] { get }

    /// Both sides have the module turned on.
    func connected(peerVersion: Int, send: @escaping (Message) -> Void)
    func disconnected()
    func receive(_ m: Message) throws
}

public protocol ModuleSettings: AnyObject {
    func isEnabled(_ module: String) -> Bool
    func setEnabled(_ module: String, _ on: Bool)
}

/// Turns modules on and off and hands each one its own messages. Use it from one queue only.
public final class ModuleHost {
    public let modules: [Module]
    private let settings: ModuleSettings
    /// Gets a module name and an error type, never message content.
    private let onError: (String, String) -> Void
    private var send: ((Message) -> Void)?
    private var generation = 0
    private var peer: [String: Int] = [:]
    private var active: Set<String> = []

    public init(modules: [Module], settings: ModuleSettings, onError: @escaping (String, String) -> Void = { _, _ in }) {
        self.modules = modules; self.settings = settings; self.onError = onError
    }

    /// What this device tells the other one it can do.
    public var advertised: [String: Int] {
        Dictionary(uniqueKeysWithValues: modules.filter { settings.isEnabled($0.name) }.map { ($0.name, $0.version) })
    }

    public func isEnabled(_ module: String) -> Bool { settings.isEnabled(module) }

    /// Nil while there is no connection.
    public func peerHas(_ module: String) -> Bool? { send == nil ? nil : peer[module] != nil }

    public func connect(peerModules: [String: Int], send: @escaping (Message) -> Void) {
        disconnect()
        self.send = send
        peer = peerModules
        refresh()
    }

    public func disconnect() {
        send = nil
        generation += 1
        peer = [:]
        refresh()
    }

    public func setEnabled(_ module: String, _ on: Bool) {
        settings.setEnabled(module, on)
        refresh()
        send?(Message("link.modules", ["modules": advertised]))
    }

    /// Unknown messages and messages of modules that are off are skipped.
    public func receive(_ m: Message) {
        if m.t == "link.modules" {
            guard let p = m.ints("modules") else { return }
            peer = p
            return refresh()
        }
        guard let target = modules.first(where: { active.contains($0.name) && $0.messages.contains(m.t) }) else { return }
        // A broken module must not take down the connection or the other modules.
        do { try target.receive(m) } catch { onError(target.name, String(describing: type(of: error))) }
    }

    private func refresh() {
        for m in modules {
            let on = send != nil && peer[m.name] != nil && settings.isEnabled(m.name)
            if on == active.contains(m.name) { continue }
            if on {
                active.insert(m.name)
                let mine = generation
                m.connected(peerVersion: peer[m.name]!) { [weak self] in
                    if self?.generation == mine { self?.send?($0) }
                }
            } else {
                active.remove(m.name)
                m.disconnected()
            }
        }
    }
}

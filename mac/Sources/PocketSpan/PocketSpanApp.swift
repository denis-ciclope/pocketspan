import PocketSpanCore
import SwiftUI

@main
struct PocketSpanApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(model)
        } label: {
            Image(systemName: model.phone == nil ? "iphone.slash" : "iphone.radiowaves.left.and.right")
                .accessibilityLabel("PocketSpan")
        }
        .menuBarExtraStyle(.window)
    }
}

final class DefaultsStore: PeerStore, ModuleSettings {
    private let defaults = UserDefaults.standard

    var peer: Peer? {
        get { defaults.data(forKey: "peer").flatMap { try? JSONDecoder().decode(Peer.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "peer") }
    }

    func isEnabled(_ module: String) -> Bool { defaults.object(forKey: "module.\(module)") as? Bool ?? true }
    func setEnabled(_ module: String, _ on: Bool) { defaults.set(on, forKey: "module.\(module)") }
}

/// What the panel shows about one module.
struct ModuleRow: Identifiable {
    let id: String
    var enabled: Bool
    /// Nil while there is no connection.
    var onPhone: Bool?

    var title: LocalizedStringKey { id == "clipboard" ? "Text" : LocalizedStringKey(id) }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var phone: String?
    @Published var pairedName: String?
    @Published var note = ""
    @Published var problem: String?
    @Published var offer: PairingOffer?
    @Published var modules: [ModuleRow] = []

    private let store = DefaultsStore()
    private let queue = DispatchQueue(label: "pocketspan")
    private let clipboard: ClipboardModule
    private let host: ModuleHost
    private var server: LinkServer?

    init() {
        let received = Relay()
        clipboard = ClipboardModule(queue: queue) { text, _ in
            DispatchQueue.main.async { received.handler?(text) }
        }
        host = ModuleHost(modules: [clipboard], settings: store)
        pairedName = store.peer?.name
        received.handler = { [weak self] text in
            Clipboard.write(text)
            self?.note = String(localized: "Text received at \(Self.time()), it is on the clipboard")
        }
        do {
            let id = try Identity.loadOrCreate(label: "PocketSpan Mac Identity")
            let s = LinkServer(identity: id, store: store, name: Host.current().localizedName ?? "Mac",
                               queue: queue, host: host)
            s.onEvent = { [weak self] e in DispatchQueue.main.async { self?.handle(e) } }
            server = s
            s.start()
        } catch {
            problem = "\(error)"
        }
        refreshModules()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.server?.restart() } }
    }

    private func handle(_ e: LinkServer.Event) {
        switch e {
        case .listening: problem = nil
        case .failed(let s): problem = String(localized: "Cannot accept connections: \(s)")
        case .connected(let name): phone = name
        case .disconnected: phone = nil
        case .paired(let name): pairedName = name; note = String(localized: "The phone is paired")
        case .pairingEnded: offer = nil
        case .modulesChanged: break
        }
        refreshModules()
    }

    private func refreshModules() {
        modules = host.modules.map { ModuleRow(id: $0.name, enabled: store.isEnabled($0.name), onPhone: server?.phoneHas($0.name)) }
    }

    /// Text can be sent: connected, and the module is on at both sides.
    var canSendText: Bool { modules.contains { $0.id == "clipboard" && $0.enabled && $0.onPhone == true } }

    func setModule(_ name: String, _ on: Bool) { server?.setModule(name, enabled: on) }

    func pair() {
        offer = server?.beginPairing()
        if offer == nil { problem = String(localized: "The app is not ready yet, try again in a couple of seconds") }
    }

    func cancelPairing() { server?.cancelPairing() }

    func forget() { server?.forgetPeer(); pairedName = nil; note = String(localized: "The phone is forgotten") }

    func sendClipboard() {
        guard let text = Clipboard.read(), !text.isEmpty else {
            note = String(localized: "There is no text on the clipboard"); return
        }
        note = String(localized: "Sending…")
        clipboard.send(text, sensitive: false) { r in
            DispatchQueue.main.async {
                switch r {
                case .sent: self.note = String(localized: "Sent at \(Self.time())")
                case .tooLong: self.note = String(localized: "The text is longer than 1 MB")
                case .unavailable: self.note = String(localized: "Text is not available on the phone right now")
                case .noAnswer: self.note = String(localized: "The phone did not answer")
                }
            }
        }
    }

    private static func time() -> String { Date().formatted(date: .omitted, time: .standard) }
}

/// Lets the clipboard module exist before `AppModel` has finished its init.
private final class Relay: @unchecked Sendable {
    var handler: ((String) -> Void)?
}

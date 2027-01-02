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

    func isEnabled(_ module: String) -> Bool { defaults.object(forKey: "module.\(module)") as? Bool ?? (module != ModuleRow.extended) }
    func setEnabled(_ module: String, _ on: Bool) { defaults.set(on, forKey: "module.\(module)") }
}

/// What the panel shows about one module.
struct ModuleRow: Identifiable {
    let id: String
    var enabled: Bool
    /// Nil while there is no connection.
    var onPhone: Bool?

    var hint: LocalizedStringKey?

    /// Not a protocol module: it lives on the Mac and talks to the phone through adb.
    static let extended = "extended-clipboard"

    var title: LocalizedStringKey {
        switch id {
        case "clipboard": "Clipboard"
        case Self.extended: "Extended clipboard"
        default: LocalizedStringKey(id)
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var phone: String?
    @Published var pairedName: String?
    @Published var note = ""
    @Published var problem: String?
    @Published var offer: PairingOffer?
    @Published var modules: [ModuleRow] = []
    @Published var opensAtLogin = false
    @Published var loginHint: LocalizedStringKey?

    private let store = DefaultsStore()
    private let queue = DispatchQueue(label: "pocketspan")
    private let clipboard: ClipboardModule
    private let macClipboard = MacClipboard()
    private let extended: ExtendedClipboard
    private var extendedStatus = ExtendedClipboard.Status.off
    private let host: ModuleHost
    private var server: LinkServer?
    private var terminate: DispatchSourceSignal?

    init() {
        let received = Relay()
        clipboard = ClipboardModule(queue: queue) { clip, sensitive in
            DispatchQueue.main.async { received.handler?(clip, sensitive) }
        }
        host = ModuleHost(modules: [clipboard], settings: store)
        pairedName = store.peer?.name
        let store = store
        extended = ExtendedClipboard(jar: Bundle.main.url(forResource: "pocketspan-helper", withExtension: "jar")
            ?? URL(fileURLWithPath: "/nonexistent")) { store.peer?.name }
        received.handler = { [weak self] in self?.received($0, sensitive: $1) }
        macClipboard.onCopy = { [weak self] clip in
            guard let self, self.canSend else { return }
            self.send(clip, sensitive: false)
        }
        macClipboard.onSecret = { [weak self] in
            guard let self, self.canSend else { return }
            self.note = String(localized: "The copy is marked as secret, so it was not sent")
        }
        extended.onClip = { [weak self] clip in
            DispatchQueue.main.async { if let self, self.store.isEnabled("clipboard") { self.received(clip, sensitive: false) } }
        }
        extended.onStatus = { [weak self] s in
            DispatchQueue.main.async { self?.extendedStatus = s; self?.refreshModules() }
        }
        applyExtended()
        LoginItem.setUpOnce()
        refreshLogin()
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
        ) { [weak self] _ in MainActor.assumeIsolated { self?.server?.restart(); self?.extended.restart() } }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.extended.stop(); self?.macClipboard.clearSecret() } }
        // Quit properly when asked to by the system, so that the helper stops too.
        signal(SIGTERM, SIG_IGN)
        let t = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        t.setEventHandler { NSApp.terminate(nil) }
        t.resume()
        terminate = t
    }

    private func handle(_ e: LinkServer.Event) {
        switch e {
        case .listening: problem = nil
        case .failed(let s): problem = String(localized: "Cannot accept connections: \(s)")
        case .connected(let name): phone = name; extended.phoneAppeared()
        case .disconnected: phone = nil
        case .paired(let name): pairedName = name; note = String(localized: "The phone is paired")
        case .pairingEnded: offer = nil
        case .modulesChanged: break
        }
        refreshModules()
    }

    private func refreshModules() {
        modules = host.modules.map { m in
            let on = store.isEnabled(m.name), phone = server?.phoneHas(m.name)
            return ModuleRow(id: m.name, enabled: on, onPhone: phone, hint: on && phone == false ? "Turned off on the phone" : nil)
        }
        modules.append(ModuleRow(id: ModuleRow.extended, enabled: store.isEnabled(ModuleRow.extended), hint: extendedHint))
    }

    private var extendedHint: LocalizedStringKey {
        switch extendedStatus {
        case .off: "Copies from the phone by itself. Needs wireless debugging and may stop working after an Android update"
        case .noAdb: "adb is not found. Install Android platform-tools"
        case .notPaired: "Connect a phone first"
        case .noPhone: "Looking for the phone. Check that wireless debugging is on"
        case .severalPhones: "Several phones of this model are connected"
        case .starting: "Starting…"
        case .running: "Working"
        }
    }

    /// It is part of the clipboard feature, so it stops when that is off.
    private func applyExtended() {
        extended.setEnabled(store.isEnabled(ModuleRow.extended) && store.isEnabled("clipboard"))
    }

    private func received(_ clip: Clip, sensitive: Bool) {
        macClipboard.write(clip, sensitive: sensitive)
        note = sensitive ? String(localized: "Received at \(Self.time()), it will be cleared in a minute")
            : String(localized: "Received at \(Self.time()), it is on the clipboard")
    }

    /// Connected, and the clipboard is on at both sides.
    var canSend: Bool { modules.contains { $0.id == "clipboard" && $0.enabled && $0.onPhone == true } }

    func setModule(_ name: String, _ on: Bool) {
        if name == ModuleRow.extended { store.setEnabled(name, on); refreshModules() } else {
            store.setEnabled(name, on)
            server?.setModule(name, enabled: on)
        }
        applyExtended()
    }

    /// The person can also change this in System Settings, so it is read again each time the panel opens.
    func refreshLogin() {
        opensAtLogin = LoginItem.isOn
        loginHint = LoginItem.isBlocked ? "Turned off in System Settings → General → Login Items"
            : LoginItem.isTemporary(Bundle.main.bundleURL) ? "Move PocketSpan to Applications and open it from there" : nil
    }

    func setOpensAtLogin(_ on: Bool) {
        let done = LoginItem.set(on)
        refreshLogin()
        if !done, loginHint == nil { loginHint = "macOS did not allow this change" }
    }

    func pair() {
        offer = server?.beginPairing()
        if offer == nil { problem = String(localized: "The app is not ready yet, try again in a couple of seconds") }
    }

    func cancelPairing() { server?.cancelPairing() }

    func forget() { server?.forgetPeer(); pairedName = nil; note = String(localized: "The phone is forgotten") }

    func sendClipboard() {
        let sensitive = macClipboard.isSecret
        macClipboard.read { clip in
            guard let clip else { self.note = String(localized: "There is no text or picture on the clipboard"); return }
            self.send(clip, sensitive: sensitive)
        }
    }

    private func send(_ clip: Clip, sensitive: Bool) {
        note = String(localized: "Sending…")
        clipboard.send(clip, sensitive: sensitive) { r in
            DispatchQueue.main.async {
                switch r {
                case .sent:
                    self.note = sensitive
                        ? String(localized: "Sent at \(Self.time()). The phone clears it in a minute, but its keyboard may keep it in its history")
                        : String(localized: "Sent at \(Self.time())")
                case .tooLong: self.note = String(localized: "This is too large to send")
                case .unavailable: self.note = String(localized: "The phone cannot take this right now")
                case .noAnswer: self.note = String(localized: "The phone did not answer")
                }
            }
        }
    }

    private static func time() -> String { Date().formatted(date: .omitted, time: .standard) }
}

/// Lets the clipboard module exist before `AppModel` has finished its init.
private final class Relay: @unchecked Sendable {
    var handler: (@MainActor (Clip, Bool) -> Void)?
}

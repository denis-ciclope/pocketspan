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

final class DefaultsPeerStore: PeerStore {
    var peer: Peer? {
        get { UserDefaults.standard.data(forKey: "peer").flatMap { try? JSONDecoder().decode(Peer.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "peer") }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var phone: String?
    @Published var pairedName: String?
    @Published var note = ""
    @Published var problem: String?
    @Published var offer: PairingOffer?

    private var server: LinkServer?
    private let store = DefaultsPeerStore()

    init() {
        pairedName = store.peer?.name
        do {
            let id = try Identity.loadOrCreate(label: "PocketSpan Mac Identity")
            let s = LinkServer(identity: id, store: store, name: Host.current().localizedName ?? "Mac")
            s.onEvent = { [weak self] e in DispatchQueue.main.async { self?.handle(e) } }
            server = s
            s.start()
        } catch {
            problem = "\(error)"
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.server?.restart() } }
    }

    private func handle(_ e: LinkServer.Event) {
        switch e {
        case .listening: problem = nil
        case .failed(let s): problem = "Не удаётся принимать соединения: \(s)"
        case .connected(let name): phone = name
        case .disconnected: phone = nil
        case .paired(let name): pairedName = name; note = "Телефон сопряжён"
        case .pairingEnded: offer = nil
        case .text(let text, _):
            Clipboard.write(text)
            note = "Получен текст в \(Self.time()), он в буфере"
        }
    }

    func pair() {
        offer = server?.beginPairing()
        if offer == nil { problem = "Программа ещё не готова, попробуйте через пару секунд" }
    }

    func cancelPairing() { server?.cancelPairing() }

    func forget() { server?.forgetPeer(); pairedName = nil; note = "Телефон забыт" }

    func sendClipboard() {
        guard let text = Clipboard.read(), !text.isEmpty else { note = "В буфере нет текста"; return }
        guard text.utf8.count <= Wire.maxText else { note = "Текст длиннее 1 МБ"; return }
        note = "Отправляю…"
        server?.send(text: text, sensitive: false) { ok in
            DispatchQueue.main.async { self.note = ok ? "Отправлено в \(Self.time())" : "Телефон не ответил" }
        }
    }

    private static func time() -> String { Date().formatted(date: .omitted, time: .standard) }
}

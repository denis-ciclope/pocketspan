import Foundation
import PocketSpanCore
import Security

// pocketspan-testserver <файл.p12> <пароль>. Команды: pair [секунды], send <текст>, forget, quit.
final class Memory: PeerStore { var peer: Peer? }

func say(_ s: String) { print(s); fflush(stdout) }

let p12 = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
var items: CFArray?
var opts: [CFString: Any] = [kSecImportExportPassphrase: CommandLine.arguments[2]]
if #available(macOS 15, *) { opts[kSecImportToMemoryOnly] = true }
guard SecPKCS12Import(p12 as CFData, opts as CFDictionary, &items) == errSecSuccess,
      let first = (items as? [[CFString: Any]])?.first else { fatalError("p12") }
let store = Memory()
let server = LinkServer(identity: try Identity(first[kSecImportItemIdentity] as! SecIdentity),
                        store: store, name: "Тест", port: 0, advertise: false)
server.onEvent = { e in
    switch e {
    case .listening: say("LISTENING")
    case .failed(let s): say("FAILED \(s)")
    case .connected: say("CONNECTED")
    case .disconnected: say("DISCONNECTED")
    case .paired: say("PAIRED")
    case .pairingEnded: say("PAIRING_ENDED")
    case .text(let t, _): say("TEXT \(Data(t.utf8).base64EncodedString())")
    }
}
server.start()
while let line = readLine() {
    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
    switch parts.first {
    case "pair": say("URI \(server.beginPairing(ttl: Double(parts.dropFirst().first ?? "120")!)!.uri)")
    case "send": server.send(text: parts[1], sensitive: false) { say("SENT \($0)") }
    case "forget": server.forgetPeer()
    default: exit(0)
    }
}

import Foundation
import PocketSpanCore
import Security

// Server without a window, used only by automatic tests.
// pocketspan-testserver <file.p12> <password>
// Commands: pair [seconds], send <text>, image <bytes>, module on|off, forget, quit.
final class Memory: PeerStore, ModuleSettings {
    var peer: Peer?
    var off: Set<String> = []
    func isEnabled(_ m: String) -> Bool { !off.contains(m) }
    func setEnabled(_ m: String, _ on: Bool) { if on { off.remove(m) } else { off.insert(m) } }
}

func say(_ s: String) { print(s); fflush(stdout) }

let p12 = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
var items: CFArray?
var opts: [CFString: Any] = [kSecImportExportPassphrase: CommandLine.arguments[2]]
if #available(macOS 15, *) { opts[kSecImportToMemoryOnly] = true }
guard SecPKCS12Import(p12 as CFData, opts as CFDictionary, &items) == errSecSuccess,
      let first = (items as? [[CFString: Any]])?.first else { fatalError("p12") }
let memory = Memory()
let queue = DispatchQueue(label: "pocketspan")
let clipboard = ClipboardModule(queue: queue) { clip, sensitive in
    switch clip {
    case .text(let text): say("\(sensitive ? "SECRET" : "TEXT") \(Data(text.utf8).base64EncodedString())")
    case .image(let mime, let data): say("IMAGE \(mime) \(data.count) \(data.sha256.hex)")
    }
}
let server = LinkServer(identity: try Identity(first[kSecImportItemIdentity] as! SecIdentity), store: memory,
                        name: "Тест", queue: queue, host: ModuleHost(modules: [clipboard], settings: memory),
                        port: 0, advertise: false)
server.onEvent = { e in
    switch e {
    case .listening: say("LISTENING")
    case .failed(let s): say("FAILED \(s)")
    case .connected: say("CONNECTED")
    case .disconnected: say("DISCONNECTED")
    case .paired: say("PAIRED")
    case .pairingEnded: say("PAIRING_ENDED")
    case .modulesChanged: say("MODULES")
    }
}
server.start()
while let line = readLine() {
    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
    switch parts.first {
    case "pair": say("URI \(server.beginPairing(ttl: Double(parts.dropFirst().first ?? "120")!)!.uri)")
    case "send": clipboard.send(.text(parts[1]), sensitive: false) { say("SENT \($0)") }
    case "image":
        let data = Data((0..<Int(parts[1])!).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        clipboard.send(.image(mime: "image/png", data: data), sensitive: false) { say("SENT \($0)") }
    case "module": server.setModule("clipboard", enabled: parts[1] == "on")
    case "forget": server.forgetPeer()
    default: exit(0)
    }
}

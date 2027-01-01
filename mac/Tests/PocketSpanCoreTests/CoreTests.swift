import Foundation
import ImageIO
import Security
import Testing
@testable import PocketSpanCore

private func vectors(_ name: String) throws -> [[String: Any]] {
    let dir = URL(fileURLWithPath: #filePath).appending(path: "../../../../test-vectors").standardized
    let d = try Data(contentsOf: dir.appending(path: name))
    return try #require(try JSONSerialization.jsonObject(with: d) as? [[String: Any]])
}

private func bytes(_ hex: String) -> Data {
    let c = Array(hex)
    return Data(stride(from: 0, to: c.count, by: 2).map { UInt8(String(c[$0...$0 + 1]), radix: 16)! })
}

/// Decodes a whole frame the way the server does.
private func decode(_ d: Data, authorized: Bool) -> Message? {
    guard let n = Wire.frameLength(d.prefix(4), authorized: authorized), d.count == n + 4 else { return nil }
    return Wire.decode(Data(d.dropFirst(4)))
}

@Test func frameVectors() throws {
    let all = try vectors("frames.json")
    #expect(all.count > 10)
    for v in all {
        let name = v["name"] as! String
        let got = decode(bytes(v["hex"] as! String), authorized: !(v["before_auth"] as! Bool))
        guard let want = v["message"] as? [String: Any] else { #expect(got == nil, "\(name)"); continue }
        let m = try #require(got, "\(name)")
        #expect(NSDictionary(dictionary: m.fields) == NSDictionary(dictionary: want), "\(name)")
        #expect(m.data == (v["data"] as? String).map(bytes), "\(name)")
        let again = try #require(decode(try Wire.encode(m), authorized: true), "\(name)")
        #expect(NSDictionary(dictionary: again.fields) == NSDictionary(dictionary: want) && again.data == m.data, "\(name)")
    }
}

@Test func clipboardVectors() throws {
    for v in try vectors("clipboard.json") {
        let got = ClipboardModule.parseText(Message(fields: v["message"] as! [String: Any])!)
        let want = (v["accepted"] as? [String: Any]).map {
            ClipboardModule.IncomingText(id: $0["id"] as! String, text: $0["text"] as! String, sensitive: $0["sensitive"] as! Bool)
        }
        #expect(got == want, "\(v["name"]!)")
    }
}

@Test func imageVectors() throws {
    for v in try vectors("clipboard-image.json") {
        let got = ClipboardModule.parseImage(Message(fields: v["message"] as! [String: Any])!)
        let want = (v["accepted"] as? [String: Any]).map {
            ClipboardModule.IncomingImage(id: $0["id"] as! String, mime: $0["mime"] as! String,
                                          size: $0["size"] as! Int, sensitive: $0["sensitive"] as! Bool)
        }
        #expect(got == want, "\(v["name"]!)")
    }
}

@Test func brokenImagesAreDropped() {
    var got: [Clip] = []
    let m = ClipboardModule(queue: .main) { c, _ in got.append(c) }
    func image(_ id: String, _ size: Int) { m.receive(Message("clipboard.image", ["id": id, "mime": "image/png", "size": size])) }
    func chunk(_ id: String, _ d: [UInt8]) { m.receive(Message("clipboard.chunk", ["id": id], data: Data(d))) }
    chunk("a", [1])                                     // no header
    image("a", 2); chunk("a", [1, 2, 3])                // too much data
    image("a", 2); chunk("b", [1, 2])                   // another id
    image("a", 2); chunk("a", [1]); image("b", 1); chunk("a", [2]) // replaced by a newer image
    image("a", 2); chunk("a", [1]); m.receive(Message("clipboard.set", ["id": "t", "text": "new"])); chunk("a", [2])
    #expect(got == [.text("new")])
    image("a", 3); chunk("a", [1, 2]); chunk("a", [3])
    #expect(got.last == .image(mime: "image/png", data: Data([1, 2, 3])))
}

@Test func offerVectors() throws {
    for v in try vectors("offers.json") {
        guard let o = v["offer"] as? [String: Any] else { continue }
        let offer = PairingOffer(hosts: o["hosts"] as! [String], port: UInt16(o["port"] as! Int),
                                 fingerprint: bytes(o["fingerprint"] as! String), secret: bytes(o["secret"] as! String),
                                 name: o["name"] as! String, expires: .now)
        #expect(offer.uri == v["uri"] as! String)
    }
}

@Test func base64url() {
    for n in 0..<40 {
        let d = Data((0..<n).map { _ in UInt8.random(in: 0...255) })
        #expect(Data(base64url: d.base64url) == d)
    }
}

@Test func certificateIsValid() throws {
    let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256]
    let key = try #require(SecKeyCreateRandomKey(attrs as CFDictionary, nil))
    let der = try Identity.selfSigned(key: key, name: "PocketSpan Mac")
    let cert = try #require(SecCertificateCreateWithData(nil, der as CFData))
    let certKey = try #require(SecCertificateCopyKey(cert))
    #expect(SecKeyCopyExternalRepresentation(certKey, nil) as Data? ==
            SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil) as Data?)
    // The system checks the signature: the certificate is made its own root.
    var trust: SecTrust?
    SecTrustCreateWithCertificates(cert, SecPolicyCreateBasicX509(), &trust)
    let t = try #require(trust)
    SecTrustSetAnchorCertificates(t, [cert] as CFArray)
    var err: CFError?
    let ok = SecTrustEvaluateWithError(t, &err)
    #expect(ok, "\(String(describing: err))")
}

private final class Settings: ModuleSettings {
    var off: Set<String> = []
    func isEnabled(_ m: String) -> Bool { !off.contains(m) }
    func setEnabled(_ m: String, _ on: Bool) { if on { off.remove(m) } else { off.insert(m) } }
}

private final class Probe: Module {
    struct Broken: Error {}
    let name: String, version = 1, permissions: [String] = [], messages: Set<String>
    var log: [String] = [], send: ((Message) -> Void)?, broken = false
    init(_ n: String) { name = n; messages = ["\(n).go"] }
    func connected(peerVersion: Int, send: @escaping (Message) -> Void) { log.append("on\(peerVersion)"); self.send = send }
    func disconnected() { log.append("off") }
    func receive(_ m: Message) throws { if broken { throw Broken() }; log.append(m.t) }
}

@Test func moduleHostKeepsModulesApart() {
    let a = Probe("a"), b = Probe("b"), settings = Settings()
    var errors: [String] = [], sent: [String] = []
    let host = ModuleHost(modules: [a, b], settings: settings) { errors.append("\($0) \($1)") }
    host.connect(peerModules: ["a": 3, "c": 1]) { sent.append($0.t) }
    #expect(a.log == ["on3"] && b.log.isEmpty)
    host.receive(Message("b.go")); host.receive(Message("zzz.new"))
    #expect(b.log.isEmpty)
    host.receive(Message("link.modules", ["modules": ["a": 3, "b": 1]]))
    a.broken = true
    host.receive(Message("a.go")); host.receive(Message("b.go"))
    #expect(errors == ["a Broken"] && b.log == ["on1", "b.go"])
    host.setEnabled("b", false)
    #expect(b.log.last == "off" && sent == ["link.modules"] && host.advertised == ["a": 1])
    host.disconnect()
    a.send?(Message("a.late"))
    #expect(a.log.last == "off" && sent == ["link.modules"])
}

@Test func helperStream() throws {
    func record(_ k: String, _ c: [UInt8]) -> Data { Data(k.utf8) + [0, 0, 0, UInt8(c.count)] + c }
    let all = Data("PSH1".utf8) + record("H", []) + record("T", Array("Привет".utf8)) + record("?", [1])
        + record("T", [0xff]) + record("I", [9] + Array("image/png".utf8) + [7, 8]) + record("I", [9] + Array("text/html".utf8) + [7])
        + record("I", [200, 1])
    let want: [HelperStream.Record] = [.heartbeat, .clip(.text("Привет")), .clip(.image(mime: "image/png", data: Data([7, 8])))]
    var whole = HelperStream()
    #expect(try whole.add(all) == want)
    var slow = HelperStream()
    #expect(try all.flatMap { try slow.add(Data([$0])) } == want)
    var junk = HelperStream()
    #expect(throws: HelperStream.Broken.self) { try junk.add(Data("WARNING".utf8)) }
    var huge = HelperStream()
    #expect(throws: HelperStream.Broken.self) { try huge.add(Data("PSH1T".utf8) + [0xff, 0xff, 0xff, 0xff]) }
}

@Test func imageFiles() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    func make(_ name: String, _ type: String, alpha: CGImageAlphaInfo) throws -> URL {
        let c = try #require(CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue))
        let url = dir.appending(path: name)
        let d = try #require(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil))
        CGImageDestinationAddImage(d, c.makeImage()!, [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(d))
        return url
    }
    func read(_ url: URL) -> (String, Data)? { if case .image(let m, let d)? = ImageFile.read(url) { (m, d) } else { nil } }

    let png = try make("a.png", "public.png", alpha: .noneSkipLast)
    let same = try #require(read(png))
    let original = try Data(contentsOf: png)
    #expect(same.0 == "image/png" && same.1 == original)

    let heic = try #require(read(try make("Фото 1.heic", "public.heic", alpha: .noneSkipLast)))
    #expect(heic.0 == "image/jpeg")
    let source = try #require(CGImageSourceCreateWithData(heic.1 as CFData, nil))
    let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    #expect(about?[kCGImagePropertyOrientation] as? Int == 6)

    #expect(read(try make("b.tiff", "public.tiff", alpha: .premultipliedLast))?.0 == "image/png")

    let text = dir.appending(path: "c.txt"), fake = dir.appending(path: "d.png")
    try Data("text".utf8).write(to: text); try Data("text".utf8).write(to: fake)
    #expect(read(text) == nil && read(fake) == nil && read(dir) == nil && read(dir.appending(path: "none.png")) == nil)
}

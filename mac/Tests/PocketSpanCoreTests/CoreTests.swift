import Foundation
import Security
import Testing
@testable import PocketSpanCore

@Test func frameRoundTrip() throws {
    let m = Message("text", id: "1", text: "Привет 👋\n\"x\"", sensitive: true)
    let d = try Wire.encode(m)
    let n = try #require(Wire.frameLength(d.prefix(4), authorized: true))
    #expect(n == d.count - 4)
    #expect(Wire.decode(Data(d.dropFirst(4))) == m)
}

@Test func frameLimits() {
    #expect(Wire.frameLength(Data([0xff, 0xff, 0xff, 0xff]), authorized: true) == nil)
    #expect(Wire.frameLength(Data([0, 0, 0, 0]), authorized: true) == nil)
    #expect(Wire.frameLength(Data([0, 0, 0x20, 0]), authorized: false) == nil)
    #expect(Wire.frameLength(Data([0, 0, 0x20, 0]), authorized: true) == 0x2000)
}

@Test func unknownFrameTypeRejected() { #expect(Wire.decode(Data([9, 0x7b, 0x7d])) == nil) }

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
    // Подпись проверяет сама система: сертификат назначен своим же корнем.
    var trust: SecTrust?
    SecTrustCreateWithCertificates(cert, SecPolicyCreateBasicX509(), &trust)
    let t = try #require(trust)
    SecTrustSetAnchorCertificates(t, [cert] as CFArray)
    var err: CFError?
    let ok = SecTrustEvaluateWithError(t, &err)
    #expect(ok, "\(String(describing: err))")
}

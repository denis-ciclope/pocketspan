import Foundation
import Security

public struct IdentityError: Error, CustomStringConvertible {
    public let description: String
}

/// This Mac's key and self-signed certificate.
public struct Identity {
    public let identity: SecIdentity
    public let fingerprint: Data

    public init(_ identity: SecIdentity) throws {
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert else {
            throw IdentityError(description: "cannot read the certificate")
        }
        self.identity = identity
        fingerprint = (SecCertificateCopyData(cert) as Data).sha256
    }

    /// Takes the key from the keychain, or creates it on the first launch.
    /// macOS labels a certificate with its CN, so the CN has to be equal to `label`.
    public static func loadOrCreate(label: String) throws -> Identity {
        var found: CFTypeRef?
        let query: [CFString: Any] = [
            kSecClass: kSecClassCertificate, kSecAttrLabel: label,
            kSecReturnRef: true, kSecMatchLimit: kSecMatchLimitOne,
        ]
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecSuccess, let found {
            return try pair(found as! SecCertificate)
        }
        guard status == errSecItemNotFound else { throw keychain("read", status) }
        return try create(label: label)
    }

    private static func create(label: String) throws -> Identity {
        var err: Unmanaged<CFError>?
        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
            kSecPrivateKeyAttrs: [kSecAttrIsPermanent: true, kSecAttrLabel: label,
                                  kSecAttrIsExtractable: false] as [CFString: Any],
        ]
        guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &err) else {
            throw IdentityError(description: "cannot create the key: \(err!.takeRetainedValue())")
        }
        let der = try selfSigned(key: key, name: label)
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else {
            throw IdentityError(description: "the certificate is not readable")
        }
        let add: [CFString: Any] = [kSecClass: kSecClassCertificate, kSecValueRef: cert, kSecAttrLabel: label]
        let st = SecItemAdd(add as CFDictionary, nil)
        guard st == errSecSuccess else { throw keychain("write", st) }
        guard SecItemCopyMatching([kSecClass: kSecClassCertificate, kSecAttrLabel: label] as CFDictionary, nil) == errSecSuccess
        else { throw IdentityError(description: "the saved certificate is not found") }
        return try pair(cert)
    }

    private static func pair(_ cert: SecCertificate) throws -> Identity {
        var id: SecIdentity?
        let st = SecIdentityCreateWithCertificate(nil, cert, &id)
        guard st == errSecSuccess, let id else { throw keychain("find key", st) }
        return try Identity(id)
    }

    private static func keychain(_ what: String, _ st: OSStatus) -> IdentityError {
        IdentityError(description: "keychain, \(what): \(SecCopyErrorMessageString(st, nil) as String? ?? String(st))")
    }

    /// Builds an X.509 certificate. The system makes the signature.
    static func selfSigned(key: SecKey, name: String) throws -> Data {
        guard let pub = SecKeyCopyPublicKey(key), let point = SecKeyCopyExternalRepresentation(pub, nil) as Data? else {
            throw IdentityError(description: "no public key")
        }
        func tlv(_ tag: UInt8, _ parts: Data...) -> Data {
            let body = parts.reduce(Data(), +)
            var len = Data()
            if body.count < 128 { len.append(UInt8(body.count)) }
            else if body.count < 256 { len.append(contentsOf: [0x81, UInt8(body.count)]) }
            else { len.append(contentsOf: [0x82, UInt8(body.count >> 8), UInt8(body.count & 0xff)]) }
            return Data([tag]) + len + body
        }
        let ecdsaSHA256 = tlv(0x30, tlv(0x06, Data([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02])))
        let ecP256 = tlv(0x30, tlv(0x06, Data([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01])),
                         tlv(0x06, Data([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07])))
        let dn = tlv(0x30, tlv(0x31, tlv(0x30, tlv(0x06, Data([0x55, 0x04, 0x03])), tlv(0x0c, Data(name.utf8)))))
        var serial = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        serial[0] = serial[0] & 0x3f | 0x40
        let tbs = tlv(0x30, tlv(0xa0, tlv(0x02, Data([2]))), tlv(0x02, serial), ecdsaSHA256, dn,
                      tlv(0x30, tlv(0x17, Data("250101000000Z".utf8)), tlv(0x17, Data("491231235959Z".utf8))),
                      dn, tlv(0x30, ecP256, tlv(0x03, Data([0]), point)))
        var err: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, tbs as CFData, &err) as Data? else {
            throw IdentityError(description: "cannot sign the certificate: \(err!.takeRetainedValue())")
        }
        return tlv(0x30, tbs, ecdsaSHA256, tlv(0x03, Data([0]), sig))
    }
}

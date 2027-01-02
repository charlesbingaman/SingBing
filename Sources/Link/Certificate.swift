import CryptoKit
import Foundation
import Security

/// The Mac's own certificate. It is made once and kept, because the phones know the Mac by it. Nobody signs it: the six digits are what it is trusted for.
public struct LinkIdentity: Codable, Sendable {
    public enum Fault: Error { case unusable }
    /// Secret. It belongs in the keychain.
    let key: Data
    let certificate: Data
    /// What a phone remembers.
    public var fingerprint: Data { Data(SHA256.hash(data: certificate)) }

    public init() throws {
        let new = P256.Signing.PrivateKey()
        key = new.x963Representation
        certificate = try Self.certificate(new)
    }

    func identity() throws -> SecIdentity {
        let about = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
        guard let secret = SecKeyCreateWithData(key as CFData, about, nil), let paper = SecCertificateCreateWithData(nil, certificate as CFData),
              let identity = SecIdentityCreate(nil, paper, secret) else { throw Fault.unusable }
        return identity
    }

    // MARK: X.509, as little of it as there can be

    private static func item(_ tag: UInt8, _ parts: Data...) -> Data {
        let body = parts.reduce(Data(), +)
        var out = Data([tag])
        if body.count < 0x80 { out.append(UInt8(body.count)) } else {
            let length = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0.drop { $0 == 0 }) }
            out.append(0x80 | UInt8(length.count))
            out += length
        }
        return out + body
    }
    private static func certificate(_ key: P256.Signing.PrivateKey) throws -> Data {
        // ecdsa-with-SHA256, and a name: CN=SingBing.
        let signing = item(0x30, item(0x06, Data([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02])))
        let name = item(0x30, item(0x31, item(0x30, item(0x06, Data([0x55, 0x04, 0x03])), item(0x0C, Data("SingBing".utf8)))))
        var serial = Secret.random(16)
        serial[serial.startIndex] = serial[serial.startIndex] & 0x7F | 0x40
        let dates = item(0x30, item(0x17, Data("260101000000Z".utf8)), item(0x17, Data("491231235959Z".utf8)))
        let body = item(0x30, item(0xA0, item(0x02, Data([2]))), item(0x02, serial), signing, name, dates, name, key.publicKey.derRepresentation)
        return item(0x30, body, signing, item(0x03, Data([0]), try key.signature(for: body).derRepresentation))
    }
}

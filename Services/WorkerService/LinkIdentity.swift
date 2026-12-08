import Foundation
import Security
import CryptoKit
import LocalAuthentication
import SignalboxCore

/// Why this Mac has no usable link identity. These fixed words are all that leaves this file about
/// a failure: never a key, a certificate or the system's own error text.
enum LinkIdentityFailure: String, Error, Equatable, Sendable {
    case locked, unavailable, incomplete
    /// The menu's status line for this failure.
    var status: String {
        switch self {
        case .locked: "Keychain is locked"
        case .unavailable: "Worker identity could not be created"
        case .incomplete: "Worker identity is incomplete"
        }
    }
}
/// A private key that stays where it was made. Only its public half and its signatures come out.
struct LinkIdentityKey: Sendable {
    /// The public point as X9.63: 0x04, X, Y. 65 bytes for P-256.
    let publicKey: Data
    /// ECDSA over the SHA-256 of a message, as DER.
    let sign: @Sendable (Data) throws -> Data
}
struct StoredLinkIdentity: Equatable, Sendable {
    let certificate: Data
    /// Whether the dialer can resolve this certificate with its private key.
    let usable: Bool
}
/// Where the identity is kept. The service uses the login Keychain; tests and fixtures use memory.
protocol LinkIdentityKeychain: Sendable {
    /// The certificate stored under the label, or nil when there is none.
    func stored(label: String) throws -> StoredLinkIdentity?
    /// The private key stored under the label, made in place when there is none.
    func key(label: String) throws -> LinkIdentityKey
    func add(certificate: Data, label: String) throws
}

/// One fixed-shape X.509 certificate, encoded by hand because Security has no public call that
/// makes one: version 3, a P-256 key, signed by that same key with ECDSA and SHA-256, one name as
/// both subject and issuer, marked as its own authority. Its life is fixed rather than counted
/// from this Mac's clock, so a clock that disagrees with the Studio's cannot make it "not yet valid".
enum LinkCertificate {
    static let notBefore = "260101000000Z"
    static let notAfter = "491231235959Z"
    private static let ecdsaWithSHA256 = Data([0x30, 0x0A, 0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02])
    private static let p256PublicKey = Data([0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
                                             0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07])
    private static func der(_ tag: UInt8, _ parts: Data...) -> Data {
        let content = parts.reduce(Data(), +)
        var out = Data([tag])
        switch content.count {
        case ..<128: out.append(UInt8(content.count))
        case ..<256: out.append(contentsOf: [0x81, UInt8(content.count)])
        default: out.append(contentsOf: [0x82, UInt8((content.count >> 8) & 255), UInt8(content.count & 255)])
        }
        return out + content
    }
    static func selfSigned(name: String, key: LinkIdentityKey) throws -> Data {
        guard key.publicKey.count == 65, key.publicKey.first == 4, !name.isEmpty, name.utf8.count <= 64 else { throw LinkIdentityFailure.unavailable }
        var serial = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, serial.count, &serial) == errSecSuccess else { throw LinkIdentityFailure.unavailable }
        serial[0] = (serial[0] & 0x3F) | 0x40 // positive, and no leading zero to trim
        let who = der(0x30, der(0x31, der(0x30, Data([0x06, 0x03, 0x55, 0x04, 0x03]), der(0x0C, Data(name.utf8)))))
        let life = der(0x30, der(0x17, Data(notBefore.utf8)), der(0x17, Data(notAfter.utf8)))
        let subjectKey = der(0x30, p256PublicKey, der(0x03, Data([0]), key.publicKey))
        let keyIdentifier = der(0x30, Data([0x06, 0x03, 0x55, 0x1D, 0x0E]), der(0x04, der(0x04, Data(Insecure.SHA1.hash(data: key.publicKey)))))
        let ownAuthority = der(0x30, Data([0x06, 0x03, 0x55, 0x1D, 0x13, 0x01, 0x01, 0xFF]), der(0x04, Data([0x30, 0x03, 0x01, 0x01, 0xFF])))
        let body = der(0x30, Data([0xA0, 0x03, 0x02, 0x01, 0x02]), der(0x02, Data(serial)), ecdsaWithSHA256, who, life, who, subjectKey,
                       der(0xA3, der(0x30, keyIdentifier, ownAuthority)))
        let signature: Data
        do { signature = try key.sign(body) } catch { throw LinkIdentityFailure.unavailable }
        guard !signature.isEmpty, signature.count <= 80 else { throw LinkIdentityFailure.unavailable }
        return der(0x30, body, ecdsaWithSHA256, der(0x03, Data([0]), signature))
    }
    /// The fingerprint the dialer computes for a peer: SHA-256 of the X9.63 public key, in hex.
    static func fingerprint(publicKey: Data) -> PublicKeyFingerprint? {
        try? PublicKeyFingerprint(sha256: SHA256.hash(data: publicKey).map { String(format: "%02x", $0) }.joined())
    }
    static func fingerprint(certificate: Data) -> PublicKeyFingerprint? {
        guard let value = SecCertificateCreateWithData(nil, certificate as CFData), let key = SecCertificateCopyKey(value),
              let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
        return fingerprint(publicKey: bytes)
    }
    /// Reads one DER element off the front: its tag, the whole element and its content.
    private static func take(_ bytes: inout Data) -> (tag: UInt8, whole: Data, content: Data)? {
        let all = [UInt8](bytes)
        guard all.count >= 2 else { return nil }
        var length = Int(all[1]), header = 2
        if all[1] & 0x80 != 0 {
            let count = Int(all[1] & 0x7F)
            guard count == 1 || count == 2, all.count >= 2 + count else { return nil }
            length = all[2..<(2 + count)].reduce(0) { $0 << 8 | Int($1) }; header = 2 + count
        }
        guard all.count >= header + length else { return nil }
        bytes = Data(all[(header + length)...])
        return (all[0], Data(all[..<(header + length)]), Data(all[header..<(header + length)]))
    }
    /// Whether the certificate's signature is this key's, over exactly the signed part. Checked
    /// here because a trust evaluation does not check the signature of the anchor it was given.
    static func signed(_ certificate: Data, by publicKey: Data) -> Bool {
        var rest = certificate
        guard let outer = take(&rest), outer.tag == 0x30, rest.isEmpty else { return false }
        var inner = outer.content
        guard let body = take(&inner), body.tag == 0x30, let algorithm = take(&inner), algorithm.whole == ecdsaWithSHA256,
              let bits = take(&inner), bits.tag == 0x03, inner.isEmpty, bits.content.first == 0,
              let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: Data(bits.content.dropFirst())) else { return false }
        return key.isValidSignature(signature, for: body.whole)
    }
    /// Whether this is a certificate for exactly this key, really signed by it, that the dialer's
    /// own peer check accepts as its own anchor.
    static func accepted(_ certificate: Data, as fingerprint: PublicKeyFingerprint) -> Bool {
        guard let value = SecCertificateCreateWithData(nil, certificate as CFData), let key = SecCertificateCopyKey(value),
              let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data?, Self.fingerprint(publicKey: bytes) == fingerprint,
              signed(certificate, by: bytes) else { return false }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates([value] as CFArray, SecPolicyCreateBasicX509(), &trust) == errSecSuccess, let trust else { return false }
        return NativeTLSStream.validate(trust, pin: fingerprint) == fingerprint
    }
}

/// This Mac's own link identity: a key made here that never leaves, and a certificate naming it.
/// Trust comes from the code two people compare and the key the Studio then pins, not from the
/// certificate, so nothing signs it but its own key.
struct LinkIdentity: Sendable {
    /// The label the dialer asks the Keychain for.
    static let label = "com.signalbox.worker.tls.identity"
    let keychain: any LinkIdentityKeychain
    var label = Self.label
    private func attempt<T>(_ work: () throws -> T) throws -> T {
        do { return try work() } catch let failure as LinkIdentityFailure { throw failure } catch { throw LinkIdentityFailure.unavailable }
    }
    /// The fingerprint of the identity already here, or nil when there is none. A certificate
    /// whose key is missing is an error, never a reason to use or make another credential.
    func fingerprint() throws -> PublicKeyFingerprint? {
        guard let stored = try attempt({ try keychain.stored(label: label) }) else { return nil }
        guard stored.usable, let value = LinkCertificate.fingerprint(certificate: stored.certificate) else { throw LinkIdentityFailure.incomplete }
        return value
    }
    /// Makes the identity once. A second call returns the same fingerprint and writes nothing,
    /// because a new key would break the pin the Studio holds.
    func create() throws -> PublicKeyFingerprint {
        if let existing = try fingerprint() { return existing }
        let key = try attempt { try keychain.key(label: label) }
        let certificate = try LinkCertificate.selfSigned(name: label, key: key)
        // Checked before anything is stored: it names this key and the dialer's own check accepts it.
        guard let made = LinkCertificate.fingerprint(publicKey: key.publicKey), LinkCertificate.fingerprint(certificate: certificate) == made,
              LinkCertificate.accepted(certificate, as: made) else { throw LinkIdentityFailure.unavailable }
        try attempt { try keychain.add(certificate: certificate, label: label) }
        guard try fingerprint() == made else { throw LinkIdentityFailure.incomplete }
        return made
    }
}

/// The user's own keychains, as the dialer searches them, or one named keychain file when a
/// check has to stay out of them. Nothing here prompts: a locked keychain is reported.
struct SystemLinkIdentityKeychain: LinkIdentityKeychain, @unchecked Sendable {
    private final class Held: @unchecked Sendable { let key: SecKey; init(_ key: SecKey) { self.key = key } }
    let keychain: SecKeychain?
    init(keychain: SecKeychain? = nil) { self.keychain = keychain }
    private func search(_ query: [String: Any]) -> [String: Any] {
        var query = query
        let context = LAContext(); context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        query[kSecReturnRef as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        if let keychain { query[kSecMatchSearchList as String] = [keychain] }
        return query
    }
    private static func failure(_ status: OSStatus) -> LinkIdentityFailure {
        [errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled].contains(status) ? .locked : .unavailable
    }
    private func requireUnlocked() throws {
        var status = SecKeychainStatus()
        guard SecKeychainGetStatus(keychain, &status) == errSecSuccess else { throw LinkIdentityFailure.unavailable }
        guard status & kSecUnlockStateStatus != 0 else { throw LinkIdentityFailure.locked }
        guard status & kSecWritePermStatus != 0 else { throw LinkIdentityFailure.unavailable }
    }
    func stored(label: String) throws -> StoredLinkIdentity? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search([kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: label]) as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let result, CFGetTypeID(result) == SecCertificateGetTypeID() else { throw Self.failure(status) }
        let usable = (try? NativeControllerDialer.identity(label: label, in: keychain)) != nil
        return .init(certificate: SecCertificateCopyData(result as! SecCertificate) as Data, usable: usable)
    }
    /// What the key is made with: P-256, kept in the keychain, and not exportable from it.
    static func attributes(label: String, keychain: SecKeychain?) -> [String: Any] {
        var attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits as String: 256,
            kSecAttrIsPermanent as String: true, kSecAttrIsExtractable as String: false, kSecAttrLabel as String: label]
        if let keychain { attributes[kSecUseKeychain as String] = keychain }
        return attributes
    }
    /// Wraps a key so that only its public half and its signatures can be reached.
    static func handle(_ key: SecKey) throws -> LinkIdentityKey {
        guard let half = SecKeyCopyPublicKey(key), let bytes = SecKeyCopyExternalRepresentation(half, nil) as Data?, bytes.count == 65, bytes.first == 4,
              SecKeyIsAlgorithmSupported(key, .sign, .ecdsaSignatureMessageX962SHA256) else { throw LinkIdentityFailure.unavailable }
        let held = Held(key)
        return LinkIdentityKey(publicKey: bytes) { message in
            guard let signature = SecKeyCreateSignature(held.key, .ecdsaSignatureMessageX962SHA256, message as CFData, nil) as Data? else { throw LinkIdentityFailure.unavailable }
            return signature
        }
    }
    func key(label: String) throws -> LinkIdentityKey {
        try requireUnlocked()
        var found: CFTypeRef?
        let status = SecItemCopyMatching(search([kSecClass as String: kSecClassKey, kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
                                                 kSecAttrLabel as String: label]) as CFDictionary, &found)
        // A key left by an attempt that could not store its certificate is used again, not doubled.
        if status == errSecSuccess, let found, CFGetTypeID(found) == SecKeyGetTypeID() { return try Self.handle(found as! SecKey) }
        guard status == errSecItemNotFound else { throw Self.failure(status) }
        guard let made = SecKeyCreateRandomKey(Self.attributes(label: label, keychain: keychain) as CFDictionary, nil) else { throw LinkIdentityFailure.unavailable }
        return try Self.handle(made)
    }
    func add(certificate: Data, label: String) throws {
        try requireUnlocked()
        guard let value = SecCertificateCreateWithData(nil, certificate as CFData) else { throw LinkIdentityFailure.unavailable }
        var item: [String: Any] = [kSecClass as String: kSecClassCertificate, kSecValueRef as String: value, kSecAttrLabel as String: label]
        if let keychain { item[kSecUseKeychain as String] = keychain }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Self.failure(status) }
    }
}

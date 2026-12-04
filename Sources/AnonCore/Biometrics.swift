import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Guarda la contraseña cifrada con una clave del Secure Enclave que solo funciona con Touch ID.
/// Si cambian las huellas registradas en el Mac, la clave deja de servir y hay que volver a activarlo.
public struct BiometricStore: Sendable {
    struct File: Codable {
        var enclaveKey: String
        var ephemeral: String
        var sealed: String
    }

    let url: URL
    let requireTouch: Bool

    public init(vaultURL: URL) {
        self.init(url: vaultURL.deletingLastPathComponent().appendingPathComponent("touchid.json"), requireTouch: true)
    }

    init(url: URL, requireTouch: Bool) {
        self.url = url
        self.requireTouch = requireTouch
    }

    public static var available: Bool {
        SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    public var isEnrolled: Bool { FileManager.default.fileExists(atPath: url.path) }

    private static func wrapKey(_ shared: SharedSecret, salt: Data) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("anonimizador-alumnos".utf8), outputByteCount: 32)
    }

    func enroll(secret: Data) throws {
        var error: Unmanaged<CFError>?
        let flags: SecAccessControlCreateFlags = requireTouch ? [.privateKeyUsage, .biometryCurrentSet] : [.privateKeyUsage]
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &error) else {
            throw AnonError.keyDerivationFailed
        }
        let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let pub = ephemeral.publicKey.rawRepresentation
        let key = Self.wrapKey(try ephemeral.sharedSecretFromKeyAgreement(with: enclave.publicKey), salt: pub)
        let f = File(enclaveKey: enclave.dataRepresentation.base64EncodedString(), ephemeral: pub.base64EncodedString(),
                     sealed: try Crypto.seal(secret, key: key).base64EncodedString())
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(f).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Pide la huella y devuelve la contraseña. Bloquea: hay que llamarlo fuera del hilo principal.
    public func unlock(reason: String) throws -> String {
        let f = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        guard let blob = Data(base64Encoded: f.enclaveKey), let pub = Data(base64Encoded: f.ephemeral), let sealed = Data(base64Encoded: f.sealed) else {
            throw AnonError.corruptVault
        }
        let ctx = LAContext()
        ctx.localizedReason = reason
        ctx.localizedFallbackTitle = ""
        let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob, authenticationContext: requireTouch ? ctx : nil)
        let key = Self.wrapKey(try enclave.sharedSecretFromKeyAgreement(with: try P256.KeyAgreement.PublicKey(rawRepresentation: pub)), salt: pub)
        return String(decoding: try Crypto.open(sealed, key: key), as: UTF8.self)
    }

    public func disable() { try? FileManager.default.removeItem(at: url) }
}

import CommonCrypto
import CryptoKit
import Foundation
import Security

public enum AnonError: LocalizedError {
    case wrongPassword
    case corruptVault
    case newerVault
    case vaultAlreadyExists
    case weakPassword
    case keyDerivationFailed
    case unsupportedFile(String)
    case invalidFile(String)
    case toolFailed(String)
    case noNameColumn
    case invalidPrefix
    case duplicateName(String)
    case emptyName
    case termTooShort
    case termExists(String)
    case termInOtherList(String)
    case termIsStudent(String, String)
    case reservedLabel(String)
    case labelHasName(String)
    case profileExists(String)

    public var errorDescription: String? {
        switch self {
        case .wrongPassword: return tr("Contraseña incorrecta.")
        case .corruptVault: return tr("El archivo de la bóveda está dañado o no es válido.")
        case .newerVault: return tr("Esta bóveda se creó con una versión más nueva de la app.")
        case .vaultAlreadyExists: return tr("Ya existe una bóveda en esa ubicación.")
        case .weakPassword: return tr("La contraseña debe tener al menos 8 caracteres.")
        case .keyDerivationFailed: return tr("No se pudo generar la clave de cifrado.")
        case .unsupportedFile(let msg): return msg
        case .invalidFile(let msg): return msg
        case .toolFailed(let msg): return tr("Error al procesar el archivo: %@", msg)
        case .noNameColumn: return tr("Marca al menos una columna como «Nombre».")
        case .invalidPrefix: return tr("El prefijo debe tener entre 1 y 6 letras (A-Z).")
        case .duplicateName(let n): return tr("Ya hay un alumno que se llama «%@».", n)
        case .emptyName: return tr("El nombre no puede estar vacío.")
        case .termTooShort: return tr("Escribe al menos dos letras o números.")
        case .termExists(let t): return tr("«%@» ya está en la lista.", t)
        case .termInOtherList(let t): return tr("«%@» está en la otra lista. Quítala de allí primero.", t)
        case .termIsStudent(let t, let c): return tr("«%@» es como se llama un alumno (%@): no se puede dejar a la vista.", t, c)
        case .reservedLabel(let l): return tr("La app ya usa la etiqueta %@ para otra cosa. Elige otra.", l)
        case .labelHasName(let l): return tr("La etiqueta %@ lleva el nombre de un alumno. Elige otra.", l)
        case .profileExists(let n): return tr("Ya hay un perfil que se llama «%@».", n)
        }
    }
}

/// Primitivas criptográficas: PBKDF2-SHA256 para derivar la clave y AES-256-GCM para cifrar.
public enum Crypto {
    public static let defaultIterations = 600_000

    public static func randomBytes(_ count: Int) -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!)
        }
        precondition(status == errSecSuccess, "No se pudieron generar bytes aleatorios")
        return data
    }

    public static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let pw = Array(password.precomposedStringWithCanonicalMapping.utf8)
        guard !pw.isEmpty, !salt.isEmpty else { throw AnonError.keyDerivationFailed }
        var derived = [UInt8](repeating: 0, count: 32)
        let derivedCount = derived.count
        let status = pw.withUnsafeBufferPointer { pwPtr in
            salt.withUnsafeBytes { saltPtr in
                derived.withUnsafeMutableBufferPointer { outPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        UnsafeRawPointer(pwPtr.baseAddress!).assumingMemoryBound(to: CChar.self),
                        pwPtr.count,
                        saltPtr.bindMemory(to: UInt8.self).baseAddress!,
                        saltPtr.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        outPtr.baseAddress!,
                        derivedCount
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw AnonError.keyDerivationFailed }
        return SymmetricKey(data: derived)
    }

    /// Devuelve nonce (12) + texto cifrado + etiqueta (16).
    public static func seal(_ plaintext: Data, key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw AnonError.keyDerivationFailed
        }
        return combined
    }

    public static func open(_ combined: Data, key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(box, using: key)
    }
}

extension Data {
    /// Base64 apto para URL y sin relleno: solo letras, números, «-» y «_».
    public var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public init?(base64URL: String) {
        var s = base64URL.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s.append("=") }
        self.init(base64Encoded: s)
    }
}

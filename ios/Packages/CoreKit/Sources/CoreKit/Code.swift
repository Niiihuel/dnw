import Foundation

#if canImport(CryptoKit)
import CommonCrypto
import CryptoKit
#else
import Crypto
import CryptoExtras
#endif

/// Un código para dictar o escribir: sin las letras que se confunden con números.
public struct Code: Hashable, Sendable {
    /// Cuántos símbolos tiene. Cada uno son 5 bits.
    public enum Kind: Int, Sendable {
        /// Para que entre la otra persona. Vence a los 10 minutos.
        case invitation = 8
        /// Para volver a entrar desde un teléfono nuevo. No vence, y es imposible de adivinar.
        case recovery = 24
    }

    public let kind: Kind
    public let symbols: String

    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    /// Uno nuevo, con el generador de azar seguro del sistema.
    public init(_ kind: Kind) {
        self.kind = kind
        symbols = String((0..<kind.rawValue).map { _ in Self.alphabet.randomElement()! })
    }

    /// Lo que escribió una persona: acepta minúsculas, espacios y guiones, y lee la O como 0 y la I o la L como 1.
    public init?(_ kind: Kind, typed text: String) {
        let clean = text.uppercased().compactMap { symbol -> Character? in
            switch symbol {
            case "O": "0"
            case "I", "L": "1"
            default: Self.alphabet.contains(symbol) ? symbol : nil
            }
        }
        guard clean.count == kind.rawValue else { return nil }
        self.kind = kind
        symbols = String(clean)
    }

    /// De a cuatro: "K7P4", "MX2Q".
    public var groups: [String] {
        stride(from: 0, to: symbols.count, by: 4).map { String(symbols.dropFirst($0).prefix(4)) }
    }

    /// Tarda a propósito: es lo que hace caro probar códigos al azar.
    @concurrent
    public func secrets() async -> CodeSecrets {
        let stretched = stretch(symbols, salt: "dnw/\(kind)")
        func derive(_ use: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: stretched, info: Data(use.utf8), outputByteCount: 32)
        }
        return CodeSecrets(proof: derive("proof").withUnsafeBytes { Data($0) }, wrapping: derive("wrapping"))
    }
}

/// Lo que sale de un código. La prueba va al servidor, que no puede volver de ella al código ni a la clave.
public struct CodeSecrets: Sendable {
    public let proof: Data
    let wrapping: SymmetricKey

    public func wrap(_ key: SpaceKey) throws -> Data {
        try seal(key.data, using: wrapping, context: "space-key")
    }

    public func unwrap(_ wrapped: Data) throws -> SpaceKey {
        guard let key = SpaceKey(try open(wrapped, using: wrapping, context: "space-key")) else { throw CocoaError(.coderReadCorrupt) }
        return key
    }
}

/// PBKDF2 con 600.000 vueltas, lo que recomienda OWASP para SHA-256.
func stretch(_ text: String, salt: String, rounds: UInt32 = 600_000) -> SymmetricKey {
    #if canImport(CryptoKit)
    var derived = [UInt8](repeating: 0, count: 32)
    let salt = Array(salt.utf8)
    let status = CCKeyDerivationPBKDF(
        CCPBKDFAlgorithm(kCCPBKDF2), text, text.utf8.count, salt, salt.count,
        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &derived, derived.count
    )
    precondition(status == kCCSuccess, "CommonCrypto solo falla si los parámetros están mal")
    return SymmetricKey(data: derived)
    #else
    return try! KDF.Insecure.PBKDF2.deriveKey(
        from: Data(text.utf8), salt: Data(salt.utf8), using: .sha256, outputByteCount: 32, unsafeUncheckedRounds: Int(rounds)
    )
    #endif
}

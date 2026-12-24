import Foundation

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// La clave del espacio. La tienen solo los dos teléfonos y cifra todo lo que pasa por el servidor.
public struct SpaceKey: Equatable, Sendable {
    private let key: SymmetricKey

    public init() { key = SymmetricKey(size: .bits256) }

    public init?(_ data: Data) {
        guard data.count == 32 else { return nil }
        key = SymmetricKey(data: data)
    }

    var data: Data { key.withUnsafeBytes { Data($0) } }

    /// Qué es lo cifrado y de quién. Va autenticado: el servidor no puede hacer pasar una cosa por otra.
    public enum Item: Sendable {
        case profile(UUID), preview(UUID), document(UUID), live(UUID)

        var context: String {
            switch self {
            case .profile(let id): "profile/\(id)"
            case .preview(let id): "preview/\(id)"
            case .document(let id): "document/\(id)"
            case .live(let canvas): "live/\(canvas)"
            }
        }
    }

    public func seal(_ data: Data, as item: Item) throws -> Data {
        try CoreKit.seal(data, using: key, context: item.context)
    }

    /// Falla si alguien tocó lo cifrado, si es de otro espacio o si no es lo que dice ser.
    public func open(_ sealed: Data, as item: Item) throws -> Data {
        try CoreKit.open(sealed, using: key, context: item.context)
    }
}

func seal(_ data: Data, using key: SymmetricKey, context: String) throws -> Data {
    guard let sealed = try AES.GCM.seal(data, using: key, authenticating: Data(context.utf8)).combined else { throw CocoaError(.coderInvalidValue) }
    return sealed
}

func open(_ sealed: Data, using key: SymmetricKey, context: String) throws -> Data {
    try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: Data(context.utf8))
}

import Foundation

/// Con qué entra este teléfono. Va al llavero.
public struct Credentials: Codable, Equatable, Sendable {
    let device: UUID
    var space: UUID
    var user: UUID
    var key: Data
    /// El de la app. Rota una vez por día.
    var token: Data
    /// Mandado al servidor pero sin respuesta: se reintenta con el mismo.
    var nextToken: Data?
    var rotatedAt: Date
    /// El de los widgets y los avisos. No rota: si lo hicieran las tres piezas, se pisarían y se cerraría la sesión.
    let reader: Data
    /// Se guardan antes de la primera respuesta, para que reintentar no deje un espacio a medio crear.
    var hasEntered: Bool

    init() {
        device = UUID()
        space = UUID()
        user = UUID()
        key = SpaceKey().data
        token = .random()
        rotatedAt = .now
        reader = .random()
        hasEntered = false
    }
}

extension Data {
    static func random(count: Int = 32) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}

/// Dónde se guardan los secretos. En el teléfono, el llavero.
public protocol SecretStore: Sendable {
    func credentials() throws -> Credentials?
    func save(_ credentials: Credentials?) throws
    func recoveryCode() throws -> Code?
    func save(recovery code: Code?) throws
}

#if canImport(Security)
import Security

public struct Keychain: SecretStore {
    public init() {}

    private enum Item {
        /// Solo en este teléfono, para la app, los widgets y los avisos. Se puede leer con el teléfono bloqueado.
        case credentials
        /// Pasa al teléfono nuevo si la persona usa el llavero de iCloud, que también va cifrado de punta a punta.
        case recovery

        var query: [CFString: Any] {
            let common: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "dnw"]
            let own: [CFString: Any] = switch self {
            case .credentials: [kSecAttrAccount: "credentials", kSecAttrAccessGroup: AppGroup.identifier]
            case .recovery: [kSecAttrAccount: "recovery", kSecAttrSynchronizable: true]
            }
            return common.merging(own) { $1 }
        }

        var accessible: CFString {
            switch self {
            case .credentials: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            case .recovery: kSecAttrAccessibleAfterFirstUnlock
            }
        }
    }

    public func credentials() throws -> Credentials? {
        try read(.credentials).map { try JSONDecoder().decode(Credentials.self, from: $0) }
    }

    public func save(_ credentials: Credentials?) throws {
        try write(credentials.map { try JSONEncoder().encode($0) }, to: .credentials)
    }

    public func recoveryCode() throws -> Code? {
        try read(.recovery).flatMap { Code(.recovery, typed: String(decoding: $0, as: UTF8.self)) }
    }

    public func save(recovery code: Code?) throws {
        try write(code.map { Data($0.symbols.utf8) }, to: .recovery)
    }

    private func read(_ item: Item) throws -> Data? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item.query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return found as? Data
    }

    private func write(_ data: Data?, to item: Item) throws {
        guard let data else {
            let status = SecItemDelete(item.query as CFDictionary)
            return try check(status == errSecItemNotFound ? errSecSuccess : status)
        }
        let status = SecItemUpdate(item.query as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard status == errSecItemNotFound else { return try check(status) }
        try check(SecItemAdd(item.query.merging([kSecValueData: data, kSecAttrAccessible: item.accessible]) { $1 } as CFDictionary, nil))
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
#endif

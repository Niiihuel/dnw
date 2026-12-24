import Foundation

/// Lo que cada persona elige para su propio teléfono. No sale de acá.
public enum Privacy {
    public static let locksKey = "locks"
    public static let hidesContentKey = "hidesContent"

    #if canImport(Darwin)
    /// En el App Group, porque también lo leen los widgets y los avisos.
    public static var store: UserDefaults { UserDefaults(suiteName: AppGroup.identifier) ?? .standard }
    /// Que los avisos lleguen sin nombre ni dibujo.
    public static var hidesContent: Bool { store.bool(forKey: hidesContentKey) }
    #endif
}

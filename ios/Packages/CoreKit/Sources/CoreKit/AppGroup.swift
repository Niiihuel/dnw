import Foundation

/// Lo que comparten la app, los widgets y la extensión de notificaciones.
public enum AppGroup {
    public static let identifier = "group.io.github.niiihuel.dnw"

    #if canImport(Darwin)  // En Linux solo corren las pruebas, que usan su propia carpeta.
    /// `nil` si la app se firmó sin el App Group.
    public static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }
    #endif
}

/// Con qué nombre conoce iOS a cada widget.
public enum WidgetKind {
    public static let lastDrawing = "LastDrawing"
}

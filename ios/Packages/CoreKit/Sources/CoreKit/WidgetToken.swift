import Foundation

/// El token para actualizar los widgets. iOS se lo da a la extensión de widgets; la app lo lee del App Group.
public struct WidgetToken: Sendable {
    private let file: URL

    public init(in container: URL) {
        file = container.appending(path: "widget-token")
    }

    public func save(_ token: Data) throws {
        try Data(token.hex.utf8).write(to: file, options: .atomic)
    }

    /// `nil` hasta que se pone el primer widget.
    public func load() -> String? {
        try? String(contentsOf: file, encoding: .utf8)
    }
}

extension Data {
    /// Como lo espera Apple en la dirección del push.
    public var hex: String { map { String(format: "%02x", $0) }.joined() }
}

import Foundation

/// El token para actualizar los widgets. iOS se lo da a la extensión de widgets, que puede no llegar a mandarlo: queda en
/// el App Group y lo manda el primero que pueda.
public struct WidgetToken: Sendable {
    private let file: URL
    private let sent: URL

    public init(in container: URL) {
        file = container.appending(path: "widget-token")
        sent = container.appending(path: "widget-token-sent")
    }

    public func save(_ token: Data) throws {
        try Data(token.hex.utf8).write(to: file, options: .atomic)
    }

    /// `nil` hasta que se pone el primer widget.
    public func load() -> String? {
        try? String(contentsOf: file, encoding: .utf8)
    }

    /// Lo manda si el servidor de esta sesión todavía no lo tiene.
    func deliver(_ api: API, _ mine: Credentials) async throws {
        guard let token = load() else { return }
        let mark = "\(mine.device) \(token)"
        guard (try? String(contentsOf: sent, encoding: .utf8)) != mark else { return }
        try await api.register(.widgets, token, mine.reader)
        try Data(mark.utf8).write(to: sent, options: .atomic)
    }
}

extension Data {
    /// Como lo espera Apple en la dirección del push.
    public var hex: String { map { String(format: "%02x", $0) }.joined() }
}

import Foundation

/// Lo que pone el teléfono: por dónde se conecta y dónde guarda las cosas. En las pruebas, carpetas y secretos sueltos.
public struct Phone: Sendable {
    let api: API
    let secrets: any SecretStore
    let files: Files
    let widgetToken: WidgetToken

    public init(server: URL, secrets: any SecretStore, container: URL, caches: URL) throws {
        api = API(server: server)
        self.secrets = secrets
        files = try Files(container: container, caches: caches)
        widgetToken = WidgetToken(in: container)
    }

    #if canImport(Security)
    /// El de verdad. Falla si la app se firmó sin el App Group.
    public static func real() throws -> Phone {
        guard let container = AppGroup.directory,
            let server = (Bundle.main.object(forInfoDictionaryKey: "DNWServer") as? String).flatMap(URL.init(string:))
        else { throw CocoaError(.fileNoSuchFile) }
        return try Phone(server: server, secrets: Keychain(), container: container, caches: .cachesDirectory)
    }
    #endif

    /// Con qué se va a presentar este teléfono. Se guarda antes del primer pedido, así un reintento usa lo mismo.
    func draft() throws -> Credentials {
        if let saved = try secrets.credentials(), !saved.hasEntered { return saved }
        let new = Credentials()
        try secrets.save(new)
        return new
    }

    /// Un archivo de un dibujo: del teléfono si está, y si no, del servidor.
    func piece(_ piece: Files.Piece, of drawing: UUID, _ mine: Credentials) async throws -> Data {
        if let saved = files.cached(piece, drawing) { return saved }
        let links = try await api.links(drawing, mine.token)
        let data = try await open(piece, of: drawing, from: piece == .preview ? links.preview : links.document, mine)
        files.cache(data, piece, drawing)
        return data
    }

    func open(_ piece: Files.Piece, of drawing: UUID, from link: URL, _ mine: Credentials) async throws -> Data {
        guard let key = SpaceKey(mine.key) else { throw CocoaError(.coderReadCorrupt) }
        return try key.open(try await api.download(link), as: piece == .preview ? .preview(drawing) : .document(drawing))
    }
}

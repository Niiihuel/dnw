import Foundation

/// Lo que este teléfono guarda en disco, ya descifrado. iOS lo protege hasta el primer desbloqueo después de prenderlo.
public struct Files: Sendable {
    /// Lo que comparten la app, los widgets y los avisos, y lo que todavía no se mandó.
    private let shared: URL
    /// Lo que se puede volver a bajar: iOS lo borra si falta lugar.
    private let cache: URL

    enum Piece: String, CaseIterable { case preview, document }

    public init(container: URL, caches: URL) throws {
        shared = container.appending(path: "space", directoryHint: .isDirectory)
        cache = caches.appending(path: "drawings", directoryHint: .isDirectory)
        for directory in [cache, outbox] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        #if canImport(Darwin)
        // La copia de iCloud no siempre va cifrada de punta a punta, y todo esto se puede volver a bajar.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directory = shared
        try directory.setResourceValues(values)
        #endif
    }

    func read<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
        (try? Data(contentsOf: shared.appending(path: name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func write(_ value: some Encodable, _ name: String) throws {
        try JSONEncoder().encode(value).write(to: shared.appending(path: name), options: .atomic)
    }

    // MARK: Dibujos

    func cached(_ piece: Piece, _ drawing: UUID) -> Data? {
        [outbox, cache].lazy.compactMap { try? Data(contentsOf: $0.appending(path: "\(drawing).\(piece)")) }.first
    }

    func cache(_ data: Data, _ piece: Piece, _ drawing: UUID) {
        // Si no hay lugar, se vuelve a bajar la próxima vez.
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? data.write(to: cache.appending(path: "\(drawing).\(piece)"), options: .atomic)
    }

    func queue(_ pieces: [Piece: Data], _ drawing: UUID) throws {
        for (piece, data) in pieces {
            try data.write(to: outbox.appending(path: "\(drawing).\(piece)"), options: .atomic)
        }
    }

    func queued(_ piece: Piece, _ drawing: UUID) -> Data? {
        try? Data(contentsOf: outbox.appending(path: "\(drawing).\(piece)"))
    }

    func unqueue(_ drawing: UUID) {
        for piece in Piece.allCases {
            let file = outbox.appending(path: "\(drawing).\(piece)")
            if let data = try? Data(contentsOf: file) { cache(data, piece, drawing) }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Lo que quedaba de un dibujo que ya no existe, o que terminó siendo otro.
    func forget(_ drawing: UUID) {
        for directory in [outbox, cache] {
            for piece in Piece.allCases { try? FileManager.default.removeItem(at: directory.appending(path: "\(drawing).\(piece)")) }
        }
    }

    private var outbox: URL { shared.appending(path: "outbox", directoryHint: .isDirectory) }

    func draft(_ name: String) -> Data? { try? Data(contentsOf: shared.appending(path: "draft-\(name)")) }

    func keep(_ draft: Data?, _ name: String) {
        // Si no se puede guardar, el dibujo sigue en pantalla.
        if let draft { try? draft.write(to: shared.appending(path: "draft-\(name)"), options: .atomic) } else { erase("draft-\(name)") }
    }

    // MARK: El dibujo de los widgets

    func latestImage(_ drawing: UUID) -> URL { shared.appending(path: "latest-\(drawing).jpg") }

    /// Borra las imágenes que ningún widget va a volver a mostrar.
    func keepOnlyLatestImage(_ drawing: UUID?) {
        let kept = drawing.map { latestImage($0).lastPathComponent }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: shared.path())) ?? []
        for name in names where name.hasPrefix("latest-") && name != kept { erase(name) }
    }

    func erase(_ name: String) {
        try? FileManager.default.removeItem(at: shared.appending(path: name))
    }

    /// Al salir del espacio no queda nada.
    func erase() {
        for directory in [shared, cache] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path())) ?? [] {
                try? FileManager.default.removeItem(at: directory.appending(path: name))
            }
        }
        try? FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
    }
}

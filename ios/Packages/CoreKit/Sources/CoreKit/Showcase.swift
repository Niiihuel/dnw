import Foundation

/// El último dibujo de la otra persona, listo para que lo muestre un widget aunque no haya conexión.
///
/// Lo actualizan la app, los widgets y la extensión de avisos, el que se entere primero.
public struct Showcase: Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public let drawing: UUID
        public let author: UUID
        public let sentAt: Date

        public init(drawing: UUID, author: UUID, sentAt: Date) {
            self.drawing = drawing
            self.author = author
            self.sentAt = sentAt
        }
    }

    private let phone: Phone

    public init(_ phone: Phone) { self.phone = phone }

    /// `nil` si la otra persona todavía no mandó ninguno.
    public var item: Item? { phone.files.read(Item.self, "latest.json") }

    public var image: URL? { item.map { phone.files.latestImage($0.drawing) } }

    /// Quién es la otra persona, como la vio la app la última vez.
    public var partner: Profile? {
        guard let me = try? phone.secrets.credentials()?.user else { return nil }
        return phone.files.read(Snapshot.self, "space.json")?.people.first { $0.id != me }?.profile
    }

    /// Si ese dibujo, que acaba de llegar, completa una mitad que hizo este teléfono.
    public func completesAHalf(_ drawing: UUID) -> Bool {
        phone.files.read(Snapshot.self, "space.json")?.drawings.contains { $0.id == drawing.twin } ?? false
    }

    /// Si este teléfono ya está en un espacio.
    public var isReady: Bool { (try? phone.secrets.credentials())?.hasEntered ?? false }

    /// Trae el último, si hay uno más nuevo. Devuelve si cambió.
    @discardableResult
    public func refresh() async throws -> Bool {
        guard let mine = try phone.secrets.credentials(), mine.hasEntered else { return false }
        try? await phone.widgetToken.deliver(phone.api, mine)
        guard let latest = try await phone.api.latest(mine.reader).drawing else {
            // Todavía no mandó nada, o borró su cuenta: entonces tampoco queda acá.
            guard item != nil else { return false }
            phone.files.erase("latest.json")
            phone.files.keepOnlyLatestImage(nil)
            return true
        }
        guard latest.id != item?.drawing else { return false }
        let image = if let saved = phone.files.cached(.preview, latest.id) { saved } else {
            try await phone.open(.preview, of: latest.id, from: latest.preview, mine)
        }
        // Mientras bajaba pudo terminar otra pieza con uno más nuevo.
        guard latest.sentAt > item?.sentAt ?? .distantPast else { return false }
        try image.write(to: phone.files.latestImage(latest.id), options: .atomic)
        try phone.files.write(Item(drawing: latest.id, author: latest.author, sentAt: latest.sentAt), "latest.json")
        phone.files.keepOnlyLatestImage(latest.id)
        return true
    }
}

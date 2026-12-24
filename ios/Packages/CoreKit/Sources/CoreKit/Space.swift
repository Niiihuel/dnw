import Foundation
import Observation

/// Lo que se guarda para abrir la app sin esperar a la red.
struct Snapshot: Codable, Sendable {
    /// Hasta qué cambio del servidor se vio.
    var rev = 0
    var people: [Person] = []
    /// Del más nuevo al más viejo.
    var drawings: [Drawing] = []
    /// El último token de avisos que se le mandó al servidor.
    var alertToken: String?
}

/// El espacio visto desde este teléfono: quiénes son, qué se mandaron y qué falta mandar.
@MainActor @Observable
public final class Space {
    public enum Connection: Sendable {
        case unknown, online, offline
        /// Esta persona entró desde otro teléfono, o pasaron 90 días sin abrir la app.
        case closed
    }

    private var saved: Snapshot
    public private(set) var connection = Connection.unknown

    @ObservationIgnored private let phone: Phone
    @ObservationIgnored private let key: SpaceKey
    @ObservationIgnored private var mine: Credentials
    @ObservationIgnored private var alertToken: String?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var isStale = false

    public var me: Person { saved.people.first { $0.id == mine.user } ?? Person(id: mine.user) }
    /// `nil` hasta que entra.
    public var partner: Person? { saved.people.first { $0.id != mine.user } }
    /// Del más nuevo al más viejo. De uno hecho en mitades queda solo el entero.
    public var drawings: [Drawing] {
        var newer = Set<UUID>()
        return saved.drawings.filter { drawing in
            newer.insert(drawing.id)
            return !newer.contains(drawing.id.twin)
        }
    }

    /// Si es uno hecho en mitades, la que se hizo primero.
    public func firstHalf(of drawing: Drawing) -> Drawing? {
        saved.drawings.first { $0.id == drawing.id.twin && $0.sentAt < drawing.sentAt }
    }

    /// Si ya se sabe quiénes están. Recién al entrar, falta la primera respuesta del servidor.
    public var isLoaded: Bool { saved.rev > 0 }

    // MARK: Entrar

    /// El espacio en el que ya estaba este teléfono, si hay uno.
    public init?(restoring phone: Phone) throws {
        guard let mine = try phone.secrets.credentials(), mine.hasEntered, let key = SpaceKey(mine.key) else { return nil }
        self.phone = phone
        self.mine = mine
        self.key = key
        saved = phone.files.read(Snapshot.self, "space.json") ?? Snapshot()
    }

    private init(entering phone: Phone, as mine: Credentials) throws {
        guard let key = SpaceKey(mine.key) else { throw CocoaError(.coderReadCorrupt) }
        var mine = mine
        mine.hasEntered = true
        // Lo que haya quedado de un espacio anterior no se mezcla con este.
        phone.files.erase()
        try phone.secrets.save(mine)
        self.phone = phone
        self.mine = mine
        self.key = key
        saved = Snapshot()
    }

    public static func create(on phone: Phone) async throws -> Space {
        let mine = try phone.draft()
        try await phone.api.create(mine)
        return try Space(entering: phone, as: mine)
    }

    public static func join(with code: Code, on phone: Phone) async throws -> Space {
        try await enter(with: code, on: phone, phone.api.join)
    }

    /// Desde un teléfono nuevo. La sesión del anterior se cierra.
    public static func recover(with code: Code, on phone: Phone) async throws -> Space {
        let space = try await enter(with: code, on: phone, phone.api.recover)
        try phone.secrets.save(recovery: code)
        return space
    }

    private static func enter(
        with code: Code, on phone: Phone, _ ask: (Data, Credentials) async throws -> API.Entrance
    ) async throws -> Space {
        var mine = try phone.draft()
        let secrets = await code.secrets()
        let entrance = try await ask(secrets.proof, mine)
        mine.space = entrance.space
        mine.user = entrance.user
        mine.key = try secrets.unwrap(entrance.key).data
        return try Space(entering: phone, as: mine)
    }

    // MARK: Personas

    /// Guarda el perfil en el servidor. Con `recovery`, además deja lista esa llave para volver a entrar.
    public func save(_ profile: Profile, recovery code: Code? = nil) async throws {
        var recovery: API.Me.Recovery?
        if let code {
            let secrets = await code.secrets()
            recovery = .init(proof: secrets.proof, key: try secrets.wrap(key))
            try phone.secrets.save(recovery: code)
        }
        try await phone.api.save(.init(profile: try key.seal(JSONEncoder().encode(profile), as: .profile(mine.user)), recovery: recovery), mine.token)
        put(Person(id: mine.user, profile: profile))
        persist()
    }

    /// La llave para volver a entrar, si este teléfono la tiene guardada.
    public var recoveryCode: Code? { try? phone.secrets.recoveryCode() }

    /// Un código para que entre la otra persona, y hasta cuándo sirve. El anterior deja de andar.
    public func invite() async throws -> (code: Code, expiresAt: Date) {
        let code = Code(.invitation)
        let secrets = await code.secrets()
        return (code, try await phone.api.newCode(proof: secrets.proof, key: secrets.wrap(key), mine.token))
    }

    // MARK: Irse

    /// Deja en una carpeta todo lo del espacio: cada dibujo como imagen y como trazos, y los datos de los dos.
    /// - Parameter progress: cuánto va, de 0 a 1.
    public func export(to folder: URL, progress: (Double) -> Void = { _ in }) async throws {
        let (images, strokes) = (folder.appending(path: "Dibujos"), folder.appending(path: "Trazos"))
        for directory in [images, strokes] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let style = Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeSeparator: .omitted, timeZone: .current)
            .year().month().day().time(includingFractionalSeconds: false)
        try encoder.encode([me.profile, partner?.profile].compactMap(\.self)).write(to: folder.appending(path: "Nosotros.json"))
        for (index, drawing) in drawings.enumerated() {
            let author = drawing.author == me.id ? me : partner
            // La hora de acá ordena los archivos. El principio del identificador separa dos del mismo segundo.
            let moment = drawing.sentAt.formatted(style)
            let name = "\(moment) \((author?.profile?.name ?? "").replacing("/", with: "-")) \(drawing.id.uuidString.prefix(4))"
            try await preview(of: drawing).write(to: images.appending(path: "\(name).jpg"))
            try await document(of: drawing).write(to: strokes.appending(path: "\(name).plist"))
            progress(Double(index + 1) / Double(drawings.count))
        }
    }

    /// Borra del servidor y de este teléfono todo lo de esta persona. No se puede deshacer.
    public func deleteAccount() async throws {
        try await phone.api.deleteMe(mine.token)
        // Si justo se estaba sincronizando, que termine: volvería a escribir lo que se borra.
        await running?.value
        phone.files.erase()
        try phone.secrets.save(nil)
        try phone.secrets.save(recovery: nil)
        saved = Snapshot()
        connection = .closed
    }

    // MARK: Dibujos

    /// Queda en el álbum y en la cola: sale ahora o cuando vuelva la conexión.
    /// - Parameter id: el del lienzo compartido, si salió de ahí: aunque lo manden los dos, es un solo dibujo. Si completa
    ///   una mitad, el `twin` de esa mitad.
    public func send(document: Data, preview: Data, id: UUID = UUID()) throws {
        let drawing = Drawing(id: id, author: mine.user, sentAt: .now, loved: false, isPending: true)
        try phone.files.queue([.preview: preview, .document: document], drawing.id)
        var next = saved
        next.drawings.insert(drawing, at: 0)
        try phone.files.write(next, "space.json")
        saved = next
        // El widget de este teléfono muestra esa mitad tapada: ahora ya se puede ver el dibujo entero.
        if Showcase(phone).item?.drawing == id.twin { try? preview.write(to: phone.files.latestImage(id.twin), options: .atomic) }
        Task { await sync() }
    }

    public func preview(of drawing: Drawing) async throws -> Data {
        try await phone.piece(.preview, of: drawing.id, mine)
    }

    public func document(of drawing: Drawing) async throws -> Data {
        try await phone.piece(.document, of: drawing.id, mine)
    }

    public func love(_ drawing: Drawing, _ loved: Bool) async throws {
        func mark(_ value: Bool) {
            guard let index = saved.drawings.firstIndex(where: { $0.id == drawing.id }) else { return }
            saved.drawings[index].loved = value
        }
        mark(loved)
        do { try await phone.api.love(drawing.id, loved, mine.token) } catch {
            mark(!loved)
            throw error
        }
        persist()
    }

    /// Lo que quedó a medio hacer.
    public enum Draft: Sendable {
        case own, shared, left
        /// La mitad que le contesta a ese dibujo.
        case right(UUID)

        fileprivate var name: String {
            switch self {
            case .own: "own"
            case .shared: "shared"
            case .left: "left"
            case .right(let first): "right-\(first)"
            }
        }
    }

    public func draft(_ draft: Draft) -> Data? { phone.files.draft(draft.name) }

    /// Con `nil` se borra.
    public func keep(_ data: Data?, as draft: Draft) { phone.files.keep(data, draft.name) }

    /// La conexión con el otro teléfono para dibujar a la vez.
    public func live() -> LiveLine {
        LiveLine(key: key) { self.phone.api.live(self.mine.token) }
    }

    // MARK: Avisos

    /// El token cambia de vez en cuando: se manda solo si es otro.
    public func register(alertToken: Data) {
        self.alertToken = alertToken.hex
    }

    // MARK: Sincronizar

    /// Trae lo nuevo y manda lo pendiente. Si ya se está haciendo, da una vuelta más al terminar.
    public func sync() async {
        isStale = true
        if let running { return await running.value }
        let task = Task {
            while isStale {
                isStale = false
                await exchange()
            }
            running = nil
        }
        running = task
        await task.value
    }

    private func exchange() async {
        do {
            try await rotateToken()
            apply(try await phone.api.changes(since: saved.rev, mine.token))
            connection = .online
            if try await deliver() { apply(try await phone.api.changes(since: saved.rev, mine.token)) }
            if let alertToken, alertToken != saved.alertToken {
                try await phone.api.register(.alert, alertToken, mine.token)
                saved.alertToken = alertToken
                persist()
            }
            try await phone.widgetToken.deliver(phone.api, mine)
        } catch APIError.refused(status: 401, _) {
            connection = .closed
        } catch {
            connection = .offline
        }
    }

    /// Una vez por día. Primero queda en el llavero: si se pierde la respuesta, se reintenta con el mismo.
    private func rotateToken() async throws {
        guard mine.nextToken != nil || mine.rotatedAt < .now - 24 * 3600 else { return }
        let next = mine.nextToken ?? .random()
        mine.nextToken = next
        try phone.secrets.save(mine)
        do { try await phone.api.rotate(from: mine.token, to: next) } catch APIError.refused(status: 429, _) { return }
        mine.token = next
        mine.nextToken = nil
        mine.rotatedAt = .now
        try phone.secrets.save(mine)
    }

    private func apply(_ changes: API.Changes) {
        guard changes.rev != saved.rev else { return }
        // Quien falta borró su cuenta: lo suyo se va también de este teléfono.
        for drawing in saved.drawings where !changes.members.contains(drawing.author) { phone.files.forget(drawing.id) }
        saved.drawings.removeAll { !changes.members.contains($0.author) }
        saved.people.removeAll { !changes.members.contains($0.id) }
        for user in changes.users {
            let profile = user.profile.flatMap { try? key.open($0, as: .profile(user.id)) }.flatMap { try? JSONDecoder().decode(Profile.self, from: $0) }
            put(Person(id: user.id, profile: profile))
        }
        for sketch in changes.drawings {
            let drawing = Drawing(id: sketch.id, author: sketch.author, sentAt: sketch.sentAt, loved: sketch.loved, isPending: false)
            if let index = saved.drawings.firstIndex(where: { $0.id == sketch.id }) {
                // El lienzo compartido lo mandó antes la otra persona: vale ese.
                if saved.drawings[index].isPending, drawing.author != mine.user { phone.files.forget(drawing.id) }
                saved.drawings[index] = drawing
            } else {
                saved.drawings.append(drawing)
            }
        }
        saved.drawings.sort { $0.sentAt > $1.sentAt }
        saved.rev = changes.rev
        persist()
    }

    /// Manda los pendientes, del más viejo al más nuevo. Devuelve si salió alguno.
    private func deliver() async throws -> Bool {
        let pending = saved.drawings.filter(\.isPending).reversed()
        for drawing in pending {
            if let preview = phone.files.queued(.preview, drawing.id), let document = phone.files.queued(.document, drawing.id) {
                let links: API.Links
                do { links = try await phone.api.start(drawing.id, mine.token) } catch APIError.refused(status: 409, _) {
                    // La otra persona está mandando ese mismo lienzo en este momento: llega como cualquier otro dibujo suyo.
                    phone.files.forget(drawing.id)
                    saved.drawings.removeAll { $0.id == drawing.id }
                    persist()
                    continue
                }
                async let first: Void = phone.api.upload(key.seal(preview, as: .preview(drawing.id)), to: links.preview)
                async let second: Void = phone.api.upload(key.seal(document, as: .document(drawing.id)), to: links.document)
                _ = try await (first, second)
                try await phone.api.finish(drawing.id, mine.token)
                phone.files.unqueue(drawing.id)
                if let index = saved.drawings.firstIndex(where: { $0.id == drawing.id }) { saved.drawings[index].isPending = false }
            } else {
                // Sin sus archivos no se puede mandar nunca, y frenaría a los demás.
                saved.drawings.removeAll { $0.id == drawing.id }
            }
            persist()
        }
        return !pending.isEmpty
    }

    private func put(_ person: Person) {
        if let index = saved.people.firstIndex(where: { $0.id == person.id }) { saved.people[index] = person } else { saved.people.append(person) }
    }

    /// Si no se puede guardar, no se pierde nada: la próxima vez se vuelve a pedir desde el último cambio guardado.
    private func persist() {
        try? phone.files.write(saved, "space.json")
    }
}

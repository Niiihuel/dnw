import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum APIError: Error, Equatable, Sendable {
    /// No hay internet o el servidor está apagado. Desde el teléfono no se distinguen.
    case unreachable
    /// El servidor contestó que no. Los motivos están en server/src/api.ts.
    case refused(status: Int, reason: String)
}

/// Los pedidos al servidor, uno por uno. Lo que entra y sale de acá ya está cifrado.
public struct API: Sendable {
    private let server: URL
    private let session: URLSession

    public init(server: URL) {
        self.server = server
        // Sin caché en disco: lo que se guarda, se guarda a propósito.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        session = URLSession(configuration: configuration)
    }

    // MARK: Entrar

    struct Entrance: Decodable { let space: UUID, user: UUID, key: Data }

    func create(_ mine: Credentials) async throws {
        try await call("POST", "spaces", mine.token, ["space": mine.space.uuidString].merging(phone(mine)) { $1 })
    }

    func join(proof: Data, _ mine: Credentials) async throws -> Entrance {
        try await answer("POST", "join", mine.token, ["lookup": proof.base64EncodedString()].merging(phone(mine)) { $1 })
    }

    func recover(proof: Data, _ mine: Credentials) async throws -> Entrance {
        try await answer("POST", "recover", mine.token, ["proof": proof.base64EncodedString()].merging(phone(mine)) { $1 })
    }

    func rotate(from token: Data, to next: Data) async throws {
        try await call("POST", "session", token, ["next": next])
    }

    private func phone(_ mine: Credentials) -> [String: String] {
        ["user": mine.user.uuidString, "device": mine.device.uuidString, "reader": mine.reader.base64EncodedString()]
    }

    // MARK: El espacio

    struct Changes: Decodable {
        struct User: Decodable { let id: UUID, profile: Data? }
        struct Sketch: Decodable { let id: UUID, author: UUID, sentAt: Date, loved: Bool }
        let rev: Int
        /// Quiénes están en el espacio.
        let members: [UUID]
        let users: [User]
        let drawings: [Sketch]
    }

    func changes(since rev: Int, _ token: Data) async throws -> Changes {
        try await answer("GET", "changes?since=\(rev)", token)
    }

    struct Me: Encodable {
        struct Recovery: Encodable { let proof: Data, key: Data }
        let profile: Data
        let recovery: Recovery?
    }

    func save(_ me: Me, _ token: Data) async throws {
        try await call("PUT", "me", token, me)
    }

    func deleteMe(_ token: Data) async throws {
        try await call("DELETE", "me", token)
    }

    func newCode(proof: Data, key: Data, _ token: Data) async throws -> Date {
        struct Answer: Decodable { let expiresAt: Date }
        let answer: Answer = try await answer("POST", "codes", token, ["lookup": proof, "key": key])
        return answer.expiresAt
    }

    // MARK: Dibujos

    struct Links: Decodable { let preview: URL, document: URL }
    struct Latest: Decodable {
        struct Sketch: Decodable { let id: UUID, author: UUID, sentAt: Date, preview: URL }
        let drawing: Sketch?
    }

    /// Reserva el dibujo y devuelve adónde subir sus dos archivos.
    func start(_ drawing: UUID, _ token: Data) async throws -> Links {
        try await answer("POST", "drawings/\(drawing)", token)
    }

    /// Los archivos ya subieron: que aparezca del otro lado.
    func finish(_ drawing: UUID, _ token: Data) async throws {
        try await call("POST", "drawings/\(drawing)/sent", token)
    }

    func links(_ drawing: UUID, _ token: Data) async throws -> Links {
        try await answer("GET", "drawings/\(drawing)", token)
    }

    func love(_ drawing: UUID, _ loved: Bool, _ token: Data) async throws {
        try await call("PUT", "drawings/\(drawing)/love", token, ["loved": loved])
    }

    func latest(_ token: Data) async throws -> Latest {
        try await answer("GET", "latest", token)
    }

    /// La conexión del lienzo compartido, sin empezar.
    func live(_ token: Data) -> URLSessionWebSocketTask {
        var link = URLComponents(url: server.appending(path: "live"), resolvingAgainstBaseURL: true)!
        link.scheme = server.scheme == "https" ? "wss" : "ws"
        var request = URLRequest(url: link.url!)
        request.setValue("Bearer \(token.base64EncodedString())", forHTTPHeaderField: "Authorization")
        // Puede pasar un rato largo sin que nadie dibuje. Si está viva lo comprueba LiveLine.
        request.timeoutInterval = 24 * 3600
        let task = session.webSocketTask(with: request)
        // Una foto entra en un solo mensaje. Es también el tope del servidor.
        task.maximumMessageSize = 16 * 1024 * 1024
        return task
    }

    // MARK: Avisos

    enum PushKind: String { case alert, widgets }

    func register(_ kind: PushKind, _ pushToken: String, _ token: Data) async throws {
        try await call("PUT", "push", token, [kind.rawValue: pushToken])
    }

    // MARK: Archivos, con las direcciones firmadas que da el servidor

    func upload(_ data: Data, to link: URL) async throws {
        var request = URLRequest(url: link)
        request.httpMethod = "PUT"
        _ = try await perform(request, uploading: data)
    }

    func download(_ link: URL) async throws -> Data {
        try await perform(URLRequest(url: link))
    }

    // MARK: -

    private func call(_ method: String, _ path: String, _ token: Data, _ body: (any Encodable)? = nil) async throws {
        _ = try await perform(request(method, path, token, body))
    }

    private func answer<Answer: Decodable>(_ method: String, _ path: String, _ token: Data, _ body: (any Encodable)? = nil) async throws -> Answer {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(Answer.self, from: try await perform(request(method, path, token, body)))
    }

    private func request(_ method: String, _ path: String, _ token: Data, _ body: (any Encodable)?) throws -> URLRequest {
        var request = URLRequest(url: URL(string: path, relativeTo: server.appending(path: "/"))!)
        request.httpMethod = method
        request.setValue("Bearer \(token.base64EncodedString())", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return request
    }

    private func perform(_ request: URLRequest, uploading body: Data? = nil) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = if let body { try await session.upload(for: request, from: body) } else { try await session.data(for: request) }
        } catch let error as URLError where error.code != .cancelled {
            throw APIError.unreachable
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        // Lo que contesta el túnel cuando el servidor está apagado.
        case 502...504: throw APIError.unreachable
        default:
            struct Reason: Decodable { let error: String }
            throw APIError.refused(status: status, reason: (try? JSONDecoder().decode(Reason.self, from: data))?.error ?? "")
        }
    }
}

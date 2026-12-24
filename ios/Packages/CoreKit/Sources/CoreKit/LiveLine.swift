import Foundation
import Observation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// La conexión con el otro teléfono mientras los dos tienen abierto el lienzo compartido.
///
/// El servidor pasa cada mensaje sin guardarlo. Van cifrados con la clave del espacio.
@MainActor @Observable
public final class LiveLine {
    public struct State: Decodable, Equatable, Sendable {
        /// El lienzo de ahora. El servidor lo cambia cuando alguno de los dos lo manda.
        public let canvas: UUID
        /// Si la otra persona también lo tiene abierto.
        public let partner: Bool
    }

    /// `nil` sin conexión.
    public private(set) var state: State?

    private let key: SpaceKey
    private let open: () -> URLSessionWebSocketTask
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var lastPong = Date.now

    init(key: SpaceKey, open: @escaping () -> URLSessionWebSocketTask) {
        self.key = key
        self.open = open
    }

    /// Conectada hasta que se cancele la tarea. Si se corta, vuelve a intentar.
    /// - Parameter changed: al conectarse, y cada vez que el otro teléfono llega, vuelve o se va. Puede haberse perdido
    ///   cualquier cosa: hay que mandarle todo.
    public func run(changed: (State) -> Void, received: (Data) -> Void) async {
        var pause = 0.5
        while !Task.isCancelled {
            let socket = open()
            self.socket = socket
            await withTaskCancellationHandler {
                socket.resume()
                let watch = Task { await watch(socket) }
                defer { watch.cancel() }
                while let message = try? await socket.receive() {
                    switch message {
                    case .string(let text):
                        guard let new = try? JSONDecoder().decode(State.self, from: Data(text.utf8)) else { continue }
                        state = new
                        pause = 0.5
                        changed(new)
                    case .data(let sealed):
                        // Uno del lienzo anterior no se puede abrir con el de ahora, y no hace falta.
                        if let state, let data = try? key.open(sealed, as: .live(state.canvas)) { received(data) }
                    @unknown default:
                        break
                    }
                }
            } onCancel: {
                socket.cancel(with: .goingAway, reason: nil)
            }
            socket.cancel()
            state = nil
            try? await Task.sleep(for: .seconds(pause))
            pause = min(pause * 2, 8)
        }
    }

    /// Sin conexión no hace nada: al volver se manda todo de nuevo.
    public func send(_ data: Data) {
        guard let state, let sealed = try? key.seal(data, as: .live(state.canvas)) else { return }
        socket?.send(.data(sealed)) { _ in }
    }

    /// Al pasar de Wi-Fi a datos, la conexión vieja puede quedar muda sin dar error: se corta si no contesta.
    private func watch(_ socket: URLSessionWebSocketTask) async {
        lastPong = .now
        while !Task.isCancelled {
            socket.sendPing { error in
                if error == nil { Task { @MainActor in self.lastPong = .now } }
            }
            try? await Task.sleep(for: .seconds(8))
            if lastPong < .now - 12 { return socket.cancel() }
        }
    }
}

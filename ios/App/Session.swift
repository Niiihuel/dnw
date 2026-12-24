import CoreKit
import Foundation
import Observation
import UserNotifications
import WidgetKit

/// En qué está este teléfono: afuera, entrando o adentro de un espacio.
@MainActor @Observable
final class Session {
    enum State {
        case starting
        case outside
        case inside(Space)
        /// No se pudo leer lo guardado.
        case broken
    }

    private(set) var state = State.starting
    /// Las páginas de presentación siguen después de guardar el perfil.
    var isSettingUp = false
    /// El dibujo que hay que mostrar, porque tocaron su aviso o su widget.
    var shown: UUID?
    /// Tocaron el aviso de que los esperan en la hoja de los dos.
    var isAwaited = false

    @ObservationIgnored let lock = Lock()
    @ObservationIgnored private var phone: Phone?
    @ObservationIgnored private var alertToken: Data?

    func start() {
        do {
            let phone = try Phone.real()
            self.phone = phone
            if let space = try Space(restoring: phone) { enter(space) } else { state = .outside }
        } catch {
            state = .broken
        }
    }

    func create() async throws { try await enter { try await Space.create(on: $0) } }
    func join(with code: Code) async throws { try await enter { try await Space.join(with: code, on: $0) } }
    func recover(with code: Code) async throws { try await enter { try await Space.recover(with: code, on: $0) } }

    /// Para entrar con un código en un teléfono que quedó afuera.
    func leave() { state = .outside }

    func deleteAccount() async throws {
        guard case .inside(let space) = state else { return }
        try await space.deleteAccount()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        WidgetCenter.shared.reloadAllTimelines()
        state = .outside
    }

    private func enter(_ ask: (Phone) async throws -> Space) async throws {
        guard let phone else { throw CocoaError(.fileNoSuchFile) }
        enter(try await ask(phone))
        await refresh()
    }

    private func enter(_ space: Space) {
        if let alertToken { space.register(alertToken: alertToken) }
        state = .inside(space)
    }

    func register(alertToken: Data) {
        self.alertToken = alertToken
        guard case .inside(let space) = state else { return }
        space.register(alertToken: alertToken)
        Task { await space.sync() }
    }

    /// Al abrir la app y con cada aviso.
    func refresh() async {
        if case .starting = state { start() }
        guard let phone, case .inside(let space) = state else { return }
        await space.sync()
        // Si viajó, que del otro lado se vea la hora de acá.
        if space.connection == .online, var profile = space.me.profile, profile.timeZone != TimeZone.current.identifier {
            profile.timeZone = TimeZone.current.identifier
            try? await space.save(profile)
        }
        _ = try? await Showcase(phone).refresh()
        // Con la app abierta no gasta el cupo diario de actualizaciones.
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// dnw://drawing/<id>, desde un widget.
    func open(_ url: URL) {
        shown = UUID(uuidString: url.lastPathComponent)
    }
}

/// Qué decirle a la persona cuando algo falla.
func explanation(of error: any Error) -> String {
    switch error {
    case APIError.refused(status: 403, _): String(localized: "Este servidor ya tiene su espacio. Pedile un código a la otra persona.")
    case APIError.refused(status: 404, _): String(localized: "Ese código no existe o ya venció.")
    case APIError.refused(status: 429, _): String(localized: "Hubo demasiados intentos. Esperá un minuto y probá de nuevo.")
    case APIError.unreachable: String(localized: "No se pudo conectar. Fijate si tenés internet y probá de nuevo.")
    default: String(localized: "Algo falló. Probá de nuevo en un rato.")
    }
}

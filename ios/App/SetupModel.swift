import CoreKit
import Observation
import UIKit
import UserNotifications

/// Si este teléfono puede recibir avisos, y cuánto tardaron los que llegaron.
@MainActor @Observable
final class SetupModel {
    enum Registration {
        case waiting
        case ready(token: String)
        case failed(reason: String)
    }

    private(set) var registration = Registration.waiting
    /// `nil` hasta la primera consulta.
    private(set) var permission: UNAuthorizationStatus?
    private(set) var widgetToken: String?
    private(set) var pushes: [TestPush] = []
    /// Por qué no se pudo leer lo que anotan el widget y la extensión de notificaciones.
    private(set) var problem: String?

    func register() {
        registration = .waiting
        UIApplication.shared.registerForRemoteNotifications()
    }

    func registered(token: Data) {
        registration = .ready(token: token.hex)
    }

    func registrationFailed(_ error: any Error) {
        registration = .failed(reason: error.localizedDescription)
    }

    func askPermission() async {
        // iOS pregunta una sola vez. Si la respuesta es no, `permission` lo refleja y la pantalla ofrece ir a Ajustes.
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refresh()
    }

    func refresh() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard let group = AppGroup.directory else {
            problem = String(localized: "La app se firmó sin el App Group.")
            return
        }
        widgetToken = WidgetToken(in: group).load()
        do {
            pushes = try PushLog(in: group).all()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

import UIKit
import UserNotifications

/// Solo lo que SwiftUI todavía no cubre: los avisos.
final class AppDelegate: NSObject, UIApplicationDelegate {
    let session = Session()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // En cada arranque: Apple puede cambiar el token. No depende de que los avisos estén permitidos.
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        session.register(alertToken: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        // Se vuelve a pedir en el próximo arranque.
        print("Apple no entregó el token de avisos:", error.localizedDescription)
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Con la app abierta, iOS no muestra el aviso a menos que se lo pidamos.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        Task { await session.refresh() }
        completionHandler([.banner, .list, .sound])
    }

    /// Tocaron un aviso.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let content = response.notification.request.content.userInfo
        let drawing = (content["drawing"] as? String).flatMap(UUID.init(uuidString:))
        let isAwaited = content["key"] as? String == "live"
        Task { @MainActor in
            session.shown = drawing
            session.isAwaited = isAwaited
            completionHandler()
        }
    }
}

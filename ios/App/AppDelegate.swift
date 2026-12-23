import UIKit
import UserNotifications

/// Solo lo que SwiftUI todavía no cubre: el registro para recibir avisos.
final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = SetupModel()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // En cada arranque: Apple puede cambiar el token. No depende de que los avisos estén permitidos.
        model.register()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        model.registered(token: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        model.registrationFailed(error)
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Con la app abierta, iOS no muestra el aviso a menos que se lo pidamos.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        Task { await model.refresh() }
        completionHandler([.banner, .list, .sound])
    }
}

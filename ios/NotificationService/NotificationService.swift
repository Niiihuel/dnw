import CoreKit
import UserNotifications
import WidgetKit

/// iOS la despierta cuando llega un aviso, antes de mostrarlo. Tiene unos 30 segundos.
///
/// En la fase 0 anota la llegada, cambia el texto por lo que tardó y pide actualizar el widget.
final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent,
            let sentAt = content.userInfo["sentAt"] as? Int64
        else { return contentHandler(request.content) }

        do {
            guard let group = AppGroup.directory else { throw CocoaError(.fileNoSuchFile) }
            let push = try PushLog(in: group).arrived(sentAt: Date(milliseconds: sentAt))
            content.body = String(localized: "Llegó en \(push.arrivalDelay.asDelay())")
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.lastPush)
        } catch {
            content.body = String(localized: "Llegó, pero no se pudo guardar en el App Group.")
        }
        contentHandler(content)
    }
}

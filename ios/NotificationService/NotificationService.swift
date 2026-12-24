import CoreKit
import Foundation
import UserNotifications
import WidgetKit

/// iOS la despierta cuando llega un aviso, antes de mostrarlo. Tiene unos 30 segundos.
///
/// El servidor no sabe nombres ni ve los dibujos: el aviso se completa acá, con lo que este teléfono puede descifrar.
final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        guard let copy = request.content.mutableCopy() as? UNMutableNotificationContent, let phone = try? Phone.real() else {
            return contentHandler(request.content)
        }
        // Desde acá los usa solo esta tarea, y una vez.
        nonisolated(unsafe) let content = copy
        nonisolated(unsafe) let deliver = contentHandler
        let work = Task {
            await complete(content, with: Showcase(phone))
            deliver(content)
        }
        // Con mala conexión, es mejor un aviso sin imagen que uno que llega tarde.
        Task {
            try? await Task.sleep(for: .seconds(20))
            work.cancel()
        }
    }
}

private func complete(_ content: UNMutableNotificationContent, with showcase: Showcase) async {
    let name = Privacy.hidesContent ? nil : showcase.partner?.name
    switch content.userInfo["key"] as? String {
    case "drawing":
        let drawing = (content.userInfo["drawing"] as? String).flatMap(UUID.init(uuidString:))
        let isWhole = drawing.map(showcase.completesAHalf) ?? false
        if let name { content.title = isWhole ? String(localized: "\(name) hizo la otra mitad") : String(localized: "\(name) te mandó un dibujo") }
        _ = try? await showcase.refresh()
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.lastDrawing)
        // Uno en mitades se destapa en la app: mostrarlo acá arruinaría la sorpresa.
        if !Privacy.hidesContent, !isWhole, let item = showcase.item, item.drawing == drawing, let image = showcase.image, let picture = attachment(image) {
            content.attachments = [picture]
        }
    case "live":
        if let name { content.title = String(localized: "\(name) te espera en el lienzo") }
    case "loved":
        if let name { content.title = String(localized: "A \(name) le encantó tu dibujo") }
    default:
        break
    }
}

/// iOS se queda con el archivo que se le da: va una copia.
private func attachment(_ image: URL) -> UNNotificationAttachment? {
    let copy = URL.temporaryDirectory.appending(path: "\(UUID()).jpg")
    try? FileManager.default.copyItem(at: image, to: copy)
    return try? UNNotificationAttachment(identifier: "drawing", url: copy)
}

import CoreKit
import SwiftUI
import WidgetKit

@main
struct DNWWidgets: WidgetBundle {
    var body: some Widget {
        LastPushWidget()
    }
}

/// Fase 0: muestra el último aviso de prueba, para medir cuánto tarda iOS en actualizar un widget.
struct LastPushWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.lastPush, provider: LastPushProvider()) { entry in
            LastPushView(push: entry.push)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Último aviso")
        .description("Muestra cuándo salió el último aviso de prueba y cuánto tardó.")
        .supportedFamilies([.systemSmall])
        .pushHandler(WidgetTokenHandler.self)
    }
}

/// iOS avisa acá la primera vez que da un token y cada vez que lo cambia.
struct WidgetTokenHandler: WidgetPushHandler {
    func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {
        guard let group = AppGroup.directory else { return }
        try? WidgetToken(in: group).save(pushInfo.token)
    }
}

struct LastPushEntry: TimelineEntry {
    let date: Date
    let push: TestPush?
}

struct LastPushProvider: TimelineProvider {
    func placeholder(in context: Context) -> LastPushEntry {
        LastPushEntry(date: .now, push: TestPush(sentAt: .now, arrivedAt: .now + 1))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (LastPushEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : LastPushEntry(date: .now, push: lastPush()))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<LastPushEntry>) -> Void) {
        if let group = AppGroup.directory { try? PushLog(in: group).shown() }
        // Sin fecha de renovación: así, cada actualización que se mide la provocó un aviso.
        completion(Timeline(entries: [LastPushEntry(date: .now, push: lastPush())], policy: .never))
    }

    private func lastPush() -> TestPush? {
        AppGroup.directory.flatMap { try? PushLog(in: $0).all().first }
    }
}

struct LastPushView: View {
    let push: TestPush?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Último aviso", systemImage: "bell.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let push {
                Text(push.sentAt, style: .time)
                    .font(.system(.title, design: .rounded, weight: .semibold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text("Llegó en \(push.arrivalDelay.asDelay())")
                    .font(.caption)
            } else {
                Text("Todavía no llegó ninguno")
                    .font(.headline)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

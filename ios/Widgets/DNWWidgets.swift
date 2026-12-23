import CoreKit
import DesignKit
import DrawingKit
import SwiftUI
import WidgetKit

@main
struct DNWWidgets: WidgetBundle {
    var body: some Widget {
        LastDrawingWidget()
    }
}

/// Lo último que mandó la otra persona.
struct LastDrawingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.lastDrawing, provider: LastDrawingProvider()) { entry in
            LastDrawingView(entry: entry)
        }
        .configurationDisplayName("El último dibujo")
        .description("Lo último que te mandó, siempre a la vista.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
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

struct LastDrawingEntry: TimelineEntry {
    enum Content: Sendable {
        case drawing(Showcase.Item, image: Data)
        case nothingYet
        /// Este teléfono todavía no entró a ningún espacio.
        case outside
    }

    let date: Date
    let content: Content
    let partner: Profile?
}

struct LastDrawingProvider: TimelineProvider {
    func placeholder(in context: Context) -> LastDrawingEntry { sample }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (LastDrawingEntry) -> Void) {
        completion(context.isPreview ? sample : current())
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<LastDrawingEntry>) -> Void) {
        Task {
            // Sin conexión se sigue viendo el último que llegó.
            if let phone = try? Phone.real() { _ = try? await Showcase(phone).refresh() }
            // Los avisos lo actualizan en el momento. Esto es por si alguno se pierde.
            completion(Timeline(entries: [current()], policy: .after(.now + 3600)))
        }
    }

    private func current() -> LastDrawingEntry {
        guard let showcase = try? Showcase(Phone.real()), showcase.isReady else {
            return LastDrawingEntry(date: .now, content: .outside, partner: nil)
        }
        guard let item = showcase.item, let image = showcase.image.flatMap({ try? Data(contentsOf: $0) }) else {
            return LastDrawingEntry(date: .now, content: .nothingYet, partner: showcase.partner)
        }
        return LastDrawingEntry(date: .now, content: .drawing(item, image: image), partner: showcase.partner)
    }

    /// Para la galería de widgets.
    private var sample: LastDrawingEntry {
        let cat = Artwork([.sticker(Sticker(Sticker.builtIn[1].strokes, placement: Placement(size: 0.8)))])
        let item = Showcase.Item(drawing: UUID(), author: UUID(), sentAt: .now - 300)
        return LastDrawingEntry(date: .now, content: Painter.preview(of: cat, pixels: 600).map { .drawing(item, image: $0) } ?? .nothingYet, partner: nil)
    }
}

private struct LastDrawingView: View {
    let entry: LastDrawingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch entry.content {
        case .drawing(let item, let image):
            LastDrawingCard(
                image: UIImage(data: image), author: entry.partner,
                caption: Text(.currentDate, format: .reference(to: item.sentAt)), isWide: family == .systemMedium
            )
            .containerBackground(.paper, for: .widget)
            .widgetURL(URL(string: "dnw://drawing/\(item.drawing)"))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Dibujo de \(entry.partner?.name ?? "")"))
        case .nothingYet:
            message(entry.partner.map { Text("Acá va a aparecer lo que te dibuje \($0.name)") } ?? Text("Acá va a aparecer lo que te dibuje"))
        case .outside:
            message(Text("Abrí dnw para empezar"))
        }
    }

    private func message(_ text: Text) -> some View {
        LastDrawingCard(image: nil, author: entry.partner, caption: text, isWide: family == .systemMedium)
            .containerBackground(.night, for: .widget)
    }
}

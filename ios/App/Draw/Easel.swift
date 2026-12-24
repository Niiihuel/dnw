import CoreKit
import DesignKit
import DrawingKit
import SwiftUI
import WidgetKit

/// Lo que se está dibujando: algo propio, la hoja de los dos o una mitad.
@MainActor @Observable
final class Easel: Identifiable {
    enum Kind {
        case own
        /// Una hoja para los dos a la vez.
        case shared
        /// La primera mitad.
        case left
        /// La que falta, y lo que hizo la otra persona.
        case right(Drawing, Artwork)
    }

    let kind: Kind
    let space: Space
    let pad: Sketchpad
    /// La conexión con el otro teléfono, si la hoja es de los dos.
    let line: LiveLine?
    /// La otra persona acaba de mandar la hoja.
    private(set) var wasJustSent = false
    /// La hoja ya se mandó y se está pasando a la siguiente.
    private(set) var isTurning = false

    /// Cuál es la hoja compartida, según el servidor.
    @ObservationIgnored private var canvas: UUID?

    init(_ kind: Kind, in space: Space) {
        self.kind = kind
        self.space = space
        let me = space.me.id
        func artwork(_ draft: Space.Draft) -> Artwork { space.draft(draft).flatMap { try? Artwork(data: $0) } ?? Artwork() }
        switch kind {
        case .own: pad = Sketchpad(artwork(.own), by: me)
        case .left: pad = Sketchpad(artwork(.left), by: me, half: .left)
        case .right(let first, _): pad = Sketchpad(artwork(.right(first.id)), by: me, half: .right)
        case .shared:
            let saved = space.draft(.shared).flatMap { try? PropertyListDecoder().decode(SharedCanvas.self, from: $0) }
            pad = Sketchpad(marks: saved?.marks ?? [], by: me)
            canvas = saved?.id
        }
        line = if case .shared = kind { space.live() } else { nil }
        // La última vez se mandó desde acá: primero hay que pasar la hoja.
        isTurning = isSent
    }

    func saveDraft() {
        let artwork = pad.artwork.isEmpty ? nil : try? pad.artwork.data()
        switch kind {
        case .own: space.keep(artwork, as: .own)
        case .left: space.keep(artwork, as: .left)
        case .right(let first, _): space.keep(artwork, as: .right(first.id))
        case .shared:
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            space.keep(try? encoder.encode(SharedCanvas(id: canvas, marks: pad.marks)), as: .shared)
        }
    }

    func send() async throws {
        switch kind {
        case .own:
            let (document, preview) = try await pack(pad.artwork)
            try space.send(document: document, preview: preview)
            space.keep(nil, as: .own)
        case .shared:
            let id = canvas ?? UUID()
            let (document, preview) = try await pack(pad.artwork)
            try space.send(document: document, preview: preview, id: id)
            // No se borra: la próxima vez se compara con lo que salió, por si la otra persona la mandó antes.
            canvas = id
            saveDraft()
        case .left:
            // Lo que se ve hasta que esté la otra mitad: un dibujo tapado.
            let renderer = ImageRenderer(content: HalfCover(author: space.me.profile).frame(width: 390, height: 390))
            renderer.scale = 1024 / 390
            guard let cover = renderer.uiImage?.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
            try space.send(document: pad.artwork.data(), preview: cover)
            space.keep(nil, as: .left)
        case .right(let first, let left):
            let (document, preview) = try await pack(Artwork(left: left, by: first.author, right: pad.artwork, by: space.me.id))
            try space.send(document: document, preview: preview, id: first.id.twin)
            space.keep(nil, as: .right(first.id))
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: La hoja de los dos

    /// Mientras está a la vista, lo que hace uno aparece en el otro.
    func run() async {
        guard let line else { return }
        if isSent {
            await turnPage()
            canvas = nil
        }
        isTurning = false
        let live = LiveDrawing(pad) { line.send($0) }
        let sending = Task {
            // Unas 30 veces por segundo: se ve seguido, y mover algo no manda cada paso.
            while !Task.isCancelled {
                if line.state?.partner == true, !isTurning { live.flush() }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        defer { sending.cancel() }
        await line.run(changed: { _ in Task { await self.follow(line, live) } }, received: { live.receive($0) })
    }

    private var isSent: Bool { line != nil && space.drawings.contains { $0.id == canvas } }

    /// Al conectarse, y cuando alguno de los dos manda la hoja.
    private func follow(_ line: LiveLine, _ live: LiveDrawing) async {
        guard !isTurning else { return }
        isTurning = true
        while let now = line.state?.canvas, now != canvas {
            if canvas != nil { await turnPage() }
            canvas = now
        }
        isTurning = false
        live.start()
        saveDraft()
    }

    private func turnPage() async {
        let old = pad.marks
        if !isSent { await space.sync() }
        let sent = space.drawings.first { $0.id == canvas }
        let artwork: Artwork? = if let sent, let data = try? await space.document(of: sent) { try? Artwork(data: data) } else { nil }
        pad.turnPage(after: old, sent: artwork)
        guard let sent, sent.author != space.me.id, !old.isEmpty else { return }
        wasJustSent = true
        Task {
            try? await Task.sleep(for: .seconds(6))
            wasJustSent = false
        }
    }
}

// Pintar y comprimir tarda: afuera del hilo de la pantalla.
@concurrent
private func pack(_ artwork: Artwork) async throws -> (document: Data, preview: Data) {
    guard let preview = Painter.preview(of: artwork) else { throw CocoaError(.fileWriteUnknown) }
    return (try artwork.data(), preview)
}

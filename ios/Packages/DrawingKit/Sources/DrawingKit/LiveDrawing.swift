import Foundation

/// El lienzo compartido, como queda guardado en el teléfono entre una vez y otra.
public struct SharedCanvas: Codable, Sendable {
    /// Lo da el servidor, y lo cambia cuando alguno de los dos manda el dibujo. `nil` si todavía no hubo conexión.
    public let id: UUID?
    public let marks: [Mark]

    public init(id: UUID?, marks: [Mark]) {
        self.id = id
        self.marks = marks
    }
}

/// El mismo lienzo en dos teléfonos. No sabe de redes: le dan los mensajes que llegan y entrega los que hay que mandar.
@MainActor
public final class LiveDrawing {
    private enum Message: Codable {
        case mark(Mark)
        /// Lo nuevo del trazo que se está haciendo, y a partir de qué punto.
        case progress(Stroke, from: Int)
        /// Ya no hay ningún trazo a medio hacer.
        case still
    }

    private let pad: Sketchpad
    private let send: (Data) -> Void
    /// La última versión de cada cosa que tiene el otro teléfono.
    private var known: [UUID: Mark.Version] = [:]
    /// Qué trazo se está mandando, y cuántos puntos ya salieron.
    private var sent = (stroke: 0, points: 0)

    public init(_ pad: Sketchpad, send: @escaping (Data) -> Void) {
        self.pad = pad
        self.send = send
    }

    /// El otro teléfono acaba de llegar, o volvió después de un corte: puede faltarle cualquier cosa.
    public func start() {
        known = [:]
        sent = (0, 0)
        pad.partnerStroke = nil
    }

    /// Manda lo que cambió. Se llama varias veces por segundo, así mover algo no manda cada paso.
    public func flush() {
        for mark in pad.marks where known[mark.id] != mark.version {
            post(.mark(mark))
            known[mark.id] = mark.version
        }
        if let stroke = pad.current {
            if sent.stroke != pad.strokeCount { sent = (pad.strokeCount, 0) }
            guard stroke.points.count > sent.points else { return }
            var new = stroke
            new.points.removeFirst(sent.points)
            post(.progress(new, from: sent.points))
            sent.points = stroke.points.count
        } else if sent.points > 0 {
            post(.still)
            sent.points = 0
        }
    }

    /// Lo que no se entiende se saltea: puede ser de una versión más nueva.
    public func receive(_ data: Data) {
        switch try? PropertyListDecoder().decode(Message.self, from: data) {
        case .mark(let mark):
            known[mark.id] = mark.version
            pad.merge(mark)
        case .progress(let stroke, let start):
            if start == 0 {
                pad.partnerStroke = stroke
            } else if pad.partnerStroke?.points.count == start {
                pad.partnerStroke?.points += stroke.points
            }
        case .still:
            pad.partnerStroke = nil
        case nil:
            break
        }
    }

    private func post(_ message: Message) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if let data = try? encoder.encode(message) { send(data) }
    }
}

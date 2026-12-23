import Foundation
import Observation

/// El dibujo mientras se hace: con qué se dibuja, qué está elegido y cómo volver atrás.
@MainActor @Observable
public final class Sketchpad: Identifiable {
    public enum Tool: Hashable, CaseIterable, Sendable { case move, marker, pencil, highlighter, eraser }

    public private(set) var artwork: Artwork
    public private(set) var tool: Tool
    public private(set) var color: String
    /// De 1 a 12.
    public var thickness: Double
    /// Qué elemento se está moviendo.
    public private(set) var selection: Int?
    /// Si hay un trazo empezado.
    public private(set) var isDrawing = false
    /// Cambia con cada modificación: dice cuándo volver a pintar y a guardar.
    public private(set) var revision = 0

    /// El trazo que se está haciendo. Cambia 120 veces por segundo y solo lo mira el lienzo.
    @ObservationIgnored private(set) var current: Stroke?

    private var history: [Artwork] = []

    public init(_ artwork: Artwork = Artwork(), tool: Tool = .marker, color: String = "#e8503f", thickness: Double = 4) {
        self.artwork = artwork
        self.tool = tool
        self.color = color
        self.thickness = thickness
    }

    public var canUndo: Bool { !history.isEmpty }

    public func pick(_ tool: Tool) {
        deselect()
        self.tool = tool
    }

    /// Con un texto elegido, lo pinta. Con la goma o la mano, vuelve al marcador: nadie elige un color para borrar.
    public func pick(color: String) {
        self.color = color
        if let selection, case .text(var caption) = artwork.elements[selection] {
            caption.color = color
            remember()
            artwork.elements[selection] = .text(caption)
        } else if tool == .eraser || tool == .move {
            pick(.marker)
        }
    }

    public func undo() {
        selection = nil
        guard let last = history.popLast() else { return }
        artwork = last
        revision += 1
    }

    public func clear() {
        guard !artwork.isEmpty else { return }
        remember()
        selection = nil
        artwork = Artwork()
    }

    private func remember() {
        history.append(artwork)
        revision += 1
    }

    // MARK: Trazos

    func begin() {
        let (brush, factor): (Stroke.Brush, Double) = switch tool {
        case .pencil: (.pencil, 0.35)
        case .highlighter: (.highlighter, 2.4)
        case .eraser: (.eraser, 2.4)
        case .marker, .move: (.marker, 1)
        }
        current = Stroke(brush: brush, color: color, width: thickness * factor / 100)
        isDrawing = true
    }

    func add(_ point: Stroke.Point) {
        // Con el dedo quieto llegan puntos repetidos.
        if let last = current?.points.last, last.x == point.x, last.y == point.y { return }
        current?.points.append(point)
    }

    func end() {
        guard let stroke = current else { return }
        cancel()
        guard !stroke.points.isEmpty else { return }
        remember()
        artwork.elements.append(.stroke(stroke))
    }

    func cancel() {
        current = nil
        isDrawing = false
    }

    // MARK: Fotos, textos y stickers

    /// Lo agrega arriba de todo y lo deja elegido, para acomodarlo.
    public func add(_ element: Element) {
        deselect()
        remember()
        artwork.elements.append(element)
        tool = .move
        selection = artwork.elements.indices.last
    }

    public func removeSelection() {
        guard let selection else { return }
        remember()
        artwork.elements.remove(at: selection)
        self.selection = nil
    }

    /// Un texto que quedó vacío desaparece solo.
    public func deselect() {
        guard let selection else { return }
        self.selection = nil
        if case .text(let caption) = artwork.elements[selection], caption.lines.isEmpty {
            artwork.elements.remove(at: selection)
            _ = history.popLast()
            revision += 1
        }
    }

    /// Elige lo de más arriba que haya en ese punto, si hay algo.
    func select(x: Double, y: Double) {
        let hit = artwork.elements.indices.last { index in
            guard let placement = artwork.elements[index].placement, let size = size(of: index) else { return false }
            let (dx, dy) = (x - placement.x, y - placement.y)
            let (cosine, sine) = (cos(placement.angle), sin(placement.angle))
            return abs(dx * cosine + dy * sine) < size.width / 2 + 0.04 && abs(dy * cosine - dx * sine) < size.height / 2 + 0.04
        }
        guard hit != selection else { return }
        // Sacar un texto vacío corre los índices de lo que está más arriba.
        let count = artwork.elements.count
        let old = selection ?? count
        deselect()
        selection = hit.map { $0 > old ? $0 - (count - artwork.elements.count) : $0 }
    }

    /// Un solo paso atrás por gesto, aunque mueva cien veces.
    public func beginMoving() {
        if selection != nil { remember() }
    }

    func move(x: Double, y: Double) {
        change { placement in
            placement.x = min(max(placement.x + x, -0.2), 1.2)
            placement.y = min(max(placement.y + y, -0.2), 1.2)
        }
    }

    public func transform(scale: Double = 1, angle: Double = 0) {
        change { placement in
            placement.size = min(max(placement.size * scale, 0.06), 4)
            placement.angle += angle
        }
    }

    private func change(_ work: (inout Placement) -> Void) {
        guard let selection, var placement = artwork.elements[selection].placement else { return }
        work(&placement)
        artwork.elements[selection].placement = placement
        revision += 1
    }

    /// Lo que dice el texto elegido. `nil` si lo elegido no es un texto.
    public var caption: String? {
        get {
            guard let selection, case .text(let caption) = artwork.elements[selection] else { return nil }
            return caption.text
        }
        set {
            guard let newValue, let selection, case .text(var caption) = artwork.elements[selection], caption.text != newValue else { return }
            caption.text = String(newValue.prefix(60))
            artwork.elements[selection] = .text(caption)
            revision += 1
        }
    }

    /// Lo elegido, para dibujarle un marco: dónde está y cuánto mide.
    public var frame: (placement: Placement, width: Double, height: Double)? {
        guard let selection, let placement = artwork.elements[selection].placement, let size = size(of: selection) else { return nil }
        return (placement, size.width, size.height)
    }

    /// El ancho y el alto de un elemento, sobre el lado del lienzo.
    func size(of index: Int) -> (width: Double, height: Double)? {
        switch artwork.elements[index] {
        case .stroke: nil
        case .photo(let photo): (photo.placement.size, photo.placement.size / photo.aspect)
        case .sticker(let sticker): (sticker.placement.size, sticker.placement.size)
        case .text(let caption): Painter.size(of: caption)
        }
    }
}

#if !canImport(CoreGraphics)
/// En Linux, donde solo corren las pruebas, no hay letras para medir.
enum Painter {
    static func size(of caption: Caption) -> (width: Double, height: Double) {
        let longest = caption.lines.map(\.count).max() ?? 5
        return (Double(longest) * 0.6 * caption.placement.size, Double(max(caption.lines.count, 1)) * 1.08 * caption.placement.size)
    }
}
#endif

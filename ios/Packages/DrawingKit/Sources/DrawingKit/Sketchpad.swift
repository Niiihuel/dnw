import Foundation
import Observation

/// Un lugar del lienzo y lo que hay ahí. Con esto dos teléfonos llegan al mismo dibujo, aunque los cambios se crucen, se
/// repitan o lleguen tarde.
public struct Mark: Codable, Equatable, Sendable {
    /// Cuántas veces cambió, y quién lo cambió último. Vale el número más alto; si empatan, `editor` decide igual en los dos lados.
    struct Version: Codable, Comparable, Sendable {
        var number = 0
        var editor: UUID

        static func < (one: Self, two: Self) -> Bool { (one.number, one.editor) < (two.number, two.editor) }
    }

    let id: UUID
    let author: UUID
    /// Primero lo que se hizo antes. Dos cosas hechas a la vez se ordenan por `id`.
    let order: Int
    fileprivate(set) var version: Version
    /// `nil` si se borró. El lugar queda, para que un cambio viejo no lo reviva.
    fileprivate(set) var element: Element?
}

/// El dibujo mientras se hace: con qué se dibuja, qué está elegido y cómo volver atrás.
@MainActor @Observable
public final class Sketchpad: Identifiable {
    public enum Tool: Hashable, CaseIterable, Sendable { case move, marker, pencil, highlighter, eraser }

    public private(set) var artwork: Artwork
    public private(set) var tool: Tool
    public private(set) var color: String
    /// De 1 a 12.
    public var thickness: Double
    /// Si hay un trazo empezado.
    public private(set) var isDrawing = false
    /// Cambia con cada modificación: dice cuándo volver a pintar y a guardar.
    public private(set) var revision = 0

    /// El trazo que se está haciendo. Cambia 120 veces por segundo y solo lo mira el lienzo.
    @ObservationIgnored private(set) var current: Stroke?
    /// Cuántos trazos se empezaron: distingue uno del siguiente.
    @ObservationIgnored private(set) var strokeCount = 0
    /// El que está haciendo la otra persona, en un lienzo compartido.
    public internal(set) var partnerStroke: Stroke?

    /// En «mitad y mitad», de qué lado se dibuja.
    public let half: Artwork.Half?
    /// Lo mismo que `artwork`, con lo que hace falta para juntarlo con el otro teléfono.
    public private(set) var marks: [Mark]
    private let author: UUID
    /// El lugar que se está moviendo.
    private var selected: UUID?
    /// Lo que había, en cada paso, en los lugares que cambiaron. Volver atrás no toca lo de la otra persona.
    private var history: [[UUID: Element?]] = []

    public init(_ artwork: Artwork = Artwork(), by author: UUID = UUID(), half: Artwork.Half? = nil, tool: Tool = .marker, color: String = "#e8503f", thickness: Double = 4) {
        marks = artwork.elements.enumerated().map { Mark(id: UUID(), author: author, order: $0, version: .init(editor: author), element: $1) }
        self.author = author
        self.half = half
        self.artwork = artwork
        self.tool = tool
        self.color = color
        self.thickness = thickness
        show()
    }

    /// Un lienzo compartido, como quedó la última vez.
    public init(marks: [Mark], by author: UUID) {
        self.marks = marks
        self.author = author
        half = nil
        artwork = Artwork()
        tool = .marker
        color = "#e8503f"
        thickness = 4
        show()
    }

    // MARK: Lugares

    private var visible: [Mark] { marks.filter { $0.element != nil } }

    /// Qué elemento de `artwork` se está moviendo.
    public var selection: Int? { selected.flatMap { id in visible.firstIndex { $0.id == id } } }

    private var selectedElement: Element? { marks.first { $0.id == selected }?.element }

    private func show() {
        let visible = visible
        artwork = Artwork(visible.compactMap(\.element), left: half.map { $0 == .left ? visible.count : 0 })
        let authors = visible.map(\.author)
        if Set(authors).count > 1 { artwork.authors = authors }
    }

    /// Todo cambio propio pasa por acá.
    private func set(_ id: UUID, to element: Element?) {
        guard let index = marks.firstIndex(where: { $0.id == id }) else { return }
        marks[index].element = element
        marks[index].version = .init(number: marks[index].version.number + 1, editor: author)
        show()
        revision += 1
    }

    /// Un cambio del otro teléfono.
    func merge(_ mark: Mark) {
        if let index = marks.firstIndex(where: { $0.id == mark.id }) {
            guard marks[index].version < mark.version else { return }
            marks[index] = mark
        } else {
            marks.insert(mark, at: marks.firstIndex { (mark.order, mark.id) < ($0.order, $0.id) } ?? marks.endIndex)
        }
        if selected == mark.id, mark.element == nil { selected = nil }
        show()
        revision += 1
    }

    /// La hoja compartida ya se mandó: sigue una en blanco, con lo propio que no llegó a entrar.
    /// - Parameters:
    ///   - old: lo que había cuando se mandó. Lo que apareció después ya es de la hoja nueva.
    ///   - sent: el dibujo que salió. Sin él no se sabe qué entró, y queda todo lo propio.
    public func turnPage(after old: [Mark], sent: Artwork?) {
        let old = Set(old.map(\.id))
        marks.removeAll { mark in
            guard old.contains(mark.id) else { return false }
            guard mark.author == author, let element = mark.element else { return true }
            return sent?.elements.contains(element.asSaved) ?? false
        }
        history = []
        if !marks.contains(where: { $0.id == selected }) { selected = nil }
        show()
        revision += 1
    }

    public var canUndo: Bool { !history.isEmpty }

    public func pick(_ tool: Tool) {
        deselect()
        self.tool = tool
    }

    /// Con un texto elegido, lo pinta. Con la goma o la mano, vuelve al marcador: nadie elige un color para borrar.
    public func pick(color: String) {
        self.color = color
        if let selected, case .text(var caption) = selectedElement {
            remember([selected])
            caption.color = color
            set(selected, to: .text(caption))
        } else if tool == .eraser || tool == .move {
            pick(.marker)
        }
    }

    public func undo() {
        selected = nil
        for (id, element) in history.popLast() ?? [:] { set(id, to: element) }
    }

    public func clear() {
        guard !artwork.isEmpty else { return }
        selected = nil
        let ids = visible.map(\.id)
        remember(ids)
        for id in ids { set(id, to: nil) }
    }

    /// Un paso atrás va a dejar estos lugares como están ahora.
    private func remember(_ ids: [UUID]) {
        history.append(Dictionary(uniqueKeysWithValues: marks.filter { ids.contains($0.id) }.map { ($0.id, $0.element) }))
    }

    private func append(_ element: Element) -> UUID {
        let mark = Mark(id: UUID(), author: author, order: (marks.last?.order ?? -1) + 1, version: .init(editor: author))
        marks.append(mark)
        remember([mark.id])
        set(mark.id, to: element)
        return mark.id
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
        strokeCount += 1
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
        _ = append(.stroke(stroke))
    }

    func cancel() {
        current = nil
        isDrawing = false
    }

    // MARK: Fotos, textos y stickers

    /// Lo agrega arriba de todo y lo deja elegido, para acomodarlo.
    public func add(_ element: Element) {
        deselect()
        tool = .move
        var element = element
        // En «mitad y mitad», el centro es el del lado propio.
        if let half { element.placement?.x += half == .left ? -0.25 : 0.25 }
        selected = append(element)
    }

    public func removeSelection() {
        guard let selected else { return }
        remember([selected])
        self.selected = nil
        set(selected, to: nil)
    }

    /// Un texto que quedó vacío desaparece solo, como si nunca hubiera estado.
    public func deselect() {
        guard let selected else { return }
        if case .text(let caption) = selectedElement, caption.lines.isEmpty {
            history.removeAll { Array($0.keys) == [selected] }
            set(selected, to: nil)
        }
        self.selected = nil
    }

    /// Elige lo de más arriba que haya en ese punto, si hay algo.
    func select(x: Double, y: Double) {
        let hit = artwork.elements.indices.last { index in
            guard let placement = artwork.elements[index].placement, let size = size(of: index) else { return false }
            let (dx, dy) = (x - placement.x, y - placement.y)
            let (cosine, sine) = (cos(placement.angle), sin(placement.angle))
            return abs(dx * cosine + dy * sine) < size.width / 2 + 0.04 && abs(dy * cosine - dx * sine) < size.height / 2 + 0.04
        }
        let id = hit.map { visible[$0].id }
        guard id != selected else { return }
        deselect()
        selected = id
    }

    /// Un solo paso atrás por gesto, aunque mueva cien veces.
    public func beginMoving() {
        if let selected { remember([selected]) }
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
        guard let selected, var element = selectedElement, var placement = element.placement else { return }
        work(&placement)
        element.placement = placement
        set(selected, to: element)
    }

    /// Lo que dice el texto elegido. `nil` si lo elegido no es un texto.
    public var caption: String? {
        get {
            guard case .text(let caption) = selectedElement else { return nil }
            return caption.text
        }
        set {
            guard let newValue, let selected, case .text(var caption) = selectedElement, caption.text != newValue else { return }
            caption.text = String(newValue.prefix(60))
            set(selected, to: .text(caption))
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

extension Element {
    /// Los puntos se redondean al guardarlos: así queda igual al que se mandó.
    fileprivate var asSaved: Element { (try? Artwork(data: Artwork([self]).data()))?.elements.first ?? self }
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

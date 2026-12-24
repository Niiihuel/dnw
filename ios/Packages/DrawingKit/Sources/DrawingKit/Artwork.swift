import Foundation

/// Un dibujo: sus elementos, en el orden en que se hicieron. Se guarda así y no como imagen para poder repetirlo.
///
/// Las medidas van de 0 a 1 sobre el lado del lienzo, que es cuadrado: se ve igual en cualquier tamaño.
public struct Artwork: Equatable, Sendable {
    public enum Half: Sendable { case left, right }

    public var elements: [Element]
    /// Quién hizo cada elemento. Vacío si fue una sola persona: la que lo mandó.
    public internal(set) var authors: [UUID] = []
    /// En «mitad y mitad», cuántos elementos son del lado izquierdo; los que siguen son del derecho. Ninguno se sale del suyo.
    public internal(set) var left: Int?

    public init(_ elements: [Element] = [], left: Int? = nil) {
        self.elements = elements
        self.left = left
    }

    /// Las dos mitades juntas.
    public init(left: Artwork, by one: UUID, right: Artwork, by two: UUID) {
        self.init(left.elements + right.elements, left: left.elements.count)
        authors = left.elements.map { _ in one } + right.elements.map { _ in two }
    }

    /// Si falta que la otra persona haga su mitad.
    public var isWaiting: Bool { left == elements.count }

    func half(of index: Int) -> Half? { left.map { index < $0 ? .left : .right } }

    public var isEmpty: Bool { elements.isEmpty }

    public var strokes: [Stroke] {
        elements.compactMap { if case .stroke(let stroke) = $0 { stroke } else { nil } }
    }
}

public enum Element: Codable, Equatable, Sendable {
    case stroke(Stroke)
    case photo(Photo)
    case text(Caption)
    case sticker(Sticker)

    /// Dónde está, si es algo que se puede mover.
    public var placement: Placement? {
        get {
            switch self {
            case .stroke: nil
            case .photo(let photo): photo.placement
            case .text(let caption): caption.placement
            case .sticker(let sticker): sticker.placement
            }
        }
        set {
            guard let newValue else { return }
            switch self {
            case .stroke: break
            case .photo(var photo):
                photo.placement = newValue
                self = .photo(photo)
            case .text(var caption):
                caption.placement = newValue
                self = .text(caption)
            case .sticker(var sticker):
                sticker.placement = newValue
                self = .sticker(sticker)
            }
        }
    }
}

public struct Stroke: Equatable, Sendable {
    public enum Brush: String, Codable, Sendable { case marker, pencil, highlighter, eraser }

    public struct Point: Equatable, Sendable {
        public var x, y: Double
        /// Segundos desde que empezó el trazo.
        public var time: TimeInterval

        public init(x: Double, y: Double, time: TimeInterval = 0) {
            (self.x, self.y, self.time) = (x, y, time)
        }
    }

    public var brush: Brush
    /// "#1d163d"
    public var color: String
    public var width: Double
    public var points: [Point]

    public init(brush: Brush, color: String, width: Double, points: [Point] = []) {
        self.brush = brush
        self.color = color
        self.width = width
        self.points = points
    }
}

/// El centro y el tamaño de algo que se puede mover. El ángulo va en radianes.
public struct Placement: Codable, Equatable, Sendable {
    public var x, y, size, angle: Double

    public init(x: Double = 0.5, y: Double = 0.5, size: Double, angle: Double = 0) {
        (self.x, self.y, self.size, self.angle) = (x, y, size, angle)
    }
}

public struct Photo: Codable, Equatable, Sendable {
    public let id: UUID
    public let image: Data
    /// Ancho sobre alto. El tamaño es el ancho.
    public let aspect: Double
    public var placement: Placement

    public init(image: Data, aspect: Double, placement: Placement) {
        id = UUID()
        self.image = image
        self.aspect = aspect
        self.placement = placement
    }
}

public struct Caption: Codable, Equatable, Sendable {
    public var text: String
    public var color: String
    /// El tamaño es el de la letra.
    public var placement: Placement

    public init(_ text: String, color: String, placement: Placement = Placement(size: 0.12)) {
        self.text = text
        self.color = color
        self.placement = placement
    }

    /// Corta en renglones cortos, para que entre en el lienzo con la letra grande.
    public var lines: [String] {
        text.split(whereSeparator: \.isWhitespace).reduce(into: []) { lines, word in
            if let last = lines.last, last.count + word.count < 13 { lines[lines.count - 1] = "\(last) \(word)" } else { lines.append(String(word)) }
        }
    }
}

/// Trazos que se mueven juntos: una carita, o un dibujo anterior.
public struct Sticker: Codable, Equatable, Sendable {
    public let strokes: [Stroke]
    public var placement: Placement

    public init(_ strokes: [Stroke], placement: Placement = Placement(size: 0.4)) {
        self.strokes = strokes
        self.placement = placement
    }
}

// MARK: - Cómo se guarda

extension Artwork: Codable {
    private enum Key: CodingKey { case elements, authors, left }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let everyone = try container.decodeIfPresent([UUID].self, forKey: .authors) ?? []
        let half = try container.decodeIfPresent(Int.self, forKey: .left)
        var list = try container.nestedUnkeyedContainer(forKey: .elements)
        elements = []
        left = half
        while !list.isAtEnd {
            let index = list.currentIndex
            if let element = try? list.decode(Element.self) {
                elements.append(element)
                if everyone.indices.contains(index) { authors.append(everyone[index]) }
            } else {
                // Lo que agregue una versión más nueva se saltea: el resto del dibujo se ve igual.
                _ = try list.decode(Unknown.self)
                if let half, index < half { left = left.map { $0 - 1 } }
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(elements, forKey: .elements)
        if !authors.isEmpty { try container.encode(authors, forKey: .authors) }
        try container.encodeIfPresent(left, forKey: .left)
    }

    private struct Unknown: Decodable { init(from decoder: any Decoder) throws {} }

    public init(data: Data) throws {
        self = try PropertyListDecoder().decode(Artwork.self, from: data)
    }

    public func data() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }
}

extension Stroke: Codable {
    private enum Key: CodingKey { case brush, color, width, points }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        brush = try container.decode(Brush.self, forKey: .brush)
        color = try container.decode(String.self, forKey: .color)
        width = try container.decode(Double.self, forKey: .width)
        let packed = [UInt8](try container.decode(Data.self, forKey: .points))
        points = stride(from: 0, to: packed.count - packed.count % 6, by: 6).map { start in
            func number(_ index: Int) -> Double { Double(UInt16(packed[start + index]) | UInt16(packed[start + index + 1]) << 8) }
            return Point(x: number(0) / Self.scale - 0.5, y: number(2) / Self.scale - 0.5, time: number(4) * Self.tick)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(brush, forKey: .brush)
        try container.encode(color, forKey: .color)
        try container.encode(width, forKey: .width)
        var packed = Data(capacity: points.count * 6)
        for point in points {
            for value in [(point.x + 0.5) * Self.scale, (point.y + 0.5) * Self.scale, point.time / Self.tick] {
                let number = UInt16(min(max(value.rounded(), 0), 65535))
                packed.append(contentsOf: [UInt8(truncatingIfNeeded: number), UInt8(truncatingIfNeeded: number >> 8)])
            }
        }
        try container.encode(packed, forKey: .points)
    }

    // Seis bytes por punto. De -0,5 a 1,5, porque el dedo se puede ir un poco del lienzo, con más detalle que la pantalla;
    // y hasta 4 minutos por trazo, de a 4 milésimas.
    private static let scale = 32767.0
    private static let tick = 0.004
}

import Foundation

extension Sticker {
    /// Los que trae la app.
    public static let builtIn = load("stickers").map { Sticker($0) }

    /// Uno hecho con los trazos de un dibujo, centrado y del mayor tamaño que entre. `nil` si no tiene trazos.
    public init?(tracing artwork: Artwork) {
        let strokes = artwork.strokes
        let points = strokes.filter { $0.brush != .eraser }.flatMap(\.points)
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max(),
            let top = points.map(\.y).min(), let bottom = points.map(\.y).max()
        else { return nil }
        // Un punto solo no tiene tamaño.
        let side = max(right - left, bottom - top, 0.05) * 1.14
        self.init(strokes.map { stroke in
            var stroke = stroke
            stroke.width /= side
            stroke.points = stroke.points.map {
                Stroke.Point(x: ($0.x - (left + right) / 2) / side + 0.5, y: ($0.y - (top + bottom) / 2) / side + 0.5, time: $0.time)
            }
            return stroke
        })
    }
}

extension Artwork {
    /// Las caras que se ven hasta que cada uno dibuja la suya.
    public static let faces = load("faces").map { Artwork($0.map(Element.stroke)) }
}

private func load(_ file: String) -> [[Stroke]] {
    // Va dentro de la app, y una prueba confirma que se lee.
    let data = try! Data(contentsOf: Bundle.module.url(forResource: file, withExtension: "plist")!)
    return try! Artwork(data: data).elements.compactMap { if case .sticker(let sticker) = $0 { sticker.strokes } else { nil } }
}

#if canImport(CoreGraphics)
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import DrawingKit

@Suite struct PainterTests {
    private func stroke(_ color: String, from: (Double, Double), to: (Double, Double), width: Double = 0.1, brush: Stroke.Brush = .marker) -> Stroke {
        Stroke(brush: brush, color: color, width: width, points: [.init(x: from.0, y: from.1), .init(x: to.0, y: to.1)])
    }

    /// Los colores en algunos lugares de la imagen, de 0 a 1 desde arriba a la izquierda.
    private func colors(_ image: CGImage, at places: [(Double, Double)]) throws -> [[Int]] {
        let side = 200
        let context = try #require(Painter.canvas(pixels: side))
        context.concatenate(context.ctm.inverted())
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return places.map { x, y in
            let start = Int(y * Double(side)) * context.bytesPerRow + Int(x * Double(side)) * 4
            return [2, 1, 0, 3].map { Int(bytes[start + $0]) }  // en memoria van azul, verde, rojo y opacidad
        }
    }

    private func isClose(_ one: [Int], _ two: [Int]) -> Bool { zip(one, two).allSatisfy { abs($0 - $1) < 12 } }

    @Test func paintsRightSideUp() throws {
        let image = try #require(Painter.image(of: Artwork([.stroke(stroke("#ff0000", from: (0.2, 0.1), to: (0.8, 0.1)))]), pixels: 400))
        let found = try colors(image, at: [(0.5, 0.1), (0.5, 0.9)])
        #expect(isClose(found[0], [255, 0, 0, 255]) && found[1] == [0, 0, 0, 0])
    }

    @Test func eachHalfStaysOnItsSide() throws {
        let everywhere = { (color: String) in Artwork([.stroke(self.stroke(color, from: (0, 0.5), to: (1, 0.5)))]) }
        let eraser = Artwork([.stroke(stroke("#000000", from: (0, 0.5), to: (1, 0.5), brush: .eraser))])
        let places = [(0.45, 0.5), (0.55, 0.5)]
        let both = Artwork(left: everywhere("#ff0000"), by: UUID(), right: everywhere("#0000ff"), by: UUID())
        let found = try colors(#require(Painter.image(of: both, pixels: 400)), at: places)
        #expect(isClose(found[0], [255, 0, 0, 255]) && isClose(found[1], [0, 0, 255, 255]))
        let erased = Artwork(left: everywhere("#ff0000"), by: UUID(), right: eraser, by: UUID())
        #expect(try isClose(colors(#require(Painter.image(of: erased, pixels: 400)), at: places)[0], [255, 0, 0, 255]))
    }

    @Test func theEraserTakesTheDrawingAndNotThePaper() throws {
        let artwork = Artwork([.stroke(stroke("#0000ff", from: (0.1, 0.5), to: (0.9, 0.5))), .stroke(stroke("#000000", from: (0.5, 0.2), to: (0.5, 0.8), brush: .eraser))])
        let preview = try #require(Painter.preview(of: artwork))
        let source = try #require(CGImageSourceCreateWithData(preview as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let found = try colors(image, at: [(0.2, 0.5), (0.5, 0.5), (0.05, 0.05)])
        #expect(isClose(found[0], [0, 0, 255, 255]) && isClose(found[1], [255, 253, 248, 255]) && isClose(found[2], [255, 253, 248, 255]))
    }

    @Test func aStickersEraserDoesNotReachWhatIsBelow() throws {
        let sticker = Sticker([stroke("#000000", from: (0, 0.5), to: (1, 0.5), width: 0.9, brush: .eraser)], placement: Placement(size: 0.5))
        let image = try #require(Painter.image(of: Artwork([.stroke(stroke("#00ff00", from: (0.1, 0.5), to: (0.9, 0.5))), .sticker(sticker)]), pixels: 400))
        let found = try colors(image, at: [(0.5, 0.5)])
        #expect(isClose(found[0], [0, 255, 0, 255]))
    }

    @Test func textIsCenteredWhereItWasPut() throws {
        let image = try #require(Painter.image(of: Artwork([.text(Caption("HHHH", color: "#ff0000", placement: Placement(x: 0.5, y: 0.25, size: 0.2)))]), pixels: 400))
        let rows = try colors(image, at: (0..<20).map { (0.5, Double($0) / 20) }).enumerated().filter { $0.element[3] > 128 }.map(\.offset)
        #expect(rows.first! >= 2 && rows.last! <= 7)
        #expect(Painter.size(of: Caption("HHHH", color: "#ff0000", placement: Placement(size: 0.2))).width > 0.3)
    }

    /// Una foto de 300 × 200 con la mitad de arriba roja y la de abajo azul.
    private func photo(orientation: Int = 1, type: UTType = .jpeg, opaque: Bool = true) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 3000, height: 2000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue
        ))
        context.setFillColor(.hex("#0000ff"))
        context.fill(CGRect(x: 0, y: 0, width: 3000, height: 1000))
        context.setFillColor(.hex("#ff0000"))
        context.fill(CGRect(x: 0, y: 1000, width: opaque ? 3000 : 1500, height: 1000))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        let place: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 10.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 20.5, kCGImagePropertyGPSLongitudeRef: "E",
        ]
        let properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation, kCGImagePropertyGPSDictionary: place]
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func properties(_ data: Data) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    @Test func aPhotoLosesWhereItWasTaken() throws {
        let original = try photo()
        #expect(try properties(original)[kCGImagePropertyGPSDictionary] != nil)
        let imported = try #require(Photo(importing: original, asBackground: false))
        let kept = try properties(imported.image)
        #expect(kept[kCGImagePropertyGPSDictionary] == nil)
        #expect(kept[kCGImagePropertyPixelWidth] as? Int == 1600)
        #expect(abs(imported.aspect - 1.5) < 0.01 && imported.placement.size == 0.6)
    }

    @Test func aPhotoKeepsItsOrientation() throws {
        let level = try photo()
        let straight = try #require(Photo(importing: level, asBackground: true))
        #expect(abs(straight.placement.size - 1.5) < 0.01)
        let painted = try #require(Painter.image(of: Artwork([.photo(straight)]), pixels: 400))
        let found = try colors(painted, at: [(0.5, 0.1), (0.5, 0.9)])
        #expect(isClose(found[0], [255, 0, 0, 255]) && isClose(found[1], [0, 0, 255, 255]))
        // Sacada con el teléfono parado: el sensor la guarda acostada.
        let turned = try photo(orientation: 6)
        let upright = try #require(Photo(importing: turned, asBackground: true))
        #expect(abs(upright.aspect - 2.0 / 3) < 0.01)
    }

    @Test func aCutOutFigureKeepsItsTransparency() throws {
        let cut = try photo(type: .png, opaque: false)
        let figure = try #require(Photo(importing: cut, asBackground: true))
        let painted = try #require(Painter.image(of: Artwork([.photo(figure)]), pixels: 400))
        let found = try colors(painted, at: [(0.1, 0.1), (0.9, 0.1)])
        #expect(isClose(found[0], [255, 0, 0, 255]) && found[1][3] == 0)
        #expect(Photo(importing: Data("no es una foto".utf8), asBackground: false) == nil)
    }
}
#endif

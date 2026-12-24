#if canImport(CoreGraphics)
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
private typealias SystemFont = UIFont
#else
import AppKit
private typealias SystemFont = NSFont
#endif

/// Pinta dibujos. Lo usan el lienzo, el álbum y los widgets, así se ven iguales en los tres.
///
/// Espera el origen arriba a la izquierda, como UIKit y SwiftUI.
public enum Painter {
    /// - Parameter progress: cuánto se ve, de 0 a 1, mientras se repite.
    static func paint(_ index: Int, of artwork: Artwork, in context: CGContext, side: CGFloat, progress: Double = 1) {
        within(artwork.half(of: index), in: context, side: side) {
            switch artwork.elements[index] {
            case .stroke(let stroke): paint(stroke, in: context, side: side, progress: progress)
            case .photo(let photo): at(photo.placement, in: context, side: side, progress: progress) { paint(photo, in: context, side: side) }
            case .text(let caption): at(caption.placement, in: context, side: side, progress: progress) { paint(caption, in: context, side: side) }
            case .sticker(let sticker): at(sticker.placement, in: context, side: side, progress: progress) { paint(sticker, in: context, side: side) }
            }
        }
    }

    /// En «mitad y mitad», lo que se pinta no pasa al otro lado.
    static func within(_ half: Artwork.Half?, in context: CGContext, side: CGFloat, paint: () -> Void) {
        guard let half else { return paint() }
        context.saveGState()
        context.clip(to: CGRect(x: half == .left ? 0 : side / 2, y: 0, width: side / 2, height: side))
        paint()
        context.restoreGState()
    }

    static func paint(_ stroke: Stroke, in context: CGContext, side: CGFloat, progress: Double = 1) {
        let points = stroke.points.prefix(stroke.visiblePoints(at: progress)).map { CGPoint(x: $0.x * side, y: $0.y * side) }
        guard let first = points.first, let last = points.last else { return }
        context.saveGState()
        context.setBlendMode(stroke.brush == .eraser ? .clear : .normal)
        context.setAlpha(stroke.brush == .highlighter ? 0.35 : 1)
        context.setStrokeColor(.hex(stroke.color))
        context.setLineWidth(stroke.width * side)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: first)
        for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
            context.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
        }
        // El centésimo hace que un toque sin arrastrar también deje un punto.
        context.addLine(to: CGPoint(x: last.x + 0.01, y: last.y))
        context.strokePath()
        context.restoreGState()
    }

    // MARK: Lo que se puede mover

    /// Lleva el origen al centro del elemento y lo gira. Al repetirse, entra con un rebote.
    private static func at(_ placement: Placement, in context: CGContext, side: CGFloat, progress: Double, paint: () -> Void) {
        context.saveGState()
        context.translateBy(x: placement.x * side, y: placement.y * side)
        context.rotate(by: placement.angle)
        if progress < 1 {
            let rest = progress - 1
            let bounce = CGFloat(1 + rest * rest * (2.7 * rest + 1.7))
            context.scaleBy(x: bounce, y: bounce)
        }
        paint()
        context.restoreGState()
    }

    private static func paint(_ photo: Photo, in context: CGContext, side: CGFloat) {
        guard let image = image(of: photo) else { return }
        let size = CGSize(width: photo.placement.size * side, height: photo.placement.size * side / photo.aspect)
        let frame = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        // La que cubre el lienzo hace de fondo. Una más chica parece pegada encima, con las puntas redondeadas.
        if photo.placement.size < 0.98 {
            let corner = min(0.035 * side, size.width / 2, size.height / 2)
            context.addPath(CGPath(roundedRect: frame, cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.clip()
        }
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: frame)
    }

    private static func paint(_ sticker: Sticker, in context: CGContext, side: CGFloat) {
        let size = sticker.placement.size * side
        context.translateBy(x: -size / 2, y: -size / 2)
        // En su propia capa: la goma del sticker no agujerea lo que tiene debajo.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        for stroke in sticker.strokes { paint(stroke, in: context, side: size) }
        context.endTransparencyLayer()
    }

    private static func paint(_ caption: Caption, in context: CGContext, side: CGFloat) {
        let size = caption.placement.size * side
        let lines = caption.lines.enumerated().map { index, text in
            let line = line(text, size: size, color: caption.color)
            let bounds = bounds(of: line)
            let middle = (CGFloat(caption.lines.count - 1) / 2 - CGFloat(index)) * size * CGFloat(leading)
            return (line, CGPoint(x: -bounds.width / 2, y: middle - (bounds.ascent - bounds.descent) / 2))
        }
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        // Un borde grueso de otro color, para que se lea sobre cualquier foto.
        context.setStrokeColor(.hex(caption.color == white ? ink : paper))
        context.setLineWidth(size * 0.2)
        context.setLineJoin(.round)
        for (line, origin) in lines {
            context.addPath(outline(of: line, at: origin))
        }
        context.strokePath()
        for (line, origin) in lines {
            context.textPosition = origin
            CTLineDraw(line, context)
        }
    }

    // MARK: Letras

    private static let leading = 1.08

    /// El ancho y el alto de un texto, sobre el lado del lienzo.
    static func size(of caption: Caption) -> (width: Double, height: Double) {
        let lines = caption.lines.isEmpty ? ["Texto"] : caption.lines
        let widest = lines.map { Double(bounds(of: line($0, size: 100, color: ink)).width) }.max() ?? 0
        return (widest / 100 * caption.placement.size, Double(lines.count) * leading * caption.placement.size)
    }

    private static func line(_ text: String, size: CGFloat, color: String) -> CTLine {
        let system = SystemFont.systemFont(ofSize: size, weight: .heavy)
        let font = system.fontDescriptor.withDesign(.rounded).flatMap { SystemFont(descriptor: $0, size: size) } ?? system
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor.hex(color),
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    private static func bounds(of line: CTLine) -> (width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        var (ascent, descent): (CGFloat, CGFloat) = (0, 0)
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return (CGFloat(width), ascent, descent)
    }

    private static func outline(of line: CTLine, at origin: CGPoint) -> CGPath {
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            // Un tramo de emojis trae otra letra, que no tiene contorno: queda sin borde.
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            for (glyph, position) in zip(glyphs, positions) {
                guard let shape = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
                path.addPath(shape, transform: CGAffineTransform(translationX: origin.x + position.x, y: origin.y + position.y))
            }
        }
        return path
    }

    // MARK: Imágenes

    // NSCache se puede usar desde varios hilos a la vez, según su documentación.
    nonisolated(unsafe) private static let images = NSCache<NSUUID, CGImage>()

    private static func image(of photo: Photo) -> CGImage? {
        if let ready = images.object(forKey: photo.id as NSUUID) { return ready }
        guard let source = CGImageSourceCreateWithData(photo.image as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        images.setObject(image, forKey: photo.id as NSUUID)
        return image
    }

    /// Un lienzo cuadrado en memoria, con el origen arriba a la izquierda.
    static func canvas(pixels: Int, opaque: Bool = false) -> CGContext? {
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        context?.translateBy(x: 0, y: CGFloat(pixels))
        context?.scaleBy(x: 1, y: -1)
        return context
    }

    /// El dibujo solo, sin papel.
    public static func image(of artwork: Artwork, pixels: Int) -> CGImage? {
        guard let context = canvas(pixels: pixels) else { return nil }
        for index in artwork.elements.indices { paint(index, of: artwork, in: context, side: CGFloat(pixels)) }
        return context.makeImage()
    }

    /// La imagen que muestran el álbum y los widgets: el dibujo sobre su papel.
    public static func preview(of artwork: Artwork, pixels: Int = 1024) -> Data? {
        // Aparte del papel: la goma borra el dibujo, y no lo de abajo.
        guard let drawing = image(of: artwork, pixels: pixels), let context = canvas(pixels: pixels, opaque: true) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        context.setFillColor(.hex(paper))
        context.fill(frame)
        // Las imágenes se pintan con el origen abajo.
        context.concatenate(context.ctm.inverted())
        context.draw(drawing, in: frame)
        return context.makeImage().flatMap { encode($0, as: .jpeg, quality: 0.85) }
    }

    fileprivate static func encode(_ image: CGImage, as type: UTType, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    public static let ink = "#1d163d"
    public static let paper = "#fffdf8"
    static let white = "#ffffff"
}

extension Photo {
    /// Una foto que eligió la persona. Se achica y se guarda de nuevo: en el camino pierde el lugar y la cámara que traía.
    /// - Parameter asBackground: ocupa todo el lienzo, como fondo.
    public init?(importing data: Data, asBackground: Bool) {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
            small.height > 0
        else { return nil }
        // Una figura recortada no tiene fondo, y JPEG se lo pondría.
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(small.alphaInfo)
        guard let image = Painter.encode(small, as: isOpaque ? .jpeg : .png, quality: 0.8) else { return nil }
        let aspect = Double(small.width) / Double(small.height)
        self.init(image: image, aspect: aspect, placement: Placement(size: asBackground ? max(1, aspect) : 0.6))
    }
}

extension CGColor {
    static func hex(_ text: String) -> CGColor {
        let color = RGB(text)
        return CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
    }
}
#endif

#if canImport(UIKit)
import SwiftUI
import UIKit

/// Lo ya pintado queda en un mapa de bits: en cada cuadro se pinta solo lo que cambia.
@MainActor
private final class Bitmap {
    private var context: CGContext?
    private var painted: [Element] = []
    private var pixels = 0
    private var image: UIImage?

    /// - Parameter end: hasta qué elemento, sin incluirlo.
    func image(of artwork: Artwork, upTo end: Int, pixels: Int) -> UIImage? {
        let elements = artwork.elements[..<end]
        if pixels != self.pixels || !elements.starts(with: painted) {
            context = Painter.canvas(pixels: pixels)
            self.pixels = pixels
            painted = []
            image = nil
        }
        if let context, end > painted.count {
            for index in painted.count..<end { Painter.paint(index, of: artwork, in: context, side: CGFloat(pixels)) }
            painted = Array(elements)
            image = context.makeImage().map { UIImage(cgImage: $0) }
        }
        return image
    }
}

extension Sketchpad {
    /// Agranda y gira lo elegido según cómo se movió la línea entre dos puntos: dos dedos, o el centro y la manija.
    public func transform(from before: [CGPoint], to now: [CGPoint]) {
        func line(_ points: [CGPoint]) -> (length: Double, angle: Double) {
            let (x, y) = (Double(points[1].x - points[0].x), Double(points[1].y - points[0].y))
            return (hypot(x, y), atan2(y, x))
        }
        let (was, new) = (line(before), line(now))
        transform(scale: new.length / max(was.length, 1), angle: new.angle - was.angle)
    }
}

/// Donde se dibuja con el dedo. Es cuadrado, y transparente: el papel va atrás.
public struct SketchCanvas: UIViewRepresentable {
    private let pad: Sketchpad
    // Se lee al armar la vista, así SwiftUI sabe que tiene que actualizarla.
    private let revision: Int
    private let partnerPoints: Int?

    public init(pad: Sketchpad) {
        self.pad = pad
        revision = pad.revision
        partnerPoints = pad.partnerStroke?.points.count
    }

    public func makeUIView(context: Context) -> UIView { SketchView(pad: pad) }
    public func updateUIView(_ view: UIView, context: Context) { view.setNeedsDisplay() }
}

private final class SketchView: UIView {
    private let pad: Sketchpad
    private let bitmap = Bitmap()
    /// El dedo que dibuja, y cuándo empezó. Los demás se ignoran.
    private var drawing: (touch: UITouch, start: TimeInterval)?
    /// Los dedos que mueven algo, y dónde estaban.
    private var moving: [(touch: UITouch, at: CGPoint)] = []
    private var isDragging = false

    init(pad: Sketchpad) {
        self.pad = pad
        super.init(frame: .zero)
        isOpaque = false
        isMultipleTouchEnabled = true
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Se crea siempre por código") }

    override func draw(_ rect: CGRect) {
        let pixels = Int((bounds.width * traitCollection.displayScale).rounded())
        guard pixels > 0, let context = UIGraphicsGetCurrentContext() else { return }
        bitmap.image(of: pad.artwork, upTo: pad.artwork.elements.count, pixels: pixels)?.draw(in: bounds)
        Painter.within(pad.half, in: context, side: bounds.width) {
            for stroke in [pad.partnerStroke, pad.current].compactMap(\.self) { Painter.paint(stroke, in: context, side: bounds.width) }
        }
    }

    // MARK: Toques

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard drawing == nil, let first = touches.first else { return }
        if pad.tool == .move {
            if moving.isEmpty {
                let place = first.location(in: self)
                pad.select(x: place.x / bounds.width, y: place.y / bounds.width)
                isDragging = false
            }
            moving += touches.map { (touch: $0, at: $0.location(in: self)) }
        } else {
            drawing = (first, first.timestamp)
            pad.begin()
            extend(with: [first])
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = drawing?.touch, touches.contains(touch) {
            // La pantalla puede leer el dedo más seguido de lo que avisa: esos puntos de más hacen la línea suave.
            extend(with: event?.coalescedTouches(for: touch) ?? [touch])
        } else if !moving.isEmpty {
            drag()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = drawing?.touch, touches.contains(touch) {
            extend(with: event?.coalescedTouches(for: touch) ?? [touch])
            drawing = nil
            pad.end()
            setNeedsDisplay()
        }
        moving.removeAll { touches.contains($0.touch) }
    }

    /// iOS se quedó con el gesto, por ejemplo para abrir el centro de control.
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = drawing?.touch, touches.contains(touch) {
            drawing = nil
            pad.cancel()
            setNeedsDisplay()
        }
        moving.removeAll { touches.contains($0.touch) }
    }

    private func extend(with touches: [UITouch]) {
        guard let start = drawing?.start else { return }
        let old = pad.current?.points.count ?? 0
        for touch in touches {
            let place = touch.preciseLocation(in: self)
            pad.add(.init(x: place.x / bounds.width, y: place.y / bounds.width, time: touch.timestamp - start))
        }
        guard let stroke = pad.current else { return }
        // Solo la parte nueva, desde los dos puntos anteriores: la curva entre ellos cambia.
        let new = stroke.points.dropFirst(max(0, old - 2)).map { CGPoint(x: $0.x * bounds.width, y: $0.y * bounds.width) }
        let area = new.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let margin = CGFloat(stroke.width) * bounds.width / 2 + 2
        setNeedsDisplay(area.insetBy(dx: -margin, dy: -margin))
    }

    private func drag() {
        let before = moving.map(\.at)
        let now = moving.map { $0.touch.location(in: self) }
        if !isDragging {
            // Un toque para elegir siempre se corre un poco: eso no es mover.
            guard zip(before, now).contains(where: { hypot($1.x - $0.x, $1.y - $0.y) > 4 }) else { return }
            isDragging = true
            pad.beginMoving()
        }
        for index in moving.indices { moving[index].at = now[index] }
        if now.count > 1 { pad.transform(from: before, to: now) }
        let (old, new) = (middle(before), middle(now))
        pad.move(x: Double((new.x - old.x) / bounds.width), y: Double((new.y - old.y) / bounds.width))
    }

    private func middle(_ points: [CGPoint]) -> CGPoint {
        let count = CGFloat(points.count)
        return CGPoint(x: points.map(\.x).reduce(0, +) / count, y: points.map(\.y).reduce(0, +) / count)
    }
}

/// Repite un dibujo trazo por trazo, una vez, y lo deja completo.
public struct ReplayView: UIViewRepresentable {
    private let artwork: Artwork

    public init(_ artwork: Artwork) { self.artwork = artwork }

    public func makeUIView(context: Context) -> UIView { PlayerView(artwork) }
    public func updateUIView(_ view: UIView, context: Context) {}
}

private final class PlayerView: UIView {
    private let artwork: Artwork
    private let replay: Replay
    private let bitmap = Bitmap()
    private var link: CADisplayLink?
    private var start: CFTimeInterval?
    private var elapsed: TimeInterval = 0

    init(_ artwork: Artwork) {
        self.artwork = artwork
        replay = Replay(artwork)
        super.init(frame: .zero)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Se crea siempre por código") }

    /// El reloj de la pantalla retiene la vista: se corta cuando sale, y también cuando termina.
    override func didMoveToWindow() {
        link?.invalidate()
        link = nil
        guard window != nil, elapsed < replay.duration else { return }
        link = CADisplayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func step(_ link: CADisplayLink) {
        let start = start ?? link.timestamp
        self.start = start
        elapsed = link.timestamp - start
        setNeedsDisplay()
        if elapsed >= replay.duration { link.invalidate() }
    }

    override func draw(_ rect: CGRect) {
        let pixels = Int((bounds.width * traitCollection.displayScale).rounded())
        guard pixels > 0, let context = UIGraphicsGetCurrentContext() else { return }
        let elements = artwork.elements
        let done = elements.indices.first { replay.progress(of: $0, at: elapsed) < 1 } ?? elements.endIndex
        bitmap.image(of: artwork, upTo: done, pixels: pixels)?.draw(in: bounds)
        if done < elements.endIndex { Painter.paint(done, of: artwork, in: context, side: bounds.width, progress: replay.progress(of: done, at: elapsed)) }
    }
}
#endif

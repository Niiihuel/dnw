import Foundation
import Testing

@testable import DrawingKit

/// Dos teléfonos y el cable que los une. Los mensajes quedan en el camino hasta que se entregan.
@MainActor
private final class Pair {
    var ana = Sketchpad(marks: [], by: UUID())
    let beto = Sketchpad(marks: [], by: UUID())
    private(set) var one: LiveDrawing!
    private(set) var two: LiveDrawing!
    var toBeto: [Data] = []
    var toAna: [Data] = []

    init() {
        two = LiveDrawing(beto) { [unowned self] in toAna.append($0) }
        connect(ana)
    }

    /// El teléfono de Ana, que puede haberse cerrado y abierto de nuevo.
    func connect(_ pad: Sketchpad) {
        ana = pad
        one = LiveDrawing(pad) { [unowned self] in toBeto.append($0) }
    }

    /// Los puntos viajan redondeados: se compara lo que quedaría guardado.
    var areEqual: Bool {
        let (one, two) = (try? Artwork(data: ana.artwork.data()), try? Artwork(data: beto.artwork.data()))
        return one != nil && one == two
    }

    func flush() {
        one.flush()
        two.flush()
    }

    func deliver() {
        let (forBeto, forAna) = (toBeto, toAna)
        (toBeto, toAna) = ([], [])
        forBeto.forEach(two.receive)
        forAna.forEach(one.receive)
    }

    /// Como cuando vuelve la conexión: cada uno manda todo lo que tiene, y de ahí en adelante lo que cambia.
    func reconnect() {
        (toBeto, toAna) = ([], [])
        one.start()
        two.start()
        for _ in 0..<3 {
            flush()
            deliver()
        }
    }
}

@MainActor
private func draw(on pad: Sketchpad, _ points: Int = 3) {
    pad.begin()
    for index in 0..<points { pad.add(.init(x: Double(index) / 100, y: 0.5, time: Double(index) / 100)) }
    pad.end()
}

private let photo = Element.photo(Photo(image: Data(), aspect: 1, placement: Placement(size: 0.5)))

@MainActor @Suite struct LiveDrawingTests {
    private let pair = Pair()

    @Test func whatOneDrawsAppearsOnTheOther() {
        draw(on: pair.ana, 4)
        pair.flush()
        pair.deliver()
        draw(on: pair.beto, 6)
        pair.flush()
        pair.deliver()
        #expect(pair.areEqual)
        #expect(pair.ana.artwork.strokes.map(\.points.count) == [4, 6])
        #expect(Set(pair.ana.artwork.authors).count == 2)
        // Lo que llegó no vuelve a salir.
        pair.flush()
        #expect(pair.toAna.isEmpty && pair.toBeto.isEmpty)
    }

    @Test func aStrokeIsSeenWhileItIsBeingDrawn() {
        let (ana, beto) = (pair.ana, pair.beto)
        ana.begin()
        for index in 0..<5 { ana.add(.init(x: Double(index) / 10, y: 0.5)) }
        pair.flush()
        pair.deliver()
        #expect(beto.partnerStroke?.points.count == 5 && beto.artwork.isEmpty)
        ana.add(.init(x: 0.9, y: 0.5))
        pair.flush()
        #expect(pair.toBeto.count == 1 && pair.toBeto[0].count < 300)
        pair.deliver()
        #expect(beto.partnerStroke?.points.count == 6)
        // Termina uno y empieza otro antes de la próxima tanda.
        ana.end()
        ana.begin()
        ana.add(.init(x: 0.1, y: 0.1))
        pair.flush()
        pair.deliver()
        #expect(beto.artwork.strokes.count == 1 && beto.partnerStroke?.points.count == 1)
        ana.cancel()
        pair.flush()
        pair.deliver()
        #expect(beto.partnerStroke == nil && beto.artwork.strokes.count == 1)
    }

    @Test func goingBackOnlyUndoesMyOwn() {
        draw(on: pair.ana, 3)
        pair.reconnect()
        draw(on: pair.beto, 7)
        pair.reconnect()
        pair.ana.undo()
        pair.reconnect()
        #expect(pair.ana.artwork.strokes.map(\.points.count) == [7])
        #expect(pair.areEqual)
        #expect(!pair.ana.canUndo && pair.beto.canUndo)
        // Borrar todo es de los dos, y quien lo hizo lo puede deshacer.
        pair.ana.clear()
        pair.reconnect()
        #expect(pair.beto.artwork.isEmpty)
        pair.ana.undo()
        pair.reconnect()
        #expect(pair.beto.artwork.strokes.count == 1)
    }

    @Test func whenBothMoveTheSameThingTheyEndUpEqual() {
        pair.ana.add(photo)
        pair.ana.deselect()
        pair.reconnect()
        for (pad, x) in [(pair.ana, 0.1), (pair.beto, -0.2)] {
            pad.pick(.move)
            pad.select(x: 0.5, y: 0.5)
            pad.move(x: x, y: 0)
        }
        pair.flush()
        pair.deliver()
        #expect(pair.areEqual)
        // Uno la saca mientras el otro la mueve.
        pair.ana.removeSelection()
        pair.beto.move(x: 0.05, y: 0)
        pair.beto.move(x: 0.05, y: 0)
        pair.flush()
        pair.deliver()
        #expect(pair.areEqual)
    }

    @Test func thePhoneThatWasClosedCatchesUp() throws {
        draw(on: pair.ana)
        pair.reconnect()
        let saved = try PropertyListEncoder().encode(SharedCanvas(id: UUID(), marks: pair.ana.marks))
        draw(on: pair.beto)
        pair.beto.clear()
        draw(on: pair.beto, 8)
        let back = try PropertyListDecoder().decode(SharedCanvas.self, from: saved)
        pair.connect(Sketchpad(marks: back.marks, by: UUID()))
        #expect(pair.ana.artwork.strokes.count == 1)
        pair.reconnect()
        #expect(pair.areEqual && pair.ana.artwork.strokes.map(\.points.count) == [8])
    }

    @Test func afterSendingOnlyWhatWasLeftOutStays() throws {
        let (ana, beto) = (pair.ana, pair.beto)
        draw(on: ana, 5)
        ana.add(photo)
        draw(on: beto, 6)
        pair.reconnect()
        // Beto lo manda sin llegar a recibir los dos últimos trazos de Ana.
        let sent = try Artwork(data: beto.artwork.data())
        draw(on: ana, 7)
        draw(on: ana, 8)
        let old = ana.marks
        beto.turnPage(after: beto.marks, sent: sent)
        #expect(beto.artwork.isEmpty && !beto.canUndo)
        // Mientras Ana baja el dibujo que salió, Beto ya empezó la hoja nueva.
        draw(on: beto, 9)
        pair.two.start()
        pair.two.flush()
        pair.deliver()
        ana.turnPage(after: old, sent: sent)
        #expect(ana.artwork.strokes.map(\.points.count).sorted() == [7, 8, 9] && ana.artwork.elements.count == 3)
        pair.reconnect()
        #expect(pair.areEqual && beto.artwork.elements.count == 3)
        // Si no se pudo bajar, no se pierde nada propio.
        ana.turnPage(after: ana.marks, sent: nil)
        #expect(ana.artwork.strokes.map(\.points.count).sorted() == [7, 8])
    }

    @Test func whatIsAddedToAHalfLandsOnItsSide() {
        for (half, x) in [(Artwork.Half.left, 0.25), (.right, 0.75)] {
            let pad = Sketchpad(by: UUID(), half: half)
            pad.add(photo)
            #expect(pad.artwork.elements[0].placement?.x == x)
        }
    }

    /// Los dos hacen cualquier cosa, y los mensajes se cruzan, se repiten, se desordenan y se pierden.
    @Test(arguments: 0..<60) func whateverHappensTheyEndUpEqual(seed: UInt64) {
        var dice = Dice(state: seed)
        for _ in 0..<120 {
            let pad = Bool.random(using: &dice) ? pair.ana : pair.beto
            switch Int.random(in: 0..<11, using: &dice) {
            case 0...2: draw(on: pad, Int.random(in: 1...9, using: &dice))
            case 3: pad.add(photo)
            case 4: pad.add(.text(Caption(["", "hola"].randomElement(using: &dice)!, color: "#000000")))
            case 5:
                pad.pick(.move)
                pad.select(x: 0.5, y: 0.5)
                pad.beginMoving()
                pad.move(x: .random(in: -0.1...0.1, using: &dice), y: 0)
            case 6: pad.removeSelection()
            case 7: pad.undo()
            case 8: pad.caption = "chau \(Int.random(in: 0..<100, using: &dice))"
            case 9: if Int.random(in: 0..<6, using: &dice) == 0 { pad.clear() }
            default: pad.pick(color: ["#ffffff", "#2f9be0"].randomElement(using: &dice)!)
            }
            if Bool.random(using: &dice) { pair.flush() }
            if Int.random(in: 0..<3, using: &dice) == 0 {
                let lost = Int.random(in: 0..<4, using: &dice)
                pair.toBeto = (pair.toBeto + pair.toBeto.prefix(2)).shuffled(using: &dice).dropLast(lost)
                pair.toAna = (pair.toAna + pair.toAna.prefix(2)).shuffled(using: &dice).dropLast(lost)
                pair.deliver()
            }
        }
        pair.reconnect()
        #expect(pair.areEqual)
        #expect(pair.ana.marks.map(\.version) == pair.beto.marks.map(\.version))
        pair.flush()
        #expect(pair.toAna.isEmpty && pair.toBeto.isEmpty)
    }
}

/// Azar que se puede repetir (SplitMix64).
private struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

import Foundation
import Testing

@testable import DrawingKit

@MainActor @Suite struct SketchpadTests {
    private let pad = Sketchpad()

    private func draw(_ points: [(Double, Double)] = [(0.1, 0.1), (0.2, 0.2)]) {
        pad.begin()
        for (index, point) in points.enumerated() { pad.add(.init(x: point.0, y: point.1, time: Double(index) / 100)) }
        pad.end()
    }

    private var photo: Element { .photo(Photo(image: Data(), aspect: 2, placement: Placement(size: 0.6))) }

    @Test func eachToolLeavesItsMark() {
        for tool in [Sketchpad.Tool.marker, .pencil, .highlighter, .eraser] {
            pad.pick(tool)
            draw()
        }
        #expect(pad.artwork.strokes.map(\.brush) == [.marker, .pencil, .highlighter, .eraser])
        #expect(pad.artwork.strokes.map { ($0.width * 1000).rounded() } == [40, 14, 96, 96])
        pad.undo()
        #expect(pad.artwork.strokes.count == 3)
    }

    @Test func aTapLeavesADotAndAStillFingerDoesNotRepeatIt() {
        draw([(0.5, 0.5), (0.5, 0.5), (0.5, 0.5)])
        #expect(pad.artwork.strokes.map(\.points.count) == [1])
        pad.begin()
        pad.cancel()
        pad.end()
        #expect(pad.artwork.elements.count == 1)
    }

    @Test func whatIsAddedStaysSelectedToPlaceIt() {
        draw()
        pad.add(photo)
        #expect(pad.selection == 1 && pad.tool == .move)
        pad.beginMoving()
        for _ in 0..<10 { pad.move(x: 0.01, y: -0.02) }
        pad.transform(scale: 2, angle: 0.5)
        let placed = pad.artwork.elements[1].placement!
        #expect(abs(placed.x - 0.6) < 1e-9 && abs(placed.y - 0.3) < 1e-9 && placed.size == 1.2 && placed.angle == 0.5)
        pad.undo()
        #expect(pad.artwork.elements[1].placement == Placement(size: 0.6))
        pad.undo()
        #expect(pad.artwork.elements.count == 1)
    }

    @Test func thingsDoNotGetLostNorDisappear() {
        pad.add(photo)
        for _ in 0..<100 { pad.move(x: 1, y: -1); pad.transform(scale: 0.5) }
        #expect(pad.artwork.elements[0].placement == Placement(x: 1.2, y: -0.2, size: 0.06))
        for _ in 0..<100 { pad.transform(scale: 2) }
        #expect(pad.artwork.elements[0].placement?.size == 4)
    }

    @Test func touchesTheTopmostThingEvenIfItIsTurned() {
        pad.add(photo)  // 0,6 × 0,3 en el centro
        pad.add(.sticker(Sticker([], placement: Placement(x: 0.5, y: 0.5, size: 0.2))))
        pad.select(x: 0.5, y: 0.5)
        #expect(pad.selection == 1)
        pad.select(x: 0.75, y: 0.5)
        #expect(pad.selection == 0)
        pad.select(x: 0.5, y: 0.75)
        #expect(pad.selection == nil)
        pad.select(x: 0.75, y: 0.5)
        pad.transform(angle: .pi / 2)
        pad.select(x: 0.95, y: 0.95)
        pad.select(x: 0.5, y: 0.75)
        #expect(pad.selection == 0)
    }

    @Test func anEmptyTextDisappearsWithoutMovingTheSelection() {
        pad.add(.text(Caption("", color: "#1d163d", placement: Placement(x: 0.2, y: 0.2, size: 0.1))))
        #expect(pad.caption == "")
        pad.deselect()
        #expect(pad.artwork.isEmpty && !pad.canUndo)

        pad.add(photo)
        pad.add(.text(Caption("", color: "#1d163d", placement: Placement(x: 0.2, y: 0.1, size: 0.05))))
        pad.select(x: 0.5, y: 0.5)
        #expect(pad.selection == 0 && pad.artwork.elements.count == 1)
    }

    @Test func aTextIsWrittenAndPainted() {
        pad.add(.text(Caption("", color: pad.color)))
        pad.caption = String(repeating: "hola ", count: 40)
        #expect(pad.caption?.count == 60)
        pad.pick(color: "#ffffff")
        guard case .text(let caption) = pad.artwork.elements[0] else { return #expect(Bool(false)) }
        #expect(caption.color == "#ffffff" && pad.tool == .move)
        pad.deselect()
        #expect(pad.caption == nil)
        pad.pick(color: "#2f9be0")
        #expect(pad.tool == .marker)
    }

    @Test func clearingCanBeUndone() {
        draw()
        pad.clear()
        #expect(pad.artwork.isEmpty)
        pad.undo()
        #expect(pad.artwork.strokes.count == 1)
    }
}

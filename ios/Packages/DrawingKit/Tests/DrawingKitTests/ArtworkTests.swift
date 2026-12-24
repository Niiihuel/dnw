import Foundation
import Testing

@testable import DrawingKit

private func line(_ count: Int = 5, seconds: Double = 1, brush: Stroke.Brush = .marker) -> Stroke {
    Stroke(brush: brush, color: "#e8503f", width: 0.04, points: (0..<count).map {
        let part = count > 1 ? Double($0) / Double(count - 1) : 0
        return Stroke.Point(x: part, y: 0.5, time: part * seconds)
    })
}

@Suite struct ArtworkTests {
    @Test func comesBackAsItWasDrawn() throws {
        let artwork = Artwork([
            .photo(Photo(image: Data([1, 2, 3]), aspect: 1.5, placement: Placement(size: 1))),
            .stroke(line(300, seconds: 2.5)),
            .text(Caption("te extraño ❤️", color: "#1d163d", placement: Placement(x: 0.3, y: 0.8, size: 0.1, angle: 0.2))),
            .sticker(Sticker([line()])),
            .stroke(line(brush: .eraser)),
        ])
        let back = try Artwork(data: artwork.data())
        #expect(back.elements.count == 5)
        #expect(back.elements[0] == artwork.elements[0] && back.elements[2] == artwork.elements[2])
        for (one, two) in zip(back.strokes, artwork.strokes) {
            #expect(one.brush == two.brush && one.color == two.color && one.width == two.width && one.points.count == two.points.count)
            // Menos de medio píxel en un lienzo de 4.000, y menos de 5 milésimas de segundo.
            #expect(zip(one.points, two.points).allSatisfy { abs($0.x - $1.x) < 0.0001 && abs($0.y - $1.y) < 0.0001 && abs($0.time - $1.time) < 0.005 })
        }
    }

    @Test func aMinuteOfDrawingWeighsLittle() throws {
        #expect(try Artwork([.stroke(line(120 * 60, seconds: 60))]).data().count < 45_000)
    }

    @Test func pointsOutsideTheCanvasDoNotWrapAround() throws {
        let wild = Stroke(brush: .pencil, color: "#000000", width: 0.01, points: [.init(x: -9, y: 9, time: 9999), .init(x: -0.2, y: 1.2)])
        let back = try Artwork(data: Artwork([.stroke(wild)]).data()).strokes[0].points
        #expect(back[0].x == -0.5 && back[0].y > 1.49 && back[0].time > 260)
        #expect(abs(back[1].x + 0.2) < 0.0001 && abs(back[1].y - 1.2) < 0.0001)
    }

    @Test func skipsWhatItDoesNotKnow() throws {
        var list = try PropertyListSerialization.propertyList(from: Artwork([.stroke(line()), .stroke(line(9))]).data(), format: nil) as! [String: Any]
        var elements = list["elements"] as! [Any]
        elements.insert(["hologram": ["_0": ["depth": 3]]], at: 1)
        elements.insert(["stroke": ["_0": ["brush": "watercolor", "color": "#000000", "width": 0.1, "points": Data()]]], at: 0)
        list["elements"] = elements
        let data = try PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
        #expect(try Artwork(data: data).strokes.map(\.points.count) == [5, 9])
        #expect(throws: (any Error).self) { try Artwork(data: Data("cualquier cosa".utf8)) }
    }

    @Test func twoHalvesMakeOneDrawing() throws {
        let (ana, beto) = (UUID(), UUID())
        let half = Artwork([.stroke(line()), .stroke(line(9))], left: 2)
        #expect(half.isWaiting && !Artwork([.stroke(line())]).isWaiting)
        #expect(try Artwork(data: half.data()).isWaiting)
        let whole = Artwork(left: half, by: ana, right: Artwork([.stroke(line(7))], left: 0), by: beto)
        #expect(!whole.isWaiting && (0..<3).map(whole.half) == [.left, .left, .right] && whole.authors == [ana, ana, beto])

        // Una versión más nueva puso algo que esta no conoce: cada cosa sigue siendo de quien era, y de su lado.
        var list = try PropertyListSerialization.propertyList(from: whole.data(), format: nil) as! [String: Any]
        var elements = list["elements"] as! [Any]
        elements[0] = ["hologram": ["_0": ["depth": 3]]]
        list["elements"] = elements
        let back = try Artwork(data: PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0))
        #expect(back.strokes.map(\.points.count) == [9, 7] && back.authors == [ana, beto] && back.left == 1)
    }

    @Test(arguments: [("hola", ["hola"]), ("te extraño un montón mi amor", ["te extraño un", "montón mi", "amor"]), ("  \n ", []), ("supercalifragilístico sí", ["supercalifragilístico", "sí"])])
    func splitsTextInShortLines(text: String, lines: [String]) {
        #expect(Caption(text, color: "#000000").lines == lines)
    }
}

@Suite struct ReplayTests {
    @Test func drawsInOrderAndEndsComplete() {
        let artwork = Artwork([.stroke(line(100, seconds: 1)), .sticker(Sticker([line()])), .stroke(line(100, seconds: 1))])
        let replay = Replay(artwork)
        #expect(replay.duration > 2.5 && replay.duration < 2.7)
        let at = { (time: Double) in (0..<3).map { replay.progress(of: $0, at: time) } }
        #expect(at(0) == [0, 0, 0])
        #expect(at(0.5)[0] == 0.5 && at(0.5)[1] == 0)
        #expect(at(1.2)[0] == 1 && at(1.2)[1] > 0 && at(1.2)[2] == 0)
        #expect(at(replay.duration) == [1, 1, 1])
        #expect(at(99) == [1, 1, 1])
    }

    @Test func longDrawingsGoFasterAndShortOnesAreSeen() {
        #expect(Replay(Artwork([.stroke(line(9000, seconds: 90))])).duration == 6)
        #expect(Replay(Artwork([.stroke(line(1, seconds: 0))])).duration == 1.2)
        #expect(Replay(Artwork()).duration == 1.2)
    }

    @Test func showsTheStrokeAtItsOwnPace() {
        var stroke = line(5, seconds: 1)
        #expect([0, 0.3, 0.5, 1].map(stroke.visiblePoints) == [0, 2, 3, 5])
        stroke.points = [.init(x: 0.5, y: 0.5)]
        #expect(stroke.visiblePoints(at: 0) == 0 && stroke.visiblePoints(at: 0.01) == 1)
    }
}

@Suite struct FactoryTests {
    @Test func theBuiltInOnesAreThere() {
        #expect(Sticker.builtIn.count == 8 && Artwork.faces.count == 2)
        for strokes in Sticker.builtIn.map(\.strokes) + Artwork.faces.map(\.strokes) {
            #expect(!strokes.isEmpty)
            #expect(strokes.allSatisfy { $0.points.count > 5 && $0.width > 0.01 && $0.width < 0.2 })
            #expect(strokes.flatMap(\.points).allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        }
    }

    @Test func aDrawingBecomesAStickerThatFillsItsSquare() throws {
        let corner = Stroke(brush: .marker, color: "#000000", width: 0.01, points: [.init(x: 0.8, y: 0.7), .init(x: 0.9, y: 0.75)])
        let sticker = try #require(Sticker(tracing: Artwork([.stroke(corner)])))
        let points = sticker.strokes[0].points
        #expect(abs((points[0].x + points[1].x) / 2 - 0.5) < 1e-9 && abs((points[0].y + points[1].y) / 2 - 0.5) < 1e-9)
        #expect(abs(points[1].x - points[0].x - 1 / 1.14) < 1e-9 && sticker.strokes[0].width > 0.08)
        #expect(Sticker(tracing: Artwork([.text(Caption("hola", color: "#000000"))])) == nil)
        #expect(Sticker(tracing: Artwork([.stroke(line(1))]))!.strokes[0].width < 1)
    }
}

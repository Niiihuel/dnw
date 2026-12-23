import Foundation

/// Cómo se repite un dibujo: cada trazo a su ritmo, sin las pausas del medio.
public struct Replay: Sendable {
    /// Segundos. Los dibujos largos van más rápido, para que siempre se vean hasta el final.
    public let duration: TimeInterval

    private let steps: [(start: Double, end: Double)]

    public init(_ artwork: Artwork) {
        var clock = 0.0
        steps = artwork.elements.map { element in
            let length = if case .stroke(let stroke) = element { max(0.1, stroke.points.last?.time ?? 0) } else { 0.4 }
            defer { clock += length + 0.08 }
            return (clock, clock + length)
        }
        let natural = steps.last?.end ?? 0
        duration = min(max(natural, 1.2), 6)
        speed = natural / duration
    }

    private let speed: Double

    /// Cuánto se ve de un elemento, de 0 a 1, a los tantos segundos de empezar.
    public func progress(of index: Int, at time: TimeInterval) -> Double {
        let step = steps[index]
        return min(max((time * speed - step.start) / (step.end - step.start), 0), 1)
    }
}

extension Stroke {
    /// Cuántos puntos se ven cuando pasó esta parte de su tiempo.
    func visiblePoints(at progress: Double) -> Int {
        guard progress > 0 else { return 0 }
        guard progress < 1, let end = points.last?.time, end > 0 else { return points.count }
        return points.partitionIndex { $0.time > progress * end }
    }
}

extension Array {
    /// Dónde empieza a cumplirse la condición, en una lista ordenada.
    func partitionIndex(where isAfter: (Element) -> Bool) -> Int {
        var (low, high) = (0, count)
        while low < high {
            let middle = (low + high) / 2
            if isAfter(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

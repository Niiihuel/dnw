import CoreKit
import SwiftUI

/// Los dos, el camino que los une y las mitades del corazón. Cuanto más cerca, más corto el camino; juntos, el corazón se arma.
public struct CoupleView: View, Animatable {
    /// Las medidas de cada tamaño, en puntos de su propio plano.
    public struct Layout: Sendable {
        let size: CGSize
        let center: CGPoint
        let radius: CGFloat
        /// Cuánto se aparta cada cara del centro, juntos y lo más lejos.
        let near, far: CGFloat
        /// La altura del corazón, juntos y lejos.
        let heartNear, heartFar: CGFloat
        let split, heartHalf, gap, heartSize, dot, step: CGFloat

        /// Sobre los dos cielos.
        public static let sky = Layout(
            size: CGSize(width: 390, height: 330), center: CGPoint(x: 195, y: 210), radius: 38, near: 31, far: 130,
            heartNear: 139, heartFar: 100, split: 20, heartHalf: 23, gap: 11, heartSize: 71.7, dot: 5, step: 13
        )
        /// Suelto, sobre un fondo liso.
        public static let plain = Layout(
            size: CGSize(width: 240, height: 124), center: CGPoint(x: 120, y: 86), radius: 33, near: 28, far: 104,
            heartNear: 28, heartFar: 24, split: 14, heartHalf: 20, gap: 9, heartSize: 59.4, dot: 4.5, step: 12
        )
    }

    private let me, partner: Profile?
    private let layout: Layout
    /// De 0, juntos, a 1, en la otra punta del mundo.
    private var distance: Double
    /// Cuánto se ve la otra persona: menos de 1 si todavía no entró.
    private var presence: Double

    public init(me: Profile?, partner: Profile?, distance: Double, presence: Double = 1, layout: Layout = .plain) {
        self.me = me
        self.partner = partner
        self.distance = distance
        self.presence = presence
        self.layout = layout
    }

    public nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(distance, presence) }
        set { (distance, presence) = (newValue.first, newValue.second) }
    }

    public var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / layout.size.width
            ZStack {
                half(-1, scale: scale)
                half(1, scale: scale)
            }
        }
        .aspectRatio(layout.size, contentMode: .fit)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func half(_ side: CGFloat, scale: CGFloat) -> some View {
        let isMe = side < 0
        let apart = CGFloat(distance)
        let profile = isMe ? me : partner
        let away = layout.near + apart * (layout.far - layout.near)
        let split = apart * layout.split
        let heartY = layout.heartNear + (layout.heartFar - layout.heartNear) * min(1, apart / 0.85)
        let end = layout.heartHalf + split + layout.gap
        let x = layout.center.x + side * away
        let top = layout.center.y - layout.radius - layout.dot

        // Cuando casi se tocan ya no hay camino que mostrar.
        if away > end + 2 {
            Trail(
                from: CGPoint(x: x * scale, y: top * scale), to: CGPoint(x: (layout.center.x + side * end) * scale, y: heartY * scale),
                bend: CGPoint(x: (x - side * (away - end) * 0.4) * scale, y: heartY * scale), dot: layout.dot * scale, step: layout.step * scale
            )
            .foregroundStyle(.white)
        }
        FaceView(profile, isMe: isMe)
            .frame(width: 2 * layout.radius * scale)
            .rotationEffect(.degrees(Double(-side) * 10 * pow(1 - distance, 5)))
            .opacity(isMe ? 1 : presence)
            .position(x: x * scale, y: layout.center.y * scale)
        Image(decorative: isMe ? "heartLeft" : "heartRight", bundle: .module)
            .resizable()
            .frame(width: layout.heartSize * scale, height: layout.heartSize * scale)
            .foregroundStyle(Color(hex: profile?.color ?? Palette.faces[isMe ? 0 : 1]))
            .opacity(isMe ? 1 : presence)
            .position(x: (layout.center.x + side * split) * scale, y: heartY * scale)
    }
}

/// Puntos que van de cada cara hacia el corazón.
private struct Trail: View {
    let from, to, bend: CGPoint
    let dot, step: CGFloat
    /// Las pruebas de pantalla esperan a que no se mueva nada antes de cada toque, y esto no termina nunca: pasan `-still YES`.
    private static let isStill = UserDefaults.standard.bool(forKey: "still")
    @State private var isMoving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Path { path in
            path.move(to: from)
            path.addQuadCurve(to: to, control: bend)
        }
        .stroke(style: StrokeStyle(lineWidth: dot, lineCap: .round, dash: [0.1, step], dashPhase: isMoving ? -(step + 0.1) : 0))
        .animation(reduceMotion ? nil : .linear(duration: 1.3).repeatForever(autoreverses: false), value: isMoving)
        .onAppear { isMoving = !Self.isStill }
    }
}

/// El corazón del ícono, en dos mitades que se pueden separar.
public struct HeartHalves: View, Animatable {
    private let left, right: String
    /// Cuánto se aparta cada mitad, sobre el ancho.
    private var gap = 0.0

    public init(left: String, right: String) {
        self.left = left
        self.right = right
    }

    public func split(_ amount: Double) -> HeartHalves {
        var copy = self
        copy.gap = amount
        return copy
    }

    public nonisolated var animatableData: Double {
        get { gap }
        set { gap = newValue }
    }

    public var body: some View {
        GeometryReader { proxy in
            let shift = CGFloat(gap) * proxy.size.width
            ZStack {
                Image(decorative: "heartLeft", bundle: .module).resizable().foregroundStyle(Color(hex: left)).offset(x: -shift)
                Image(decorative: "heartRight", bundle: .module).resizable().foregroundStyle(Color(hex: right)).offset(x: shift)
            }
        }
    }
}

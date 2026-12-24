import CoreKit
import DrawingKit
import SwiftUI

/// Tapa el lado de una persona hasta que estén los dos.
public struct Curtain: View {
    private let half: Artwork.Half
    private let author: Profile?
    private let isMe: Bool

    public init(_ half: Artwork.Half, author: Profile?, isMe: Bool) {
        self.half = half
        self.author = author
        self.isMe = isMe
    }

    public var body: some View {
        GeometryReader { proxy in
            // El alto es el del dibujo, y el ancho, la mitad.
            let side = proxy.size.height
            let isLeft = half == .left
            ZStack {
                Color.night
                ForEach(0..<9, id: \.self) { index in
                    let place = Self.stars[index]
                    Circle().fill(.white.opacity(0.75))
                        .frame(width: side * place.size)
                        .position(x: side * (isLeft ? place.x : 0.5 - place.x), y: side * place.y)
                }
                FaceView(author, isMe: isMe)
                    .frame(width: side * 0.2)
                    .rotationEffect(.degrees(isLeft ? 8 : -8))
                    .position(x: side * (isLeft ? 0.2 : 0.3), y: side / 2)
                Image(decorative: isLeft ? "heartLeft" : "heartRight", bundle: .module)
                    .resizable()
                    .frame(width: side * 0.3, height: side * 0.3)
                    .foregroundStyle(Color(hex: author?.color ?? Palette.faces[isMe ? 0 : 1]))
                    .position(x: isLeft ? side / 2 : 0, y: side / 2)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private static let stars: [(x: Double, y: Double, size: Double)] = [
        (0.08, 0.1, 0.012), (0.24, 0.07, 0.018), (0.4, 0.17, 0.012), (0.13, 0.26, 0.016), (0.33, 0.29, 0.01),
        (0.07, 0.72, 0.014), (0.28, 0.79, 0.012), (0.42, 0.7, 0.016), (0.17, 0.92, 0.018),
    ]
}

/// Un dibujo en mitades cuando falta una: el lado que está, tapado, y el que falta, en blanco.
public struct HalfCover: View {
    private let author: Profile?

    public init(author: Profile?) { self.author = author }

    public var body: some View {
        HStack(spacing: 0) {
            Curtain(.left, author: author, isMe: true)
            GeometryReader { proxy in
                let side = proxy.size.height
                Image(decorative: "heartRight", bundle: .module)
                    .resizable()
                    .frame(width: side * 0.3, height: side * 0.3)
                    .foregroundStyle(Color(hex: "#ddd5f4"))
                    .position(x: 0, y: side / 2)
                Image(decorative: Icon.brush.rawValue, bundle: .module)
                    .resizable()
                    .frame(width: side * 0.17, height: side * 0.17)
                    .foregroundStyle(.coral)
                    .position(x: side * 0.32, y: side / 2)
            }
            .background(.paper)
            .clipped()
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

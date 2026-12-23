import CoreKit
import SwiftUI
import WidgetKit

/// Lo que muestra el widget del último dibujo. Está acá para poder verlo también desde las pruebas.
public struct LastDrawingCard: View {
    private let image: UIImage?
    private let author: Profile?
    private let caption: Text
    private let isWide: Bool

    /// - Parameter image: sin dibujo, el texto ocupa todo el lugar.
    public init(image: UIImage?, author: Profile?, caption: Text, isWide: Bool) {
        self.image = image
        self.author = author
        self.caption = caption
        self.isWide = isWide
    }

    public var body: some View {
        if let image {
            if isWide {
                HStack(spacing: 14) {
                    Color.clear.aspectRatio(1, contentMode: .fit).overlay { drawing(image) }.clipped()
                    VStack(alignment: .leading, spacing: 6) {
                        FaceView(author, isMe: false).frame(width: 44)
                        if let author { Text(verbatim: author.name).font(.brand(.title3)) }
                        caption.font(.brand(.subheadline, weight: .bold)).opacity(0.75)
                    }
                    .foregroundStyle(.deep)
                    Spacer(minLength: 0)
                }
            } else {
                Color.clear
                    .overlay { drawing(image) }
                    .clipped()
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 6) {
                            FaceView(author, isMe: false).frame(width: 24)
                            caption.font(.brand(.caption, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(.deep)
                        // Sobre el papel no se nota; sobre una foto, deja leer.
                        .padding(4)
                        .padding(.trailing, 6)
                        .background(.paper.opacity(0.85), in: .capsule)
                        .padding(10)
                    }
            }
        } else {
            VStack(spacing: 10) {
                CoupleView(me: nil, partner: author, distance: 0.3).frame(maxWidth: 150)
                caption.font(.brand(.subheadline, weight: .bold)).multilineTextAlignment(.center).minimumScaleFactor(0.7)
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func drawing(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .widgetAccentedRenderingMode(.fullColor)
            .scaledToFill()
    }
}

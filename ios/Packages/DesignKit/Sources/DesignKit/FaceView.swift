import CoreKit
import DrawingKit
import SwiftUI

/// La cara de una persona: la que se dibujó, o una de fábrica.
public struct FaceView: View {
    private let profile: Profile?
    private let isMe: Bool

    /// - Parameter isMe: elige la cara y el color de fábrica, para que no salgan dos iguales.
    public init(_ profile: Profile?, isMe: Bool) {
        self.profile = profile
        self.isMe = isMe
    }

    public var body: some View {
        Circle()
            .fill(Color(hex: profile?.color ?? Palette.faces[isMe ? 0 : 1]))
            .overlay {
                if let image = FaceCache.image(for: profile?.face, isMe: isMe) {
                    Image(decorative: image, scale: 1).resizable()
                }
            }
            .clipShape(.circle)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// Las caras se ven en casi todas las pantallas: cada una se pinta una sola vez.
@MainActor
private enum FaceCache {
    private static let images = NSCache<NSData, CGImage>()

    static func image(for face: Data?, isMe: Bool) -> CGImage? {
        let key = (face ?? Data([isMe ? 0 : 1])) as NSData
        if let ready = images.object(forKey: key) { return ready }
        let artwork = face.flatMap { try? Artwork(data: $0) } ?? Artwork.faces[isMe ? 0 : 1]
        guard let image = Painter.image(of: artwork, pixels: 256) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }
}

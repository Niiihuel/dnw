import DrawingKit
import SwiftUI
import UIKit

extension ShapeStyle where Self == Color {
    // Cambian con el modo oscuro.
    public static var page: Color { .adaptive(light: "#ffffff", dark: "#150f2e") }
    public static var card: Color { .adaptive(light: "#f3effd", dark: "#251c4d") }
    public static var ink: Color { .adaptive(light: "#1d163d", dark: "#ffffff") }
    public static var soft: Color { .adaptive(light: "#5a5280", dark: "#bdb4e0") }
    public static var line: Color { .adaptive(light: "#ddd5f4", dark: "#3b3070") }

    // Siempre iguales.
    public static var night: Color { Color(hex: "#2b2070") }
    /// El texto suave sobre la noche.
    public static var moonlight: Color { Color(hex: "#cfc7f2") }
    /// El texto sobre coral, sol y papel, también en modo oscuro.
    public static var deep: Color { Color(hex: Painter.ink) }
    public static var paper: Color { Color(hex: Painter.paper) }
    public static var coral: Color { Color(hex: "#ff7d6e") }
    public static var coralShade: Color { Color(hex: "#cf4a3f") }
    public static var sun: Color { Color(hex: "#ffc46b") }
    public static var sunShade: Color { Color(hex: "#cf8f2c") }
}

extension Color {
    public init(hex: String) {
        let color = RGB(hex)
        self.init(.sRGB, red: color.red, green: color.green, blue: color.blue)
    }

    fileprivate static func adaptive(light: String, dark: String) -> Color {
        Color(uiColor: UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) })
    }
}

public enum Palette {
    /// Para dibujar.
    public static let inks = ["#1d163d", "#3b2a8c", "#e8503f", "#ff9f1c", "#2f9be0", "#2fa36b", "#f06aa6", "#ffffff"]
    /// Para el fondo de las caras. El primero es el de quien creó el espacio y el segundo, el de quien entró después.
    public static let faces = ["#ff7d6e", "#ffc46b", "#7fd1ae", "#8ec9f5", "#f7a8c9", "#c7b6ff"]
}

extension Font {
    /// La letra de los títulos y los botones. Se elige solo acá.
    public static func brand(_ style: Font.TextStyle, weight: Font.Weight = .heavy) -> Font {
        .system(style, design: .rounded, weight: weight)
    }
}

/// Los íconos de la app, todos con el mismo trazo.
public enum Icon: String, Sendable {
    case home, brush, couple, close, check, share, copy, trash, offline, pending
    case move, pencil, highlighter, eraser, undo, photo, text, sticker, resize
    case replay, heart, heartFill, halves
}

/// Un ícono que crece con la letra. Es decorativo: lo que se lee en voz alta es el texto que lo acompaña.
public struct IconImage: View {
    private let icon: Icon
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 26

    public init(_ icon: Icon) { self.icon = icon }

    public var body: some View {
        // Hasta cierto punto: con la letra más grande, seis íconos no entran en una fila.
        let side = min(size, 40)
        Image(decorative: icon.rawValue, bundle: .module).resizable().scaledToFit().frame(width: side, height: side)
    }
}

extension View {
    /// El recuadro donde va cada cosa.
    public func carded(padding: CGFloat = 16) -> some View {
        self.padding(padding).background(.card, in: .rect(cornerRadius: 24))
    }
}

import SwiftUI

/// Un botón con cuerpo: se hunde al tocarlo.
public struct ChunkyButtonStyle: ButtonStyle {
    public enum Look: Sendable { case coral, sun, plain }

    private let look: Look
    private let isWide: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(_ look: Look = .coral, isWide: Bool = true) {
        self.look = look
        self.isWide = isWide
    }

    public func makeBody(configuration: Configuration) -> some View {
        let isDown = configuration.isPressed
        configuration.label
            .font(.brand(.headline))
            .multilineTextAlignment(.center)
            .foregroundStyle(look == .plain ? .ink : .deep)
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: isWide ? 56 : 46)
            .background(face, in: .rect(cornerRadius: isWide ? 20 : 16))
            .background { RoundedRectangle(cornerRadius: isWide ? 20 : 16).fill(edge).offset(y: isDown ? 1 : 5) }
            .offset(y: isDown ? 4 : 0)
            .padding(.bottom, 5)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(.rect)
            .animation(.snappy(duration: 0.12), value: isDown)
            .sensoryFeedback(.impact(weight: .light), trigger: isDown) { _, now in now }
    }

    private var face: Color {
        switch look {
        case .coral: .coral
        case .sun: .sun
        case .plain: .card
        }
    }

    private var edge: Color {
        switch look {
        case .coral: .coralShade
        case .sun: .sunShade
        case .plain: .line
        }
    }
}

/// Un botón cuadrado que lleva solo un ícono.
public struct IconButtonStyle: ButtonStyle {
    private let isOn: Bool
    private let tint: Color
    @Environment(\.isEnabled) private var isEnabled

    public init(isOn: Bool = false, tint: Color = .sun) {
        self.isOn = isOn
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .foregroundStyle(isOn ? .deep : .ink)
            .frame(minWidth: 48, minHeight: 48)
            .background(isOn ? tint : .card, in: .rect(cornerRadius: 16))
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == ChunkyButtonStyle {
    public static var coral: ChunkyButtonStyle { ChunkyButtonStyle(.coral) }
    public static var sun: ChunkyButtonStyle { ChunkyButtonStyle(.sun) }
    public static var plainChunky: ChunkyButtonStyle { ChunkyButtonStyle(.plain) }
}

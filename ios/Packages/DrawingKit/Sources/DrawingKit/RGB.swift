/// Un color como se guarda en los dibujos y los perfiles: "#1d163d".
public struct RGB: Sendable {
    /// De 0 a 1.
    public let red, green, blue: Double

    /// Lo que no se entiende sale negro.
    public init(_ text: String) {
        let number = Int(text.dropFirst(), radix: 16) ?? 0
        (red, green, blue) = (Double(number >> 16 & 255) / 255, Double(number >> 8 & 255) / 255, Double(number & 255) / 255)
    }
}

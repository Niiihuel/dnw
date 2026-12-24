import CoreKit
import SwiftUI

/// Los dos cielos: a la izquierda el propio y a la derecha el de la otra persona, cada uno con la hora que es ahí.
public struct SkyHeader: View {
    public struct Side {
        let name: Text
        let profile: Profile?
        let timeZone: TimeZone

        public init(name: Text, profile: Profile?, timeZone: TimeZone) {
            self.name = name
            self.profile = profile
            self.timeZone = timeZone
        }
    }

    private let me, partner: Side
    private let date: Date
    private let distance: Double
    private let presence: Double
    /// Lo que ocupan la hora y la cámara del teléfono.
    private let topInset: CGFloat

    public init(me: Side, partner: Side, date: Date, distance: Double, presence: Double, topInset: CGFloat) {
        self.me = me
        self.partner = partner
        self.date = date
        self.distance = distance
        self.presence = presence
        self.topInset = topInset
    }

    public var body: some View {
        let (left, right) = (Sky(at: date, in: me.timeZone), Sky(at: date, in: partner.timeZone))
        ZStack(alignment: .bottom) {
            left.color
            ZStack {
                SkyArt(left: left, right: right)
                CoupleView(me: me.profile, partner: partner.profile, distance: distance, presence: presence, layout: .sky)
            }
            .aspectRatio(390 / 330, contentMode: .fill)
        }
        // Lo justo para que el corazón quede debajo de la cámara. Lo que sobra se corta arriba.
        .frame(height: 258 + topInset, alignment: .bottom)
        .clipped()
        .overlay(alignment: .top) {
            HStack(alignment: .top) {
                Clock(side: me, date: date, alignment: .leading).foregroundStyle(left.text)
                Spacer()
                Clock(side: partner, date: date, alignment: .trailing).foregroundStyle(right.text).opacity(presence)
            }
            .padding(.horizontal, 22)
            .padding(.top, topInset - 4)
            // Más grande taparía las caras. Con VoiceOver se lee igual.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }
}

private struct Clock: View {
    let side: SkyHeader.Side
    let date: Date
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            side.name.font(.brand(.subheadline, weight: .bold))
            Text(hour).font(.brand(.title2))
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    /// Ya formateada: `Text(_:format:)` usa la zona horaria de este teléfono, no la de cada lado. El "a. m." va chico.
    private var hour: AttributedString {
        var text = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: side.timeZone).attributedStyle.format(date)
        for run in text.runs where run.dateField == .amPM { text[run.range].font = .brand(.footnote) }
        return text
    }
}

/// Cómo está el cielo a una hora.
enum Sky: Equatable {
    case night, dusk, day

    init(at date: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        switch calendar.component(.hour, from: date) {
        case 8..<18: self = .day
        case 6..<8, 18..<20: self = .dusk
        default: self = .night
        }
    }

    var color: Color { Color(hex: self == .night ? "#2b2070" : self == .dusk ? "#ff7d6e" : "#8ec9f5") }
    var farHill: Color { Color(hex: self == .night ? "#221859" : self == .dusk ? "#e85f52" : "#7fd1ae") }
    var nearHill: Color { Color(hex: self == .night ? "#181043" : self == .dusk ? "#cf4a3f" : "#4fb58a") }
    var text: Color { self == .night ? .white : .deep }
}

private struct SkyArt: View {
    let left, right: Sky

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / 390
            ZStack {
                left.color
                if left == .night { layer("starsLeft", .white) }
                layer("hillLeftBack", left.farHill)
                layer("hillLeftFront", left.nearHill)
                layer("skyBorder", right.color)
                // Si los dos tienen el mismo cielo, que igual se note que son dos.
                if left == right { layer("skyBorder", .black.opacity(0.06)) }
                if right == .night {
                    layer("starsRight", .white)
                    Image(decorative: "moon", bundle: .module)
                        .resizable()
                        .frame(width: 44 * scale, height: 52 * scale)
                        .foregroundStyle(Color(hex: "#ffe9b8"))
                        .position(x: 262 * scale, y: 66 * scale)
                } else {
                    Circle().fill(.sun).frame(width: 108 * scale).position(x: 338 * scale, y: 100 * scale)
                }
                layer("hillRightBack", right.farHill)
                layer("hillRightFront", right.nearHill)
            }
        }
    }

    private func layer(_ name: String, _ color: Color) -> some View {
        Image(decorative: name, bundle: .module).resizable().foregroundStyle(color)
    }
}

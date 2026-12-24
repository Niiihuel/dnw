import Foundation

/// Un día del calendario, sin hora ni zona: el mismo para los dos aunque estén lejos.
public struct Day: Codable, Hashable, Sendable {
    public let year, month, day: Int

    public init(year: Int, month: Int, day: Int) {
        (self.year, self.month, self.day) = (year, month, day)
    }

    public init(_ date: Date, in calendar: Calendar = .current) {
        let parts = Self.gregorian(like: calendar).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    /// El mediodía de ese día: a la medianoche, en algunos países, el cambio de hora se saltea.
    public func date(in calendar: Calendar = .current) -> Date {
        Self.gregorian(like: calendar).date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    public func days(to other: Day) -> Int {
        let utc = Self.gregorian(like: Calendar(identifier: .gregorian), zone: .gmt)
        return utc.dateComponents([.day], from: date(in: utc), to: other.date(in: utc)).day!
    }

    /// Cuánto falta para el próximo aniversario. El 29 de febrero, en un año común, pasa al 1 de marzo.
    public func daysToAnniversary(from today: Day) -> Int {
        let next = [today.year, today.year + 1].lazy.map { today.days(to: Day(year: $0, month: month, day: day)) }
        return next.first { $0 >= 0 }!
    }

    private static func gregorian(like calendar: Calendar, zone: TimeZone? = nil) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = zone ?? calendar.timeZone
        return gregorian
    }
}

/// Lo que cada uno cuenta de sí. Viaja cifrado.
public struct Profile: Codable, Equatable, Sendable {
    public var name: String
    /// "#ff7d6e"
    public var color: String
    /// La cara que se dibujó, como la guarda DrawingKit. Sin eso, una de fábrica.
    public var face: Data?
    public var birthday: Day?
    /// Desde cuándo están juntos. Está confirmado cuando los dos pusieron el mismo.
    public var together: Day?
    /// Para mostrar qué hora es allá.
    public var timeZone: String

    public init(name: String, color: String, face: Data? = nil, birthday: Day? = nil, together: Day? = nil, timeZone: String = TimeZone.current.identifier) {
        self.name = name
        self.color = color
        self.face = face
        self.birthday = birthday
        self.together = together
        self.timeZone = timeZone
    }
}

public struct Person: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    /// `nil` si ya entró pero no terminó la bienvenida.
    public internal(set) var profile: Profile?

    init(id: UUID, profile: Profile? = nil) {
        self.id = id
        self.profile = profile
    }
}

public struct Drawing: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let author: UUID
    public internal(set) var sentAt: Date
    public internal(set) var loved: Bool
    /// Todavía no llegó al servidor.
    public internal(set) var isPending: Bool
}

extension UUID {
    /// En «mitad y mitad», el dibujo entero lleva el identificador de la primera mitad con un bit cambiado, y al revés. Así
    /// los dos teléfonos saben cuáles van juntos sin bajarlos y sin contarle nada más al servidor.
    public var twin: UUID {
        var bytes = uuid
        bytes.15 ^= 1
        return UUID(uuid: bytes)
    }
}

extension Date {
    /// Como los manda el servidor.
    public init(milliseconds: Int64) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
}

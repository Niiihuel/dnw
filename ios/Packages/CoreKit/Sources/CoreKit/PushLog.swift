import Foundation

/// Un aviso de prueba: cuándo salió del servidor, cuándo llegó al teléfono y cuándo lo tomó el widget.
public struct TestPush: Identifiable, Equatable, Sendable {
    public let sentAt: Date
    public let arrivedAt: Date
    public var shownAt: Date?

    public init(sentAt: Date, arrivedAt: Date, shownAt: Date? = nil) {
        self.sentAt = sentAt
        self.arrivedAt = arrivedAt
        self.shownAt = shownAt
    }

    public var id: Date { sentAt }
    public var arrivalDelay: TimeInterval { Self.delay(from: sentAt, to: arrivedAt) }
    public var widgetDelay: TimeInterval? { shownAt.map { Self.delay(from: sentAt, to: $0) } }

    /// El reloj del servidor y el del teléfono pueden diferir un poco: nunca se muestra una demora negativa.
    private static func delay(from start: Date, to end: Date) -> TimeInterval { max(0, end.timeIntervalSince(start)) }
}

extension Sequence<TestPush> {
    /// Cuántos tomó el widget en menos de cinco minutos, la vara de la prueba de dos días.
    public var shownOnTime: Int { reduce(0) { $0 + (($1.widgetDelay ?? .infinity) < 300 ? 1 : 0) } }
}

extension TimeInterval {
    /// "0,8 segundos", "2 minutos y 3 segundos".
    public func asDelay(locale: Locale = .autoupdatingCurrent) -> String {
        let duration = Duration.seconds(self)
        return self < 60
            ? duration.formatted(.units(allowed: [.seconds], width: .wide, fractionalPart: .show(length: 1)).locale(locale))
            : duration.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2).locale(locale))
    }
}

/// Registro de los avisos de prueba en el App Group.
///
/// La extensión de notificaciones anota las llegadas y el widget, sus actualizaciones. Cada dato es un archivo propio,
/// así dos procesos nunca escriben el mismo y no hace falta bloquear nada.
public struct PushLog: Sendable {
    private let directory: URL

    public init(in container: URL) {
        directory = container.appending(path: "test-pushes", directoryHint: .isDirectory)
    }

    @discardableResult
    public func arrived(sentAt: Date, now: Date = .now) throws -> TestPush {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(now, sentAt: sentAt, kind: .arrived)
        return TestPush(sentAt: sentAt, arrivedAt: now)
    }

    /// El widget acaba de actualizarse: ya muestra todo lo que había llegado.
    public func shown(now: Date = .now) throws {
        for push in try all() where push.shownAt == nil {
            try write(now, sentAt: push.sentAt, kind: .shown)
        }
    }

    /// Del más nuevo al más viejo.
    public func all() throws -> [TestPush] {
        guard FileManager.default.fileExists(atPath: directory.path()) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path())
        return names.compactMap { name in
            guard let sentAt = Self.sentAt(fromArrival: name), let arrivedAt = read(sentAt, .arrived) else { return nil }
            return TestPush(sentAt: sentAt, arrivedAt: arrivedAt, shownAt: read(sentAt, .shown))
        }
        .sorted { $0.sentAt > $1.sentAt }
    }

    // MARK: - Archivos: "<milisegundos de envío>.<qué pasó>", con la hora adentro

    private enum Kind: String { case arrived, shown }

    private func file(_ sentAt: Date, _ kind: Kind) -> URL {
        directory.appending(path: "\(sentAt.milliseconds).\(kind.rawValue)")
    }

    private func write(_ date: Date, sentAt: Date, kind: Kind) throws {
        try Data(String(date.milliseconds).utf8).write(to: file(sentAt, kind), options: .atomic)
    }

    private func read(_ sentAt: Date, _ kind: Kind) -> Date? {
        (try? String(contentsOf: file(sentAt, kind), encoding: .utf8)).flatMap(Int64.init).map(Date.init(milliseconds:))
    }

    private static func sentAt(fromArrival name: String) -> Date? {
        let parts = name.split(separator: ".")
        guard parts.count == 2, parts[1] == Kind.arrived.rawValue else { return nil }
        return Int64(parts[0]).map(Date.init(milliseconds:))
    }
}

extension Date {
    /// Como los manda el servidor.
    public init(milliseconds: Int64) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
    var milliseconds: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}

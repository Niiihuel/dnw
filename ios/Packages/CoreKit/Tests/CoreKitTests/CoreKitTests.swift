import CoreKit
import Foundation
import Testing

private let start = Date(milliseconds: 1_800_000_000_000)

/// Una carpeta nueva por prueba, en lugar del App Group.
private func container() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct PushLogTests {
    @Test func emptyBeforeTheFirstPush() throws {
        let log = PushLog(in: try container())
        #expect(try log.all().isEmpty)
        try log.shown(now: start)
        #expect(try log.all().isEmpty)
    }

    @Test func measuresArrivalAndWidget() throws {
        let log = PushLog(in: try container())
        #expect(try log.arrived(sentAt: start, now: start + 0.75).arrivalDelay == 0.75)
        #expect(try log.all().first?.widgetDelay == nil)
        try log.shown(now: start + 2.5)
        let push = try #require(try log.all().first)
        #expect(push.arrivalDelay == 0.75)
        #expect(push.widgetDelay == 2.5)
    }

    @Test func laterReloadsDoNotChangeEarlierPushes() throws {
        let log = PushLog(in: try container())
        try log.arrived(sentAt: start, now: start + 1)
        try log.shown(now: start + 2)
        try log.arrived(sentAt: start + 60, now: start + 61)
        try log.arrived(sentAt: start + 120, now: start + 121)
        try log.shown(now: start + 200)
        #expect(try log.all().map(\.sentAt) == [start + 120, start + 60, start])
        #expect(try log.all().map(\.widgetDelay) == [80, 140, 2])
    }

    @Test func anotherProcessSeesTheSameLog() throws {
        let url = try container()
        try PushLog(in: url).arrived(sentAt: start, now: start + 1)
        #expect(try PushLog(in: url).all().count == 1)
    }

    @Test func ignoresDamagedAndForeignFiles() throws {
        let url = try container()
        let log = PushLog(in: url)
        try log.arrived(sentAt: start, now: start + 1)
        for name in [".DS_Store", "x.arrived", "5.arrived", "7.shown"] {
            try Data("roto".utf8).write(to: url.appending(path: "test-pushes/\(name)"))
        }
        #expect(try log.all().map(\.sentAt) == [start])
    }

    @Test func countsWhatTheWidgetShowedOnTime() {
        let delays: [TimeInterval?] = [2, 299, 300, 4000, nil]
        let pushes = delays.map { TestPush(sentAt: start, arrivedAt: start, shownAt: $0.map { start + $0 }) }
        #expect(pushes.shownOnTime == 2)
    }

    @Test(arguments: [(0.84, "0,8 segundos"), (59.96, "60,0 segundos"), (61, "1 minuto y 1 segundo"), (7384, "2 horas y 3 minutos")])
    func writesDelaysInWords(delay: TimeInterval, text: String) {
        #expect(delay.asDelay(locale: Locale(identifier: "es_AR")) == text)
    }

    @Test func neverShowsANegativeDelay() {
        #expect(TestPush(sentAt: start, arrivedAt: start - 0.4).arrivalDelay == 0)
    }
}

@Suite struct WidgetTokenTests {
    @Test func keepsTheLastOne() throws {
        let token = WidgetToken(in: try container())
        #expect(token.load() == nil)
        try token.save(Data([0x00, 0x0f, 0xa1]))
        #expect(token.load() == "000fa1")
        try token.save(Data([0xff]))
        #expect(token.load() == "ff")
    }
}

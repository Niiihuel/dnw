import Foundation
import Testing

@testable import CoreKit

/// Dos teléfonos contra el servidor de verdad. Corre si DNW_SERVER dice dónde está: ver scripts/test-client.sh.
private let server = ProcessInfo.processInfo.environment["DNW_SERVER"].flatMap(URL.init(string:))

/// Los secretos en memoria, en lugar del llavero.
private final class Pocket: SecretStore, @unchecked Sendable {
    // Protegido por `lock`: lo usan la prueba y el motor desde hilos distintos.
    private let lock = NSLock()
    private var kept: Credentials?
    private var code: Code?

    func credentials() throws -> Credentials? { lock.withLock { kept } }
    func save(_ credentials: Credentials?) throws { lock.withLock { kept = credentials } }
    func recoveryCode() throws -> Code? { lock.withLock { code } }
    func save(recovery code: Code?) throws { lock.withLock { self.code = code } }
}

private func phone(at url: URL? = nil, secrets: any SecretStore = Pocket(), folder: URL? = nil) throws -> Phone {
    let folder = folder ?? FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    return try Phone(server: url ?? server!, secrets: secrets, container: folder.appending(path: "grupo"), caches: folder.appending(path: "cache"))
}

@MainActor @Suite(.enabled(if: server != nil), .serialized) struct ServerTests {
    private let ana = Profile(name: "Ana", color: "#ff7d6e", face: Data([1, 2, 3]), together: Day(year: 2024, month: 3, day: 15), timeZone: "Asia/Tokyo")
    private let beto = Profile(name: "Beto", color: "#ffc46b", timeZone: "America/New_York")

    private func pair(_ first: Phone, _ second: Phone) async throws -> (Space, Space) {
        let one = try await Space.create(on: first)
        try await one.save(ana, recovery: Code(.recovery))
        let two = try await Space.join(with: one.invite().code, on: second)
        try await two.save(beto)
        await one.sync()
        await two.sync()
        return (one, two)
    }

    @Test func aDrawingReachesTheOtherPhoneAndItsWidget() async throws {
        let (first, second) = (try phone(), try phone())
        let (one, two) = try await pair(first, second)
        #expect(one.partner?.profile == beto)
        #expect(two.partner?.profile == ana)
        #expect(two.me.profile == beto)

        let widget = Showcase(second)
        #expect(widget.isReady && widget.item == nil)
        #expect(widget.partner == ana)
        #expect(try await widget.refresh() == false)

        let document = Data("trazos ".utf8) + Data(repeating: 7, count: 2_000_000)
        try one.send(document: document, preview: Data("vista".utf8))
        #expect(one.drawings.first?.isPending == true)
        await one.sync()
        #expect(one.drawings.map(\.isPending) == [false])

        #expect(try await widget.refresh())
        #expect(try Data(contentsOf: #require(widget.image)) == Data("vista".utf8))
        #expect(try await widget.refresh() == false)

        await two.sync()
        let drawing = try #require(two.drawings.first)
        #expect(drawing.author == one.me.id && !drawing.isPending && !drawing.loved)
        #expect(abs(drawing.sentAt.timeIntervalSinceNow) < 60)
        #expect(try await two.document(of: drawing) == document)
        #expect(try await one.document(of: drawing) == document)

        try await two.love(drawing, true)
        await one.sync()
        #expect(one.drawings.first?.loved == true)
        #expect(try await Showcase(first).refresh() == false)
    }

    @Test func withoutAConnectionItWaitsAndArrivesOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let (secrets, second) = (Pocket(), try phone())
        let (_, two) = try await pair(phone(secrets: secrets, folder: folder), second)

        let offline = try #require(try Space(restoring: phone(at: URL(string: "http://127.0.0.1:9")!, secrets: secrets, folder: folder)))
        #expect(offline.partner?.profile == beto)
        try offline.send(document: Data("uno".utf8), preview: Data("1".utf8))
        try offline.send(document: Data("dos".utf8), preview: Data("2".utf8))
        await offline.sync()
        #expect(offline.connection == .offline)
        #expect(offline.drawings.map(\.isPending) == [true, true])
        #expect(try await offline.preview(of: offline.drawings[0]) == Data("2".utf8))

        // Se cierra la app, vuelve internet y se abre de nuevo.
        let back = try #require(try Space(restoring: phone(secrets: secrets, folder: folder)))
        #expect(back.drawings.map(\.isPending) == [true, true])
        await back.sync()
        await back.sync()
        #expect(back.connection == .online)
        #expect(back.drawings.map(\.isPending) == [false, false])
        await two.sync()
        var received: [Data] = []
        for drawing in two.drawings { received.append(try await two.document(of: drawing)) }
        #expect(received == [Data("dos".utf8), Data("uno".utf8)])
    }

    @Test func aNewPhoneEntersWithTheRecoveryCodeAndClosesTheOldOne() async throws {
        let secrets = Pocket()
        let (one, two) = try await pair(phone(secrets: secrets), phone())
        try one.send(document: Data("viejo".utf8), preview: Data("v".utf8))
        await one.sync()

        let code = try #require(try secrets.recoveryCode())
        let new = try await Space.recover(with: #require(Code(.recovery, typed: code.groups.joined(separator: "-").lowercased())), on: phone())
        await new.sync()
        #expect(new.me.profile == ana && new.partner?.profile == beto)
        #expect(try await new.document(of: #require(new.drawings.first)) == Data("viejo".utf8))
        #expect(new.recoveryCode == code)
        await one.sync()
        #expect(one.connection == .closed)

        // Beto pierde el teléfono y no tiene su código: Ana le hace uno y entra como él mismo.
        let again = try await Space.join(with: new.invite().code, on: phone())
        await again.sync()
        #expect(again.me.id == two.me.id && again.me.profile == beto)
    }

    private func until(_ isDone: () -> Bool) async throws {
        for _ in 0..<500 where !isDone() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isDone())
    }

    @Test func theLineJoinsBothPhonesAndTheCanvasIsSentOnce() async throws {
        let (one, two) = try await pair(phone(), phone())
        let (first, second) = (one.live(), two.live())
        var (toOne, toTwo): ([Data], [Data]) = ([], [])
        let running = [
            Task { await first.run(changed: { _ in }, received: { toOne.append($0) }) },
            Task { await second.run(changed: { _ in }, received: { toTwo.append($0) }) },
        ]
        defer { running.forEach { $0.cancel() } }
        try await until { first.state?.partner == true && second.state?.partner == true }
        let canvas = try #require(first.state?.canvas)
        #expect(second.state?.canvas == canvas)
        #if canImport(Darwin)
        let photo = Data(repeating: 9, count: 5_000_000)
        #else
        // La biblioteca de red de Swift en Linux pierde los mensajes grandes.
        let photo = Data(repeating: 9, count: 2_000)
        #endif
        first.send(Data("trazo".utf8))
        first.send(photo)
        second.send(Data("otro".utf8))
        try await until { toOne.count == 1 && toTwo.count == 2 }
        #expect(toOne == [Data("otro".utf8)] && toTwo == [Data("trazo".utf8), photo])

        // Los dos tocan «Enviar» casi a la vez: queda uno solo, igual en los dos teléfonos.
        try one.send(document: Data("de Ana".utf8), preview: Data("vista de Ana".utf8), id: canvas)
        try two.send(document: Data("de Beto".utf8), preview: Data("vista de Beto".utf8), id: canvas)
        await one.sync()
        await two.sync()
        await one.sync()
        #expect(one.connection == .online && two.connection == .online)
        #expect(one.drawings.map(\.id) == [canvas] && one.drawings == two.drawings && !one.drawings[0].isPending)
        #expect(try await one.document(of: one.drawings[0]) == two.document(of: two.drawings[0]))
        #expect(try await one.preview(of: one.drawings[0]) == two.preview(of: two.drawings[0]))
        try await until { first.state.map { $0.canvas != canvas } == true && first.state == second.state }

        running[0].cancel()
        try await until { first.state == nil && second.state?.partner == false }
    }

    @Test func twoHalvesEndUpAsOneDrawing() async throws {
        let (first, second) = (try phone(), try phone())
        let (one, two) = try await pair(first, second)
        try one.send(document: Data("izquierda".utf8), preview: Data("tapada".utf8))
        await one.sync()
        await two.sync()
        let half = try #require(two.drawings.first)
        #expect(two.firstHalf(of: half) == nil && half.id.twin.twin == half.id && half.id.twin != half.id)
        #expect(try await Showcase(second).refresh())

        try two.send(document: Data("las dos".utf8), preview: Data("entero".utf8), id: half.id.twin)
        // Ya antes de salir, y también en el widget de quien la completó.
        #expect(two.drawings.map(\.id) == [half.id.twin] && two.firstHalf(of: two.drawings[0])?.id == half.id)
        #expect(try Data(contentsOf: #require(Showcase(second).image)) == Data("entero".utf8))
        #expect(!Showcase(first).completesAHalf(UUID()) && Showcase(first).completesAHalf(half.id.twin))
        await two.sync()
        await one.sync()
        #expect(one.drawings == two.drawings && one.drawings.count == 1)
        #expect(one.firstHalf(of: one.drawings[0])?.author == one.me.id)
        #expect(try await one.document(of: one.drawings[0]) == Data("las dos".utf8))
        #expect(try await Showcase(first).refresh())
        #expect(try Data(contentsOf: #require(Showcase(first).image)) == Data("entero".utf8))
        #expect(try await Showcase(second).refresh() == false)
    }

    @Test func exportsEverythingAndDeletesTheAccount() async throws {
        let (secrets, first, second) = (Pocket(), try phone(), try phone())
        let (one, _) = try await pair(first, second)
        let two = try #require(try Space(restoring: second))
        try one.send(document: Data("de Ana".utf8), preview: Data("vista 1".utf8))
        await one.sync()
        try two.send(document: Data("de Beto".utf8), preview: Data("vista 2".utf8))
        await two.sync()
        await one.sync()
        #expect(try await Showcase(second).refresh())
        #expect(two.drawings.count == 2 && Showcase(second).item != nil)
        for drawing in two.drawings { _ = try await two.preview(of: drawing) }

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        var steps: [Double] = []
        try await one.export(to: folder) { steps.append($0) }
        #expect(steps == [0.5, 1])
        let names = try FileManager.default.subpathsOfDirectory(atPath: folder.path()).sorted()
        #expect(names.count == 7 && names.contains("Nosotros.json"))
        let mine = try #require(names.first { $0.hasPrefix("Dibujos/") && $0.contains(" Ana ") && $0.hasSuffix(".jpg") })
        #expect(try Data(contentsOf: folder.appending(path: mine)) == Data("vista 1".utf8))
        #expect(mine.contains(/^Dibujos\/\d{4}-\d\d-\d\d \d{6} Ana [0-9A-F]{4}\.jpg$/))
        #expect(try String(contentsOf: folder.appending(path: "Nosotros.json"), encoding: .utf8).contains("Beto"))

        // Aunque justo se esté sincronizando, no queda nada escrito.
        async let busy: Void = one.sync()
        try await one.deleteAccount()
        await busy
        #expect(first.files.read(Snapshot.self, "space.json") == nil)
        #expect(try first.secrets.credentials() == nil && first.secrets.recoveryCode() == nil)
        #expect(try Space(restoring: first) == nil && !Showcase(first).isReady)
        // Del otro lado desaparece lo de Ana y queda lo propio, y puede invitar de nuevo.
        let gone = two.drawings.filter { $0.author != two.me.id }
        await two.sync()
        #expect(two.partner == nil && two.drawings.map(\.author) == [two.me.id])
        #expect(second.files.cached(.preview, gone[0].id) == nil)
        #expect(try await Showcase(second).refresh())
        #expect(Showcase(second).item == nil && Showcase(second).image == nil)
        let three = try await Space.join(with: two.invite().code, on: phone(secrets: secrets))
        await three.sync()
        #expect(three.partner?.profile == beto && three.drawings.count == 1)
    }

    @Test func theTokenRotatesAndALostAnswerDoesNotMatter() async throws {
        let secrets = Pocket()
        let (one, _) = try await pair(phone(secrets: secrets), phone())
        var mine = try #require(try secrets.credentials())
        let old = mine.token
        mine.rotatedAt = .now - 25 * 3600
        // Como si la app se hubiera cerrado con el pedido hecho y la respuesta perdida.
        mine.nextToken = .random()
        try await API(server: server!).rotate(from: old, to: mine.nextToken!)
        try secrets.save(mine)

        let back = try #require(try Space(restoring: phone(secrets: secrets)))
        await back.sync()
        #expect(back.connection == .online)
        #expect(try secrets.credentials()?.token == mine.nextToken)
        #expect(try secrets.credentials()?.nextToken == nil)
        // El que quedó con el token viejo todavía anda un minuto: es el mismo teléfono.
        await one.sync()
        #expect(one.connection == .online)
    }

    @Test func aWrongCodeSaysSo() async throws {
        await #expect(throws: APIError.refused(status: 404, reason: "code")) { try await Space.join(with: Code(.invitation), on: phone()) }
        await #expect(throws: APIError.refused(status: 404, reason: "recovery")) { try await Space.recover(with: Code(.recovery), on: phone()) }
        await #expect(throws: APIError.unreachable) { try await Space.create(on: phone(at: URL(string: "http://127.0.0.1:9")!)) }
    }
}

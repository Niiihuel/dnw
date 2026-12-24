import CoreKit
import DesignKit
import DrawingKit
import SwiftUI
import XCTest

/// Recorre la app como la usaría una persona. A la otra la maneja esta prueba, con el mismo CoreKit que usa la app, contra el
/// servidor que levanta scripts/mac-server.sh. En el camino guarda capturas.
@MainActor
final class FirstPhaseTests: XCTestCase {
    private lazy var app = XCUIApplication()
    private let settings = ["-AppleLanguages", "(es-AR)", "-AppleLocale", "es_AR", "-still", "YES"]
    private static var stumbles = 0

    func testADrawingGoesAndAnotherComesBack() async throws {
        app.launchArguments = settings
        app.launch()

        // Ana crea el espacio.
        appears(app.buttons["Crear nuestro espacio"], within: 60)
        try await Task.sleep(for: .seconds(2))  // el corazón se une
        capture("01-bienvenida")
        app.buttons["Crear nuestro espacio"].tap()
        let name = app.textFields["nombre"]
        appears(name)
        name.tap()
        name.typeText("Ana")
        capture("02-nombre")
        app.buttons["Seguir"].tap()

        let face = canvas("Lienzo para dibujar tu cara")
        dot(face, 0.38, 0.42)
        dot(face, 0.62, 0.42)
        drag(face, (0.35, 0.62), (0.65, 0.62))
        drag(face, (0.2, 0.3), (0.8, 0.25))
        capture("03-dibujate")
        app.buttons["Seguir"].tap()
        tap("Poner la fecha")
        capture("04-juntos")
        app.buttons["Seguir"].tap()
        appears(app.buttons["Ya la guardé"], within: 10)
        capture("05-llave")
        app.buttons["Ya la guardé"].tap()
        appears(app.buttons["Ahora no"])
        capture("06-avisos")
        app.buttons["Ahora no"].tap()

        // Beto entra con el código que se ve en la pantalla.
        let shown = app.descendants(matching: .any)["código"]
        appears(shown)
        capture("07-codigo")
        let code = try XCTUnwrap(Code(.invitation, typed: shown.label), "No se entiende el código: \(shown.label)")
        let phone = try partnerPhone()
        let beto = try await Space.join(with: code, on: phone)
        let betoFace = try Artwork.faces[1].data()
        try await beto.save(Profile(name: "Beto", color: "#ffc46b", face: betoFace, birthday: Day(year: 1999, month: 3, day: 1), timeZone: "Asia/Tokyo"))
        appears(app.staticTexts["Ya están los dos"], within: 20)
        try await Task.sleep(for: .seconds(2))
        capture("08-ya-estan")
        tap("Empezar")
        appears(app.staticTexts["Todavía no hay dibujos"], within: 20)
        capture("09-inicio-vacio")

        // Ana dibuja y lo manda.
        app.buttons["Dibujar"].firstMatch.tap()
        let paper = canvas("Lienzo para dibujar")
        drag(paper, (0.15, 0.2), (0.45, 0.35))
        drag(paper, (0.45, 0.35), (0.2, 0.5))
        tap("Color 5")
        tap("Resaltador")
        drag(paper, (0.1, 0.8), (0.9, 0.8))
        tap("Goma")
        drag(paper, (0.5, 0.7), (0.5, 0.95))
        tap("Agregar un sticker")
        tap("Sticker 2")
        capture("10-sticker")
        tap("Agregar un texto")
        app.textFields["texto"].typeText("hola\n")
        try await Task.sleep(for: .seconds(1))
        capture("11-dibujo")
        tap("Enviar")
        appears(app.buttons["Ver cómo se dibujó"], within: 20)
        try await Task.sleep(for: .seconds(2))
        capture("12-mandado")

        // Beto lo recibe entero, y su widget lo muestra.
        try await wait("el dibujo no llegó") { await beto.sync(); return beto.drawings.first?.isPending == false }
        let received = try await Artwork(data: beto.document(of: beto.drawings[0]))
        XCTAssertEqual(received.strokes.map(\.brush), [.marker, .marker, .highlighter, .eraser])
        XCTAssertEqual(received.elements.count, 6)
        let widget = Showcase(phone)
        _ = try await widget.refresh()
        XCTAssertEqual(widget.item?.drawing, beto.drawings[0].id)
        XCTAssertEqual(widget.partner?.name, "Ana")
        try renderWidgets(of: widget)

        // Beto contesta con otro.
        let answer = Artwork([.sticker(Sticker(Sticker.builtIn[0].strokes, placement: Placement(size: 0.7))), .stroke(Artwork.faces[1].strokes[2])])
        try beto.send(document: answer.data(), preview: XCTUnwrap(Painter.preview(of: answer)))
        await beto.sync()
        XCUIDevice.shared.press(.home)
        app.activate()
        appears(app.buttons["Me gusta"])
        try await Task.sleep(for: .seconds(2))
        capture("13-inicio")
        app.buttons["Me gusta"].tap()
        try await wait("el me gusta no llegó") { await beto.sync(); return beto.drawings.first?.loved == true }
        app.buttons["Ver cómo se dibujó"].tap()
        try await Task.sleep(for: .seconds(0.9))
        capture("14-repeticion")
        app.swipeUp()
        capture("15-album")
        app.buttons["Nosotros"].tap()
        capture("16-nosotros")
        app.buttons["Inicio"].tap()
        try await drawTogether(with: beto)
        try await answerAHalf(of: beto)
        try await startAHalf(for: beto)

        placeWidget()

        // Al volver a abrirla sigue adentro: la sesión quedó en el llavero. De paso, oscura y con la letra más grande.
        app.terminate()
        XCUIDevice.shared.appearance = .dark
        app.launch()
        appears(app.buttons["Me gusta"])
        try await Task.sleep(for: .seconds(2))
        capture("18-inicio-oscuro")
        app.buttons["Dibujar"].firstMatch.tap()
        _ = canvas("Lienzo para dibujar")
        capture("19-dibujar-oscuro")
        app.terminate()
        app.launchArguments = settings + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        appears(app.buttons["Nosotros"])
        try await Task.sleep(for: .seconds(2))
        capture("20-inicio-letra-grande")
        app.buttons["Dibujar"].firstMatch.tap()
        _ = canvas("Lienzo para dibujar")
        capture("21-dibujar-letra-grande")
        XCUIDevice.shared.appearance = .light

        // Se lleva una copia de todo y borra su cuenta. A Beto le queda lo suyo.
        app.terminate()
        app.launchArguments = settings
        app.launch()
        tap("Nosotros")
        let copy = app.buttons["Preparar la copia"]
        reach(copy)
        capture("22-privacidad")
        copy.tap()
        appears(app.buttons["Guardar la copia"])
        reach(app.buttons["Borrar todo lo mío"])
        capture("23-copia-y-borrar")
        app.buttons["Borrar todo lo mío"].tap()
        tap("Borrar para siempre")
        appears(app.buttons["Crear nuestro espacio"], within: 20)
        await beto.sync()
        XCTAssertNil(beto.partner)
        XCTAssertFalse(beto.drawings.isEmpty)
        XCTAssertTrue(beto.drawings.allSatisfy { $0.author == beto.me.id })
    }

    /// Los dos en la misma hoja, a la vez.
    private func drawTogether(with beto: Space) async throws {
        reach(app.buttons["Dibujar juntos"])
        capture("27-de-a-dos")
        app.buttons["Dibujar juntos"].tap()
        let paper = canvas("Lienzo para dibujar")
        appears(app.staticTexts["Esperando a Beto. Le mandamos un aviso."], within: 15)
        capture("28-juntos-esperando")

        let line = beto.live()
        let pad = Sketchpad(marks: [], by: beto.me.id)
        let live = LiveDrawing(pad) { line.send($0) }
        let running = Task { await line.run(changed: { _ in live.start() }, received: { live.receive($0) }) }
        defer { running.cancel() }
        try await wait("Beto no se conecta") { line.state?.partner == true }
        appears(app.staticTexts["Beto está acá."], within: 15)
        pad.add(.sticker(Sticker(Sticker.builtIn[0].strokes, placement: Placement(x: 0.7, y: 0.35, size: 0.4))))
        live.flush()
        drag(paper, (0.1, 0.75), (0.6, 0.6))
        try await wait("el trazo de Ana no llegó") { pad.artwork.strokes.count == 1 }
        capture("29-juntos")

        // Beto la manda: para los dos empieza una hoja nueva, y el dibujo queda en el álbum.
        let sent = pad.artwork
        try beto.send(document: sent.data(), preview: XCTUnwrap(Painter.preview(of: sent)), id: XCTUnwrap(line.state).canvas)
        await beto.sync()
        appears(app.staticTexts["Beto la mandó al álbum. Esta es una hoja nueva."], within: 15)
        capture("30-hoja-nueva")
        tap("Cerrar")
        appears(app.descendants(matching: .any)["Dibujo de los dos"].firstMatch, within: 15)
    }

    /// Beto hizo su mitad. Ana hace la otra sin verla, y al mandarla la destapa.
    private func answerAHalf(of beto: Space) async throws {
        let pad = Sketchpad(by: beto.me.id, half: .left)
        pad.add(.sticker(Sticker(Sticker.builtIn[1].strokes, placement: Placement(size: 0.42))))
        let cover = ImageRenderer(content: HalfCover(author: beto.me.profile).frame(width: 390, height: 390))
        try beto.send(document: pad.artwork.data(), preview: XCTUnwrap(cover.uiImage?.jpegData(compressionQuality: 0.85)))
        await beto.sync()
        XCUIDevice.shared.press(.home)
        app.activate()
        appears(app.buttons["Hacer mi mitad"])
        try await Task.sleep(for: .seconds(2))
        capture("31-falta-mi-mitad")
        app.buttons["Hacer mi mitad"].tap()
        drag(canvas("Lienzo para dibujar"), (0.9, 0.3), (0.2, 0.3))
        capture("32-mi-mitad")
        tap("Enviar")
        let uncover = app.buttons["Destapar la mitad de Beto"]
        appears(uncover, within: 20)
        capture("33-tapada")
        uncover.tap()
        leaves(uncover, within: 5)
        try await Task.sleep(for: .seconds(1.5))
        capture("34-destapada")
        try await wait("el dibujo entero no llegó") { await beto.sync(); return beto.drawings.first?.author != beto.me.id }
        let whole = try await Artwork(data: beto.document(of: beto.drawings[0]))
        XCTAssertEqual(Set(whole.authors).count, 2)
        XCTAssertFalse(whole.isWaiting)
    }

    /// Ana empieza uno en mitades y Beto lo completa.
    private func startAHalf(for beto: Space) async throws {
        let before = beto.drawings.count
        reach(app.buttons["Mitad y mitad"])
        app.buttons["Mitad y mitad"].tap()
        drag(canvas("Lienzo para dibujar"), (0.1, 0.5), (0.8, 0.6))
        capture("35-empiezo-yo")
        tap("Enviar")
        try await wait("la mitad no llegó") { await beto.sync(); return beto.drawings.count > before }
        let first = beto.drawings[0]
        let left = try await Artwork(data: beto.document(of: first))
        XCTAssertTrue(left.isWaiting)

        let pad = Sketchpad(by: beto.me.id, half: .right)
        pad.add(.sticker(Sticker(Sticker.builtIn[2].strokes, placement: Placement(size: 0.42))))
        let whole = Artwork(left: left, by: first.author, right: pad.artwork, by: beto.me.id)
        try beto.send(document: whole.data(), preview: XCTUnwrap(Painter.preview(of: whole)), id: first.id.twin)
        await beto.sync()
        XCUIDevice.shared.press(.home)
        app.activate()
        tap("Destapar la mitad de Beto")
        try await Task.sleep(for: .seconds(1.5))
        capture("36-entera")
    }

    /// Con la cara de mentira del simulador, que scripts/simulator.sh deja registrada.
    func testTheLockOpensWithAFace() async throws {
        app.launchArguments = settings + ["-\(Privacy.locksKey)", "YES"]
        app.launch()
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 8) {
            capture("24-permiso-face-id")
            permission.buttons.allElementsBoundByIndex.last?.tap()
        }
        let unlock = app.buttons["Desbloquear"]
        appears(unlock, within: 10)
        capture("25-bloqueada")
        showFace()
        leaves(unlock, within: 10)
        capture("26-desbloqueada")
        XCUIDevice.shared.press(.home)
        app.activate()
        appears(unlock, within: 10)
        showFace()
        leaves(unlock, within: 10)
    }

    private func showFace() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName("com.apple.BiometricKit_Sim.pearl.match" as CFString), nil, nil, true)
    }

    // MARK: La otra persona

    private func partnerPhone() throws -> Phone {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        return try Phone(server: XCTUnwrap(URL(string: "http://localhost:3000")), secrets: Pocket(), container: folder.appending(path: "grupo"), caches: folder.appending(path: "cache"))
    }

    private func wait(_ problem: String, until isDone: () async -> Bool) async throws {
        for _ in 0..<30 {
            if await isDone() { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        stumble(problem)
    }

    // MARK: Manos

    private func appears(_ element: XCUIElement, within seconds: TimeInterval = 30) {
        if !element.waitForExistence(timeout: seconds) { stumble("No aparece \(element)") }
    }

    private func leaves(_ element: XCUIElement, within seconds: TimeInterval) {
        if !element.waitForNonExistence(timeout: seconds) { stumble("Sigue estando \(element)") }
    }

    /// Conseguir una Mac tarda: un tropiezo no corta el recorrido, y de cada uno queda qué había en la pantalla.
    private func stumble(_ problem: String) {
        Self.stumbles += 1
        capture("fallo-\(Self.stumbles)")
        save(Data("\(problem)\n\(app.debugDescription)".utf8), "fallo-\(Self.stumbles).txt")
        XCTFail(problem)
    }

    private func tap(_ label: String) {
        let button = app.buttons[label].firstMatch
        appears(button, within: 15)
        button.tap()
    }

    /// Baja por la pantalla hasta que se pueda tocar.
    private func reach(_ element: XCUIElement) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        if !element.isHittable { stumble("No se llega a \(element)") }
    }

    private func canvas(_ label: String) -> XCUIElement {
        let canvas = app.descendants(matching: .any)[label].firstMatch
        appears(canvas, within: 15)
        return canvas
    }

    private func drag(_ canvas: XCUIElement, _ from: (Double, Double), _ to: (Double, Double)) {
        canvas.coordinate(withNormalizedOffset: CGVector(dx: from.0, dy: from.1))
            .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: to.0, dy: to.1)))
    }

    private func dot(_ canvas: XCUIElement, _ x: Double, _ y: Double) {
        canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    // MARK: Capturas

    private func capture(_ name: String) { save(XCUIScreen.main.screenshot().pngRepresentation, "\(name).png") }

    private func save(_ data: Data, _ file: String) {
        guard let folder = ProcessInfo.processInfo.environment["CAPTURAS"] else { return }
        try? data.write(to: URL(filePath: folder).appending(path: file))
    }

    /// Los tres tamaños, como los pinta la extensión.
    private func renderWidgets(of widget: Showcase) throws {
        let image = try UIImage(data: Data(contentsOf: XCTUnwrap(widget.image)))
        for (name, size) in [("chico", CGSize(width: 170, height: 170)), ("mediano", CGSize(width: 364, height: 170)), ("grande", CGSize(width: 364, height: 382))] {
            for (kind, image) in [("dibujo", image), ("vacio", nil)] {
                let card = LastDrawingCard(
                    image: image, author: widget.partner, caption: image == nil ? Text("Acá va a aparecer lo que te dibuje Ana") : Text("hace 5 minutos"), isWide: name == "mediano"
                )
                .frame(width: size.width, height: size.height)
                .background(image == nil ? Color.night : Color.paper, in: .rect(cornerRadius: 24))
                let renderer = ImageRenderer(content: card)
                renderer.scale = 2
                if let png = renderer.uiImage?.pngData() { save(png, "widget-\(name)-\(kind).png") }
            }
        }
    }

    /// Pone el widget en la pantalla de inicio del simulador. Los menús son de iOS y cambian: si no los encuentra, no falla.
    private func placeWidget() {
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2.5)
        guard home.buttons["Edit"].waitForExistence(timeout: 5) else { return capture("17-widget-no-edit") }
        home.buttons["Edit"].tap()
        guard home.buttons["Add Widget"].waitForExistence(timeout: 5) else { return capture("17-widget-no-add") }
        home.buttons["Add Widget"].tap()
        let search = home.searchFields.firstMatch
        guard search.waitForExistence(timeout: 10) else { return capture("17-widget-no-search") }
        search.tap()
        search.typeText("dnw")
        let result = home.collectionViews.cells.matching(NSPredicate(format: "label CONTAINS 'dnw'")).firstMatch
        guard result.waitForExistence(timeout: 10) else { return capture("17-widget-no-result") }
        result.tap()
        let add = home.buttons.matching(NSPredicate(format: "label ENDSWITH 'Add Widget'")).firstMatch
        guard add.waitForExistence(timeout: 10) else { return capture("17-widget-no-button") }
        capture("17-widget-galeria")
        add.tap()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 6)
        capture("17-widget-puesto")
    }
}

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

import CoreKit
import DesignKit
import DrawingKit
import SwiftUI
import XCTest

/// Recorre la app como la usaría una persona. A la otra la maneja esta prueba, con el mismo CoreKit que usa la app, contra el
/// servidor que levanta scripts/mac-server.sh. En el camino guarda capturas.
/// Van en orden alfabético y comparten el espacio que arma la primera.
@MainActor
final class FirstPhaseTests: XCTestCase {
    private lazy var app = XCUIApplication()
    private let settings = ["-AppleLanguages", "(es-AR)", "-AppleLocale", "es_AR", "-still", "YES"]
    private static var partner: Space?
    private static var stumbles = 0
    private static var remarks: [String] = []

    func testADrawingGoesAndAnotherComesBack() async throws {
        app.launchArguments = settings
        app.launch()

        // Ana crea el espacio.
        appears(app.buttons["Crear nuestro espacio"], within: 60)
        try await Task.sleep(for: .seconds(2))  // el corazón se une
        inspect("01-bienvenida")
        tap("Crear nuestro espacio")
        let name = app.textFields["nombre"]
        if appears(name) {
            name.tap()
            name.typeText("Ana")
        }
        capture("02-nombre")
        tap("Seguir")

        let face = canvas("Lienzo para dibujar tu cara")
        dot(face, 0.38, 0.42)
        dot(face, 0.62, 0.42)
        drag(face, (0.35, 0.62), (0.65, 0.62))
        drag(face, (0.2, 0.3), (0.8, 0.25))
        inspect("03-dibujate")
        tap("Seguir")
        tap("Poner la fecha")
        capture("04-juntos")
        tap("Seguir")
        appears(app.buttons["Ya la guardé"], within: 10)
        inspect("05-llave")
        tap("Ya la guardé")
        appears(app.buttons["Ahora no"])
        capture("06-avisos")
        tap("Ahora no")

        // Beto entra con el código que se ve en la pantalla.
        let shown = app.descendants(matching: .any)["código"]
        guard appears(shown) else { return }
        inspect("07-codigo")
        let code = try XCTUnwrap(Code(.invitation, typed: shown.label), "No se entiende el código: \(shown.label)")
        let phone = try partnerPhone()
        let beto = try await Space.join(with: code, on: phone)
        Self.partner = beto
        let betoFace = try Artwork.faces[1].data()
        try await beto.save(Profile(name: "Beto", color: "#ffc46b", face: betoFace, birthday: Day(year: 1999, month: 3, day: 1), timeZone: "Asia/Tokyo"))
        appears(app.staticTexts["Ya están los dos"], within: 20)
        try await Task.sleep(for: .seconds(2))
        capture("08-ya-estan")
        tap("Empezar")
        appears(app.staticTexts["Todavía no hay dibujos"], within: 20)
        capture("09-inicio-vacio")

        // Ana dibuja y lo manda.
        tap("Dibujar")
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
        let text = app.textFields["texto"]
        if appears(text, within: 10) {
            // El teclado tiene que aparecer solo.
            if !appears(app.keyboards.firstMatch, within: 5) { text.tap() }
            text.typeText("hola\n")
        }
        try await Task.sleep(for: .seconds(1))
        inspect("11-dibujo")
        tap("Enviar")
        appears(app.buttons["Ver cómo se dibujó"], within: 20)
        try await Task.sleep(for: .seconds(2))
        capture("12-mandado")

        // Beto lo recibe entero, y su widget lo muestra.
        try await wait("el dibujo no llegó") { await beto.sync(); return beto.drawings.first?.isPending == false }
        let arrived = try XCTUnwrap(beto.drawings.first)
        let received = try await Artwork(data: beto.document(of: arrived))
        XCTAssertEqual(received.strokes.map(\.brush), [.marker, .marker, .highlighter, .eraser])
        XCTAssertEqual(received.elements.count, 6)
        let widget = Showcase(phone)
        _ = try await widget.refresh()
        XCTAssertEqual(widget.item?.drawing, arrived.id)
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
        inspect("13-inicio")
        try checkTheirClock()
        tap("Me gusta")
        try await wait("el me gusta no llegó") { await beto.sync(); return beto.drawings.first?.loved == true }
        tap("Ver cómo se dibujó")
        try await Task.sleep(for: .seconds(0.9))
        capture("14-repeticion")
        app.swipeUp()
        capture("15-album")
        tap("Nosotros")
        inspect("16-nosotros")
        tap("Inicio")
        try await drawTogether(with: beto)
        try await answerAHalf(of: beto)
        try await startAHalf(for: beto)

        // Al volver a abrirla sigue adentro: la sesión quedó en el llavero. De paso, oscura y con la letra más grande.
        app.terminate()
        XCUIDevice.shared.appearance = .dark
        app.launch()
        appears(app.buttons["Me gusta"])
        try await Task.sleep(for: .seconds(2))
        inspect("18-inicio-oscuro")
        tap("Dibujar")
        _ = canvas("Lienzo para dibujar")
        capture("19-dibujar-oscuro")
        app.terminate()
        app.launchArguments = settings + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        appears(app.buttons["Nosotros"])
        try await Task.sleep(for: .seconds(2))
        inspect("20-inicio-letra-grande")
        tap("Dibujar")
        _ = canvas("Lienzo para dibujar")
        capture("21-dibujar-letra-grande")
        XCUIDevice.shared.appearance = .light
        app.terminate()
    }

    /// Se lleva una copia de todo y borra su cuenta. A la otra persona le queda lo suyo.
    func testYourDataLeavesWithYou() async throws {
        app.launchArguments = settings
        app.launch()
        tap("Nosotros")
        reach(app.buttons["Preparar la copia"])
        capture("22-privacidad")
        tap("Preparar la copia")
        appears(app.buttons["Guardar la copia"])
        reach(app.buttons["Borrar todo lo mío"])
        capture("23-copia-y-borrar")
        tap("Borrar todo lo mío")
        tap("Borrar para siempre")
        appears(app.buttons["Crear nuestro espacio"], within: 20)
        guard let beto = Self.partner else { return }
        await beto.sync()
        XCTAssertNil(beto.partner)
        XCTAssertFalse(beto.drawings.isEmpty)
        XCTAssertTrue(beto.drawings.allSatisfy { $0.author == beto.me.id })
    }

    /// Los dos en la misma hoja, a la vez.
    private func drawTogether(with beto: Space) async throws {
        reach(app.buttons["Dibujar juntos"])
        capture("27-de-a-dos")
        tap("Dibujar juntos")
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
        tap("Hacer mi mitad")
        drag(canvas("Lienzo para dibujar"), (0.9, 0.3), (0.2, 0.3))
        capture("32-mi-mitad")
        tap("Enviar")
        let uncover = app.buttons["Destapar la mitad de Beto"]
        appears(uncover, within: 20)
        capture("33-tapada")
        tap("Destapar la mitad de Beto")
        leaves(uncover, within: 5)
        try await Task.sleep(for: .seconds(1.5))
        capture("34-destapada")
        try await wait("el dibujo entero no llegó") { await beto.sync(); return beto.drawings.first?.author != beto.me.id }
        let whole = try await Artwork(data: beto.document(of: XCTUnwrap(beto.drawings.first)))
        XCTAssertEqual(Set(whole.authors).count, 2)
        XCTAssertFalse(whole.isWaiting)
    }

    /// Ana empieza uno en mitades y Beto lo completa.
    private func startAHalf(for beto: Space) async throws {
        let before = beto.drawings.count
        reach(app.buttons["Mitad y mitad"])
        tap("Mitad y mitad")
        drag(canvas("Lienzo para dibujar"), (0.1, 0.5), (0.8, 0.6))
        capture("35-empiezo-yo")
        tap("Enviar")
        try await wait("la mitad no llegó") { await beto.sync(); return beto.drawings.count > before }
        let first = try XCTUnwrap(beto.drawings.first)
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
        inspect("25-bloqueada")
        try await Task.sleep(for: .seconds(2))  // que el pedido llegue a salir
        showFace()
        leaves(unlock, within: 10)
        capture("26-desbloqueada")
        XCUIDevice.shared.press(.home)
        app.activate()
        appears(unlock, within: 10)
        try await Task.sleep(for: .seconds(2))  // que el pedido llegue a salir
        showFace()
        leaves(unlock, within: 10)
    }

    /// Lo que se ve sin abrir la app.
    func testTheWidgetGoesOnTheHomeScreen() async throws { placeWidget() }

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

    @discardableResult
    private func appears(_ element: XCUIElement, within seconds: TimeInterval = 30) -> Bool {
        if element.waitForExistence(timeout: seconds) { return true }
        stumble("No aparece \(element)")
        return false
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

    /// Tocar algo que no está corta la prueba entera: primero se mira.
    private func tap(_ label: String) {
        let button = app.buttons[label].firstMatch
        if appears(button, within: 15) { button.tap() }
    }

    /// Baja por la pantalla hasta que se pueda tocar.
    private func reach(_ element: XCUIElement) {
        for _ in 0..<8 where !isInSight(element) { app.swipeUp() }
        if !isInSight(element) { stumble("No se llega a \(element)") }
    }

    /// Por encima de la barra de abajo: tapado por ella, iOS igual dice que se puede tocar.
    private func isInSight(_ element: XCUIElement) -> Bool {
        element.exists && element.isHittable && element.frame.maxY < app.frame.maxY - 110
    }

    private func canvas(_ label: String) -> XCUIElement {
        let canvas = app.descendants(matching: .any)[label].firstMatch
        appears(canvas, within: 15)
        return canvas
    }

    private func drag(_ canvas: XCUIElement, _ from: (Double, Double), _ to: (Double, Double)) {
        guard canvas.exists else { return }
        canvas.coordinate(withNormalizedOffset: CGVector(dx: from.0, dy: from.1))
            .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: to.0, dy: to.1)))
    }

    private func dot(_ canvas: XCUIElement, _ x: Double, _ y: Double) {
        if canvas.exists { canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap() }
    }

    // MARK: Capturas

    private func capture(_ name: String) { save(XCUIScreen.main.screenshot().pngRepresentation, "\(name).png") }

    /// La captura, y la revisión de accesibilidad de Apple: nombres, contraste, tamaños y textos cortados. Queda anotada.
    private func inspect(_ name: String) {
        capture(name)
        do {
            try app.performAccessibilityAudit { issue in
                Self.remarks.append("\(name) · \(issue.compactDescription) · \(issue.element?.description ?? "sin elemento") · \(issue.detailedDescription)")
                return true
            }
        } catch { Self.remarks.append("\(name) · no se pudo revisar: \(error)") }
        save(Data(Self.remarks.joined(separator: "\n").utf8), "accesibilidad.txt")
    }

    /// Beto está en Tokio: su lado del cielo dice la hora de allá.
    private func checkTheirClock() throws {
        let style = try Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale(identifier: "es_AR"), timeZone: XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")))
        let clock = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Beto, '")).firstMatch
        guard appears(clock, within: 10) else { return }
        let shown = clock.label
        // Pudo cambiar el minuto entre que se mostró y que se mira.
        XCTAssertTrue([0, -60].contains { shown.hasSuffix(Date.now.addingTimeInterval($0).formatted(style)) }, "Su reloj dice \(shown)")
    }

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

import XCTest

/// UI tests del formulario por tipo de calendario (change `calendario-formulario-ios`, fase 3).
///
/// Contra el stack LOCAL (127.0.0.1) con la cuenta demo, igual que `ControlAppAuditTests`. A
/// diferencia de la auditoría, localiza los controles por los `accessibilityIdentifier` de T31/T37
/// en vez de por el texto visible. Cada test crea datos con sufijo único y los borra al final
/// (A13: nada en producción).
///
/// Precondición de ejecución: contenedor de la app limpio (`xcrun simctl uninstall booted
/// com.dld.homita.control.ios` antes de la corrida). `-uiTestingResetSession` solo cierra la
/// sesión del Keychain; el «último calendario usado» (`LastCalendarStore`, UserDefaults)
/// persiste entre instalaciones: si una corrida anterior guardó en «Cumpleaños», «Nuevo
/// evento» abre directamente la variante cumpleaños (sin fila Calendario) y no hay camino de
/// vuelta a General en el formulario. Con contenedor limpio el orden alfabético
/// (test01 → test02 → test03) mantiene el estado consistente: test01 corre antes de que
/// test02 fije el último calendario en «Cumpleaños».
final class CalendarTypesUITests: XCTestCase {
    private var app: XCUIApplication!

    private let demoEmail = "demo@homita.example"
    private let demoPassword = "demo1234"

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-uiTestingResetSession"]
        app.launch()
    }

    // MARK: - Helpers

    /// Adjunta una captura con nombre estable (para extraerla del `.xcresult` con `xcresulttool`).
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Elemento por `accessibilityIdentifier` (cualquier tipo de control).
    private func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Campo de texto por `accessibilityIdentifier`.
    private func field(_ id: String) -> XCUIElement {
        app.textFields[id].firstMatch
    }

    /// Toca el primer control visible con ese texto (botón, barra de navegación, celda o texto).
    /// Si el control existe pero está fuera del viewport (p. ej. «Nuevo evento» al final de la
    /// lista del día), desplaza el scroll hasta que sea hittable antes de pulsar.
    @discardableResult
    private func tap(_ label: String, timeout: TimeInterval = 8, required: Bool = true) -> Bool {
        let candidates: [XCUIElement] = [
            app.buttons[label].firstMatch,
            app.navigationBars.buttons[label].firstMatch,
            app.cells.buttons[label].firstMatch,
            app.staticTexts[label].firstMatch,
            app.tabBars.buttons[label].firstMatch,
        ]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let hit = candidates.first(where: { $0.exists && $0.isHittable }) {
                hit.tap()
                return true
            }
            // Existe pero no hittable: hacer scroll (acotado por el timeout) hasta verlo.
            if candidates.contains(where: { $0.exists }) {
                app.swipeUp()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        if required { XCTFail("No encontré el control «\(label)»") }
        return false
    }

    /// Toca el botón con ese texto que esté actualmente hittable (sirve para desambiguar el botón
    /// del formulario del de confirmación de una alerta con el mismo texto). Si el botón existe
    /// pero está fuera del viewport (p. ej. «Eliminar evento» al final del formulario), desplaza
    /// el scroll hasta que sea hittable.
    @discardableResult
    private func tapHittableButton(_ label: String, timeout: TimeInterval = 6) -> Bool {
        let buttons = app.buttons.matching(NSPredicate(format: "label == %@", label))
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for button in buttons.allElementsBoundByIndex where button.exists && button.isHittable {
                button.tap()
                return true
            }
            // Existe pero no hittable: hacer scroll (acotado por el timeout) hasta verlo.
            if buttons.firstMatch.exists {
                app.swipeUp()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        return false
    }

    /// Entra con la cuenta demo local si aún no hay sesión; espera a que aparezcan las pestañas.
    private func ensureLoggedIn() {
        if app.tabBars.buttons["Inicio"].waitForExistence(timeout: 3) { return }
        tap("Iniciar sesión")
        let email = app.textFields["Email"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 8), "No aparece el campo Email")
        email.tap()
        email.typeText(demoEmail)
        let password = app.secureTextFields["Contraseña"].firstMatch
        password.tap()
        password.typeText(demoPassword)
        tap("Iniciar sesión")
        XCTAssertTrue(app.tabBars.buttons["Inicio"].waitForExistence(timeout: 25), "El login demo no llegó a las pestañas")
    }

    private func openTab(_ name: String) {
        let tab = app.tabBars.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "Falta la pestaña \(name)")
        // Xcode 27.2 puede computar un hit point inválido ({-1,-1}) para el tab bar de
        // SwiftUI justo tras el login y el tap no llega a ninguna pestaña: reintentar
        // hasta que la pestaña quede seleccionada, con tap por coordenadas como último
        // recurso (el frame de accesibilidad sí es válido).
        let deadline = Date().addingTimeInterval(12)
        while !tab.isSelected && Date() < deadline {
            if tab.isHittable {
                tab.tap()
            } else {
                let frame = tab.frame
                if frame.width > 0 {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
                        .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
                        .tap()
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        }
        XCTAssertTrue(tab.isSelected, "No se abrió la pestaña \(name)")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
    }

    /// Toca un segmento de la cabecera del Calendario (Eventos/Rutinas/Calendarios). Los segmentos
    /// son botones propios (`HomitaSegmented`), distintos de la pestaña inferior «Calendario».
    /// Con Xcode 27.2 el runtime de accesibilidad expone el botón como `PopUpButton`
    /// (automation type 14), no como `Button`, así que se prueba cada tipo de elemento y se
    /// queda con el primero hittable en vez de consultar solo `app.buttons`.
    private func tapSegment(_ label: String) {
        let candidates: [XCUIElement] = [
            app.buttons[label].firstMatch,
            app.popUpButtons[label].firstMatch,
            app.staticTexts[label].firstMatch,
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", label)).firstMatch,
        ]
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if let hit = candidates.first(where: { $0.exists && $0.isHittable }) {
                hit.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(1.0))
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        XCTFail("Falta el segmento \(label)")
    }

    // MARK: - (a) Alta de evento general

    func test01_AltaEventoGeneral() {
        ensureLoggedIn()
        openTab("Calendario")
        XCTAssertTrue(app.buttons["Nuevo evento"].waitForExistence(timeout: 15), "No apareció «Nuevo evento»")
        tap("Nuevo evento")

        // Sin «(fase 3)», título enfocado y «Añadir» en la barra.
        XCTAssertTrue(el("event.title").waitForExistence(timeout: 8), "Falta el campo Título")
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'fase 3'")).firstMatch.exists,
            "Sigue el texto «(fase 3)» en el formulario"
        )
        XCTAssertTrue(el("event.save").waitForExistence(timeout: 4), "Falta el botón de guardar")
        XCTAssertTrue(app.buttons["Añadir"].exists, "El botón de la barra no se llama «Añadir»")
        // Título con foco: el teclado en pantalla es el proxy de `@FocusState`.
        XCTAssertTrue(app.keyboards.element.waitForExistence(timeout: 5), "El título no tiene el foco")
        shot("cal-tipos-01-alta-general")

        tap("Cancelar", timeout: 4, required: false)
    }

    // MARK: - (b) Cumpleaños: alta, fila «Todo el día» + «Cumple N» y borrado

    func test02_CumpleanosAltaFilaYBorrado() {
        let suffix = String(format: "%d", Int(Date().timeIntervalSince1970))
        let name = "Cumple iOS \(suffix)"
        let birthYear = 1990
        let age = Calendar.current.component(.year, from: Date()) - birthYear
        let title = "Cumpleaños de \(name)"

        ensureLoggedIn()
        openTab("Calendario")
        ensureBirthdayCalendar()

        // Alta del cumpleaños sobre el calendario «Cumpleaños».
        tapSegment("Eventos")
        XCTAssertTrue(app.buttons["Nuevo evento"].waitForExistence(timeout: 15), "No apareció «Nuevo evento»")
        tap("Nuevo evento")
        XCTAssertTrue(el("event.calendar").waitForExistence(timeout: 8), "Falta la fila Calendario")
        el("event.calendar").tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        tap("Cumpleaños", timeout: 4)
        shot("cal-tipos-02-cumple-form")

        // El tipo reconfigura el formulario: nombre y año.
        let nameField = field("birthday.name")
        XCTAssertTrue(nameField.waitForExistence(timeout: 8), "No se reconfiguró a Cumpleaños")
        nameField.tap()
        nameField.typeText(name)
        let yearField = field("birthday.year")
        XCTAssertTrue(yearField.waitForExistence(timeout: 4), "Falta el campo Año")
        yearField.tap()
        yearField.typeText("\(birthYear)")
        XCTAssertTrue(el("birthday.age").waitForExistence(timeout: 4), "No aparece «Cumple N» al escribir el año")
        shot("cal-tipos-03-cumple-edad")

        // Guardar y comprobar la fila: «Todo el día» y «Cumple N».
        el("event.save").tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12), "La fila del cumpleaños no apareció tras guardar")
        let label = row.label
        XCTAssertTrue(label.contains("Todo el día"), "La fila no muestra «Todo el día»: \(label)")
        XCTAssertTrue(label.contains("Cumple \(age)"), "La fila no muestra «Cumple \(age)»: \(label)")
        shot("cal-tipos-04-cumple-fila")

        // Abrir y borrar con el aviso de todos los años.
        row.tap()
        XCTAssertTrue(app.buttons["Eliminar evento"].waitForExistence(timeout: 8), "Falta «Eliminar evento»")
        tapHittableButton("Eliminar evento")
        XCTAssertTrue(
            app.staticTexts["Se borrarán todos los años de este evento."].waitForExistence(timeout: 4),
            "El borrado no avisa de todos los años"
        )
        shot("cal-tipos-05-cumple-borrar")
        tapHittableButton("Eliminar evento")
        XCTAssertFalse(row.waitForExistence(timeout: 8), "El cumpleaños no se borró")
    }

    /// Se asegura de que exista un calendario «Cumpleaños» (sugerencia de un toque si no hay ninguno).
    private func ensureBirthdayCalendar() {
        tapSegment("Calendarios")
        let suggest = el("calendar.suggestBirthday")
        if suggest.waitForExistence(timeout: 4) {
            suggest.tap()
            // Tras crear, la sugerencia desaparece (ya hay un calendario `birthday`).
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline && el("calendar.suggestBirthday").exists {
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
            XCTAssertFalse(el("calendar.suggestBirthday").exists, "La sugerencia no desapareció tras crear Cumpleaños")
        }
    }

    // MARK: - (c) Alta de calendario por tipos

    func test03_AltaCalendarioTiposYCompartir() {
        ensureLoggedIn()
        openTab("Calendario")
        tapSegment("Calendarios")
        XCTAssertTrue(app.buttons["Nuevo calendario"].waitForExistence(timeout: 12), "No apareció «Nuevo calendario»")
        tap("Nuevo calendario")

        // Cuadrícula de tarjetas por tipo (T11, 0058): icono y color del catálogo, nombre y una
        // línea; la tarjeta tocada queda marcada (antes era un desplegable en fila).
        XCTAssertTrue(el("calendar.type.general").waitForExistence(timeout: 8), "Falta la tarjeta General")
        XCTAssertTrue(el("calendar.type.birthday").waitForExistence(timeout: 4), "Falta la tarjeta Cumpleaños")
        if el("calendar.type.vacation").waitForExistence(timeout: 2) {
            // Tipos sembrados por 0058 (solo si el stack local tiene la migración aplicada).
            XCTAssertTrue(el("calendar.type.anniversary").exists, "Falta la tarjeta Aniversarios")
            XCTAssertTrue(el("calendar.type.health").exists, "Falta la tarjeta Salud")
            XCTAssertTrue(el("calendar.type.school").exists, "Falta la tarjeta Colegio")
            XCTAssertTrue(el("calendar.type.bills").exists, "Falta la tarjeta Pagos")
            XCTAssertTrue(el("calendar.type.pet").exists, "Falta la tarjeta Mascota")
        }
        shot("cal-tipos-06-calendario-tipos")
        // Elegir una tarjeta y volver a General sin desplegar nada.
        if el("calendar.type.vacation").exists {
            el("calendar.type.vacation").tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            el("calendar.type.general").tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }

        // Las 3 opciones de compartición.
        XCTAssertTrue(el("calendar.share.home").waitForExistence(timeout: 4), "Falta «Todo el hogar»")
        XCTAssertTrue(el("calendar.share.onlyMe").waitForExistence(timeout: 2), "Falta «Solo yo»")
        XCTAssertTrue(el("calendar.share.choose").waitForExistence(timeout: 2), "Falta «Elegir»")
        shot("cal-tipos-07-calendario-compartir")

        tap("Cancelar", timeout: 4, required: false)
    }
}

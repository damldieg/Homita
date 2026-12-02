import XCTest
@testable import ControlKit

/// Lógica pura del alta/edición de calendario (Batch 5): elegibilidad de la conversión, la
/// sugerencia de la lista, `mergedDefaults` (R1-02) y el fallback a «General» sin catálogo (A11).
final class CalendarFormModelTests: XCTestCase {
    // MARK: - Fixtures

    private func calendar(_ id: Int, name: String, type: String? = nil,
                          defaults: CalendarDefaults? = nil) -> CalendarEntry {
        CalendarEntry(
            id: id, name: name, color: "#6923E2", token: nil, created_at: nil, updated_at: nil,
            widget: nil, dashboard: nil, upcoming_event_count: nil, can_edit: nil,
            type: type, defaults: defaults
        )
    }

    private func type(_ code: String, name: String? = nil, defaults: CalendarDefaults? = nil) -> CalendarTypeEntry {
        CalendarTypeEntry(code: code, name: name ?? code, icon: "calendar", color: "#6923E2",
                          defaults: defaults, fields: nil, sort: 1)
    }

    // MARK: - Conversión a Cumpleaños (AC7)

    func testCanConvertToBirthday() {
        // sí: owner + general + nombre que empieza por «cumple» (mayúsculas y tildes plegadas)
        XCTAssertTrue(CalendarFormModel.canConvertToBirthday(isOwner: true, calendar: calendar(1, name: "Cumpleaños", type: "general")))
        XCTAssertTrue(CalendarFormModel.canConvertToBirthday(isOwner: true, calendar: calendar(1, name: "cumple familia", type: "general")))
        XCTAssertTrue(CalendarFormModel.canConvertToBirthday(isOwner: true, calendar: calendar(1, name: "CUMPLEAÑOS", type: "general")))
        XCTAssertTrue(CalendarFormModel.canConvertToBirthday(isOwner: true, calendar: calendar(1, name: "Cúmpleaños", type: "general")))

        // no: nombre sin «cumple», no owner, tipo birthday o nil, o sin calendario
        XCTAssertFalse(CalendarFormModel.canConvertToBirthday(isOwner: true, calendar: calendar(1, name: "Familia", type: "general")))
        XCTAssertFalse(CalendarFormModel.canConvertToBirthday(isOwner: false, calendar: calendar(1, name: "Cumpleaños", type: "general")))
        XCTAssertFalse(CalendarFormModel.canConvertToBirthday(isOwner: true, calendar: calendar(1, name: "Cumpleaños", type: "birthday")))
        XCTAssertFalse(CalendarFormModel.canConvertToBirthday(isOwner: true, calendar: calendar(1, name: "Cumpleaños")))
        XCTAssertFalse(CalendarFormModel.canConvertToBirthday(isOwner: true, calendar: nil))
    }

    // MARK: - Sugerencia «Crear Cumpleaños» (AC7)

    func testShouldSuggestBirthday() {
        let birthday = type("birthday")
        let general = type("general")
        // catálogo con birthday y ningún calendario birthday → sí
        XCTAssertTrue(CalendarFormModel.shouldSuggestBirthday(
            calendars: [calendar(1, name: "Familia")], types: [general, birthday]
        ))
        // ya hay un calendario birthday → no
        XCTAssertFalse(CalendarFormModel.shouldSuggestBirthday(
            calendars: [calendar(1, name: "Cumpleaños", type: "birthday")], types: [general, birthday]
        ))
        // sin birthday en el catálogo (o catálogo vacío) → no
        XCTAssertFalse(CalendarFormModel.shouldSuggestBirthday(calendars: [], types: [general]))
        XCTAssertFalse(CalendarFormModel.shouldSuggestBirthday(calendars: [], types: []))
    }

    // MARK: - mergedDefaults (A6/R1-02)

    func testMergedDefaults() {
        let existing = CalendarDefaults(
            recurrence: "yearly", allDay: true, alarm: .minutes(10),
            titleTemplate: "Cumple de {name}", extra: ["foo": .number(1)]
        )
        // alarm → sin aviso: conserva title_template y foo idénticos; solo cambia alarm
        let off = CalendarFormModel.mergedDefaults(existing: existing, alarm: .off)
        XCTAssertEqual(off.alarm, .off)
        XCTAssertEqual(off.titleTemplate, "Cumple de {name}")
        XCTAssertEqual(off.extra, ["foo": .number(1)])
        XCTAssertEqual(off.recurrence, "yearly")
        XCTAssertEqual(off.allDay, true)

        // alarm presente → N
        let minutes = CalendarFormModel.mergedDefaults(existing: existing, alarm: .minutes(30))
        XCTAssertEqual(minutes.alarm, .minutes(30))
        XCTAssertEqual(minutes.titleTemplate, "Cumple de {name}")
        XCTAssertEqual(minutes.extra, ["foo": .number(1)])

        // existing nil → solo alarm
        let fresh = CalendarFormModel.mergedDefaults(existing: nil, alarm: .minutes(5))
        XCTAssertEqual(fresh.alarm, .minutes(5))
        XCTAssertNil(fresh.titleTemplate)
        XCTAssertTrue(fresh.extra.isEmpty)
        XCTAssertNil(fresh.recurrence)
        XCTAssertNil(fresh.allDay)
    }

    // MARK: - Fallback sin catálogo (A11)

    func testNoCatalogFallsBackToGeneral() {
        let model = CalendarFormModel(types: [])
        XCTAssertEqual(model.availableTypes.map(\.code), ["general"])
        XCTAssertEqual(model.availableTypes.first?.name, "General")
    }

    // MARK: - Defaults que no pisan (A6)

    func testDefaultsForEditDoesNotOverwrite() {
        let withDefaults = calendar(1, name: "C", type: "general",
                                    defaults: CalendarDefaults(alarm: .minutes(10),
                                                               titleTemplate: "Cumple de {name}",
                                                               extra: ["foo": .number(1)]))
        // sin cambio → nil (no se manda la clave defaults)
        XCTAssertNil(CalendarFormModel.defaultsForEdit(editing: withDefaults, alarm: .minutes(10)))
        // cambio → fusionado, conserva title_template y foo
        let changed = CalendarFormModel.defaultsForEdit(editing: withDefaults, alarm: .off)
        XCTAssertEqual(changed?.alarm, .off)
        XCTAssertEqual(changed?.titleTemplate, "Cumple de {name}")
        XCTAssertEqual(changed?.extra, ["foo": .number(1)])

        // edición sin defaults propios: heredar no manda nada; cambiar añade solo alarm
        let bare = calendar(1, name: "C", type: "general")
        XCTAssertNil(CalendarFormModel.defaultsForEdit(editing: bare, alarm: .absent))
        let added = CalendarFormModel.defaultsForEdit(editing: bare, alarm: .minutes(5))
        XCTAssertEqual(added?.alarm, .minutes(5))
        XCTAssertNil(added?.titleTemplate)
    }

    func testDefaultsForCreateOnlyWhenDifferentFromType() {
        let birthdayType = type("birthday", defaults: CalendarDefaults(alarm: .minutes(0)))
        let created = calendar(1, name: "Cumpleaños", type: "birthday")
        // coincide con el del tipo → nil (no se toca defaults)
        XCTAssertNil(CalendarFormModel.defaultsForCreate(created: created, type: birthdayType, alarm: .minutes(0)))
        // difiere → solo alarm
        let changed = CalendarFormModel.defaultsForCreate(created: created, type: birthdayType, alarm: .minutes(30))
        XCTAssertEqual(changed?.alarm, .minutes(30))
        XCTAssertNil(changed?.titleTemplate)
    }

    func testTypeKey() {
        XCTAssertNil(CalendarFormModel.typeKey(for: nil))
        XCTAssertNil(CalendarFormModel.typeKey(for: "general"))
        XCTAssertNil(CalendarFormModel.typeKey(for: ""))
        XCTAssertEqual(CalendarFormModel.typeKey(for: "birthday"), "birthday")
    }

    // MARK: - Cuadrícula de tipos (T11, 0058)

    /// Línea de la tarjeta, derivada solo del catálogo: repetición, todo el día y aviso (T10).
    func testTypeBlurb() {
        // sin defaults (General) → solo la repetición
        XCTAssertEqual(CalendarFormModel.typeBlurb(for: type("general")), "Sin repetición")

        // aniversarios: cada año, todo el día, aviso 1 día antes
        let anniversary = CalendarTypeEntry(
            code: "anniversary", name: "Aniversarios", icon: "heart", color: "#E5527A",
            defaults: CalendarDefaults(recurrence: "yearly", allDay: true, alarm: .minutes(1440),
                                        titleTemplate: "Aniversario: {what}"),
            fields: nil, sort: 3
        )
        XCTAssertEqual(CalendarFormModel.typeBlurb(for: anniversary), "Cada año · todo el día · aviso 1 día antes")

        // colegio: sin repetición, todo el día, aviso no estándar → «Día antes, 20:00» (T10)
        let school = CalendarTypeEntry(
            code: "school", name: "Colegio", icon: "graduationcap", color: "#4C7BD9",
            defaults: CalendarDefaults(recurrence: nil, allDay: true, alarm: .minutes(780)),
            fields: nil, sort: 5
        )
        XCTAssertEqual(CalendarFormModel.typeBlurb(for: school), "Sin repetición · todo el día · aviso día antes, 20:00")

        // salud: con hora (sin «todo el día») y aviso 1 h antes
        let health = CalendarTypeEntry(
            code: "health", name: "Salud", icon: "cross.case", color: "#2E9E8F",
            defaults: CalendarDefaults(recurrence: nil, allDay: false, alarm: .minutes(60)),
            fields: nil, sort: 4
        )
        XCTAssertEqual(CalendarFormModel.typeBlurb(for: health), "Sin repetición · aviso 1 h antes")

        // aviso apagado o ausente → sin parte de aviso
        XCTAssertEqual(CalendarFormModel.typeBlurb(for: type("x", defaults: CalendarDefaults(alarm: .off))),
                       "Sin repetición")
        XCTAssertEqual(CalendarFormModel.typeBlurb(for: type("y", defaults: CalendarDefaults(recurrence: "monthly"))),
                       "Cada mes")
    }
}

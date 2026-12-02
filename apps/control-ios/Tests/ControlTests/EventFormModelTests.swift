import XCTest
@testable import ControlKit

/// Lógica pura del formulario de evento (Batch 3): configuración por tipo, calendario elegido,
/// opciones de aviso, validación, título de Cumpleaños y draft → request.
final class EventFormModelTests: XCTestCase {
    // MARK: - Fixtures

    private func calendar(_ id: Int, name: String, type: String? = nil,
                          defaults: CalendarDefaults? = nil, canEdit: Bool = true) -> CalendarEntry {
        CalendarEntry(
            id: id, name: name, color: "#6923E2", token: nil, created_at: nil, updated_at: nil,
            widget: nil, dashboard: nil, upcoming_event_count: nil,
            can_edit: canEdit ? nil : FlexBool(false),
            type: type, defaults: defaults
        )
    }

    private func type(_ code: String, name: String? = nil, fields: [CalendarTypeField]? = nil,
                      defaults: CalendarDefaults? = nil) -> CalendarTypeEntry {
        CalendarTypeEntry(code: code, name: name ?? code, icon: "calendar", color: "#6923E2",
                          defaults: defaults, fields: fields, sort: 1)
    }

    private func field(_ key: String, _ type: CalendarFieldType, required: Bool? = nil,
                       max: Int? = nil, label: String? = nil, kind: String? = nil,
                       endRequired: Bool? = nil) -> CalendarTypeField {
        CalendarTypeField(key: key, type: type, required: required, max: max, label: label,
                          kind: kind, endRequired: endRequired)
    }

    private func event(_ id: Int, calendarId: Int, title: String, dateAt: String,
                       recurrence: String? = nil, occurrenceDate: String? = nil,
                       alarm: Int? = nil, alarmSource: String? = nil,
                       details: EventDetails? = nil, notes: String? = nil) -> EventEntry {
        EventEntry(
            id: id, calendar_id: calendarId, title: title, date_at: dateAt,
            created_at: nil, updated_at: nil, routine_id: nil, routine_date: nil,
            calendar_color: nil, calendar_name: nil, alarm: alarm, persons: nil,
            recurrence: recurrence, occurrence_date: occurrenceDate,
            notes: notes, details: details, alarm_source: alarmSource
        )
    }

    private func draft(
        calendarId: Int = 1, title: String? = "Reunión", dateAt: String = "2026-11-10 09:00:00",
        personIds: [Int] = [], endDate: String? = nil, allDay: Bool? = nil,
        recurrence: String? = nil, recurrenceUntil: String? = nil, notes: String? = nil,
        details: EventDetails? = nil, alarmChoice: EventAlarmChoice = .inherit
    ) -> EventDraft {
        EventDraft(
            calendarId: calendarId, title: title, dateAt: dateAt, personIds: personIds,
            endDate: endDate, allDay: allDay, recurrence: recurrence,
            recurrenceUntil: recurrenceUntil, notes: notes, details: details, alarmChoice: alarmChoice
        )
    }

    private func birthdayType(nameMax: Int = 100) -> CalendarTypeEntry {
        type("birthday", fields: [
            field("name", .text, required: true, max: nameMax),
            field("person_id", .person, required: false),
            field("year", .year, required: false)
        ], defaults: CalendarDefaults(recurrence: "yearly", allDay: true, alarm: .minutes(0),
                                      titleTemplate: "Cumpleaños de {name}"))
    }

    private func birthdayModel(nameMax: Int = 100) -> EventFormModel {
        EventFormModel(calendars: [calendar(1, name: "Cumpleaños", type: "birthday")],
                       types: [birthdayType(nameMax: nameMax)], event: nil)
    }

    private func generalModel() -> EventFormModel {
        EventFormModel(calendars: [calendar(1, name: "Familia")], types: [], event: nil)
    }

    private func json<T: Encodable>(_ value: T) -> String {
        String(data: try! JSONEncoder().encode(value), encoding: .utf8)!
    }

    // MARK: - Calendarios editables y elegido

    func testEditableCalendarsFilter() {
        let model = EventFormModel(
            calendars: [calendar(1, name: "Familia"), calendar(2, name: "Trabajo", canEdit: false),
                        calendar(3, name: "Cumpleaños", type: "birthday")],
            types: [birthdayType()], event: nil
        )
        XCTAssertEqual(model.editableCalendars.map(\.id), [1, 3])
    }

    func testSelectedCalendarPriority() {
        let calendars = [calendar(1, name: "A"), calendar(2, name: "B"), calendar(3, name: "C")]
        // fijado gana al del evento y al último
        var model = EventFormModel(calendars: calendars, types: [], event: nil,
                                   fixedCalendarId: 2, lastCalendarId: 3)
        XCTAssertEqual(model.selectedCalendarId, 2)
        // edición (calendario del evento) gana al último
        model = EventFormModel(calendars: calendars, types: [],
                               event: event(9, calendarId: 1, title: "E", dateAt: "2026-11-10 09:00:00"),
                               lastCalendarId: 3)
        XCTAssertEqual(model.selectedCalendarId, 1)
        // último usado
        model = EventFormModel(calendars: calendars, types: [], event: nil, lastCalendarId: 3)
        XCTAssertEqual(model.selectedCalendarId, 3)
        // último no editable → primer editable
        let mixed = [calendar(1, name: "A"), calendar(3, name: "C", canEdit: false)]
        model = EventFormModel(calendars: mixed, types: [], event: nil, lastCalendarId: 3)
        XCTAssertEqual(model.selectedCalendarId, 1)
        // nada → primer editable
        model = EventFormModel(calendars: mixed, types: [], event: nil)
        XCTAssertEqual(model.selectedCalendarId, 1)
    }

    // MARK: - Configuración por tipo

    func testConfigByType() {
        XCTAssertEqual(generalModel().config, .general)
        XCTAssertEqual(birthdayModel().config, .birthday(nameMax: 100))
        XCTAssertEqual(birthdayModel(nameMax: 50).config, .birthday(nameMax: 50))

        // fields vacío → general
        let emptyFields = EventFormModel(
            calendars: [calendar(1, name: "Cumpleaños", type: "birthday")],
            types: [type("birthday", fields: [])], event: nil
        )
        XCTAssertEqual(emptyFields.config, .general)

        // tipo desconocido → general
        let unknown = EventFormModel(
            calendars: [calendar(1, name: "X", type: "custom")],
            types: [birthdayType()], event: nil
        )
        XCTAssertEqual(unknown.config, .general)
    }

    // MARK: - Catálogo 0058: configuración y validación por tipo

    /// Tipos nuevos de 0058 (semilla de la migración, ver `0058_calendario_catalogo.sql`).
    private func catalogType(_ code: String) -> CalendarTypeEntry {
        switch code {
        case "anniversary":
            return type("anniversary", name: "Aniversarios", fields: [
                field("what", .text, required: true, max: 100, label: "Qué"),
                field("year", .year, required: false, label: "Año de inicio")
            ], defaults: CalendarDefaults(recurrence: "yearly", allDay: true, alarm: .minutes(1440),
                                          titleTemplate: "Aniversario: {what}"))
        case "health":
            return type("health", name: "Salud", fields: [
                field("patient", .person, required: true, label: "Paciente"),
                field("place", .text, required: false, max: 100, label: "Lugar"),
                field("specialty", .text, required: false, max: 100, label: "Especialidad")
            ], defaults: CalendarDefaults(recurrence: nil, allDay: false, alarm: .minutes(60),
                                          titleTemplate: "{specialty} · {patient.name}"))
        case "school":
            return type("school", name: "Colegio", fields: [
                field("child", .person, required: true, label: "Niño/a"),
                field("end_date", .endDate, endRequired: false)
            ], defaults: CalendarDefaults(recurrence: nil, allDay: true, alarm: .minutes(780)))
        case "vacation":
            return type("vacation", name: "Vacaciones y viajes", fields: [
                field("destination", .text, required: true, max: 100, label: "Destino"),
                field("who", .text, required: false, max: 100, label: "Quiénes van"),
                field("cost", .number, required: false, label: "Coste"),
                field("end_date", .endDate, endRequired: true)
            ], defaults: CalendarDefaults(recurrence: nil, allDay: true, alarm: .minutes(10080),
                                          titleTemplate: "{destination}"))
        case "bills":
            return type("bills", name: "Pagos y vencimientos", fields: [
                field("what", .text, required: true, max: 100, label: "Qué vence"),
                field("amount", .number, required: false, label: "Importe"),
                field("owner", .person, required: false, label: "Quién se encarga")
            ], defaults: CalendarDefaults(recurrence: "yearly", allDay: true, alarm: .minutes(10080),
                                          titleTemplate: "Vence: {what}"))
        case "pet":
            return type("pet", name: "Mascota", fields: [
                field("what", .text, required: true, max: 100, label: "Qué"),
                field("pet", .person, required: true, label: "Mascota", kind: "pet")
            ], defaults: CalendarDefaults(recurrence: "yearly", allDay: true, alarm: .minutes(1440),
                                          titleTemplate: "{what} · {pet.name}"))
        default:
            return type(code)
        }
    }

    private func catalogModel(_ code: String, calendarDefaults: CalendarDefaults? = nil) -> EventFormModel {
        EventFormModel(calendars: [calendar(1, name: code, type: code, defaults: calendarDefaults)],
                       types: [catalogType(code)], event: nil)
    }

    func testConfigGenericByFields() {
        // cada tipo nuevo resuelve .fields con sus campos y plantilla; el marcador end_date va en
        // .fields (lo lee endDateRequired) pero no en detailFields (no es un detail)
        for code in ["anniversary", "health", "school", "vacation", "bills", "pet"] {
            let config = catalogModel(code).config
            guard case .fields(let resolved, let fields, _) = config else {
                return XCTFail("el tipo \(code) debería resolver .fields")
            }
            XCTAssertEqual(resolved, code)
            XCTAssertFalse(config.detailFields.contains(where: { $0.type == .endDate }), code)
            if code == "vacation" || code == "school" {
                XCTAssertTrue(fields.contains(where: { $0.type == .endDate }), code)
            }
            if code == "vacation" {
                XCTAssertTrue(config.endDateRequired, code)
            } else {
                XCTAssertFalse(config.endDateRequired, code)
            }
        }
        // plantilla de título del tipo; school no lleva
        guard case .fields(_, _, let template) = catalogModel("vacation").config else { return XCTFail() }
        XCTAssertEqual(template, "{destination}")
        guard case .fields(_, _, let schoolTemplate) = catalogModel("school").config else { return XCTFail() }
        XCTAssertNil(schoolTemplate)
    }

    func testValidationRequiredPerType() {
        // vacation: destino y fin obligatorios (el fin lo marca endRequired, no required)
        let vacation = catalogModel("vacation")
        XCTAssertEqual(vacation.validationError(for: draft(title: nil, details: EventDetails())),
                       "Destino es obligatorio")
        XCTAssertEqual(vacation.validationError(for: draft(
            title: nil, details: EventDetails(extra: ["destination": .string("París")]))),
            "La fecha de fin es obligatoria")
        XCTAssertNil(vacation.validationError(for: draft(
            title: nil, endDate: "2026-11-20",
            details: EventDetails(extra: ["destination": .string("París")]))))

        // school: niño/a obligatorio, fin opcional (endRequired false)
        let school = catalogModel("school")
        XCTAssertEqual(school.validationError(for: draft(title: "Excursión", details: EventDetails())),
                       "Niño/a es obligatorio")
        XCTAssertNil(school.validationError(for: draft(
            title: "Excursión", details: EventDetails(extra: ["child": .number(4)]))))

        // health: paciente obligatorio (con plantilla, el título puede ir vacío)
        let health = catalogModel("health")
        XCTAssertEqual(health.validationError(for: draft(title: nil, details: EventDetails())),
                       "Paciente es obligatorio")
        XCTAssertNil(health.validationError(for: draft(
            title: nil, details: EventDetails(extra: ["patient": .number(3)]))))

        // pet: mascota obligatoria (what ya puesto: el primer obligatorio que falta es la mascota)
        XCTAssertEqual(catalogModel("pet").validationError(for: draft(
            title: nil, details: EventDetails(extra: ["what": .string("Vacuna")]))),
            "Mascota es obligatorio")
        XCTAssertNil(catalogModel("pet").validationError(for: draft(
            title: nil, details: EventDetails(extra: ["what": .string("Vacuna"), "pet": .number(7)]))))

        // bills/anniversary: what obligatorio, con su label
        XCTAssertEqual(catalogModel("bills").validationError(for: draft(title: nil, details: EventDetails())),
                       "Qué vence es obligatorio")
        XCTAssertEqual(catalogModel("anniversary").validationError(for: draft(title: nil, details: EventDetails())),
                       "Qué es obligatorio")
    }

    func testValidationNumberField() {
        let vacation = catalogModel("vacation")
        let cost = { (value: JSONValue?) -> EventDraft in
            var extra: [String: JSONValue] = ["destination": .string("París")]
            if let value { extra["cost"] = value }
            return self.draft(title: nil, endDate: "2026-11-20", details: EventDetails(extra: extra))
        }
        XCTAssertEqual(vacation.validationError(for: cost(.number(-3))),
                       "Coste debe ser un número entre 0 y 1000000000")
        XCTAssertEqual(vacation.validationError(for: cost(.number(2e9))),
                       "Coste debe ser un número entre 0 y 1000000000")
        XCTAssertEqual(vacation.validationError(for: cost(.string("caro"))), "Coste debe ser un número")
        XCTAssertNil(vacation.validationError(for: cost(.number(12.5))))
        XCTAssertNil(vacation.validationError(for: cost(nil)), "coste opcional")

        // bills: amount 0 válido
        XCTAssertNil(catalogModel("bills").validationError(for: draft(
            title: nil, details: EventDetails(extra: ["what": .string("Luz"), "amount": .number(0)]))))
    }

    func testValidationTitleByTemplate() {
        // school sin plantilla: título obligatorio aunque el niño/a esté puesto
        XCTAssertEqual(catalogModel("school").validationError(for: draft(
            title: nil, details: EventDetails(extra: ["child": .number(4)]))),
            "El título es obligatorio")
        // vacation con plantilla: título opcional
        XCTAssertNil(catalogModel("vacation").validationError(for: draft(
            title: nil, endDate: "2026-11-20",
            details: EventDetails(extra: ["destination": .string("París")]))))
        // longitud máxima de un text genérico (default 100)
        XCTAssertEqual(catalogModel("vacation").validationError(for: draft(
            title: nil, endDate: "2026-11-20",
            details: EventDetails(extra: ["destination": .string(String(repeating: "a", count: 101))]))),
            "Destino no puede superar 100 caracteres")
    }

    func testPersonFieldKindAndEligiblePersons() {
        // el campo pet expone kind "pet"; los demás person, sin kind
        let petField = catalogModel("pet").config.detailFields.first(where: { $0.key == "pet" })
        XCTAssertEqual(petField?.kind, "pet")
        XCTAssertNil(catalogModel("health").config.detailFields.first(where: { $0.key == "patient" })?.kind)

        // selector: con kind "pet" solo mascotas; persona no válida como detalle
        let persons = [
            PersonEntry(id: 3, user_id: 1, name: "Ana", color: "#FFF", created_at: nil, updated_at: nil,
                        editable: nil, home_member_id: nil, kind: nil, app_user_id: nil, home_id: 2),
            PersonEntry(id: 7, user_id: 1, name: "Rufo", color: "#FFF", created_at: nil, updated_at: nil,
                        editable: nil, home_member_id: 9, kind: "pet", app_user_id: nil, home_id: 2)
        ]
        XCTAssertEqual(EventFormModel.eligiblePersons(for: petField!, persons: persons).map(\.id), [7])
        XCTAssertEqual(EventFormModel.eligiblePersons(
            for: catalogModel("health").config.detailFields.first(where: { $0.key == "patient" })!,
            persons: persons).map(\.id), [3, 7])

        // person como texto (no id) no pasa la validación
        XCTAssertEqual(catalogModel("pet").validationError(for: draft(
            title: nil, details: EventDetails(extra: ["what": .string("Vacuna"), "pet": .string("Rufo")]))),
            "Mascota no es válido")
    }

    func testEffectiveDefaultsAndInitials() {
        // defaults del tipo: allDay/recurrence/alarm
        let vacation = catalogModel("vacation")
        XCTAssertEqual(vacation.effectiveDefaults?.allDay, true)
        XCTAssertNil(vacation.effectiveDefaults?.recurrence)
        XCTAssertEqual(vacation.effectiveDefaults?.alarm, .minutes(10080))
        XCTAssertTrue(vacation.initialAllDay)
        XCTAssertNil(vacation.initialRecurrence)

        let health = catalogModel("health")
        XCTAssertFalse(health.initialAllDay)
        XCTAssertEqual(catalogModel("school").effectiveDefaults?.alarm, .minutes(780))
        XCTAssertEqual(catalogModel("bills").initialRecurrence, "yearly")

        // el calendario pisa al tipo (fn_calendar_defaults)
        let overridden = catalogModel("vacation", calendarDefaults: CalendarDefaults(
            allDay: false, alarm: .minutes(10)))
        XCTAssertEqual(overridden.effectiveDefaults?.allDay, false)
        XCTAssertEqual(overridden.effectiveDefaults?.alarm, .minutes(10))
        XCTAssertEqual(overridden.effectiveDefaults?.recurrence, nil, "el tipo no traía y el calendario tampoco")
        // sin catálogo: defaults del calendario a solas
        let plain = EventFormModel(calendars: [calendar(1, name: "Familia",
                                                       defaults: CalendarDefaults(allDay: true))],
                                  types: [], event: nil)
        XCTAssertEqual(plain.effectiveDefaults?.allDay, true)
    }

    func testDraftAllDayAndRecurrenceWithFieldsConfig() {
        // .fields no fuerza todo el día ni repetición (los defaults van en initial*, el backend
        // rellena si se omiten); mismas semánticas que general
        let config = catalogModel("vacation").config
        XCTAssertFalse(config.isBirthday)
        XCTAssertNil(EventFormModel.draftAllDay(config: config, isRoutineSession: false,
                                                event: nil, allDay: false))
        XCTAssertEqual(EventFormModel.draftAllDay(config: config, isRoutineSession: false,
                                                  event: nil, allDay: true), true)
        XCTAssertEqual(EventFormModel.draftRecurrence(config: config, isRoutineSession: false,
                                                      event: nil, recurrence: "yearly"), "yearly")
    }

    /// T10: etiqueta del aviso por defecto del tipo («Día antes, 20:00» para 780 en todo el día).
    func testTypeAlarmLabel() {
        XCTAssertEqual(EventFormModel.typeAlarmLabel(minutes: 780, allDay: true), "Día antes, 20:00")
        XCTAssertEqual(EventFormModel.typeAlarmLabel(minutes: 1440, allDay: true), "1 día antes")
        XCTAssertEqual(EventFormModel.typeAlarmLabel(minutes: 10080, allDay: true), "1 semana antes")
        XCTAssertEqual(EventFormModel.typeAlarmLabel(minutes: 60, allDay: false), "1 h antes")
        XCTAssertEqual(EventFormModel.typeAlarmLabel(minutes: 780, allDay: false), "780 min antes")
        XCTAssertNil(EventFormModel.typeAlarmLabel(minutes: nil, allDay: true), "sin aviso definido")
    }

    // MARK: - Estado de campos por tipo (T12, 0058): estado ↔ details

    func testNumberValueParsing() {
        XCTAssertEqual(EventFormModel.numberValue(from: " 12,5 "), 12.5)
        XCTAssertEqual(EventFormModel.numberValue(from: "12"), 12)
        XCTAssertEqual(EventFormModel.numberValue(from: "0"), 0)
        XCTAssertNil(EventFormModel.numberValue(from: "caro"))
        XCTAssertNil(EventFormModel.numberValue(from: " "))
    }

    func testFieldDetailsBuildsTypedAndExtra() {
        // vacation: destino recortado, coste decimal con coma, `who` vacío fuera; sin persona
        guard case .fields(_, let vacationFields, _) = catalogModel("vacation").config else {
            return XCTFail("vacation debería resolver .fields")
        }
        let vacation = EventFormModel.fieldDetails(
            fields: vacationFields, texts: ["destination": "  París ", "who": "  ", "cost": "12,5"], persons: [:]
        )
        XCTAssertEqual(vacation?.extra["destination"], .string("París"))
        XCTAssertEqual(vacation?.extra["cost"], .number(12.5))
        XCTAssertNil(vacation?.extra["who"])

        // anniversary: el campo year va a la clave tipada
        guard case .fields(_, let anniversaryFields, _) = catalogModel("anniversary").config else {
            return XCTFail("anniversary debería resolver .fields")
        }
        let anniversary = EventFormModel.fieldDetails(
            fields: anniversaryFields, texts: ["what": "Boda", "year": "2001"], persons: [:]
        )
        XCTAssertEqual(anniversary?.year, 2001)
        XCTAssertEqual(anniversary?.extra["what"], .string("Boda"))

        // pet: la persona elegida va a extra como id
        guard case .fields(_, let petFields, _) = catalogModel("pet").config else {
            return XCTFail("pet debería resolver .fields")
        }
        let pet = EventFormModel.fieldDetails(fields: petFields, texts: ["what": "Vacuna"], persons: ["pet": 7])
        XCTAssertEqual(pet?.extra["what"], .string("Vacuna"))
        XCTAssertEqual(pet?.extra["pet"], .number(7))

        // ningún campo con valor → nil (la clave details se omite del body)
        XCTAssertNil(EventFormModel.fieldDetails(fields: petFields, texts: [:], persons: [:]))

        // un number que no parsea viaja como string: la validación lo rechaza con su etiqueta
        let badCost = EventFormModel.fieldDetails(
            fields: vacationFields, texts: ["destination": "París", "cost": "caro"], persons: [:]
        )
        XCTAssertEqual(badCost?.extra["cost"], .string("caro"))
        XCTAssertEqual(catalogModel("vacation").validationError(
            for: draft(title: nil, endDate: "2026-11-20", details: badCost)), "Coste debe ser un número")
    }

    func testInitialFieldStateFromDetails() {
        // edición: textos por clave y persona por clave; los números alimentan ambos canales
        let state = EventFormModel.initialFieldState(details: EventDetails(
            name: "Ana", person_id: 3, year: 1990,
            extra: ["destination": .string("París"), "cost": .number(12.5), "pet": .number(7)]
        ))
        XCTAssertEqual(state.texts["name"], "Ana")
        XCTAssertEqual(state.texts["year"], "1990")
        XCTAssertEqual(state.texts["destination"], "París")
        XCTAssertEqual(state.texts["cost"], "12.5")
        XCTAssertEqual(state.persons["person_id"], 3)
        XCTAssertEqual(state.persons["pet"], 7)

        // sin details (alta) → mapas vacíos
        let empty = EventFormModel.initialFieldState(details: nil)
        XCTAssertTrue(empty.texts.isEmpty)
        XCTAssertTrue(empty.persons.isEmpty)
    }

    // MARK: - Avisos

    func testAlarmOptions() {
        let withHour = EventFormModel.alarmOptions(allDay: false).map(\.minutes)
        XCTAssertEqual(withHour, [0, 5, 10, 15, 30, 60, 120, 1440])
        XCTAssertEqual(EventFormModel.alarmOptions(allDay: false).first?.label, "A la hora")

        let allDay = EventFormModel.alarmOptions(allDay: true).map(\.minutes)
        XCTAssertEqual(allDay, [0, 1440, 2880, 10080])
        XCTAssertEqual(EventFormModel.alarmOptions(allDay: true).first?.label, "El mismo día")
        XCTAssertEqual(EventFormModel.alarmOptions(allDay: true).last?.label, "1 semana antes")
    }

    func testCurrentAlarmChoiceAndInheritedNote() {
        let own = event(5, calendarId: 1, title: "E", dateAt: "2026-11-10 09:00:00",
                        alarm: 30, alarmSource: "own")
        XCTAssertEqual(EventFormModel(calendars: [calendar(1, name: "A")], types: [], event: own).currentAlarmChoice, .minutes(30))

        let off = event(5, calendarId: 1, title: "E", dateAt: "2026-11-10 09:00:00",
                        alarm: nil, alarmSource: "own")
        XCTAssertEqual(EventFormModel(calendars: [calendar(1, name: "A")], types: [], event: off).currentAlarmChoice, .off)

        let inherited = event(5, calendarId: 1, title: "E", dateAt: "2026-11-10 09:00:00",
                              alarm: 0, alarmSource: "calendar")
        let model = EventFormModel(calendars: [calendar(1, name: "A")], types: [], event: inherited)
        XCTAssertEqual(model.currentAlarmChoice, .inherit)
        XCTAssertTrue(model.inheritedAlarmNote)

        let fromType = event(5, calendarId: 1, title: "E", dateAt: "2026-11-10 09:00:00",
                             alarm: 0, alarmSource: "type")
        XCTAssertTrue(EventFormModel(calendars: [calendar(1, name: "A")], types: [], event: fromType).inheritedAlarmNote)
    }

    // MARK: - Validación (AC11)

    func testValidationRules() {
        // general: título obligatorio
        XCTAssertEqual(generalModel().validationError(for: draft(title: "  ")), "El título es obligatorio")
        XCTAssertNil(generalModel().validationError(for: draft(title: "Reunión")))

        // cumpleaños: nombre obligatorio (título oculto), nombre ≤ max
        let birthday = birthdayModel()
        XCTAssertEqual(birthday.validationError(for: draft(title: nil, details: EventDetails(name: " "))),
                       "El nombre es obligatorio")
        XCTAssertNil(birthday.validationError(for: draft(title: nil, details: EventDetails(name: "Ana", year: 1990))))

        let short = birthdayModel(nameMax: 5)
        XCTAssertEqual(short.validationError(for: draft(title: nil, details: EventDetails(name: "abcdef"))),
                       "El nombre no puede superar 5 caracteres")

        // fecha obligatoria
        XCTAssertEqual(generalModel().validationError(for: draft(title: "R", dateAt: " ")), "La fecha es obligatoria")

        // año 1900..actual
        let badYear = draft(title: "R", details: EventDetails(name: "Ana", year: 2027))
        XCTAssertEqual(generalModel().validationError(for: badYear, nowYear: 2026),
                       "El año debe estar entre 1900 y 2026")
        XCTAssertNil(generalModel().validationError(for: draft(title: "R", details: EventDetails(name: "Ana", year: 1900)), nowYear: 2026))

        // notas ≤ 2000
        let longNotes = draft(title: "R", notes: String(repeating: "a", count: 2001))
        XCTAssertEqual(generalModel().validationError(for: longNotes), "Las notas no pueden superar 2000 caracteres")

        // details serializado ≤ 4096 bytes
        let big = draft(title: "R", details: EventDetails(name: "Ana", extra: ["blob": .string(String(repeating: "x", count: 5000))]))
        XCTAssertEqual(generalModel().validationError(for: big), "Los detalles son demasiado grandes")

        // fin ≥ inicio y recurrence_until ≥ inicio
        XCTAssertEqual(generalModel().validationError(for: draft(title: "R", endDate: "2026-11-05")),
                       "La fecha de fin no puede ser anterior al inicio")
        XCTAssertEqual(generalModel().validationError(for: draft(title: "R", recurrenceUntil: "2026-11-05")),
                       "El límite de repetición no puede ser anterior al inicio")
    }

    // MARK: - «Cumple N»

    func testAgeLabel() {
        XCTAssertEqual(EventFormModel.ageLabel(birthYear: 1990, in: 2026), "Cumple 36")
        XCTAssertEqual(EventFormModel.ageLabel(birthYear: 2026, in: 2026), nil)
        XCTAssertEqual(EventFormModel.ageLabel(birthYear: 2027, in: 2026), nil)
    }

    // MARK: - Título de Cumpleaños (A4)

    func testBirthdayTitleTemplatePrecedence() {
        let calendarWithTemplate = calendar(1, name: "Cumpleaños", type: "birthday",
                                            defaults: CalendarDefaults(titleTemplate: "Cumple de {name}"))
        // plantilla del calendario gana a la del tipo
        XCTAssertEqual(EventFormModel.birthdayTitle(name: "Ana", calendar: calendarWithTemplate,
                                                    type: birthdayType(), original: nil), "Cumple de Ana")
        // solo la del tipo
        XCTAssertEqual(EventFormModel.birthdayTitle(name: "Ana", calendar: calendar(1, name: "Cumpleaños", type: "birthday"),
                                                    type: birthdayType(), original: nil), "Cumpleaños de Ana")
    }

    func testBirthdayTitleWithoutTemplate() {
        let original = event(5, calendarId: 1, title: "Cumpleaños de Ana", dateAt: "1990-06-01 09:00:00",
                             details: EventDetails(name: "Ana", year: 1990))
        let plainType = type("birthday", fields: [field("name", .text, required: true, max: 100)])
        // nombre sin cambios → título original
        XCTAssertEqual(EventFormModel.birthdayTitle(name: "Ana", calendar: calendar(1, name: "C", type: "birthday"),
                                                    type: plainType, original: original), "Cumpleaños de Ana")
        // nombre cambiado → el nombre
        XCTAssertEqual(EventFormModel.birthdayTitle(name: "Bea", calendar: calendar(1, name: "C", type: "birthday"),
                                                    type: plainType, original: original), "Bea")
        // persona elegida: el nombre es el del miembro
        XCTAssertEqual(EventFormModel.birthdayTitle(name: "Carlos", calendar: calendar(1, name: "C", type: "birthday"),
                                                    type: plainType, original: nil), "Carlos")
    }

    // MARK: - Draft → request

    func testCreateRequestOmitsNewKeysForGeneral() {
        let req = EventFormModel.createRequest(draft: draft(title: "Reunión", alarmChoice: .minutes(10)))
        XCTAssertEqual(req.title, "Reunión")
        XCTAssertEqual(req.alarm, 10)
        XCTAssertNil(req.all_day)
        XCTAssertNil(req.recurrence)
        XCTAssertNil(req.recurrence_until)
        XCTAssertNil(req.notes)
        XCTAssertNil(req.details)
        XCTAssertNil(req.alarm_off)
        let body = json(req)
        XCTAssertFalse(body.contains("all_day"))
        XCTAssertFalse(body.contains("notes"))
        XCTAssertFalse(body.contains("details"))
    }

    func testCreateRequestWithNewKeysAndAlarmOff() {
        let req = EventFormModel.createRequest(draft: draft(
            title: "Cumpleaños", allDay: true, recurrence: "yearly", recurrenceUntil: "2040-06-01",
            notes: "tarta", details: EventDetails(name: "Ana", year: 1990), alarmChoice: .off
        ))
        XCTAssertEqual(req.all_day, true)
        XCTAssertEqual(req.recurrence, "yearly")
        XCTAssertEqual(req.recurrence_until, "2040-06-01")
        XCTAssertEqual(req.notes, "tarta")
        XCTAssertEqual(req.details?.name, "Ana")
        XCTAssertNil(req.alarm)
        XCTAssertEqual(req.alarm_off, true)
    }

    func testCreateBirthdayOmitsTitle() {
        let req = EventFormModel.createRequest(draft: draft(title: nil, details: EventDetails(name: "Ana", year: 1990)))
        XCTAssertNil(req.title)
        XCTAssertFalse(json(req).contains("\"title\""))
    }

    func testUpdateRequestCarriesTitleAndLeavesAlarmOut() {
        let original = event(5, calendarId: 1, title: "Cumpleaños de Ana", dateAt: "1990-06-01 09:00:00",
                             recurrence: "yearly", details: EventDetails(name: "Ana", year: 1990))
        let title = EventFormModel.birthdayTitle(name: "Ana", calendar: calendar(1, name: "C", type: "birthday", defaults: CalendarDefaults(titleTemplate: "Cumple {name}")),
                                                 type: birthdayType(), original: original)
        let req = EventFormModel.updateRequest(
            draft: draft(title: title, dateAt: "1990-06-01 09:00:00", notes: "tarta",
                         details: EventDetails(name: "Ana", year: 1990), alarmChoice: .minutes(0)),
            editing: original
        )
        XCTAssertEqual(req.title, "Cumple Ana")
        XCTAssertFalse(req.title.contains("tarta")) // notas fuera del título (Q2/A4)
        XCTAssertNil(req.alarm) // el aviso va por PATCH event/alarm
        XCTAssertNil(req.alarm_off)
    }

    func testUpdateRequestOmitsUnchangedAllDayAndRecurrence() {
        // R3-01/R3-02: evento general no-recurrente y sin todo el día editado sin tocar esas filas.
        // El draft se construye con el mismo código puro que usa la vista (draftAllDay/draftRecurrence),
        // no con valores manuales nil.
        let original = event(5, calendarId: 1, title: "Reunión", dateAt: "2026-11-10 09:00:00")
        let model = EventFormModel(calendars: [calendar(1, name: "Familia")], types: [], event: original)
        let config = model.config
        let isRoutine = original.routine_id != nil
        let draft = EventDraft(
            calendarId: 1, title: "Reunión", dateAt: "2026-11-10 09:00:00", personIds: [],
            allDay: EventFormModel.draftAllDay(config: config, isRoutineSession: isRoutine,
                                                event: original, allDay: original.isAllDay),
            recurrence: EventFormModel.draftRecurrence(config: config, isRoutineSession: isRoutine,
                                                       event: original, recurrence: original.recurrence)
        )
        let req = EventFormModel.updateRequest(draft: draft, editing: original)
        XCTAssertNil(req.all_day)
        XCTAssertNil(req.recurrence)
        let body = json(req)
        XCTAssertFalse(body.contains("all_day"))
        XCTAssertFalse(body.contains("recurrence"))
    }

    func testUpdateRequestSendsChangedAllDayAndRecurrence() {
        // R3-01: al tocar «Todo el día» o «Se repite» sí se mandan (no sobre-omitir).
        let original = event(5, calendarId: 1, title: "Reunión", dateAt: "2026-11-10 09:00:00",
                             recurrence: "yearly")
        let model = EventFormModel(calendars: [calendar(1, name: "Familia")], types: [], event: original)
        let config = model.config
        let isRoutine = original.routine_id != nil
        let draft = EventDraft(
            calendarId: 1, title: "Reunión", dateAt: "2026-11-10 09:00:00", personIds: [],
            allDay: EventFormModel.draftAllDay(config: config, isRoutineSession: isRoutine,
                                                event: original, allDay: true),
            recurrence: EventFormModel.draftRecurrence(config: config, isRoutineSession: isRoutine,
                                                       event: original, recurrence: nil)
        )
        let req = EventFormModel.updateRequest(draft: draft, editing: original)
        XCTAssertEqual(req.all_day, true)
        XCTAssertEqual(req.recurrence, "") // quitar la repetición existente
        let body = json(req)
        XCTAssertTrue(body.contains("all_day"))
        XCTAssertTrue(body.contains("recurrence"))
    }

    func testAlarmRequestMapsChoice() {
        XCTAssertEqual(EventFormModel.alarmRequest(eventId: 5, choice: .inherit),
                       SetEventAlarmRequest(event_id: 5, alarm: nil, alarm_off: nil))
        XCTAssertEqual(EventFormModel.alarmRequest(eventId: 5, choice: .off),
                       SetEventAlarmRequest(event_id: 5, alarm: nil, alarm_off: true))
        XCTAssertEqual(EventFormModel.alarmRequest(eventId: 5, choice: .minutes(30)),
                       SetEventAlarmRequest(event_id: 5, alarm: 30, alarm_off: nil))
    }

    // MARK: - Ancla (A8)

    func testModelUsesAnchorNotOccurrence() {
        let anchor = event(5, calendarId: 1, title: "Cumpleaños de Ana", dateAt: "1990-06-01 09:00:00",
                           recurrence: "yearly", alarm: 0, alarmSource: "type",
                           details: EventDetails(name: "Ana", year: 1990))
        let occurrence = event(5, calendarId: 1, title: "Cumpleaños de Ana", dateAt: "2026-06-01 09:00:00",
                               recurrence: "yearly", occurrenceDate: "2026-06-01")
        let model = EventFormModel(calendars: [calendar(1, name: "Cumpleaños", type: "birthday")],
                                   types: [birthdayType()], event: anchor)
        XCTAssertEqual(model.event?.date_at, "1990-06-01 09:00:00") // el ancla, no la ocurrencia
        XCTAssertNotEqual(model.event?.date_at, occurrence.date_at)
        XCTAssertEqual(model.config, .birthday(nameMax: 100))
    }

    // MARK: - Último calendario usado (A9)

    func testLastCalendarStore() {
        let suite = "test-last-calendar-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LastCalendarStore(defaults: defaults)
        XCTAssertNil(store.lastCalendarId(userId: 1, homeId: 2))
        store.remember(calendarId: 7, userId: 1, homeId: 2)
        XCTAssertEqual(store.lastCalendarId(userId: 1, homeId: 2), 7)
        // aislado por usuario y hogar
        XCTAssertNil(store.lastCalendarId(userId: 2, homeId: 2))
        XCTAssertNil(store.lastCalendarId(userId: 1, homeId: 3))
    }
}

import Foundation

/// Elección del aviso propio del evento (Q1/A1): heredar del calendario/tipo, «sin aviso» o N
/// minutos antes. El aviso del evento para todos (`event_alarm`) no se expone en esta fase.
public enum EventAlarmChoice: Equatable, Sendable {
    case inherit
    case off
    case minutes(Int)

    /// Minutos para el contrato (`alarm`); `nil` en `inherit` y `off`.
    public var minutes: Int? {
        if case .minutes(let n) = self { return n }
        return nil
    }
}

/// Opción del menú de aviso (A2): minutos y etiqueta legible.
public struct EventAlarmOption: Equatable, Sendable {
    public let minutes: Int
    public let label: String
}

/// Configuración del formulario según el tipo de calendario (0056/0058). `birthday` reconfigura el
/// formulario como hoy (nombre, persona y año); un tipo con `fields` (0058) → `.fields` con sus
/// campos y plantilla de título; catálogo caído, tipo desconocido o `fields` vacío (A11) → `.general`.
public enum EventFormConfig: Equatable, Sendable {
    case general
    case birthday(nameMax: Int)
    /// 0058: formulario genérico por `fields` del tipo. `titleTemplate`: el backend genera el
    /// título desde la plantilla, así que el campo título es opcional; sin plantilla se exige.
    case fields(code: String, fields: [CalendarTypeField], titleTemplate: String?)

    public var isBirthday: Bool {
        if case .birthday = self { return true }
        return false
    }

    /// Máximo del campo nombre (100 por defecto).
    public var nameMax: Int {
        if case .birthday(let max) = self { return max }
        return 100
    }

    /// Campos de details del tipo (0058), sin el marcador `end_date` (el fin va en su columna).
    public var detailFields: [CalendarTypeField] {
        if case .fields(_, let fields, _) = self { return fields.filter { $0.type != .endDate } }
        return []
    }

    /// Fin obligatorio (0058): el marcador `end_date` con `endRequired == true`.
    public var endDateRequired: Bool {
        if case .fields(_, let fields, _) = self {
            return fields.first(where: { $0.type == .endDate })?.endRequired == true
        }
        return false
    }
}

/// Lógica pura del formulario de evento, sin SwiftUI (la vista solo lo pinta). Configura el
/// formulario por tipo (desde `fields`), resuelve el calendario elegido, valida (AC11) y convierte
/// el borrador en las requests del contrato. El título de Cumpleaños se calcula aquí (A4).
public struct EventFormModel {
    public let calendars: [CalendarEntry]
    public let types: [CalendarTypeEntry]
    /// Evento ancla (A8): en series y ocurrencias es el resultado de `GET event/detail`, no la fila.
    public let event: EventEntry?
    /// Calendario fijado al abrir el formulario desde un calendario.
    public let fixedCalendarId: Int?
    /// Último calendario usado (A9), solo el id.
    public let lastCalendarId: Int?

    public init(
        calendars: [CalendarEntry],
        types: [CalendarTypeEntry],
        event: EventEntry?,
        fixedCalendarId: Int? = nil,
        lastCalendarId: Int? = nil
    ) {
        self.calendars = calendars
        self.types = types
        self.event = event
        self.fixedCalendarId = fixedCalendarId
        self.lastCalendarId = lastCalendarId
    }

    /// Calendarios que el usuario puede editar (menú de alta).
    public var editableCalendars: [CalendarEntry] {
        calendars.filter(\.canEdit)
    }

    /// Calendario elegido: fijado > el del evento (edición) > último usado > primer editable.
    public var selectedCalendar: CalendarEntry? {
        for id in [fixedCalendarId, event?.calendar_id] {
            if let id, let calendar = calendars.first(where: { $0.id == id }) {
                return calendar
            }
        }
        if let lastCalendarId, let calendar = editableCalendars.first(where: { $0.id == lastCalendarId }) {
            return calendar
        }
        return editableCalendars.first
    }

    public var selectedCalendarId: Int? { selectedCalendar?.id }

    /// Tipo del calendario elegido (del catálogo); nil si no hay catálogo o el código no existe (A11).
    public var resolvedType: CalendarTypeEntry? {
        guard let code = selectedCalendar?.type else { return nil }
        return types.first(where: { $0.code == code })
    }

    /// Configuración por tipo desde `fields` (0058). Cumpleaños igual que hoy: solo si el tipo
    /// resuelto es `birthday` y su `fields` tiene un campo `name` de texto. Un tipo con `fields`
    /// no vacío → `.fields`; catálogo caído, tipo desconocido o `fields` vacío → formulario general.
    public var config: EventFormConfig {
        guard let type = resolvedType, let fields = type.fields, !fields.isEmpty else {
            return .general
        }
        if type.code == "birthday", fields.contains(where: { $0.key == "name" && $0.type == .text }) {
            return .birthday(nameMax: fields.first(where: { $0.key == "name" })?.max ?? 100)
        }
        let template = type.defaults?.titleTemplate ?? ""
        return .fields(code: type.code, fields: fields, titleTemplate: template.isEmpty ? nil : template)
    }

    /// Defaults efectivos del calendario elegido (0058): los del tipo con los del calendario
    /// encima (espejo de `fn_calendar_defaults`, 0056; un valor ausente en el calendario no pisa
    /// al tipo). `nil` si ni calendario ni tipo traen defaults.
    public var effectiveDefaults: CalendarDefaults? {
        let typeDefaults = resolvedType?.defaults
        let calendarDefaults = selectedCalendar?.defaults
        guard var merged = typeDefaults ?? calendarDefaults else { return nil }
        guard let calendarDefaults else { return merged }
        if let recurrence = calendarDefaults.recurrence { merged.recurrence = recurrence }
        if let allDay = calendarDefaults.allDay { merged.allDay = allDay }
        if case .absent = calendarDefaults.alarm {} else { merged.alarm = calendarDefaults.alarm }
        if let template = calendarDefaults.titleTemplate { merged.titleTemplate = template }
        return merged
    }

    /// Estado inicial de «Todo el día» en el alta (0058): default del calendario/tipo; false si nada.
    public var initialAllDay: Bool { effectiveDefaults?.allDay ?? false }

    /// Estado inicial de «Se repite» en el alta (0058): default del calendario/tipo; nil = nunca.
    public var initialRecurrence: String? { effectiveDefaults?.recurrence }

    /// Nota «Todos los del calendario reciben este aviso»: solo al heredar de calendar/type (A1).
    public var inheritedAlarmNote: Bool {
        guard let source = event?.alarm_source else { return false }
        return source == "calendar" || source == "type"
    }

    /// Elección de aviso actual del ancla (para inicializar el formulario).
    public var currentAlarmChoice: EventAlarmChoice {
        guard let event else { return .inherit }
        if event.alarm_source == "own" {
            if let alarm = event.alarm { return .minutes(alarm) }
            return .off
        }
        return .inherit
    }

    /// Opciones de aviso según A2 (todo el día o con hora).
    public static func alarmOptions(allDay: Bool) -> [EventAlarmOption] {
        let minutes: [Int] = allDay ? [0, 1440, 2880, 10080] : [0, 5, 10, 15, 30, 60, 120, 1440]
        return minutes.map { EventAlarmOption(minutes: $0, label: alarmLabel(minutes: $0, allDay: allDay)) }
    }

    private static func alarmLabel(minutes: Int, allDay: Bool) -> String {
        switch (allDay, minutes) {
        case (true, 0): return "El mismo día"
        case (false, 0): return "A la hora"
        case (_, 60): return "1 h antes"
        case (_, 120): return "2 h antes"
        case (_, 1440): return "1 día antes"
        case (true, 2880): return "2 días antes"
        case (true, 10080): return "1 semana antes"
        default: return "\(minutes) min antes"
        }
    }

    /// Etiqueta del aviso por defecto de un tipo (T10, 0058): valores no estándar como 780
    /// (Colegio: ancla 9:00 → 20:00 del día anterior) se pintan con su equivalente legible; el
    /// resto usa la etiqueta estándar. `nil` si el tipo no define aviso (hereda) o lo apaga.
    public static func typeAlarmLabel(minutes: Int?, allDay: Bool) -> String? {
        guard let minutes else { return nil }
        if allDay, minutes == 780 { return "Día antes, 20:00" }
        return alarmLabel(minutes: minutes, allDay: allDay)
    }

    /// Personas elegibles para un campo `person` (T12, 0058): con `kind == "pet"` solo mascotas
    /// del hogar; el resto de campos admite a cualquiera.
    public static func eligiblePersons(for field: CalendarTypeField, persons: [PersonEntry]) -> [PersonEntry] {
        guard field.kind == "pet" else { return persons }
        return persons.filter { $0.kind == "pet" }
    }

    /// Número de un texto de campo (T12): acepta coma o punto decimal; nil si no parsea.
    public static func numberValue(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    /// Estado inicial de los campos al editar (T12, 0058): textos por clave y persona elegida por
    /// clave. Los números del `details` alimentan ambos canales: cada tipo de campo lee solo el
    /// suyo (`text`/`number`/`year` → textos, `person` → personas), y así la edición funciona
    /// aunque el catálogo llegue después del estado inicial.
    public static func initialFieldState(details: EventDetails?) -> (texts: [String: String], persons: [String: Int]) {
        var texts: [String: String] = [:]
        var persons: [String: Int] = [:]
        guard let details else { return (texts, persons) }
        if let name = details.name { texts["name"] = name }
        if let year = details.year { texts["year"] = String(year) }
        if let personId = details.person_id { persons["person_id"] = personId }
        for (key, value) in details.extra {
            switch value {
            case .string(let text): texts[key] = text
            case .number(let number):
                texts[key] = number == number.rounded() ? String(Int(number)) : String(number)
                if let id = Int(exactly: number) { persons[key] = id }
            default: break
            }
        }
        return (texts, persons)
    }

    /// `details` desde el estado de los campos (T12, 0058): `name`/`person_id`/`year` van a sus
    /// claves tipadas, el resto a `extra`. Un `number` que no parsea viaja como string (la
    /// validación de `fields` lo rechaza con su etiqueta). El marcador `end_date` no es un detail
    /// (el fin va en su columna). nil si ningún campo lleva valor.
    public static func fieldDetails(fields: [CalendarTypeField], texts: [String: String],
                                    persons: [String: Int]) -> EventDetails? {
        var details = EventDetails()
        for field in fields where field.type != .endDate {
            let text = (texts[field.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            switch field.type {
            case .text:
                guard !text.isEmpty else { continue }
                if field.key == "name" { details.name = text } else { details.extra[field.key] = .string(text) }
            case .number:
                guard !text.isEmpty else { continue }
                details.extra[field.key] = numberValue(from: text).map { .number($0) } ?? .string(text)
            case .year:
                guard !text.isEmpty, let year = Int(text) else { continue }
                if field.key == "year" { details.year = year } else { details.extra[field.key] = .number(Double(year)) }
            case .person:
                guard let id = persons[field.key] else { continue }
                if field.key == "person_id" { details.person_id = id } else { details.extra[field.key] = .number(Double(id)) }
            case .endDate, .unknown:
                continue
            }
        }
        let empty = details.name == nil && details.person_id == nil && details.year == nil && details.extra.isEmpty
        return empty ? nil : details
    }

    /// «Cumple N» para un año de nacimiento en el año de la fecha elegida; nil si N ≤ 0.
    public static func ageLabel(birthYear: Int, in year: Int) -> String? {
        let age = year - birthYear
        guard age > 0 else { return nil }
        return "Cumple \(age)"
    }

    /// Título de un Cumpleaños (A4): plantilla del calendario > del tipo, con `{name}` sustituido; sin
    /// plantilla (catálogo caído, A11), título original si el nombre no cambió, si no el nombre.
    /// Nunca vacío (el nombre es obligatorio, AC11).
    public static func birthdayTitle(name: String, calendar: CalendarEntry?, type: CalendarTypeEntry?, original: EventEntry?) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var template: String?
        if let t = calendar?.defaults?.titleTemplate, !t.isEmpty {
            template = t
        } else if let t = type?.defaults?.titleTemplate, !t.isEmpty {
            template = t
        }
        if let template, !trimmed.isEmpty {
            return template.replacingOccurrences(of: "{name}", with: trimmed)
        }
        if let original, trimmed == (original.details?.name ?? ""), !original.title.isEmpty {
            return original.title
        }
        return trimmed.isEmpty ? (original?.title ?? "") : trimmed
    }

    /// Validación de entrada (AC11; por `fields` del tipo en 0058). `nowYear` para el año (tests
    /// deterministas).
    public func validationError(for draft: EventDraft, nowYear: Int = Calendar.current.component(.year, from: Date())) -> String? {
        let title = (draft.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch config {
        case .birthday(let nameMax):
            let name = (draft.details?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty {
                return "El nombre es obligatorio"
            }
            if name.codepointCount > nameMax {
                return "El nombre no puede superar \(nameMax) caracteres"
            }
        case .fields(_, _, let template):
            // Con plantilla de título el backend lo genera (0056); sin ella, obligatorio como hoy.
            if title.isEmpty && (template ?? "").isEmpty {
                return "El título es obligatorio"
            }
            if let error = fieldError(for: draft) {
                return error
            }
        case .general:
            if title.isEmpty {
                return "El título es obligatorio"
            }
        }
        if draft.dateAt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "La fecha es obligatoria"
        }
        if let year = draft.details?.year, !(1900...nowYear).contains(year) {
            return "El año debe estar entre 1900 y \(nowYear)"
        }
        if let notes = draft.notes, notes.codepointCount > 2000 {
            return "Las notas no pueden superar 2000 caracteres"
        }
        if let details = draft.details, Self.encodedDetailsSize(details) > 4096 {
            return "Los detalles son demasiado grandes"
        }
        let startDay = String(draft.dateAt.prefix(10))
        if let endDate = draft.endDate, !endDate.isEmpty, endDate < startDay {
            return "La fecha de fin no puede ser anterior al inicio"
        }
        if let until = draft.recurrenceUntil, !until.isEmpty, until < startDay {
            return "El límite de repetición no puede ser anterior al inicio"
        }
        return nil
    }

    /// Validación por `fields` del tipo (0058): obligatorios con su `label`, longitud de `text`,
    /// `number` 0..1e9 (como `fn_validate_event_details`), `person` con id válido y el fin
    /// obligatorio del marcador `end_date` (lee `endRequired`, nunca `required`).
    private func fieldError(for draft: EventDraft) -> String? {
        for field in config.detailFields {
            let value = Self.detailValue(draft.details, key: field.key)
            if Self.isEmptyDetail(value) {
                if field.required == true {
                    return "\(field.label ?? field.key) es obligatorio"
                }
                continue
            }
            let name = field.label ?? field.key
            switch field.type {
            case .text:
                if case .string(let text)? = value, text.codepointCount > (field.max ?? 100) {
                    return "\(name) no puede superar \(field.max ?? 100) caracteres"
                }
            case .number:
                switch value {
                case .number(let n)?:
                    if n < 0 || n > 1e9 {
                        return "\(name) debe ser un número entre 0 y 1000000000"
                    }
                default:
                    return "\(name) debe ser un número"
                }
            case .person:
                switch value {
                case .number(let n)?:
                    if n != n.rounded() || n < 1 {
                        return "\(name) no es válido"
                    }
                default:
                    return "\(name) no es válido"
                }
            case .year, .endDate, .unknown:
                break
            }
        }
        if config.endDateRequired,
           (draft.endDate ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "La fecha de fin es obligatoria"
        }
        return nil
    }

    /// Valor de `details` para una clave de `fields`: las tres claves tipadas de 0056 (`name`,
    /// `person_id`, `year`) y el resto desde `extra`.
    private static func detailValue(_ details: EventDetails?, key: String) -> JSONValue? {
        guard let details else { return nil }
        switch key {
        case "name": return details.name.map { .string($0) }
        case "person_id": return details.person_id.map { .number(Double($0)) }
        case "year": return details.year.map { .number(Double($0)) }
        default: return details.extra[key]
        }
    }

    /// Un valor de details cuenta como vacío si falta o es un texto en blanco (mismo criterio que
    /// `fn_validate_event_details`).
    private static func isEmptyDetail(_ value: JSONValue?) -> Bool {
        switch value {
        case nil, .null: return true
        case .string(let text): return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: return false
        }
    }

    private static func encodedDetailsSize(_ details: EventDetails) -> Int {
        (try? JSONEncoder().encode(details).count) ?? 0
    }

    /// `all_day` del borrador (draft real de la vista). `nil` = se omite. En edición se omite si no
    /// cambió respecto al ancla (mismo patrón que `draftNotes`): un evento general editado sin tocar
    /// «Todo el día» no manda `all_day`.
    public static func draftAllDay(config: EventFormConfig, isRoutineSession: Bool, event: EventEntry?, allDay: Bool) -> Bool? {
        if config.isBirthday { return true }
        guard !isRoutineSession else { return nil }
        if event == nil { return allDay ? true : nil }
        return allDay == event?.isAllDay ? nil : allDay
    }

    /// `recurrence` del borrador (draft real de la vista). `nil` = se omite. En edición se omite si
    /// no cambió; `""` quita la repetición (el usuario eligió «Nunca» sobre una que existía).
    public static func draftRecurrence(config: EventFormConfig, isRoutineSession: Bool, event: EventEntry?, recurrence: String?) -> String? {
        if config.isBirthday { return "yearly" }
        guard !isRoutineSession else { return nil }
        if event == nil { return recurrence }
        if recurrence == event?.recurrence { return nil }
        return recurrence ?? ""
    }

    /// `EventDraft` → `CreateEventRequest`. El título nil (alta de Cumpleaños) se omite (A4); el
    /// resto de claves nuevas solo si el borrador las lleva (backend antiguo: body idéntico al de hoy).
    public static func createRequest(draft: EventDraft) -> CreateEventRequest {
        CreateEventRequest(
            calendar_id: draft.calendarId,
            title: draft.title,
            date_at: draft.dateAt,
            alarm: draft.alarmChoice.minutes,
            person_ids: draft.personIds,
            end_date: draft.endDate,
            all_day: draft.allDay,
            recurrence: draft.recurrence,
            recurrence_until: draft.recurrenceUntil,
            notes: draft.notes,
            details: draft.details,
            alarm_off: draft.alarmChoice == .off ? true : nil
        )
    }

    /// `EventDraft` → `UpdateEventRequest`. El aviso no va aquí: se manda aparte con `alarmRequest`.
    public static func updateRequest(draft: EventDraft, editing: EventEntry) -> UpdateEventRequest {
        UpdateEventRequest(
            id: editing.id,
            title: draft.title ?? editing.title,
            date_at: draft.dateAt,
            alarm: nil,
            person_ids: draft.personIds,
            end_date: draft.endDate,
            sendEndDate: editing.routine_id == nil,
            all_day: draft.allDay,
            recurrence: draft.recurrence,
            recurrence_until: draft.recurrenceUntil,
            notes: draft.notes,
            details: draft.details
        )
    }

    /// Aviso propio en edición (`PATCH event/alarm`): null = heredar, `alarm_off` = sin aviso, N = minutos.
    public static func alarmRequest(eventId: Int, choice: EventAlarmChoice) -> SetEventAlarmRequest {
        SetEventAlarmRequest(
            event_id: eventId,
            alarm: choice.minutes,
            alarm_off: choice == .off ? true : nil
        )
    }
}

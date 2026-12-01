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

/// Configuración del formulario según el tipo de calendario (0056). Solo `birthday` reconfigura el
/// formulario (nombre, persona y año); cualquier otro tipo, un `fields` vacío o el catálogo caído
/// (A11) → `.general`.
public enum EventFormConfig: Equatable, Sendable {
    case general
    case birthday(nameMax: Int)

    public var isBirthday: Bool {
        if case .birthday = self { return true }
        return false
    }

    /// Máximo del campo nombre (100 por defecto).
    public var nameMax: Int {
        if case .birthday(let max) = self { return max }
        return 100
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

    /// Configuración por tipo desde `fields`. Cumpleaños solo si el tipo resuelto es `birthday` y su
    /// `fields` tiene un campo `name` de texto; si no, formulario general.
    public var config: EventFormConfig {
        guard let type = resolvedType, type.code == "birthday",
              let fields = type.fields,
              fields.contains(where: { $0.key == "name" && $0.type == .text }) else {
            return .general
        }
        return .birthday(nameMax: fields.first(where: { $0.key == "name" })?.max ?? 100)
    }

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

    /// Validación de entrada (AC11). `nowYear` para el año (tests deterministas).
    public func validationError(for draft: EventDraft, nowYear: Int = Calendar.current.component(.year, from: Date())) -> String? {
        let title = (draft.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if config.isBirthday {
            let name = (draft.details?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty {
                return "El nombre es obligatorio"
            }
            if name.codepointCount > config.nameMax {
                return "El nombre no puede superar \(config.nameMax) caracteres"
            }
        } else if title.isEmpty {
            return "El título es obligatorio"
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

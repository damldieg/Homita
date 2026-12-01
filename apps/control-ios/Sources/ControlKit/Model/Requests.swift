import Foundation

// DTOs de escritura del contrato PHP. Claves snake_case literales (sin key strategies); los
// opcionales ausentes se omiten del JSON (igual que Gson en Android). En GET nunca van body:
// los filtros se mandan como query (desviación 9: el runtime de Edge descarta body en GET).

// MARK: - Usuario

public struct AuthRequest: Encodable, Equatable {
    public let email: String
    public let password: String

    public init(email: String, password: String) {
        self.email = email
        self.password = password
    }
}

public struct RegisterRequest: Encodable, Equatable {
    public let name: String
    public let email: String
    public let password: String
    /// Código de invitación (0023). Nil → registro con creación; se omite del JSON.
    public let invitationCode: String?

    public init(name: String, email: String, password: String, invitationCode: String? = nil) {
        self.name = name
        self.email = email
        self.password = password
        self.invitationCode = invitationCode
    }

    enum CodingKeys: String, CodingKey {
        case name, email, password
        case invitationCode = "invitation_code"
    }
}

public struct UpdateProfileRequest: Encodable, Equatable {
    public let name: String
    public let email: String
    public let password: String?

    public init(name: String, email: String, password: String?) {
        self.name = name
        self.email = email
        self.password = password
    }
}

// MARK: - Calendarios

public struct CreateCalendarRequest: Encodable, Equatable {
    public let name: String
    public let color: String
    public let widget: Bool
    public let dashboard: Bool
    /// Código del tipo del calendario (0056). `nil` = se omite (backend antiguo: body idéntico al
    /// de hoy; el servidor guarda `general`).
    public let type: String?
    /// Compartición `"home"` (0056). `nil` = se omite (solo yo).
    public let share: String?

    public init(name: String, color: String, widget: Bool, dashboard: Bool, type: String? = nil, share: String? = nil) {
        self.name = name
        self.color = color
        self.widget = widget
        self.dashboard = dashboard
        self.type = type
        self.share = share
    }
}

public struct UpdateCalendarRequest: Encodable, Equatable {
    public let id: Int
    public let name: String
    public let color: String
    public let widget: Bool
    public let dashboard: Bool
    /// Defaults del calendario (0056); sustituye el objeto. `nil` = se omite (update de siempre).
    public let defaults: CalendarDefaults?

    public init(id: Int, name: String, color: String, widget: Bool, dashboard: Bool, defaults: CalendarDefaults? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.widget = widget
        self.dashboard = dashboard
        self.defaults = defaults
    }
}

public struct DeleteRequest: Encodable, Equatable {
    public let id: Int

    public init(id: Int) {
        self.id = id
    }
}

/// `POST calendar/convert` (0057): vista previa (`dry_run` true, default del servidor) o
/// conversión del tipo del calendario. `dry_run` nil = se omite (el servidor hace preview).
public struct ConvertCalendarRequest: Encodable, Equatable {
    public let calendar_id: Int
    public let type: String
    public let dry_run: Bool?

    public init(calendar_id: Int, type: String, dry_run: Bool? = nil) {
        self.calendar_id = calendar_id
        self.type = type
        self.dry_run = dry_run
    }
}

public struct CreateCalendarUserRequest: Encodable, Equatable {
    public let calendar_id: Int
    public let email: String

    public init(calendar_id: Int, email: String) {
        self.calendar_id = calendar_id
        self.email = email
    }
}

public struct DeleteCalendarUserRequest: Encodable, Equatable {
    public let calendar_id: Int
    public let user_id: Int

    public init(calendar_id: Int, user_id: Int) {
        self.calendar_id = calendar_id
        self.user_id = user_id
    }
}

/// `PATCH calendar/user` body `{calendar_id,user_id,can_edit}` (0029): permiso de un miembro.
public struct UpdateCalendarUserAccessRequest: Encodable, Equatable {
    public let calendar_id: Int
    public let user_id: Int
    public let can_edit: Bool

    public init(calendar_id: Int, user_id: Int, can_edit: Bool) {
        self.calendar_id = calendar_id
        self.user_id = user_id
        self.can_edit = can_edit
    }
}

// MARK: - Eventos

/// v1 sin "modo IA": `POST event/create` exige `title` + `date_at` (la Edge devuelve 400 si solo
/// llega `text`). `alarm` = null|0|10|20|30|40|60 minutos.
public struct CreateEventRequest: Encodable, Equatable {
    public let calendar_id: Int
    /// Título. `nil` = se omite (alta de Cumpleaños, A4: lo genera la plantilla del tipo).
    public let title: String?
    public let date_at: String
    public let alarm: Int?
    public let person_ids: [Int]
    /// Último día (`YYYY-MM-DD`, inclusive); `nil` se omite (= evento de un día).
    public let end_date: String?
    /// 0056: claves nuevas, codificadas solo si no son `nil` (backend antiguo: body idéntico al de
    /// hoy). `recurrence` `yearly`/`monthly`; `recurrence_until` `YYYY-MM-DD`; `notes` ≤ 2000;
    /// `details` objeto libre; `alarm_off` true = «sin aviso» (exige `alarm` null).
    public let all_day: Bool?
    public let recurrence: String?
    public let recurrence_until: String?
    public let notes: String?
    public let details: EventDetails?
    public let alarm_off: Bool?

    public init(
        calendar_id: Int, title: String?, date_at: String, alarm: Int?, person_ids: [Int],
        end_date: String? = nil, all_day: Bool? = nil, recurrence: String? = nil,
        recurrence_until: String? = nil, notes: String? = nil, details: EventDetails? = nil,
        alarm_off: Bool? = nil
    ) {
        self.calendar_id = calendar_id
        self.title = title
        self.date_at = date_at
        self.alarm = alarm
        self.person_ids = person_ids
        self.end_date = end_date
        self.all_day = all_day
        self.recurrence = recurrence
        self.recurrence_until = recurrence_until
        self.notes = notes
        self.details = details
        self.alarm_off = alarm_off
    }
}

public struct UpdateEventRequest: Encodable, Equatable {
    public let id: Int
    public let title: String
    public let date_at: String
    public let alarm: Int?
    public let person_ids: [Int]
    /// Valor de `end_date`; solo se envía si `sendEndDate` (RN-3).
    public let end_date: String?
    /// `false` = la clave `end_date` se omite y el servidor conserva el fin guardado (también para
    /// eventos de rutina, que no admiten fin). `true` con `end_date == nil` envía `"end_date":null`
    /// y borra el fin.
    public let sendEndDate: Bool
    /// 0056: claves nuevas, codificadas solo si no son `nil` (ausente = conserva en el servidor).
    /// `recurrence: ""` quita la repetición; `notes`/`details` solo se mandan si se tocan.
    public let all_day: Bool?
    public let recurrence: String?
    public let recurrence_until: String?
    public let notes: String?
    public let details: EventDetails?
    public let alarm_off: Bool?

    public init(id: Int, title: String, date_at: String, alarm: Int?, person_ids: [Int],
                end_date: String? = nil, sendEndDate: Bool = false,
                all_day: Bool? = nil, recurrence: String? = nil, recurrence_until: String? = nil,
                notes: String? = nil, details: EventDetails? = nil, alarm_off: Bool? = nil) {
        self.id = id
        self.title = title
        self.date_at = date_at
        self.alarm = alarm
        self.person_ids = person_ids
        self.end_date = end_date
        self.sendEndDate = sendEndDate
        self.all_day = all_day
        self.recurrence = recurrence
        self.recurrence_until = recurrence_until
        self.notes = notes
        self.details = details
        self.alarm_off = alarm_off
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, date_at, alarm, person_ids, end_date
        case all_day, recurrence, recurrence_until, notes, details, alarm_off
    }

    /// `alarm` nil se omite (como Gson); `end_date` va como `null` explícito cuando hay que borrarlo.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(date_at, forKey: .date_at)
        try container.encodeIfPresent(alarm, forKey: .alarm)
        try container.encode(person_ids, forKey: .person_ids)
        if sendEndDate {
            if let end_date {
                try container.encode(end_date, forKey: .end_date)
            } else {
                try container.encodeNil(forKey: .end_date)
            }
        }
        try container.encodeIfPresent(all_day, forKey: .all_day)
        try container.encodeIfPresent(recurrence, forKey: .recurrence)
        try container.encodeIfPresent(recurrence_until, forKey: .recurrence_until)
        try container.encodeIfPresent(notes, forKey: .notes)
        try container.encodeIfPresent(details, forKey: .details)
        try container.encodeIfPresent(alarm_off, forKey: .alarm_off)
    }
}

public struct SetEventAlarmRequest: Encodable, Equatable {
    public let event_id: Int
    public let alarm: Int?
    /// 0056: «sin aviso» propio (`alarm` null y `alarm_off: true`). `nil` = se omite.
    public let alarm_off: Bool?

    public init(event_id: Int, alarm: Int?, alarm_off: Bool? = nil) {
        self.event_id = event_id
        self.alarm = alarm
        self.alarm_off = alarm_off
    }
}

// MARK: - Rutinas

public struct CreateRoutineRequest: Encodable, Equatable {
    public let calendar_id: Int
    public let title: String
    public let frequency: String
    public let interval: Int
    public let days: [Int]
    public let time: String
    public let start_date: String
    public let end_date: String?
    public let active: Bool
    public let alarm: Int?
    public let person_ids: [Int]

    public init(
        calendar_id: Int, title: String, frequency: String, interval: Int, days: [Int], time: String,
        start_date: String, end_date: String?, active: Bool, alarm: Int?, person_ids: [Int]
    ) {
        self.calendar_id = calendar_id
        self.title = title
        self.frequency = frequency
        self.interval = interval
        self.days = days
        self.time = time
        self.start_date = start_date
        self.end_date = end_date
        self.active = active
        self.alarm = alarm
        self.person_ids = person_ids
    }
}

/// `PATCH routine/update` no lleva `alarm`: el aviso se cambia aparte con `PATCH routine/alarm`
/// (misma semántica que Android).
public struct UpdateRoutineRequest: Encodable, Equatable {
    public let id: Int
    public let title: String
    public let frequency: String
    public let interval: Int
    public let days: [Int]
    public let time: String
    public let start_date: String
    public let end_date: String?
    public let active: Bool
    public let person_ids: [Int]

    public init(
        id: Int, title: String, frequency: String, interval: Int, days: [Int], time: String,
        start_date: String, end_date: String?, active: Bool, person_ids: [Int]
    ) {
        self.id = id
        self.title = title
        self.frequency = frequency
        self.interval = interval
        self.days = days
        self.time = time
        self.start_date = start_date
        self.end_date = end_date
        self.active = active
        self.person_ids = person_ids
    }
}

public struct SetRoutineAlarmRequest: Encodable, Equatable {
    public let id: Int
    public let alarm: Int?

    public init(id: Int, alarm: Int?) {
        self.id = id
        self.alarm = alarm
    }
}

// MARK: - Personas

public struct CreatePersonRequest: Encodable, Equatable {
    public let name: String
    public let color: String

    public init(name: String, color: String) {
        self.name = name
        self.color = color
    }
}

public struct UpdatePersonRequest: Encodable, Equatable {
    public let id: Int
    public let name: String
    public let color: String

    public init(id: Int, name: String, color: String) {
        self.id = id
        self.name = name
        self.color = color
    }
}

// MARK: - Listas de tareas

public struct CreateTaskListRequest: Encodable, Equatable {
    public let name: String
    public let color: String?
    public let sort: String?
    public let widget: Bool?
    public let dashboard: Bool?
    /// Clave de idempotencia (UUID, 0035): el mismo valor reenviado devuelve la lista ya creada.
    /// nil = no se envía (comportamiento previo).
    public let client_request_id: String?

    public init(name: String, color: String?, sort: String?, widget: Bool?, dashboard: Bool?, client_request_id: String? = nil) {
        self.name = name
        self.color = color
        self.sort = sort
        self.widget = widget
        self.dashboard = dashboard
        self.client_request_id = client_request_id
    }
}

public struct UpdateTaskListRequest: Encodable, Equatable {
    public let id: Int
    public let name: String
    public let color: String
    public let sort: String
    public let widget: Bool?
    public let dashboard: Bool?

    public init(id: Int, name: String, color: String, sort: String, widget: Bool?, dashboard: Bool?) {
        self.id = id
        self.name = name
        self.color = color
        self.sort = sort
        self.widget = widget
        self.dashboard = dashboard
    }
}

public struct CreateTaskListUserRequest: Encodable, Equatable {
    public let task_list_id: Int
    public let email: String

    public init(task_list_id: Int, email: String) {
        self.task_list_id = task_list_id
        self.email = email
    }
}

public struct DeleteTaskListUserRequest: Encodable, Equatable {
    public let task_list_id: Int
    public let user_id: Int

    public init(task_list_id: Int, user_id: Int) {
        self.task_list_id = task_list_id
        self.user_id = user_id
    }
}

/// `PATCH task-list/user` body `{task_list_id,user_id,can_edit}` (0029): permiso de un miembro.
public struct UpdateTaskListUserAccessRequest: Encodable, Equatable {
    public let task_list_id: Int
    public let user_id: Int
    public let can_edit: Bool

    public init(task_list_id: Int, user_id: Int, can_edit: Bool) {
        self.task_list_id = task_list_id
        self.user_id = user_id
        self.can_edit = can_edit
    }
}

// MARK: - Tareas

public struct CreateTaskRequest: Encodable, Equatable {
    public let task_list_id: Int
    public let title: String
    /// Personas asignadas (0025). nil = no enviar; [] = ninguna.
    public let person_ids: [Int]?
    /// Clave de idempotencia (UUID, 0035): el mismo valor reenviado devuelve la tarea ya creada.
    /// nil = no se envía (comportamiento previo).
    public let client_request_id: String?
    /// Prioridad `alta`/`media`/`baja` (0037). nil = no se envía (el servidor guarda `media`).
    public let priority: String?

    public init(task_list_id: Int, title: String, person_ids: [Int]? = nil, client_request_id: String? = nil, priority: String? = nil) {
        self.task_list_id = task_list_id
        self.title = title
        self.person_ids = person_ids
        self.client_request_id = client_request_id
        self.priority = priority
    }
}

public struct UpdateTaskRequest: Encodable, Equatable {
    public let id: Int
    public let title: String
    /// Personas asignadas (0025). nil = no tocar las actuales; [] = quitar todas.
    public let person_ids: [Int]?
    /// Prioridad `alta`/`media`/`baja` (0037). nil = no se envía (el servidor conserva la actual).
    public let priority: String?
    /// Fecha límite `YYYY-MM-DD HH:MM:SS` en UTC (0041). nil = no tocar; "" = borrar la fecha.
    public let due_at: String?

    public init(id: Int, title: String, person_ids: [Int]? = nil, priority: String? = nil, due_at: String? = nil) {
        self.id = id
        self.title = title
        self.person_ids = person_ids
        self.priority = priority
        self.due_at = due_at
    }
}

public struct CompleteTaskRequest: Encodable, Equatable {
    public let id: Int
    public let completed: Bool

    public init(id: Int, completed: Bool) {
        self.id = id
        self.completed = completed
    }
}

public struct OrderTaskRequest: Encodable, Equatable {
    public let id: Int
    public let position: Int

    public init(id: Int, position: Int) {
        self.id = id
        self.position = position
    }
}

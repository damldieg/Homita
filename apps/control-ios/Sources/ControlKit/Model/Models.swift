import Foundation

// Modelos Codable que replican los shapes PHP del contrato (`supabase/migrations/0005_read_rpcs.sql`
// y `supabase/functions/api/usecases/*.ts`).
// Los nombres de propiedad van en snake_case a la imagen de `apps/control/.../Models.kt`: son el
// contrato literal (sin CodingKeys ni key strategies, cero riesgo de traducción). Los campos con
// formas tolerantes llegan como `FlexBool?`/`FlexInt?` (0/1 o bool JSON; legacy null).

/// Clave de codificación por nombre para los decode/encode manuales que conservan claves
/// desconocidas (`CalendarDefaults`/`EventDetails`).
private struct RawKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

// MARK: - Config y usuario

/// `GET config` → `{allow_registration: bool}`.
public struct ConfigResponse: Codable, Equatable {
    public let allow_registration: FlexBool?

    public var allowRegistration: Bool { allow_registration?.value ?? false }
}

/// `POST user/auth` y `POST user/create` → `{id,name,email,token,…}`; la Edge añade
/// `refresh_token` (desviación 5; en `user/create` desde el change permisos-edicion-registro-sesion).
public struct UserResponse: Codable, Equatable {
    public let id: Int
    public let name: String
    public let email: String
    public let token: String?
    public let refresh_token: String?
    public let created_at: String?
    public let updated_at: String?
}

// MARK: - Calendarios

/// `GET calendar` → `{id,name,color,token,created_at,updated_at,widget,dashboard,upcoming_event_count}`;
/// `GET calendar/detail` llega sin widget/dashboard/count (se tolera).
public struct CalendarEntry: Codable, Equatable {
    public let id: Int
    public let name: String
    public let color: String
    public let token: String?
    public let created_at: String?
    public let updated_at: String?
    public let widget: FlexBool?
    public let dashboard: FlexBool?
    public let upcoming_event_count: FlexInt?
    /// Permiso de edición del usuario actual (owner o `can_edit`, 0029). `nil` si el servidor aún
    /// no envía la clave: se asume edición para no ocultar acciones (el servidor decide igual).
    public let can_edit: FlexBool?
    /// Hogar del calendario (`calendar.home_id`, 0056). `nil` en cachés o servidores anteriores.
    public var home_id: Int? = nil
    /// Código del tipo del calendario (`calendar.type`, 0056; `general` por defecto). `nil` en
    /// servidores sin la clave.
    public var type: String? = nil
    /// Defaults propios del calendario (0056). `nil` si el servidor no envía la clave; `{}` si no
    /// hay defaults propios (se heredan del tipo).
    public var defaults: CalendarDefaults? = nil

    public var showsInWidget: Bool { widget?.value ?? true }
    public var showsInDashboard: Bool { dashboard?.value ?? true }
    public var upcomingEventCount: Int { upcoming_event_count?.value ?? 0 }
    public var canEdit: Bool { can_edit?.value ?? true }
}

/// `calendar.defaults` / `calendar_type.defaults` (0056): objeto con las claves opcionales
/// `recurrence`, `all_day`, `alarm` y `title_template`, más cualquier otra desconocida que se
/// conserva en `extra` (JSON crudo) para reenviarla al codificar (A6: `defaults` sustituye el
/// objeto, no debe perder claves). `alarm` es tri-estado: ausente / null (= sin aviso) / minutos.
public struct CalendarDefaults: Codable, Equatable, Sendable {
    /// Aviso por defecto: ausente (heredar del tipo), null (sin aviso) o minutos.
    public enum Alarm: Equatable, Sendable {
        case absent
        case off
        case minutes(Int)
    }

    public var recurrence: String?
    public var allDay: Bool?
    public var alarm: Alarm
    public var titleTemplate: String?
    /// Claves desconocidas (no `recurrence`/`all_day`/`alarm`/`title_template`), conservadas para
    /// reenviarlas al codificar.
    public var extra: [String: JSONValue]

    public init(
        recurrence: String? = nil,
        allDay: Bool? = nil,
        alarm: Alarm = .absent,
        titleTemplate: String? = nil,
        extra: [String: JSONValue] = [:]
    ) {
        self.recurrence = recurrence
        self.allDay = allDay
        self.alarm = alarm
        self.titleTemplate = titleTemplate
        self.extra = extra
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: RawKey.self)
        recurrence = try c.decodeIfPresent(String.self, forKey: RawKey(stringValue: "recurrence")!)
        allDay = try c.decodeIfPresent(Bool.self, forKey: RawKey(stringValue: "all_day")!)
        titleTemplate = try c.decodeIfPresent(String.self, forKey: RawKey(stringValue: "title_template")!)
        let alarmKey = RawKey(stringValue: "alarm")!
        if !c.contains(alarmKey) {
            alarm = .absent
        } else if try c.decodeNil(forKey: alarmKey) {
            alarm = .off
        } else {
            alarm = .minutes(try c.decode(Int.self, forKey: alarmKey))
        }
        let known: Set<String> = ["recurrence", "all_day", "alarm", "title_template"]
        var extra: [String: JSONValue] = [:]
        for key in c.allKeys where !known.contains(key.stringValue) {
            if let value = try? c.decode(JSONValue.self, forKey: key) {
                extra[key.stringValue] = value
            }
        }
        self.extra = extra
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: RawKey.self)
        try c.encodeIfPresent(recurrence, forKey: RawKey(stringValue: "recurrence")!)
        try c.encodeIfPresent(allDay, forKey: RawKey(stringValue: "all_day")!)
        try c.encodeIfPresent(titleTemplate, forKey: RawKey(stringValue: "title_template")!)
        switch alarm {
        case .absent: break
        case .off: try c.encodeNil(forKey: RawKey(stringValue: "alarm")!)
        case .minutes(let n): try c.encode(n, forKey: RawKey(stringValue: "alarm")!)
        }
        for (key, value) in extra {
            if let codingKey = RawKey(stringValue: key) {
                try c.encode(value, forKey: codingKey)
            }
        }
    }
}

/// `GET calendar/user` → `[{cu_id,user_id,name,email,role}]`; `GET task-list/user` usa
/// `tlu_id` como clave de la fila de membresía (0005_read_rpcs.sql `get_task_list_users`).
/// Se aceptan ambas claves (opcionales): `id` prefiere `cu_id`, luego `tlu_id`.
public struct MemberEntry: Codable, Equatable {
    public let cu_id: Int?
    public let tlu_id: Int?
    public let user_id: Int
    public let name: String
    public let email: String
    public let role: String
    /// Permiso de edición efectivo (owner o `can_edit`, 0029). `nil` en servidores sin 0029.
    public let can_edit: FlexBool?

    /// Id estable de la fila de membresía para `ForEach` (una sola keypath).
    public var id: Int { cu_id ?? tlu_id ?? user_id }

    /// `role == "owner"` en el payload de miembros (matriz owner/viewer del contrato).
    public var isOwner: Bool { role == "owner" }

    /// Lectura o edición. Sin la clave (servidor previo a 0029) el viewer cuenta como lectura,
    /// como mostraba la app hasta ahora.
    public var accessLevel: AccessLevel {
        if isOwner { return .owner }
        return (can_edit?.value ?? false) ? .edit : .read
    }
}

// MARK: - Tipos de calendario

/// Catálogo `GET calendar/type` (0056): una entrada por tipo (`code`, `name`, `icon`, `color`,
/// `defaults`, `fields`, `sort`).
public struct CalendarTypeEntry: Codable, Equatable, Identifiable {
    public let code: String
    public let name: String
    public let icon: String
    public let color: String
    public let defaults: CalendarDefaults?
    public let fields: [CalendarTypeField]?
    public let sort: Int?

    public var id: String { code }
}

/// Tipo de un campo de `CalendarTypeEntry.fields` (`text`, `person`, `year`; 0058 añade `number`
/// y el marcador `end_date`). Un valor desconocido se conserva como `.unknown(raw)` sin romper la
/// decodificación del catálogo.
public enum CalendarFieldType: Equatable, Sendable {
    case text
    case person
    case year
    /// 0058: número finito ≥ 0 (coste, importe).
    case number
    /// 0058: marcador de fin del evento (no es un detail; el valor va en la columna `end_date`).
    case endDate
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "text": self = .text
        case "person": self = .person
        case "year": self = .year
        case "number": self = .number
        case "end_date": self = .endDate
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .text: return "text"
        case .person: return "person"
        case .year: return "year"
        case .number: return "number"
        case .endDate: return "end_date"
        case .unknown(let value): return value
        }
    }
}

extension CalendarFieldType: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        self.init(rawValue: try c.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// Campo del formulario por tipo (`calendar_type.fields`): `key`/`type` + `required`/`max` (0056)
/// y `label`/`kind`/`end_required` (0058). El marcador `end_date` no lleva `required` (no es un
/// detail): `endRequired` decide si el fin es obligatorio.
public struct CalendarTypeField: Codable, Equatable, Sendable {
    public let key: String
    public let type: CalendarFieldType
    public let required: Bool?
    public let max: Int?
    /// Etiqueta en español del campo (0058); la UI cae a la clave si falta.
    public let label: String?
    /// Solo en `person` (0058): `"pet"` exige una persona mascota del hogar.
    public let kind: String?
    /// Solo en el marcador `end_date` (0058): fin obligatorio del evento.
    public let endRequired: Bool?

    private enum CodingKeys: String, CodingKey {
        case key, type, required, max, label, kind
        case endRequired = "end_required"
    }

    public init(key: String, type: CalendarFieldType, required: Bool? = nil, max: Int? = nil,
                label: String? = nil, kind: String? = nil, endRequired: Bool? = nil) {
        self.key = key
        self.type = type
        self.required = required
        self.max = max
        self.label = label
        self.kind = kind
        self.endRequired = endRequired
    }
}

// MARK: - Personas

/// `GET person` → `{id,user_id,name,color,created_at,updated_at,editable}`; dentro de eventos y
/// rutinas solo llega `{id,user_id,name,color}` (se tolera).
public struct PersonEntry: Codable, Equatable, Identifiable {
    public let id: Int
    public let user_id: Int
    public let name: String
    public let color: String
    public let created_at: String?
    public let updated_at: String?
    public let editable: FlexBool?
    /// Miembro del hogar al que pertenece la persona.
    public let home_member_id: Int?
    public let kind: String?
    /// Cuenta vinculada al miembro (`home_member.app_user_id`); `nil` si no tiene cuenta (mascotas,
    /// niños sin cuenta…) o si el servidor aún no envía el campo (migración 0028).
    public let app_user_id: Int?
    /// Hogar de la persona (`person.home_id`, 0038). Una cuenta tiene una persona por hogar; `nil` si
    /// el servidor aún no envía el campo (antes de 0038) o dentro de eventos y rutinas.
    public let home_id: Int?

    public var isEditable: Bool { editable?.value ?? false }
}

// MARK: - Eventos

/// `event.details` (0056): objeto libre con las claves del `fields` del tipo (`name`, `person_id`,
/// `year`) y cualquier otra conservada en `extra` para reenviarla al codificar.
public struct EventDetails: Codable, Equatable, Sendable {
    public var name: String?
    public var person_id: Int?
    public var year: Int?
    /// Claves desconocidas (no `name`/`person_id`/`year`), conservadas para reenviarlas.
    public var extra: [String: JSONValue]

    public init(name: String? = nil, person_id: Int? = nil, year: Int? = nil, extra: [String: JSONValue] = [:]) {
        self.name = name
        self.person_id = person_id
        self.year = year
        self.extra = extra
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: RawKey.self)
        name = try c.decodeIfPresent(String.self, forKey: RawKey(stringValue: "name")!)
        person_id = try c.decodeIfPresent(Int.self, forKey: RawKey(stringValue: "person_id")!)
        year = try c.decodeIfPresent(Int.self, forKey: RawKey(stringValue: "year")!)
        let known: Set<String> = ["name", "person_id", "year"]
        var extra: [String: JSONValue] = [:]
        for key in c.allKeys where !known.contains(key.stringValue) {
            if let value = try? c.decode(JSONValue.self, forKey: key) {
                extra[key.stringValue] = value
            }
        }
        self.extra = extra
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: RawKey.self)
        try c.encodeIfPresent(name, forKey: RawKey(stringValue: "name")!)
        try c.encodeIfPresent(person_id, forKey: RawKey(stringValue: "person_id")!)
        try c.encodeIfPresent(year, forKey: RawKey(stringValue: "year")!)
        for (key, value) in extra {
            if let codingKey = RawKey(stringValue: key) {
                try c.encode(value, forKey: codingKey)
            }
        }
    }
}

/// `GET event` → con `calendar_color`/`calendar_name`; `GET event/detail` sin ellos (se tolera).
/// `alarm` = minutos antes | 0 | null (sin aviso). `persons` = personas asignadas.
public struct EventEntry: Codable, Equatable, Identifiable {
    public let id: Int
    public let calendar_id: Int
    public let title: String
    public let date_at: String
    public let created_at: String?
    public let updated_at: String?
    public let routine_id: Int?
    public let routine_date: String?
    public let calendar_color: String?
    public let calendar_name: String?
    public let alarm: Int?
    public let persons: [PersonEntry]?
    /// Último día (inclusive, `YYYY-MM-DD`) de un evento de varios días; `nil` = un solo día. Se
    /// tolera su ausencia (backend anterior a la migración 0030).
    public var end_date: String? = nil
    /// 0056: todo el día (`all_day`), repetición (`recurrence` `yearly`/`monthly`), límite de la
    /// repetición (`recurrence_until`), día de la ocurrencia (`occurrence_date`, solo en series
    /// expandidas), edad (`years`, solo series con `details.year`), `notes`, `details` y el origen
    /// del aviso efectivo (`alarm_source`). Todos opcionales: un backend antiguo sin la clave
    /// decodifica con `nil` y se comporta como hoy.
    public var all_day: FlexBool? = nil
    public var recurrence: String? = nil
    public var recurrence_until: String? = nil
    public var occurrence_date: String? = nil
    public var years: FlexInt? = nil
    public var notes: String? = nil
    public var details: EventDetails? = nil
    public var alarm_source: String? = nil

    /// Identidad de fila: `id` de la serie + día de la ocurrencia. Dos ocurrencias del mismo `id`
    /// tienen `rowKey` distinto (listas, barras de semana e ids de notificación sin colisión).
    /// `Identifiable.id` sigue siendo el `id` de la serie (navegación y borrado).
    public var rowKey: String { "\(id)#\(occurrence_date ?? "")" }
    /// `all_day` efectivo (sin la clave, como hoy: no es todo el día).
    public var isAllDay: Bool { all_day?.value ?? false }
    /// Serie: tiene repetición o es una ocurrencia expandida de una.
    public var isSeries: Bool { recurrence != nil || occurrence_date != nil }
}

// MARK: - Rutinas

/// `GET routine` → `{id,calendar_id,title,days,time,start_date,end_date,active,available_from,
/// frequency,interval,calendar_name,calendar_color,alarm,persons}`. `frequency`/`interval` son
/// null en backends antiguos (se tolera). `days` = días ISO 1-7 (solo frecuencia semanal).
public struct RoutineEntry: Codable, Equatable, Identifiable {
    public let id: Int
    public let calendar_id: Int
    public let title: String
    public let days: [Int]?
    public let time: String
    public let start_date: String
    public let end_date: String?
    public let active: FlexBool?
    public let available_from: String?
    public let frequency: String?
    public let interval: FlexInt?
    public let created_at: String?
    public let updated_at: String?
    public let calendar_name: String?
    public let calendar_color: String?
    public let alarm: Int?
    public let persons: [PersonEntry]?

    public var isActive: Bool { active?.value ?? true }
    public var weekdays: [Int] { days ?? [] }
    public var intervalValue: Int { interval?.value ?? 1 }
}

// MARK: - Listas de tareas y tareas

/// `GET task-list` → con widget/dashboard/pending_task_count; `GET task-list/detail` sin ellos.
public struct TaskListEntry: Codable, Equatable {
    public let id: Int
    public let name: String
    public let color: String
    public let token: String?
    public let sort: String
    public let created_at: String?
    public let updated_at: String?
    public let widget: FlexBool?
    public let dashboard: FlexBool?
    public let pending_task_count: FlexInt?
    /// Permiso de edición del usuario actual (owner o `can_edit`, 0029); `nil` → se asume edición.
    public let can_edit: FlexBool?
    /// Hogar de la lista (`task_list.home_id`; lo envían `GET task-list` y `GET task-list/detail`).
    /// `nil` en listas creadas offline o en cachés anteriores al campo (se tolera su ausencia).
    public var home_id: Int? = nil
    /// Orden de la lista en el hogar (0040, lista prioritaria de Inicio); `nil` = nunca ordenada (va al final)
    /// o servidor anterior sin la clave. `var … = nil` para no romper los inits memberwise existentes.
    public var position: FlexInt? = nil

    public var showsInWidget: Bool { widget?.value ?? true }
    public var showsInDashboard: Bool { dashboard?.value ?? true }
    public var pendingTaskCount: Int { pending_task_count?.value ?? 0 }
    public var canEdit: Bool { can_edit?.value ?? true }
    public var positionValue: Int? { position?.value }
}

/// `GET task` → `{id,task_list_id,title,completed_at,created_at,updated_at,order,
/// task_list_color,task_list_name}`. `completed_at` null = pendiente.
public struct TaskEntry: Codable, Equatable, Identifiable {
    public let id: Int
    public let task_list_id: Int
    public let title: String
    public let completed_at: String?
    public let created_at: String?
    public let updated_at: String?
    public let order: FlexInt?
    public let task_list_color: String?
    public let task_list_name: String?
    /// Personas asignadas (`GET task`, migración 0024). Ausente en respuestas antiguas → nil.
    public let persons: [PersonEntry]?
    /// Prioridad cruda (`alta`/`media`/`baja`, migración 0037). Ausente en respuestas antiguas → nil.
    /// Se guarda como texto para que un valor futuro desconocido no rompa el decode de la lista.
    public let priority: String?
    /// Fecha límite en UTC naive `YYYY-MM-DD HH:MM:SS` (0041). Ausente o nil → sin fecha.
    public let due_at: String?

    public init(
        id: Int, task_list_id: Int, title: String, completed_at: String?, created_at: String?,
        updated_at: String?, order: FlexInt?, task_list_color: String?, task_list_name: String?,
        persons: [PersonEntry]?, priority: String? = nil, due_at: String? = nil
    ) {
        self.id = id
        self.task_list_id = task_list_id
        self.title = title
        self.completed_at = completed_at
        self.created_at = created_at
        self.updated_at = updated_at
        self.order = order
        self.task_list_color = task_list_color
        self.task_list_name = task_list_name
        self.persons = persons
        self.priority = priority
        self.due_at = due_at
    }

    public var isCompleted: Bool { completed_at != nil }
    public var orderValue: Int { order?.value ?? 0 }
    /// Prioridad efectiva: nil o desconocida → `.media` (el default del servidor).
    public var priorityValue: TaskPriority { TaskPriority(raw: priority) }
}

/// Prioridad de una tarea (0037, D-026). Los valores crudos son los de la API.
public enum TaskPriority: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case alta
    case media
    case baja

    public var id: String { rawValue }

    /// Rango para ordenar: alta (1) > media (2) > baja (3).
    public var rank: Int {
        switch self {
        case .alta: return 1
        case .media: return 2
        case .baja: return 3
        }
    }

    /// Etiqueta visible.
    public var label: String {
        switch self {
        case .alta: return "Alta"
        case .media: return "Media"
        case .baja: return "Baja"
        }
    }

    /// Valor crudo de la API; nil o desconocido → `.media`.
    public init(raw: String?) {
        self = raw.flatMap(TaskPriority.init(rawValue:)) ?? .media
    }
}

// MARK: - Respuestas de escritura

/// `{"success":true}` (deletes) y `{"status":"ok"}` (retirada de miembro): mismo shape tolerante.
public struct OkResponse: Codable, Equatable {
    public let success: FlexBool?
    public let status: String?
}

// MARK: - Conversión de tipo de calendario

/// `POST calendar/convert` (0057): plan por evento, idéntico en vista previa y aplicación
/// (`conversion_id` null en vista previa).
public struct ConversionPlan: Codable, Equatable {
    public let calendar_id: Int
    public let type: String
    public let dry_run: Bool?
    public let conversion_id: Int?
    public let converted: Int
    public let skipped: Int
    public let events: [ConversionEvent]
    public let duplicates: [ConversionDuplicate]
}

/// Fila del plan: `action` `convert`/`skip`; `reason` `routine`/`multi_day`/`recurring` en los
/// omitidos; `name`/`new_date_at`/`recurrence` para los convertidos.
public struct ConversionEvent: Codable, Equatable {
    public let id: Int
    public let title: String?
    public let date_at: String?
    public let action: String?
    public let reason: String?
    public let name: String?
    public let new_date_at: String?
    public let recurrence: String?
}

/// Duplicado detectado (solo informe): `duplicate_of` apunta al evento conservado.
public struct ConversionDuplicate: Codable, Equatable {
    public let id: Int
    public let duplicate_of: Int?
    public let name: String?
    public let day: String?
}

import Foundation

/// Elección de compartición del alta de calendario (0056): «Todo el hogar» manda `share: "home"`;
/// «Solo yo» y «Elegir» no mandan `share` (el servidor guarda solo yo). «Elegir» además abre el
/// editor del calendario para dar acceso (A5).
public enum CalendarShareChoice: String, CaseIterable, Identifiable, Equatable, Sendable {
    case home
    case onlyMe
    case choose

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .home: return "Todo el hogar"
        case .onlyMe: return "Solo yo"
        case .choose: return "Elegir"
        }
    }

    /// Clave `share` del contrato: solo «Todo el hogar» envía `"home"`; el resto se omite.
    public var shareKey: String? { self == .home ? "home" : nil }
}

/// Borrador de alta/edición de calendario (0056). El aviso por defecto es tri-estado, como
/// `CalendarDefaults.Alarm` (ausente = heredar del tipo, null = sin aviso, N = minutos).
public struct CalendarDraft: Equatable, Sendable {
    public var name: String
    public var color: String
    public var widget: Bool
    public var dashboard: Bool
    /// Código del tipo elegido; `nil` o `"general"` se omiten del body (backend antiguo: body
    /// idéntico al de hoy).
    public var typeCode: String?
    public var share: CalendarShareChoice
    public var defaultAlarm: CalendarDefaults.Alarm

    public init(
        name: String, color: String, widget: Bool, dashboard: Bool,
        typeCode: String? = nil, share: CalendarShareChoice = .onlyMe,
        defaultAlarm: CalendarDefaults.Alarm = .absent
    ) {
        self.name = name
        self.color = color
        self.widget = widget
        self.dashboard = dashboard
        self.typeCode = typeCode
        self.share = share
        self.defaultAlarm = defaultAlarm
    }
}

/// Lógica pura del alta/edición de calendario (0056/0057), sin SwiftUI: tipos disponibles, aviso
/// por defecto fusionado, elegibilidad de la conversión a Cumpleaños y la sugerencia de la lista.
public struct CalendarFormModel {
    public let types: [CalendarTypeEntry]

    public init(types: [CalendarTypeEntry]) {
        self.types = types
    }

    /// «General» sintético cuando el catálogo no llega (A11): no hay selector ni conversión.
    public static let generalFallback = CalendarTypeEntry(
        code: "general", name: "General", icon: "calendar", color: "#6923E2",
        defaults: nil, fields: nil, sort: 0
    )

    /// Tipos del selector: el catálogo ordenado por `sort`, o solo «General» si está vacío (A11).
    public var availableTypes: [CalendarTypeEntry] {
        let sorted = types.sorted { ($0.sort ?? Int.max) < ($1.sort ?? Int.max) }
        return sorted.isEmpty ? [Self.generalFallback] : sorted
    }

    /// Código `type` para la request: «General» (o nil) se omite; el resto se envía tal cual.
    public static func typeKey(for code: String?) -> String? {
        guard let code, !code.isEmpty, code != "general" else { return nil }
        return code
    }

    private static func hasBirthdayType(_ types: [CalendarTypeEntry]) -> Bool {
        types.contains(where: { $0.code == "birthday" })
    }

    /// «Crear Cumpleaños» (AC7): el catálogo tiene `birthday` y ningún calendario lo es todavía.
    public static func shouldSuggestBirthday(calendars: [CalendarEntry], types: [CalendarTypeEntry]) -> Bool {
        guard hasBirthdayType(types) else { return false }
        return !calendars.contains(where: { $0.type == "birthday" })
    }

    /// «Convertir en Cumpleaños» (AC7): owner de un calendario `general` cuyo nombre plegado
    /// (sin tildes ni mayúsculas) empieza por «cumple».
    public static func canConvertToBirthday(isOwner: Bool, calendar: CalendarEntry?) -> Bool {
        guard isOwner, let calendar, calendar.type == "general" else { return false }
        let folded = calendar.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return folded.hasPrefix("cumple")
    }

    /// Defaults fusionados (A6/R1-02): parte del objeto existente completo (`title_template` y
    /// claves desconocidas incluidas) y solo cambia `alarm`. Con `existing` nil, solo `alarm`.
    public static func mergedDefaults(existing: CalendarDefaults?, alarm: CalendarDefaults.Alarm) -> CalendarDefaults {
        var defaults = existing ?? CalendarDefaults()
        defaults.alarm = alarm
        return defaults
    }

    /// Defaults a mandar en la edición: nil si el aviso no cambió (body idéntico al de hoy); si
    /// cambió, el objeto existente fusionado con el nuevo `alarm`.
    public static func defaultsForEdit(editing: CalendarEntry?, alarm: CalendarDefaults.Alarm) -> CalendarDefaults? {
        let current = editing?.defaults?.alarm ?? .absent
        guard alarm != current else { return nil }
        return mergedDefaults(existing: editing?.defaults, alarm: alarm)
    }

    /// Defaults a mandar tras el alta (A6): nil si el aviso coincide con el del tipo; si no, el
    /// `defaults` del calendario creado fusionado con el nuevo `alarm`.
    public static func defaultsForCreate(created: CalendarEntry?, type: CalendarTypeEntry?, alarm: CalendarDefaults.Alarm) -> CalendarDefaults? {
        let typeAlarm = type?.defaults?.alarm ?? .absent
        guard alarm != typeAlarm else { return nil }
        return mergedDefaults(existing: created?.defaults, alarm: alarm)
    }

    /// Opciones de aviso por defecto (minutos) y etiqueta legible.
    public static let alarmMinuteOptions: [Int] = [0, 5, 10, 15, 30, 60, 120, 1440]

    /// Línea de una tarjeta de tipo de la cuadrícula del alta (T11, 0060), derivada solo del
    /// catálogo (sin tabla fija por código): repetición, «todo el día» y el aviso por defecto con
    /// su etiqueta legible (T10). Sin defaults → «Sin repetición».
    public static func typeBlurb(for type: CalendarTypeEntry) -> String {
        let defaults = type.defaults
        var parts: [String] = []
        switch defaults?.recurrence {
        case "yearly": parts.append("Cada año")
        case "monthly": parts.append("Cada mes")
        default: parts.append("Sin repetición")
        }
        if defaults?.allDay == true { parts.append("todo el día") }
        if let minutes = defaults?.alarm, case .minutes(let n) = minutes,
           let label = EventFormModel.typeAlarmLabel(minutes: n, allDay: defaults?.allDay ?? false) {
            parts.append("aviso \(label.lowercased())")
        }
        return parts.joined(separator: " · ")
    }

    public static func alarmLabel(_ alarm: CalendarDefaults.Alarm, inheritLabel: String = "Por defecto del tipo") -> String {
        switch alarm {
        case .absent: return inheritLabel
        case .off: return "Sin aviso"
        case .minutes(let n):
            switch n {
            case 0: return "A la hora"
            case 60: return "1 h antes"
            case 120: return "2 h antes"
            case 1440: return "1 día antes"
            default: return "\(n) min antes"
            }
        }
    }
}

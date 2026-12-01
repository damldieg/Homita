import Foundation

/// Recuerda el último calendario usado al crear un evento (A9), por usuario y hogar. Solo guarda el
/// id: si al leerlo el calendario ya no es editable o no existe, el formulario usa el primero editable.
public struct LastCalendarStore {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Clave `homita.lastCalendarId.<userId>.<homeId>` (A9).
    private static func key(userId: Int, homeId: Int) -> String {
        "homita.lastCalendarId.\(userId).\(homeId)"
    }

    public func lastCalendarId(userId: Int, homeId: Int) -> Int? {
        let value = defaults.integer(forKey: Self.key(userId: userId, homeId: homeId))
        return value > 0 ? value : nil
    }

    public func remember(calendarId: Int, userId: Int, homeId: Int) {
        defaults.set(calendarId, forKey: Self.key(userId: userId, homeId: homeId))
    }
}

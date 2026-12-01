import Foundation

/// Estado de Calendarios: CRUD, flags `widget`/`dashboard` propios e invitaciones por email.
@Observable
public final class CalendarStore: WriteFailureReporting {
    public private(set) var calendars: [CalendarEntry] = []
    public private(set) var members: [MemberEntry] = []
    /// Personas del hogar (`GET person`): fuente de las cuentas a las que se puede dar acceso.
    public private(set) var homePersons: [PersonEntry] = []
    public private(set) var isLoading = false
    /// Primera carga completada (loader hasta entonces).
    public private(set) var hasLoaded = false
    /// Errores de lectura (alerta de la pantalla).
    public var errorMessage: String?
    /// Última escritura fallida (toast con «Reintentar»).
    public var writeFailure: WriteFailure?

    /// Eventos y rutinas vinculados al calendario abierto (A4).
    public private(set) var linkedEvents: [EventEntry] = []
    public private(set) var linkedRoutines: [RoutineEntry] = []
    public private(set) var linkedLoaded = false

    /// Catálogo de tipos (`GET calendar/type`, 0056). Vacío si falla o si el servidor no lo envía
    /// (A11: solo existe «General»).
    public private(set) var types: [CalendarTypeEntry] = []
    /// El catálogo ya se pidió (una sola vez por store; `loadTypes` es no-op tras la primera).
    public private(set) var typesLoaded = false

    private let repo: CalendarRepository
    private let events: EventRepository?
    private let routines: RoutineRepository?
    private let persons: PersonRepository?

    public init(repo: CalendarRepository, events: EventRepository? = nil, routines: RoutineRepository? = nil,
                persons: PersonRepository? = nil) {
        self.repo = repo
        self.events = events
        self.routines = routines
        self.persons = persons
    }

    /// Carga los eventos (futuros, sin sesiones de rutina) y las rutinas del calendario (A4).
    /// Filtra por `calendar_id` en cliente para las rutinas: `GET routine` no admite ese filtro.
    public func loadLinked(calendarId: Int) async {
        guard let events, let routines else { return }
        let timezone = TimeZone.current.identifier
        let localNow = LocalClock().localNowEpoch
        // Estado limpio por carga: sin datos de un calendario anterior si esta falla (R1-03).
        linkedEvents = []
        linkedRoutines = []
        linkedLoaded = false
        do {
            async let upcoming = events.index(EventFilters(calendarId: calendarId, startDate: localNow, routine: false, timezone: timezone))
            async let allRoutines = routines.index(timezone: timezone)
            let (eventRows, routineRows) = try await (upcoming, allRoutines)
            linkedEvents = eventRows.sorted { $0.date_at < $1.date_at }
            linkedRoutines = routineRows.filter { $0.calendar_id == calendarId }
            linkedLoaded = true
        } catch {
            // Una carga cancelada (p. ej. al salir del detalle) no muestra error ni «sin vínculos» (R2-01/R2-02).
            if !Task.isCancelled { report(error) }
        }
    }

    public func load() async {
        isLoading = true
        defer { isLoading = false; hasLoaded = true }
        do {
            calendars = try await repo.index()
        } catch {
            report(error)
        }
    }

    /// Carga el catálogo de tipos (cacheado y tolerante, A11): un fallo deja `types` vacío → solo
    /// General. Solo se pide una vez.
    public func loadTypes() async {
        guard !typesLoaded else { return }
        do {
            types = try await repo.types()
        } catch {
            types = []
        }
        typesLoaded = true
    }

    /// Alta/edición. Devuelve el calendario creado (nil si falla o si fue una edición): la vista lo
    /// usa para abrir el editor tras «Elegir» (A5). El aviso por defecto que difiera del tipo o del
    /// valor actual va con un `PATCH calendar/update` y `defaults` fusionado (A6/R1-02).
    @discardableResult
    public func save(draft: CalendarDraft, editing: CalendarEntry?) async -> CalendarEntry? {
        var created: CalendarEntry?
        let ok = await performWrite { store in
            if let editing {
                let defaults = CalendarFormModel.defaultsForEdit(editing: editing, alarm: draft.defaultAlarm)
                _ = try await store.repo.update(UpdateCalendarRequest(
                    id: editing.id, name: draft.name, color: draft.color,
                    widget: draft.widget, dashboard: draft.dashboard, defaults: defaults
                ))
            } else {
                let typeKey = CalendarFormModel.typeKey(for: draft.typeCode)
                let entry = try await store.repo.create(CreateCalendarRequest(
                    name: draft.name, color: draft.color, widget: draft.widget, dashboard: draft.dashboard,
                    type: typeKey, share: draft.share.shareKey
                ))
                created = entry
                let type = store.types.first(where: { $0.code == draft.typeCode })
                if let defaults = CalendarFormModel.defaultsForCreate(created: entry, type: type, alarm: draft.defaultAlarm) {
                    _ = try await store.repo.update(UpdateCalendarRequest(
                        id: entry.id, name: draft.name, color: draft.color,
                        widget: draft.widget, dashboard: draft.dashboard, defaults: defaults
                    ))
                }
            }
            await store.load()
        }
        return ok ? created : nil
    }

    public func delete(_ calendar: CalendarEntry) async {
        await performWrite { store in
            _ = try await store.repo.delete(id: calendar.id)
            await store.load()
        }
    }

    // MARK: - Conversión a Cumpleaños (0057)

    /// Vista previa (`dry_run` true). Devuelve nil si falla (`errorMessage` muestra la alerta). La
    /// respuesta no se loguea: lleva títulos, notas y details (AC10).
    public func previewConversion(calendarId: Int) async -> ConversionPlan? {
        do {
            return try await repo.convert(calendarId: calendarId, type: "birthday", dryRun: true)
        } catch {
            report(error)
            return nil
        }
    }

    /// Aplica la conversión (`dry_run` false) y recarga. Sin revertir desde iOS (A7/Q3).
    @discardableResult
    public func applyConversion(calendarId: Int) async -> Bool {
        await performWrite { store in
            _ = try await store.repo.convert(calendarId: calendarId, type: "birthday", dryRun: false)
            await store.load()
        }
    }

    // MARK: - Invitaciones

    public func loadMembers(calendarId: Int) async {
        do {
            members = try await repo.users(calendarId: calendarId)
        } catch {
            report(error)
        }
        // Las cuentas del hogar solo hacen falta si el usuario es owner (selector de permisos).
        // Un fallo aquí no tapa la lista de miembros: el selector muestra solo el ACL.
        if let persons, AccessRoster.callerIsOwner(currentUserId, in: members) {
            homePersons = (try? await persons.index()) ?? []
        }
    }

    /// Usuario de la sesión (lo fija la vista antes de cargar miembros).
    public var currentUserId: Int?

    /// Filas del panel de acceso (miembros + cuentas del hogar sin acceso, solo para el owner).
    public var accessRows: [AccessRow] {
        AccessRoster.rows(members: members, persons: homePersons, currentUserId: currentUserId)
    }

    /// Cambia el permiso de un miembro (o comparte con una cuenta del hogar). Error → toast.
    public func setAccess(calendarId: Int, userId: Int, level: AccessLevel) async {
        await performWrite { store in
            try await store.repo.setAccess(calendarId: calendarId, userId: userId, canEdit: level.canEdit)
            await store.loadMembers(calendarId: calendarId)
        }
    }

    public func invite(calendarId: Int, email: String) async {
        await performWrite { store in
            _ = try await store.repo.invite(calendarId: calendarId, email: email)
            await store.loadMembers(calendarId: calendarId)
        }
    }

    public func removeMember(calendarId: Int, userId: Int) async {
        await performWrite { store in
            _ = try await store.repo.removeUser(calendarId: calendarId, userId: userId)
            await store.loadMembers(calendarId: calendarId)
        }
    }

    private func report(_ error: Error) {
        errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
    }
}

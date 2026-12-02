import SwiftUI

/// Editor de evento (alta/edición) en filas compactas, reconfigurable según el tipo del calendario
/// (CAL-05): título con foco, calendario en menú (solo editables), todo el día, empieza/termina,
/// se repite, aviso en fila, «Para» con chips y notas. «Añadir/Guardar» va en la barra; «Cancelar»
/// a la izquierda. En series y ocurrencias carga el ancla con `GET event/detail` antes de editar
/// (A8): las fechas salen del ancla, no de la ocurrencia.
struct EventDetailView: View {
    @Bindable var store: EventStore
    let calendars: CalendarStore
    let persons: PersonStore
    let event: EventEntry?
    /// Calendario fijado al abrir desde un calendario (la fila queda como texto, sin menú).
    let fixedCalendarId: Int?
    let defaultDate: Date?

    @Environment(\.dismiss) private var dismiss
    @State private var anchor: EventEntry?
    @State private var anchorLoadFailed = false
    @State private var anchorError: String?

    init(store: EventStore, calendars: CalendarStore, persons: PersonStore, event: EventEntry?,
         fixedCalendarId: Int? = nil, defaultDate: Date? = nil) {
        self.store = store
        self.calendars = calendars
        self.persons = persons
        self.event = event
        self.fixedCalendarId = fixedCalendarId
        self.defaultDate = defaultDate
    }

    /// Una serie u ocurrencia se edita sobre su ancla (A8); un evento puntual no hace la petición.
    private var needsAnchor: Bool { event?.isSeries == true }
    private var resolvedEvent: EventEntry? { needsAnchor ? anchor : event }

    var body: some View {
        Group {
            if needsAnchor, anchor == nil {
                if anchorLoadFailed {
                    Text("No se pudo cargar el evento.")
                        .font(HomitaFont.inter(15, weight: .medium, relativeTo: .callout))
                        .foregroundStyle(Palette.inkSoft)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .tint(Palette.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                EventFormBody(store: store, calendars: calendars, persons: persons,
                              event: resolvedEvent, fixedCalendarId: fixedCalendarId,
                              defaultDate: defaultDate)
            }
        }
        .navigationTitle(event == nil ? "Nuevo evento" : "Editar evento")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar") { dismiss() }
                    .foregroundStyle(Palette.ink)
            }
        }
        .task {
            await calendars.loadTypes()
            guard needsAnchor, anchor == nil, let id = event?.id else { return }
            do {
                anchor = try await store.detail(id: id)
            } catch {
                anchorLoadFailed = true
                anchorError = (error as? APIError)?.userMessage ?? error.localizedDescription
            }
        }
        .errorAlert($anchorError)
    }
}

/// Cuerpo del formulario una vez conocido el ancla (o sin ancla que cargar). Posee el estado del
/// borrador y la lógica de guardar/borrar; el padre solo se ocupa de cargar el ancla.
private struct EventFormBody: View {
    @Bindable var store: EventStore
    let calendars: CalendarStore
    let persons: PersonStore
    let event: EventEntry?
    let fixedCalendarId: Int?
    let defaultDate: Date?

    @Environment(\.dismiss) private var dismiss
    @Environment(SessionStore.self) private var session

    @State private var title: String
    @State private var calendarId: Int
    @State private var allDay: Bool
    @State private var startDate: Date
    @State private var hasEndDate: Bool
    @State private var endDate: Date
    @State private var recurrence: String?
    @State private var alarmChoice: EventAlarmChoice
    @State private var personIds: [Int]
    @State private var notes: String
    @State private var name: String
    @State private var birthdayMode: BirthdayMode
    @State private var personId: Int?
    @State private var year: String
    @State private var showDeleteConfirm = false
    @State private var isWorking = false
    /// Estado de los campos del tipo (T12, 0058): texto por clave (text/number/year) y persona
    /// elegida por clave (person). Los marcadores `end_date` van en la columna `end_date`.
    @State private var fieldTexts: [String: String]
    @State private var fieldPersons: [String: Int]

    @FocusState private var titleFocused: Bool
    @FocusState private var nameFocused: Bool

    private let lastCalendarStore = LastCalendarStore()

    private enum BirthdayMode: String, Hashable, Sendable { case text, person }

    init(store: EventStore, calendars: CalendarStore, persons: PersonStore, event: EventEntry?,
         fixedCalendarId: Int?, defaultDate: Date?) {
        self.store = store
        self.calendars = calendars
        self.persons = persons
        self.event = event
        self.fixedCalendarId = fixedCalendarId
        self.defaultDate = defaultDate

        let model = EventFormModel(calendars: calendars.calendars, types: calendars.types,
                                   event: event, fixedCalendarId: fixedCalendarId)
        _calendarId = State(initialValue: model.selectedCalendarId ?? calendars.calendars.first?.id ?? 0)

        let start = event.flatMap { PHPDateTime.parse($0.date_at) } ?? defaultDate ?? Date()
        _startDate = State(initialValue: start)
        _allDay = State(initialValue: event?.isAllDay ?? false)
        _hasEndDate = State(initialValue: event?.end_date != nil && event?.routine_id == nil)
        _endDate = State(initialValue: event?.end_date.flatMap { PHPDateTime.parseDay($0) }
            ?? event.flatMap { PHPDateTime.parse($0.date_at) } ?? defaultDate ?? Date())
        _recurrence = State(initialValue: event?.recurrence)
        _alarmChoice = State(initialValue: model.currentAlarmChoice)
        _personIds = State(initialValue: event?.persons?.map(\.id) ?? [])
        _title = State(initialValue: event?.title ?? "")
        _notes = State(initialValue: event?.notes ?? "")
        _name = State(initialValue: event?.details?.name ?? "")
        _birthdayMode = State(initialValue: event?.details?.person_id != nil ? .person : .text)
        _personId = State(initialValue: event?.details?.person_id)
        _year = State(initialValue: event?.details?.year.map(String.init) ?? "")
        let initialFields = EventFormModel.initialFieldState(details: event?.details)
        _fieldTexts = State(initialValue: initialFields.texts)
        _fieldPersons = State(initialValue: initialFields.persons)
    }

    // MARK: - Derivados

    private var model: EventFormModel {
        EventFormModel(calendars: calendars.calendars, types: calendars.types,
                       event: event, fixedCalendarId: calendarId)
    }

    private var config: EventFormConfig { model.config }
    private var isRoutineSession: Bool { event?.routine_id != nil }
    private var supportsEndDate: Bool { event?.routine_id == nil }
    private var calendarIsFixed: Bool { fixedCalendarId != nil || event != nil }

    private var selectedCalendar: CalendarEntry? {
        calendars.calendars.first(where: { $0.id == calendarId })
    }

    private var resolvedType: CalendarTypeEntry? {
        guard let code = selectedCalendar?.type else { return nil }
        return calendars.types.first(where: { $0.code == code })
    }

    private var birthdayName: String {
        if birthdayMode == .person, let personId,
           let person = persons.persons.first(where: { $0.id == personId }) {
            return person.name
        }
        return name
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedYear: Int? { Int(year.trimmingCharacters(in: .whitespaces)) }

    private var ageLabelText: String? {
        guard let year = parsedYear else { return nil }
        let current = Calendar.current.component(.year, from: Date())
        return EventFormModel.ageLabel(birthYear: year, in: current)
    }

    private var recurrenceLabel: String {
        switch recurrence {
        case "yearly": return "Cada año"
        case "monthly": return "Cada mes"
        default: return "Nunca"
        }
    }

    private var effectiveAllDay: Bool { config.isBirthday ? true : allDay }

    private var lastCalendarId: Int? {
        guard let userId = session.session?.id,
              let homeId = calendars.calendars.first?.home_id else { return nil }
        return lastCalendarStore.lastCalendarId(userId: userId, homeId: homeId)
    }

    private var endDateString: String? {
        guard supportsEndDate, !config.isBirthday else { return nil }
        // 0058: fin obligatorio del tipo (Vacaciones) → siempre presente, también en todo el día.
        if config.endDateRequired { return PHPDateTime.formatDay(endDate) }
        return hasEndDate && !allDay ? PHPDateTime.formatDay(endDate) : nil
    }

    private var dateAtString: String {
        if config.isBirthday {
            var components = Calendar.current.dateComponents([.month, .day], from: startDate)
            components.year = parsedYear ?? Calendar.current.component(.year, from: startDate)
            components.hour = 9
            components.minute = 0
            let anchor = Calendar.current.date(from: components) ?? startDate
            return PHPDateTime.format(anchor)
        }
        return PHPDateTime.format(startDate)
    }

    private var draft: EventDraft {
        let computedTitle: String?
        if config.isBirthday {
            computedTitle = event == nil
                ? nil
                : EventFormModel.birthdayTitle(name: birthdayName, calendar: selectedCalendar,
                                               type: resolvedType, original: event)
        } else {
            computedTitle = trimmedTitle
        }
        let details: EventDetails?
        switch config {
        case .birthday:
            details = EventDetails(name: birthdayName, person_id: birthdayMode == .person ? personId : nil,
                                   year: parsedYear)
        case .fields(_, let fields, _):
            // 0058: cada campo con valor; nil si el usuario no rellenó ninguno.
            details = EventFormModel.fieldDetails(fields: fields, texts: fieldTexts, persons: fieldPersons)
        case .general:
            details = nil
        }
        return EventDraft(
            calendarId: calendarId,
            title: computedTitle,
            dateAt: dateAtString,
            personIds: personIds,
            endDate: endDateString,
            allDay: draftAllDay,
            recurrence: draftRecurrence,
            recurrenceUntil: nil,
            notes: draftNotes,
            details: details,
            alarmChoice: alarmChoice
        )
    }

    private var draftAllDay: Bool? {
        EventFormModel.draftAllDay(config: config, isRoutineSession: isRoutineSession,
                                   event: event, allDay: allDay)
    }

    private var draftRecurrence: String? {
        EventFormModel.draftRecurrence(config: config, isRoutineSession: isRoutineSession,
                                       event: event, recurrence: recurrence)
    }

    private var draftNotes: String? {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            // Vacío: en alta se omite (backend antiguo: body idéntico); en edición se manda "" solo
            // si el usuario lo borró (para limpiar las notas guardadas).
            if event == nil { return nil }
            return notes != (event?.notes ?? "") ? "" : nil
        }
        return trimmed
    }

    private var validationError: String? { model.validationError(for: draft) }

    private var inheritedAlarmLabel: String {
        guard event?.alarm_source == "calendar" || event?.alarm_source == "type" else {
            return "Por defecto del calendario"
        }
        guard let minutes = event?.alarm else { return "Por defecto del calendario" }
        let options = EventFormModel.alarmOptions(allDay: event?.isAllDay ?? false)
        let label = options.first(where: { $0.minutes == minutes })?.label ?? "\(minutes) min antes"
        return "Por defecto del calendario (\(label))"
    }

    private var deleteTitle: String {
        if isRoutineSession { return "Solo se cancelará esta sesión de la rutina." }
        if config.isBirthday { return "Se borrarán todos los años de este evento." }
        if event?.isSeries == true {
            return event?.recurrence == "yearly"
                ? "Se borrarán todos los años de este evento."
                : "Se borrarán todas las repeticiones de este evento."
        }
        return "Se eliminará el evento."
    }

    // MARK: - Cuerpo

    var body: some View {
        HomitaForm {
            HomitaCard {
                VStack(alignment: .leading, spacing: 0) {
                    if config.isBirthday {
                        birthdayContent
                    } else {
                        generalContent
                    }
                }
            }
            if let validationError {
                HomitaErrorText(text: validationError)
            }
            if !config.isBirthday {
                HomitaPanel("Para", systemImage: "person.2", count: personIds.count) {
                    PersonChips(persons: persons.persons, selected: $personIds)
                }
            }
            HomitaPanel(config.isBirthday ? "Ideas de regalo" : "Notas",
                        systemImage: config.isBirthday ? "gift" : "note.text") {
                HomitaTextEditor(
                    placeholder: config.isBirthday ? "Añade ideas de regalo" : "Añade una nota",
                    text: $notes, limit: 2000, minHeight: 96
                )
            }
            if event != nil {
                HomitaButton(title: "Eliminar evento", kind: .secondary) {
                    showDeleteConfirm = true
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(event == nil ? "Añadir" : "Guardar") { Task { await save() } }
                    .disabled(validationError != nil || isWorking)
                    .accessibilityIdentifier("event.save")
            }
        }
        .homitaConfirm(deleteTitle, isPresented: $showDeleteConfirm, confirmTitle: "Eliminar evento") {
            Task { await delete() }
        }
        .errorAlert($store.errorMessage)
        .writeFailureToast($store.writeFailure) { dismiss() }
        .onAppear {
            if config.isBirthday { nameFocused = true } else { titleFocused = true }
            applyLastCalendarIfNeeded()
        }
    }

    @ViewBuilder
    private var generalContent: some View {
        titleField
        if !config.detailFields.isEmpty {
            divider
            typeFieldRows
        }
        divider
        calendarRow
        if !isRoutineSession {
            divider
            allDayRow
            divider
            dateRows
            divider
            repeatRow
        } else {
            divider
            dateRows
        }
        divider
        alarmRow
    }

    @ViewBuilder
    private var birthdayContent: some View {
        HomitaSectionHeader(title: "Cumpleaños", systemImage: "gift")
        divider
        Text("¿De quién es?")
            .font(HomitaFont.inter(14, weight: .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.inkSoft)
        HomitaSegmented(selection: $birthdayMode, items: [
            (id: BirthdayMode.text, title: "Texto"),
            (id: BirthdayMode.person, title: "Persona"),
        ])
        .padding(.vertical, 8)
        if birthdayMode == .text {
            nameField
        } else {
            personList
        }
        divider
        HomitaDatePicker(title: "Día", selection: $startDate, components: .date)
            .accessibilityIdentifier("birthday.day")
        divider
        yearRow
        divider
        alarmRow
        HomitaFootnote(text: "Todo el día · cada año (fijado por el tipo).")
            .padding(.top, 8)
    }

    private var divider: some View {
        Divider().overlay(Palette.line).padding(.vertical, 6)
    }

    private var titleField: some View {
        // Con plantilla de título el backend lo genera (0058): opcional para los tipos nuevos.
        TextField(hasTitleTemplate ? "Título (opcional)" : "Título", text: $title)
            .font(HomitaFont.inter(20, weight: .semibold, relativeTo: .title3))
            .foregroundStyle(Palette.ink)
            .focused($titleFocused)
            .accessibilityIdentifier("event.title")
            .padding(.vertical, 6)
    }

    /// El tipo trae plantilla de título (`title_template`, 0058): el backend lo genera si va vacío.
    private var hasTitleTemplate: Bool {
        if case .fields(_, _, let template) = config { return template != nil }
        return false
    }

    // MARK: - Campos del tipo (T12, 0058)

    /// Filas de los `fields` del tipo: texto, número (teclado decimal), año y selector de persona
    /// (solo mascotas si el campo pide `kind "pet"`). El marcador `end_date` se pinta en
    /// `dateRows`, no aquí.
    private var typeFieldRows: some View {
        ForEach(config.detailFields, id: \.key) { field in
            fieldRow(field)
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: CalendarTypeField) -> some View {
        switch field.type {
        case .text, .number, .year:
            fieldTextRow(field)
        case .person:
            personFieldSection(field)
        case .endDate, .unknown:
            EmptyView()
        }
    }

    private func fieldTextRow(_ field: CalendarTypeField) -> some View {
        HomitaLabeledRow(field.label ?? field.key) {
            TextField(field.required == true ? field.label ?? field.key : "Opcional", text: fieldTextBinding(field))
                #if os(iOS)
                .keyboardType(field.type == .number ? .decimalPad : field.type == .year ? .numberPad : .default)
                #endif
                .multilineTextAlignment(.trailing)
                .frame(width: field.type == .text ? 180 : 90)
                .foregroundStyle(Palette.ink)
                .accessibilityIdentifier("event.field.\(field.key)")
        }
    }

    /// Selector de persona de un campo: la lista del hogar completa, o solo mascotas si el campo
    /// trae `kind "pet"` (Mascota, 0058). Una sola elegida por clave.
    private func personFieldSection(_ field: CalendarTypeField) -> some View {
        let eligible = EventFormModel.eligiblePersons(for: field, persons: persons.persons)
        return VStack(alignment: .leading, spacing: 0) {
            Text(field.label ?? field.key)
                .font(HomitaFont.inter(14, weight: .semibold, relativeTo: .footnote))
                .foregroundStyle(Palette.inkSoft)
                .padding(.bottom, 4)
            if eligible.isEmpty {
                HomitaFootnote(text: field.kind == "pet" ? "No hay mascotas en el hogar." : "No hay personas que elegir.")
            } else {
                ForEach(eligible, id: \.id) { person in
                    Button {
                        fieldPersons[field.key] = person.id
                    } label: {
                        HStack(spacing: 12) {
                            PersonAvatar(name: person.name, colorHex: person.color, size: 28)
                            Text(person.name)
                                .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                                .foregroundStyle(Palette.ink)
                            Spacer()
                            Image(systemName: fieldPersons[field.key] == person.id ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(fieldPersons[field.key] == person.id ? Palette.accent : Palette.inkMuted)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("event.field.\(field.key).\(person.id)")
                }
            }
        }
    }

    private func fieldTextBinding(_ field: CalendarTypeField) -> Binding<String> {
        Binding(
            get: { fieldTexts[field.key] ?? "" },
            set: { fieldTexts[field.key] = $0 }
        )
    }

    private var nameField: some View {
        TextField("Nombre", text: $name)
            .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
            .foregroundStyle(Palette.ink)
            .focused($nameFocused)
            .accessibilityIdentifier("birthday.name")
            .padding(.vertical, 8)
    }

    private var personList: some View {
        VStack(spacing: 0) {
            ForEach(persons.persons, id: \.id) { person in
                Button { personId = person.id } label: {
                    HStack(spacing: 12) {
                        PersonAvatar(name: person.name, colorHex: person.color, size: 28)
                        Text(person.name)
                            .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                            .foregroundStyle(Palette.ink)
                        Spacer()
                        Image(systemName: personId == person.id ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(personId == person.id ? Palette.accent : Palette.inkMuted)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var calendarRow: some View {
        if calendarIsFixed {
            HomitaLabeledRow("Calendario") {
                Text(selectedCalendar?.name ?? "Calendario")
                    .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                    .foregroundStyle(Palette.ink)
            }
        } else {
            Menu {
                ForEach(model.editableCalendars, id: \.id) { calendar in
                    Button {
                        calendarId = calendar.id
                    } label: {
                        if calendar.id == calendarId {
                            Label(calendar.name, systemImage: "checkmark")
                        } else {
                            Text(calendar.name)
                        }
                    }
                }
            } label: {
                HomitaLabeledRow("Calendario") {
                    HStack(spacing: 4) {
                        Text(selectedCalendar?.name ?? "Calendario")
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(HomitaFont.inter(15, weight: .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                }
            }
            .accessibilityIdentifier("event.calendar")
        }
    }

    private var allDayRow: some View {
        HomitaLabeledRow("Todo el día") {
            Toggle("", isOn: $allDay)
                .labelsHidden()
                .tint(Palette.online)
                .accessibilityLabel("Todo el día")
                .accessibilityIdentifier("event.allDay")
        }
    }

    @ViewBuilder
    private var dateRows: some View {
        if allDay {
            HomitaDatePicker(title: "Día", selection: $startDate, components: .date)
            if supportsEndDate, config.endDateRequired {
                requiredEndDateRow
            }
        } else {
            HomitaDatePicker(title: "Empieza", selection: $startDate, components: [.date, .hourAndMinute])
            if supportsEndDate {
                if config.endDateRequired {
                    requiredEndDateRow
                } else {
                    HomitaToggle(title: "Termina", isOn: $hasEndDate)
                    if hasEndDate {
                        HomitaDatePicker(title: "Fin", selection: $endDate, components: .date)
                    }
                }
            }
        }
    }

    /// Fin obligatorio del tipo (0058, p. ej. Vacaciones): la fila marcada, sin interruptor.
    private var requiredEndDateRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HomitaDatePicker(title: "Fin · obligatorio", selection: $endDate, components: .date)
                .accessibilityIdentifier("event.endDate")
            HomitaFootnote(text: "Este tipo de calendario exige la fecha de fin.")
        }
    }

    private var repeatRow: some View {
        Menu {
            Button("Nunca") { recurrence = nil }
            Button("Cada año") { recurrence = "yearly" }
            Button("Cada mes") { recurrence = "monthly" }
        } label: {
            HomitaLabeledRow("Se repite") {
                HStack(spacing: 4) {
                    Text(recurrenceLabel)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .font(HomitaFont.inter(15, weight: .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
            }
        }
        .accessibilityIdentifier("event.repeat")
    }

    private var yearRow: some View {
        HomitaLabeledRow("Año") {
            HStack(spacing: 8) {
                TextField("Opcional", text: $year)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                    .foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("birthday.year")
                if let ageLabelText {
                    HomitaBadge(title: ageLabelText, tintHex: Palette.accentHex)
                        .accessibilityIdentifier("birthday.age")
                }
            }
        }
    }

    private var alarmRow: some View {
        AlarmRow(allDay: effectiveAllDay, choice: $alarmChoice,
                 inheritedLabel: inheritedAlarmLabel,
                 showsInheritedNote: model.inheritedAlarmNote)
    }

    // MARK: - Acciones

    private func applyLastCalendarIfNeeded() {
        guard event == nil, fixedCalendarId == nil,
              let lastId = lastCalendarId,
              model.editableCalendars.contains(where: { $0.id == lastId }) else { return }
        calendarId = lastId
    }

    private func rememberLastCalendar() {
        guard let userId = session.session?.id,
              let homeId = calendars.calendars.first?.home_id else { return }
        lastCalendarStore.remember(calendarId: calendarId, userId: userId, homeId: homeId)
    }

    private func save() async {
        isWorking = true
        defer { isWorking = false }
        let ok = await store.save(draft: draft, editing: event)
        if ok {
            if event == nil { rememberLastCalendar() }
            dismiss()
        }
    }

    private func delete() async {
        guard let event else { return }
        isWorking = true
        defer { isWorking = false }
        await store.delete(event)
        dismiss()
    }
}

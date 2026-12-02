import SwiftUI

/// Detalle/edición de calendario: en alta, cuadrícula de tarjetas por tipo (T11, 0058: icono y
/// color del catálogo, nombre y una línea), nombre, color, «¿Con quién lo compartes?» y aviso por
/// defecto; en edición (owner), el aviso por defecto y «Convertir en Cumpleaños» con hoja de vista
/// previa y confirmación. También los flags propios `widget`/`dashboard`, las personas con acceso
/// y el borrado.
struct CalendarDetailView: View {
    @Bindable var store: CalendarStore
    let calendar: CalendarEntry?

    @Environment(\.dismiss) private var dismiss
    @Environment(SessionStore.self) private var session
    @State private var name: String
    @State private var color: Color
    @State private var widget: Bool
    @State private var dashboard: Bool
    @State private var typeCode: String
    @State private var share: CalendarShareChoice = .onlyMe
    @State private var defaultAlarm: CalendarDefaults.Alarm = .absent
    @State private var showDeleteConfirm = false
    @State private var isWorking = false
    /// Calendario recién creado con «Elegir» (A5): al aparecer se navega a su editor (MembersSection).
    @State private var createdForMembers: CalendarEntry?
    /// Plan de conversión (vista previa `dry_run`); no nil → hoja visible.
    @State private var conversionPreview: ConversionPlan?
    @State private var showConvertConfirm = false
    @State private var isConverting = false

    init(store: CalendarStore, calendar: CalendarEntry?) {
        self.store = store
        self.calendar = calendar
        _name = State(initialValue: calendar?.name ?? "")
        _color = State(initialValue: Color(hex: calendar?.color ?? Palette.fallbackItem))
        _widget = State(initialValue: calendar?.showsInWidget ?? true)
        _dashboard = State(initialValue: calendar?.showsInDashboard ?? true)
        _typeCode = State(initialValue: calendar?.type ?? "general")
        _defaultAlarm = State(initialValue: calendar?.defaults?.alarm ?? .absent)
    }

    private var model: CalendarFormModel { CalendarFormModel(types: store.types) }

    private var isOwner: Bool {
        AccessRoster.callerIsOwner(session.session?.id, in: store.members)
    }

    private var resolvedType: CalendarTypeEntry? {
        store.types.first(where: { $0.code == typeCode })
    }

    private var selectedTypeName: String {
        model.availableTypes.first(where: { $0.code == typeCode })?.name ?? "General"
    }

    private var canConvert: Bool {
        CalendarFormModel.canConvertToBirthday(isOwner: isOwner, calendar: calendar)
    }

    /// SF Symbol del tipo del calendario para las filas de eventos vinculados (A10); nil sin dato.
    private var linkedIcon: String? {
        CalendarWeekLayout.typeIconName(for: calendar, types: store.types)
    }

    private var inheritLabel: String {
        guard let alarm = resolvedType?.defaults?.alarm else { return "Por defecto del tipo" }
        switch alarm {
        case .absent: return "Por defecto del tipo"
        case .off: return "Por defecto del tipo (sin aviso)"
        case .minutes(let n): return "Por defecto del tipo (\(CalendarFormModel.alarmLabel(.minutes(n))))"
        }
    }

    /// Eventos y rutinas vinculados a este calendario (A4). Vacío con mensaje si no hay ninguno.
    private var linkedPanel: some View {
        HomitaPanel("Eventos y rutinas", systemImage: "list.bullet",
                    count: store.linkedEvents.count + store.linkedRoutines.count) {
            if store.linkedLoaded && store.linkedEvents.isEmpty && store.linkedRoutines.isEmpty {
                HomitaFootnote(text: "No hay eventos próximos ni rutinas vinculados a este calendario.")
            }
            ForEach(store.linkedEvents, id: \.rowKey) { event in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if let linkedIcon {
                            Image(systemName: linkedIcon)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Palette.inkSoft)
                        }
                        Text(event.title)
                            .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                            .foregroundStyle(Palette.ink)
                        if let age = CalendarWeekLayout.ageText(of: event) {
                            HomitaBadge(title: age, tintHex: event.calendar_color ?? Palette.accentHex)
                        }
                    }
                    Text(CalendarWeekLayout.timeText(of: event))
                        .font(HomitaFont.inter(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.inkSoft)
                }
            }
            ForEach(store.linkedRoutines, id: \.id) { routine in
                VStack(alignment: .leading, spacing: 2) {
                    Text(routine.title)
                        .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                        .foregroundStyle(Palette.ink)
                    Text("Rutina · \(routine.time)")
                        .font(HomitaFont.inter(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.inkSoft)
                }
            }
        }
    }

    var body: some View {
        HomitaForm {
            calendarPanel
            if calendar == nil {
                sharePanel
            }
            if calendar == nil || isOwner {
                defaultAlarmPanel
            }
            HomitaPanel("Visible en", systemImage: "eye") {
                HomitaToggle(title: "Widget", isOn: $widget)
                HomitaToggle(title: "Dashboard", isOn: $dashboard)
            }
            if calendar != nil {
                linkedPanel
                if canConvert {
                    convertPanel
                }
            }
            HomitaButton(
                title: calendar == nil ? "Crear calendario" : "Guardar",
                isEnabled: !name.trimmingCharacters(in: .whitespaces).isEmpty && !isWorking,
                isLoading: isWorking
            ) {
                Task { await save() }
            }
            if calendar != nil {
                MembersSection(
                    rows: store.accessRows,
                    isOwner: isOwner,
                    onSetAccess: { userId, level in
                        Task { await store.setAccess(calendarId: calendar?.id ?? 0, userId: userId, level: level) }
                    },
                    onInvite: { email in
                        Task { await store.invite(calendarId: calendar?.id ?? 0, email: email) }
                    },
                    onRemove: { userId in
                        Task { await store.removeMember(calendarId: calendar?.id ?? 0, userId: userId) }
                    }
                )
                HomitaButton(title: "Eliminar calendario", kind: .secondary) {
                    showDeleteConfirm = true
                }
            }
        }
        .navigationTitle(calendar == nil ? "Nuevo calendario" : "Editar calendario")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar") { dismiss() }
                    .foregroundStyle(Palette.ink)
            }
        }
        .navigationDestination(isPresented: Binding(
            get: { createdForMembers != nil },
            set: { if !$0 { createdForMembers = nil } }
        )) {
            if let createdForMembers {
                CalendarDetailView(store: store, calendar: createdForMembers)
            }
        }
        .task {
            await store.loadTypes()
            if let calendar {
                store.currentUserId = session.session?.id
                await store.loadMembers(calendarId: calendar.id)
                await store.loadLinked(calendarId: calendar.id)
            }
        }
        .sheet(isPresented: Binding(
            get: { conversionPreview != nil },
            set: { if !$0 { conversionPreview = nil } }
        )) {
            if let conversionPreview {
                ConversionPreviewSheet(
                    plan: conversionPreview,
                    onConfirm: { showConvertConfirm = true },
                    onCancel: { self.conversionPreview = nil }
                )
            }
        }
        .homitaConfirm(
            "Se convertirán los eventos de este calendario en cumpleaños. No se puede deshacer desde la app.",
            isPresented: $showConvertConfirm, confirmTitle: "Convertir"
        ) {
            Task { await applyConversion() }
        }
        .homitaConfirm("Se eliminará el calendario con sus eventos.", isPresented: $showDeleteConfirm, confirmTitle: "Eliminar calendario") {
            Task { await delete() }
        }
        .errorAlert($store.errorMessage)
        // En alta la única escritura es crear: «Reintentar» que va bien cierra el editor. En edición
        // también hay invitar/quitar miembro, así que el editor sigue abierto (guardar de nuevo es inocuo).
        .writeFailureToast($store.writeFailure) { if calendar == nil { dismiss() } }
    }

    // MARK: - Secciones

    private var calendarPanel: some View {
        HomitaPanel("Calendario", systemImage: "calendar") {
            if calendar == nil {
                typeGrid
            } else {
                HomitaLabeledRow("Tipo") {
                    Text(selectedTypeName)
                        .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                        .foregroundStyle(Palette.ink)
                }
            }
            HomitaField(placeholder: "Nombre", text: $name)
            HomitaColorField(title: "Color", color: $color)
        }
    }

    /// Cuadrícula de tarjetas por tipo (T11, 0058), en dos columnas: icono con el color del
    /// catálogo, nombre y una línea con los defaults. La tarjeta tocada queda marcada; sustituye
    /// al desplegable del alta.
    private var typeGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                      spacing: 10) {
                ForEach(model.availableTypes, id: \.code) { type in
                    typeCard(type)
                }
            }
            HomitaFootnote(text: "El tipo define los campos del formulario de evento.")
        }
    }

    private func typeCard(_ type: CalendarTypeEntry) -> some View {
        let tint = Color(hex: type.color)
        let isSelected = typeCode == type.code
        return Button {
            typeCode = type.code
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: CalendarWeekLayout.cardIconName(type.icon))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                Text(type.name)
                    .font(HomitaFont.inter(15, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(CalendarFormModel.typeBlurb(for: type))
                    .font(HomitaFont.inter(12, relativeTo: .caption))
                    .foregroundStyle(Palette.inkSoft)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected ? tint.opacity(0.08) : Palette.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? tint : Palette.cardBorder, lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("calendar.type.\(type.code)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var sharePanel: some View {
        HomitaPanel("¿Con quién lo compartes?", systemImage: "person.2") {
            ForEach(CalendarShareChoice.allCases) { choice in
                Button {
                    share = choice
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: share == choice ? "largecircle.fill.circle" : "circle")
                            .font(.title3)
                            .foregroundStyle(share == choice ? Palette.accent : Palette.inkMuted)
                        Text(choice.label)
                            .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                            .foregroundStyle(Palette.ink)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("calendar.share.\(choice.rawValue)")
                .accessibilityAddTraits(share == choice ? [.isSelected] : [])
            }
            HomitaFootnote(text: "«Elegir» crea el calendario y abre las personas con acceso.")
        }
    }

    private var defaultAlarmPanel: some View {
        HomitaPanel("Aviso por defecto", systemImage: "bell") {
            Menu {
                Button {
                    defaultAlarm = .absent
                } label: {
                    if defaultAlarm == .absent {
                        Label(inheritLabel, systemImage: "checkmark")
                    } else {
                        Text(inheritLabel)
                    }
                }
                ForEach(CalendarFormModel.alarmMinuteOptions, id: \.self) { minutes in
                    Button {
                        defaultAlarm = .minutes(minutes)
                    } label: {
                        if defaultAlarm == .minutes(minutes) {
                            Label(CalendarFormModel.alarmLabel(.minutes(minutes)), systemImage: "checkmark")
                        } else {
                            Text(CalendarFormModel.alarmLabel(.minutes(minutes)))
                        }
                    }
                }
                Button {
                    defaultAlarm = .off
                } label: {
                    if defaultAlarm == .off {
                        Label("Sin aviso", systemImage: "checkmark")
                    } else {
                        Text("Sin aviso")
                    }
                }
            } label: {
                HomitaLabeledRow("Aviso por defecto") {
                    HStack(spacing: 4) {
                        Text(CalendarFormModel.alarmLabel(defaultAlarm, inheritLabel: inheritLabel))
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(HomitaFont.inter(15, weight: .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                }
            }
            .accessibilityIdentifier("calendar.defaultAlarm")
            HomitaFootnote(text: "Los eventos de este calendario heredan este aviso.")
        }
    }

    private var convertPanel: some View {
        HomitaPanel("Convertir en Cumpleaños", systemImage: "gift", tint: Palette.accent) {
            HomitaFootnote(text: "Convierte los eventos de este calendario en cumpleaños. Podrás revisar los cambios antes de aplicar.")
            HomitaButton(title: "Convertir en Cumpleaños", kind: .accentOutline, isLoading: isConverting) {
                Task { await preview() }
            }
            .accessibilityIdentifier("calendar.convert")
        }
    }

    // MARK: - Acciones

    private var draft: CalendarDraft {
        CalendarDraft(
            name: name.trimmingCharacters(in: .whitespaces),
            color: color.hexString,
            widget: widget,
            dashboard: dashboard,
            typeCode: typeCode,
            share: share,
            defaultAlarm: defaultAlarm
        )
    }

    private func save() async {
        isWorking = true
        defer { isWorking = false }
        if let created = await store.save(draft: draft, editing: calendar) {
            if calendar == nil && share == .choose {
                createdForMembers = created
            } else {
                dismiss()
            }
        }
    }

    private func preview() async {
        guard let calendar else { return }
        conversionPreview = await store.previewConversion(calendarId: calendar.id)
    }

    private func applyConversion() async {
        guard let calendar else { return }
        isConverting = true
        defer { isConverting = false }
        let ok = await store.applyConversion(calendarId: calendar.id)
        if ok {
            conversionPreview = nil
            dismiss()
        }
    }

    private func delete() async {
        guard let calendar else { return }
        isWorking = true
        defer { isWorking = false }
        await store.delete(calendar)
        dismiss()
    }
}

/// Hoja de vista previa de la conversión a Cumpleaños (0057): convertidos, omitidos con motivo y
/// duplicados. «Convertir» confirma; sin revertir desde iOS (A7/Q3).
private struct ConversionPreviewSheet: View {
    let plan: ConversionPlan
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private var converted: [ConversionEvent] { plan.events.filter { $0.action == "convert" } }
    private var skipped: [ConversionEvent] { plan.events.filter { $0.action == "skip" } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    previewSection(title: "Se convertirán", icon: "checkmark.circle", iconColor: Palette.ok,
                                   count: converted.count) {
                        ForEach(converted, id: \.id) { event in
                            previewRow(icon: "checkmark", iconColor: Palette.ok,
                                       title: event.name ?? event.title ?? "Evento",
                                       detail: event.new_date_at.map { "→ \(dayMonth($0))" })
                        }
                    }
                    previewSection(title: "Se omitirán", icon: "minus.circle", iconColor: Palette.inkMuted,
                                   count: skipped.count) {
                        ForEach(skipped, id: \.id) { event in
                            previewRow(icon: "minus", iconColor: Palette.inkMuted,
                                       title: event.title ?? "Evento",
                                       detail: reasonText(event.reason))
                        }
                    }
                    if !plan.duplicates.isEmpty {
                        previewSection(title: "Duplicados", icon: "equal.circle", iconColor: Palette.warn,
                                       count: plan.duplicates.count) {
                            ForEach(plan.duplicates, id: \.id) { duplicate in
                                previewRow(icon: "equal", iconColor: Palette.warn,
                                           title: duplicate.name ?? "Evento",
                                           detail: "ya existe")
                            }
                        }
                    }
                    HomitaFootnote(text: "No se puede deshacer la conversión desde la app.")
                }
                .padding(20)
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Convertir en Cumpleaños")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { onCancel() }
                        .foregroundStyle(Palette.ink)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Convertir") { onConfirm() }
                        .accessibilityIdentifier("calendar.convert.confirm")
                }
            }
        }
    }

    private func previewSection(title: String, icon: String, iconColor: Color, count: Int,
                                @ViewBuilder rows: @escaping () -> some View) -> some View {
        HomitaPanel(title, systemImage: icon, count: count, tint: iconColor, content: rows)
    }

    private func previewRow(icon: String, iconColor: Color, title: String, detail: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.footnote.weight(.bold))
                .foregroundStyle(iconColor)
            Text(title)
                .font(HomitaFont.inter(15, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer()
            if let detail {
                Text(detail)
                    .font(HomitaFont.inter(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkSoft)
            }
        }
    }

    private func reasonText(_ reason: String?) -> String {
        switch reason {
        case "routine": return "es una rutina"
        case "multi_day": return "abarca varios días"
        case "recurring": return "se repite"
        default: return "sin fecha de cumpleaños"
        }
    }

    private func dayMonth(_ iso: String) -> String {
        guard let date = PHPDateTime.parseDay(iso) else { return iso }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "d MMM"
        return formatter.string(from: date)
    }
}

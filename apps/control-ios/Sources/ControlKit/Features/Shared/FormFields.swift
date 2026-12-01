import SwiftUI
import HomitaShared
#if canImport(ComponentsKit)
import ComponentsKit
#endif

/// Valores de alarma del contrato: `null` (sin aviso) | 0 | 10 | 20 | 30 | 40 | 60 minutos.
/// En v1 solo se guardan en el servidor: el iPhone no programa avisos (README).
enum AlarmOption {
    static let minutes = [0, 10, 20, 30, 40, 60]

    static func label(_ minutes: Int) -> String {
        minutes == 0 ? "Justo antes" : "\(minutes) min antes"
    }
}

/// Aviso de evento/rutina con `SURadioGroup`. «Sin aviso» se codifica como -1 en el selector.
struct AlarmField: View {
    @Binding var alarm: Int?

    private static let noAlarm = -1

    var body: some View {
        HomitaPanel("Aviso", systemImage: "bell") {
            HomitaRadioGroup(
                selection: Binding(
                    get: { alarm ?? Self.noAlarm },
                    set: { alarm = ($0 == Self.noAlarm) ? nil : $0 }
                ),
                items: [(id: Self.noAlarm, title: "Sin aviso")] + AlarmOption.minutes.map { (id: $0, title: AlarmOption.label($0)) }
            )
            HomitaFootnote(text: "La alarma se guarda en el servidor. El aviso en este iPhone llegará con las notificaciones.")
        }
    }
}

/// Aviso de evento en fila compacta con menú (CAL-05): «Por defecto del calendario (X)», las
/// opciones de A2 según todo el día o con hora, y «Sin aviso». Al heredar se muestra la nota
/// «Todos los del calendario reciben este aviso». Un valor fuera de la lista se muestra como
/// «N min antes» sin perderlo.
struct AlarmRow: View {
    /// Todo el día (cambia las opciones de A2).
    let allDay: Bool
    @Binding var choice: EventAlarmChoice
    /// Etiqueta del aviso heredado (p. ej. «Por defecto del calendario (10 min antes)»).
    var inheritedLabel: String = "Por defecto del calendario"
    /// Muestra la nota «Todos los del calendario reciben este aviso» (aviso heredado).
    var showsInheritedNote: Bool = false

    private var options: [EventAlarmOption] { EventFormModel.alarmOptions(allDay: allDay) }
    private var anchorTime: String { NotificationPreferencesStore().load().allDayAnchorTimeText }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s2) {
            Menu {
                Button {
                    choice = .inherit
                } label: {
                    if choice == .inherit {
                        Label(inheritedLabel, systemImage: "checkmark")
                    } else {
                        Text(inheritedLabel)
                    }
                }
                ForEach(options, id: \.minutes) { option in
                    Button {
                        choice = .minutes(option.minutes)
                    } label: {
                        if choice == .minutes(option.minutes) {
                            Label(displayLabel(option), systemImage: "checkmark")
                        } else {
                            Text(displayLabel(option))
                        }
                    }
                }
                Button {
                    choice = .off
                } label: {
                    if choice == .off {
                        Label("Sin aviso", systemImage: "checkmark")
                    } else {
                        Text("Sin aviso")
                    }
                }
            } label: {
                HomitaLabeledRow("Aviso") {
                    HStack(spacing: 4) {
                        Text(currentLabel)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(HomitaFont.inter(15, weight: .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                }
            }
            .accessibilityIdentifier("event.alarm")
            if showsInheritedNote {
                HomitaFootnote(text: "Todos los del calendario reciben este aviso.")
            }
            if allDay {
                HomitaFootnote(text: "El aviso de todo el día llega a las \(anchorTime) (Ajustes › Notificaciones).")
            }
        }
    }

    /// Etiqueta del valor actual de la fila.
    private var currentLabel: String {
        switch choice {
        case .inherit: return inheritedLabel
        case .off: return "Sin aviso"
        case .minutes(let n): return displayLabel(EventAlarmOption(minutes: n, label: EventFormModel.alarmOptions(allDay: allDay).first(where: { $0.minutes == n })?.label ?? ""))
        }
    }

    /// Etiqueta de una opción: «El mismo día · 09:00» en todo el día; fuera de lista, «N min antes».
    private func displayLabel(_ option: EventAlarmOption) -> String {
        if allDay && option.minutes == 0 { return "El mismo día · \(anchorTime)" }
        if option.label.isEmpty { return "\(option.minutes) min antes" }
        return option.label
    }
}

/// Selector múltiple de personas asignadas (eventos y rutinas), con casillas de Homita.
struct PersonSelector: View {
    let persons: [PersonEntry]
    @Binding var selected: [Int]
    /// Texto sin personas (nil = el de siempre, crear personas en Ajustes).
    var emptyText: String?

    var body: some View {
        HomitaPanel("Personas", systemImage: "person.2", count: selected.count) {
            if persons.isEmpty {
                HomitaFootnote(text: emptyText ?? "Aún no tienes personas. Créalas en Ajustes › Personas.")
            }
            ForEach(persons, id: \.id) { person in
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color(hex: person.color))
                        .frame(width: 14, height: 14)
                    Text(person.name)
                        .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                        .foregroundStyle(Palette.ink)
                    Spacer()
                    HomitaCheckbox(isOn: selected.contains(person.id), tintHex: person.color) {
                        if selected.contains(person.id) {
                            selected.removeAll { $0 == person.id }
                        } else {
                            selected.append(person.id)
                        }
                    }
                }
            }
        }
    }
}

/// «Para» con chips (CAL-05): las personas elegidas como chips con inicial y color, más un chip «+»
/// que abre un menú de selección. Sustituye a las casillas de `PersonSelector` en el evento.
struct PersonChips: View {
    let persons: [PersonEntry]
    @Binding var selected: [Int]

    var body: some View {
        if persons.isEmpty {
            HomitaFootnote(text: "Aún no tienes personas. Créalas en Ajustes › Personas.")
        } else {
            KitoFlowLayout(spacing: 6) {
                ForEach(selectedPersons, id: \.id) { person in
                    chip(person)
                }
                Menu {
                    ForEach(persons, id: \.id) { person in
                        Toggle(person.name, isOn: Binding(
                            get: { selected.contains(person.id) },
                            set: { isOn in
                                if isOn {
                                    if !selected.contains(person.id) { selected.append(person.id) }
                                } else {
                                    selected.removeAll { $0 == person.id }
                                }
                            }
                        ))
                    }
                } label: {
                    addChip
                }
            }
        }
    }

    private var selectedPersons: [PersonEntry] {
        persons.filter { selected.contains($0.id) }
    }

    private func chip(_ person: PersonEntry) -> some View {
        HStack(spacing: 7) {
            PersonAvatar(name: person.name, colorHex: person.color, size: 24)
            Text(person.name)
                .font(HomitaFont.inter(13, weight: .semibold, relativeTo: .footnote))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Button {
                selected.removeAll { $0 == person.id }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(Palette.inkSoft)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Quitar \(person.name)")
        }
        .padding(.leading, 4)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .background(Palette.surface2, in: Capsule())
        .overlay(Capsule().stroke(Palette.line, lineWidth: 1))
    }

    private var addChip: some View {
        HStack(spacing: 4) {
            Image(systemName: "plus")
                .font(.footnote.weight(.semibold))
            if selected.isEmpty {
                Text("Añadir personas")
            }
        }
        .font(HomitaFont.inter(13, weight: .semibold, relativeTo: .footnote))
        .foregroundStyle(Palette.accent)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .overlay(Capsule().strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 1, dash: [4])))
        .accessibilityLabel("Añadir personas")
    }
}

/// Selector compacto de personas para el alta inline de tareas (0038): un `Menu` con un toggle por
/// persona junto al campo, así el alta sigue siendo de un toque. La etiqueta muestra cuántas hay
/// elegidas. Se oculta si no hay personas asignables.
struct InlinePersonPicker: View {
    let persons: [PersonEntry]
    @Binding var selected: [Int]

    var body: some View {
        if !persons.isEmpty {
            Menu {
                ForEach(persons, id: \.id) { person in
                    Toggle(person.name, isOn: Binding(
                        get: { selected.contains(person.id) },
                        set: { isOn in
                            if isOn {
                                if !selected.contains(person.id) { selected.append(person.id) }
                            } else {
                                selected.removeAll { $0 == person.id }
                            }
                        }
                    ))
                }
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "person.badge.plus")
                        .font(.title3)
                    if !selected.isEmpty {
                        Text("\(selected.count)")
                            .font(HomitaFont.inter(13, weight: .semibold, relativeTo: .footnote))
                    }
                }
                .foregroundStyle(selected.isEmpty ? Palette.inkSoft : Palette.ink)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Asignar personas")
            .accessibilityValue(selected.isEmpty ? "Ninguna" : "\(selected.count) seleccionadas")
            .accessibilityIdentifier("tarea.alta.personas")
        }
    }
}

/// Campo de email (sin autocapitalización ni autocorrección): `HomitaField` con `SUInputField`.
struct EmailTextField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HomitaField(placeholder: prompt, text: $text, isEmail: true)
    }
}

/// Miembros compartidos: permiso de cada persona con cuenta, invitación por email y retirada.
/// El owner ve un selector Lectura/Edición por persona (también para las cuentas del hogar que aún
/// no tienen acceso); el resto ve solo su permiso. Todo es owner-only también en el servidor
/// (403 `Not Allowed` → toast), la app solo oculta lo que no puede usar.
struct MembersSection: View {
    let rows: [AccessRow]
    let isOwner: Bool
    let onSetAccess: (Int, AccessLevel) -> Void
    var showsInvites = true
    let onInvite: (String) -> Void
    let onRemove: (Int) -> Void

    @State private var inviteEmail = ""

    var body: some View {
        HomitaPanel("Personas con acceso", systemImage: "person.badge.key", count: rows.filter(\.hasAccess).count) {
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name)
                            .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                            .foregroundStyle(Palette.ink)
                        if let email = row.email {
                            Text(email)
                                .font(HomitaFont.inter(13, relativeTo: .footnote))
                                .foregroundStyle(Palette.inkSoft)
                        } else {
                            Text("Sin acceso")
                                .font(HomitaFont.inter(13, relativeTo: .footnote))
                                .foregroundStyle(Palette.inkSoft)
                        }
                    }
                    Spacer()
                    if row.isEditable {
                        accessMenu(for: row)
                    } else if let level = row.level {
                        HomitaBadge(title: level.title,
                                    tintHex: level == .owner ? Palette.accentHex : Palette.inkSoftHex)
                    }
                    if showsInvites && isOwner && row.hasAccess && row.isEditable {
                        Button {
                            onRemove(row.userId)
                        } label: {
                            Image(systemName: "person.badge.minus")
                                .foregroundStyle(Palette.accent)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            if showsInvites && isOwner {
                HomitaField(placeholder: "Email a invitar", text: $inviteEmail, isEmail: true)
                HomitaButton(
                    title: "Invitar",
                    kind: .secondary,
                    isEnabled: !inviteEmail.trimmingCharacters(in: .whitespaces).isEmpty
                ) {
                    let email = inviteEmail.trimmingCharacters(in: .whitespaces)
                    guard !email.isEmpty else { return }
                    onInvite(email)
                    inviteEmail = ""
                }
            }
        }
    }

    /// Selector de permiso de una fila (Lectura/Edición). Sin acceso muestra «Dar acceso».
    private func accessMenu(for row: AccessRow) -> some View {
        Menu {
            ForEach(AccessLevel.choices, id: \.self) { level in
                Button {
                    if row.level != level { onSetAccess(row.userId, level) }
                } label: {
                    if row.level == level {
                        Label(level.title, systemImage: "checkmark")
                    } else {
                        Text(level.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(row.level?.title ?? "Dar acceso")
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .font(HomitaFont.inter(15, weight: .medium, relativeTo: .subheadline))
            .foregroundStyle(row.hasAccess ? Palette.ink : Palette.accent)
        }
        .accessibilityIdentifier("acceso.permiso.\(row.userId)")
    }
}

extension View {
    /// Alerta genérica para los errores de los stores (`errorMessage`): `SUAlert` de ComponentsKit
    /// en iOS, alerta de sistema en macOS.
    func errorAlert(_ message: Binding<String?>) -> some View {
        let isPresented = Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )
        #if canImport(ComponentsKit)
        return self.suAlert(isPresented: isPresented, model: errorAlertModel(message.wrappedValue ?? ""))
        #else
        return alert("Aviso", isPresented: isPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
        #endif
    }
}

#if canImport(ComponentsKit)
/// Modelo de la alerta de error de Homita (título «Aviso», botón «OK»).
private func errorAlertModel(_ text: String) -> AlertVM {
    AlertVM {
        $0.title = "Aviso"
        $0.message = text
        $0.primaryButton = AlertButtonVM { $0.title = "OK" }
    }
}
#endif

import SwiftUI

/// Lista de calendarios: color, nombre y próximos eventos; alta y navegación al detalle
/// (edición + invitaciones).
struct CalendarListView: View {
    @Bindable var store: CalendarStore
    @State private var showCreate = false

    private var shouldSuggestBirthday: Bool {
        CalendarFormModel.shouldSuggestBirthday(calendars: store.calendars, types: store.types)
    }

    private var birthdayColor: String {
        store.types.first(where: { $0.code == "birthday" })?.color ?? Palette.accentHex
    }

    var body: some View {
        List {
            if !store.hasLoaded || (store.isLoading && store.calendars.isEmpty) {
                HomitaSkeletonRows(count: 3, height: 64, label: "Cargando calendarios").homitaRow()
            }
            if store.hasLoaded && store.calendars.isEmpty && !store.isLoading {
                HomitaEmptyState(.calendars) {
                    showCreate = true
                }
                .homitaRow()
            }
            if store.hasLoaded && !store.isLoading && shouldSuggestBirthday {
                Section {
                    Button {
                        Task { await createBirthdayCalendar() }
                    } label: {
                        HomitaCard {
                            HStack(spacing: 12) {
                                Image(systemName: "gift.fill")
                                    .font(.title3)
                                    .foregroundStyle(Color(hex: birthdayColor))
                                    .frame(width: 36, height: 36)
                                    .background(Color(hex: birthdayColor).opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Crear Cumpleaños")
                                        .font(HomitaFont.inter(17, weight: .semibold, relativeTo: .body))
                                        .foregroundStyle(Palette.ink)
                                    Text("Un calendario para los cumpleaños del hogar")
                                        .font(HomitaFont.inter(13, relativeTo: .footnote))
                                        .foregroundStyle(Palette.inkSoft)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Palette.inkMuted)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .homitaRow()
                    .accessibilityIdentifier("calendar.suggestBirthday")
                }
            }
            if !store.calendars.isEmpty {
            Section {
                ForEach(store.calendars, id: \.id) { calendar in
                    NavigationLink {
                        CalendarDetailView(store: store, calendar: calendar)
                    } label: {
                        HomitaCard {
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(Color(hex: calendar.color))
                                    .frame(width: 14, height: 14)
                                Text(calendar.name)
                                    .font(HomitaFont.inter(17, weight: .semibold, relativeTo: .body))
                                    .foregroundStyle(Palette.ink)
                                Spacer()
                                HomitaBadge(title: "\(calendar.upcomingEventCount)", tintHex: calendar.color)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .homitaRow()
                }
            } header: {
                HomitaSectionHeader(title: "Calendarios", count: store.calendars.count, systemImage: "calendar")
            }

            Section {
                Button {
                    showCreate = true
                } label: {
                    HomitaCard {
                        Label("Nuevo calendario", systemImage: "plus")
                            .font(HomitaFont.inter(17, weight: .medium, relativeTo: .body))
                            .foregroundStyle(Palette.accent)
                    }
                }
                .buttonStyle(.plain)
                .homitaRow()
            }
            }
        }
        .homitaList()
        // E3-04 [Nuevo]: alta también desde la cabecera; la tarjeta «Nuevo calendario» se mantiene al pie.
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showCreate = true } label: {
                    Image(systemName: "plus").foregroundStyle(Palette.ink)
                }
                .accessibilityLabel("Nuevo calendario")
            }
        }
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                CalendarDetailView(store: store, calendar: nil)
            }
        }
        .refreshable {
            await store.load()
        }
        .task {
            await store.loadTypes()
        }
        .errorAlert($store.errorMessage)
        .writeFailureToast($store.writeFailure)
    }

    /// Sugerencia «Crear Cumpleaños» (AC7): un toque crea un calendario `birthday` compartido con el hogar.
    private func createBirthdayCalendar() async {
        let draft = CalendarDraft(
            name: "Cumpleaños",
            color: birthdayColor,
            widget: true,
            dashboard: true,
            typeCode: "birthday",
            share: .home,
            defaultAlarm: .absent
        )
        _ = await store.save(draft: draft, editing: nil)
    }
}

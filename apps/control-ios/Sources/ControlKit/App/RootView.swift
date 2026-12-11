import SwiftUI
import HomitaShared

/// Raíz de la app: sin sesión → Welcome → Login/Register; con sesión → 5 pestañas
/// (Inicio, Tareas, Calendario, Hogar, Perfil). Es el único punto público del módulo: el proyecto Xcode del
/// usuario hace `WindowGroup { RootView() }` (ver README.md).
public struct RootView: View {
    @State private var session: SessionStore
    @State private var services: AppServices
    /// Animación de marca activa (arranque en frío, login o reapertura con sesión); nil = ninguna.
    @State private var intro: HomitaIntro.Style?
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.system.rawValue
    @Environment(\.scenePhase) private var scenePhase

    public init() {
        _ = HomitaFont.registered
        HomitaAppearance.apply()
        HomitaComponents.applyTheme()
        let config = AppConfig.load()
        let tokenStore = KeychainTokenStore()
        let session = SessionStore(store: tokenStore)
        session.restore()
        ConnectivityMonitor.shared.start()
        #if DEBUG
        // Solo para la suite de UI (build Debug): arranca sin sesión guardada; el Keychain del simulador persiste entre corridas.
        if ProcessInfo.processInfo.arguments.contains("-uiTestingResetSession") {
            session.signOut()
        }
        #endif
        _session = State(initialValue: session)
        _intro = State(initialValue: session.session == nil ? .first : .returning)
        _services = State(initialValue: AppServices(config: config, session: session, tokenStore: tokenStore))
    }

    /// Hogar activo aún sin resolver (primera carga o tras reiniciar): no se muestran pestañas.
    private var isResolvingHome: Bool {
        guard services.homeContext.activeHomeId == nil else { return false }
        switch services.homeContext.state {
        case .unresolved, .loading: return true
        case .ready, .noHome, .failed: return false
        }
    }

    /// Cambia al iniciar/cerrar sesión o al cambiar de hogar: reprograma avisos, widgets y Live Activity.
    private var syncKey: String {
        "\(session.session?.id ?? 0)|\(services.homeContext.activeHomeId ?? "")"
    }

    public var body: some View {
        ZStack {
            Group {
                if session.session == nil {
                    WelcomeView(services: services)
                } else if isResolvingHome {
                    // Carga inicial: solo esqueleto a pantalla completa, sin pestañas ni barra inferior.
                    HomeLoadingView()
                } else {
                    MainTabView(services: services)
                }
            }
            .task(id: session.session?.id) {
                // Al entrar otra cuenta, fuera las colas offline del usuario anterior (D-024).
                if let userId = session.session?.id { OutboxRegistry.shared.retainOnly(userId: userId) }
                await services.homeContext.load(using: services.homes)
            }
            Color.clear
                .frame(width: 0, height: 0)
                .task(id: syncKey) {
                    guard session.session != nil, services.homeContext.activeHomeId != nil else { return }
                    HomitaSync.shared.attach(services)
                    await HomitaSync.shared.refresh(force: true)
                }
            if let style = intro {
                HomitaIntro(style: style) { intro = nil }
                    .transition(.identity)
                    .zIndex(1)
            }
        }
        .environment(session)
        // Widgets, Live Activity y notificaciones abren la app con `homita://…`.
        .onOpenURL { DeepLinkCenter.shared.open(url: $0) }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task {
                    // Primer plano: primero la cola offline del hogar activo, luego avisos y widgets.
                    await services.replayOutbox()
                    await HomitaSync.shared.refresh()
                }
            case .background:
                #if os(iOS)
                BackgroundRefresh.schedule()
                #endif
            default:
                break
            }
        }
        // Sin sesión → con sesión = login recién hecho (no se dispara en el arranque ni al refrescar el token).
        .onChange(of: session.session?.id) { old, new in
            if old == nil, new != nil { intro = .login }
        }
        .preferredColorScheme((AppearancePreference(rawValue: appearance) ?? .system).colorScheme)
    }
}

struct MainTabView: View {
    let services: AppServices
    @State private var selectedTab = 0 // 0 Inicio, 1 Tareas, 2 Calendario, 3 Menú, 4 Hogar (Ajustes: hoja desde el engranaje de Inicio)
    @State private var taskListRequest: Int? // lista pedida desde Inicio
    @State private var calendarSegment = 0 // 0 Eventos, 1 Rutinas, 2 Calendarios
    @State private var kito: KitoStore? // chat de Kito del usuario y hogar activos (nil sin hogar)
    @State private var showingKito = false
    @State private var showingSettings = false // Ajustes (`ProfileView`) en hoja
    private let deepLinks = DeepLinkCenter.shared

    /// Cambia al cambiar de usuario u hogar: el chat de Kito se recrea con su historial.
    private var kitoKey: String {
        "\(services.session.session?.id ?? 0)#\(services.homeContext.activeHomeId ?? "")"
    }

    private func makeKito() {
        guard let userId = services.session.session?.id, let homeId = services.homeContext.activeHomeId else {
            kito?.stopSpeaking()
            kito = nil
            return
        }
        kito?.stopSpeaking()
        kito = KitoStore(
            api: services.kitoAPI, historyStore: services.kitoHistory, userId: userId, homeId: homeId,
            speaker: makeLiveKitoSpeaker(), changes: services.kitoChanges,
            acceptMenu: { [meals = services.meals] planId, revision in _ = try await meals.accept(planId: planId, expectedRevision: revision) }
        )
    }

    var body: some View {
        let state = services.homeContext.state
        // 1.15c: al cambiar de hogar las pestañas se reconstruyen (stores y datos del hogar anterior fuera).
        // Cambiar de hogar o pulsar «Reintentar» (E0-06) recrea las pestañas y recarga sus datos.
        let homeKey = (services.homeContext.activeHomeId ?? "") + "#\(DataFreshness.shared.reloadToken)"
        // Cola offline del hogar activo (D-024): la comparten Inicio, Tareas y el banner.
        let outbox = services.activeOutbox
        TabView(selection: $selectedTab) {
            HomeGate(services: services, state: state) {
                InicioView(services: services, outbox: outbox) { destination in
                    switch destination {
                    case .tasks: taskListRequest = nil; selectedTab = 1
                    case .taskList(let id): taskListRequest = id; selectedTab = 1
                    case .routines: calendarSegment = 1; selectedTab = 2
                    case .events: calendarSegment = 0; selectedTab = 2
                    case .home: selectedTab = 4
                    case .settings: showingSettings = true
                    }
                }
            }
            .kitoClearance(kito != nil)
            .id(homeKey)
            .tabItem { Label("Inicio", systemImage: "house") }
            .tag(0)
            HomeGate(services: services, state: state) {
                TasksRootView(services: services, outbox: outbox, listRequest: $taskListRequest)
            }
            .kitoClearance(kito != nil)
            .id(homeKey)
            .tabItem { Label("Tareas", systemImage: "checklist") }
            .tag(1)
            HomeGate(services: services, state: state) {
                CalendarsRootView(services: services, segment: $calendarSegment)
            }
            .kitoClearance(kito != nil)
            .id(homeKey)
            .tabItem { Label("Calendario", systemImage: "calendar") }
            .tag(2)
            HomeGate(services: services, state: state) {
                MealsView(services: services)
            }
            .kitoClearance(kito != nil)
            .id(homeKey)
            .tabItem { Label("Menú", systemImage: "fork.knife") }
            .tag(3)
            HomeGate(services: services, state: state) {
                if case .ready(let home) = state {
                    HogarView(services: services, home: home)
                }
            }
            .kitoClearance(kito != nil)
            .id(homeKey)
            .tabItem { Label("Hogar", systemImage: "person.2") }
            .tag(4)
        }
        .tint(Palette.accent)
        .safeAreaInset(edge: .top) {
            HomitaOfflineBanner(freshness: DataFreshness.shared, pendingCount: outbox?.pendingCount ?? 0) {
                Task { await services.replayOutbox() }
            }
        }
        // Sin hogar activo Inicio no se instancia: el engranaje sigue dando salida a Ajustes (invitación, cerrar sesión).
        .overlay(alignment: .topTrailing) {
            if case .ready = state {} else {
                Button { showingSettings = true } label: { HomitaHeaderIcon(systemImage: "gearshape") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ajustes")
                    .accessibilityIdentifier("sin-hogar.ajustes")
                    .padding(.trailing, 20)
                    .padding(.top, 8)
            }
        }
        .sheet(isPresented: $showingSettings) {
            ProfileView(services: services, onOpenHome: { showingSettings = false; selectedTab = 4 })
        }
        // Kito: botón flotante en todas las pestañas; abre el chat en una hoja.
        .overlay(alignment: .bottomTrailing) {
            if kito != nil {
                KitoButton { showingKito = true }
                    .padding(.trailing, 16)
                    .padding(.bottom, 84)
            }
        }
        .sheet(isPresented: $showingKito) {
            if let kito { KitoChatView(store: kito, userName: services.session.session?.name) }
        }
        .task(id: kitoKey) { makeKito() }
        // Avisos de cambios descartados al sincronizar (4xx o «ya no existe»).
        .writeFailureToast(noticeBinding(outbox))
        .onChange(of: DataFreshness.shared.isOffline) { _, offline in
            // Red recuperada: se reproduce la cola del hogar activo.
            if !offline { Task { await services.replayOutbox() } }
        }
        .onChange(of: deepLinks.pending) { _, link in handle(link) }
        .task { handle(deepLinks.pending) }
    }

    /// El primer aviso de descarte de la cola como toast sin «Reintentar»; al cerrarlo se olvida.
    private func noticeBinding(_ outbox: OutboxStore?) -> Binding<WriteFailure?> {
        Binding(
            get: { outbox?.notices.first.map { WriteFailure(message: $0.message) } },
            set: { value in
                guard value == nil, let outbox, let notice = outbox.notices.first else { return }
                outbox.dismissNotice(notice.id)
            }
        )
    }

    /// Lleva a la pestaña del enlace. «Nueva tarea/evento» y «Ajustes › Notificaciones» los termina
    /// de atender la pantalla de destino (Inicio, Ajustes), que consume el enlace.
    private func handle(_ link: HomitaDeepLink?) {
        guard let link else { return }
        switch link {
        case .nuevaTarea, .nuevoEvento:
            selectedTab = 0
        case .nuevaRutina:
            calendarSegment = 1; selectedTab = 2
        case .rutinas:
            calendarSegment = 1; selectedTab = 2; deepLinks.consume(link)
        case .calendario:
            calendarSegment = 0; selectedTab = 2; deepLinks.consume(link)
        case .tareas:
            taskListRequest = nil; selectedTab = 1; deepLinks.consume(link)
        case .ajustesNotificaciones:
            // Ajustes ya no es pestaña: la hoja lo abre y `ProfileView` consume el enlace.
            showingSettings = true
        case .menu:
            selectedTab = 3; deepLinks.consume(link)
        }
    }
}

/// Margen inferior para que el botón flotante de Kito (56 pt, a 84 pt del borde) no tape las últimas filas de
/// listas y formularios: el contenido se puede desplazar por encima de él.
enum KitoLayout {
    static let scrollClearance: CGFloat = 76
}

extension View {
    func kitoClearance(_ visible: Bool) -> some View {
        contentMargins(.bottom, visible ? KitoLayout.scrollClearance : 0, for: .scrollContent)
    }
}


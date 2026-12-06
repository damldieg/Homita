package com.dld.homita.dashboard

import android.app.Application
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.dld.homita.dashboard.data.Api
import com.dld.homita.dashboard.data.withDismissed
import com.dld.homita.dashboard.data.CompleteTaskRequest
import com.dld.homita.dashboard.data.Completion
import com.dld.homita.dashboard.data.CompletionOutcome
import com.dld.homita.dashboard.data.CompletionQueue
import com.dld.homita.dashboard.data.completionOutcome
import com.dld.homita.dashboard.data.PersonFilter
import com.dld.homita.dashboard.data.Person
import com.dld.homita.dashboard.data.Task
import com.dld.homita.dashboard.data.Diagnostics
import com.dld.homita.dashboard.data.Freshness
import com.dld.homita.dashboard.data.HttpError
import com.dld.homita.dashboard.data.MealPlanWeekResponse
import com.dld.homita.dashboard.data.MealProfileSafe
import com.dld.homita.dashboard.data.MealWeekGrid
import com.dld.homita.dashboard.data.ShoppingCheck
import com.dld.homita.dashboard.data.ShoppingCheckQueue
import com.dld.homita.dashboard.data.ShoppingCheckRequest
import com.dld.homita.dashboard.data.ShoppingListResponse
import com.dld.homita.dashboard.data.ShoppingSections
import com.dld.homita.dashboard.data.ShoppingWebItem
import com.dld.homita.dashboard.data.UpdateCheck
import com.dld.homita.dashboard.update.DisplayUpdater
import com.dld.homita.dashboard.update.DisplayUpdates
import com.dld.homita.dashboard.update.UpdateScheduler
import com.dld.homita.dashboard.update.UpdatePolicy
import com.dld.homita.dashboard.BuildConfig
import com.dld.homita.dashboard.data.isDone
import kotlinx.coroutines.Job
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.UUID
import com.dld.homita.dashboard.data.DisplayApi
import com.dld.homita.dashboard.data.DisplayConfig
import com.dld.homita.dashboard.data.DisplayPoll
import com.dld.homita.dashboard.data.DisplayPollRequest
import com.dld.homita.dashboard.data.DisplayLinkStart
import com.dld.homita.dashboard.data.Pairing
import com.dld.homita.dashboard.data.PairingApi
import com.dld.homita.dashboard.data.PairingState
import com.dld.homita.dashboard.data.bodyOrThrow
import com.dld.homita.dashboard.data.repository.bearer
import com.dld.homita.dashboard.data.AuthRequest
import com.dld.homita.dashboard.data.Content
import com.dld.homita.dashboard.data.Forecast
import com.dld.homita.dashboard.data.GeoResult
import com.dld.homita.dashboard.data.Location
import com.dld.homita.dashboard.data.MealsToday
import com.dld.homita.dashboard.data.ReferenceClock
import com.dld.homita.dashboard.data.Schedule
import com.dld.homita.dashboard.data.Session
import com.dld.homita.dashboard.data.SessionExpired
import com.dld.homita.dashboard.data.Store
import com.dld.homita.dashboard.data.Week
import com.dld.homita.dashboard.data.cache.DiskCache
import com.dld.homita.dashboard.data.isUnauthorized
import com.dld.homita.dashboard.data.repository.CalendarRepository
import com.dld.homita.dashboard.data.repository.ContentRepository
import com.dld.homita.dashboard.data.repository.MealRepository
import com.dld.homita.dashboard.data.repository.WeatherRepository
import com.dld.homita.dashboard.power.ScreenSchedule
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.io.File
import java.time.LocalDateTime

data class UiState(
    val token: String? = null,
    val email: String? = null,
    val now: LocalDateTime = LocalDateTime.now(),
    /** false mientras el reloj no se haya sincronizado (el RTC vuelve a la fecha de fábrica). */
    val clockValid: Boolean = false,
    val content: Content? = null,
    val forecast: Forecast? = null,
    /** Menú de hoy (`/meal/today`); null si no hay copia. La tarjeta lo oculta si es de otro día o no hay plan. */
    val meals: MealsToday? = null,
    val location: Location? = null,
    val schedule: Schedule = Schedule(),
    val brightness: Float? = null,
    /** Hora de la última descarga buena del contenido de Hoy (epoch ms), para «Actualizado hace X» (U7). */
    val contentFetchedAt: Long? = null,
    /** Avisos de vencimiento cerrados (N4), guardados en Store. */
    val dismissedDue: Set<String> = emptySet(),
    /** Vinculación de la pantalla con el hogar (sin sesión): código a la vista o estado de espera. */
    val pairing: PairingState = PairingState.Idle,
    /**
     * Pantalla del hogar sin calendarios o sin listas elegidos (según `GET /display/config`): Hoy y Tareas dicen dónde
     * elegirlos en vez de «Sin eventos» o «Todo hecho». false con cuenta personal o sin configuración leída.
     */
    val noDisplayCalendars: Boolean = false,
    val noDisplayTaskLists: Boolean = false,
    /** Acceso técnico (formulario de email y contraseña), tras cinco toques en el logo (Q4). */
    val technical: Boolean = false,
    /** Último resultado de cada dato remoto, para Ajustes → Diagnóstico (N6). */
    val diagnostics: Map<String, Diagnostics.Entry> = emptyMap(),
    /** Semana del menú que se ve (lunes) y su plan; solo lectura en el marco (Menú). */
    val mealWeekStart: LocalDate? = null,
    val mealWeek: MealPlanWeekResponse? = null,
    val mealWeekFailed: Boolean = false,
    /** Primer día de la semana del hogar (1 = lunes … 7 = domingo) y franjas que usa (null = todas). */
    val weekStartDay: Int = 1,
    val enabledSlots: Set<String>? = null,
    /** Hora (`HH:mm`) de cada franja según el perfil; las que no la tienen no aparecen. */
    val slotTimes: Map<String, String> = emptyMap(),
    /** false si el servidor niega el menú (403/400): Menú sale de la barra. */
    val menuAccess: Boolean = true,
    /** Compra del hogar (solo lectura) que se ve junto al menú. */
    val shopping: ShoppingListResponse? = null,
    val shoppingFailed: Boolean = false,
    /** Marcados de la compra en la ventana de «Deshacer» (5 s) y en la cola sin enviar (fase B). */
    val shoppingPending: Map<Long, ShoppingCheck> = emptyMap(),
    val shoppingQueued: Map<Long, ShoppingCheck> = emptyMap(),
    /** Versión, canal y última actualización (dashboard-actualizacion-remota), para Ajustes → Diagnóstico. */
    val updateInfo: String = "",
    /** false si el último intento de sincronizar falló: se muestra lo que hay en caché. */
    val online: Boolean = true,
    /** Hay una red con salida a Internet (sin ella, el login muestra la espera y "Ir a Ajustes"). */
    val connected: Boolean = false,
    /** Sincronización manual en curso (botón de la barra lateral). */
    val syncing: Boolean = false,
    /** Semanas del calendario descargadas bajo demanda, por su lunes. */
    val weeks: Map<LocalDate, Week> = emptyMap(),
    val loginError: String? = null,
    /** La sesión caducó y no se pudo renovar: el login lo dice en vez de quedarse mudo. */
    val sessionExpired: Boolean = false,
    val loggingIn: Boolean = false,
    val geoResults: List<GeoResult> = emptyList(),
    val geoSearching: Boolean = false,
    /** Tocar el reloj nocturno enseña el dashboard hasta esta hora. */
    val peekUntil: LocalDateTime? = null,
    /** Reloj nocturno pedido con la luna de la barra lateral: hasta que se toque o hasta el siguiente encendido. */
    val nightUntil: LocalDateTime? = null,
    /** Toques de «hecho» dentro de la ventana de 5 s para «Deshacer», por tarea. */
    val pending: Map<Int, Completion> = emptyMap(),
    /** Toques enviables que siguen en la cola del marco (sin red o aún no enviados), por tarea. */
    val queued: Map<Int, Completion> = emptyMap(),
    /** Persona del filtro (U4); null = todos. Vuelve sola a los 2 min sin tocar (en DashboardContent). */
    val personFilter: Person? = null,
    /** Aviso puntual de una tarea que no se pudo marcar (el servidor la rechazó). */
    val completionNotice: String? = null,
) {

    /** Contenido de Hoy, Tareas y Calendario con el filtro por persona aplicado. */
    val shownContent: Content?
        get() = PersonFilter.content(content, personFilter?.id)

    /** Semanas del calendario con el filtro por persona aplicado. */
    val shownWeeks: Map<LocalDate, Week>
        get() = personFilter?.let { person -> weeks.mapValues { PersonFilter.week(it.value, person.id) } } ?: weeks

    /** Reloj nocturno: fuera de horario (salvo mientras se mira el dashboard un momento) o pedido con la luna. */
    val night: Boolean
        get() = clockValid && token != null && (
            (nightUntil != null && now.isBefore(nightUntil)) ||
                (ScreenSchedule.isNight(schedule, now) && (peekUntil == null || !now.isBefore(peekUntil)))
            )
}

class DashboardViewModel(application: Application) : AndroidViewModel(application) {
    private val store = Store(application)
    private val api = Api.client
    private val cache = DiskCache(File(application.filesDir, "cache"))
    private val contentRepository = ContentRepository(api, cache)
    private val weatherRepository = WeatherRepository(api, cache)
    private val calendarRepository = CalendarRepository(api, cache)
    private val mealRepository = MealRepository(api, cache)
    private val clock = ReferenceClock(BuildConfig.BUILD_TIME, { store.lastValidTime }, { store.lastValidTime = it })
    private val session = DisplayUpdates.session(store)
    private val updateJob = DisplayUpdates.job(application, store) { name, result -> recordDiagnostic(name, result) }
    private val diagnostics = Diagnostics()
    private val completionQueue = CompletionQueue(File(application.filesDir, "outbox/completions.json"))
    private val flushLock = Mutex()
    private val undoJobs = mutableMapOf<Int, Job>()
    private val shoppingChecks = ShoppingCheckQueue(File(application.filesDir, "outbox/shopping-checks.json"))
    private val shoppingFlushLock = Mutex()
    private val shoppingUndoJobs = mutableMapOf<Long, Job>()
    private val displayApi = DisplayApi.client
    private var configFetchedAt = 0L

    /** Actualización remota (dashboard-actualizacion-remota): comprobación diaria, descarga verificada, instalación de noche. */
    private val logoTaps = ArrayDeque<Long>()
    private val pairing = Pairing(object : PairingApi {
        override suspend fun linkStart(): Result<DisplayLinkStart> = runCatching { displayApi.linkStart().bodyOrThrow() }
        override suspend fun linkPoll(secret: String): Result<DisplayPoll> =
            runCatching { displayApi.linkPoll(DisplayPollRequest(secret)).bodyOrThrow() }
    })

    private val _state = MutableStateFlow(
        clock.current().let { time ->
            UiState(
                token = store.token,
                email = store.email,
                now = time.now,
                clockValid = time.valid,
                content = contentRepository.content.value?.value,
                forecast = weatherRepository.forecast.value?.value,
                meals = mealRepository.meals.value,
                weeks = calendarRepository.weeks.value,
                location = store.location,
                schedule = store.schedule,
                brightness = store.brightness,
                dismissedDue = store.dismissedDue
            )
        }
    )
    val state: StateFlow<UiState> = _state

    private val connectivity = application.getSystemService(ConnectivityManager::class.java)
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) =
            setConnected(capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET))

        override fun onLost(network: Network) = setConnected(false)
    }

    init {
        _state.update { it.copy(queued = completionQueue.all().associateBy { c -> c.taskId }, shoppingQueued = shoppingChecks.all().associateBy { c -> c.itemId }) }
        // Los repositorios publican la copia en disco y cada descarga buena: la pantalla siempre tiene lo último.
        viewModelScope.launch { contentRepository.content.collect { c -> _state.update { it.copy(content = c?.value, contentFetchedAt = c?.fetchedAt) } } }
        viewModelScope.launch { weatherRepository.forecast.collect { f -> _state.update { it.copy(forecast = f?.value) } } }
        viewModelScope.launch { mealRepository.meals.collect { m -> _state.update { it.copy(meals = m) } } }
        viewModelScope.launch { calendarRepository.weeks.collect { w -> _state.update { it.copy(weeks = w) } } }
        setConnected(connectivity.getNetworkCapabilities(connectivity.activeNetwork)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true)
        connectivity.registerDefaultNetworkCallback(networkCallback)
    }

    override fun onCleared() {
        connectivity.unregisterNetworkCallback(networkCallback)
    }

    /** Al recuperar la red se sincroniza enseguida, sin esperar al siguiente ciclo. */
    private fun setConnected(connected: Boolean) {
        val was = _state.value.connected
        _state.update { it.copy(connected = connected) }
        if (connected && !was) refreshNow()
    }

    /** Bucle mientras la actividad está visible: reloj cada minuto; contenido y tiempo cuando caducan (5 y 30 min). */
    suspend fun run() {
        // Pantalla vinculada: la pasada horaria (WorkManager) corre aunque la actividad esté parada (R1-02).
        if (store.displayId != null) UpdateScheduler.ensure(getApplication())
        while (true) {
            tick()
            if (_state.value.token != null && completionQueue.all().isNotEmpty()) flushCompletions()
            if (_state.value.clockValid) {
                // dashboard-sesion: renovar antes de que el JWT caduque (y al arrancar, si ya toca).
                if (session.needsProactiveRenewal() && session.renew() is Session.Outcome.Rejected) logout(expired = true)
                if (contentRepository.isStale()) refreshContent()
                if (weatherRepository.isStale()) refreshWeather()
                if (mealRepository.isStale(_state.value.now.toLocalDate())) refreshMeals()
                // Pantalla del hogar: su configuración se relee cada 5 minutos (lo que decide el móvil)
                if (store.displayId != null && System.currentTimeMillis() - configFetchedAt >= CONFIG_MAX_AGE_MS) refreshDisplayConfig()
                runUpdateTick()
            }
            delay(60_000 - System.currentTimeMillis() % 60_000 + 50)
        }
    }

    private fun tick() {
        val time = clock.current()
        _state.update { it.copy(now = time.now, clockValid = time.valid) }
    }

    /** Fuerza la sincronización (al recuperar la red, tras iniciar sesión...). */
    fun refreshNow() {
        viewModelScope.launch {
            flushCompletions()
            tick()
            if (!_state.value.clockValid) return@launch
            refreshContent()
            refreshWeather()
            refreshMeals()
        }
    }

    /** Sin hora válida no se pide nada: las fechas de la petición serían las de fábrica. */
    private suspend fun refreshContent() {
        if (_state.value.token == null) return
        report(session.authorized { contentRepository.refresh(it, LocalDate.now()) })
    }

    /**
     * El menú es opcional: si falla (sin permiso `menu.view`, hogar ambiguo, red) la tarjeta se queda con la copia o se
     * oculta, sin marcar el dashboard como sin conexión. Solo un 401 cierra la sesión.
     */
    private suspend fun refreshMeals() {
        if (_state.value.token == null) return
        val result = session.authorized { mealRepository.refresh(it, _state.value.now.toLocalDate()) }
        recordDiagnostic("menú de hoy", result)
        if (result.exceptionOrNull() is SessionExpired || result.exceptionOrNull()?.isUnauthorized == true) logout(expired = true)
    }

    /** Actualización remota (dashboard-actualizacion-pantalla-apagada): una pasada en su propia corrutina. */
    private fun runUpdateTick() {
        viewModelScope.launch {
            updateJob.tick(clockValid = ScreenSchedule.clockValid())
            _state.update { it.copy(updateInfo = updateSummary()) }
        }
    }

    /** Línea de Diagnóstico: versión instalada, canal, última comprobación y último resultado. */
    private fun updateSummary(): String {
        val last = if (store.updateLastCheckAt == 0L) "nunca" else Freshness.ago(System.currentTimeMillis() - store.updateLastCheckAt)
        return "Versión ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE}) · canal ${store.updateChannel ?: "estable"} · " +
            "comprobación: $last · ${store.updateResult ?: "sin datos"}"
    }

    /** Relee la configuración de la pantalla (horario, brillo, ubicación) y la aplica. Sin red, queda la última. */
    private suspend fun refreshDisplayConfig() {
        if (store.displayId == null || _state.value.token == null) return
        val result = session.authorized { token ->
            runCatching {
                displayApi.config(bearer(token), BuildConfig.VERSION_CODE.toString(), BuildConfig.VERSION_NAME, UpdatePolicy.headerValue(store.updateResult)).bodyOrThrow()
            }
        }
        recordDiagnostic("configuración de la pantalla", result)
        val error = result.exceptionOrNull()
        // 401: la sesión ya no vale (se conserva la cola). 404: el hogar revocó la pantalla: sus toques pendientes no se
        // envían con la sesión nueva (R2-02), así que el cierre no es por caducidad.
        if (error is HttpError && error.code == 404) {
            logout(expired = false)
            return
        }
        if (error is SessionExpired || error?.isUnauthorized == true) {
            logout(expired = true)
            return
        }
        result.onSuccess { applyDisplayConfig(it) }
    }

    /** La configuración del hogar manda: brillo, horario y ubicación de la pantalla se guardan como los de la app. */
    private fun applyDisplayConfig(config: DisplayConfig) {
        configFetchedAt = System.currentTimeMillis()
        _state.update {
            it.copy(noDisplayCalendars = config.calendar_ids.isNullOrEmpty(), noDisplayTaskLists = config.task_list_ids.isNullOrEmpty())
        }
        config.settings?.let { settings ->
            store.brightness = settings.brightness?.toFloat()?.coerceIn(0.05f, 1f)
            settings.schedule?.let { store.schedule = it }
            settings.location?.let { store.location = it }
            _state.update { it.copy(brightness = store.brightness, schedule = store.schedule, location = store.location) }
            ScreenSchedule.reschedule(getApplication())
        }
        // Una selección nueva de calendarios o listas cambia el contenido: se descarga ya, sin esperar a caducar.
        // Va fuera de los ajustes: una pantalla sin ajustes también debe ver su selección nueva.
        refreshNow()
    }

    private fun recordDiagnostic(endpoint: String, result: Result<*>) {
        diagnostics.record(endpoint, result)
        _state.update { it.copy(diagnostics = diagnostics.snapshot()) }
    }

    /**
     * Vinculación de la pantalla (sin sesión): pide código y sondea cada 3 s hasta que el móvil lo confirma. Mientras
     * hay sesión no hace nada; sin red espera.
     */
    suspend fun runPairing() {
        while (true) {
            if (_state.value.token == null && _state.value.connected) {
                val current = _state.value.pairing
                val next = when (current) {
                    is PairingState.Waiting -> pairing.poll(current)
                    is PairingState.Linked -> pairing.start()
                    else -> pairing.start()
                }
                if (next is PairingState.Linked) {
                    store.token = next.token
                    store.refreshToken = next.refreshToken
                    store.displayId = next.displayId
                    UpdateScheduler.ensure(getApplication())
                    store.email = null
                    _state.update { it.copy(token = next.token, email = null, pairing = PairingState.Idle, sessionExpired = false) }
                    refreshNow()
                    refreshDisplayConfig()
                } else {
                    _state.update { it.copy(pairing = next) }
                }
            }
            delay(PAIRING_POLL_MS)
        }
    }

    /**
     * Cinco toques en el logo en menos de tres segundos muestran el formulario de email y contraseña (modo técnico, Q4).
     */
    fun logoTap() {
        // En el formulario técnico, un toque vuelve al código de vinculación
        if (_state.value.technical) {
            _state.update { it.copy(technical = false) }
            return
        }
        val now = System.currentTimeMillis()
        logoTaps.addLast(now)
        while (logoTaps.isNotEmpty() && now - logoTaps.first() > TECHNICAL_TAP_WINDOW_MS) logoTaps.removeFirst()
        if (logoTaps.size >= TECHNICAL_TAPS) {
            logoTaps.clear()
            _state.update { it.copy(technical = !it.technical) }
        }
    }

    private suspend fun refreshWeather() {
        val location = _state.value.location ?: return
        report(weatherRepository.refresh(location), "tiempo")
    }

    /** Carga la semana del calendario que empieza en [monday] si no está en caché o ha caducado. */
    fun loadWeek(monday: LocalDate) {
        if (_state.value.token == null) return
        if (!calendarRepository.isStale(monday)) return
        viewModelScope.launch { report(session.authorized { calendarRepository.refresh(it, monday) }, "calendario") }
    }

    /** Abre la página Menú: primero el perfil (día de inicio y franjas), después la semana y la compra. */
    fun openMealWeek() {
        viewModelScope.launch {
            loadMealProfile()
            val s = _state.value
            loadMealWeek(s.mealWeekStart ?: MealWeekGrid.weekStartOf(LocalDate.now(), s.weekStartDay))
            loadShopping()
            // Los marcados que se quedaron sin red se reenvían al volver a Menú.
            if (shoppingChecks.all().isNotEmpty()) flushShoppingChecks()
        }
    }

    /**
     * Marca o desmarca un artículo de la compra (fase B). Se ve al momento y queda 5 s para «Deshacer»; tocar otra vez
     * durante la ventana lo deshace. Después pasa a la cola del marco y se envía.
     */
    fun toggleShoppingItem(item: ShoppingWebItem) {
        if (shoppingUndoJobs.containsKey(item.id)) {
            undoShoppingCheck(item.id)
            return
        }
        val checkedNow = _state.value.shoppingQueued[item.id]?.checked ?: ShoppingSections.isDone(item)
        val next = ShoppingCheck(item.id, !checkedNow, UUID.randomUUID().toString(), System.currentTimeMillis())
        _state.update { it.copy(shoppingPending = it.shoppingPending + (item.id to next)) }
        shoppingUndoJobs[item.id] = viewModelScope.launch {
            delay(UNDO_MILLIS)
            commitShoppingCheck(item.id)
        }
    }

    /** «Deshacer»: nada sale hacia el servidor. */
    fun undoShoppingCheck(itemId: Long) {
        shoppingUndoJobs.remove(itemId)?.cancel()
        _state.update { it.copy(shoppingPending = it.shoppingPending - itemId) }
    }

    /** «Deshacer» del último marcado dentro de la ventana. */
    fun undoLastShoppingCheck() {
        _state.value.shoppingPending.values.maxByOrNull { it.createdAt }?.let { undoShoppingCheck(it.itemId) }
    }

    private fun commitShoppingCheck(itemId: Long) {
        shoppingUndoJobs.remove(itemId)
        val check = _state.value.shoppingPending[itemId] ?: return
        shoppingChecks.add(check)
        _state.update {
            it.copy(shoppingPending = it.shoppingPending - itemId, shoppingQueued = shoppingChecks.all().associateBy { c -> c.itemId })
        }
        viewModelScope.launch { flushShoppingChecks() }
    }

    /**
     * Envía la cola de la compra en orden. Éxito: quita el marcado y deja el estado del servidor en la lista. Error
     * permanente (403, 404, clave no válida): quita el marcado y avisa. Sin red o fallo transitorio: se queda en la cola.
     */
    private suspend fun flushShoppingChecks() {
        shoppingFlushLock.withLock {
            for (check in shoppingChecks.all()) {
                if (_state.value.token == null) return
                val result = session.authorized { token ->
                    runCatching {
                        api.checkShoppingItem(
                            bearer(token),
                            ShoppingCheckRequest(check.itemId, if (check.checked) "checked" else "pending", check.requestId)
                        ).bodyOrThrow()
                    }
                }
                when (completionOutcome(result.exceptionOrNull())) {
                    CompletionOutcome.Sent -> {
                        shoppingChecks.remove(check.requestId)
                        val newState = if (check.checked) "checked" else "pending"
                        _state.update { s ->
                            s.copy(shopping = s.shopping?.let { list ->
                                list.copy(items = list.items?.map { if (it.id == check.itemId) it.copy(state = newState) else it })
                            })
                        }
                    }
                    CompletionOutcome.Discard -> {
                        shoppingChecks.remove(check.requestId)
                        _state.update { it.copy(completionNotice = "No se pudo marcar un artículo de la compra: no tienes permiso o ya no existe.") }
                    }
                    CompletionOutcome.Unauthorized -> {
                        logout(expired = true)
                        return
                    }
                    CompletionOutcome.Retry -> return
                }
                _state.update { it.copy(shoppingQueued = shoppingChecks.all().associateBy { c -> c.itemId }) }
            }
        }
    }

    /** Día de inicio de semana y franjas del hogar. Sin ellos se usan los valores por defecto. */
    private suspend fun loadMealProfile() {
        if (_state.value.token == null) return
        val result = session.authorized { token ->
            runCatching {
                val response = api.mealProfile(bearer(token))
                if (!response.isSuccessful) throw HttpError(response.code())
                response.body() ?: MealProfileSafe()
            }
        }
        recordDiagnostic("perfil del menú", result)
        result.onSuccess { profile ->
            _state.update {
                it.copy(
                    weekStartDay = profile.week_start_day?.takeIf { d -> d in 1..7 } ?: 1,
                    enabledSlots = profile.slots?.filter { s -> s.enabled }?.mapNotNull { s -> s.slot }?.toSet(),
                    slotTimes = profile.slots.orEmpty()
                        .mapNotNull { s -> s.slot?.let { slot -> s.time?.takeIf { t -> t.isNotBlank() }?.let { t -> slot to t } } }
                        .toMap()
                )
            }
        }
        result.onFailure { error -> if (error.menuDenied()) _state.update { it.copy(menuAccess = false) } }
    }

    /** Compra del hogar para el panel de Menú; sin sesión o con fallo, el panel lo dice. */
    private fun loadShopping() {
        if (_state.value.token == null) return
        viewModelScope.launch {
            val result = session.authorized { token ->
                runCatching {
                    val response = api.shopping(bearer(token))
                    if (!response.isSuccessful) throw HttpError(response.code())
                    response.body() ?: ShoppingListResponse()
                }
            }
            recordDiagnostic("compra", result)
            result.onSuccess { list -> _state.update { it.copy(shopping = list, shoppingFailed = false) } }
            result.onFailure { _state.update { s -> s.copy(shoppingFailed = true) } }
        }
    }

    /** Cambia de semana en el menú (−1 anterior, +1 siguiente), sin salir de una semana atrás y dos adelante. */
    fun shiftMealWeek(weeks: Int) {
        val s = _state.value
        val current = MealWeekGrid.weekStartOf(LocalDate.now(), s.weekStartDay)
        val target = (s.mealWeekStart ?: current).plusWeeks(weeks.toLong())
        if (target.isBefore(current.minusWeeks(1)) || target.isAfter(current.plusWeeks(2))) return
        loadMealWeek(target)
    }

    private fun loadMealWeek(monday: LocalDate) {
        _state.update { it.copy(mealWeekStart = monday, mealWeek = null, mealWeekFailed = false) }
        if (_state.value.token == null) return
        viewModelScope.launch {
            val result = session.authorized { token ->
                // Sin plan para la semana el servidor responde null (get_meal_plan): es semana vacía, no un fallo.
                runCatching {
                    val response = api.mealPlan(bearer(token), monday.toString())
                    if (!response.isSuccessful) throw HttpError(response.code())
                    response.body() ?: MealPlanWeekResponse()
                }
            }
            recordDiagnostic("menú de la semana", result)
            result.onSuccess { plan -> _state.update { if (it.mealWeekStart == monday) it.copy(mealWeek = plan, mealWeekFailed = false) else it } }
            result.onFailure { error ->
                _state.update { s -> if (s.mealWeekStart == monday) s.copy(mealWeekFailed = true) else s }
                if (error.menuDenied()) _state.update { it.copy(menuAccess = false) }
            }
            if (result.exceptionOrNull() is SessionExpired || result.exceptionOrNull()?.isUnauthorized == true) logout(expired = true)
        }
    }

    /**
     * Marca o desmarca [task] (dashboard-marcar-hecho). El cambio se ve al momento y queda 5 s para «Deshacer»; después
     * pasa a la cola del marco y se envía. Tocar otra vez durante la ventana lo deshace.
     */
    fun toggleTask(task: Task) {
        if (_state.value.pending.containsKey(task.id)) {
            undoCompletion(task.id)
            return
        }
        val done = task.isDone(_state.value.queued[task.id])
        val next = Completion(task.id, completed = !done, requestId = UUID.randomUUID().toString(), createdAt = System.currentTimeMillis())
        _state.update { it.copy(pending = it.pending + (task.id to next)) }
        undoJobs[task.id] = viewModelScope.launch {
            delay(UNDO_MILLIS)
            commitCompletion(task.id)
        }
    }

    /** «Deshacer»: nada sale hacia el servidor. */
    fun undoCompletion(taskId: Int) {
        undoJobs.remove(taskId)?.cancel()
        _state.update { it.copy(pending = it.pending - taskId) }
    }

    private fun commitCompletion(taskId: Int) {
        undoJobs.remove(taskId)
        val completion = _state.value.pending[taskId] ?: return
        completionQueue.add(completion)
        _state.update { it.copy(pending = it.pending - taskId, queued = completionQueue.all().associateBy { c -> c.taskId }) }
        viewModelScope.launch { flushCompletions() }
    }

    /**
     * Envía la cola en orden (R1-01/R1-02). Éxito: quita el toque y refleja el estado en el contenido en memoria. Error
     * permanente (403, 404, 500 «Not Found» de una tarea borrada u oculta...): quita el toque, avisa y pide el contenido
     * de nuevo, para que la casilla vuelva a la verdad del servidor sin bloquear la cola. Un 401 cierra sesión; sin red,
     * 408 o 429 se queda en la cola para la próxima vez.
     */
    private suspend fun flushCompletions() {
        flushLock.withLock {
            var changed = false
            for (completion in completionQueue.all()) {
                if (_state.value.token == null) return
                val result = session.authorized { token ->
                    runCatching {
                        api.completeTask(bearer(token), CompleteTaskRequest(completion.taskId, completion.completed, completion.requestId)).bodyOrThrow()
                    }
                }
                when (completionOutcome(result.exceptionOrNull())) {
                    CompletionOutcome.Sent -> {
                        completionQueue.remove(completion.requestId)
                        _state.update { it.copy(content = it.content?.withTaskDone(completion.taskId, completion.completed)) }
                    }
                    CompletionOutcome.Discard -> {
                        completionQueue.remove(completion.requestId)
                        _state.update { it.copy(completionNotice = "No se pudo marcar la tarea: no tienes permiso o ya no existe.") }
                    }
                    CompletionOutcome.Unauthorized -> {
                        logout(expired = true)
                        return
                    }
                    CompletionOutcome.Retry -> return
                }
                changed = true
                _state.update { it.copy(queued = completionQueue.all().associateBy { c -> c.taskId }) }
            }
            // Al terminar un lote, el servidor manda: vuelve a pedir el contenido (sale de la lista lo completado y reaparece lo descompletado).
            if (changed) refreshContent()
        }
    }

    /** Marca la tarea en el contenido en memoria mientras llega el refresco del servidor. */
    private fun Content.withTaskDone(taskId: Int, done: Boolean): Content = copy(
        tasks = tasks.map { t ->
            if (t.id != taskId) t else t.copy(completed_at = if (done) java.time.LocalDateTime.now(java.time.ZoneOffset.UTC).toString() else null)
        }
    )

    fun dismissCompletionNotice() {
        _state.update { it.copy(completionNotice = null) }
    }

    /** Filtro por persona (U4): tocar un avatar. Tocarlo otra vez, o la ✕ de la píldora, lo quita. */
    fun setPersonFilter(person: Person?) {
        _state.update { it.copy(personFilter = person) }
    }

    /** Cierra un grupo de avisos de vencimiento con todas sus [keys] (N4): no vuelven tras reiniciar el marco. */
    fun dismissDue(keys: List<String>) {
        val dismissed = _state.value.dismissedDue.withDismissed(keys)
        store.dismissedDue = dismissed
        _state.update { it.copy(dismissedDue = store.dismissedDue) }
    }

    /**
     * Botón de sincronizar: vuelve a pedir el contenido de Hoy, las semanas del calendario ya cargadas y el
     * tiempo, aunque no hayan caducado. Dura al menos un segundo para que se vea el giro.
     */
    fun syncAll() {
        if (_state.value.syncing) return
        viewModelScope.launch {
            _state.update { it.copy(syncing = true) }
            val started = System.currentTimeMillis()
            tick()
            if (_state.value.clockValid) {
                refreshContent()
                if (_state.value.token != null) {
                    calendarRepository.loaded().forEach { monday -> report(session.authorized { calendarRepository.refresh(it, monday) }, "calendario") }
                }
                refreshWeather()
                refreshMeals()
            }
            delay((1000 - (System.currentTimeMillis() - started)).coerceAtLeast(0))
            _state.update { it.copy(syncing = false) }
        }
    }

    /** Estado de la conexión según la última petición. Si falla, la pantalla sigue con la copia en caché. */
    private fun report(result: Result<*>, endpoint: String = "eventos y tareas") {
        if (_state.value.token == null) return
        recordDiagnostic(endpoint, result)
        val error = result.exceptionOrNull()
        when {
            error == null -> _state.update { it.copy(online = true) }
            error is SessionExpired || error.isUnauthorized -> logout(expired = true)
            else -> _state.update { it.copy(online = false) }
        }
    }

    fun login(email: String, password: String) {
        _state.update { it.copy(loggingIn = true, loginError = null) }
        viewModelScope.launch {
            try {
                val response = api.auth(AuthRequest(email.trim(), password))
                val token = response.body()?.token
                if (!response.isSuccessful || token == null) {
                    _state.update { it.copy(loggingIn = false, loginError = "Email o contraseña incorrectos") }
                    return@launch
                }
                store.token = token
                store.refreshToken = response.body()?.refresh_token
                store.email = email.trim()
                _state.update { it.copy(token = token, email = email.trim(), loggingIn = false, sessionExpired = false) }
                refreshNow()
            } catch (e: Exception) {
                _state.update { it.copy(loggingIn = false, loginError = "Sin conexión con el servidor") }
            }
        }
    }

    /** [expired]: la sesión caducó y no se pudo renovar; el login lo explica. */
    /**
     * Cierra la sesión. Un cierre explícito (o desvincular la pantalla) descarta los toques pendientes y en cola: eran de
     * esta sesión y no deben enviarse con otra (R1-05). Un 401 (sesión caducada) conserva la cola para el próximo inicio.
     */
    fun logout(expired: Boolean = false) {
        store.logout()
        contentRepository.clear()
        calendarRepository.clear()
        mealRepository.clear()
        configFetchedAt = 0L
        if (!expired) {
            undoJobs.values.forEach { it.cancel() }
            undoJobs.clear()
            completionQueue.clear()
        }
        _state.update {
            it.copy(
                token = null,
                sessionExpired = expired,
                pairing = PairingState.Idle,
                noDisplayCalendars = false,
                noDisplayTaskLists = false,
                pending = if (expired) it.pending else emptyMap(),
                queued = if (expired) it.queued else emptyMap(),
                personFilter = null
            )
        }
    }

    fun searchLocation(query: String) {
        if (query.isBlank()) return
        _state.update { it.copy(geoSearching = true) }
        viewModelScope.launch {
            val results = runCatching { api.geocode(Api.geocodeUrl(query.trim())).body()?.results }.getOrNull().orEmpty()
            _state.update { it.copy(geoResults = results, geoSearching = false) }
        }
    }

    fun selectLocation(result: GeoResult) {
        val location = Location(
            name = result.name,
            detail = listOfNotNull(result.admin1, result.country).joinToString(", "),
            latitude = result.latitude,
            longitude = result.longitude
        )
        store.location = location
        weatherRepository.clear()
        _state.update { it.copy(location = location, geoResults = emptyList()) }
        viewModelScope.launch { refreshWeather() }
    }

    fun setSchedule(schedule: Schedule) {
        store.schedule = schedule
        _state.update { it.copy(schedule = schedule) }
        ScreenSchedule.reschedule(getApplication())
    }

    /**
     * Desde el reloj nocturno: vuelve el dashboard. Fuera de horario, solo durante [ScreenSchedule.GRACE_MINUTES];
     * el reloj pedido con la luna se quita del todo.
     */
    fun peek() {
        _state.update { it.copy(peekUntil = LocalDateTime.now().plusMinutes(ScreenSchedule.GRACE_MINUTES), nightUntil = null) }
    }

    /**
     * La luna de la barra lateral. Con el horario y el reloj nocturno activos, pasa al reloj (hasta que se toque o
     * hasta el siguiente encendido) y devuelve true; si no, false y la pantalla se apaga de verdad.
     */
    fun nightNow(): Boolean {
        val schedule = _state.value.schedule
        if (!schedule.enabled || schedule.screenOff || !_state.value.clockValid) return false
        _state.update { it.copy(nightUntil = ScreenSchedule.nextOn(schedule, it.now), peekUntil = null) }
        return true
    }

    fun setBrightness(value: Float?) {
        store.brightness = value
        _state.update { it.copy(brightness = value) }
    }

    private companion object {
        /** La configuración de la pantalla se relee cada 5 minutos. */
        const val CONFIG_MAX_AGE_MS = 5 * 60_000L
        /** Intervalo de sondeo de la vinculación. */
        const val PAIRING_POLL_MS = 3_000L
        /** Toques en el logo para el modo técnico, dentro de la ventana. */
        const val TECHNICAL_TAPS = 5
        const val TECHNICAL_TAP_WINDOW_MS = 3_000L
        /** Ventana de «Deshacer» antes de enviar un toque de «hecho». */
        const val UNDO_MILLIS = 5_000L
    }
}

/** El servidor niega el menú a esta cuenta (sin `menu.view` o sin hogar): Menú no se ofrece. */
private fun Throwable.menuDenied(): Boolean = this is HttpError && (code == 403 || code == 400)

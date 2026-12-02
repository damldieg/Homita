package com.dld.homita.dashboard.data.repository

import com.dld.homita.dashboard.data.Api
import com.dld.homita.dashboard.data.Content
import com.dld.homita.dashboard.data.bodyOrThrow
import com.dld.homita.dashboard.data.cache.Cached
import com.dld.homita.dashboard.data.cache.CachedResource
import com.dld.homita.dashboard.data.cache.DiskCache
import com.dld.homita.dashboard.data.UPCOMING_WINDOW_DAYS
import com.dld.homita.dashboard.data.sortedForDisplay
import kotlinx.coroutines.flow.StateFlow
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.TimeZone

/**
 * Contenido de Hoy: todos los eventos desde el día 1 del mes de hace [PAST_MONTHS] meses hasta hoy+13 inclusive
 * (el calendario de Hoy marca también los días pasados; Próximos eventos llegan a hoy+13, rango cerrado para que
 * las series devuelvan todas sus ocurrencias), las sesiones de rutina de esta semana y las tareas pendientes, de los
 * calendarios y listas marcados para el dashboard.
 */
class ContentRepository(private val api: Api, cache: DiskCache) {
    private val resource = CachedResource<Content>(cache, "content", Content::class.java, MAX_AGE_MS)

    val content: StateFlow<Cached<Content>?> = resource.data

    fun isStale() = resource.isStale()

    suspend fun refresh(token: String, today: LocalDate): Result<Content> = resource.refresh {
        val auth = bearer(token)
        val zone = TimeZone.getDefault().id
        // Igual que la app: la hora local se envía como segundos epoch en UTC.
        val start = today.atStartOfDay().toEpochSecond(ZoneOffset.UTC)
        val monthStart = today.withDayOfMonth(1).minusMonths(PAST_MONTHS).atStartOfDay().toEpochSecond(ZoneOffset.UTC)
        val end = today.plusDays(ROUTINE_DAYS).atStartOfDay().toEpochSecond(ZoneOffset.UTC) - 1
        val eventsEnd = today.plusDays(UPCOMING_WINDOW_DAYS + 1).atStartOfDay().toEpochSecond(ZoneOffset.UTC) - 1
        Content(
            events = api.events(auth, monthStart, eventsEnd, routine = false, timezone = zone).bodyOrThrow().sortedForDisplay(),
            sessions = api.events(auth, start, end, routine = true, timezone = zone).bodyOrThrow().sortedForDisplay(),
            tasks = api.tasks(auth).bodyOrThrow().filter { it.completed_at == null }
        )
    }

    fun clear() = resource.clear()

    companion object {
        /** Días de rutinas que se descargan: hoy y los 6 siguientes. */
        const val ROUTINE_DAYS = 7L
        /** Meses de eventos pasados que se descargan, para el calendario de Hoy. */
        const val PAST_MONTHS = 12L
        const val MAX_AGE_MS = 5 * 60_000L
    }
}

internal fun bearer(token: String) = "Bearer $token"

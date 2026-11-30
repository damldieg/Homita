package com.dld.homita.dashboard.data

import java.time.LocalDateTime

/** Bloque «MAÑANA» de la agenda: el primer evento de mañana o, si no hay ninguno, [event] nulo («Sin eventos»). */
data class TomorrowBlock(val event: Event?)

/** Hoy quedan tantos eventos o menos para que se enseñe el bloque «MAÑANA». */
const val TOMORROW_MAX_REMAINING = 2

/**
 * Bloque de mañana para la agenda. Solo si hoy quedan [TOMORROW_MAX_REMAINING] eventos o menos ([remainingToday]);
 * si no, null. Las fechas son locales del hogar, sin zona. Se ignoran los eventos «en curso» (ya salen en su bloque).
 */
fun tomorrowBlock(events: List<Event>, now: LocalDateTime, remainingToday: Int): TomorrowBlock? {
    if (remainingToday > TOMORROW_MAX_REMAINING) return null
    val today = now.toLocalDate()
    val tomorrow = today.plusDays(1)
    val first = events
        .filter { !it.isOngoing(today) && it.at.toLocalDate() == tomorrow }
        .minByOrNull { it.at }
    return TomorrowBlock(first)
}

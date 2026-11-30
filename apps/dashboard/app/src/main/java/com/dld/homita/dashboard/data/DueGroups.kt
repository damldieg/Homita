package com.dld.homita.dashboard.data

import java.time.LocalDateTime
import java.time.temporal.ChronoUnit
import java.util.Locale

/**
 * Avisos de vencimiento agrupados: los que son de la misma tarea, o tienen el mismo título (sin espacios ni
 * mayúsculas) y vencen el mismo minuto, salen como una sola fila («· 2 avisos»). Cerrar el grupo cierra todas sus
 * claves ([keys], formato de [TaskDue.key]).
 */
data class DueGroup(val banners: List<TaskDue.DueBanner>) {
    /** Primer aviso del grupo: da el título y la fecha que se enseñan. */
    val first: TaskDue.DueBanner get() = banners.first()
    val title: String get() = first.task.title.trim()
    val due: LocalDateTime get() = first.due

    /** Claves de cierre de todos los avisos del grupo. */
    val keys: List<String> get() = banners.map { it.key }

    /** Cuántos avisos agrupa. */
    val count: Int get() = banners.size
}

private fun normalizedTitle(banner: TaskDue.DueBanner) = banner.task.title.trim().lowercase(Locale.ROOT)

private fun sameGroup(a: TaskDue.DueBanner, b: TaskDue.DueBanner): Boolean =
    a.task.id == b.task.id ||
        (normalizedTitle(a) == normalizedTitle(b) &&
            a.due.truncatedTo(ChronoUnit.MINUTES) == b.due.truncatedTo(ChronoUnit.MINUTES))

/**
 * Agrupa [banners] (de [TaskDue.banners]) y los ordena por fecha: las vencidas, que tienen la fecha más antigua,
 * van primero. Dentro de un grupo se conserva el orden de entrada.
 */
fun TaskDue.group(banners: List<TaskDue.DueBanner>): List<DueGroup> {
    val groups = mutableListOf<MutableList<TaskDue.DueBanner>>()
    banners.sortedBy { it.due }.forEach { banner ->
        val target = groups.firstOrNull { group -> group.any { sameGroup(it, banner) } }
        if (target != null) target.add(banner) else groups.add(mutableListOf(banner))
    }
    return groups.map { DueGroup(it) }
}

/** Cierres guardados más las [keys] de un grupo, de una vez (una sola escritura a disco). */
fun Set<String>.withDismissed(keys: List<String>): Set<String> = this + keys

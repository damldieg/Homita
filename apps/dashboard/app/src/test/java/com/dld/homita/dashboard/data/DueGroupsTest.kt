package com.dld.homita.dashboard.data

import java.time.LocalDateTime
import org.junit.Assert.assertEquals
import org.junit.Test

/** Agrupación de avisos repetidos y cierre de todas las claves del grupo. */
class DueGroupsTest {
    private fun banner(id: Int, title: String, due: LocalDateTime): TaskDue.DueBanner {
        val dueAt = "${due.toLocalDate()} ${due.toLocalTime()}:00".replace("T", " ")
        val task = Task(
            id = id, task_list_id = 1, task_list_name = null, task_list_color = null, title = title,
            order = id, completed_at = null, priority = "alta", due_at = dueAt,
        )
        return TaskDue.DueBanner(task, due, TaskDue.key(task))
    }

    private val noon = LocalDateTime.of(2026, 12, 1, 12, 0)

    @Test
    fun `mismo titulo y minuto agrupa sin distinguir mayusculas ni espacios`() {
        val groups = TaskDue.group(listOf(banner(1, "Pagar impuesto aguas", noon), banner(2, " pagar IMPUESTO aguas ", noon.plusSeconds(20))))
        assertEquals(1, groups.size)
        assertEquals(2, groups[0].count)
    }

    @Test
    fun `distinto minuto no agrupa`() {
        val groups = TaskDue.group(listOf(banner(1, "Pagar", noon), banner(2, "Pagar", noon.plusMinutes(1))))
        assertEquals(2, groups.size)
    }

    @Test
    fun `la misma tarea nunca duplica`() {
        val groups = TaskDue.group(listOf(banner(1, "Pagar", noon), banner(1, "Pagar", noon.plusHours(3))))
        assertEquals(1, groups.size)
    }

    @Test
    fun `las vencidas van primero`() {
        val groups = TaskDue.group(listOf(banner(1, "Futura", noon.plusHours(5)), banner(2, "Vencida", noon.minusHours(2))))
        assertEquals(listOf("Vencida", "Futura"), groups.map { it.title })
    }

    @Test
    fun `las claves son las de todo el grupo y cerrar las guarda todas`() {
        val group = TaskDue.group(listOf(banner(1, "Pagar", noon), banner(2, "Pagar", noon))).single()
        assertEquals(listOf("1@2026-12-01 12:00:00", "2@2026-12-01 12:00:00"), group.keys)
        assertEquals(setOf("9@x", "1@2026-12-01 12:00:00", "2@2026-12-01 12:00:00"), setOf("9@x").withDismissed(group.keys))
    }
}

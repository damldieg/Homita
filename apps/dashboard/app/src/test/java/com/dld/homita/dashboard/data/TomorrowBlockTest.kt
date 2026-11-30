package com.dld.homita.dashboard.data

import java.time.LocalDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Bloque «MAÑANA» de la agenda de Hoy. */
class TomorrowBlockTest {
    private val now = LocalDateTime.of(2026, 12, 1, 10, 0)

    private fun event(id: Int, at: LocalDateTime, end: String? = null) = Event(
        id = id, calendar_id = 1, calendar_name = null, calendar_color = null, title = "E$id",
        date_at = at.format(SQL_DATE_TIME), end_date = end,
    )

    @Test
    fun `con dos o menos en hoy sale el primero de manana`() {
        val events = listOf(event(2, now.plusDays(1).withHour(15)), event(1, now.plusDays(1).withHour(9)))
        assertEquals(1, tomorrowBlock(events, now, 2)?.event?.id)
        assertEquals(1, tomorrowBlock(events, now, 0)?.event?.id)
    }

    @Test
    fun `con mas de dos en hoy no sale`() {
        assertNull(tomorrowBlock(listOf(event(1, now.plusDays(1))), now, 3))
    }

    @Test
    fun `sin eventos de manana el bloque va vacio`() {
        val block = tomorrowBlock(listOf(event(1, now.plusDays(2))), now, 1)
        assertNull(block?.event)
        assertEquals(TomorrowBlock(null), block)
    }

    @Test
    fun `evento de dia completo a medianoche cuenta como de manana`() {
        val midnight = LocalDateTime.of(2026, 12, 2, 0, 0)
        assertEquals(1, tomorrowBlock(listOf(event(1, midnight)), now, 0)?.event?.id)
    }

    @Test
    fun `borde de medianoche las 23-59 de hoy no son de manana`() {
        val late = LocalDateTime.of(2026, 12, 1, 23, 59)
        assertNull(tomorrowBlock(listOf(event(1, late)), now, 0)?.event)
    }

    @Test
    fun `un evento en curso desde hoy no es el de manana`() {
        val ongoing = event(1, LocalDateTime.of(2026, 12, 1, 8, 0), end = "2026-12-03")
        assertNull(tomorrowBlock(listOf(ongoing), now, 0)?.event)
    }
}

package com.dld.homita.dashboard.data

import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime

/**
 * Tipos de calendario (0056): decodificación tolerante de los campos nuevos, etiqueta de todo el día,
 * texto de edad del cumpleaños y orden de visualización (todo el día primero en su día).
 */
class EventLabelTest {
    private val sql = java.time.format.DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss")

    private fun event(
        id: Int = 1,
        dateAt: String = "2026-11-10 09:00:00",
        allDay: Boolean? = null,
        occurrenceDate: String? = null,
        years: Int? = null,
        calendarType: String? = null
    ) = Event(
        id, 1, "Casa", "#000000", "E$id", dateAt,
        all_day = allDay, occurrence_date = occurrenceDate, years = years, calendar_type = calendarType
    )

    // --- Decodificación tolerante (AC3) ---

    @Test
    fun jsonWithoutNewFieldsDecodesAllAsNull() {
        val json = """[{"id":1,"calendar_id":1,"calendar_name":"Casa","calendar_color":"#000000",""" +
            """"title":"Evento","date_at":"2026-11-10 09:00:00"}]"""
        val events: List<Event> = Gson().fromJson(json, object : TypeToken<List<Event>>() {}.type)
        assertNull(events[0].all_day)
        assertNull(events[0].occurrence_date)
        assertNull(events[0].years)
        assertNull(events[0].calendar_type)
    }

    @Test
    fun jsonWithNewFieldsParsesThem() {
        val json = """[{"id":1,"calendar_id":1,"calendar_name":"Casa","calendar_color":"#000000",""" +
            """"title":"Cumple","date_at":"2026-11-10 00:00:00","all_day":true,"occurrence_date":"2026-11-10",""" +
            """"years":5,"calendar_type":"birthday"}]"""
        val events: List<Event> = Gson().fromJson(json, object : TypeToken<List<Event>>() {}.type)
        val e = events[0]
        assertEquals(true, e.all_day)
        assertEquals("2026-11-10", e.occurrence_date)
        assertEquals(5, e.years)
        assertEquals("birthday", e.calendar_type)
    }

    // --- Etiqueta y edad (AC1, AC2) ---

    @Test
    fun timeLabelIsAllDayOrHour() {
        assertEquals(ALL_DAY_LABEL, event(allDay = true, dateAt = "2026-11-10 00:00:00").timeLabel())
        assertEquals("09:30", event(dateAt = "2026-11-10 09:30:00").timeLabel())
    }

    @Test
    fun birthdayLabelOnlyForBirthdaysWithYears() {
        assertEquals("Cumple 5", event(calendarType = "birthday", years = 5).birthdayLabel())
        assertNull(event(calendarType = "birthday", years = null).birthdayLabel())
        assertNull(event(calendarType = "general", years = 5).birthdayLabel())
        assertNull(event(calendarType = null, years = 5).birthdayLabel())
    }

    // --- Orden de visualización (AC1) ---

    @Test
    fun allDayComesFirstWithinItsDay() {
        val at = LocalDate.of(2026, 11, 10).atTime(10, 0)
        val morning = event(1, at.format(sql))
        val allDay = event(2, "2026-11-10 00:00:00", allDay = true)
        val later = event(3, at.plusHours(2).format(sql))
        assertEquals(listOf(2, 1, 3), listOf(morning, allDay, later).sortedForDisplay().map { it.id })
    }

    @Test
    fun sortedForDisplayGroupsByDayThenAllDayFirst() {
        val day2 = event(4, "2026-11-11 09:00:00")
        val day1Late = event(1, "2026-11-10 18:00:00")
        val day2AllDay = event(5, "2026-11-11 00:00:00", allDay = true)
        val day1Early = event(2, "2026-11-10 08:00:00")
        assertEquals(
            listOf(2, 1, 5, 4),
            listOf(day2, day1Late, day2AllDay, day1Early).sortedForDisplay().map { it.id }
        )
    }

    // --- upcomingWindowEvents consume el orden (R1-01) ---

    @Test
    fun upcomingWindowEventsKeepAllDayFirst() {
        val today = LocalDate.of(2026, 11, 10)
        val tomorrowAllDay = event(1, "2026-11-11 00:00:00", allDay = true)
        val tomorrowMorning = event(2, "2026-11-11 08:00:00")
        val ids = upcomingWindowEvents(listOf(tomorrowMorning, tomorrowAllDay), today).map { it.id }
        assertEquals(listOf(1, 2), ids)
    }
}

package com.dld.homita.dashboard.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate

/** Rejilla de la semana del menú (dashboard-menu-semanal): lunes, días, orden de franjas y casillas. */
class MealWeekGridTest {
    private val monday = LocalDate.of(2026, 11, 23)

    private fun item(day: LocalDate, slot: String, title: String, position: Int = 0) =
        MealPlanWeekItem(day.toString(), slot, position, "recipe", title)

    @Test
    fun elLunesEsDeLaSemanaDeCualquierDia() {
        assertEquals(monday, MealWeekGrid.mondayOf(LocalDate.of(2026, 11, 25)))
        assertEquals(monday, MealWeekGrid.mondayOf(monday))
    }

    @Test
    fun laSemanaTieneSieteDiasDesdeElLunes() {
        val days = MealWeekGrid.days(monday)
        assertEquals(7, days.size)
        assertEquals(monday, days.first())
        assertEquals(LocalDate.of(2026, 11, 29), days.last())
    }

    @Test
    fun lasFranjasSeOrdenanComoElDia() {
        val items = listOf(
            item(monday, "dinner", "Sopa"),
            item(monday, "breakfast", "Tostadas"),
            item(monday, "lunch", "Lentejas"),
        )
        assertEquals(listOf("breakfast", "lunch", "dinner"), MealWeekGrid.slots(items))
    }

    @Test
    fun unaCasillaJuntaSusPlatosPorPosicion() {
        val items = listOf(
            item(monday, "lunch", "Ensalada", position = 1),
            item(monday, "lunch", "Pollo", position = 0),
        )
        assertEquals("Pollo · Ensalada", MealWeekGrid.cell(items, monday, "lunch"))
    }

    @Test
    fun unaCasillaVaciaDaNull() {
        val items = listOf(item(monday, "lunch", "Lentejas"))
        assertNull(MealWeekGrid.cell(items, monday.plusDays(1), "lunch"))
        assertNull(MealWeekGrid.cell(items, monday, "dinner"))
    }

    @Test
    fun laSemanaEmpiezaElDiaQueDiceElHogar() {
        val sabado = LocalDate.of(2026, 11, 28)
        assertEquals(LocalDate.of(2026, 11, 22), MealWeekGrid.weekStartOf(sabado, 7))
        assertEquals(LocalDate.of(2026, 11, 23), MealWeekGrid.weekStartOf(sabado, 1))
    }

    @Test
    fun laFranjaSeOcultaSiEstaDeshabilitadaOSinCasillas() {
        val items = listOf(item(monday, "lunch", "Lentejas"), item(monday, "dinner", "Sopa"), item(monday, "snack", "Fruta"))
        assertEquals(listOf("lunch", "dinner"), MealWeekGrid.visibleSlots(items, setOf("lunch", "dinner", "breakfast")))
        assertEquals(listOf("lunch", "snack", "dinner"), MealWeekGrid.visibleSlots(items, null))
    }

    @Test
    fun elPerfilLeeLaHoraDeLaFranjaSiVieneYNullSiNo() {
        val gson = com.google.gson.Gson()
        val profile = gson.fromJson(
            """{"week_start_day":1,"slots":[{"slot":"lunch","enabled":true,"time":"14:00"},{"slot":"dinner","enabled":true}]}""",
            MealProfileSafe::class.java
        )
        assertEquals("14:00", profile.slots!![0].time)
        assertNull(profile.slots!![1].time)
    }

    @Test
    fun sobrasQuitaElPrefijoSoloAlInicioSinMirarMayusculas() {
        assertEquals("lentejas", MealWeekGrid.stripLeftovers("Sobras de lentejas"))
        assertEquals("Lentejas", MealWeekGrid.stripLeftovers("SOBRAS DE Lentejas"))
        assertEquals("Lentejas", MealWeekGrid.stripLeftovers("  sobras de Lentejas "))
    }

    @Test
    fun sobrasNoQuitaNadaAMitadDeTexto() {
        assertEquals("Cena con sobras de ayer", MealWeekGrid.stripLeftovers("Cena con sobras de ayer"))
        assertEquals("Sobrasdelentejas", MealWeekGrid.stripLeftovers("Sobrasdelentejas"))
    }

    @Test
    fun sobrasSoloElPrefijoDejaTituloVacio() {
        assertEquals("", MealWeekGrid.stripLeftovers("Sobras de "))
    }

    private val week = MealWeekGrid.days(monday)
    private val times = mapOf("breakfast" to "08:00", "lunch" to "14:00", "dinner" to "21:00")
    private val slots = listOf("breakfast", "lunch", "dinner")

    private fun current(day: LocalDate, time: String, t: Map<String, String> = times) =
        MealWeekGrid.currentSlot(t, slots, week, day.atTime(java.time.LocalTime.parse(time)))

    @Test
    fun antesDeLaPrimeraFranjaEsLaPrimeraProxima() {
        val c = current(monday, "06:30")!!
        assertEquals("breakfast", c.slot)
        assertEquals(false, c.ongoing)
        assertEquals(monday, c.day)
    }

    @Test
    fun entreFranjasEsLaSiguiente() {
        val c = current(monday, "10:15")!!
        assertEquals("lunch", c.slot)
        assertEquals("14:00", c.time)
    }

    @Test
    fun enElMinutoDeLaFranjaEsAhora() {
        assertEquals(true, current(monday, "14:00")!!.ongoing)
    }

    @Test
    fun trasLaUltimaFranjaSoloSigueAhoraDentroDeLaVentana() {
        assertEquals("dinner", current(monday, "21:20")!!.slot)
        assertEquals(true, current(monday, "21:20")!!.ongoing)
        assertNull(current(monday, "22:30"))
    }

    @Test
    fun cualquierFranjaRecienEmpezadaEsAhora() {
        val a = current(monday, "14:20")!!
        assertEquals("lunch", a.slot)
        assertEquals(true, a.ongoing)
        val b = current(monday, "21:20")!!
        assertEquals("dinner", b.slot)
        assertEquals(true, b.ongoing)
        val c = current(monday, "14:31")!!
        assertEquals("dinner", c.slot)
        assertEquals(false, c.ongoing)
    }

    @Test
    fun sinHoraNoHayFranjaActual() {
        assertNull(current(monday, "10:00", emptyMap()))
        assertEquals("dinner", current(monday, "15:00", mapOf("dinner" to "21:00"))!!.slot)
    }

    @Test
    fun siHoyNoEstaEnLaSemanaNoHayFranjaActual() {
        assertNull(current(monday.plusDays(14), "10:00"))
    }
}

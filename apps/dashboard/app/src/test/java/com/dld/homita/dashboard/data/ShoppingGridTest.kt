package com.dld.homita.dashboard.data

import org.junit.Assert.assertEquals
import org.junit.Test

/** Rejilla de comprados: la última celda es «+K más» cuando no caben todos. */
class ShoppingGridTest {
    @Test
    fun siCabenTodosNoHayMas() {
        assertEquals(VisibleCells(7, 0), ShoppingGrid.visibleCells(3, 3, 7))
    }

    @Test
    fun alLimiteExactoCabenTodos() {
        assertEquals(VisibleCells(9, 0), ShoppingGrid.visibleCells(3, 3, 9))
    }

    @Test
    fun conExcesoLaUltimaCeldaEsElContador() {
        assertEquals(VisibleCells(8, 12), ShoppingGrid.visibleCells(3, 3, 20))
        assertEquals(VisibleCells(8, 2), ShoppingGrid.visibleCells(3, 3, 10))
    }

    @Test
    fun sinFilasNoSeVeNada() {
        assertEquals(VisibleCells(0, 5), ShoppingGrid.visibleCells(0, 3, 5))
        assertEquals(VisibleCells(0, 0), ShoppingGrid.visibleCells(0, 3, 0))
    }

    private fun height(available: Float, pending: Float, total: Int) = ShoppingGrid.doneHeight(available, pending, 84f, 64f, 8f, total)

    @Test
    fun conPocosPendientesLosCompradosTomanTodoElSobranteHastaSusFilas() {
        // 11 comprados = 4 filas: 84 + 4*64 + 3*8 = 364
        assertEquals(364f, height(900f, 132f, 11), 0.01f)
        assertEquals(0f, height(900f, 132f, 0), 0.01f)
    }

    @Test
    fun sinSitioParaTodoLosCompradosConservanDosFilas() {
        assertEquals(84f + 2 * 64f + 8f, height(900f, 2000f, 11), 0.01f)
        // con una sola fila de comprados, solo esa
        assertEquals(84f + 64f, height(900f, 2000f, 2), 0.01f)
    }

    @Test
    fun elSobranteIntermedioSeReparteALosComprados() {
        assertEquals(300f, height(500f, 200f, 11), 0.01f)
    }
}

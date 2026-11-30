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
}

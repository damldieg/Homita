package com.dld.homita.dashboard.data

/** Celdas de la rejilla de comprados: cuántas se pintan y cuántas quedan fuera. */
data class VisibleCells(val visible: Int, val more: Int)

/** Reparto de la rejilla de comprados: si no caben todos, la última celda pasa a ser «+K más». */
object ShoppingGrid {
    fun visibleCells(rowsFit: Int, columns: Int = 3, total: Int): VisibleCells {
        val capacity = (rowsFit * columns).coerceAtLeast(0)
        if (total <= capacity) return VisibleCells(total, 0)
        val visible = (capacity - 1).coerceAtLeast(0)
        return VisibleCells(visible, total - visible)
    }
}

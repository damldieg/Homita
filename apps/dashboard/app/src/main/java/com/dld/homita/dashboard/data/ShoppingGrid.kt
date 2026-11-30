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

    /**
     * Alto del bloque de comprados (cabecera + rejilla), en dp: todo el alto que no necesitan los pendientes en su
     * alto natural, con suelo de [minRows] filas (o las que haya) y techo de todas las filas. Si los pendientes no
     * caben, hacen scroll y los comprados conservan su suelo.
     */
    fun doneHeight(available: Float, pendingNatural: Float, header: Float, cell: Float, gap: Float, total: Int, columns: Int = 3, minRows: Int = 2): Float {
        if (total <= 0) return 0f
        val rows = (total + columns - 1) / columns
        fun heightOf(n: Int) = header + cell * n + gap * (n - 1)
        return (available - pendingNatural).coerceIn(heightOf(minOf(rows, minRows)), heightOf(rows))
    }
}

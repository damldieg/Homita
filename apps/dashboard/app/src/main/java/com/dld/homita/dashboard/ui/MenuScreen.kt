package com.dld.homita.dashboard.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.material.icons.outlined.Cookie
import androidx.compose.material.icons.outlined.FreeBreakfast
import androidx.compose.material.icons.outlined.LocalCafe
import androidx.compose.material.icons.outlined.NightsStay
import androidx.compose.material.icons.outlined.Restaurant
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.material.icons.outlined.WbSunny
import androidx.compose.material3.Icon
import androidx.compose.ui.graphics.vector.ImageVector
import com.dld.homita.dashboard.data.CurrentSlot
import com.dld.homita.dashboard.data.MealsTodayState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ChevronLeft
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.ShoppingCart
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.dld.homita.dashboard.UiState
import com.dld.homita.dashboard.data.MealPlanWeekItem
import com.dld.homita.dashboard.data.MealWeekGrid
import com.dld.homita.dashboard.data.ShoppingGrid
import com.dld.homita.dashboard.data.ShoppingSections
import com.dld.homita.dashboard.data.ShoppingSummary
import com.dld.homita.dashboard.data.ShoppingWebItem
import com.dld.homita.dashboard.ui.theme.Palette
import com.dld.homita.dashboard.ui.theme.Type
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.format.TextStyle
import java.time.temporal.ChronoUnit
import java.util.Locale

/** Vistas de Menú: la semana (tabla) y la compra del hogar. */
private enum class MenuView { Week, Shopping }

/**
 * Menú (dashboard-menu-semanal, dashboard-menu-compra fase A): la semana en tabla y la compra del hogar, con un selector
 * entre las dos. Solo lectura: editar, comprobar alergias y aceptar siguen en la app de control.
 */
@Composable
fun MenuScreen(state: UiState, onShift: (Int) -> Unit, onToggleShopping: (ShoppingWebItem) -> Unit) {
    var view by rememberSaveable { mutableStateOf(MenuView.Week) }
    val current = MealWeekGrid.weekStartOf(state.now.toLocalDate(), state.weekStartDay)
    val monday = state.mealWeekStart ?: current
    val days = MealWeekGrid.days(monday)
    Column(
        Modifier.fillMaxSize().padding(horizontal = 32.dp, vertical = 28.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        Header(view, { view = it }, state, days, current, onShift)
        when (view) {
            MenuView.Week -> WeekPanel(state, days, state.now, Modifier.fillMaxWidth().weight(1f))
            MenuView.Shopping -> ShoppingView(state, onToggleShopping, Modifier.fillMaxWidth().weight(1f))
        }
    }
}

/** Cabecera común del Menú: una sola fila de 84 dp que no se mueve al cambiar entre Semana y Compra. */
@Composable
private fun Header(
    view: MenuView,
    onView: (MenuView) -> Unit,
    state: UiState,
    days: List<LocalDate>,
    current: LocalDate,
    onShift: (Int) -> Unit
) {
    val pending = ShoppingSections.summary(
        ShoppingSections.withOverlay(state.shopping?.items.orEmpty(), ShoppingSections.overlay(state.shoppingQueued, state.shoppingPending))
    ).pending
    val week = view == MenuView.Week
    val weeksAway = ChronoUnit.WEEKS.between(days.first(), current).toInt()
    val offset = -weeksAway
    Row(Modifier.fillMaxWidth().height(84.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        // Título y subtítulo en la misma fila, alineados por la línea base; el subtítulo cede con elipsis.
        Row(Modifier.weight(1f), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(20.dp)) {
            Text(
                "Menú",
                style = Type.Title.copy(fontWeight = FontWeight.SemiBold),
                maxLines = 1,
                modifier = Modifier.alignByBaseline()
            )
            Text(
                if (week) weekRange(days.first()) else "Compra del hogar",
                style = Type.Body.copy(color = Palette.InkSoft),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).alignByBaseline()
            )
        }
        if (week && weeksAway != 0) {
            PillButton("Volver a esta semana", primary = true) { onShift(weeksAway) }
        }
        Segmented(
            labels = listOf("Semana", "Compra"),
            selected = if (week) 0 else 1,
            badges = mapOf(1 to pending),
            onSelect = { onView(if (it == 0) MenuView.Week else MenuView.Shopping) }
        )
        if (week) {
            RoundIconButton(Icons.Outlined.ChevronLeft, "Semana anterior", enabled = offset > -1) { onShift(-1) }
            RoundIconButton(Icons.Outlined.ChevronRight, "Semana siguiente", enabled = offset < 2) { onShift(1) }
        } else {
            // Mismo ancho que las dos flechas (84 + 16 + 84) para que el segmentado no se desplace.
            Spacer(Modifier.width(184.dp))
        }
    }
}

/** Panel de la semana: las tarjetas de día, o el estado (cargando, error, borrador, sin plan). */
@Composable
private fun WeekPanel(state: UiState, days: List<LocalDate>, now: LocalDateTime, modifier: Modifier) {
    val plan = state.mealWeek
    val items = plan?.items.orEmpty()
    when {
        state.mealWeekFailed -> WeekState(Icons.Outlined.Warning, Palette.Accent, "No se pudo cargar el menú", "Cambia de semana para volver a intentarlo.", modifier)
        plan == null -> WeekState(Icons.Outlined.Restaurant, Palette.Sage, "Cargando el menú…", "", modifier)
        plan.status == "draft" -> WeekState(Icons.Outlined.Restaurant, Palette.Sage, "El menú de esta semana está en preparación", "Aparecerá aquí cuando se acepte en la app.", modifier)
        items.isEmpty() -> WeekState(Icons.Outlined.Restaurant, Palette.Sage, "Sin menú esta semana", "Planifícalo desde la app Homita.", modifier)
        else -> WeekTable(days, MealWeekGrid.visibleSlots(items, state.enabledSlots), items, state.slotTimes, now, modifier)
    }
}

@Composable
private fun WeekState(icon: ImageVector, tint: Color, title: String, subtitle: String, modifier: Modifier) {
    Box(modifier, contentAlignment = Alignment.Center) {
        EmptyState(icon, tint, title, subtitle, large = true)
    }
}

/** Peso de alto de cada franja: comida y cena pesan más que desayuno y merienda. Compartido por todas las columnas para alinearlas. */
private fun slotWeight(slot: String): Float = if (slot == "lunch" || slot == "dinner") 1.2f else 0.8f

private fun slotIcon(slot: String): ImageVector = when (slot) {
    "breakfast" -> Icons.Outlined.FreeBreakfast
    "midmorning" -> Icons.Outlined.LocalCafe
    "lunch" -> Icons.Outlined.WbSunny
    "snack" -> Icons.Outlined.Cookie
    "dinner" -> Icons.Outlined.NightsStay
    else -> Icons.Outlined.Restaurant
}

/** Semana: columna de franjas a la izquierda y siete tarjetas de día; las franjas comparten alto entre columnas. */
@Composable
private fun WeekTable(
    days: List<LocalDate>,
    slots: List<String>,
    items: List<MealPlanWeekItem>,
    slotTimes: Map<String, String>,
    now: LocalDateTime,
    modifier: Modifier
) {
    // La hora viene del reloj de referencia (`state.now`): «Hoy», el anillo y «AHORA/PRÓXIMA» siguen la misma hora que el resto.
    val today = now.toLocalDate()
    val current = MealWeekGrid.currentSlot(slotTimes, slots, days, now)
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Column(Modifier.width(150.dp).fillMaxHeight()) {
            Spacer(Modifier.height(96.dp))
            slots.forEach { slot ->
                Column(Modifier.fillMaxWidth().weight(slotWeight(slot)).padding(top = 18.dp)) {
                    Icon(slotIcon(slot), contentDescription = null, tint = Palette.Sage, modifier = Modifier.size(36.dp))
                    Text(
                        MealsTodayState.slotLabel(slot),
                        style = Type.Body.copy(fontWeight = FontWeight.SemiBold),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    slotTimes[slot]?.let { Text(it, style = Type.Small.copy(color = Palette.InkSoft), maxLines = 1) }
                }
            }
        }
        days.forEach { day ->
            DayCard(day, day == today, day.isBefore(today), slots, items, current?.takeIf { it.day == day }, Modifier.weight(1f).fillMaxHeight())
        }
    }
}

/** Tarjeta de un día: cabecera de 96 dp y una celda por franja. Hoy opaca con anillo; el resto al 55 %; los pasados atenuados. */
@Composable
private fun DayCard(
    day: LocalDate,
    isToday: Boolean,
    past: Boolean,
    slots: List<String>,
    items: List<MealPlanWeekItem>,
    current: CurrentSlot?,
    modifier: Modifier
) {
    Card(
        modifier.then(if (past) Modifier.alpha(0.6f) else Modifier),
        color = if (isToday) Palette.Card else Palette.Card.copy(alpha = 0.55f),
        border = if (isToday) BorderStroke(3.dp, Palette.Sage.copy(alpha = 0.4f)) else null,
        contentPadding = PaddingValues(0.dp)
    ) {
        Column(Modifier.fillMaxWidth().height(96.dp).padding(horizontal = 18.dp), verticalArrangement = Arrangement.Center) {
            Text(
                if (isToday) "Hoy" else day.dayOfWeek.getDisplayName(TextStyle.SHORT, Locale("es", "ES")).replaceFirstChar { it.uppercase() },
                style = Type.Body.copy(color = if (isToday) Palette.Accent else Palette.InkSoft),
                maxLines = 1
            )
            Text(day.dayOfMonth.toString(), style = Type.Large.copy(fontWeight = FontWeight.SemiBold), maxLines = 1)
        }
        slots.forEach { slot ->
            val cellItems = items.filter { it.day == day.toString() && it.slot == slot }.sortedBy { it.position }
            Box(Modifier.fillMaxWidth().weight(slotWeight(slot)).padding(horizontal = 6.dp, vertical = 4.dp)) {
                MealCell(cellItems, MealWeekGrid.cell(items, day, slot), current?.takeIf { it.slot == slot })
            }
        }
    }
}

/** Una casilla: plato arriba a la izquierda, o «Sin plan». La franja actual o próxima de hoy lleva fondo, barra y etiqueta. */
@Composable
private fun MealCell(cellItems: List<MealPlanWeekItem>, text: String?, current: CurrentSlot?) {
    val kind = cellItems.firstOrNull()?.kind
    val shape = CellShape
    val highlight = if (current != null) Modifier.fillMaxSize().clip(shape).background(Palette.Highlight) else Modifier.fillMaxSize()
    Row(highlight) {
        if (current != null) Box(Modifier.width(5.dp).fillMaxHeight().background(Palette.Sage))
        Column(Modifier.weight(1f).fillMaxHeight().padding(18.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (current != null) {
                Text(
                    // «PRÓXIMA» y la hora en dos líneas: nunca se corta con elipsis.
                    if (current.ongoing) "AHORA" else "PRÓXIMA\n${current.time}",
                    style = Type.Label.copy(color = Palette.Sage),
                    maxLines = 2
                )
            }
            val weight = if (current != null) FontWeight.SemiBold else FontWeight.Medium
            // Los platos parten palabras largas con guion («champiñones») en vez de cortarlas sin más.
            val dish = Type.Body.copy(
                fontSize = 30.sp,
                lineHeight = 38.sp,
                fontWeight = weight,
                hyphens = Hyphens.Auto,
                lineBreak = LineBreak.Paragraph
            )
            when {
                text == null -> Text("Sin plan", style = Type.Small.copy(color = Palette.InkMuted), maxLines = 1)
                kind == "eat_out" -> Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Icon(Icons.Outlined.Restaurant, contentDescription = null, tint = Palette.Sage, modifier = Modifier.size(30.dp))
                    Text("Comen fuera", style = dish.copy(color = Palette.Sage), maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                kind == "leftovers" -> {
                    Text(
                        "SOBRAS",
                        style = Type.Label.copy(color = Palette.WarmDark),
                        maxLines = 1,
                        modifier = Modifier.background(Palette.Warm.copy(alpha = 0.2f), TagShape).padding(horizontal = 12.dp, vertical = 2.dp)
                    )
                    val title = MealWeekGrid.stripLeftovers(text)
                    if (title.isNotEmpty()) Text(title, style = dish, maxLines = 4, overflow = TextOverflow.Ellipsis)
                }
                else -> Text(text, style = dish, maxLines = 4, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** Alto de una fila pendiente, de una celda de comprados y separación de la rejilla. */
private val PendingRowHeight = 88.dp
private val DoneCellHeight = 64.dp
private val DoneGap = 8.dp

/** Filas de comprados que se conservan como mínimo, y alto de lo que va sobre la rejilla (línea, rótulo y pista). */
private const val DoneMinRows = 2
private val DoneHeaderHeight = 84.dp

/** Vista de compra: la lista (pendientes arriba, comprados en rejilla abajo) a 2/3 y el resumen a 1/3. */
@Composable
private fun ShoppingView(state: UiState, onToggle: (ShoppingWebItem) -> Unit, modifier: Modifier) {
    val list = state.shopping
    // Lo que el usuario acaba de marcar (ventana o cola) se ve ya, antes de que llegue el servidor.
    val overlay = ShoppingSections.overlay(state.shoppingQueued, state.shoppingPending)
    val items = ShoppingSections.withOverlay(list?.items.orEmpty(), overlay)
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(20.dp)) {
        Card(Modifier.weight(2f).fillMaxHeight(), contentPadding = PaddingValues(28.dp)) {
            when {
                state.shoppingFailed -> ShoppingMessage(Icons.Outlined.Warning, Palette.Accent, "No se pudo cargar la compra", "")
                list == null -> ShoppingMessage(Icons.Outlined.ShoppingCart, Palette.Sage, "Cargando la compra…", "")
                ShoppingSections.listed(items).isEmpty() ->
                    ShoppingMessage(Icons.Outlined.ShoppingCart, Palette.Sage, "La compra está vacía", "Acepta el menú de la semana o añade algo desde la app.")
                else -> ShoppingList(ShoppingSections.partition(items), onToggle)
            }
        }
        SummaryPanel(ShoppingSections.summary(items), Modifier.weight(1f).fillMaxHeight())
    }
}

@Composable
private fun ColumnScope.ShoppingMessage(icon: ImageVector, tint: Color, title: String, subtitle: String) {
    EmptyState(icon, tint, title, subtitle, Modifier.fillMaxWidth().weight(1f))
}

/** Bloques de una columna de pendientes: sección (o null si no se rotulan) y sus artículos. */
private typealias PendingBlock = Pair<String?, List<ShoppingWebItem>>

/** Reparte los pendientes en columnas: secciones enteras si se rotulan; si no, mitades de la lista. */
private fun pendingLayout(pending: List<ShoppingWebItem>, columns: Int): List<List<PendingBlock>> {
    if (ShoppingSections.showSections(pending)) {
        return ShoppingSections.columns(ShoppingSections.group(pending), columns).map { col -> col.map { it.first to it.second } }
    }
    val sorted = pending.sortedBy { it.label.orEmpty() }
    val per = (sorted.size + columns - 1) / columns
    return sorted.chunked(per.coerceAtLeast(1)).map { listOf<PendingBlock>(null to it) }
}

@Composable
private fun ShoppingList(parts: ShoppingSections.Partition, onToggle: (ShoppingWebItem) -> Unit) {
    val pending = parts.pending
    val done = parts.done
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val total = maxHeight
        val columns = ShoppingSections.pendingColumns(pending.size)
        val layout = pendingLayout(pending, columns)
        val labelHeight = 44.dp
        // Los pendientes ocupan su alto natural y los comprados todo el sobrante (con suelo de 2 filas); si los
        // pendientes no caben, se desplazan.
        val pendingNatural = if (pending.isEmpty()) 0.dp else {
            val tallest = layout.maxOfOrNull { col ->
                col.fold(0.dp) { acc, (section, group) -> acc + (if (section != null) labelHeight + 8.dp else 0.dp) + PendingRowHeight * group.size }
            } ?: 0.dp
            labelHeight + tallest
        }
        val doneHeight = ShoppingGrid.doneHeight(
            total.value, pendingNatural.value, DoneHeaderHeight.value, DoneCellHeight.value, DoneGap.value, done.size, minRows = DoneMinRows
        ).dp
        Column(Modifier.fillMaxSize()) {
            Column(Modifier.fillMaxWidth().weight(1f)) {
                if (pending.isEmpty()) {
                    EmptyState(Icons.Outlined.TaskAlt, Palette.Sage, "Todo comprado", "", Modifier.fillMaxSize())
                } else {
                    SectionLabel("Por comprar · ${pending.size}", Modifier.height(labelHeight))
                    Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                        layout.forEach { col ->
                            Column(Modifier.weight(1f).fillMaxHeight().fadingScroll(rememberScrollState(), edge = 32.dp)) {
                                col.forEach { (section, group) ->
                                    section?.let { SectionLabel(ShoppingSections.title(it), Modifier.height(labelHeight).padding(top = 8.dp)) }
                                    group.forEach { PendingRow(it, onToggle) }
                                }
                            }
                        }
                    }
                }
            }
            if (done.isNotEmpty()) DoneGrid(done, onToggle, Modifier.fillMaxWidth().height(doneHeight))
        }
    }
}

/** Fila pendiente de 88 dp, entera táctil: círculo, nombre, cantidad a la derecha y «Para: plato» debajo. */
@Composable
private fun PendingRow(item: ShoppingWebItem, onToggle: (ShoppingWebItem) -> Unit) {
    Row(
        Modifier.fillMaxWidth().height(PendingRowHeight).clickable { onToggle(item) },
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.size(44.dp).border(2.dp, Palette.InkMuted, CircleShape))
        Column(Modifier.weight(1f).padding(start = 18.dp), verticalArrangement = Arrangement.Center) {
            Text(item.label.orEmpty(), style = Type.Large.copy(fontWeight = FontWeight.Medium), maxLines = 1, overflow = TextOverflow.Ellipsis)
            ShoppingSections.forWhom(item)?.let {
                Text("Para: $it", style = Type.Small, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        ShoppingSections.quantity(item)?.let {
            Text(it, style = Type.Body.copy(color = Palette.InkSoft), maxLines = 1, softWrap = false, modifier = Modifier.padding(start = 12.dp, end = 8.dp))
        }
    }
}

/** Comprados: rótulo, pista y rejilla de 3 columnas; si no caben, la última celda es «+K más». */
@Composable
private fun DoneGrid(done: List<ShoppingWebItem>, onToggle: (ShoppingWebItem) -> Unit, modifier: Modifier) {
    Column(modifier) {
        Hairline(Modifier.padding(bottom = 12.dp))
        Text("COMPRADOS · ${done.size}", style = Type.Label.copy(color = Palette.InkSoft), maxLines = 1)
        Text(
            "Toca uno para devolverlo a la lista",
            style = Type.Small.copy(fontSize = 20.sp, lineHeight = 24.sp),
            maxLines = 1,
            modifier = Modifier.padding(top = 2.dp, bottom = 10.dp)
        )
        BoxWithConstraints(Modifier.fillMaxWidth().weight(1f)) {
            val rowsFit = ((maxHeight + DoneGap) / (DoneCellHeight + DoneGap)).toInt()
            val cells = ShoppingGrid.visibleCells(rowsFit, 3, done.size)
            val shown = done.take(cells.visible)
            val slots = shown.size + if (cells.more > 0) 1 else 0
            Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(DoneGap)) {
                (0 until slots).chunked(3).forEach { rowIdx ->
                    Row(Modifier.fillMaxWidth().height(DoneCellHeight), horizontalArrangement = Arrangement.spacedBy(DoneGap)) {
                        rowIdx.forEach { i ->
                            val cell = Modifier.weight(1f).fillMaxHeight()
                            if (i < shown.size) DoneCell(shown[i], onToggle, cell)
                            else Box(cell, contentAlignment = Alignment.CenterStart) {
                                Text("+${cells.more} más", style = Type.Small.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, modifier = Modifier.padding(start = 12.dp))
                            }
                        }
                        repeat(3 - rowIdx.size) { Spacer(Modifier.weight(1f)) }
                    }
                }
            }
        }
    }
}

@Composable
private fun DoneCell(item: ShoppingWebItem, onToggle: (ShoppingWebItem) -> Unit, modifier: Modifier) {
    Row(modifier.clickable { onToggle(item) }.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Check, contentDescription = null, tint = Palette.Sage, modifier = Modifier.size(30.dp))
        Text(
            item.label.orEmpty(),
            style = Type.Small.copy(textDecoration = TextDecoration.LineThrough),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(start = 10.dp)
        )
    }
}

/** Resumen de la compra: lo que queda, el progreso y de dónde viene. */
@Composable
private fun SummaryPanel(summary: ShoppingSummary, modifier: Modifier) {
    Card(modifier) {
        CardHeader("Compra", Icons.Outlined.ShoppingCart, Palette.Sage)
        Text("${summary.pending}", style = Type.Huge, modifier = Modifier.padding(top = 20.dp))
        Text(
            when {
                summary.total == 0 -> "Nada en la lista"
                summary.pending == 0 -> "Todo comprado"
                else -> "por comprar"
            },
            style = Type.Large.copy(color = Palette.InkSoft)
        )
        // Progreso: comprados frente al total de la lista.
        Row(Modifier.padding(top = 20.dp).fillMaxWidth().height(14.dp).clip(CircleShape).background(Palette.Line)) {
            if (summary.done > 0) Box(Modifier.weight(summary.done.toFloat()).fillMaxHeight().background(Palette.Sage))
            if (summary.pending > 0) Box(Modifier.weight(summary.pending.toFloat()).fillMaxHeight())
        }
        Text("${summary.done} de ${summary.total} comprados", style = Type.Small, modifier = Modifier.padding(top = 10.dp, bottom = 16.dp))
        val rows = listOfNotNull(
            "Añadidos a mano · ${summary.manual}",
            "Del menú · ${summary.fromMenu}",
            if (summary.skipped > 0) "Ya lo tenéis · ${summary.skipped}" else null
        )
        rows.forEachIndexed { i, row ->
            if (i > 0) Hairline()
            Text(row, style = Type.Body.copy(color = Palette.InkSoft), maxLines = 1, modifier = Modifier.padding(vertical = 12.dp))
        }
        Spacer(Modifier.weight(1f))
        Text("Para añadir o cambiar cantidades, usa la app Homita.", style = Type.Small)
    }
}

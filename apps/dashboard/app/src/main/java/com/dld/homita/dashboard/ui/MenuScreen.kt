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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.vector.ImageVector
import com.dld.homita.dashboard.data.CurrentSlot
import com.dld.homita.dashboard.data.MealsTodayState
import kotlinx.coroutines.delay
import java.time.Instant
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ChevronLeft
import androidx.compose.material.icons.outlined.ChevronRight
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.dld.homita.dashboard.UiState
import com.dld.homita.dashboard.data.MealPlanWeekItem
import com.dld.homita.dashboard.data.MealWeekGrid
import com.dld.homita.dashboard.data.ShoppingSections
import com.dld.homita.dashboard.data.ShoppingSummary
import com.dld.homita.dashboard.data.ShoppingWebItem
import com.dld.homita.dashboard.ui.theme.Palette
import com.dld.homita.dashboard.ui.theme.Type
import java.time.LocalDate
import java.time.format.TextStyle
import java.time.temporal.ChronoUnit
import java.util.Locale

private val PanelShape = RoundedCornerShape(20.dp)
private val LineColor = Palette.Line

/** Vistas de Menú: la semana (tabla) y la compra del hogar. */
private enum class MenuView { Week, Shopping }

/**
 * Menú (dashboard-menu-semanal, dashboard-menu-compra fase A): la semana en tabla y la compra del hogar, con un selector
 * entre las dos. Solo lectura: editar, comprobar alergias y aceptar siguen en la app de control.
 */
@Composable
fun MenuScreen(state: UiState, onShift: (Int) -> Unit, onToggleShopping: (ShoppingWebItem) -> Unit, onUndoShopping: () -> Unit) {
    var view by rememberSaveable { mutableStateOf(MenuView.Week) }
    val current = MealWeekGrid.weekStartOf(LocalDate.now(), state.weekStartDay)
    val monday = state.mealWeekStart ?: current
    val days = MealWeekGrid.days(monday)
    Column(
        Modifier.fillMaxSize().padding(horizontal = 32.dp, vertical = 28.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        Header(view, { view = it }, state, days, current, onShift)
        when (view) {
            MenuView.Week -> WeekPanel(state, days, Modifier.fillMaxWidth().weight(1f))
            MenuView.Shopping -> ShoppingView(state, onToggleShopping, onUndoShopping, Modifier.fillMaxWidth().weight(1f))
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
    val pending = ShoppingSections.summary(state.shopping?.items.orEmpty()).pending
    val week = view == MenuView.Week
    val weeksAway = ChronoUnit.WEEKS.between(days.first(), current).toInt()
    val offset = -weeksAway
    Row(Modifier.fillMaxWidth().height(84.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.Center) {
            Text("Menú", style = Type.Title.copy(fontWeight = FontWeight.SemiBold), maxLines = 1)
            Text(
                if (week) weekRange(days.first()) else "Compra del hogar",
                style = Type.Body.copy(color = Palette.InkSoft),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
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
private fun WeekPanel(state: UiState, days: List<LocalDate>, modifier: Modifier) {
    val plan = state.mealWeek
    val items = plan?.items.orEmpty()
    when {
        state.mealWeekFailed -> WeekState(Icons.Outlined.Warning, Palette.Accent, "No se pudo cargar el menú", "Cambia de semana para volver a intentarlo.", modifier)
        plan == null -> WeekState(Icons.Outlined.Restaurant, Palette.Sage, "Cargando el menú…", "", modifier)
        plan.status == "draft" -> WeekState(Icons.Outlined.Restaurant, Palette.Sage, "El menú de esta semana está en preparación", "Aparecerá aquí cuando se acepte en la app.", modifier)
        items.isEmpty() -> WeekState(Icons.Outlined.Restaurant, Palette.Sage, "Sin menú esta semana", "Planifícalo desde la app Homita.", modifier)
        else -> WeekTable(days, MealWeekGrid.visibleSlots(items, state.enabledSlots), items, state.slotTimes, modifier)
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
    modifier: Modifier
) {
    // La franja actual se recalcula cada medio minuto para que «AHORA» y «PRÓXIMA» sigan la hora.
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000)
            now = Instant.now()
        }
    }
    val today = LocalDate.now()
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
    val shape = RoundedCornerShape(16.dp)
    val highlight = if (current != null) Modifier.fillMaxSize().clip(shape).background(Palette.Highlight) else Modifier.fillMaxSize()
    Row(highlight) {
        if (current != null) Box(Modifier.width(5.dp).fillMaxHeight().background(Palette.Sage))
        Column(Modifier.weight(1f).fillMaxHeight().padding(18.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (current != null) {
                Text(
                    if (current.ongoing) "AHORA" else "PRÓXIMA · ${current.time}",
                    style = Type.Label.copy(color = Palette.Sage),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            val weight = if (current != null) FontWeight.SemiBold else FontWeight.Medium
            val dish = Type.Body.copy(fontSize = 30.sp, lineHeight = 38.sp, fontWeight = weight)
            when {
                text == null -> Text("Sin plan", style = Type.Small.copy(color = Palette.InkMuted), maxLines = 1)
                kind == "eat_out" -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Outlined.Restaurant, contentDescription = null, tint = Palette.Sage, modifier = Modifier.size(30.dp))
                    Text("Comen fuera", style = dish.copy(color = Palette.Sage), maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                kind == "leftovers" -> {
                    Text(
                        "SOBRAS",
                        style = Type.Label.copy(color = Palette.WarmDark),
                        maxLines = 1,
                        modifier = Modifier.background(Palette.Warm.copy(alpha = 0.2f), RoundedCornerShape(12.dp)).padding(horizontal = 12.dp, vertical = 2.dp)
                    )
                    val title = MealWeekGrid.stripLeftovers(text)
                    if (title.isNotEmpty()) Text(title, style = dish, maxLines = 4, overflow = TextOverflow.Ellipsis)
                }
                else -> Text(text, style = dish, maxLines = 4, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** Vista de compra: tres columnas con las secciones enteras a la izquierda y el resumen a la derecha. */
@Composable
private fun ShoppingView(state: UiState, onToggle: (ShoppingWebItem) -> Unit, onUndo: () -> Unit, modifier: Modifier) {
    val list = state.shopping
    // Lo que el usuario acaba de marcar (ventana o cola) se ve ya, antes de que llegue el servidor.
    val overlay = ShoppingSections.overlay(state.shoppingQueued, state.shoppingPending)
    val items = ShoppingSections.withOverlay(list?.items.orEmpty(), overlay)
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(20.dp)) {
        Box(Modifier.weight(2f).fillMaxHeight().background(Palette.Card, PanelShape).border(1.dp, Palette.CardBorder, PanelShape).clip(PanelShape)) {
            when {
                state.shoppingFailed -> Centered("No se pudo cargar la compra")
                list == null -> Centered("Cargando la compra…")
                ShoppingSections.listed(items).isEmpty() -> Centered("La compra está vacía", "Acepta el menú de la semana o añade algo desde la app.")
                else -> ShoppingColumns(ShoppingSections.columns(ShoppingSections.group(items), 3), onToggle)
            }
        }
        SummaryPanel(ShoppingSections.summary(items), state.shoppingPending.isNotEmpty(), onUndo, Modifier.weight(1f).fillMaxHeight())
    }
}

@Composable
private fun ShoppingColumns(columns: List<List<Pair<String, List<ShoppingWebItem>>>>, onToggle: (ShoppingWebItem) -> Unit) {
    Row(Modifier.fillMaxSize().padding(16.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        columns.forEach { column ->
            Column(Modifier.weight(1f).fillMaxHeight().verticalScroll(rememberScrollState())) {
                column.forEach { (section, group) ->
                    Row(Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            ShoppingSections.title(section).uppercase(),
                            style = Type.Tiny.copy(color = Palette.Accent, fontWeight = FontWeight.SemiBold),
                            modifier = Modifier.weight(1f)
                        )
                        Text("${group.count { !ShoppingSections.isDone(it) }}", style = Type.Tiny.copy(color = Palette.InkMuted))
                    }
                    group.forEach { ShoppingRow(it, onToggle) }
                }
            }
        }
    }
}

@Composable
private fun ShoppingRow(item: ShoppingWebItem, onToggle: (ShoppingWebItem) -> Unit) {
    val done = ShoppingSections.isDone(item)
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable { onToggle(item) }.padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(
            Modifier
                .size(34.dp)
                .border(2.dp, if (done) Palette.Sage else Palette.InkMuted, CircleShape)
                .background(if (done) Palette.Sage else Color.Transparent, CircleShape),
            contentAlignment = Alignment.Center
        ) {
            if (done) Text("✓", style = Type.Tiny.copy(color = Palette.Card, fontWeight = FontWeight.Bold))
        }
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Text(
                item.label.orEmpty(),
                style = Type.Body.copy(
                    fontSize = 22.sp,
                    lineHeight = 28.sp,
                    color = if (done) Palette.InkMuted else Palette.Ink,
                    textDecoration = if (done) TextDecoration.LineThrough else null
                ),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            ShoppingSections.forWhom(item)?.let {
                Text("Para: $it", style = Type.Tiny.copy(color = Palette.InkMuted), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        ShoppingSections.quantity(item)?.let {
            Text(it, style = Type.Small, maxLines = 1, softWrap = false, modifier = Modifier.padding(start = 8.dp, end = 8.dp))
        }
    }
}

/** Resumen de la compra: lo que queda, el progreso y de dónde viene. */
@Composable
private fun SummaryPanel(summary: ShoppingSummary, undoable: Boolean, onUndo: () -> Unit, modifier: Modifier) {
    Column(
        modifier
            .background(Palette.Card, PanelShape)
            .border(1.dp, Palette.CardBorder, PanelShape)
            .padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("Resumen", style = Type.Large)
        Text("${summary.pending}", style = Type.Huge.copy(fontSize = 96.sp, lineHeight = 96.sp, color = Palette.Ink))
        Text(
            when {
                summary.total == 0 -> "Nada en la lista"
                summary.pending == 0 -> "Todo comprado"
                else -> "por comprar"
            },
            style = Type.Small
        )
        // Progreso: comprados frente al total de la lista.
        Row(Modifier.fillMaxWidth().height(12.dp).clip(RoundedCornerShape(6.dp)).background(LineColor)) {
            if (summary.done > 0) Box(Modifier.weight(summary.done.toFloat()).fillMaxHeight().background(Palette.Sage))
            if (summary.pending > 0) Box(Modifier.weight(summary.pending.toFloat()).fillMaxHeight())
        }
        Text("${summary.done} de ${summary.total} comprados", style = Type.Small)
        Text("Del menú: ${summary.fromMenu} · A mano: ${summary.manual}", style = Type.Small)
        Text("Ya lo tenéis: ${summary.skipped}", style = Type.Small)
        if (undoable) PillButton("Deshacer", onClick = onUndo)
        Text(
            "Para añadir o cambiar cantidades, usa la app Homita.",
            style = Type.Tiny.copy(color = Palette.InkMuted),
            modifier = Modifier.padding(top = 8.dp)
        )
    }
}

@Composable
private fun Centered(title: String, subtitle: String? = null) {
    Column(
        Modifier.fillMaxSize().padding(24.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(title, style = Type.Large.copy(color = Palette.InkSoft), textAlign = TextAlign.Center)
        subtitle?.let { Text(it, style = Type.Small.copy(color = Palette.InkMuted), textAlign = TextAlign.Center, modifier = Modifier.padding(top = 8.dp)) }
    }
}

package com.dld.homita.dashboard.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Cake
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.dld.homita.dashboard.data.Event
import com.dld.homita.dashboard.data.Person
import com.dld.homita.dashboard.data.birthdayLabel
import com.dld.homita.dashboard.data.isBirthday
import com.dld.homita.dashboard.ui.theme.Palette
import com.dld.homita.dashboard.ui.theme.Type
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale

val Spanish: Locale = Locale.forLanguageTag("es-ES")
val HourMinute: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")

fun parseColor(hex: String?, fallback: Color = Palette.InkMuted): Color =
    runCatching { Color(android.graphics.Color.parseColor(hex)) }.getOrDefault(fallback)

fun String.capitalized() = replaceFirstChar { it.titlecase(Spanish) }

fun LocalDate.weekdayName(style: TextStyle = TextStyle.FULL) = dayOfWeek.getDisplayName(style, Spanish).capitalized()

/** "LUNES 12 OCTUBRE" */
fun LocalDate.longLabel() = "${dayOfWeek.getDisplayName(TextStyle.FULL, Spanish)} $dayOfMonth ${month.getDisplayName(TextStyle.FULL, Spanish)}".uppercase(Spanish)

/** Los 7 días desde [from]: "13 – 19 de octubre" o "29 de septiembre – 5 de octubre" (con el año si no es el actual). */
fun weekRange(from: LocalDate): String {
    val to = from.plusDays(6)
    fun month(date: LocalDate) = date.month.getDisplayName(TextStyle.FULL, Spanish)
    val year = if (to.year != LocalDate.now().year) " de ${to.year}" else ""
    return if (from.month == to.month) "${from.dayOfMonth} – ${to.dayOfMonth} de ${month(to)}$year"
    else "${from.dayOfMonth} de ${month(from)} – ${to.dayOfMonth} de ${month(to)}$year"
}

/** "MIÉ 14 OCT", como en el widget de la app. */
fun LocalDate.shortLabel() =
    "${dayOfWeek.getDisplayName(TextStyle.SHORT, Spanish).trimEnd('.')} $dayOfMonth ${month.getDisplayName(TextStyle.SHORT, Spanish).trimEnd('.')}".uppercase(Spanish)

/**
 * Tiempo que falta, como en el widget de la app (`DateTimeUtils.getRelativeTime`): "AHORA", "25M", "2H 30M"
 * para hoy; días y horas hasta pasado mañana ("1D 3H"); después, días naturales ("5D") o meses ("1M 5D").
 */
fun relativeBadge(now: LocalDateTime, at: LocalDateTime): String {
    val minutes = kotlin.math.abs(java.time.Duration.between(now, at).toMinutes())
    if (minutes < 1) return "AHORA"
    val hours = minutes / 60
    val days = kotlin.math.abs(java.time.temporal.ChronoUnit.DAYS.between(now.toLocalDate(), at.toLocalDate())).toInt()
    fun pair(a: Long, unitA: String, b: Long, unitB: String) = if (b > 0) "$a$unitA $b$unitB" else "$a$unitA"
    return when {
        days >= 30 -> pair((days / 30).toLong(), "M", (days % 30).toLong(), "D")
        days > 2 -> "${days}D"
        hours == 0L -> "${minutes}M"
        days > 0 && hours >= 24 -> pair(hours / 24, "D", hours % 24, "H")
        else -> pair(hours, "H", minutes % 60, "M")
    }
}

/** "Hoy", "Mañana" o "Jue 16". */
fun relativeDay(date: LocalDate, today: LocalDate) = when (date) {
    today -> "Hoy"
    today.plusDays(1) -> "Mañana"
    else -> "${date.dayOfWeek.getDisplayName(TextStyle.SHORT, Spanish).capitalized().trimEnd('.')} ${date.dayOfMonth}"
}

/** "en 25 min" / "en 1 h 10 min"; null si falta más de [maxMinutes]. */
fun countdown(from: LocalDateTime, to: LocalDateTime, maxMinutes: Long = 120): String? {
    val minutes = java.time.Duration.between(from, to).toMinutes()
    if (minutes < 0 || minutes > maxMinutes) return null
    return when {
        minutes < 1 -> "ahora"
        minutes < 60 -> "en $minutes min"
        minutes % 60 == 0L -> "en ${minutes / 60} h"
        else -> "en ${minutes / 60} h ${minutes % 60} min"
    }
}

@Composable
fun SectionLabel(text: String, modifier: Modifier = Modifier) {
    Text(text.uppercase(Spanish), style = Type.Label, maxLines = 1, modifier = modifier)
}

/**
 * Desplazamiento vertical con los bordes desvanecidos: abajo mientras queda contenido por ver y arriba en
 * cuanto se ha desplazado, para que el texto no se corte en seco contra el borde de la tarjeta.
 */
fun Modifier.fadingScroll(state: ScrollState, edge: Dp = 56.dp): Modifier = this
    // La capa propia permite que DstIn recorte solo el contenido de la lista
    .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
    .drawWithContent {
        drawContent()
        val fade = edge.toPx().coerceAtMost(size.height / 3)
        if (state.canScrollForward) {
            drawRect(
                Brush.verticalGradient(listOf(Color.Black, Color.Transparent), startY = size.height - fade, endY = size.height),
                topLeft = Offset(0f, size.height - fade),
                size = Size(size.width, fade),
                blendMode = BlendMode.DstIn
            )
        }
        if (state.canScrollBackward) {
            drawRect(
                Brush.verticalGradient(listOf(Color.Transparent, Color.Black), startY = 0f, endY = fade),
                size = Size(size.width, fade),
                blendMode = BlendMode.DstIn
            )
        }
    }
    .verticalScroll(state)

/**
 * Cabecera de las tarjetas: icono en un cuadro tintado, título y, si hay elementos, el total en una píldora
 * del mismo color. Debajo, una línea que la separa del contenido.
 */
@Composable
fun CardHeader(title: String, icon: ImageVector, tint: Color, modifier: Modifier = Modifier, count: Int? = null) {
    Column(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier.size(52.dp).background(tint.copy(alpha = 0.13f), RoundedCornerShape(16.dp))
            ) {
                Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(30.dp))
            }
            Text(
                title,
                style = Type.Large.copy(fontWeight = FontWeight.SemiBold),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(start = 18.dp).weight(1f)
            )
            if (count != null && count > 0) {
                Text(
                    "$count",
                    style = Type.Small.copy(color = tint, fontWeight = FontWeight.SemiBold),
                    modifier = Modifier.background(tint.copy(alpha = 0.13f), CircleShape).padding(horizontal = 16.dp, vertical = 4.dp)
                )
            }
        }
        Hairline(Modifier.padding(top = 18.dp))
    }
}

/**
 * Estado vacío de una tarjeta o pantalla: el icono dentro de dos círculos concéntricos del color de la tarjeta,
 * un título y una línea de texto, centrados en el espacio que se le dé.
 */
@Composable
fun EmptyState(icon: ImageVector, tint: Color, title: String, subtitle: String, modifier: Modifier = Modifier, large: Boolean = false) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.size(if (large) 168.dp else 116.dp).background(tint.copy(alpha = 0.08f), CircleShape)
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier.size(if (large) 116.dp else 80.dp).background(tint.copy(alpha = 0.16f), CircleShape)
            ) {
                Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(if (large) 60.dp else 42.dp))
            }
        }
        Text(
            title,
            style = (if (large) Type.Title else Type.Large).copy(fontWeight = FontWeight.SemiBold),
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = if (large) 28.dp else 20.dp)
        )
        Text(
            subtitle,
            style = (if (large) Type.Body else Type.Small).copy(color = Palette.InkMuted),
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 6.dp)
        )
    }
}

/** Formas pequeñas compartidas: celda destacada (16 dp) y etiqueta (12 dp). */
val CellShape = RoundedCornerShape(16.dp)
val TagShape = RoundedCornerShape(12.dp)

@Composable
fun Hairline(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().height(2.dp).background(Palette.Line))
}

@Composable
fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = modifier
            .background(Palette.Card, RoundedCornerShape(36.dp))
            .padding(horizontal = 40.dp, vertical = 34.dp),
        content = content
    )
}

/**
 * Tarjeta común de las pantallas de pared: fondo [color] (por defecto `Card`), radio 32 y padding 34/28 por defecto.
 * [border] dibuja un anillo interior (p. ej. el día de hoy en Semana).
 */
@Composable
fun Card(
    modifier: Modifier = Modifier,
    color: Color = Palette.Card,
    border: BorderStroke? = null,
    contentPadding: PaddingValues = PaddingValues(horizontal = 34.dp, vertical = 28.dp),
    content: @Composable ColumnScope.() -> Unit
) {
    val shape = RoundedCornerShape(32.dp)
    Column(
        modifier
            .background(color, shape)
            .then(if (border != null) Modifier.border(border, shape) else Modifier)
            .padding(contentPadding),
        content = content
    )
}

/** Selector segmentado de 84 dp: la opción activa en `Ink`; [badges] (índice a número) pinta una píldora `Sage` si es > 0. */
@Composable
fun Segmented(labels: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier, badges: Map<Int, Int> = emptyMap()) {
    Row(
        modifier
            .height(84.dp)
            .clip(RoundedCornerShape(42.dp))
            .background(Palette.Card, RoundedCornerShape(42.dp))
            .border(1.dp, Palette.CardBorder, RoundedCornerShape(42.dp)),
        verticalAlignment = Alignment.CenterVertically
    ) {
        labels.forEachIndexed { index, label ->
            val active = index == selected
            Row(
                Modifier
                    .height(84.dp)
                    .clip(RoundedCornerShape(42.dp))
                    .background(if (active) Palette.Ink else Color.Transparent, RoundedCornerShape(42.dp))
                    .clickable { onSelect(index) }
                    .padding(horizontal = 32.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(label, style = Type.Body.copy(color = if (active) Palette.Card else Palette.Ink, fontWeight = FontWeight.Medium), maxLines = 1)
                // Hueco de la insignia siempre reservado y de ancho fijo: el segmentado no cambia con los dígitos (0–99)
                if (badges.isNotEmpty()) {
                    val count = badges[index]?.takeIf { it > 0 }
                    Box(Modifier.widthIn(min = 44.dp), contentAlignment = Alignment.Center) {
                        if (count != null) {
                            Box(Modifier.widthIn(min = 44.dp).clip(CircleShape).background(Palette.Sage).padding(horizontal = 12.dp, vertical = 2.dp), contentAlignment = Alignment.Center) {
                                Text("$count", style = Type.Small.copy(color = Palette.Card, fontWeight = FontWeight.SemiBold), textAlign = TextAlign.Center)
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Botón redondo de 84 dp con un icono de 40 dp; atenuado y sin pulsación si no está [enabled]. */
@Composable
fun RoundIconButton(icon: ImageVector, description: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    Box(
        modifier
            .size(84.dp)
            .alpha(if (enabled) 1f else 0.3f)
            .clip(CircleShape)
            .background(Palette.Card, CircleShape)
            .border(1.dp, Palette.CardBorder, CircleShape)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Icon(icon, contentDescription = description, tint = Palette.Ink, modifier = Modifier.size(40.dp))
    }
}

/** Nombres en píldoras del color de cada persona. */
@Composable
fun PersonPills(persons: List<Person>?, modifier: Modifier = Modifier) {
    if (persons.isNullOrEmpty()) return
    val tap = LocalPersonTap.current
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = modifier) {
        persons.forEach { person ->
            Text(
                person.name,
                style = Type.Small.copy(color = Color.White, fontWeight = FontWeight.SemiBold),
                maxLines = 1,
                modifier = Modifier
                    .clip(RoundedCornerShape(14.dp))
                    .background(parseColor(person.color), RoundedCornerShape(14.dp))
                    .clickable { tap(person) }
                    .padding(horizontal = 12.dp, vertical = 3.dp)
            )
        }
    }
}

@Composable
fun Dot(color: Color, size: Int = 14) {
    Box(Modifier.size(size.dp).background(color, CircleShape))
}

@Composable
fun PersonChips(persons: List<Person>?, modifier: Modifier = Modifier) {
    if (persons.isNullOrEmpty()) return
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = modifier) {
        persons.forEach { person ->
            val color = parseColor(person.color)
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier
                    .background(color.copy(alpha = 0.14f), CircleShape)
                    .padding(horizontal = 14.dp, vertical = 5.dp)
            ) {
                Dot(color, 12)
                Text(person.name, style = Type.Small.copy(color = Palette.Ink, fontWeight = FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/**
 * Tipo de evento especial: para cumpleaños, el icono de tarta y, si se conoce la edad, «Cumple N». No pinta nada
 * para el resto de tipos. [tint] permite adaptarlo a superficies claras u oscuras (p. ej. blanco sobre la tarjeta
 * coloreada de «Lo siguiente»).
 */
@Composable
fun EventTypeBadge(event: Event, modifier: Modifier = Modifier, tint: Color = Palette.Accent) {
    if (!event.isBirthday()) return
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = modifier
    ) {
        Icon(Icons.Outlined.Cake, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
        event.birthdayLabel()?.let { label ->
            Text(label, style = Type.Small.copy(color = tint, fontWeight = FontWeight.SemiBold), maxLines = 1)
        }
    }
}

/** Iniciales en círculos del color de cada persona: para filas donde no caben los nombres. */
@Composable
fun PersonInitials(persons: List<Person>?, modifier: Modifier = Modifier, size: Int = 36) {
    if (persons.isNullOrEmpty()) return
    Row(horizontalArrangement = Arrangement.spacedBy((-6).dp), modifier = modifier) {
        persons.forEach { person ->
            val tap = LocalPersonTap.current
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(size.dp)
                    .clickable { tap(person) }
                    .border(3.dp, Palette.Background, CircleShape)
                    .background(parseColor(person.color), CircleShape)
            ) {
                Text(person.name.take(1).uppercase(Spanish), style = Type.Tiny.copy(color = Color.White, fontSize = Type.Tiny.fontSize * (size / 40f)))
            }
        }
    }
}

/** Tocar el avatar o el nombre de una persona filtra la pantalla a lo suyo (U4). Lo pone DashboardContent. */
val LocalPersonTap = staticCompositionLocalOf<(Person) -> Unit> { {} }

/** Pantalla del hogar sin nada elegido: dónde se eligen sus calendarios y listas (Homita, en el móvil). */
internal const val CHOOSE_IN_APP = "Elígelos en Homita: Hogar → Pantallas"
internal const val NO_CALENDARS_TITLE = "Sin calendarios elegidos"
internal const val NO_TASK_LISTS_TITLE = "Sin listas elegidas"

package com.dld.homita.dashboard.data

import java.time.format.DateTimeFormatter

/** Etiqueta de un evento de todo el día (texto español, consumido por la UI tal cual). */
const val ALL_DAY_LABEL = "Todo el día"

private val TIME_LABEL: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")

/** «Todo el día» si `all_day == true`; si no, la hora de inicio en `HH:mm`. */
fun Event.timeLabel(): String = if (all_day == true) ALL_DAY_LABEL else at.format(TIME_LABEL)

/** Cumpleaños: calendario de tipo `birthday`. */
fun Event.isBirthday(): Boolean = calendar_type == "birthday"

/** «Cumple N» (N = [years]) solo si es cumpleaños y se conoce la edad; nulo si no. */
fun Event.birthdayLabel(): String? = if (isBirthday() && years != null) "Cumple $years" else null

/**
 * Orden de visualización de una lista de eventos: por día (`at.toLocalDate()`), luego los de todo el día primero,
 * y por último por [Event.at]. Hace explícita la regla «todo el día primero en su día» (antes el backend ponía
 * `date_at` = 00:00 y salía primero de rebote; así es determinista y testeable).
 */
fun List<Event>.sortedForDisplay(): List<Event> = sortedWith(
    compareBy<Event> { it.at.toLocalDate() }
        .thenBy { if (it.all_day == true) 0 else 1 }
        .thenBy { it.at }
)

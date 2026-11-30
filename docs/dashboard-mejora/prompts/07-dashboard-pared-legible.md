Change `dashboard-pared-legible` (Homita). Rediseño de tres pantallas del dashboard de pared (`apps/dashboard`): **Hoy**, **Menú › Semana** y **Menú › Compra**. El objetivo es que todo se lea de pie a 2–3 m, con el estilo que ya tiene la app.

> Maqueta: https://claude.ai/artifact/Mk8im8AjoFxTetwHk4rZJa (tres tableros de 1920×1200: Hoy, Menú · Semana y Menú · Compra). Fotos del marco real del 30-11-2026, lo que se ve hoy: [Hoy](../../images/dashboard-pared/hoy-actual.jpg), [Semana](../../images/dashboard-pared/menu-semana-actual.jpg) y [Compra](../../images/dashboard-pared/menu-compra-actual.jpg).

## Contexto (master 180a6c5, 30-11)

Problemas que se ven en las fotos del marco:

**Hoy** (`ui/TodayScreen.kt`):
- La fila de arriba se lleva el 42 % del alto (`weight(0.42f)`).
- Abajo, la Agenda ocupa media pantalla con un solo evento, y la columna derecha apila tres tarjetas («Hoy se come», «Próximas dos semanas» y «Rutinas de hoy»). Las dos últimas, con `weight(1f)`, se quedan en unos 190 px cada una, que no dan ni para una fila completa: de «Próximas» solo se ve la cabecera del día y la píldora de la persona de «Rutinas» sale cortada.
- Los avisos repetidos («Pagar impuesto aguas» dos veces) gastan dos filas.

**Menú › Semana** (`ui/MenuScreen.kt`, `WeekTable`):
- Es una tabla de celdas enormes con el texto a 24 px, centrado y partido en tres líneas, que deja mucho hueco.
- Hoy solo se nota en la cabecera de la columna y la franja actual no se marca.
- Las sobras salen como «Sobras de …» en texto normal.
- No usa las piezas del sistema: tiene su propio `PanelShape` de radio 20 (las tarjetas usan 32/36), su propio `Pill` de 64 px (`PillButton` mide 84) y flechas de texto («‹ ›»).

**Menú › Compra** (`ShoppingView` en `MenuScreen.kt`):
- Con una sola sección («Otros»), la lista ocupa 1 de 3 columnas y deja vacíos dos tercios de la tarjeta.
- Los 19 comprados, tachados, dominan sobre el único pendiente.
- El texto va a 22 px y el «1 por comprar» sale dos veces (cabecera y resumen).
- El selector Semana/Compra cambia de sitio entre las dos vistas porque las flechas solo están en Semana, y el título cambia («Menú de la semana» / «Compra»).

## Diseño (ver la maqueta; medidas en px del panel, `Density(1f)`)

Sistema: solo tokens de `theme/Theme.kt` (`Palette`, `Type`) y piezas de `Common.kt`/`App.kt` (`CardHeader`, `EmptyState`, `Hairline`, `SectionLabel`, `fadingScroll`, `PersonPills`, `PillButton`, `Card` de radio 32). Quita `PanelShape`, `Pill`, `Arrow`, `Centered` y `LineColor` de `MenuScreen.kt` y usa las comunes. Texto de dato a 24 px como mínimo (los platos y los títulos de las filas a 29–34) y área táctil de 64 px como mínimo.

### 1. Hoy

**Fila de arriba: alto fijo de 370 px** (en lugar del 42 %), tres columnas iguales como ahora.
- **Reloj**: `FlipClock` más bajo (tile ≈ 92×150) + fecha. Debajo, «Lo siguiente» en una sola línea compacta: «ANGIE · HOY 12:00» encima del título, con la cuenta atrás a la derecha.
- **Avisos**: si hay dos avisos de la misma tarea, o con el mismo título y la misma hora, se agrupan en una fila «Pagar impuesto aguas · Hoy 12:00 · 2 avisos». Las vencidas van primero, con fondo `Accent` al 14 %, y el resto al 8 %. «Cerrar» con su área de 64 px.
- **Tiempo**: sin cambios de contenido. Ajusta la gráfica de horas al alto nuevo.

**Fila de abajo: tres columnas iguales** (en lugar de 1 + 1 con tres tarjetas apiladas):
1. **Hoy (agenda)**: igual que ahora. Si quedan 2 eventos o menos, debajo va un bloque tranquilo «MAÑANA» con el primer evento de mañana, o «Sin eventos». Así no queda media tarjeta vacía.
2. **Próximas dos semanas**: tarjeta entera, agrupada por día. `SectionLabel` del día («MIÉ 2 DIC») y debajo, por cada evento, la hora en una columna de 78 px y el título a 29 px (hasta 2 líneas) con `PersonPills` debajo. Con 6 eventos o más, `fadingScroll` y vuelta arriba a los 60 s, como ahora.
3. **Columna de comidas y rutinas**:
   - **«Hoy se come»** arriba, a su alto natural. Cada fila lleva la hora a 29 SemiBold y debajo la franja en `Label` (`Sage`), y a la derecha el plato a 29 px hasta 2 líneas. La franja actual o la próxima va resaltada: fondo `Highlight`, barra izquierda de 5 px en `Sage` y el plato en SemiBold. Las pasadas, en `InkMuted`. Se quita el formato «14:00 Comida · plato» en una línea, que se cortaba.
   - **«Rutinas de hoy»** debajo, ocupando el resto (`weight(1f)`). Cada fila lleva el título a 29 px, la hora con «en 17 min» en `Accent` si es la siguiente, y `PersonPills` a la derecha sin cortarse (que la píldora no se encoja y el título ceda con elipsis).

### 2. Menú (cabecera común)

- Una fila de 84 px con:
  - a la izquierda, el título fijo «Menú» (`Type.Title` SemiBold) y al lado el subtítulo en `Type.Body` `InkSoft`: el rango («30 de noviembre – 6 de diciembre») en Semana, «Compra del hogar» en Compra;
  - a la derecha, el segmentado «Semana | Compra» de 84 px (activo en `Ink`), con la píldora `Sage` de pendientes en Compra;
  - y dos botones redondos de 84 px con `ChevronLeft`/`ChevronRight` de 40 px.
- **En Compra el hueco de las flechas se mantiene** (un espaciador del mismo ancho), para que el segmentado no se mueva.
- «Volver a esta semana» sigue como `PillButton` primario a la izquierda del segmentado cuando no estás en la semana actual.

### 3. Menú › Semana

- La tabla pasa a **7 tarjetas de día** (patrón `DayCard` de `CalendarScreen`), separadas 14 px, con una **columna de franjas** de 150 px a la izquierda. Cada franja lleva un icono `Sage` de 36 px (sol para la comida, luna para la cena, etc.), el nombre a 29 SemiBold y la hora de la franja a 24 px `InkSoft` (de `slots[].time` del perfil). Las celdas se alinean por franja entre todas las tarjetas.
- **Cabecera de cada tarjeta** (96 px): el día corto a 29 px `InkSoft` y el número a 34 SemiBold. Hoy dice «Hoy», en `Accent`.
- **Tarjeta de hoy**: `Card` opaca con un anillo interior de 3 px en `Sage` al 40 %. **Los demás días**, `Card` al 55 %. **Los pasados**, `alpha(0.6f)`.
- **Celda**: el plato a 30 px Medium, **alineado arriba a la izquierda** (no centrado), hasta 4 líneas con elipsis, y padding de 18.
- **Franja actual o próxima de hoy**: celda con fondo `Highlight`, radio 16, barra izquierda de 5 px en `Sage`, etiqueta «PRÓXIMA · 14:00» (o «AHORA») en `Label` `Sage` y el plato en SemiBold.
- **`leftovers`**: píldora «SOBRAS» (`Warm` al 20 %, texto ámbar oscuro) encima, y el título sin el prefijo «Sobras de » (quítalo solo si empieza así, sin distinguir mayúsculas).
- **`eat_out`**: icono + «Comen fuera» en `Sage`.
- **Celda vacía**: «Sin plan» a 24 px `InkMuted`, arriba a la izquierda.
- Los estados (cargando, error, borrador, sin plan) usan `EmptyState(large = true)` dentro del área de la rejilla, con los textos de ahora.

### 4. Menú › Compra

Dos tarjetas: lista (2/3) y resumen (1/3).

**Lista:**
- Arriba, **«POR COMPRAR · N»** (`SectionLabel`) y los pendientes como filas grandes de 88 px de alto: círculo de 44 px, nombre a 34 Medium (tal como está escrito, con sus cantidades si las lleva el texto), cantidad estructurada a 29 px `InkSoft` a la derecha y «Para: plato» a 24 debajo si viene del menú. Toda la fila es táctil y marca comprado con «Deshacer» de 5 s (lo que ya hay).
- **Agrupación por sección solo si hay 2 secciones o más entre los pendientes.** Con una sola, sin cabecera de sección: «Otros» solo es ruido. Con varias, las secciones van en el orden de iOS y las cabeceras en `SectionLabel`.
- Con muchos pendientes (más de 8), van en 2 columnas.
- Debajo, **«COMPRADOS · M»** en `InkSoft`, con la pista «Toca uno para devolverlo a la lista» a 20 px, y los comprados en **rejilla compacta de 3 columnas**: check `Sage` de 30 px, nombre a 24 px tachado en `InkSoft`, 64 px de alto por fila (táctil, para desmarcar). Si no caben, se ven los primeros y una última celda «+K más».
- **Vacía**: `EmptyState` actual. **Todo comprado**: `EmptyState` con `TaskAlt`, «Todo comprado», y la rejilla de comprados debajo.

**Resumen:**
- `CardHeader("Compra", ShoppingCart, Sage)` sin contador (ya está en el segmentado).
- El número grande (`Type.Huge`, 140) y al lado «por comprar» a 34 px.
- Barra de 14 px y «19 de 20 comprados».
- Filas «Añadidos a mano · 20» / «Del menú · 0» (y «Ya lo tenéis · K» solo si K > 0), separadas por `Hairline`.
- Abajo, la pista de la app a 24 px.
- El «Deshacer» sale en la píldora inferior común de `App.kt` (como las tareas), no dentro del resumen.

## Qué hacer

1. Change `.dorch/changes/dashboard-pared-legible/` (`brief.md` con este documento y el contexto que necesites de `docs/dashboard-mejora/brief.md`, + `status.md`), rama `dc/dashboard-pared-legible` desde `origin/master`, worktree `../Homita-dashboard-pared-legible`.
2. Solo Android, sin backend ni migraciones. La lógica nueva va pura en `data/`, con tests JUnit4:
   - agrupar avisos repetidos;
   - quitar el prefijo de sobras;
   - franja actual o próxima de la semana;
   - partición pendientes/comprados y si se muestran secciones;
   - el «+K más» de la rejilla según las filas que caben;
   - el bloque «Mañana» de la agenda.
3. Implementa en este orden: **Hoy → cabecera de Menú → Semana → Compra**. Haz un commit por pantalla.
4. Ajusta `scripts/demo/seed.py` si hace falta para que la demo enseñe una semana con sobras, huecos y la franja actual, y una compra con 1 pendiente y unos 19 comprados (el caso de las fotos), más otro caso con unos 12 pendientes en 4 secciones.

## Criterios de aceptación

- [ ] En Hoy, «Próximas dos semanas» enseña al menos 4 eventos completos (día, hora, título y persona), y «Rutinas de hoy» al menos 3 filas sin cortar la píldora.
- [ ] La fila de arriba de Hoy mide 370 px y el reloj, «Lo siguiente», los avisos y el tiempo caben sin recortes.
- [ ] Los avisos repetidos salen agrupados.
- [ ] En Menú, el título, el segmentado y las flechas (o su hueco) están en la misma posición en Semana y en Compra.
- [ ] En Semana, el texto va alineado arriba a la izquierda a 30 px y se distinguen hoy, la franja actual o próxima, las sobras y «Sin plan». Las franjas se alinean entre días.
- [ ] En Compra, los pendientes dominan la vista, los comprados van en una rejilla compacta y no queda una columna sola con dos tercios vacíos. No hay contadores duplicados.
- [ ] `MenuScreen.kt` no define formas, píldoras, flechas ni colores propios.
- [ ] Ningún texto de dato baja de 24 px, salvo las etiquetas `Label` (19) y las pistas (20).

## Verificación

- `./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebug` en `apps/dashboard`.
- Emulador `Frame_API_29` con `scripts/demo.sh app`. Capturas (`adb exec-out screencap -p`) de:
  - Hoy con 1 evento y con 6 o más próximos;
  - Semana de hoy y la semana siguiente;
  - Compra con 1 pendiente y con 12 en varias secciones;
  - Compra vacía.
- Compara cada captura con su tablero de la maqueta.

## Reglas

- Nada en producción: no instales en el marco real. Sin push ni PR (status sin `authorized: push pr gh`). Nunca merge.
- `Density(1f)`, minSdk 29, sin librerías nuevas (los iconos salen de `material-icons-extended`) y nada de animaciones continuas nuevas.
- Commits en español, estilo `Área: frase`, con `Co-Authored-By: Claude Haiku 5.5 <noreply@anthropic.com>`.
- No leas `~/.homita/supabase.env` ni valores de env.

## Al terminar, infórmame de

Hash, tests (número y fallos) y las capturas junto a la maqueta.

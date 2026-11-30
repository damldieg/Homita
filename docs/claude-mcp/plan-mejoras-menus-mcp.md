# Plan de mejoras del MCP de menús y compra

Origen: una sesión real de Claude (2026-11-29/30) planificando el menú de la semana con el MCP (`supabase/functions/mcp`).
Salió un menú aceptado con la **Compra vacía** y varias cosas que solo se podían arreglar desde la app. Este documento
recoge los bloqueos, la causa (verificada en el código o marcada como hipótesis) y un plan por fases.

Estado: **solo plan, sin cambios de código**. Cada fase se haría en su propio PR.

## Resumen

El hilo común: el MCP deja a Claude **crear** cosas que luego no puede **corregir**, y los fallos llegan sin pistas
(`Invalid meal plan` genérico, compra vacía sin aviso). Tres cosas explican casi todo el tiempo perdido:

1. Las recetas precargadas (comunes) se listan en `buscar_recetas` pero no se pueden poner en un menú.
2. Una casilla con plato no se puede cambiar ni vaciar desde el MCP, y no hay forma de archivar un borrador.
3. Un menú aceptado con platos de texto libre genera una Compra con 0 artículos, sin ningún aviso.

## Problemas, causa y arreglo

### A. Bloqueos que impidieron terminar el trabajo

| # | Problema | Causa | Arreglo propuesto |
|---|---|---|---|
| A1 | `guardar_borrador` falla con `Invalid meal plan` en cuanto una casilla es de tipo `receta` (probado con las recetas 6 y 10 del recetario). Con solo texto funciona. | **Verificada en el código; falta confirmar en datos** que las recetas 6 y 10 son comunes (las 20 primeras del recetario parecen las precargadas por país; las recetas creadas por el hogar, ids 21-24, aún no se han probado en un borrador). `upsert_meal_plan_items` (`0048_menus_kito.sql`, antes `0044`/`0045`) exige `recipe.home_id = v_home`. La migración `0047` hizo que las recetas comunes tengan `home_id` nulo y lo dice expresamente: «la planificación sigue exigiendo una receta del hogar». Pero `buscar_recetas`/`list_recipes` sí las devuelve y nada avisa de que no sirven para planificar. | Ver F0.1 y F0.2. |
| A2 | El error no dice qué casilla ni qué regla falla, y el guardado es todo o nada. | `textoDeEscritura` convierte el 400 en «No se ha podido guardar: Invalid meal plan.» y `guardarBorrador` solo devuelve «revisa los avisos», pero no hay avisos. El SQL usa el mismo mensaje en ~20 sitios. | Ver F0.3. |
| A3 | Las casillas con plato no se pueden cambiar ni vaciar. Solo se cambian las `rejected`, y marcarlas es cosa de la app. | **Verificada** en `cambiar.ts` («ocupada con un plato…»). `guardar_borrador` tampoco pisa. | Ver F1.1. |
| A4 | No hay forma de borrar o archivar un borrador desde el MCP. | `archive_meal_plan` existe en SQL (`0044`) pero no hay herramienta MCP. | Ver F1.2. |
| A5 | Menú aceptado con platos de texto libre → Compra con 0 artículos y sin aviso. No se puede enlazar una receta a una casilla ya aceptada. | `aceptar.ts` devuelve `articulos_del_menu: 0` sin más. Los `free_text` no tienen ingredientes. Un menú aceptado solo lo cambia la persona (decisión de diseño, se mantiene). | Ver F0.4. |
| A6 | Los platos de texto libre no pasan la comprobación de alergias y dietas (quedan `sin_comprobar`). | Es coherente con el diseño (no hay ingredientes que comprobar), pero la persona no lo sabe. | Incluirlo en el aviso de F0.4. |

### B. Fricciones del catálogo y las recetas

| # | Problema | Causa | Arreglo propuesto |
|---|---|---|---|
| B1 | `buscar_alimento` no entiende vocabulario rioplatense: «papa», «manteca» no devuelven nada (hay que usar «patata», «mantequilla»); «palta» tampoco. «Entraña» y «milanesa» no existían. | **Verificada** en `search_food`: búsqueda por subcadena sobre `name_norm`, sin sinónimos. | Ver F0.5. |
| B2 | `buscar_recetas` no devuelve ingredientes, así que no se puede saber qué compra generaría una receta. | `list_recipes` devuelve solo cabecera; `get_recipe` existe en SQL pero no hay herramienta MCP. | Ver F1.3. |

### C. Compra y tareas

| # | Problema | Causa | Arreglo propuesto |
|---|---|---|---|
| C1 | «Lista de supermercado» (lista de tareas) y «Compra» son cosas distintas y no hay forma de pasar de una a otra. Claude lo resolvió copiando a mano. | Dos módulos distintos (`organizar` y `compra`). | Ver F1.4. |
| C2 | Completar o borrar tareas va de una en una (19 tareas = 38 llamadas con la confirmación). | `completar_tarea` y `borrar_tarea` aceptan un solo `id`. | Ver F1.4. |
| C3 | `apuntar_compra` guarda el texto tal cual («Papas 2 kilos»): sin cantidad, unidad `ud`, sección `otros`. Máximo 20 por llamada. | Diseño actual: sin `cantidad`/`unidad`/`alimento_id`, solo etiqueta. | Ver F2.1. |
| C4 | **Por investigar.** Un `apuntar_compra` devolvió `item_id: 1` pero `ver_compra` salió vacía (revisión 0); al repetirlo apareció como id 21. | Sin causa clara. Hipótesis: la idempotencia por día (`idCompra`) devolvió un id de un apunte previo ya borrado o de otro hogar, o `ver_compra` leyó un estado anterior. | Ver F2.2. |

### D. Menores

| # | Problema | Arreglo |
|---|---|---|
| D1 | El tipo de casilla es `texto` al escribir y `free_text` al leer. | Aceptar ambos o documentarlo en la descripción de las herramientas. |
| D2 | Tras editar en la app, la primera lectura aún mostraba la revisión anterior. | Por investigar; puede ser un retraso o que aún no se había guardado. |

## Plan por fases

### Fase 0 — Avisos y mensajes (sin migraciones, bajo riesgo)

- **F0.1** `buscar_recetas` devuelve `comun: true` (o `home_id`/`country`) en cada receta, y la descripción de la
  herramienta dice que las comunes **no se pueden poner en un menú**.
- **F0.2** Decisión a tomar: ¿`guardar_receta` admite `copiar_de: <id>` para crear una copia en el hogar, o las
  casillas aceptan una receta común y la copian solas? Recomendación: **copia explícita** (`copiar_de`), porque deja
  claro qué se guarda en el hogar y no cambia las reglas del SQL. Mientras tanto, `guardar_borrador` y
  `cambiar_casillas` detectan antes de escribir una `receta_id` común y devuelven un error claro por casilla
  («la receta 6 es común: cópiala primero con guardar_receta»).
- **F0.3** Errores accionables: `guardarBorrador` y `cambiarCasillas` validan `receta_id` contra `recipe` del hogar
  antes del `PATCH` y devuelven `errores` con la casilla; `textoDeEscritura` traduce `Invalid meal plan` a un texto
  que dice qué revisar (recetas ajenas, fechas fuera de la semana, comensales).
- **F0.4** `aceptar_menu` añade un aviso cuando `articulos_del_menu` es 0 o cuando hay casillas `free_text`:
  «N casillas son texto libre: no aportan ingredientes a la Compra ni se comprueban contra alergias». Y
  `guardar_borrador` devuelve `casillas_sin_receta` para avisar **antes** de aceptar (no se puede deshacer).
- **F0.5** `buscar_alimento`: sinónimos del español de América (papa→patata, manteca→mantequilla, palta→aguacate,
  frutilla→fresa, choclo→maíz, zapallo→calabaza…) como tabla `food_alias` (migración aditiva) o, más barato, un
  mapa en `_shared/homita` que expande la consulta. Añadir al seed «entraña» y «milanesa».

### Fase 1 — Herramientas que faltan

- **F1.1** Poder corregir un borrador propio: `cambiar_casillas` con `reemplazar: true` que permite pisar casillas
  **solo si el plan es un borrador de origen `kito`** y la casilla no está `locked`. Nunca toca menús aceptados ni
  menús hechos por la persona. Alternativa más conservadora: herramienta `marcar_para_cambiar` que pone `rejected`.
- **F1.2** `archivar_menu` (envuelve `archive_meal_plan`), con `destructiveHint` y el patrón de confirmación de los
  `borrar_*` (primera llamada sin `confirmado`). Solo borradores.
- **F1.3** `ver_receta` (envuelve `get_recipe`) o `buscar_recetas` con `con_ingredientes: true`, para saber qué
  entra en la Compra antes de elegir una receta.
- **F1.4** Lotes: `completar_tarea` y `borrar_tarea` aceptan `ids: number[]` (la confirmación del borrado lista
  todos los títulos de una vez). Opcional: `pasar_tareas_a_compra` (lista de tareas → Compra).

### Fase 2 — Compra e investigación

- **F2.1** `apuntar_compra` interpreta «Papas 2 kilos» (cantidad, unidad y alimento del catálogo cuando hay
  coincidencia) o, como mínimo, la descripción pide a Claude que pase `cantidad` y `unidad`.
- **F2.2** Reproducir C4 con un test en `supabase/functions/mcp/tests`: apuntar, borrar y volver a apuntar el mismo
  día, comprobando que `item_id` coincide con lo que devuelve `ver_compra`.
- **F2.3** D1 y D2.

## Pruebas

- Unitarias en `supabase/functions/mcp/tests/` (`borrador_test.ts`, `cambiar_test.ts`, `aceptar_test.ts`,
  `escritura_ajeno_test.ts`): receta común en `guardar_borrador`/`cambiar_casillas`, aviso de compra vacía,
  `reemplazar` solo sobre borrador `kito`, `archivar_menu` sobre menú aceptado (debe rechazar).
- Comprobaciones de SQL y cross-tenant con `scripts/supabase/ci.sh` para cualquier migración (F0.5).
- Para F0.2: una prueba que verifique que un hogar no puede planificar con la receta común de otro país ni con la
  receta de otro hogar (misma respuesta, sin filtrar existencia).

## Qué no se cambia

- **Aceptar sigue sin deshacerse desde el MCP** y sigue exigiendo el sí explícito de la persona.
- **Un menú aceptado lo cambia la persona en la app**: el aviso de F0.4 busca evitar llegar a esa situación, no
  saltársela.
- El SQL sigue exigiendo recetas del hogar para planificar (decisión de `0047`).

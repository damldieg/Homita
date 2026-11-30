Nuevo change dorch `calendario-tipos-kito-mcp` (Homita). Paso 4 de 6. Requiere `calendario-tipos-base` y
`mcp-organizar` en master (el escritor de organizar ya vive en `_shared/homita/`).

## Contexto
Te paso `brief.md`. Lee el escritor compartido de organizar, `asistente/skills/{consulta,ayuda}`, `mcp/tools` y sus READMEs.

## Qué hacer
1. **Change dorch.** `.dorch/changes/calendario-tipos-kito-mcp/`, rama `dc/calendario-tipos-kito-mcp`, worktree
   `../Homita-calendario-tipos-kito-mcp`.
2. **Escritor compartido**: `crear_evento`/`editar_evento` con `todo_el_dia`, `repetir` ('anual'|'mensual'|'nunca'),
   `hasta`, `notas` y `de_quien` (texto o persona_id) / `anio`. Si el calendario es de un tipo, `inicio` puede ser solo
   fecha y se piden los obligatorios del tipo (`{falta:[…]}`). Quita «La descripción no se puede guardar».
   `crear_calendario` con `tipo` (lista del catálogo) y `para_todo_el_hogar`. Kito y MCP lo ganan a la vez.
3. **Consulta**: `ver_eventos` devuelve ocurrencias, todo el día y edad; Kito responde «¿cuándo es el cumple de X?» y
   «próximos cumpleaños» buscando en series aunque caigan a meses vista.
4. **Ayuda**: la guía explica tipos, repetición y aviso por defecto.

## Tests
Deno con escritor falso: campos nuevos llegan al api; obligatorios del tipo; fecha sin hora en Cumpleaños; consulta de
cumpleaños lejanos; MCP y Kito ejecutan lo mismo. Cross-tenant MCP verde.

## Verificación
`deno check`, `deno test` de `asistente` y `mcp`, `scripts/supabase/ci.sh`. En local: «apunta el cumple de la abuela
Carmen el 14 de marzo, nació en 1948», «¿cuándo es el cumple de Leo?», «crea un calendario de Salud para todo el hogar».

## Reglas
- Nada en producción: no apliques migraciones remotas ni despliegues Edge; deja comandos y rollback documentados.
- Sin push ni PR sin `authorized: push pr gh` en status.md. Sin merge.
- Commits en español, `Área: frase`, con `Co-Authored-By: Claude Haiku 5.5 <noreply@anthropic.com>`.
- No leas `~/.homita/supabase.env`.

## Al terminar, infórmame de
Hashes, tests, ejemplos de conversación y desviaciones.

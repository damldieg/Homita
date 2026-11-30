Nuevo change dorch `calendario-tipos-dashboard` (Homita). Paso 5 de 6. Requiere `calendario-tipos-base` en master.
Solo `apps/dashboard`. Puede ir en paralelo a la 03.

## Contexto
Te paso `brief.md`. Hoy los eventos de todo el día se pintan con «00:00» (`ui/TodayScreen.kt:286,347,418`,
`ui/CalendarScreen.kt:202`). `GET /event` ya devuelve `all_day`, `occurrence_date`, `years` y `calendar_type`.

## Qué hacer
1. **Change dorch.** `.dorch/changes/calendario-tipos-dashboard/`, rama `dc/calendario-tipos-dashboard`, worktree
   `../Homita-calendario-tipos-dashboard`.
2. `Models.kt`: campos nuevos opcionales (gson tolerante). Identidad de evento = id + occurrence_date en la caché.
3. Todo el día: sin hora (o «Todo el día» donde la columna lo pida); primero en el día.
4. Icono por tipo (tarta para birthday) y «cumple N» si hay `years`, sin romper la densidad fija (`Density(1f)`).

## Tests
`./gradlew :app:testDebugUnitTest` con tests de decodificación tolerante, orden de todo el día y texto de edad;
`:app:lintDebug`.

## Reglas
- Nada en producción: no apliques migraciones remotas ni despliegues Edge; deja comandos y rollback documentados.
- Sin push ni PR sin `authorized: push pr gh` en status.md. Sin merge.
- Commits en español, `Área: frase`, con `Co-Authored-By: Claude Haiku 5.5 <noreply@anthropic.com>`.
- No leas `~/.homita/supabase.env`.

## Al terminar, infórmame de
Hashes, capturas del emulador (`scripts/demo.sh app`), tests, desviaciones.

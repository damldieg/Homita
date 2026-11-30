Nuevo change dorch `calendario-tipos-conversion` (Homita). Paso 2 de 6. Requiere `calendario-tipos-base` en master.

## Contexto
Te paso `brief.md`. Damian tiene en producción un calendario «Cumpleaños» de tipo general: eventos puntuales, con hora,
sin repetición. Hay que poder convertirlo (y cualquier calendario parecido de otro hogar) sin perder datos.

## Qué hacer
1. **Change dorch.** `.dorch/changes/calendario-tipos-conversion/`, rama `dc/calendario-tipos-conversion`, worktree
   `../Homita-calendario-tipos-conversion`.
2. **Migración**: tabla `calendar_type_conversion` (calendario, evento, valores previos en jsonb, quién, cuándo) sin
   acceso para `authenticated` salvo lo que devuelva la RPC.
3. **RPC `convert_calendar_type(p_calendar_id, p_type, p_dry_run boolean default true)`**, solo owner del calendario
   (403 si no). Por evento: `all_day = true`, `recurrence` del tipo, serie desde su fecha actual; `details.name`
   sacado del título quitando prefijos («Cumpleaños de», «Cumple de», «Cumple», «Cumpleaños», mayúsculas y tildes
   indiferentes) sin tocar `title`; `details.year` vacío. Duplicados (mismo nombre normalizado y mismo día-mes en años
   distintos): marca y conserva el más antiguo; no borra. Eventos de varios días o de rutina: se saltan y se informan.
   Con `p_dry_run` devuelve el plan por evento sin escribir; sin él, guarda copia y aplica en una transacción.
   Los avisos manuales existentes se conservan como anulación propia.
4. **Rollback de una conversión**: `revert_calendar_type_conversion(p_calendar_id)` (owner) restaura desde la copia.
5. **Edge**: `POST /calendar/convert` con `dry_run`, y `POST /calendar/convert/revert`.
6. **Hogares nuevos**: al crear un hogar se crea «Cumpleaños» (tipo birthday, `share: home`). En hogares existentes no
   se crea nada.
7. **Consulta para Damian** en el informe (no la corras contra producción): SELECT de solo lectura que lista id, título,
   `date_at`, `end_date`, `routine_id` de los eventos de los calendarios cuyo nombre empieza por «cumple» del hogar de
   quien la ejecuta, más qué nombre se extraería. Para pegar en el SQL editor de Supabase.

## Tests
Vista previa sin escrituras; conversión con títulos variados, duplicados, evento de rutina y de varios días; no owner
→ 403; revert deja todo byte a byte como antes; hogar nuevo trae Cumpleaños compartido con sus cuentas.
Cross-tenant: A no convierte ni revierte calendarios de B.

## Verificación
`scripts/supabase/ci.sh` en verde.

## Reglas
- Nada en producción: no apliques migraciones remotas ni despliegues Edge; deja comandos y rollback documentados.
- Sin push ni PR sin `authorized: push pr gh` en status.md. Sin merge.
- Commits en español, `Área: frase`, con `Co-Authored-By: Claude Haiku 5.5 <noreply@anthropic.com>`.
- No leas `~/.homita/supabase.env`.

## Al terminar, infórmame de
Hashes, la consulta de solo lectura, ejemplo de vista previa, comandos de despliegue y rollback, desviaciones.

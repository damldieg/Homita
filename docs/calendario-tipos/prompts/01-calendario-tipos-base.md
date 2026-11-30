Nuevo change dorch `calendario-tipos-base` (Homita). Paso 1 de 6 de tipos de calendario. Solo backend.

## Contexto
Te paso `brief.md`. Lee antes: migraciones 0001 (calendar, event, event_user), 0007 (materialización), 0029
(`can_edit`, guards de create/update_event), 0030 (`end_date`: patrón de extensión aditiva con DROP+CREATE de firmas),
`supabase/functions/api/usecases/{calendars,events}.ts`, `_shared/validate.ts` y `scripts/supabase/ci.sh`.

## Qué hacer
1. **Change dorch.** `.dorch/changes/calendario-tipos-base/` (status `approved: yes`, `authorized:` vacío). Rama
   `dc/calendario-tipos-base` desde `origin/master`, worktree `../Homita-calendario-tipos-base`.
2. **Migración 0055** (o la siguiente libre): tabla `calendar_type` sembrada con `general` y `birthday`
   (Cumpleaños: yearly, all_day, aviso 0 = mismo día a la hora ancla, title_template «Cumpleaños de {name}», fields
   name obligatorio, person_id opcional, year opcional; color e icono `gift`). Lectura para `authenticated`, sin escritura.
   `calendar.type` (default 'general', FK) y `calendar.defaults jsonb default '{}'`. En `event`: `all_day`,
   `recurrence` (check yearly|monthly), `recurrence_until`, `notes` (≤ 2000), `details jsonb default '{}'`.
   Rollback en `scripts/supabase/rollback/rollback_0055.sql`.
3. **RPC**: `create_calendar` acepta `p_type` y `p_share` ('home' = añade todas las cuentas del hogar con
   `can_edit`). `create_event`/`update_event` aceptan los campos nuevos con el patrón de 0030 (ausente = conserva en
   update). En create, **si faltan, se aplican los defaults del tipo del calendario**; si el tipo tiene campos
   obligatorios en `details` y falta alguno → 400 claro (p. ej. 'Birthday name is required'); si falta el título y el
   tipo tiene title_template, se genera. Un evento de rutina no acepta `recurrence`. `update_calendar` acepta
   `defaults` (solo owner).
4. **Ocurrencias** en `get_events`: las series con `recurrence` devuelven una fila por ocurrencia dentro del rango
   pedido, con `occurrence_date` y el `id` de la serie; sin rango, la próxima ocurrencia. 29-feb → 28-feb; mensual día
   31 → último día. `years` = año de la ocurrencia − `details.year`. Respeta `recurrence_until`, filtros, orden,
   `limit`/`offset` sobre las ocurrencias. `upcoming_event_count` de `get_calendars` cuenta ocurrencias.
   Añade a cada evento `all_day`, `recurrence`, `notes`, `details`, `calendar_type`.
5. **Aviso heredado**: `get_events`/`get_event_detail` devuelven `alarm` efectivo del llamante = su anulación en
   `event_user` → aviso del evento → `calendar.defaults.alarm` → tipo. Diseña cómo se guarda «sin aviso» explícito sin
   romper `set_event_alarm` (hoy null borra la fila); propón y documenta antes de implementar. Devuelve también
   `alarm_source` ('own'|'event'|'calendar'|'type').
6. **Edge**: `GET /calendar/type` nueva; claves nuevas en `calendar/create|update` y `event/create|update` con
   validación en `validate.ts` (mensajes en inglés como el resto). Contrato PHP-compat intacto para quien no las mande.

## Tests
SQL/contract: defaults aplicados al crear en Cumpleaños; obligatorios del tipo; series anual y mensual en varios rangos;
29-feb; `recurrence_until`; paginación; aviso heredado por un segundo miembro; anulación propia; rollback 0055 ida y
vuelta. Cross-tenant: A no ve ocurrencias, `details` ni `notes` de B, ni crea con `share: home` en un hogar ajeno.
Deno: validaciones nuevas. Los ids `ok …` existentes no cambian.

## Verificación
`scripts/supabase/ci.sh` en verde (o `scripts/test-affected.sh` si ya existe) y `deno test` del api.

## Reglas
- Nada en producción: no apliques migraciones remotas ni despliegues Edge; deja comandos y rollback documentados.
- Sin push ni PR sin `authorized: push pr gh` en status.md. Sin merge.
- Commits en español, `Área: frase`, con `Co-Authored-By: Claude Haiku 5.5 <noreply@anthropic.com>`.
- No leas `~/.homita/supabase.env`.

## Al terminar, infórmame de
Hashes, cómo resolviste «sin aviso» explícito, conteos de contract/cross-tenant, comandos de despliegue y rollback, y
desviaciones del brief.

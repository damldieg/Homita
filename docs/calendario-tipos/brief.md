# Brief: tipos de calendario (Cumpleaños y otros predefinidos)

Pedido por Damian el 2026-11-28. Informe: https://claude.ai/artifact/Ji3F57SuBqMqQA1FDAKF9J

## Problema (auditado sobre master 0ea315b)
- Un calendario es nombre + color + ACL; no hay tipos. Damian usa en producción un calendario manual «Cumpleaños» cuyos
  eventos no se repiten y no tienen configuración por defecto.
- Los eventos no se repiten. Solo las rutinas (daily/weekly/monthly, sin anual) y se materializan 90 días vista
  (`fn_materialize_one`, 0007); además tienen semántica de hábito (segmento Rutinas, «Hecha», Live Activity).
- No hay «todo el día»: iOS usa 00:00 = todo el día solo en `DailySummaryPlanner.swift:41`; el dashboard pinta «00:00».
- El aviso (`event_user.alarm`) es solo de quien crea el evento (`create_event` → `fn_apply_event_alarm(…, v_me)`).
- iOS ofrece avisos de 0–60 min (`FormFields.swift:7`), el texto «(fase 3)» está desfasado y el planner solo mira 7 días
  (`NotificationPlanner.horizonDays`).
- El formulario de evento lista todos los calendarios en radios (también los de solo lectura, primero preseleccionado),
  el aviso ocupa media pantalla, «Personas» es una lista de casillas, no hay notas ni hora de fin, guardar está al final.
- Al crear un calendario no se puede compartir (MembersSection solo en edición).

## Diseño (opciones recomendadas; ver decisiones)
- `calendar_type` (catálogo sembrado, solo lectura): `code`, `name`, `icon`, `color`, `defaults jsonb`
  (recurrence, all_day, alarm, title_template), `fields jsonb` (campos del tipo y si son obligatorios), `sort`.
- `calendar.type text not null default 'general'` → `calendar_type`; `calendar.defaults jsonb` (pisa los del tipo).
- `event.all_day boolean default false` (date_at = día 00:00), `event.recurrence` ('yearly'|'monthly'|null),
  `event.recurrence_until date`, `event.notes text`, `event.details jsonb default '{}'` (name, person_id, year, place…).
- Ocurrencias calculadas al leer en `get_events` (una fila por serie): `occurrence_date`, mismo `id`, `years` desde
  `details.year`. 29-feb → 28-feb en no bisiestos; mensual día 31 → último día del mes. Editar/borrar = toda la serie.
- Aviso efectivo por cuenta: anulación propia en `event_user` (incluido «sin aviso» explícito) → aviso del evento →
  `calendar.defaults` → tipo. Para all_day: minutos antes de la hora ancla (09:00, preferencia de usuario en iOS).
- API aditiva: `GET /calendar/type`; `type` y `share` ('home') en `calendar/create`; `all_day`, `recurrence`,
  `recurrence_until`, `notes`, `details` en `event/create|update`; si faltan, la RPC aplica los defaults del tipo.
- Conversión: `convert_calendar_type(p_calendar_id, p_type, p_dry_run)` solo owner, con copia en
  `calendar_type_conversion` y rollback; nombre sacado del título sin tocarlo; duplicados marcados, no borrados.
- Permisos: sin códigos nuevos. Tipo/defaults/convertir = owner (metadatos). Eventos = ACL editable + event.*.

## Decisiones (recomendadas, pendientes de Damian)
D1 repetición en el evento calculada al leer · D2 Cumpleaños avisa el mismo día a las 9:00 · D3 un aviso por evento ·
D4 Cumpleaños automático en hogares nuevos, sugerencia en existentes · D5 «todo el hogar» = cuentas actuales al crear ·
D6 sin excepciones por ocurrencia de momento · D7 primero Cumpleaños + General · D8 después de `mcp-organizar`.

## Fuera de alcance
Festivos por comunidad autónoma, excepciones por ocurrencia, dos avisos por evento, pertenencia implícita al ACL,
sincronización con calendarios externos.

## Criterio de aceptación global
- Un cumpleaños creado por cualquier miembro aparece cada año en Eventos, avisa a todos los del calendario el mismo
  día a las 9:00 y muestra la edad si hay año.
- El calendario «Cumpleaños» de Damian se convierte sin perder eventos, miembros ni títulos, con rollback probado.
- Clientes antiguos (Android `apps/control`, dashboard sin actualizar) siguen funcionando: contract y cross-tenant verdes.

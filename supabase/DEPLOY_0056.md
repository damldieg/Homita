# Despliegue de 0056 en prod (change `calendario-tipos-base`, D-026)

Guía para que el usuario ejecute o autorice cada paso. Nada de esto se ejecuta desde el build ni desde un
agente: cada paso que consulte prod o tenga efecto en prod requiere confirmación explícita aparte. Las
credenciales van en variables de entorno de la terminal del usuario (`$PROD_DB_URL` por el Session pooler,
`$SUPABASE_PROJECT_REF`); nunca se lee `~/.homita/supabase.env` ni se copian a git o al chat.

**El merge a `master` aplica `0056` en prod automáticamente** (D-022): el merge es el despliegue de la BD.
La Edge `api` **sí cambia** (claves nuevas y `GET /calendar/type`) y se despliega **después** de la BD; en un
rollback se revierte **antes** que la BD (la Edge nueva lee `calendar.type/defaults`).

La 0056, en una transacción:

- crea `calendar_type` (catálogo de solo lectura: `general`, `birthday`) con RLS y SELECT para `authenticated`;
- añade `calendar.type` (default `general`, FK) y `calendar.defaults` (`{}`); los calendarios existentes
  quedan en `general` / `{}`;
- añade a `event`: `all_day`, `recurrence`, `recurrence_until`, `notes`, `details`, `alarm` (aviso del evento)
  con sus checks; y `event_user.alarm_off`;
- sustituye (DROP + CREATE con DEFAULT, mismos grants) `create_event`, `update_event`, `set_event_alarm`,
  `create_calendar` y `update_calendar`; reemplaza `get_events`, `get_event_detail`, `get_calendars`,
  `create_home` y `fn_auth_user_created`; añade 9 helpers (`fn_*`, internos salvo `fn_event_alarm_effective`).

**Efecto visible:** ninguno para los datos existentes (sin series, sin defaults, sin `event.alarm`: el aviso
efectivo es exactamente el de antes y `GET /event` devuelve las mismas filas con claves nuevas al final). Los
hogares que se creen a partir del merge nacen con un calendario «Cumpleaños» (D4). Riesgo aceptado R4: los
clientes viejos programan el aviso de un cumpleaños `all_day` a las 00:00 (solo con eventos creados por
clientes nuevos en hogares nuevos).

**Límites y restricciones (revisión de riesgo, D-027):**

- En rango cerrado, `get_events` devuelve como mucho **500 ocurrencias por serie** (las primeras ≥ start; el
  resto se trunca sin error). Rango máximo de la Edge (2001–2286) con 50 series mensuales, medido en local:
  25.000 filas en 3,4–3,8 s y 13,8 MB (sin tope eran 171.124 filas y 25 s), por debajo del `statement_timeout`
  de 8 s de `authenticated`. Con volúmenes de familia (decenas de series) y rangos normales no cambia nada.
- `share: 'home'` nunca da filas `calendar_user` a cuentas de pantalla (`home_member.kind = 'display'` o con
  `home_display`); la selección del marco sigue siendo de `display.manage`.
- `years` solo con `details.year` entero en 1..9999 (si no, null); `details.year` se valida en todos los tipos.
- Solo `end_date` parte del menor de end y `recurrence_until` (series terminadas salen en «Pasados»).
- **Pendiente para la fase 05 (dashboard), D-027 d / R1-05:** el marco pide solo `start_date` (hace 12 meses)
  y recibiría una sola ocurrencia por serie; debe pedir rango cerrado `[monthStart, +N]` antes de que haya
  series en uso. No afecta al despliegue (hoy no hay series).

## P. Despliegue

```sh
# P1 — pre-check SELECT-only (antes del merge)
psql "$PROD_DB_URL" -At -c "select max(version) from supabase_migrations.schema_migrations"   # = 0055
psql "$PROD_DB_URL" -At -c "select to_regclass('public.calendar_type')"                         # vacío
psql "$PROD_DB_URL" -At -c "select p.oid::regprocedure, md5(pg_get_functiondef(p.oid)), p.proowner::regrole
  from pg_proc p where p.pronamespace='public'::regnamespace and p.proname in ('create_event','update_event',
  'set_event_alarm','create_calendar','update_calendar','get_calendars','get_events','get_event_detail',
  'create_home','fn_auth_user_created','fn_apply_event_alarm') order by 1"
# Esperado: exactamente las 11 filas de «Constantes pre-0056» (drift 0) y owner postgres.
# Si algún md5 difiere, NO se mergea: rollback_0056 restauraría los cuerpos del repo, no los de prod.
psql "$PROD_DB_URL" -At -c "select count(*) from calendar"   # anotar (P4: no cambia)

# P2 — volcado (con confirmación)
pg_dump "$PROD_DB_URL" -Fc -f "pre-0056-$(date -u +%Y%m%dT%H%M%S).dump"

# P3 — merge del PR a master (auto-aplica 0056). Solo si el auto-deploy estuviera desactivado:
supabase db push --remote="$SUPABASE_PROJECT_REF" --yes

# P4 — post-check SELECT-only
psql "$PROD_DB_URL" -At -c "select code from calendar_type order by sort"          # general, birthday
psql "$PROD_DB_URL" -At -c "select count(*), count(*) filter (where type <> 'general') from calendar"
#   = count de P1 y 0
psql "$PROD_DB_URL" -At -c "select count(*) from event where recurrence is not null"   # 0
#   md5 de las 11 funciones (misma consulta que P1) = «Constantes 0056»

# P5 — Edge (después de la BD)
supabase functions deploy api --no-verify-jwt --remote="$SUPABASE_PROJECT_REF" --yes
#   mcp y asistente importan los casos de uso de api: su redeploy es opcional (compatibles).

# P6 — humo de solo lectura con la cuenta real: GET /calendar/type (2 tipos), GET /calendar y
#   GET /event?dashboard=true (misma forma y mismo número de filas que antes del deploy).
```

## R. Rollback (orden inverso: primero Edge, después BD)

```sh
# R1 — Edge anterior: worktree temporal en el commit previo al merge y redeploy
git worktree add /tmp/homita-pre0056 <sha-master-previo>
(cd /tmp/homita-pre0056 && supabase functions deploy api --no-verify-jwt --remote="$SUPABASE_PROJECT_REF" --yes)
# R2 — BD. PIERDE recurrencias (las series quedan como eventos sueltos en su ancla), recurrence_until, notas,
#      details, avisos de evento, all_day, alarm_off y calendar.type/defaults. Los «Cumpleaños» de D4 se quedan
#      como calendarios normales. Recuperación solo desde el dump de P2.
psql "$PROD_DB_URL" -v ON_ERROR_STOP=1 -f scripts/supabase/rollback/rollback_0056.sql
# R3 — post-check: md5 de las 11 funciones = «Constantes pre-0056»; to_regclass('public.calendar_type') vacío
# R4 — (decisión aparte del usuario) delete from supabase_migrations.schema_migrations where version = '0056';
# Rollback preferido si solo falla la Edge: R1 y dejar la BD (las RPC nuevas aceptan las llamadas viejas).
```

`rollback_0056.sql` es idempotente, va en una transacción y aborta si hay migraciones posteriores a 0056
registradas (orden LIFO). `rollback_0030.sql` y `rollback_0027.sql` abortan mientras 0056 esté aplicada
(`… 0056 está aplicada; revertir antes 0056`).

## Constantes

md5 de `pg_get_functiondef` medidos en el stack local (PostgreSQL 17 del CI). Una versión menor distinta en
prod podría cambiar el texto regenerado de la cabecera: si P1 difiere, comparar el cuerpo a mano antes de seguir.

Pre-0056 (reset 0001-0055; = `calendar_types_rollback_check.sql` RCT2):

```
create_calendar(text,text,boolean,boolean)                                         d979a40b0716e782cd98c7450ca7231d
create_event(bigint,text,text,integer,jsonb,text)                                  a30acbdeb340d979dc10ae05a80ba64f
create_home(text,text)                                                             b1d6768fa6a88cdd312b65a32b6ad827
fn_apply_event_alarm(bigint,bigint,date,integer,bigint)                            0e89f6b2670fb79b53bc226b74fbd9dd
fn_auth_user_created()                                                             8dc3b7ec02c6c88e16d410ddb59421f1
get_calendars()                                                                    2310d61ec6707943964f749deacdcba9
get_event_detail(bigint)                                                           f451cc2ced52bb2bb241f73d6d5af338
get_events(text,text,boolean,text,boolean,bigint,bigint,text,integer,integer,text,boolean)  2a2acebed2efcb7ec31d9dfac4bb4224
set_event_alarm(bigint,integer,text)                                               843c8ba688a94d41679ee27fec4fc566
update_calendar(bigint,text,text,boolean,boolean)                                  d83144a23238659bdfaa3123b39ba780
update_event(bigint,text,text,integer,jsonb,text,text,boolean)                     75b9b42ff7dc08f1563dc34c1617aa33
```

0056 (reset 0001-0056; = `calendar_types_reapply_check.sql` RACT1):

```
create_calendar(text,text,boolean,boolean,text,text)                               d2225787772cdf272dd29bed2c5dc34a
create_event(bigint,text,text,integer,jsonb,text,boolean,text,text,text,jsonb,integer,boolean)  4fa26944a1c3422f526858b5ffdc84ad
create_home(text,text)                                                             60e6e8e8da7df466981d01427f4124b5
fn_apply_event_alarm(bigint,bigint,date,integer,bigint)                            0e89f6b2670fb79b53bc226b74fbd9dd
fn_auth_user_created()                                                             3f84a363cb6e231a1ecf8934d2465592
get_calendars()                                                                    d32abe447de5e0e167c24dfa42641681
get_event_detail(bigint)                                                           5b9dea05c67d534c35c3fa5d6dc31ff2
get_events(text,text,boolean,text,boolean,bigint,bigint,text,integer,integer,text,boolean)  560426f5417187fd076d3e920c659edd
set_event_alarm(bigint,integer,text,boolean)                                       2d3be23d0c10590855e930b4b6f27584
update_calendar(bigint,text,text,boolean,boolean,jsonb)                            910be8d46ad60b2a3ece8f1b59104723
update_event(bigint,text,text,integer,jsonb,text,text,boolean,boolean,text,text,boolean,text,boolean,jsonb,integer,boolean,boolean)  39cad684814a7675db5a93d561e71f55
```

ACL de todas (pre y post): `{postgres=X,authenticated=X,service_role=X}` salvo `fn_apply_event_alarm` y
`fn_auth_user_created`: `{postgres=X,service_role=X}` (RCT3).

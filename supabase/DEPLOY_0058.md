# Despliegue de 0058 en prod (change `calendario-tipos-catalogo`, fase 06 de tipos de calendario)

Guía para que el usuario ejecute o autorice cada paso. Nada de esto se ejecuta desde el build ni desde
un agente: cada paso que consulte prod o tenga efecto en prod requiere confirmación explícita aparte.
Las credenciales van en variables de entorno de la terminal del usuario (`$PROD_DB_URL` por el Session
pooler, `$SUPABASE_PROJECT_REF`, `$SUPABASE_URL` y el Bearer de la cuenta para el humo); nunca se lee
`~/.homita/supabase.env` ni se copian a git o al chat.

**El merge a `master` aplica `0058` en prod automáticamente** (D-022): el merge es el despliegue de la
BD. La Edge `api` **no cambia** (sin rutas ni claves nuevas: `GET /calendar/type` devuelve el catálogo
que haya); Kito (`asistente`) y el MCP **sí cambian** (la lista de tipos y la ayuda se leen del
catálogo, sin lista fija) y se despliegan **después** de la BD; en un rollback se revierten **antes**
que la BD. Orden de despliegue: BD → Edge (Kito/MCP) → iOS. Inversa tolerante: iOS y la Edge pintan el
fallback `calendar` para un icono desconocido y los tipos ausentes simplemente no se listan; un
`fields` con `number`/`end_date` desconocidos se ignora en clientes viejos.

La 0058, en una transacción, **sin tablas, columnas ni firmas nuevas** (0056/0057 intactas; D-008):

- siembra los 6 tipos nuevos en `calendar_type` (`anniversary`, `health`, `school`, `vacation`,
  `bills`, `pet`; sorts 3..8, `on conflict (code) do nothing`) con defaults, `fields` y etiqueta
  `label` española por campo (insert como `postgres`: `service_role` no escribe el catálogo, 0056);
- `create or replace fn_validate_event_details` (misma firma): cuerpo 0056 + (1) tipo de campo
  `number` (número finito ≥ 0 y ≤ 1e9: importe de Pagos, coste de Vacaciones), (2) `"kind":"pet"` en
  `person` (persona del mismo hogar y `home_member.kind = 'pet'`: Mascota), (3) salto de las entradas
  `type='end_date'` (marcador de fin, no un detail);
- `create or replace fn_render_event_title` (misma firma, pasa a `stable security definer`): placeholder
  nuevo `{clave.name}` → `person.name` del id en `details.clave` ('' si no existe); `{clave}` igual y
  birthday inalterado. Sin EXECUTE para `public`/`anon`/`authenticated`, como el resto de helpers;
- fin obligatorio por tipo: el trigger `trg_event_end_required` (BEFORE INSERT OR UPDATE OF
  `end_date, calendar_id` en `event`) con `fn_event_end_required` lee el marcador
  `{"key":"end_date","type":"end_date","end_required":…}` del `fields` del tipo del calendario y
  lanza `'<Tipo> end_date is required'` (P0001) si exige fin y `end_date` es null. Así NO se
  redefinen `create_event`/`update_event` (13 y 18 args) y el rollback de esta parte es un
  `drop trigger`. El marcador **no lleva `required`**: los lectores de esa clave (`camposRequeridos`
  de Kito/TS, iOS) no lo ven como detalle obligatorio.

`fn_validate_calendar_defaults` no se amplía (lista cerrada): los defaults sembrados solo usan
`recurrence`, `all_day`, `alarm` y `title_template`.

**Efecto visible:** ninguno para los datos existentes (los calendarios existentes siguen en
`general`/`birthday`; el catálogo pasa de 2 a 8 filas). Los eventos de tipos nuevos ya creados siguen
válidos si luego se revierte: `rollback_0058` no los borra, deja su tipo y su lógica.

**Alcance Kito/MCP:** Kito y el MCP listan y crean **calendarios** de los 6 tipos (desde el catálogo).
Crear **eventos** de los tipos nuevos desde Kito queda fuera de alcance: `eventos.ts` no se toca (sin
mapeo de `what/patient/child/destination/pet`); si faltan obligatorios, responde `falta(...)` con los
campos reales (sin el marcador `end_date`) y el usuario crea el evento en la app. El espejo
`{clave.name}` de `renderTitulo` es helper puro opcional (`nombres`), sin llamadores en `eventos.ts`.
Documentado en `functions/mcp/README.md` y en la guía de ayuda.

## P. Despliegue

```sh
# P1 — pre-check SELECT-only (antes del merge)
psql "$PROD_DB_URL" -At -c "select max(version) from supabase_migrations.schema_migrations"   # = 0057
psql "$PROD_DB_URL" -At -c "select code from calendar_type order by sort"                      # general, birthday
psql "$PROD_DB_URL" -At -c "select p.oid::regprocedure, md5(pg_get_functiondef(p.oid))
  from pg_proc p where p.pronamespace='public'::regnamespace
  and p.proname in ('fn_validate_event_details','fn_render_event_title')"                     # anotar (R3)
#   Guardar los dos md5: rollback_0058 restaura los cuerpos 0056 del repo, así que tras revertir
#   tienen que dar exactamente estos valores. Si difieren de una 0056 recién aplicada (stack local),
#   NO se mergea: el rollback pondría los cuerpos del repo, no los de prod (drift, como en 0056).
psql "$PROD_DB_URL" -At -c "select to_regprocedure('public.fn_event_end_required()')"          # vacío
psql "$PROD_DB_URL" -At -c "select tgname from pg_trigger where tgname = 'trg_event_end_required'"   # 0 filas

# P2 — volcado (con confirmación)
pg_dump "$PROD_DB_URL" -Fc -f "pre-0058-$(date -u +%Y%m%dT%H%M%S).dump"

# P3 — merge del PR a master (auto-aplica 0058). Solo si el auto-deploy estuviera desactivado:
supabase db push --remote="$SUPABASE_PROJECT_REF" --yes

# P4 — post-check SELECT-only
psql "$PROD_DB_URL" -At -c "select code from calendar_type order by sort"
#   general, birthday, anniversary, health, school, vacation, bills, pet
psql "$PROD_DB_URL" -At -c "select count(*), count(*) filter (where type in
  ('anniversary','health','school','vacation','bills','pet')) from calendar"   # count de P1 y 0
psql "$PROD_DB_URL" -At -c "select tgname from pg_trigger where tgname = 'trg_event_end_required'"   # 1 fila
psql "$PROD_DB_URL" -At -c "select has_function_privilege('authenticated', 'fn_event_end_required()', 'execute'),
  has_function_privilege('anon', 'fn_validate_event_details(text,bigint,jsonb)', 'execute')"    # f | f

# P5 — Edge: Kito y MCP (después de la BD). La api no cambia (redeploy opcional).
supabase functions deploy asistente --no-verify-jwt --remote="$SUPABASE_PROJECT_REF" --yes
supabase functions deploy mcp --no-verify-jwt --remote="$SUPABASE_PROJECT_REF" --yes

# P6 — humo de solo lectura con la cuenta real: GET /calendar/type (8 tipos en orden por sort).
#   Crear un calendario de un tipo nuevo es decisión aparte del usuario (desde la app o Kito);
#   un evento vacation sin end_date tiene que responder 400 'Vacation end_date is required'.
TOKEN=<bearer-de-la-cuenta>   # token de la sesión de la cuenta, solo en la terminal
curl -sS "$SUPABASE_URL/functions/v1/api/calendar/type" -H "Authorization: Bearer $TOKEN"
```

## R. Rollback (orden inverso: primero Edge/clientes, después BD)

```sh
# R1 — Edge/Kito/MCP anteriores: worktree temporal en el commit previo al merge y redeploy
git worktree add /tmp/homita-pre0058 <sha-master-previo>
(cd /tmp/homita-pre0058 && supabase functions deploy asistente --no-verify-jwt --remote="$SUPABASE_PROJECT_REF" --yes \
  && supabase functions deploy mcp --no-verify-jwt --remote="$SUPABASE_PROJECT_REF" --yes)
#   La api no cambia: no hace falta. Clientes y Edge toleran tipos ausentes (lista más corta).

# R2 — BD. NO pierde datos: borra SOLO los 6 tipos nuevos sin calendarios y, solo si ninguno de los
#      6 queda en uso, quita trg_event_end_required + fn_event_end_required y restaura los cuerpos
#      0056 de fn_validate_event_details y fn_render_event_title. Si algún tipo nuevo sigue con
#      calendarios (eventos creados con 0058), NO toca nada (ni tipos de otros, ni funciones, ni
#      trigger: la validación number/pet y el fin obligatorio siguen haciendo falta) y avisa con
#      NOTICE: estado consistente, sin error; el usuario decide si borra/mueve esos calendarios y
#      vuelve a correrlo. Guarda LIFO: aborta si hay migraciones posteriores a 0058 registradas.
#      SE APLICA ANTES que rollback_0057/0056 (sus guardas abortan con '0058' registrada).
psql "$PROD_DB_URL" -v ON_ERROR_STOP=1 -f scripts/supabase/rollback/rollback_0058.sql
# R3 — post-check SELECT-only: md5 de fn_validate_event_details/fn_render_event_title = los anotados
#      en P1 (cuerpos 0056); to_regprocedure('public.fn_event_end_required()') vacío;
#      select code from calendar_type order by sort → general, birthday.
# R4 — (decisión aparte del usuario) delete from supabase_migrations.schema_migrations where version = '0058';
# Rollback preferido si solo falla Kito/MCP: R1 y dejar la BD (los tipos sin calendarios no molestan).
```

`rollback_0058.sql` es idempotente (una segunda ejecución no falla ni cambia nada), va en una
transacción y hace `notify pgrst, 'reload schema'`. Orden LIFO: `rollback_0058` **antes** que
`rollback_0057` y `rollback_0056` — sus guardas abortan mientras `'0058'` esté registrada; si se
borrase la fila a mano con los objetos de 0058 puestos, `rollback_0056` dejaría `trg_event_end_required`
colgando de una función borrada. La reaplicación de 0058 va **después** de reaplicar 0057 (tabla de
estados de `scripts/supabase/ci.sh`: CAT → RCAT → RACT1 → RACV → RACAT1 → CAT → contract). La fila
`'0058'` de `supabase_migrations.schema_migrations` no la borra el script (R4, aparte).

## Constantes

Sin constantes md5 hardcodeadas: `rollback_0058` copia los cuerpos de 0056 **literalmente** (a columna
0 dentro del `$$…$$`, y `pg_get_functiondef` devuelve `prosrc` verbatim), así el md5 tras revertir es
el de una 0056 recién aplicada. Lo verifica `scripts/supabase/tests/calendar_catalog_rollback_check.sql`
(RCAT3/RCAT4) midiendo los md5 antes y después dentro del propio check, sin constantes fuera de línea;
en prod equivale a comparar la captura de P1 con R3 (drift 0). El catálogo exacto por tipo (defaults y
`fields`) está en `docs/calendario-tipos/catalogo.md` y lo asera
`scripts/supabase/tests/calendar_catalog_check.sql` (CAT1..CAT6) en local y CI.

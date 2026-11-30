# Despliegue de 0057 en prod (change `calendario-tipos-conversion`, fase 02 de tipos de calendario)

Guía para que el usuario ejecute o autorice cada paso. Nada de esto se ejecuta desde el build ni desde
un agente: cada paso que consulte prod o tenga efecto en prod requiere confirmación explícita aparte.
Las credenciales van en variables de entorno de la terminal del usuario (`$PROD_DB_URL` por el Session
pooler, `$SUPABASE_PROJECT_REF`, `$SUPABASE_URL` y el Bearer de la cuenta para el humo); nunca se lee
`~/.homita/supabase.env` ni se copian a git o al chat.

**El merge a `master` aplica `0057` en prod automáticamente** (D-022): el merge es el despliegue de la
BD. La Edge `api` **sí cambia** (rutas nuevas `POST /calendar/convert` y `POST /calendar/convert/revert`)
y se despliega **después** de la BD; en un rollback se revierte **antes** que la BD (la Edge nueva
llama a las RPC de 0057).

La 0057, en una transacción, **sin tocar nada existente** (aditiva: no hay cuerpos que copiar ni md5
que medir, a diferencia de 0056):

- crea `calendar_type_conversion` (copia previa de una conversión: cabecera del calendario + un detalle
  por evento convertido) con RLS activa **sin policies** y revoke a `public`/`anon`/`authenticated`;
- crea los helpers internos `fn_calendar_fold` y `fn_calendar_title_name` (sin EXECUTE para
  `public`/`anon`/`authenticated`);
- crea las RPC `convert_calendar_type(p_calendar_id, p_type, p_dry_run default true)` y
  `revert_calendar_type_conversion(p_calendar_id)` (EXECUTE para `authenticated` y `service_role`).

**Efecto visible:** ninguno para los datos existentes. La tabla de copia nace vacía y solo se llena si
alguien aplica una conversión; sin conversión aplicada no hay nada que revertir y el rollback no pierde
nada. Los avisos (A8): una conversión aplicada no escribe en `event_user`, así que una cuenta sin aviso
propio pasa a heredar el del tipo (0 min, 09:00 en `birthday`).

## P. Despliegue

```sh
# P0 — informe de solo lectura (antes del merge; decide el go/no-go de la conversión real).
# Sustituir <tu-email> por la cuenta elegida (solo en la terminal, nunca en git). El fichero es un
# único SELECT autocontenido (no llama a funciones de 0057): funciona en la BD de prod ANTES de aplicar.
psql "$PROD_DB_URL" -X -v ON_ERROR_STOP=1 -f scripts/supabase/precheck/precheck_0057_cumple.sql
#   Devuelve, por hogar de la cuenta: calendarios «cumple…» y, por evento, título, fechas, el nombre
#   que extraería la conversión y la acción prevista (routine | multi_day | recurring | convert).
#   Guardar la salida para compararla con el humo de P6 (mismos nombres y acciones; lo verifica CV12
#   en CI). No ejecutar nada más contra prod en este paso.

# P1 — pre-check SELECT-only (antes del merge)
psql "$PROD_DB_URL" -At -c "select max(version) from supabase_migrations.schema_migrations"   # = 0056
psql "$PROD_DB_URL" -At -c "select to_regclass('public.calendar_type_conversion')"            # vacío
psql "$PROD_DB_URL" -At -c "select p.oid::regprocedure from pg_proc p where p.pronamespace='public'::regnamespace
  and p.proname in ('convert_calendar_type','revert_calendar_type_conversion','fn_calendar_fold','fn_calendar_title_name')"
#   Esperado: 0 filas (0057 no reemplaza funciones existentes; con 0056 aplicada no hace falta medir
#   md5 de nada). Si max(version) <> 0056, NO se mergea (orden LIFO).

# P2 — volcado (con confirmación)
pg_dump "$PROD_DB_URL" -Fc -f "pre-0057-$(date -u +%Y%m%dT%H%M%S).dump"

# P3 — merge del PR a master (auto-aplica 0057). Solo si el auto-deploy estuviera desactivado:
supabase db push --remote="$SUPABASE_PROJECT_REF" --yes

# P4 — post-check SELECT-only
psql "$PROD_DB_URL" -At -c "select to_regclass('public.calendar_type_conversion')"   # calendar_type_conversion
psql "$PROD_DB_URL" -At -c "select count(*) from calendar_type_conversion"          # 0 (nadie ha convertido)
psql "$PROD_DB_URL" -At -c "select relrowsecurity from pg_class where relname = 'calendar_type_conversion'"   # t
psql "$PROD_DB_URL" -At -c "select count(*) from pg_policies where tablename = 'calendar_type_conversion'"     # 0
psql "$PROD_DB_URL" -At -c "select has_table_privilege('authenticated', 'calendar_type_conversion', 'select'),
  has_table_privilege('anon', 'calendar_type_conversion', 'select')"                # f | f
psql "$PROD_DB_URL" -At -c "select has_function_privilege('authenticated', 'fn_calendar_fold(text)', 'execute'),
  has_function_privilege('authenticated', 'fn_calendar_title_name(text)', 'execute')"   # f | f

# P5 — Edge (después de la BD)
supabase functions deploy api --no-verify-jwt --remote="$SUPABASE_PROJECT_REF" --yes
#   mcp y asistente importan los casos de uso de api: su redeploy es opcional (no usan las rutas nuevas).

# P6 — humo con dry-run (solo lectura; con la cuenta real y un calendar_id de la salida de P0).
#   dry_run true NO escribe nada: sin update en calendar/event/event_user ni filas de copia.
TOKEN=<bearer-de-la-cuenta>   # token de la sesión de la cuenta, solo en la terminal
CAL=<calendar-id-de-P0>
curl -sS -X POST "$SUPABASE_URL/functions/v1/api/calendar/convert" \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d "{\"calendar_id\": $CAL, \"type\": \"birthday\", \"dry_run\": true}"
#   Comparar events (name y action) con las filas de P0 para ese calendario: tienen que coincidir.
#   La conversión REAL es una decisión aparte del usuario, calendario a calendario, tras revisar la
#   vista previa y sus duplicates; hay que mandar "dry_run": false explícito (ausente/null = vista
#   previa). Cada conversión aplicada se puede revertir con POST /calendar/convert/revert mientras
#   no haya deriva (409 "Conversion changed").
```

### Ejemplo de vista previa (salida de `dry_run: true`)

Ejemplo sintético del fixture de CI (ids y títulos del check local, no de prod; fechas con el formato
del contrato):

```json
{"calendar_id": 1, "type": "birthday", "dry_run": true, "conversion_id": null,
 "converted": 5, "skipped": 3,
 "events": [{"id": 10, "title": "Cumpleaños de Ana", "date_at": "2019-03-05 10:00:00",
             "action": "convert", "reason": null, "name": "Ana",
             "new_date_at": "2019-03-05 00:00:00", "recurrence": "yearly"},
            {"id": 11, "title": "Viaje", "date_at": "2020-06-01 08:00:00",
             "action": "skip", "reason": "multi_day", "name": null,
             "new_date_at": null, "recurrence": null}],
 "duplicates": [{"id": 12, "duplicate_of": 10, "name": "Ana", "day": "03-05"}]}
```

`converted`/`skipped` cuentan el plan completo (el ejemplo está recortado): `skip` con su `reason`
(`routine`, `multi_day`, `recurring`) y `convert` con el nombre extraído (`name` null si el título no
aporta y el evento no traía `details.name`). Aplicada, la misma salida salvo `dry_run: false` y
`conversion_id` con el id de la copia.

## R. Rollback (orden inverso: primero Edge, después BD)

```sh
# R1 — revertir ANTES toda conversión aplicada (con la Edge NUEVA todavía desplegada; cada revert es
#      una decisión del owner del calendario, no del despliegue). Listar las conversiones pendientes:
psql "$PROD_DB_URL" -At -c "select calendar_id, count(*) from calendar_type_conversion
  where conversion_id is null group by 1 order by 1"
#      Y revertir cada una (restaura calendario y eventos byte a byte y borra la copia; con deriva
#      responde 409 "Conversion changed" y no escribe nada):
curl -sS -X POST "$SUPABASE_URL/functions/v1/api/calendar/convert/revert" \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"calendar_id": <id>}'
#      Al terminar: select count(*) from calendar_type_conversion  →  0

# R2 — Edge anterior: worktree temporal en el commit previo al merge y redeploy
git worktree add /tmp/homita-pre0057 <sha-master-previo>
(cd /tmp/homita-pre0057 && supabase functions deploy api --no-verify-jwt --remote="$SUPABASE_PROJECT_REF" --yes)

# R3 — BD. PIERDE las copias previas: las conversiones aplicadas que queden sin revertir dejan de
#      poder revertirse (los eventos convertidos siguen siendo válidos bajo 0056; recuperación solo
#      desde el dump de P2). Aborta si queda alguna conversión (guarda de copias) o si hay migraciones
#      posteriores registradas (guarda LIFO); el force SOLO con decisión explícita del usuario:
#        set homita.rollback_0057_force = 'on';  (misma sesión, antes del -f)
psql "$PROD_DB_URL" -v ON_ERROR_STOP=1 -f scripts/supabase/rollback/rollback_0057.sql
# R4 — (decisión aparte del usuario) delete from supabase_migrations.schema_migrations where version = '0057';
# Rollback preferido si solo falla la Edge: R1 no hace falta (nada aplicado) → R2 y dejar la BD
# (las RPC de 0057 quedan sin ruta que las llame; nadie más las alcanza).
```

`rollback_0057.sql` es idempotente, va en una transacción y borra SOLO los objetos de 0057 (tabla,
dos RPC, dos helpers): 0057 no reemplaza nada, así que no hay cuerpos que restaurar ni md5 que medir.
Orden LIFO: `rollback_0057` **antes** que `rollback_0056` — la guarda de `rollback_0056` aborta
mientras `'0057'` esté registrada («hay migraciones posteriores…»). La fila `'0057'` de
`supabase_migrations.schema_migrations` no la borra el script (R4, aparte).

## Constantes

Sin constantes md5: 0057 no reemplaza ninguna función existente (aditiva pura), así que no hay cuerpos
pre/post que comparar. Las verificaciones de esquema de P4 (tabla, RLS sin policies, revokes y ACL de
las 4 funciones nuevas) equivalen a las «Constantes» de DEPLOY_0056 y están cubiertas por
`calendar_conversion_check.sql` (CV1/CV1b) en CI.

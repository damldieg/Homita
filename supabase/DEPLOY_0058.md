# Despliegue de 0058 en prod (change `dashboard-seleccion-inicial`)

Guía para que el usuario ejecute o autorice cada paso. Nada se ejecuta desde un agente; las credenciales van en la
terminal del usuario (`$PROD_DB_URL`), nunca en git ni en el chat.

**El merge a `master` aplica `0058` en prod automáticamente** (D-022). La Edge `api` **no cambia**. El APK del
dashboard (aviso «Elígelos en Homita») es independiente y puede ir antes o después.

La 0058, aditiva e idempotente:

- crea `fn_display_seed_selection(bigint)` (EXECUTE solo `service_role`);
- redefine `fn_display_link_complete` (cuerpo de 0055 + la llamada a la selección inicial);
- **backfill:** cada pantalla activa **sin ningún** calendario ni lista recibe los que quien la vinculó tiene con
  `dashboard = true` en ese hogar y puede editar. Las que ya tienen algo elegido no cambian.

## P. Despliegue

```sh
# P1 — pre-check SELECT-only: qué pantallas recibirán selección con el backfill
psql "$PROD_DB_URL" -At -c "select max(version) from supabase_migrations.schema_migrations"   # = 0057
psql "$PROD_DB_URL" -At -c "select d.id, d.name from home_display d where d.revoked_at is null
  and not exists (select 1 from home_display_calendar where display_id = d.id)
  and not exists (select 1 from home_display_task_list where display_id = d.id)"

# P2 — volcado (con confirmación)
pg_dump "$PROD_DB_URL" -Fc -f "pre-0058-$(date -u +%Y%m%dT%H%M%S).dump"

# P3 — merge del PR a master (auto-aplica 0058)

# P4 — post-check SELECT-only
psql "$PROD_DB_URL" -At -c "select to_regprocedure('public.fn_display_seed_selection(bigint)')"   # no vacío
psql "$PROD_DB_URL" -At -c "select d.id, (select count(*) from home_display_calendar where display_id = d.id),
  (select count(*) from home_display_task_list where display_id = d.id) from home_display d where d.revoked_at is null"
```

El marco relee su configuración cada 5 minutos y descarga el contenido al hacerlo: no hace falta tocarlo.

## R. Rollback

```sh
psql "$PROD_DB_URL" -X -v ON_ERROR_STOP=1 -f scripts/supabase/rollback/rollback_0058_pantalla_seleccion_inicial.sql
```

Vuelve a `fn_display_link_complete` de 0055 y borra `fn_display_seed_selection`. La selección que 0058 dio se
conserva (es válida y se cambia desde Homita → Hogar → Pantallas). Va **antes** que `rollback_0055` (LIFO).

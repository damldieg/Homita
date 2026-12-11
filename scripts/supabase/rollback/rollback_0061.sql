-- rollback_0061.sql — Revierte 0061_compra_menu_arreglos.sql (change compra-menu-arreglos).
-- Se aplica ANTES de rollback_0059 (orden LIFO; guarda abajo). Restaura los cuerpos de 0045/0059 (copiados con
-- pg_get_functiondef de una BD con 0001–0060), las firmas viejas de upsert_meal_plan_items (7 argumentos) y
-- update_shopping_item_qty (3), el índice único (plan_id, agg_key) y la lista de unidades de 0045; quita las columnas
-- nuevas (shopping_item.optional/pantry/extra_qty, meal_plan.shopping_on, food.purchase_*) y regenerate_meal_shopping.
--
-- Datos: los artículos del menú pendientes y visibles se borran (los recrea la sincronización de 0045 al aceptar o
-- editar el menú); los comprados, «ya lo tengo», quitados y manuales se quedan (los de unidad de compra pasan a 'ud').
-- Las casillas con servings nulo se quedan así (0045 las calcula por comensales). Los alimentos Lacón y Tocino y los
-- enlaces de ingredientes se quedan (son datos válidos para 0045).
--
-- Idempotente. supabase_migrations.schema_migrations: la fila '0061' no se borra aquí.
-- Comando (NO ejecutar en prod sin plan; primero la Edge anterior, luego la BD):
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f scripts/supabase/rollback/rollback_0061.sql

begin;

do $$
begin
    if exists (select 1 from supabase_migrations.schema_migrations where version > '0061') then
        raise exception 'rollback_0061: hay migraciones posteriores a 0061 aplicadas; revertirlas antes (orden LIFO)';
    end if;
exception when undefined_table then
    null;  -- sin esquema supabase_migrations (BD local sin CLI)
end $$;

drop function if exists regenerate_meal_shopping(boolean, boolean);
drop function if exists upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean, boolean);
drop function if exists update_shopping_item_qty(bigint, numeric, text, text);
drop function if exists fn_meal_shopping_calc(bigint);

-- Datos de la Compra que 0045 no entiende
delete from shopping_item s where s.origin = 'menu' and s.state = 'pending' and not s.cleared;
update shopping_item s set unit = 'ud' where s.unit in ('bote', 'cabeza', 'manojo', 'paquete');
-- (plan_id, agg_key) único otra vez entre los de menú: se ocultan los repetidos más nuevos
delete from shopping_item s where s.origin = 'menu' and exists (
    select 1 from shopping_item o where o.origin = 'menu' and o.plan_id = s.plan_id and o.agg_key = s.agg_key and o.id < s.id);
drop index if exists shopping_item_home_agg_uq;
create unique index if not exists shopping_item_plan_agg_uq on shopping_item (plan_id, agg_key) where origin = 'menu';
alter table shopping_item drop constraint if exists shopping_item_unit_check;
alter table shopping_item add constraint shopping_item_unit_check
    check (unit in ('g', 'kg', 'ml', 'l', 'ud', 'cda', 'cdta', 'pizca'));

CREATE OR REPLACE FUNCTION public.fn_meal_recipe_set_ingredients(p_home bigint, p_recipe bigint, p_ing jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_e jsonb;
    v_pos integer := 0;
    v_food bigint;
    v_fname text;
    v_label text;
    v_qty numeric;
    v_unit text;
    v_opt boolean;
begin
    if p_ing is null or jsonb_typeof(p_ing) <> 'array' or jsonb_array_length(p_ing) > 60 then
        raise exception 'Invalid recipe' using errcode = 'P0001';
    end if;
    delete from recipe_ingredient where recipe_id = p_recipe;
    for v_e in select e from jsonb_array_elements(p_ing) e loop
        if jsonb_typeof(v_e) <> 'object' then
            raise exception 'Invalid recipe' using errcode = 'P0001';
        end if;
        v_food := null;
        v_fname := null;
        if coalesce(jsonb_typeof(v_e->'food_id'), 'null') not in ('null', 'number') then
            raise exception 'Invalid recipe' using errcode = 'P0001';
        end if;
        if jsonb_typeof(v_e->'food_id') = 'number' then
            if (v_e->>'food_id') !~ '^[0-9]{1,18}$' then
                raise exception 'Invalid recipe' using errcode = 'P0001';
            end if;
            -- alimento del catálogo común o del propio hogar; cualquier otro, misma respuesta
            select f.id, f.name into v_food, v_fname from food f
            where f.id = (v_e->>'food_id')::bigint and (f.home_id is null or f.home_id = p_home);
            if v_food is null then
                raise exception 'Invalid recipe' using errcode = 'P0001';
            end if;
        end if;
        if coalesce(jsonb_typeof(v_e->'label'), 'null') not in ('null', 'string')
           or coalesce(jsonb_typeof(v_e->'unit'), 'null') not in ('null', 'string')
           or coalesce(jsonb_typeof(v_e->'quantity'), 'null') not in ('null', 'number')
           or coalesce(jsonb_typeof(v_e->'optional'), 'null') not in ('null', 'boolean') then
            raise exception 'Invalid recipe' using errcode = 'P0001';
        end if;
        v_label := coalesce(nullif(btrim(v_e->>'label'), ''), v_fname);
        v_qty := (v_e->>'quantity')::numeric;
        v_unit := coalesce(v_e->>'unit', 'ud');
        v_opt := coalesce((v_e->>'optional')::boolean, false);
        insert into recipe_ingredient (recipe_id, home_id, position, food_id, label, quantity, unit, optional)
        values (p_recipe, p_home, v_pos, v_food, v_label, v_qty, v_unit, v_opt);
        v_pos := v_pos + 1;
    end loop;
end $function$

;

CREATE OR REPLACE FUNCTION public.fn_meal_pantry_basic_names()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
AS $function$
    select array['sal', 'aceite', 'azucar', 'pimienta', 'agua']::text[]
$function$

;

CREATE OR REPLACE FUNCTION public.fn_meal_shopping_calc(p_plan_id bigint)
 RETURNS TABLE(agg_key text, label text, food_id bigint, quantity numeric, unit text, section text, sources jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    with lines as (
        select i.id as plan_item_id, r.id as recipe_id, r.name as recipe_name, ri.food_id, ri.label,
               f.name as food_name, f.section, f.grams_per_unit, ri.unit,
               coalesce(f.name_norm, fn_meal_norm(ri.label)) as nn,
               ri.quantity * coalesce(nullif((select count(*) from meal_plan_item_member m where m.item_id = i.id), 0),
                                      i.servings, r.servings) / r.servings as q
        from meal_plan_item i
        join recipe r on r.id = i.recipe_id
        join recipe_ingredient ri on ri.recipe_id = r.id
        left join food f on f.id = ri.food_id
        where i.plan_id = p_plan_id and i.kind = 'recipe'
          and not ri.optional and ri.unit <> 'al gusto' and ri.quantity > 0
    ), keyed as (
        select l.*, coalesce(l.food_id::text, 'n:' || l.nn) as k0,
               case l.unit when 'g' then 'g' when 'kg' then 'g' when 'ml' then 'ml' when 'l' then 'ml'
                    when 'ud' then 'ud' else 'u:' || l.unit end as fam0
        from lines l
        where not exists (select 1 from unnest(fn_meal_pantry_basic_names()) b
                          where l.nn = b or l.nn like b || ' %')
    ), based as (
        select k.*, bool_or(k.fam0 = 'g') over (partition by k.k0) as has_g
        from keyed k
    ), conv as (
        select b.*,
               case when b.fam0 = 'ud' and b.grams_per_unit is not null and b.has_g then 'g' else b.fam0 end as fam,
               case b.unit when 'kg' then b.q * 1000 when 'l' then b.q * 1000
                    when 'ud' then case when b.grams_per_unit is not null and b.has_g then b.q * b.grams_per_unit else b.q end
                    else b.q end as base
        from based b
    ), per_item as (
        select c.k0 || '|' || c.fam as key, c.fam, c.plan_item_id, c.recipe_id, c.recipe_name,
               sum(c.base) as base, min(case c.fam when 'g' then 'g' when 'ml' then 'ml' when 'ud' then 'ud'
                                             else substr(c.fam, 3) end) as base_unit
        from conv c
        group by c.k0, c.fam, c.plan_item_id, c.recipe_id, c.recipe_name
    ), agg as (
        select c.k0 || '|' || c.fam as key, c.fam, max(c.food_id) as food_id,
               coalesce(max(c.food_name), min(c.label)) as label, coalesce(max(c.section), 'otros') as section,
               sum(c.base) as total
        from conv c
        group by c.k0, c.fam
    )
    select a.key, a.label, a.food_id, rd.quantity, rd.unit, a.section,
           (select jsonb_agg(jsonb_build_object('plan_item_id', p.plan_item_id, 'recipe_id', p.recipe_id,
                                                'name', p.recipe_name, 'qty', round(p.base, 2),
                                                'unit', p.base_unit) order by p.plan_item_id)
            from per_item p where p.key = a.key) as sources
    from agg a, lateral fn_meal_shopping_round(a.total, a.fam) rd
    order by a.section, a.label, a.key
$function$

;

CREATE OR REPLACE FUNCTION public.preview_meal_shopping(p_plan_id bigint)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_home bigint;
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.view');
    if p_plan_id is null or not exists (select 1 from meal_plan p where p.id = p_plan_id and p.home_id = v_home) then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    return json_build_object('plan_id', p_plan_id, 'items', (
        select coalesce(json_agg(json_build_object('agg_key', c.agg_key, 'label', c.label, 'food_id', c.food_id,
                   'quantity', c.quantity, 'unit', c.unit, 'section', c.section, 'sources', c.sources)
               order by c.section, c.label, c.agg_key), '[]'::json)
        from fn_meal_shopping_calc(p_plan_id) c));
end $function$

;

CREATE OR REPLACE FUNCTION public.fn_meal_shopping_sync(p_home bigint, p_plan bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_add integer;
    v_upd integer;
    v_del integer;
begin
    update shopping_item s set quantity = c.quantity, unit = c.unit, label = c.label, section = c.section,
        food_id = c.food_id, sources = c.sources, updated_at = (now() at time zone 'UTC')
    from fn_meal_shopping_calc(p_plan) c
    where s.plan_id = p_plan and s.home_id = p_home and s.origin = 'menu' and s.agg_key = c.agg_key
      and s.state = 'pending' and not s.qty_overridden
      and (s.quantity is distinct from c.quantity or s.unit <> c.unit);
    get diagnostics v_upd = row_count;
    -- solo metadatos («para qué plato»): no cuenta como cambio ni sube la revisión
    update shopping_item s set sources = c.sources
    from fn_meal_shopping_calc(p_plan) c
    where s.plan_id = p_plan and s.home_id = p_home and s.origin = 'menu' and s.agg_key = c.agg_key
      and s.state = 'pending' and not s.qty_overridden and s.sources is distinct from c.sources;
    delete from shopping_item s
    where s.plan_id = p_plan and s.home_id = p_home and s.origin = 'menu' and s.state = 'pending'
      and not exists (select 1 from fn_meal_shopping_calc(p_plan) c where c.agg_key = s.agg_key);
    get diagnostics v_del = row_count;
    insert into shopping_item (home_id, label, food_id, quantity, unit, section, origin, plan_id, agg_key,
                               sources, created_by)
    select p_home, c.label, c.food_id, c.quantity, c.unit, c.section, 'menu', p_plan, c.agg_key, c.sources,
           fn_my_user_id()
    from fn_meal_shopping_calc(p_plan) c
    on conflict (plan_id, agg_key) where origin = 'menu' do nothing;
    get diagnostics v_add = row_count;
    if v_add + v_upd + v_del > 0 then
        update meal_plan p set shopping_revision = p.shopping_revision + 1 where p.id = p_plan;
        insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
        values (p_home, fn_my_user_id(), 'shopping.sync', 'meal_plan', p_plan,
                jsonb_build_object('added', v_add, 'updated', v_upd, 'removed', v_del));
    end if;
    return jsonb_build_object('added', v_add, 'updated', v_upd, 'removed', v_del);
end $function$

;

CREATE OR REPLACE FUNCTION public.sync_meal_shopping(p_plan_id bigint, p_client_request_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_me bigint := fn_my_user_id();
    v_home bigint;
    v_plan meal_plan%rowtype;
    v_kind text;
    v_rid bigint;
    v_res jsonb;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.shopping.edit');
    perform fn_home_write_lock(v_home);
    if p_client_request_id is not null then
        perform pg_advisory_xact_lock(hashtextextended('client_request:' || v_me || ':' || p_client_request_id::text, 0));
        select cr.kind, cr.resource_id, cr.result into v_kind, v_rid, v_res from client_request cr
        where cr.app_user_id = v_me and cr.client_request_id = p_client_request_id;
        if found then
            if v_kind <> 'meal_shopping_sync' or v_rid <> p_plan_id then
                raise exception 'Invalid client_request_id' using errcode = 'P0001';
            end if;
            return coalesce(v_res, jsonb_build_object('added', 0, 'updated', 0, 'removed', 0))::json;
        end if;
    end if;
    select * into v_plan from meal_plan p where p.id = p_plan_id and p.home_id = v_home for update;
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    if v_plan.status = 'archived' then
        raise exception 'Invalid meal plan' using errcode = 'P0001';
    end if;
    if v_plan.status = 'draft' and not exists (
            select 1 from shopping_item s where s.plan_id = v_plan.id and s.origin = 'menu') then
        v_res := jsonb_build_object('added', 0, 'updated', 0, 'removed', 0);
    else
        v_res := fn_meal_shopping_sync(v_home, v_plan.id);
    end if;
    if p_client_request_id is not null then
        insert into client_request (app_user_id, client_request_id, kind, resource_id, result)
        values (v_me, p_client_request_id, 'meal_shopping_sync', p_plan_id, v_res);
    end if;
    return v_res::json;
end $function$

;

CREATE OR REPLACE FUNCTION public.upsert_meal_plan_items(p_week_start date, p_expected_revision integer, p_items jsonb DEFAULT NULL::jsonb, p_delete_ids bigint[] DEFAULT NULL::bigint[], p_client_request_id uuid DEFAULT NULL::uuid, p_origin text DEFAULT 'user'::text, p_edit_accepted boolean DEFAULT false)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_me bigint := fn_my_user_id();
    v_home bigint;
    v_crk text;
    v_crid bigint;
    v_state text;
    v_has_state boolean;
    v_plan meal_plan%rowtype;
    v_e jsonb;
    v_item bigint;
    v_old meal_plan_item%rowtype;
    v_day date;
    v_slot text;
    v_kind text;
    v_pos integer;
    v_recipe bigint;
    v_title text;
    v_serv integer;
    v_cook bigint;
    v_rname text;
    v_rserv integer;
    v_members bigint[];
    v_m jsonb;
    v_n integer := 0;
    v_del integer := 0;
    v_keys text[] := array['id', 'day', 'slot', 'position', 'kind', 'recipe_id', 'title', 'servings',
        'cook_member_id', 'members', 'state'];
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.plan.manage');
    if p_week_start is null or p_expected_revision is null or p_expected_revision < 0
       or (p_items is not null and (jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 200))
       or coalesce(cardinality(p_delete_ids), 0) > 200
       or p_origin is null or p_origin <> all (array['user', 'kito']) then
        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'bad_request';
    end if;
    perform fn_home_write_lock(v_home);
    perform fn_meal_profile_ensure(v_home);
    if extract(isodow from p_week_start)::integer <> (select p.week_start_day from meal_profile p where p.home_id = v_home) then
        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'week_start_day';
    end if;
    -- 0048: reintento idempotente (misma clave del mismo usuario): devuelve el plan tal como está, sin aplicar
    -- otra vez los cambios ni exigir la revisión de entonces.
    if p_client_request_id is not null then
        perform pg_advisory_xact_lock(hashtextextended('client_request:' || v_me || ':' || p_client_request_id::text, 0));
        select cr.kind, cr.resource_id into v_crk, v_crid from client_request cr
        where cr.app_user_id = v_me and cr.client_request_id = p_client_request_id;
        if found then
            if v_crk <> 'meal_plan' then
                raise exception 'Invalid client_request_id' using errcode = 'P0001';
            end if;
            if not exists (select 1 from meal_plan p where p.id = v_crid and p.home_id = v_home) then
                raise exception 'Not Found' using errcode = 'P0002';
            end if;
            return fn_meal_plan_json(v_crid);
        end if;
    end if;
    select * into v_plan from meal_plan p
    where p.home_id = v_home and p.week_start = p_week_start and p.status <> 'archived' for update;
    if not found then
        if p_expected_revision <> 0 then
            raise exception 'Stale meal plan revision' using errcode = 'P0001';
        end if;
        begin
            insert into meal_plan (home_id, week_start, revision, origin) values (v_home, p_week_start, 0, p_origin)
            returning * into v_plan;
        exception when unique_violation then
            raise exception 'Stale meal plan revision' using errcode = 'P0001';
        end;
    elsif v_plan.revision <> p_expected_revision then
        raise exception 'Stale meal plan revision' using errcode = 'P0001';
    end if;
    -- 0048: Kito no edita un menú aceptado (la persona lo cambia en la app, que lo devuelve a borrador).
    -- 0059: salvo con p_edit_accepted, que el MCP solo envía cuando la persona lo pide de forma expresa.
    if p_origin = 'kito' and v_plan.status = 'accepted' and not coalesce(p_edit_accepted, false) then
        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'plan_accepted';
    end if;

    begin
        if p_delete_ids is not null then
            -- 0048: Kito no borra casillas bloqueadas.
            if p_origin = 'kito' and exists (select 1 from meal_plan_item i
                    where i.plan_id = v_plan.id and i.id = any (p_delete_ids) and i.state = 'locked') then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_locked';
            end if;
            delete from meal_plan_item where plan_id = v_plan.id and id = any (p_delete_ids);
            get diagnostics v_del = row_count;
        end if;
        for v_e in select e from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) e loop
            if jsonb_typeof(v_e) <> 'object' or exists (select 1 from jsonb_object_keys(v_e) k where k <> all (v_keys))
               or coalesce(jsonb_typeof(v_e->'day'), '') <> 'string'
               or coalesce(jsonb_typeof(v_e->'slot'), '') <> 'string'
               or coalesce(jsonb_typeof(v_e->'kind'), '') <> 'string'
               or coalesce(jsonb_typeof(v_e->'position'), 'number') <> 'number'
               or coalesce(jsonb_typeof(v_e->'recipe_id'), 'null') not in ('null', 'number')
               or coalesce(jsonb_typeof(v_e->'title'), 'null') not in ('null', 'string')
               or coalesce(jsonb_typeof(v_e->'servings'), 'null') not in ('null', 'number')
               or coalesce(jsonb_typeof(v_e->'cook_member_id'), 'null') not in ('null', 'number')
               or coalesce(jsonb_typeof(v_e->'id'), 'number') <> 'number'
               or coalesce(jsonb_typeof(v_e->'state'), 'null') not in ('null', 'string')
               or (v_e ? 'members' and jsonb_typeof(v_e->'members') <> 'array') then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_shape:' || (v_n + 1);
            end if;
            v_day := (v_e->>'day')::date;
            v_slot := v_e->>'slot';
            v_kind := v_e->>'kind';
            v_pos := coalesce((v_e->>'position')::integer, 0);
            v_recipe := (v_e->>'recipe_id')::bigint;
            v_title := btrim(coalesce(v_e->>'title', ''));
            v_serv := (v_e->>'servings')::integer;
            v_cook := (v_e->>'cook_member_id')::bigint;
            v_has_state := v_e ? 'state';
            v_state := v_e->>'state';
            -- 0048: estado de casilla rejected | locked (null = normal); Kito no puede bloquear.
            if v_state is not null and (v_state <> all (array['rejected', 'locked'])
                    or (p_origin = 'kito' and v_state = 'locked')) then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_state:' || (v_n + 1);
            end if;
            if v_day < p_week_start or v_day > p_week_start + 6 then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_day:' || (v_n + 1);
            end if;
            if v_kind <> all (array['recipe', 'free_text', 'leftovers', 'eat_out']) then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_kind:' || (v_n + 1);
            end if;
            -- casilla existente del propio plan (otra o de otro hogar: misma respuesta)
            v_item := null;
            if v_e ? 'id' then
                select * into v_old from meal_plan_item i
                where i.id = (v_e->>'id')::bigint and i.plan_id = v_plan.id;
                if not found then
                    raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_not_found:' || (v_n + 1);
                end if;
                v_item := v_old.id;
                -- 0048: la reproposición de Kito no toca una casilla bloqueada.
                if p_origin = 'kito' and v_old.state = 'locked' then
                    raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_locked:' || (v_n + 1);
                end if;
            end if;
            if v_kind = 'recipe' then
                if v_recipe is not null then
                    -- 0059: una receta común (precargada) se copia al hogar y la casilla usa la copia
                    v_recipe := coalesce(fn_meal_recipe_for_home(v_home, v_recipe, v_me), v_recipe);
                    select r.name, r.servings into v_rname, v_rserv from recipe r
                    where r.id = v_recipe and r.home_id = v_home;
                    if not found then
                        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'recipe_not_found:' || (v_n + 1);
                    end if;
                    v_title := v_rname;
                    v_serv := coalesce(v_serv, v_rserv);
                elsif v_item is not null and v_old.kind = 'recipe' and v_old.recipe_id is null then
                    -- receta borrada: la casilla conserva su título
                    v_title := coalesce(nullif(v_title, ''), v_old.title);
                else
                    raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'recipe_required:' || (v_n + 1);
                end if;
            elsif v_recipe is not null then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'recipe_not_allowed:' || (v_n + 1);
            elsif v_kind = 'free_text' and v_title = '' then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'title_required:' || (v_n + 1);
            end if;
            if v_cook is not null and not exists (
                    select 1 from home_member hm where hm.id = v_cook and hm.home_id = v_home and hm.kind <> 'pet') then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'cook_not_member:' || (v_n + 1);
            end if;
            -- comensales
            v_members := null;
            if v_e ? 'members' then
                v_members := array[]::bigint[];
                for v_m in select m from jsonb_array_elements(v_e->'members') m loop
                    if jsonb_typeof(v_m) <> 'number' or (v_m #>> '{}') !~ '^[0-9]{1,18}$' then
                        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'member_shape:' || (v_n + 1);
                    end if;
                    v_members := v_members || (v_m #>> '{}')::bigint;
                end loop;
                if exists (select 1 from unnest(v_members) x
                           where not exists (select 1 from home_member hm
                                             where hm.id = x and hm.home_id = v_home and hm.kind <> 'pet')) then
                    raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'member_not_in_home:' || (v_n + 1);
                end if;
            elsif v_item is null then
                select coalesce(array_agg(pm.home_member_id order by pm.home_member_id), array[]::bigint[])
                into v_members from meal_profile_member pm
                where pm.home_id = v_home
                  and not exists (select 1 from meal_schedule s
                                  where s.home_member_id = pm.home_member_id
                                    and s.weekday = extract(isodow from v_day)::integer
                                    and s.slot = v_slot and s.status <> 'home');
            end if;
            if v_item is null then
                insert into meal_plan_item (plan_id, home_id, day, slot, position, kind, recipe_id, title, servings, cook_member_id, state)
                values (v_plan.id, v_home, v_day, v_slot, v_pos, v_kind, v_recipe, v_title, v_serv, v_cook, v_state)
                returning id into v_item;
            else
                update meal_plan_item i set day = v_day, slot = v_slot, position = v_pos, kind = v_kind,
                    recipe_id = v_recipe, title = v_title, servings = v_serv, cook_member_id = v_cook,
                    state = case when v_has_state then v_state else i.state end
                where i.id = v_item;
            end if;
            if v_members is not null then
                delete from meal_plan_item_member where item_id = v_item;
                insert into meal_plan_item_member (item_id, home_id, member_id)
                select v_item, v_home, x from (select distinct unnest(v_members) as x) d;
            end if;
            v_n := v_n + 1;
        end loop;
        -- la unicidad (plan, día, franja, posición) se difiere para permitir intercambios dentro de la llamada
        set constraints meal_plan_item_pos_uq immediate;
        set constraints meal_plan_item_pos_uq deferred;
    exception when check_violation or not_null_violation or unique_violation or foreign_key_violation
        or invalid_text_representation or numeric_value_out_of_range or invalid_parameter_value
        or datatype_mismatch or invalid_datetime_format or datetime_field_overflow then
        -- 0059: el detalle dice qué falló (la unicidad diferida se comprueba al final, sin número de casilla)
        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = case
            when sqlstate = '23505' then 'slot_taken'
            when sqlstate in ('22007', '22008') then 'item_day:' || (v_n + 1)
            else 'item_value:' || (v_n + 1) end;
    end;

    update meal_plan p set status = 'draft', accepted_at = null, accepted_by = null,
        revision = p.revision + 1, updated_at = (now() at time zone 'UTC')
    where p.id = v_plan.id;
    insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
    values (v_home, v_me, 'meal.plan.update', 'meal_plan', v_plan.id,
            jsonb_build_object('week_start', p_week_start, 'items', v_n, 'deleted', v_del, 'origin', p_origin,
                               'edit_accepted', v_plan.status = 'accepted'));
    -- 0045 (decisión 3): si el plan estaba aceptado antes de la edición, la compra refleja el último menú
    -- aunque el plan vuelva a draft; un plan que no estaba aceptado no genera compra.
    if v_plan.status = 'accepted' or (v_plan.status = 'draft' and exists (
            select 1 from shopping_item s where s.plan_id = v_plan.id and s.origin = 'menu')) then
        perform fn_meal_shopping_sync(v_home, v_plan.id);
    end if;
    if p_client_request_id is not null then
        insert into client_request (app_user_id, client_request_id, kind, resource_id)
        values (v_me, p_client_request_id, 'meal_plan', v_plan.id);
    end if;
    return fn_meal_plan_json(v_plan.id);
end $function$

;

CREATE OR REPLACE FUNCTION public.fn_shopping_item_json(p_id bigint)
 RETURNS json
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    select json_build_object('id', s.id, 'label', s.label, 'food_id', s.food_id, 'quantity', s.quantity,
        'unit', s.unit, 'section', s.section, 'origin', s.origin, 'plan_id', s.plan_id, 'sources', s.sources,
        'qty_overridden', s.qty_overridden, 'state', s.state, 'checked_at', s.checked_at,
        'checked_by', s.checked_by, 'created_at', s.created_at, 'updated_at', s.updated_at)
    from shopping_item s where s.id = p_id
$function$

;

CREATE OR REPLACE FUNCTION public.create_shopping_item(p_label text, p_quantity numeric DEFAULT NULL::numeric, p_unit text DEFAULT NULL::text, p_section text DEFAULT NULL::text, p_food_id bigint DEFAULT NULL::bigint, p_client_request_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_me bigint := fn_my_user_id();
    v_home bigint;
    v_id bigint;
    v_kind text;
    v_fname text;
    v_fsec text;
    v_label text;
    v_unit text := coalesce(p_unit, 'ud');
    v_section text;
    v_json json;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.shopping.edit');
    perform fn_home_write_lock(v_home);
    if p_client_request_id is not null then
        perform pg_advisory_xact_lock(hashtextextended('client_request:' || v_me || ':' || p_client_request_id::text, 0));
        select cr.kind, cr.resource_id into v_kind, v_id from client_request cr
        where cr.app_user_id = v_me and cr.client_request_id = p_client_request_id;
        if found then
            if v_kind <> 'shopping_item' then
                raise exception 'Invalid client_request_id' using errcode = 'P0001';
            end if;
            if exists (select 1 from shopping_item s where s.id = v_id and s.home_id = v_home) then
                v_json := fn_shopping_item_json(v_id);
            end if;
            if v_json is null then
                raise exception 'Not Found' using errcode = 'P0002';
            end if;
            return v_json;
        end if;
    end if;
    if p_food_id is not null then
        select f.name, f.section into v_fname, v_fsec from food f
        where f.id = p_food_id and (f.home_id is null or f.home_id = v_home);
        if not found then
            raise exception 'Invalid shopping item' using errcode = 'P0001';
        end if;
    end if;
    v_label := coalesce(nullif(btrim(p_label), ''), v_fname);
    v_section := coalesce(p_section, v_fsec, 'otros');
    if v_label is null or char_length(v_label) > 120
       or v_unit <> all (array['g', 'kg', 'ml', 'l', 'ud', 'cda', 'cdta', 'pizca'])
       or v_section <> all (array['verdura', 'fruta', 'carne', 'embutido', 'pescado', 'marisco', 'lacteos', 'huevos',
           'legumbres', 'cereales', 'panaderia', 'despensa', 'aceites', 'especias', 'bebidas', 'congelados', 'otros'])
       or (p_quantity is not null and (p_quantity < 0 or p_quantity >= 10000000000)) then
        raise exception 'Invalid shopping item' using errcode = 'P0001';
    end if;
    insert into shopping_item (home_id, label, food_id, quantity, unit, section, origin, created_by)
    values (v_home, v_label, p_food_id, p_quantity, v_unit, v_section, 'manual', v_me)
    returning id into v_id;
    if p_client_request_id is not null then
        insert into client_request (app_user_id, client_request_id, kind, resource_id)
        values (v_me, p_client_request_id, 'shopping_item', v_id);
    end if;
    insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
    values (v_home, v_me, 'shopping.item.create', 'shopping_item', v_id, jsonb_build_object('label', v_label));
    return fn_shopping_item_json(v_id);
end $function$

;

CREATE OR REPLACE FUNCTION public.update_shopping_item_qty(p_item_id bigint, p_quantity numeric, p_unit text DEFAULT NULL::text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_home bigint;
    v_item shopping_item%rowtype;
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.shopping.edit');
    perform fn_home_write_lock(v_home);
    select * into v_item from shopping_item s where s.id = p_item_id and s.home_id = v_home for update;
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    if p_quantity is null or p_quantity < 0 or p_quantity >= 10000000000
       or (p_unit is not null and p_unit <> all (array['g', 'kg', 'ml', 'l', 'ud', 'cda', 'cdta', 'pizca'])) then
        raise exception 'Invalid shopping item' using errcode = 'P0001';
    end if;
    update shopping_item s set quantity = p_quantity, unit = coalesce(p_unit, s.unit), qty_overridden = true,
        updated_at = (now() at time zone 'UTC')
    where s.id = v_item.id;
    return fn_shopping_item_json(v_item.id);
end $function$

;

CREATE OR REPLACE FUNCTION public.delete_shopping_item(p_item_id bigint)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_home bigint;
    v_item shopping_item%rowtype;
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.shopping.edit');
    perform fn_home_write_lock(v_home);
    select * into v_item from shopping_item s where s.id = p_item_id and s.home_id = v_home for update;
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    if v_item.origin = 'menu' then
        update shopping_item s set state = case when s.state = 'pending' then 'skipped' else s.state end,
            cleared = true, updated_at = (now() at time zone 'UTC')
        where s.id = v_item.id;
    else
        delete from shopping_item s where s.id = v_item.id;
    end if;
    insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
    values (v_home, fn_my_user_id(), 'shopping.item.delete', 'shopping_item', v_item.id,
            jsonb_build_object('label', v_item.label, 'origin', v_item.origin));
    return json_build_object('id', v_item.id, 'deleted', true);
end $function$

;

drop function if exists fn_meal_shopping_lines(bigint, bigint);
drop function if exists fn_meal_shopping_src(bigint, bigint);
drop function if exists fn_meal_shopping_qty(numeric, text, text, numeric);
drop function if exists fn_meal_qty_to(numeric, text, text, numeric, text, numeric, text);
drop function if exists fn_shopping_item_fam(text, boolean);

alter table shopping_item drop column if exists optional;
alter table shopping_item drop column if exists pantry;
alter table shopping_item drop column if exists extra_qty;
alter table meal_plan drop column if exists shopping_on;
alter table food drop constraint if exists food_purchase_ck;
alter table food drop column if exists purchase_unit;
alter table food drop column if exists purchase_per;
alter table food drop column if exists purchase_of;

-- Grants de 0045/0059
revoke all on function fn_meal_pantry_basic_names(), fn_meal_shopping_calc(bigint), fn_meal_shopping_sync(bigint, bigint),
    fn_shopping_item_json(bigint), fn_meal_recipe_set_ingredients(bigint, bigint, jsonb) from public, anon, authenticated;
revoke all on function upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean),
    update_shopping_item_qty(bigint, numeric, text), create_shopping_item(text, numeric, text, text, bigint, uuid),
    delete_shopping_item(bigint), preview_meal_shopping(bigint), sync_meal_shopping(bigint, uuid) from public, anon;
grant execute on function upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean),
    update_shopping_item_qty(bigint, numeric, text), create_shopping_item(text, numeric, text, text, bigint, uuid),
    delete_shopping_item(bigint), preview_meal_shopping(bigint), sync_meal_shopping(bigint, uuid) to authenticated;

commit;

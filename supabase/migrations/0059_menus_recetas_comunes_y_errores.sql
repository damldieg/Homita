-- 0059_menus_recetas_comunes_y_errores.sql — change mcp-recetas-presupuesto. Una sola transacción.
-- Numerada 0059 porque 0058 la ocupa el change dashboard-seleccion-inicial (rama aparte); si ese no entra antes,
-- renumerar al fusionar.
--
-- * Recetas precargadas (comunes, home_id nulo, 0047) en el menú: antes upsert_meal_plan_items respondía
--   'Invalid meal plan' porque solo aceptaba recetas del hogar (y la FK (recipe_id, home_id) lo exige). Ahora la
--   receta común se COPIA al hogar (recipe.source_recipe_id = la común) la primera vez y la casilla usa la copia;
--   las siguientes veces se reutiliza la misma copia. list_recipes ya no lista la común cuando el hogar tiene su
--   copia (no sale dos veces). La copia es del hogar: se edita y se borra como cualquier otra.
-- * copy_recipe(p_id) (ruta POST /recipe/copy): copia una común al hogar (o devuelve la copia que ya existe) o
--   duplica una receta del hogar con «(copia)» en el nombre. Es el «Duplicar y editar» de la app y del MCP.
-- * upsert_meal_plan_items: el mensaje sigue siendo 'Invalid meal plan' (contrato, 400) pero cada caso lleva un
--   DETAIL distinto ('<código>' o '<código>:<n.º de casilla>'), que la Edge devuelve como `detail` (aditivo).
--   Códigos: bad_request, week_start_day, plan_accepted, item_locked, item_shape, item_state, item_day,
--   item_kind, item_not_found, recipe_not_found, recipe_required, recipe_not_allowed, title_required,
--   cook_not_member, member_shape, member_not_in_home, slot_taken, item_value.
-- * upsert_meal_plan_items gana p_edit_accepted (por defecto false): con origin 'kito' un plan aceptado solo se
--   edita si viene a true (el MCP lo envía solo si la persona lo pide de forma expresa). Como para la persona, el
--   plan vuelve a borrador y la Compra se sincroniza con el último menú. Las casillas locked siguen intocables.
--   Cambia la firma: se borra la de 0048 y las llamadas por nombre siguen resolviendo gracias a los defaults.
-- * fn_meal_recipe_json y list_recipes devuelven source_recipe_id (aditivo).
--
-- Rollback: scripts/supabase/rollback/rollback_0059.sql. Las copias se quedan como recetas normales del hogar
-- (son datos de la familia); se quitan la columna y copy_recipe y vuelven las funciones de 0048 y 0047.

begin;

alter table recipe add column source_recipe_id bigint references recipe (id) on delete set null;
create unique index recipe_home_source_uq on recipe (home_id, source_recipe_id)
    where source_recipe_id is not null and home_id is not null;

create or replace function fn_meal_recipe_json(p_id bigint) returns json
language sql stable security definer set search_path = public as $$
    select json_build_object(
        'id', r.id, 'home_id', r.home_id, 'country', r.country,
        'name', r.name, 'servings', r.servings, 'minutes', r.minutes, 'slots', r.slots,
        'steps', r.steps, 'origin', r.origin, 'source_recipe_id', r.source_recipe_id,
        'created_by', r.created_by, 'updated_at', r.updated_at,
        'ingredients', (select coalesce(json_agg(json_build_object(
                'id', i.id, 'position', i.position, 'food_id', i.food_id, 'label', i.label,
                'quantity', i.quantity, 'unit', i.unit, 'optional', i.optional) order by i.position, i.id), '[]'::json)
            from recipe_ingredient i where i.recipe_id = r.id),
        'allergens', (select coalesce(json_agg(a order by a), '[]'::json) from (
                select distinct unnest(f.allergens) as a from recipe_ingredient i
                join food f on f.id = i.food_id where i.recipe_id = r.id) x))
    from recipe r where r.id = p_id
$$;

-- Interna: id de la receta que puede usar el hogar. La del hogar → ella misma; una común → su copia en el hogar
-- (la crea con sus ingredientes si no existe); de otro hogar o inexistente → null. Quien llama tiene el
-- fn_home_write_lock del hogar (serializa la creación de la copia; el índice único es la red).
create or replace function fn_meal_recipe_for_home(p_home bigint, p_id bigint, p_me bigint) returns bigint
language plpgsql security definer set search_path = public as $$
declare
    v_rhome bigint;
    v_copy bigint;
begin
    select r.home_id into v_rhome from recipe r where r.id = p_id;
    if not found then
        return null;
    end if;
    if v_rhome = p_home then
        return p_id;
    end if;
    if v_rhome is not null then
        return null;
    end if;
    select r.id into v_copy from recipe r where r.home_id = p_home and r.source_recipe_id = p_id;
    if found then
        return v_copy;
    end if;
    insert into recipe (home_id, name, servings, minutes, slots, steps, created_by, origin, source_recipe_id)
    select p_home, r.name, r.servings, r.minutes, r.slots, r.steps, p_me, 'user', r.id from recipe r where r.id = p_id
    returning id into v_copy;
    insert into recipe_ingredient (recipe_id, home_id, position, food_id, label, quantity, unit, optional)
    select v_copy, p_home, i.position, i.food_id, i.label, i.quantity, i.unit, i.optional
    from recipe_ingredient i where i.recipe_id = p_id order by i.position, i.id;
    insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
    values (p_home, p_me, 'meal.recipe.copy', 'recipe', v_copy, jsonb_build_object('source_recipe_id', p_id));
    return v_copy;
end $$;

-- POST /recipe/copy {id}: común → su copia en el hogar (la que ya hubiera o una nueva); del hogar → un duplicado
-- nuevo con «(copia)» en el nombre. Otra cosa → Not Found.
create or replace function copy_recipe(p_id bigint) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_home bigint;
    v_rhome bigint;
    v_id bigint;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.plan.manage');
    perform fn_home_write_lock(v_home);
    select r.home_id into v_rhome from recipe r where r.id = p_id and (r.home_id = v_home or r.home_id is null);
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    if v_rhome is null then
        v_id := fn_meal_recipe_for_home(v_home, p_id, v_me);
    else
        insert into recipe (home_id, name, servings, minutes, slots, steps, created_by, origin)
        select v_home, left(r.name, 111) || ' (copia)', r.servings, r.minutes, r.slots, r.steps, v_me, 'user'
        from recipe r where r.id = p_id
        returning id into v_id;
        insert into recipe_ingredient (recipe_id, home_id, position, food_id, label, quantity, unit, optional)
        select v_id, v_home, i.position, i.food_id, i.label, i.quantity, i.unit, i.optional
        from recipe_ingredient i where i.recipe_id = p_id order by i.position, i.id;
        insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
        values (v_home, v_me, 'meal.recipe.copy', 'recipe', v_id, jsonb_build_object('source_recipe_id', p_id));
    end if;
    return fn_meal_recipe_json(v_id);
end $$;

-- Cuerpo de 0047 + source_recipe_id, y sin las comunes que el hogar ya copió (sale solo su copia).
create or replace function list_recipes(p_q text default null, p_slot text default null,
    p_max_minutes integer default null) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_home bigint;
    v_q text := fn_meal_norm(coalesce(p_q, ''));
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.view');
    if p_slot is not null and p_slot <> all (array['breakfast', 'midmorning', 'lunch', 'snack', 'dinner']) then
        raise exception 'Invalid recipe' using errcode = 'P0001';
    end if;
    return (select coalesce(json_agg(json_build_object(
            'id', r.id, 'home_id', r.home_id, 'country', r.country,
            'name', r.name, 'servings', r.servings, 'minutes', r.minutes, 'slots', r.slots,
            'source_recipe_id', r.source_recipe_id)
            order by fn_meal_norm(r.name), r.id), '[]'::json)
        from recipe r
        where (r.home_id = v_home
               or (r.home_id is null
                   and not exists (select 1 from recipe c where c.home_id = v_home and c.source_recipe_id = r.id)))
          and (v_q = '' or position(v_q in fn_meal_norm(r.name)) > 0)
          and (p_slot is null or cardinality(r.slots) = 0 or p_slot = any (r.slots))
          and (p_max_minutes is null or r.minutes <= p_max_minutes));
end $$;

drop function upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text);

create or replace function upsert_meal_plan_items(p_week_start date, p_expected_revision integer,
    p_items jsonb default null, p_delete_ids bigint[] default null, p_client_request_id uuid default null,
    p_origin text default 'user', p_edit_accepted boolean default false) returns json
language plpgsql security definer set search_path = public as $$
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
end $$;

revoke all on function fn_meal_recipe_for_home(bigint, bigint, bigint) from public, anon, authenticated;
revoke all on function upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean),
    copy_recipe(bigint) from public, anon;
grant execute on function upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean),
    copy_recipe(bigint) to authenticated;

commit;

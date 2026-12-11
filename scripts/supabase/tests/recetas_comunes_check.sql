-- recetas_comunes_check.sql — Recetas precargadas en el menú, copy_recipe, errores con detalle y edición de un menú
-- aceptado desde el MCP (0059_menus_recetas_comunes_y_errores.sql). Solo BD local, tras el reset:
--   psql -v ON_ERROR_STOP=1 -f recetas_comunes_check.sql
-- Cada bloque DO emite 'ok MXn: …' o aborta con 'recetas_comunes MXn: …'.
--
-- Fixture (ids 996xxx, auth_uid …0f0001–…0f0002): hogar H (996001) con A admin (home_member 996001); hogar G
-- (996002) con Y admin (996008). Receta común ZZMX (país 'ZZ', home_id nulo) con un ingrediente. Semana 2030-01-07.
--
-- MX1 la receta común en una casilla se copia al hogar una sola vez (con ingredientes) y la casilla usa la copia;
--     list_recipes ya no lista la común en ese hogar, sí en otro.
-- MX2 copy_recipe: común → la misma copia; del hogar → duplicado «(copia)»; de otro hogar → Not Found.
-- MX3 cada fallo de upsert_meal_plan_items lleva su detalle (código y n.º de casilla).
-- MX4 p_edit_accepted: con origin kito un plan aceptado solo se edita con el flag; vuelve a draft; locked intocable.
-- MX5 firma única de 7 argumentos, grants y helper interno sin EXECUTE.
-- MX6 0 filas scratch al terminar.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'recetas_comunes_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if not exists (select 1 from information_schema.columns where table_schema = 'public'
                   and table_name = 'recipe' and column_name = 'source_recipe_id') then
        raise exception 'recetas_comunes_check: 0059 no está aplicada';
    end if;
end $$;

create function pg_temp.clean() returns void
language plpgsql as $$
begin
    set local session_replication_role = replica;
    delete from client_request where app_user_id between 996001 and 996002;
    delete from shopping_item where home_id in (996001, 996002);
    delete from meal_plan_item_member where home_id in (996001, 996002);
    delete from meal_plan_item where home_id in (996001, 996002);
    delete from meal_plan where home_id in (996001, 996002);
    delete from recipe_ingredient where home_id in (996001, 996002);
    delete from recipe where home_id in (996001, 996002);
    delete from recipe_ingredient where recipe_id in (select id from recipe where name like 'ZZMX%' and home_id is null);
    delete from recipe where name like 'ZZMX%' and home_id is null;
    delete from meal_schedule where home_id in (996001, 996002);
    delete from meal_profile_member where home_id in (996001, 996002);
    delete from meal_slot_setting where home_id in (996001, 996002);
    delete from meal_profile where home_id in (996001, 996002);
    delete from membership_permission where home_membership_id between 996001 and 996002;
    delete from audit_log where home_id in (996001, 996002);
    delete from home_member where home_id in (996001, 996002);
    delete from home_membership where home_id in (996001, 996002);
    update app_user set default_home_id = null where id between 996001 and 996002;
    delete from home where id in (996001, 996002);
    delete from app_user where id between 996001 and 996002;
    delete from auth.users where id::text like '00000000-0000-4000-8000-0000000f000_';
end $$;

-- Ejecuta p_sql y exige que falle con 'Invalid meal plan' y el detalle p_detail.
create function pg_temp.fails_detail(p_label text, p_sql text, p_detail text) returns void
language plpgsql as $$
declare
    v_detail text;
begin
    execute p_sql;
    raise exception 'recetas_comunes %: no falló: %', p_label, p_sql;
exception when others then
    get stacked diagnostics v_detail = pg_exception_detail;
    if sqlstate <> 'P0001' or sqlerrm <> 'Invalid meal plan' or coalesce(v_detail, '') <> p_detail then
        raise exception 'recetas_comunes %: % % [%] (esperado Invalid meal plan [%])', p_label, sqlstate, sqlerrm, v_detail, p_detail;
    end if;
end $$;

create function pg_temp.as_user(p_n int) returns void
language plpgsql as $$
begin
    perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000f000' || p_n, true);
    perform set_config('request.headers', '', true);
end $$;

select pg_temp.clean();

set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000f0001', 'mx-a@check.homita.example', '{"name":"MX-A"}'),
    ('00000000-0000-4000-8000-0000000f0002', 'mx-y@check.homita.example', '{"name":"MX-Y"}');
insert into app_user (id, auth_uid, name, email) values
    (996001, '00000000-0000-4000-8000-0000000f0001', 'MX-A', 'mx-a@check.homita.example'),
    (996002, '00000000-0000-4000-8000-0000000f0002', 'MX-Y', 'mx-y@check.homita.example');
set session_replication_role = default;

begin;
insert into home (id, name, status, is_personal, created_by) values
    (996001, 'MX-Hogar H', 'active', false, 996001),
    (996002, 'MX-Hogar G', 'active', false, 996002);
insert into home_membership (id, home_id, app_user_id, role) values
    (996001, 996001, 996001, 'admin'),
    (996002, 996002, 996002, 'admin');
insert into home_member (id, home_id, kind, name, app_user_id) values
    (996001, 996001, 'adult', 'MX-A', 996001),
    (996008, 996002, 'adult', 'MX-Y', 996002);
update app_user set default_home_id = 996001 where id = 996001;
update app_user set default_home_id = 996002 where id = 996002;
commit;

insert into recipe (home_id, country, name, servings, minutes, steps)
values (null, 'ZZ', 'ZZMX Común', 3, 20, array['Paso común']);
insert into recipe_ingredient (recipe_id, home_id, position, label, quantity, unit)
select r.id, null, 0, 'ZZMX sal', 5, 'g' from recipe r where r.name = 'ZZMX Común' and r.home_id is null;

-- ── MX1: receta común en el menú ──
do $$
declare
    v json;
    v_common bigint := (select id from recipe where name = 'ZZMX Común' and home_id is null);
    v_copy bigint;
begin
    perform pg_temp.as_user(1);
    v := upsert_meal_plan_items('2030-01-07', 0, jsonb_build_array(
        jsonb_build_object('day', '2030-01-07', 'slot', 'lunch', 'kind', 'recipe', 'recipe_id', v_common),
        jsonb_build_object('day', '2030-01-08', 'slot', 'lunch', 'kind', 'recipe', 'recipe_id', v_common)),
        null, null, 'kito');
    v_copy := (select id from recipe where home_id = 996001 and source_recipe_id = v_common);
    if v_copy is null or (select count(*) from recipe where home_id = 996001) <> 1 then
        raise exception 'recetas_comunes MX1: no hay exactamente una copia en el hogar';
    end if;
    if exists (select 1 from json_array_elements(v->'items') i where (i->>'recipe_id')::bigint <> v_copy)
       or exists (select 1 from json_array_elements(v->'items') i where i->>'title' <> 'ZZMX Común' or (i->>'servings')::int <> 3) then
        raise exception 'recetas_comunes MX1: las casillas no usan la copia %', v;
    end if;
    if (select count(*) from recipe_ingredient where recipe_id = v_copy and home_id = 996001 and label = 'ZZMX sal') <> 1
       or (select steps from recipe where id = v_copy) <> array['Paso común'] then
        raise exception 'recetas_comunes MX1: la copia no lleva ingredientes o pasos';
    end if;
    -- segunda vez: reutiliza la misma copia
    v := upsert_meal_plan_items('2030-01-07', 1, jsonb_build_array(
        jsonb_build_object('day', '2030-01-09', 'slot', 'lunch', 'kind', 'recipe', 'recipe_id', v_common)), null, null, 'kito');
    if (select count(*) from recipe where home_id = 996001) <> 1 then
        raise exception 'recetas_comunes MX1: la segunda vez duplicó la copia';
    end if;
    if exists (select 1 from json_array_elements(list_recipes('ZZMX')) r where (r->>'id')::bigint = v_common)
       or not exists (select 1 from json_array_elements(list_recipes('ZZMX')) r
                      where (r->>'id')::bigint = v_copy and (r->>'source_recipe_id')::bigint = v_common) then
        raise exception 'recetas_comunes MX1: list_recipes sigue mostrando la común o no muestra la copia';
    end if;
    perform pg_temp.as_user(2);
    if not exists (select 1 from json_array_elements(list_recipes('ZZMX')) r where (r->>'id')::bigint = v_common) then
        raise exception 'recetas_comunes MX1: otro hogar dejó de ver la común';
    end if;
    raise notice 'ok MX1: la común se copia una vez al hogar, la casilla usa la copia y la lista no la repite';
end $$;

-- ── MX2: copy_recipe ──
do $$
declare
    v json;
    v_common bigint := (select id from recipe where name = 'ZZMX Común' and home_id is null);
    v_copy bigint := (select id from recipe where home_id = 996001 and source_recipe_id = v_common);
    v_dup bigint;
begin
    perform pg_temp.as_user(1);
    v := copy_recipe(v_common);
    if (v->>'id')::bigint <> v_copy or (v->>'source_recipe_id')::bigint <> v_common then
        raise exception 'recetas_comunes MX2: copiar la común no devolvió la copia existente %', v;
    end if;
    v := copy_recipe(v_copy);
    v_dup := (v->>'id')::bigint;
    if v_dup = v_copy or v->>'name' <> 'ZZMX Común (copia)' or (v->>'home_id')::bigint <> 996001
       or v->>'source_recipe_id' is not null
       or json_array_length(v->'ingredients') <> 1 then
        raise exception 'recetas_comunes MX2: duplicado de una receta del hogar mal hecho %', v;
    end if;
    perform pg_temp.as_user(2);
    begin
        perform copy_recipe(v_copy);
        raise exception 'recetas_comunes MX2: otro hogar copió una receta ajena';
    exception when others then
        if sqlerrm <> 'Not Found' then
            raise exception 'recetas_comunes MX2: receta ajena: % (esperado Not Found)', sqlerrm;
        end if;
    end;
    v := copy_recipe(v_common);
    if (v->>'home_id')::bigint <> 996002 or (v->>'id')::bigint = v_copy then
        raise exception 'recetas_comunes MX2: la copia de G no es suya %', v;
    end if;
    raise notice 'ok MX2: copy_recipe reutiliza la copia de la común, duplica las del hogar y no ve las ajenas';
end $$;

-- ── MX3: detalle de cada fallo ──
do $$
declare
    v_rev int;
    v_g bigint := (select id from recipe where home_id = 996002 limit 1);
begin
    perform pg_temp.as_user(1);
    v_rev := (select revision from meal_plan where home_id = 996001 and week_start = '2030-01-07');
    perform pg_temp.fails_detail('MX3 origin', $q$select upsert_meal_plan_items('2030-01-07', 0, null, null, null, 'otro')$q$, 'bad_request');
    perform pg_temp.fails_detail('MX3 semana', $q$select upsert_meal_plan_items('2030-01-08', 0, null)$q$, 'week_start_day');
    perform pg_temp.fails_detail('MX3 día', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"day":"2030-01-07","slot":"dinner","kind":"eat_out"},{"day":"2030-02-01","slot":"lunch","kind":"eat_out"}]'::jsonb)$q$, v_rev),
        'item_day:2');
    perform pg_temp.fails_detail('MX3 tipo', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"day":"2030-01-10","slot":"lunch","kind":"pizza"}]'::jsonb)$q$, v_rev),
        'item_kind:1');
    perform pg_temp.fails_detail('MX3 forma', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"day":"2030-01-10","slot":"lunch","kind":"eat_out","otro":1}]'::jsonb)$q$, v_rev),
        'item_shape:1');
    perform pg_temp.fails_detail('MX3 receta ajena', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"day":"2030-01-10","slot":"lunch","kind":"recipe","recipe_id":%s}]'::jsonb)$q$, v_rev, v_g),
        'recipe_not_found:1');
    perform pg_temp.fails_detail('MX3 sin receta', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"day":"2030-01-10","slot":"lunch","kind":"recipe"}]'::jsonb)$q$, v_rev),
        'recipe_required:1');
    perform pg_temp.fails_detail('MX3 receta en texto', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"day":"2030-01-10","slot":"lunch","kind":"free_text","title":"x","recipe_id":%s}]'::jsonb)$q$, v_rev, v_g),
        'recipe_not_allowed:1');
    perform pg_temp.fails_detail('MX3 sin título', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"day":"2030-01-10","slot":"lunch","kind":"free_text","title":" "}]'::jsonb)$q$, v_rev),
        'title_required:1');
    perform pg_temp.fails_detail('MX3 comensal ajeno', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"day":"2030-01-10","slot":"lunch","kind":"eat_out","members":[996008]}]'::jsonb)$q$, v_rev),
        'member_not_in_home:1');
    perform pg_temp.fails_detail('MX3 casilla ocupada', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"day":"2030-01-07","slot":"lunch","kind":"eat_out"}]'::jsonb)$q$, v_rev),
        'slot_taken');
    perform pg_temp.fails_detail('MX3 casilla inexistente', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"id":1,"day":"2030-01-10","slot":"lunch","kind":"eat_out"}]'::jsonb)$q$, v_rev),
        'item_not_found:1');
    if (select revision from meal_plan where home_id = 996001 and week_start = '2030-01-07') <> v_rev then
        raise exception 'recetas_comunes MX3: un fallo cambió el plan';
    end if;
    raise notice 'ok MX3: cada fallo lleva su detalle (código y casilla) y no cambia el plan';
end $$;

-- ── MX4: menú aceptado y p_edit_accepted ──
do $$
declare
    v json;
    v_id bigint := (select id from meal_plan where home_id = 996001 and week_start = '2030-01-07');
    v_rev int;
    v_item bigint;
    v_locked bigint;
begin
    perform pg_temp.as_user(1);
    -- la persona bloquea una casilla y acepta
    v_rev := (select revision from meal_plan where id = v_id);
    v_locked := (select id from meal_plan_item where plan_id = v_id and day = '2030-01-09');
    perform upsert_meal_plan_items('2030-01-07', v_rev, jsonb_build_array(jsonb_build_object(
        'id', v_locked, 'day', '2030-01-09', 'slot', 'lunch', 'kind', 'eat_out', 'state', 'locked')));
    v_rev := (select revision from meal_plan where id = v_id);
    perform accept_meal_plan(v_id, v_rev);
    v_rev := (select revision from meal_plan where id = v_id);
    v_item := (select id from meal_plan_item where plan_id = v_id and day = '2030-01-07');
    perform pg_temp.fails_detail('MX4 sin flag', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"id":%s,"day":"2030-01-07","slot":"lunch","kind":"free_text","title":"ZZMX Milanesa"}]'::jsonb, null, null, 'kito')$q$,
        v_rev, v_item), 'plan_accepted');
    perform pg_temp.fails_detail('MX4 locked con flag', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, '[{"id":%s,"day":"2030-01-09","slot":"lunch","kind":"free_text","title":"ZZMX Otro"}]'::jsonb, null, null, 'kito', true)$q$,
        v_rev, v_locked), 'item_locked:1');
    perform pg_temp.fails_detail('MX4 borrar locked con flag', format(
        $q$select upsert_meal_plan_items('2030-01-07', %s, null, array[%s]::bigint[], null, 'kito', true)$q$, v_rev, v_locked),
        'item_locked');
    v := upsert_meal_plan_items('2030-01-07', v_rev, jsonb_build_array(jsonb_build_object(
        'id', v_item, 'day', '2030-01-07', 'slot', 'lunch', 'kind', 'free_text', 'title', 'ZZMX Milanesa')),
        null, null, 'kito', true);
    if v->>'status' <> 'draft' or (v->>'revision')::int <> v_rev + 1
       or not exists (select 1 from json_array_elements(v->'items') i where (i->>'id')::bigint = v_item and i->>'title' = 'ZZMX Milanesa')
       or (select state from meal_plan_item where id = v_locked) <> 'locked' then
        raise exception 'recetas_comunes MX4: la edición con flag no reemplazó o no volvió a draft %', v;
    end if;
    raise notice 'ok MX4: Kito/MCP solo edita un menú aceptado con p_edit_accepted, vuelve a draft y no toca lo bloqueado';
end $$;

-- ── MX5: firma y grants ──
do $$
begin
    if (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'upsert_meal_plan_items') <> 1
       or (to_regprocedure('public.upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean)') is null
           and to_regprocedure('public.upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean, boolean)') is null) then
        -- 7 argumentos (0059) u 8 con p_keep_accepted (0061)
        raise exception 'recetas_comunes MX5: upsert_meal_plan_items no tiene una única firma de 7 (u 8) argumentos';
    end if;
    if has_function_privilege('anon', (select p.oid from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'upsert_meal_plan_items'), 'execute')
       or has_function_privilege('anon', 'copy_recipe(bigint)', 'execute')
       or not has_function_privilege('authenticated', (select p.oid from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'upsert_meal_plan_items'), 'execute')
       or not has_function_privilege('authenticated', 'copy_recipe(bigint)', 'execute')
       or has_function_privilege('authenticated', 'fn_meal_recipe_for_home(bigint, bigint, bigint)', 'execute')
       or has_function_privilege('anon', 'fn_meal_recipe_for_home(bigint, bigint, bigint)', 'execute') then
        raise exception 'recetas_comunes MX5: grants incorrectos';
    end if;
    raise notice 'ok MX5: firma única, anon sin ejecución, authenticated con ejecución y helper interno cerrado';
end $$;

-- ── MX6: limpieza ──
select pg_temp.clean();
do $$
begin
    if exists (select 1 from app_user where id between 996001 and 996002)
       or exists (select 1 from home where id in (996001, 996002))
       or exists (select 1 from recipe where home_id in (996001, 996002) or name like 'ZZMX%')
       or exists (select 1 from meal_plan where home_id in (996001, 996002)) then
        raise exception 'recetas_comunes MX6: quedaron filas scratch';
    end if;
    raise notice 'ok MX6: 0 filas scratch';
end $$;

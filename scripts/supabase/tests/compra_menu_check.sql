-- compra_menu_check.sql — La Compra del menú con 0061 (compra-menu-arreglos). Solo BD local, con todas las
-- migraciones y la semilla supabase/seed/food_es.sql (usa Patata, Limón, Ajo, Mostaza, Azafrán, Comino, Aceite de
-- oliva, Sal, Perejil y Lacón del catálogo común):
--   psql -v ON_ERROR_STOP=1 -f compra_menu_check.sql
-- Cada bloque DO emite 'ok CMx: …' o aborta con 'compra_menu CMx: …'.
--
-- Reproduce la sesión real (planes 13 y 14, del 11 al 19 de diciembre): dos semanas aceptadas, raciones fijadas a mano,
-- sobras entre semana y de domingo a lunes, opcionales, especias y básicos, apuntes a mano del mismo alimento.
-- Fixture (ids 995xxx, auth_uid …0f0001–…0f0004): hogar H (995001) con A admin (home_member 995001), B adulto
-- (995002), D invitado (995004); hogar G (995002) con Y admin. Semanas W1 = 2030-03-04 y W2 = 2030-03-11 (lunes).
-- Todo lo creado lleva el prefijo 'ZZCM'.
--
-- CM1  raciones de la casilla: lomo (receta de 2) con raciones 3 → 600 g; sin raciones cuentan los comensales;
--      upsert ya no copia las raciones de la receta; el plan las devuelve.
-- CM2  sobras: contramuslos del lunes con sobras el martes → 8 ud; tortilla del domingo con sobras el lunes de la
--      semana siguiente → el doble.
-- CM3  una línea por alimento en las dos semanas (Limón, Patata en g aunque una receta diga ud, Contramuslo).
-- CM4  opcionales con optional, despensa (especias, aceite con su cantidad, sal) y unidades de compra (cabeza,
--      bote, manojo); el agua no sale; Lacón enlazado solo por nombre.
-- CM5  apuntar a mano el mismo alimento suma en su línea (menú: extra_qty y recálculo; manual: misma línea).
-- CM6  editar cantidad y etiqueta; quitar un artículo del menú lo oculta en pendiente (no «ya lo tengo») y no vuelve.
-- CM7  lo comprado cubre su parte: si suben las raciones, sale una línea nueva solo con la diferencia.
-- CM8  p_keep_accepted: rellenar una casilla vacía de una semana aceptada sin volver a borrador; ids o franja ocupada
--      → error con detalle.
-- CM9  regenerate_meal_shopping: vista previa y rehacer (quita «ya lo tengo» del menú y los manuales duplicados).
-- CM10 segunda sincronización {0,0,0}; vista previa con optional y pantry; permisos, cross-tenant y grants.
-- CM11 datos: ningún opcional da nombre a su receta; la Fabada precargada (si está cargada) tiene el Lacón enlazado.
-- CM12 0 filas scratch al terminar.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'compra_menu_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regprocedure('public.regenerate_meal_shopping(boolean, boolean)') is null then
        raise exception 'compra_menu_check: 0061 no está aplicada (falta regenerate_meal_shopping)';
    end if;
end $$;

create function pg_temp.clean() returns void
language plpgsql as $$
begin
    set local session_replication_role = replica;
    delete from shopping_item where home_id in (995001, 995002);
    delete from client_request where app_user_id between 995001 and 995004;
    delete from meal_plan_item_member where home_id in (995001, 995002);
    delete from meal_plan_item where home_id in (995001, 995002);
    delete from meal_plan where home_id in (995001, 995002);
    delete from recipe_ingredient where home_id in (995001, 995002);
    delete from recipe where home_id in (995001, 995002);
    delete from food where home_id in (995001, 995002);
    delete from meal_schedule where home_id in (995001, 995002);
    delete from meal_profile_member where home_id in (995001, 995002);
    delete from meal_slot_setting where home_id in (995001, 995002);
    delete from meal_profile where home_id in (995001, 995002);
    delete from membership_permission where home_membership_id between 995001 and 995004;
    delete from audit_log where home_id in (995001, 995002);
    delete from home_member where home_id in (995001, 995002);
    delete from home_membership where home_id in (995001, 995002);
    update app_user set default_home_id = null where id between 995001 and 995004;
    delete from home where id in (995001, 995002);
    delete from app_user where id between 995001 and 995004;
    delete from auth.users where id::text like '00000000-0000-4000-8000-0000000f000_';
end $$;

create function pg_temp.fails(p_label text, p_sql text, p_state text, p_msg text, p_detail text default null) returns void
language plpgsql as $$
declare
    v_detail text;
begin
    execute p_sql;
    raise exception 'compra_menu %: no falló: %', p_label, p_sql;
exception when others then
    get stacked diagnostics v_detail = pg_exception_detail;
    if sqlstate <> p_state or sqlerrm <> p_msg or (p_detail is not null and v_detail is distinct from p_detail) then
        raise exception 'compra_menu %: % % [%] (esperado % % [%])', p_label, sqlstate, sqlerrm, v_detail, p_state, p_msg, p_detail;
    end if;
end $$;

create function pg_temp.as_user(p_n int) returns void
language plpgsql as $$
begin
    perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000f000' || p_n, true);
    perform set_config('request.headers', '', true);
end $$;

create function pg_temp.plan_id(p_week date) returns bigint
language sql as $$ select id from meal_plan where home_id = 995001 and week_start = p_week and status <> 'archived' $$;
create function pg_temp.rev(p_week date) returns integer
language sql as $$ select revision from meal_plan where home_id = 995001 and week_start = p_week and status <> 'archived' $$;
create function pg_temp.food_id(p_name text) returns bigint
language sql as $$ select id from food where name = p_name and (home_id = 995001 or home_id is null) order by home_id nulls last limit 1 $$;
create function pg_temp.recipe_id(p_name text) returns bigint
language sql as $$ select id from recipe where name = p_name and home_id = 995001 $$;
-- artículos pendientes y visibles de H con esa etiqueta
create function pg_temp.pend(p_label text) returns setof shopping_item
language sql as $$
    select * from shopping_item where home_id = 995001 and label = p_label and state = 'pending' and not cleared order by id
$$;
create function pg_temp.n_pend(p_label text) returns integer
language sql as $$ select count(*)::integer from pg_temp.pend(p_label) $$;
create function pg_temp.q(p_label text) returns text
language sql as $$ select string_agg(coalesce(trim_scale(quantity)::text, '∅') || ' ' || unit, ' + ') from pg_temp.pend(p_label) $$;

select pg_temp.clean();

-- ── Fixture ──
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000f0001', 'cm-a@check.homita.example', '{"name":"CM-A"}'),
    ('00000000-0000-4000-8000-0000000f0002', 'cm-b@check.homita.example', '{"name":"CM-B"}'),
    ('00000000-0000-4000-8000-0000000f0003', 'cm-d@check.homita.example', '{"name":"CM-D"}'),
    ('00000000-0000-4000-8000-0000000f0004', 'cm-y@check.homita.example', '{"name":"CM-Y"}');
insert into app_user (id, auth_uid, name, email) values
    (995001, '00000000-0000-4000-8000-0000000f0001', 'CM-A', 'cm-a@check.homita.example'),
    (995002, '00000000-0000-4000-8000-0000000f0002', 'CM-B', 'cm-b@check.homita.example'),
    (995003, '00000000-0000-4000-8000-0000000f0003', 'CM-D', 'cm-d@check.homita.example'),
    (995004, '00000000-0000-4000-8000-0000000f0004', 'CM-Y', 'cm-y@check.homita.example');
set session_replication_role = default;

begin;
insert into home (id, name, status, is_personal, created_by) values
    (995001, 'CM-Hogar H', 'active', false, 995001),
    (995002, 'CM-Hogar G', 'active', false, 995004);
insert into home_membership (id, home_id, app_user_id, role) values
    (995001, 995001, 995001, 'admin'),
    (995002, 995001, 995002, 'member'),
    (995003, 995001, 995003, 'member'),
    (995004, 995002, 995004, 'admin');
insert into home_member (id, home_id, kind, name, app_user_id) values
    (995001, 995001, 'adult', 'CM-A', 995001),
    (995002, 995001, 'adult', 'CM-B', 995002),
    (995003, 995001, 'guest', 'CM-D', 995003),
    (995008, 995002, 'adult', 'CM-Y', 995004);
update app_user set default_home_id = 995001 where id between 995001 and 995003;
update app_user set default_home_id = 995002 where id = 995004;
select fn_seed_kind_permissions(995002, 'adult');
select fn_seed_kind_permissions(995003, 'guest');
commit;

-- Recetas (como A): los nombres de la sesión real. Todas de 2 raciones.
do $$
declare
    v json;
begin
    perform pg_temp.as_user(1);
    perform create_food('ZZCM Lomo de cerdo', 'carne', '[]'::jsonb, 'g', null);
    perform create_food('ZZCM Contramuslo', 'carne', '[]'::jsonb, 'ud', null);
    perform create_food('ZZCM Entraña', 'carne', '[]'::jsonb, 'g', null);
    perform create_food('ZZCM Queso', 'lacteos', '["milk"]'::jsonb, 'g', null);
    perform create_food('ZZCM Pan', 'panaderia', '[]'::jsonb, 'ud', null);
    perform create_recipe('ZZCM Lomo de cerdo con champiñones y patatas', 2, 40, '["dinner"]'::jsonb, '["Paso"]'::jsonb, jsonb_build_array(
        jsonb_build_object('food_id', pg_temp.food_id('ZZCM Lomo de cerdo'), 'quantity', 400, 'unit', 'g'),
        jsonb_build_object('food_id', pg_temp.food_id('Patata'), 'quantity', 300, 'unit', 'g'),
        jsonb_build_object('food_id', pg_temp.food_id('Ajo'), 'quantity', 2, 'unit', 'ud'),
        jsonb_build_object('food_id', pg_temp.food_id('Perejil'), 'unit', 'al gusto')));
    perform create_recipe('ZZCM Contramuslos a la mostaza', 2, 40, '["dinner"]'::jsonb, '["Paso"]'::jsonb, jsonb_build_array(
        jsonb_build_object('food_id', pg_temp.food_id('ZZCM Contramuslo'), 'quantity', 4, 'unit', 'ud'),
        jsonb_build_object('food_id', pg_temp.food_id('Mostaza'), 'quantity', 1, 'unit', 'cda'),
        jsonb_build_object('food_id', pg_temp.food_id('Limón'), 'quantity', 1, 'unit', 'ud'),
        jsonb_build_object('food_id', pg_temp.food_id('Aceite de oliva'), 'quantity', 30, 'unit', 'ml'),
        jsonb_build_object('food_id', pg_temp.food_id('Sal'), 'unit', 'al gusto')));
    perform create_recipe('ZZCM Entraña con ensalada', 2, 20, '["dinner"]'::jsonb, '["Paso"]'::jsonb, jsonb_build_array(
        jsonb_build_object('food_id', pg_temp.food_id('ZZCM Entraña'), 'quantity', 300, 'unit', 'g'),
        jsonb_build_object('food_id', pg_temp.food_id('ZZCM Queso'), 'quantity', 50, 'unit', 'g', 'optional', true)));
    -- «Lacón» sin food_id: se enlaza solo con el alimento común del mismo nombre
    v := create_recipe('ZZCM Fabada', 2, 150, '["lunch"]'::jsonb, '["Paso"]'::jsonb, jsonb_build_array(
        jsonb_build_object('label', 'Lacón', 'quantity', 200, 'unit', 'g'),
        jsonb_build_object('food_id', pg_temp.food_id('Azafrán'), 'quantity', 1, 'unit', 'pizca'),
        jsonb_build_object('food_id', pg_temp.food_id('Comino'), 'quantity', 1, 'unit', 'cdta'),
        jsonb_build_object('food_id', pg_temp.food_id('Patata'), 'quantity', 2, 'unit', 'ud'),
        jsonb_build_object('label', 'Agua', 'quantity', 1, 'unit', 'l')));
    if (select food_id from recipe_ingredient where recipe_id = (v->>'id')::bigint and label = 'Lacón')
       is distinct from (select id from food where home_id is null and name = 'Lacón') then
        raise exception 'compra_menu CM4: el Lacón no se enlazó por nombre: %', v->'ingredients';
    end if;
    perform create_recipe('ZZCM Tortilla', 2, 30, '["dinner"]'::jsonb, '["Paso"]'::jsonb, jsonb_build_array(
        jsonb_build_object('food_id', pg_temp.food_id('Patata'), 'quantity', 300, 'unit', 'g'),
        jsonb_build_object('food_id', pg_temp.food_id('Aceite de oliva'), 'quantity', 100, 'unit', 'ml')));

    -- W1: lunes cena contramuslos (A, B) + martes mediodía sobras; martes cena lomo con 3 raciones; miércoles fabada y
    -- entraña; domingo cena tortilla.
    v := upsert_meal_plan_items('2030-03-04', 0, jsonb_build_array(
        jsonb_build_object('day', '2030-03-04', 'slot', 'dinner', 'kind', 'recipe',
            'recipe_id', pg_temp.recipe_id('ZZCM Contramuslos a la mostaza'), 'members', jsonb_build_array(995001, 995002)),
        jsonb_build_object('day', '2030-03-05', 'slot', 'lunch', 'kind', 'leftovers', 'members', jsonb_build_array(995001, 995002)),
        jsonb_build_object('day', '2030-03-05', 'slot', 'dinner', 'kind', 'recipe', 'servings', 3,
            'recipe_id', pg_temp.recipe_id('ZZCM Lomo de cerdo con champiñones y patatas'), 'members', jsonb_build_array(995001, 995002)),
        jsonb_build_object('day', '2030-03-06', 'slot', 'lunch', 'kind', 'recipe',
            'recipe_id', pg_temp.recipe_id('ZZCM Fabada'), 'members', jsonb_build_array(995001, 995002)),
        jsonb_build_object('day', '2030-03-06', 'slot', 'dinner', 'kind', 'recipe',
            'recipe_id', pg_temp.recipe_id('ZZCM Entraña con ensalada'), 'members', jsonb_build_array(995001, 995002)),
        jsonb_build_object('day', '2030-03-10', 'slot', 'dinner', 'kind', 'recipe',
            'recipe_id', pg_temp.recipe_id('ZZCM Tortilla'), 'members', jsonb_build_array(995001, 995002))));
    perform accept_meal_plan((v->>'id')::bigint, (v->>'revision')::integer);
    -- W2: lunes mediodía sobras de la tortilla del domingo; lunes cena contramuslos con 2 raciones para A solo
    v := upsert_meal_plan_items('2030-03-11', 0, jsonb_build_array(
        jsonb_build_object('day', '2030-03-11', 'slot', 'lunch', 'kind', 'leftovers', 'members', jsonb_build_array(995001, 995002)),
        jsonb_build_object('day', '2030-03-11', 'slot', 'dinner', 'kind', 'recipe', 'servings', 2,
            'recipe_id', pg_temp.recipe_id('ZZCM Contramuslos a la mostaza'), 'members', jsonb_build_array(995001))));
    perform accept_meal_plan((v->>'id')::bigint, (v->>'revision')::integer);
end $$;

-- ── CM1: raciones de la casilla ──
do $$
declare
    v json;
begin
    perform pg_temp.as_user(1);
    if pg_temp.q('ZZCM Lomo de cerdo') is distinct from '600 g' then
        raise exception 'compra_menu CM1: lomo con raciones 3 → %', pg_temp.q('ZZCM Lomo de cerdo');
    end if;
    v := get_meal_plan('2030-03-04');
    if (select (e->>'servings')::int from json_array_elements(v->'items') e where e->>'day' = '2030-03-05' and e->>'slot' = 'dinner') <> 3
       or (select e->>'servings' from json_array_elements(v->'items') e where e->>'day' = '2030-03-04' and e->>'slot' = 'dinner') is not null then
        raise exception 'compra_menu CM1: servings guardadas %', v->'items';
    end if;
    -- entraña sin raciones: 2 comensales → 300 g
    if pg_temp.q('ZZCM Entraña') is distinct from '300 g' then
        raise exception 'compra_menu CM1: entraña por comensales → %', pg_temp.q('ZZCM Entraña');
    end if;
    raise notice 'ok CM1: raciones de la casilla (lomo 3 raciones → 600 g), sin raciones cuentan los comensales';
end $$;

-- ── CM2 y CM3: sobras y una línea por alimento ──
do $$
begin
    perform pg_temp.as_user(1);
    -- W1: 4 ud × (2 + 2 de sobras) / 2 = 8; W2: 4 × 2 / 2 = 4 → 12 en una línea
    if pg_temp.q('ZZCM Contramuslo') is distinct from '12 ud' then
        raise exception 'compra_menu CM2: contramuslos → %', pg_temp.q('ZZCM Contramuslo');
    end if;
    -- Limón: 1 × 4/2 + 1 × 2/2 = 3 ud, una línea para las dos semanas
    if pg_temp.q('Limón') is distinct from '3 ud' then
        raise exception 'compra_menu CM3: limón → %', pg_temp.q('Limón');
    end if;
    -- Patata: lomo 450 g + fabada 2 ud × 150 g = 300 g + tortilla con sobras del lunes siguiente 600 g = 1350 g
    if pg_temp.q('Patata') is distinct from '1.35 kg' then
        raise exception 'compra_menu CM3: patata → %', pg_temp.q('Patata');
    end if;
    if exists (select 1 from shopping_item where home_id = 995001 and state = 'pending' and not cleared
               group by coalesce(food_id::text, label) having count(*) > 1) then
        raise exception 'compra_menu CM3: hay alimentos en más de una línea';
    end if;
    raise notice 'ok CM2/CM3: sobras sumadas a la casilla cocinada (también de domingo a lunes) y una línea por alimento';
end $$;

-- ── CM4: opcionales, despensa y unidades de compra ──
do $$
declare
    s shopping_item;
begin
    perform pg_temp.as_user(1);
    s := (select x from pg_temp.pend('ZZCM Queso') x);
    if s.id is null or not s.optional or s.quantity <> 50 then
        raise exception 'compra_menu CM4: el queso opcional debe salir marcado (%)', s;
    end if;
    if (select bool_or(optional) from pg_temp.pend('ZZCM Entraña')) then
        raise exception 'compra_menu CM4: la entraña no es opcional';
    end if;
    -- especias: despensa sin cantidad fraccionada
    if not (select bool_and(pantry and quantity is null) from pg_temp.pend('Azafrán'))
       or not (select bool_and(pantry and quantity is null) from pg_temp.pend('Comino'))
       or not (select bool_and(pantry and quantity is null) from pg_temp.pend('Sal')) then
        raise exception 'compra_menu CM4: azafrán %, comino %, sal %', pg_temp.q('Azafrán'), pg_temp.q('Comino'), pg_temp.q('Sal');
    end if;
    -- aceite: despensa con su cantidad (contramuslos 60 + 30 ml, tortilla 200 ml)
    if not (select bool_and(pantry) from pg_temp.pend('Aceite de oliva')) or pg_temp.q('Aceite de oliva') is distinct from '290 ml' then
        raise exception 'compra_menu CM4: aceite → %', pg_temp.q('Aceite de oliva');
    end if;
    -- unidades de compra: ajo 3 dientes → 1 cabeza; mostaza 3 cda → 1 bote; perejil al gusto → 1 manojo
    if pg_temp.q('Ajo') is distinct from '1 cabeza' or pg_temp.q('Mostaza') is distinct from '1 bote'
       or pg_temp.q('Perejil') is distinct from '1 manojo' then
        raise exception 'compra_menu CM4: ajo %, mostaza %, perejil %', pg_temp.q('Ajo'), pg_temp.q('Mostaza'), pg_temp.q('Perejil');
    end if;
    if pg_temp.q('Lacón') is distinct from '200 g' or exists (select 1 from shopping_item where home_id = 995001 and label ilike 'agua%') then
        raise exception 'compra_menu CM4: lacón % o salió el agua', pg_temp.q('Lacón');
    end if;
    raise notice 'ok CM4: opcionales marcados, despensa sin fracciones (aceite con ml), cabeza/bote/manojo, sin agua, Lacón enlazado';
end $$;

-- ── CM5: apuntar a mano el mismo alimento ──
do $$
declare
    v json;
    n integer := (select count(*) from shopping_item where home_id = 995001);
    c uuid := '00000000-0000-4000-8000-00000000c501';
begin
    perform pg_temp.as_user(1);
    -- a la línea del menú: 3 + 2 = 5 limones, misma fila (y un reintento no vuelve a sumar)
    v := create_shopping_item('Limón', 2, 'ud', null, null, c);
    v := create_shopping_item('Limón', 2, 'ud', null, null, c);
    if pg_temp.q('Limón') is distinct from '5 ud' or (v->>'id')::bigint <> (select id from pg_temp.pend('Limón'))
       or (v->>'extra_qty')::numeric <> 2 then
        raise exception 'compra_menu CM5: limón → % (%)', pg_temp.q('Limón'), v;
    end if;
    -- en otra unidad que se puede convertir: 1 kg de patata a la línea en g → 2,35 kg
    perform create_shopping_item(null, 1, 'kg', null, pg_temp.food_id('Patata'));
    if pg_temp.q('Patata') is distinct from '2.35 kg' then
        raise exception 'compra_menu CM5: patata → %', pg_temp.q('Patata');
    end if;
    -- manual + manual del mismo alimento: una sola línea
    perform create_shopping_item('ZZCM Pan', 1, 'ud');
    perform create_shopping_item('zzcm pan', 2, 'ud');
    if pg_temp.q('ZZCM Pan') is distinct from '3 ud' then
        raise exception 'compra_menu CM5: pan → %', pg_temp.q('ZZCM Pan');
    end if;
    if (select count(*) from shopping_item where home_id = 995001) <> n + 1 then
        raise exception 'compra_menu CM5: se crearon líneas de más (% → %)', n, (select count(*) from shopping_item where home_id = 995001);
    end if;
    -- la sincronización mantiene lo apuntado a mano
    perform sync_meal_shopping(pg_temp.plan_id('2030-03-04'));
    if pg_temp.q('Limón') is distinct from '5 ud' then
        raise exception 'compra_menu CM5: la sync perdió lo apuntado → %', pg_temp.q('Limón');
    end if;
    raise notice 'ok CM5: el mismo alimento apuntado a mano suma en su línea (menú y manual), con conversión e idempotencia';
end $$;

-- ── CM6: editar y quitar ──
do $$
declare
    v json;
    v_id bigint := (select id from pg_temp.pend('ZZCM Lomo de cerdo'));
    v_ajo bigint := (select id from pg_temp.pend('Ajo'));
begin
    perform pg_temp.as_user(1);
    v := update_shopping_item_qty(v_id, 700, 'g', 'ZZCM Lomo de cerdo fresco');
    if (v->>'quantity')::numeric <> 700 or v->>'label' <> 'ZZCM Lomo de cerdo fresco' or not (v->>'qty_overridden')::boolean then
        raise exception 'compra_menu CM6: editar → %', v;
    end if;
    v := update_shopping_item_qty(v_id, p_label => 'ZZCM Lomo');
    if (v->>'quantity')::numeric <> 700 or v->>'label' <> 'ZZCM Lomo' then
        raise exception 'compra_menu CM6: solo etiqueta → %', v;
    end if;
    perform pg_temp.fails('CM6 nada que cambiar', format('select update_shopping_item_qty(%s)', v_id), 'P0001', 'Invalid shopping item');
    perform pg_temp.fails('CM6 unidad sin cantidad', format('select update_shopping_item_qty(%s, null, ''kg'')', v_id), 'P0001', 'Invalid shopping item');
    perform pg_temp.fails('CM6 unidad mala', format('select update_shopping_item_qty(%s, 1, ''saco'')', v_id), 'P0001', 'Invalid shopping item');
    perform sync_meal_shopping(pg_temp.plan_id('2030-03-04'));
    if (select quantity from shopping_item where id = v_id) <> 700 or (select label from shopping_item where id = v_id) <> 'ZZCM Lomo' then
        raise exception 'compra_menu CM6: la sync pisó la edición';
    end if;
    -- quitar del menú: oculto y en pendiente (no «ya lo tengo»); la sync no lo vuelve a crear
    perform delete_shopping_item(v_ajo);
    if (select state from shopping_item where id = v_ajo) <> 'pending' or not (select cleared from shopping_item where id = v_ajo)
       or exists (select 1 from json_array_elements(list_shopping()->'items') e where (e->>'id')::bigint = v_ajo) then
        raise exception 'compra_menu CM6: quitar → %', (select s from shopping_item s where id = v_ajo);
    end if;
    perform sync_meal_shopping(pg_temp.plan_id('2030-03-04'));
    if pg_temp.n_pend('Ajo') <> 0 then
        raise exception 'compra_menu CM6: el ajo quitado volvió';
    end if;
    raise notice 'ok CM6: editar cantidad y etiqueta (la sync no la pisa); quitar oculta sin «ya lo tengo» y no vuelve';
end $$;

-- ── CM7: lo comprado cubre su parte ──
do $$
declare
    v json;
    v_id bigint := (select id from pg_temp.pend('ZZCM Contramuslo'));
    v_item bigint;
begin
    perform pg_temp.as_user(1);
    perform set_shopping_item_state(v_id, 'checked');
    -- los contramuslos de W2 pasan de 2 a 4 raciones: faltan 4 más
    v := get_meal_plan('2030-03-11');
    v_item := (select (e->>'id')::bigint from json_array_elements(v->'items') e where e->>'slot' = 'dinner');
    v := upsert_meal_plan_items('2030-03-11', pg_temp.rev('2030-03-11'), jsonb_build_array(jsonb_build_object(
        'id', v_item, 'day', '2030-03-11', 'slot', 'dinner', 'kind', 'recipe', 'servings', 4,
        'recipe_id', pg_temp.recipe_id('ZZCM Contramuslos a la mostaza'))));
    if v->>'status' <> 'draft' or pg_temp.q('ZZCM Contramuslo') is distinct from '4 ud'
       or (select quantity from shopping_item where id = v_id) <> 12 then
        raise exception 'compra_menu CM7: tras subir raciones → pendiente % (comprado %)', pg_temp.q('ZZCM Contramuslo'),
            (select quantity from shopping_item where id = v_id);
    end if;
    perform accept_meal_plan((v->>'id')::bigint, (v->>'revision')::integer);
    raise notice 'ok CM7: lo comprado cubre su parte y solo sale la diferencia';
end $$;

-- ── CM8: rellenar casillas vacías de una semana aceptada ──
do $$
declare
    v json;
    v_old bigint;
begin
    perform pg_temp.as_user(1);
    v_old := (select id from meal_plan_item where plan_id = pg_temp.plan_id('2030-03-04') and day = '2030-03-04' and slot = 'dinner');
    perform pg_temp.fails('CM8 casilla existente',
        format($q$select upsert_meal_plan_items('2030-03-04', %s, '[{"id":%s,"day":"2030-03-04","slot":"dinner","kind":"free_text","title":"x"}]'::jsonb, null, null, 'kito', false, true)$q$,
               pg_temp.rev('2030-03-04'), v_old), 'P0001', 'Invalid meal plan', 'keep_only_new:1');
    perform pg_temp.fails('CM8 franja ocupada',
        format($q$select upsert_meal_plan_items('2030-03-04', %s, '[{"day":"2030-03-04","slot":"dinner","position":1,"kind":"free_text","title":"x"}]'::jsonb, null, null, 'kito', false, true)$q$,
               pg_temp.rev('2030-03-04')), 'P0001', 'Invalid meal plan', 'slot_taken:1');
    perform pg_temp.fails('CM8 borrar',
        format($q$select upsert_meal_plan_items('2030-03-04', %s, null, array[%s]::bigint[], null, 'kito', false, true)$q$,
               pg_temp.rev('2030-03-04'), v_old), 'P0001', 'Invalid meal plan', 'keep_only_new');
    perform pg_temp.fails('CM8 sin keep sigue cerrado',
        format($q$select upsert_meal_plan_items('2030-03-04', %s, '[{"day":"2030-03-07","slot":"dinner","kind":"free_text","title":"x"}]'::jsonb, null, null, 'kito')$q$,
               pg_temp.rev('2030-03-04')), 'P0001', 'Invalid meal plan', 'plan_accepted');
    v := upsert_meal_plan_items('2030-03-04', pg_temp.rev('2030-03-04'), jsonb_build_array(jsonb_build_object(
            'day', '2030-03-07', 'slot', 'dinner', 'kind', 'recipe', 'recipe_id', pg_temp.recipe_id('ZZCM Tortilla'),
            'members', jsonb_build_array(995001, 995002))),
        null, null, 'kito', false, true);
    if v->>'status' <> 'accepted' or v->>'accepted_at' is null then
        raise exception 'compra_menu CM8: el plan debía seguir aceptado %', v;
    end if;
    -- la tortilla nueva entra en la Compra: 300 g más de patata (2,35 kg + 0,3 = 2,65 kg)
    if pg_temp.q('Patata') is distinct from '2.65 kg' then
        raise exception 'compra_menu CM8: patata tras rellenar → %', pg_temp.q('Patata');
    end if;
    raise notice 'ok CM8: rellenar casillas vacías de una semana aceptada sin volver a borrador; ids, borrados y franjas ocupadas → error';
end $$;

-- ── CM9: regenerar ──
do $$
declare
    v json;
    v_lim bigint := (select id from pg_temp.pend('Limón'));
begin
    perform pg_temp.as_user(1);
    -- el apaño de la sesión real: «ya lo tengo» en la línea del menú y otra apuntada a mano (el menú pide 4: CM7)
    perform set_shopping_item_state(v_lim, 'skipped');
    perform create_shopping_item('Limón', 6, 'ud');
    if pg_temp.n_pend('Limón') <> 1 or (select origin from pg_temp.pend('Limón')) <> 'manual' then
        raise exception 'compra_menu CM9: preparación %', pg_temp.q('Limón');
    end if;
    v := regenerate_meal_shopping();
    if not (v->>'dry_run')::boolean or json_array_length(v->'skipped') <> 1 or json_array_length(v->'manual_duplicates') <> 1
       or (select state from shopping_item where id = v_lim) <> 'skipped' then
        raise exception 'compra_menu CM9: vista previa %', v;
    end if;
    v := regenerate_meal_shopping(true, false);
    if (v->>'dry_run')::boolean or pg_temp.q('Limón') is distinct from '4 ud' or (select origin from pg_temp.pend('Limón')) <> 'menu'
       or exists (select 1 from shopping_item where home_id = 995001 and state = 'skipped') then
        raise exception 'compra_menu CM9: regenerar → % (%)', pg_temp.q('Limón'), v;
    end if;
    -- lo editado vuelve a su cantidad calculada; lo comprado y lo quitado siguen igual
    if pg_temp.q('ZZCM Lomo de cerdo') is distinct from '600 g' or pg_temp.n_pend('Ajo') <> 0
       or not exists (select 1 from shopping_item where home_id = 995001 and label = 'ZZCM Contramuslo' and state = 'checked') then
        raise exception 'compra_menu CM9: lomo %, ajo %', pg_temp.q('ZZCM Lomo de cerdo'), pg_temp.n_pend('Ajo');
    end if;
    raise notice 'ok CM9: regenerar con vista previa: fuera «ya lo tengo» del menú y manuales duplicados; comprado y quitado intactos';
end $$;

-- ── CM10: idempotencia, vista previa, permisos y grants ──
do $$
declare
    v json;
    t text;
begin
    perform pg_temp.as_user(1);
    v := sync_meal_shopping(pg_temp.plan_id('2030-03-04'));
    if (v->>'added')::int <> 0 or (v->>'updated')::int <> 0 or (v->>'removed')::int <> 0 then
        raise exception 'compra_menu CM10: segunda sync %', v;
    end if;
    v := preview_meal_shopping(pg_temp.plan_id('2030-03-11'));
    if not exists (select 1 from json_array_elements(v->'items') e where e->>'label' = 'Aceite de oliva' and (e->>'pantry')::boolean)
       or exists (select 1 from json_array_elements(v->'items') e where not (e::jsonb ? 'optional')) then
        raise exception 'compra_menu CM10: vista previa %', v;
    end if;
    -- invitado: lee pero no edita ni regenera
    perform pg_temp.as_user(3);
    perform pg_temp.fails('CM10 invitado edita', format('select update_shopping_item_qty(%s, 1)', (select id from pg_temp.pend('Limón'))),
        '42501', 'Not Allowed');
    perform pg_temp.fails('CM10 invitado regenera', 'select regenerate_meal_shopping()', '42501', 'Not Allowed');
    -- Y (otro hogar) no toca la Compra de H
    perform pg_temp.as_user(4);
    perform pg_temp.fails('CM10 ajeno edita', format('select update_shopping_item_qty(%s, 1)', (select id from pg_temp.pend('Limón'))),
        'P0002', 'Not Found');
    v := regenerate_meal_shopping(true, false);
    if json_array_length(v->'skipped') <> 0 or json_array_length(v->'manual_duplicates') <> 0 then
        raise exception 'compra_menu CM10: Y vio la Compra de H %', v;
    end if;
    foreach t in array array['regenerate_meal_shopping(boolean,boolean)', 'update_shopping_item_qty(bigint,numeric,text,text)',
            'upsert_meal_plan_items(date,integer,jsonb,bigint[],uuid,text,boolean,boolean)',
            'create_shopping_item(text,numeric,text,text,bigint,uuid)', 'delete_shopping_item(bigint)'] loop
        if has_function_privilege('anon', t, 'execute') or not has_function_privilege('authenticated', t, 'execute') then
            raise exception 'compra_menu CM10: EXECUTE incorrecto en %', t;
        end if;
    end loop;
    foreach t in array array['fn_meal_shopping_src(bigint,bigint)', 'fn_meal_shopping_lines(bigint,bigint)',
            'fn_meal_shopping_sync(bigint,bigint)', 'fn_meal_qty_to(numeric,text,text,numeric,text,numeric,text)',
            'fn_meal_shopping_qty(numeric,text,text,numeric)', 'fn_shopping_item_fam(text,boolean)'] loop
        if has_function_privilege('anon', t, 'execute') or has_function_privilege('authenticated', t, 'execute') then
            raise exception 'compra_menu CM10: helper % accesible', t;
        end if;
    end loop;
    if (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'update_shopping_item_qty') <> 1 then
        raise exception 'compra_menu CM10: quedan firmas viejas de update_shopping_item_qty';
    end if;
    raise notice 'ok CM10: segunda sync {0,0,0}, vista previa con optional/pantry, invitado y ajeno fuera, grants';
end $$;

-- ── CM11: datos de recetas ──
do $$
begin
    if exists (select 1 from recipe_ingredient ri join recipe r on r.id = ri.recipe_id
               left join food f on f.id = ri.food_id
               where ri.optional and r.home_id is null
                 and char_length(coalesce(f.name_norm, fn_meal_norm(ri.label))) >= 4
                 and position(coalesce(f.name_norm, fn_meal_norm(ri.label)) in fn_meal_norm(r.name)) > 0) then
        raise exception 'compra_menu CM11: una receta común tiene opcional el ingrediente que le da nombre';
    end if;
    if exists (select 1 from recipe r join recipe_ingredient ri on ri.recipe_id = r.id
               where r.home_id is null and r.name = 'Fabada asturiana' and ri.label = 'Lacón' and ri.food_id is null) then
        raise exception 'compra_menu CM11: la Fabada precargada sigue con el Lacón sin enlazar';
    end if;
    if exists (select 1 from recipe_ingredient ri where ri.food_id is null and ri.home_id is null
               and exists (select 1 from food f where f.home_id is null and f.name_norm = fn_meal_norm(ri.label))) then
        raise exception 'compra_menu CM11: hay ingredientes comunes sin enlazar con un alimento del mismo nombre';
    end if;
    raise notice 'ok CM11: sin opcionales que dan nombre a la receta y sin ingredientes comunes enlazables sin enlazar';
end $$;

-- ── CM12: limpieza ──
select pg_temp.clean();
do $$
begin
    if exists (select 1 from shopping_item where home_id in (995001, 995002))
       or exists (select 1 from home where id in (995001, 995002)) then
        raise exception 'compra_menu CM12: quedan filas scratch';
    end if;
    raise notice 'ok CM12: 0 filas scratch';
end $$;

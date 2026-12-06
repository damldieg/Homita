-- pantalla_seleccion_check.sql — 0058 (dashboard-seleccion-inicial): una pantalla recién vinculada enseña lo que
-- quien la vincula tiene en su dashboard. Solo BD local:  psql -v ON_ERROR_STOP=1 -f pantalla_seleccion_check.sql
--
-- Fixture (ids 998xxx, auth_uid …0981–…0989): hogar H (998001) con A admin. A es dueño de K (dashboard) y de KA (sin
-- dashboard), ve KV (dashboard, solo lectura, de B) y es dueño de la lista L (dashboard). Hogar O (998002) de B con
-- su calendario KO (A lo tiene con dashboard y edición, pero es de otro hogar). Pantalla D (cuenta 998004).
--
-- PS1 al vincular, la pantalla tiene K y L (no KA sin dashboard, ni KV sin edición, ni KO de otro hogar), con
--     calendar_user / task_list_user viewer y dashboard = true.
-- PS2 la pantalla lee con su JWT: GET /event?dashboard=true y GET /task?dashboard=true ya no salen vacíos (y no
--     traen lo de KA).
-- PS3 una selección hecha a mano (solo L) se respeta: fn_display_seed_selection no añade nada.
-- PS4 backfill: una pantalla sin nada elegido recibe la selección al volver a llamar a fn_display_seed_selection.
-- PS5 grants: authenticated y anon no ejecutan fn_display_seed_selection.
-- Al final, limpieza y 'ok PS-clean'.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'pantalla_seleccion_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regprocedure('public.fn_display_seed_selection(bigint)') is null then
        raise exception 'pantalla_seleccion_check: 0058 no está aplicada';
    end if;
end $$;

create function pg_temp.clean() returns void
language plpgsql as $$
begin
    set local session_replication_role = replica;
    delete from home_display_link where home_id in (998001, 998002);
    delete from home_display where home_id in (998001, 998002);
    delete from task where task_list_id in (998001);
    delete from task_list_user where task_list_id in (998001);
    delete from task_list where id in (998001);
    delete from event where calendar_id between 998001 and 998004;
    delete from calendar_user where calendar_id between 998001 and 998004;
    delete from calendar where id between 998001 and 998004;
    delete from membership_permission where home_membership_id in
        (select id from home_membership where home_id in (998001, 998002));
    delete from home_member where home_id in (998001, 998002);
    delete from home_membership where home_id in (998001, 998002);
    update app_user set default_home_id = null where id between 998001 and 998009;
    delete from home where id in (998001, 998002);
    delete from app_user where id between 998001 and 998009;
    delete from auth.users where id::text like '00000000-0000-4000-8000-00000000098%';
end $$;

create function pg_temp.as_user(p_n int) returns void
language sql as $$
    select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-00000000098' || p_n, false)
$$;

select pg_temp.clean();

-- ── Fixture ──
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-000000000981', 'ps-a@check.homita.example', '{"name":"PS-A"}'),
    ('00000000-0000-4000-8000-000000000982', 'ps-b@check.homita.example', '{"name":"PS-B"}'),
    ('00000000-0000-4000-8000-000000000984', 'ps-d@check.homita.example', '{"name":"PS-D"}');
insert into app_user (id, auth_uid, name, email) values
    (998001, '00000000-0000-4000-8000-000000000981', 'PS-A', 'ps-a@check.homita.example'),
    (998002, '00000000-0000-4000-8000-000000000982', 'PS-B', 'ps-b@check.homita.example'),
    (998004, '00000000-0000-4000-8000-000000000984', 'PS-D', 'ps-d@check.homita.example');
set session_replication_role = default;

begin;
insert into home (id, name, status, is_personal, created_by) values
    (998001, 'PS-Hogar H', 'active', false, 998001),
    (998002, 'PS-Hogar O', 'active', false, 998002);
insert into home_membership (home_id, app_user_id, role) values
    (998001, 998001, 'admin'), (998001, 998002, 'member'), (998002, 998002, 'admin'), (998002, 998001, 'member');
update app_user set default_home_id = 998001 where id in (998001, 998002);
insert into calendar (id, name, token, home_id) values
    (998001, 'PS-K', 'ps-token-998001', 998001),
    (998002, 'PS-KA', 'ps-token-998002', 998001),
    (998003, 'PS-KV', 'ps-token-998003', 998001),
    (998004, 'PS-KO', 'ps-token-998004', 998002);
insert into calendar_user (calendar_id, user_id, role, widget, dashboard, can_edit, home_id) values
    (998001, 998001, 'owner', true, true, false, 998001),
    (998002, 998001, 'owner', true, false, false, 998001),
    (998003, 998002, 'owner', true, true, false, 998001),
    (998003, 998001, 'viewer', true, true, false, 998001),
    (998004, 998002, 'owner', true, true, false, 998002),
    (998004, 998001, 'viewer', true, true, true, 998002);
insert into event (calendar_id, title, date_at) values
    (998001, 'PS-Dentista', (now() at time zone 'UTC')::date + time '18:00'),
    (998002, 'PS-Oculto', (now() at time zone 'UTC')::date + time '19:00');
insert into task_list (id, name, token, home_id) values (998001, 'PS-L', 'ps-tl-998001', 998001);
insert into task_list_user (task_list_id, user_id, role, dashboard, home_id) values (998001, 998001, 'owner', true, 998001);
insert into task (task_list_id, title) values (998001, 'PS-Basura');
commit;

-- ── PS1: vincular (claim como A, complete como la Edge) ──
do $$
declare
    v_start json;
    v_link bigint;
    v_display bigint;
begin
    perform pg_temp.as_user(1);
    v_start := fn_display_link_start();
    perform fn_display_link_claim(998001, v_start->>'code', 'PS-Salón');
    select id into v_link from home_display_link where code_hash = fn_display_hash(v_start->>'code');
    v_display := (fn_display_link_complete(v_link, '00000000-0000-4000-8000-000000000984', '{}'::jsonb)->>'display_id')::bigint;
    if array(select calendar_id from home_display_calendar where display_id = v_display order by 1) <> array[998001::bigint] then
        raise exception 'pantalla_seleccion PS1: calendarios de la pantalla %',
            array(select calendar_id from home_display_calendar where display_id = v_display order by 1);
    end if;
    if array(select task_list_id from home_display_task_list where display_id = v_display) <> array[998001::bigint] then
        raise exception 'pantalla_seleccion PS1: listas de la pantalla';
    end if;
    if not exists (select 1 from calendar_user where calendar_id = 998001 and user_id = 998004 and role = 'viewer' and dashboard)
       or not exists (select 1 from task_list_user where task_list_id = 998001 and user_id = 998004 and role = 'viewer' and dashboard)
       or exists (select 1 from calendar_user where user_id = 998004 and calendar_id <> 998001) then
        raise exception 'pantalla_seleccion PS1: ACL de la pantalla';
    end if;
    raise notice 'ok PS1: la pantalla empieza con el dashboard editable de quien la vincula';
end $$;

-- ── PS2: lectura con el JWT de la pantalla ──
select pg_temp.as_user(4);
set role authenticated;
do $$
declare
    v_events json := get_events(p_start_date := ((now() at time zone 'UTC')::date)::text,
                                p_end_date := ((now() at time zone 'UTC')::date + 1)::text,
                                p_routine := false, p_dashboard := true);
    v_tasks json := get_tasks(p_dashboard := true);
begin
    if json_array_length(v_events) <> 1 or v_events->0->>'title' <> 'PS-Dentista' then
        raise exception 'pantalla_seleccion PS2: eventos de la pantalla %', v_events;
    end if;
    if json_array_length(v_tasks) <> 1 or v_tasks->0->>'title' <> 'PS-Basura' then
        raise exception 'pantalla_seleccion PS2: tareas de la pantalla %', v_tasks;
    end if;
    raise notice 'ok PS2: la pantalla ve sus eventos y tareas';
end $$;
reset role;

-- ── PS3 / PS4 ──
do $$
declare v_display bigint := (select id from home_display where home_id = 998001 and revoked_at is null);
begin
    perform pg_temp.as_user(1);
    perform fn_display_update(998001, v_display, 'PS-Salón', null, array[]::bigint[], array[998001]);
    perform fn_display_seed_selection(v_display);
    if exists (select 1 from home_display_calendar where display_id = v_display) then
        raise exception 'pantalla_seleccion PS3: se pisó una selección hecha a mano';
    end if;
    raise notice 'ok PS3: una selección hecha a mano se respeta';

    perform fn_display_update(998001, v_display, 'PS-Salón', null, array[]::bigint[], array[]::bigint[]);
    perform fn_display_seed_selection(v_display);
    if not exists (select 1 from home_display_calendar where display_id = v_display and calendar_id = 998001)
       or not exists (select 1 from home_display_task_list where display_id = v_display and task_list_id = 998001) then
        raise exception 'pantalla_seleccion PS4: el backfill no dio selección a una pantalla vacía';
    end if;
    raise notice 'ok PS4: una pantalla sin selección la recibe';
end $$;

-- ── PS5 ──
do $$
begin
    if has_function_privilege('authenticated', 'public.fn_display_seed_selection(bigint)', 'EXECUTE')
       or has_function_privilege('anon', 'public.fn_display_seed_selection(bigint)', 'EXECUTE') then
        raise exception 'pantalla_seleccion PS5: fn_display_seed_selection expuesta';
    end if;
    raise notice 'ok PS5: fn_display_seed_selection solo para el servidor';
end $$;

select pg_temp.clean();
do $$ begin raise notice 'ok PS-clean'; end $$;

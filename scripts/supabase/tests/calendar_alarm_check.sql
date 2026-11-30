-- calendar_alarm_check.sql — Aviso efectivo y «sin aviso» (0056_calendario_tipos.sql, §3 del plan).
-- Solo BD local, con 0056 aplicada:  psql -v ON_ERROR_STOP=1 -f calendar_alarm_check.sql
-- Cada bloque DO emite 'ok ALx: …' o aborta con 'calendar_alarm ALx: …'.
--
-- Fixture (ids 987xxx, auth_uid …0ca301–…0ca303): hogar H (987001) con A admin (owner de los
-- calendarios), B adult (viewer con edición en todos) y C admin SIN fila en calendar_user.
--   K1 general sin defaults · K2 birthday (tipo: alarm 0) · K3 general con defaults {"alarm": 15}
--   K4 general con defaults {"alarm": null}
--
-- AL1  tabla de verdad de fn_event_alarm_effective (8 pasos), y create_event(p_alarm) no escribe event.alarm.
-- AL2  get_events y get_event_detail: alarm efectivo y alarm_source type | calendar | event.
-- AL3  un segundo miembro (B) hereda el aviso sin fila propia.
-- AL4  la anulación propia gana (set_event_alarm de B) y no cambia lo de A.
-- AL5  alarm_off: (null, 'own'); set_event_alarm(null) vuelve a heredar; alarm_off con alarm → 400.
-- AL6  admin sin ACL (C) no hereda: (null, null).
-- AL7  anti-fijado: update con el alarm heredado no crea fila; otro valor sí; null conserva alarm_off;
--      sin alarm borra la anulación propia (Q-3).
-- AL8  rutinas sin herencia (aunque el calendario tenga aviso de tipo/defaults).
-- AL8b rematerializar una rutina no pisa notes/details/all_day de sus eventos (A6).
-- AL-clean 0 filas scratch al terminar.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_alarm_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type') is null then
        raise exception 'calendar_alarm_check: 0056 no está aplicada';
    end if;
end $$;

create function pg_temp.clean() returns void
language plpgsql as $$
begin
    set local session_replication_role = replica;
    delete from event_user where user_id between 987001 and 987003
       or event_id in (select id from event where calendar_id between 987001 and 987009);
    delete from routine_event_alarm where user_id between 987001 and 987003;
    delete from routine_user where user_id between 987001 and 987003;
    delete from routine_exception where routine_id in (select id from routine where calendar_id between 987001 and 987009);
    delete from event where calendar_id between 987001 and 987009;
    delete from routine where calendar_id between 987001 and 987009;
    delete from calendar_user where calendar_id between 987001 and 987009;
    delete from calendar where id between 987001 and 987009;
    delete from person where home_id = 987001;
    delete from home_member where home_id = 987001;
    delete from membership_permission where home_membership_id between 987001 and 987003;
    delete from home_membership where home_id = 987001;
    delete from audit_log where home_id = 987001;
    update app_user set default_home_id = null where id between 987001 and 987003;
    delete from home where id = 987001;
    delete from app_user where id between 987001 and 987003;
    delete from auth.users where id::text like '00000000-0000-4000-8000-0000000ca3%';
end $$;

create function pg_temp.expect_err(p_label text, p_sql text, p_msg text, p_state text) returns void
language plpgsql as $$
begin
    begin
        execute p_sql;
    exception when others then
        if sqlerrm <> p_msg or sqlstate <> p_state then
            raise exception 'calendar_alarm %: % [%] (esperado % [%])', p_label, sqlerrm, sqlstate, p_msg, p_state;
        end if;
        return;
    end;
    raise exception 'calendar_alarm %: no falló: %', p_label, p_sql;
end $$;

create function pg_temp.as_user(p_n int) returns void
language sql as $$
    select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000ca3' || lpad(p_n::text, 2, '0'), true),
           set_config('request.headers', '{}', true)
$$;

-- (alarm, alarm_source) de un evento en get_events (rango que lo contiene) y en get_event_detail;
-- error si difieren entre sí.
create function pg_temp.eff(p_event bigint) returns text
language plpgsql as $$
declare
    v_list text;
    v_det text;
begin
    select coalesce(x->>'alarm', '-') || '/' || coalesce(x->>'alarm_source', '-') into v_list
    from json_array_elements(get_events(p_start_date => '2026-01-01 00:00:00', p_end_date => '2026-12-31 23:59:59',
                                        p_timezone => 'UTC')) x
    where (x->>'id')::bigint = p_event;
    select coalesce(d->>'alarm', '-') || '/' || coalesce(d->>'alarm_source', '-') into v_det
    from (select get_event_detail(p_event)::jsonb as d) s;
    if v_list is distinct from v_det then
        raise exception 'calendar_alarm: lista % ≠ detalle % (evento %)', v_list, v_det, p_event;
    end if;
    return v_det;
end $$;

select pg_temp.clean();

-- ── Fixture ──
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca301', 'al-a@check.homita.example', '{"name":"AL-A"}'),
    ('00000000-0000-4000-8000-0000000ca302', 'al-b@check.homita.example', '{"name":"AL-B"}'),
    ('00000000-0000-4000-8000-0000000ca303', 'al-c@check.homita.example', '{"name":"AL-C"}');
insert into app_user (id, auth_uid, name, email) values
    (987001, '00000000-0000-4000-8000-0000000ca301', 'AL-A', 'al-a@check.homita.example'),
    (987002, '00000000-0000-4000-8000-0000000ca302', 'AL-B', 'al-b@check.homita.example'),
    (987003, '00000000-0000-4000-8000-0000000ca303', 'AL-C', 'al-c@check.homita.example');
set session_replication_role = default;

begin;
insert into home (id, name, status, is_personal, created_by) values (987001, 'AL-Hogar', 'active', false, 987001);
insert into home_membership (id, home_id, app_user_id, role) values
    (987001, 987001, 987001, 'admin'),
    (987002, 987001, 987002, 'member'),
    (987003, 987001, 987003, 'admin');
update app_user set default_home_id = 987001 where id between 987001 and 987003;
insert into calendar (id, name, color, token, home_id, type, defaults) values
    (987001, 'AL-K1', '#111111', 'al-tok-1', 987001, 'general', '{}'),
    (987002, 'AL-K2', '#222222', 'al-tok-2', 987001, 'birthday', '{}'),
    (987003, 'AL-K3', '#333333', 'al-tok-3', 987001, 'general', '{"alarm": 15}'),
    (987004, 'AL-K4', '#444444', 'al-tok-4', 987001, 'birthday', '{"alarm": null}');
insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id, can_edit)
select k, u, case when u = 987001 then 'owner'::user_role else 'viewer'::user_role end, true, true, 987001, u = 987002
from generate_series(987001, 987004) k, (values (987001), (987002)) v(u);
commit;
select fn_seed_kind_permissions(987002, 'adult');

create temp table al_ids (k text primary key, id bigint not null);

-- ── AL1: tabla de verdad ──
do $$
declare
    r record;
    v text;
begin
    for r in select * from (values
        -- routine_id, acl, eu_alarm, eu_off, ev_alarm, cal_def, type_def, esperado
        (1::bigint, true, 10, false, 99, '{"alarm": 5}'::jsonb, '{"alarm": 0}'::jsonb, '10/own'),
        (1::bigint, true, null::int, false, 99, '{"alarm": 5}', '{"alarm": 0}', '-/-'),
        (null, true, 10, true, 99, '{"alarm": 5}', '{"alarm": 0}', '10/own'),
        (null, true, null, true, 99, '{"alarm": 5}', '{"alarm": 0}', '-/own'),
        (null, false, null, false, 99, '{"alarm": 5}', '{"alarm": 0}', '-/-'),
        (null, true, null, false, 99, '{"alarm": 5}', '{"alarm": 0}', '99/event'),
        (null, true, null, false, null, '{"alarm": 5}', '{"alarm": 0}', '5/calendar'),
        (null, true, null, false, null, '{"alarm": null}', '{"alarm": 0}', '-/calendar'),
        (null, true, null, false, null, '{}', '{"alarm": 0}', '0/type'),
        (null, true, null, false, null, '{}', '{}', '-/-'),
        (null, true, null, null, null, null, null, '-/-')
    ) t(rid, acl, eua, euo, eva, cd, td, exp) loop
        select coalesce(f.alarm::text, '-') || '/' || coalesce(f.source, '-') into v
        from fn_event_alarm_effective(r.rid, r.acl, r.eua, r.euo, r.eva, r.cd, r.td) f;
        if v <> r.exp then
            raise exception 'calendar_alarm AL1: % → % (esperado %)', r, v, r.exp;
        end if;
    end loop;
    perform pg_temp.as_user(1);
    insert into al_ids values ('e1', (create_event(987001, 'AL-E1', '2026-05-01 10:00:00', 30, null)::jsonb->>'id')::bigint);
    if (select alarm from event where id = (select id from al_ids where k = 'e1')) is not null then
        raise exception 'calendar_alarm AL1: create_event(p_alarm) escribió event.alarm';
    end if;
    raise notice 'ok AL1: tabla de verdad de los 8 pasos; p_alarm sigue siendo la alarma propia (no event.alarm)';
end $$;

-- ── AL2: niveles en lista y detalle ──
do $$
declare
    v_k2 bigint; v_k3 bigint; v_k4 bigint; v_ev bigint; v_k1 bigint;
begin
    perform pg_temp.as_user(1);
    v_k2 := (create_event(987002, 'AL-K2', '2026-05-02 00:00:00', null, null, null, null, '', null, null, '{"name": "X"}'::jsonb)::jsonb->>'id')::bigint;
    v_k3 := (create_event(987003, 'AL-K3', '2026-05-03 10:00:00', null, null)::jsonb->>'id')::bigint;
    v_k4 := (create_event(987004, 'AL-K4', '2026-05-04 00:00:00', null, null, null, null, '', null, null, '{"name": "Y"}'::jsonb)::jsonb->>'id')::bigint;
    v_ev := (create_event(987002, 'AL-Ev', '2026-05-05 00:00:00', null, null, null, null, '', null, null, '{"name": "Z"}'::jsonb, 60)::jsonb->>'id')::bigint;
    v_k1 := (create_event(987001, 'AL-K1', '2026-05-06 10:00:00', null, null)::jsonb->>'id')::bigint;
    insert into al_ids values ('k2', v_k2), ('k3', v_k3), ('k4', v_k4), ('ev', v_ev), ('k1', v_k1);
    if pg_temp.eff(v_k2) <> '0/type' or pg_temp.eff(v_k3) <> '15/calendar' or pg_temp.eff(v_k4) <> '-/calendar'
       or pg_temp.eff(v_ev) <> '60/event' or pg_temp.eff(v_k1) <> '-/-'
       or pg_temp.eff((select id from al_ids where k = 'e1')) <> '30/own' then
        raise exception 'calendar_alarm AL2: % % % % % %', pg_temp.eff(v_k2), pg_temp.eff(v_k3), pg_temp.eff(v_k4),
            pg_temp.eff(v_ev), pg_temp.eff(v_k1), pg_temp.eff((select id from al_ids where k = 'e1'));
    end if;
    if (get_event_detail(v_ev)::jsonb->>'event_alarm')::int is distinct from 60 then
        raise exception 'calendar_alarm AL2: event_alarm';
    end if;
    raise notice 'ok AL2: alarm efectivo y alarm_source type/calendar/event/own en get_events y get_event_detail';
end $$;

-- ── AL3: segundo miembro hereda ──
do $$
begin
    perform pg_temp.as_user(2);
    if pg_temp.eff((select id from al_ids where k = 'k2')) <> '0/type'
       or pg_temp.eff((select id from al_ids where k = 'k3')) <> '15/calendar'
       or pg_temp.eff((select id from al_ids where k = 'ev')) <> '60/event'
       or pg_temp.eff((select id from al_ids where k = 'e1')) <> '-/-' then
        raise exception 'calendar_alarm AL3: B no hereda';
    end if;
    raise notice 'ok AL3: un segundo miembro hereda el aviso (sin fila propia); la alarma propia de A no se reparte';
end $$;

-- ── AL4: la propia gana ──
do $$
declare
    v_ev bigint := (select id from al_ids where k = 'ev');
begin
    perform pg_temp.as_user(2);
    perform set_event_alarm(v_ev, 5, 'UTC');
    if pg_temp.eff(v_ev) <> '5/own' then
        raise exception 'calendar_alarm AL4: B %', pg_temp.eff(v_ev);
    end if;
    perform pg_temp.as_user(1);
    if pg_temp.eff(v_ev) <> '60/event' then
        raise exception 'calendar_alarm AL4: A %', pg_temp.eff(v_ev);
    end if;
    raise notice 'ok AL4: la anulación propia gana al aviso del evento y no cambia lo que ve otro miembro';
end $$;

-- ── AL5: alarm_off ──
do $$
declare
    v_ev bigint := (select id from al_ids where k = 'ev');
begin
    perform pg_temp.as_user(2);
    perform set_event_alarm(v_ev, null, 'UTC', true);
    if pg_temp.eff(v_ev) <> '-/own'
       or (select row(alarm, alarm_off)::text from event_user where event_id = v_ev and user_id = 987002) <> '(,t)' then
        raise exception 'calendar_alarm AL5: alarm_off %', pg_temp.eff(v_ev);
    end if;
    perform pg_temp.expect_err('AL5', format('select set_event_alarm(%s, 10, %L, true)', v_ev, 'UTC'),
        'Alarm must be null when alarm_off is true', 'P0001');
    perform set_event_alarm(v_ev, null, 'UTC');
    if pg_temp.eff(v_ev) <> '60/event' or exists (select 1 from event_user where event_id = v_ev and user_id = 987002) then
        raise exception 'calendar_alarm AL5: null no vuelve a heredar %', pg_temp.eff(v_ev);
    end if;
    raise notice 'ok AL5: alarm_off = sin aviso (null/own); set_event_alarm(null) vuelve a heredar; alarm_off con alarm → 400';
end $$;

-- ── AL6: admin sin ACL ──
do $$
begin
    perform pg_temp.as_user(3);
    if pg_temp.eff((select id from al_ids where k = 'k2')) <> '-/-'
       or pg_temp.eff((select id from al_ids where k = 'ev')) <> '-/-'
       or pg_temp.eff((select id from al_ids where k = 'k3')) <> '-/-' then
        raise exception 'calendar_alarm AL6: el admin sin ACL hereda';
    end if;
    raise notice 'ok AL6: admin sin fila en calendar_user ve el evento sin aviso heredado (null/null)';
end $$;

-- ── AL7: anti-fijado ──
do $$
declare
    v_ev bigint := (select id from al_ids where k = 'ev');
    v_k3 bigint := (select id from al_ids where k = 'k3');
begin
    perform pg_temp.as_user(2);
    -- cliente viejo: relee alarm 60 (heredado) y lo reenvía al editar
    perform update_event(v_ev, 'AL-Ev', '2026-05-05 00:00:00', 60, null, 'UTC');
    if exists (select 1 from event_user where event_id = v_ev and user_id = 987002) or pg_temp.eff(v_ev) <> '60/event' then
        raise exception 'calendar_alarm AL7: el heredado se fijó como propio';
    end if;
    perform update_event(v_k3, 'AL-K3', '2026-05-03 10:00:00', 15, null, 'UTC');
    if exists (select 1 from event_user where event_id = v_k3 and user_id = 987002) then
        raise exception 'calendar_alarm AL7: el heredado del calendario se fijó';
    end if;
    -- otro valor sí crea anulación propia
    perform update_event(v_ev, 'AL-Ev', '2026-05-05 00:00:00', 61, null, 'UTC');
    if pg_temp.eff(v_ev) <> '61/own' then
        raise exception 'calendar_alarm AL7: 61 no es propio';
    end if;
    -- sin alarm: borra la anulación (Q-3)
    perform update_event(v_ev, 'AL-Ev', '2026-05-05 00:00:00', null, null, 'UTC');
    if pg_temp.eff(v_ev) <> '60/event' then
        raise exception 'calendar_alarm AL7: null no borró la anulación';
    end if;
    -- con alarm_off, un cliente viejo que leyó null no lo reactiva
    perform set_event_alarm(v_ev, null, 'UTC', true);
    perform update_event(v_ev, 'AL-Ev', '2026-05-05 00:00:00', null, null, 'UTC');
    if pg_temp.eff(v_ev) <> '-/own' then
        raise exception 'calendar_alarm AL7: update sin alarm perdió alarm_off';
    end if;
    -- set_event_alarm sí puede fijar un propio igual al heredado
    perform set_event_alarm(v_ev, 60, 'UTC');
    if (select row(alarm, alarm_off)::text from event_user where event_id = v_ev and user_id = 987002) <> '(60,f)' then
        raise exception 'calendar_alarm AL7: set_event_alarm no fijó 60';
    end if;
    -- event_alarm: el aviso del evento se cambia con la clave nueva y se borra con _set
    perform pg_temp.as_user(1);
    perform update_event(v_ev, 'AL-Ev', '2026-05-05 00:00:00', null, null, 'UTC', null, false, null, null, null, false,
                         null, false, null, 90, true);
    if pg_temp.eff(v_ev) <> '90/event' then
        raise exception 'calendar_alarm AL7: event_alarm 90 %', pg_temp.eff(v_ev);
    end if;
    perform update_event(v_ev, 'AL-Ev', '2026-05-05 00:00:00', null, null, 'UTC', null, false, null, null, null, false,
                         null, false, null, null, true);
    if pg_temp.eff(v_ev) <> '0/type' then
        raise exception 'calendar_alarm AL7: event_alarm borrado %', pg_temp.eff(v_ev);
    end if;
    raise notice 'ok AL7: anti-fijado (alarm = heredado no crea fila), null conserva alarm_off, sin alarm borra la anulación; event_alarm con _set';
end $$;

-- ── AL8 / AL8b: rutinas ──
do $$
declare
    v_ev bigint;
    v jsonb;
    v_d date := (now() at time zone 'UTC')::date + 5;
begin
    insert into routine (id, calendar_id, title, frequency, "interval", days, time, start_date, end_date, active, available_from)
    values (987001, 987002, 'AL-Rutina', 'daily', 1, '[]'::jsonb, '09:30', (now() at time zone 'UTC')::date,
            null, true, (now() at time zone 'UTC') - interval '1 day');
    perform fn_materialize_one(987001, 'UTC', false);
    select id into v_ev from event where routine_id = 987001 and routine_date = v_d;
    if v_ev is null then
        raise exception 'calendar_alarm AL8: la rutina no materializó %', v_d;
    end if;
    perform pg_temp.as_user(1);
    v := get_event_detail(v_ev)::jsonb;
    if v->'alarm' <> 'null'::jsonb or v->'alarm_source' <> 'null'::jsonb then
        raise exception 'calendar_alarm AL8: rutina hereda %', v;
    end if;
    perform set_event_alarm(v_ev, 20, 'UTC');
    v := get_event_detail(v_ev)::jsonb;
    if (v->>'alarm')::int is distinct from 20 or v->>'alarm_source' <> 'own'
       or not exists (select 1 from routine_event_alarm where routine_id = 987001 and user_id = 987001 and alarm = 20) then
        raise exception 'calendar_alarm AL8: alarma de rutina %', v;
    end if;
    -- alarm_off en rutina = null (fn_apply_event_alarm de siempre)
    perform set_event_alarm(v_ev, null, 'UTC', true);
    if exists (select 1 from event_user where event_id = v_ev and alarm_off) then
        raise exception 'calendar_alarm AL8: alarm_off en rutina';
    end if;
    raise notice 'ok AL8: rutinas sin herencia (null/null), su alarma propia como siempre; alarm_off = null';

    -- AL8b: campos nuevos en un evento de rutina y rematerialización (reconcile)
    perform update_event(v_ev, 'AL-Rutina', to_char(v_d, 'YYYY-MM-DD') || ' 09:30:00', null, null, 'UTC', null, false,
                         true, null, null, false, 'nota rutina', true, '{"name": "R", "k": "v"}'::jsonb);
    update routine set title = 'AL-Rutina 2' where id = 987001;
    perform fn_materialize_one(987001, 'UTC', true);
    if (select row(all_day, notes, details)::text from event where id = v_ev) <> row(true, 'nota rutina', '{"name": "R", "k": "v"}'::jsonb)::text then
        raise exception 'calendar_alarm AL8b: la materialización pisó los campos nuevos %',
            (select row(all_day, notes, details, title)::text from event where id = v_ev);
    end if;
    raise notice 'ok AL8b: rematerializar la rutina no pisa all_day/notes/details de sus eventos (A6 se mantiene)';
end $$;

-- ── AL-clean ──
select pg_temp.clean();
do $$
begin
    if exists (select 1 from app_user where id between 987001 and 987003)
       or exists (select 1 from home where id = 987001)
       or exists (select 1 from calendar where id between 987001 and 987009) then
        raise exception 'calendar_alarm AL-clean: quedan filas scratch';
    end if;
    raise notice 'ok AL-clean: 0 filas scratch';
end $$;

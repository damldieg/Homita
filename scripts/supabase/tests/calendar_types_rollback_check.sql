-- calendar_types_rollback_check.sql — rollback_0056.sql (change calendario-tipos-base). Solo BD local, con 0056
-- aplicada. ci.sh sustituye `-- @ROLLBACK:<fichero>@` por scripts/supabase/rollback/<fichero> (por stdin).
-- El rollback se CONFIRMA de verdad: tras este check la BD queda sin 0056 hasta que se reaplique
-- (calendar_types_reapply_check.sql).
--
-- RCT1 sin calendar_type, sin columnas nuevas (event, event_user, calendar) y sin helpers de 0056.
-- RCT2 md5(pg_get_functiondef) de las 11 funciones = constantes del reset 0001-0055 (T1; DEPLOY_0056.md P1).
-- RCT3 ACL (proacl) de las 11 funciones = constantes del reset 0001-0055.
-- RCT4 llamadas con la aridad vieja (create_calendar 4, create_event 5/6, update_event 6/8, set_event_alarm 3,
--      get_events, get_event_detail, get_calendars) funcionan; D4 ya no crea calendario (create_home y alta).
-- RCT5 una segunda ejecución del rollback no falla y no cambia nada.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_types_rollback_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type') is null then
        raise exception 'calendar_types_rollback_check: 0056 no está aplicada';
    end if;
end $$;

-- Constantes del reset 0001-0055 (firma, md5 de pg_get_functiondef, proacl).
create temp table rct_expected (sig text primary key, md5 text not null, acl text not null);
insert into rct_expected values
    ('create_calendar(text,text,boolean,boolean)', 'd979a40b0716e782cd98c7450ca7231d', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'),
    ('create_event(bigint,text,text,integer,jsonb,text)', 'a30acbdeb340d979dc10ae05a80ba64f', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'),
    ('create_home(text,text)', 'b1d6768fa6a88cdd312b65a32b6ad827', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'),
    ('fn_apply_event_alarm(bigint,bigint,date,integer,bigint)', '0e89f6b2670fb79b53bc226b74fbd9dd', '{postgres=X/postgres,service_role=X/postgres}'),
    ('fn_auth_user_created()', '8dc3b7ec02c6c88e16d410ddb59421f1', '{postgres=X/postgres,service_role=X/postgres}'),
    ('get_calendars()', '2310d61ec6707943964f749deacdcba9', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'),
    ('get_event_detail(bigint)', 'f451cc2ced52bb2bb241f73d6d5af338', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'),
    ('get_events(text,text,boolean,text,boolean,bigint,bigint,text,integer,integer,text,boolean)', '2a2acebed2efcb7ec31d9dfac4bb4224', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'),
    ('set_event_alarm(bigint,integer,text)', '843c8ba688a94d41679ee27fec4fc566', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'),
    ('update_calendar(bigint,text,text,boolean,boolean)', 'd83144a23238659bdfaa3123b39ba780', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'),
    ('update_event(bigint,text,text,integer,jsonb,text,text,boolean)', '75b9b42ff7dc08f1563dc34c1617aa33', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}');

create function pg_temp.actual() returns table (sig text, md5 text, acl text)
language sql as $$
    select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), coalesce(p.proacl::text, 'NULL')
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('create_event', 'update_event', 'set_event_alarm', 'create_calendar', 'update_calendar',
                        'get_calendars', 'get_events', 'get_event_detail', 'create_home', 'fn_auth_user_created',
                        'fn_apply_event_alarm')
$$;

create function pg_temp.state() returns text
language plpgsql as $$
declare
    v text;
begin
    if to_regclass('public.calendar_type') is not null then
        return 'calendar_type existe';
    end if;
    select string_agg(table_name || '.' || column_name, ', ') into v
    from information_schema.columns
    where table_schema = 'public'
      and ((table_name = 'event' and column_name in ('all_day', 'recurrence', 'recurrence_until', 'notes', 'details', 'alarm'))
        or (table_name = 'event_user' and column_name = 'alarm_off')
        or (table_name = 'calendar' and column_name in ('type', 'defaults')));
    if v is not null then
        return 'columnas: ' || v;
    end if;
    select string_agg(p.oid::regprocedure::text, ', ') into v
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('fn_calendar_defaults', 'fn_validate_calendar_defaults', 'fn_validate_event_details',
                        'fn_render_event_title', 'fn_event_alarm_effective', 'fn_event_occurrence_of',
                        'fn_apply_event_alarm_own', 'fn_share_calendar_with_home', 'fn_create_default_calendars');
    if v is not null then
        return 'helpers: ' || v;
    end if;
    return null;
end $$;

create function pg_temp.diff() returns text
language sql as $$
    select string_agg(coalesce(e.sig, a.sig) || ' esperado ' || coalesce(e.md5, '-') || ' ' || coalesce(e.acl, '-')
                      || ' actual ' || coalesce(a.md5, '-') || ' ' || coalesce(a.acl, '-'), '; ')
    from rct_expected e full join pg_temp.actual() a on a.sig = e.sig
    where e.sig is null or a.sig is null or e.md5 <> a.md5 or e.acl <> a.acl
$$;

\echo '-- rollback_0056 (primera ejecución)'
-- @ROLLBACK:rollback_0056.sql@

do $$
declare
    v text := pg_temp.state();
begin
    if v is not null then
        raise exception 'calendar_types_rollback RCT1: %', v;
    end if;
    raise notice 'ok RCT1: sin calendar_type, sin columnas nuevas y sin helpers de 0056';
end $$;

do $$
declare
    v text;
begin
    select string_agg(e.sig || ' ' || coalesce(a.md5, '-'), '; ') into v
    from rct_expected e left join pg_temp.actual() a on a.sig = e.sig
    where a.md5 is distinct from e.md5;
    if v is not null or (select count(*) from pg_temp.actual()) <> 11 then
        raise exception 'calendar_types_rollback RCT2: md5 distinto: %', coalesce(v, pg_temp.diff());
    end if;
    raise notice 'ok RCT2: md5 de las 11 funciones = constantes del reset 0001-0055';
end $$;

do $$
declare
    v text := pg_temp.diff();
begin
    if v is not null then
        raise exception 'calendar_types_rollback RCT3: %', v;
    end if;
    raise notice 'ok RCT3: ACL de las 11 funciones = constantes del reset 0001-0055';
end $$;

-- ── RCT4: aridad vieja y D4 inactivo (fixture 988xxx, se limpia al final) ──
create function pg_temp.clean() returns void
language plpgsql as $$
declare v_ids bigint[] := array(select id from app_user where id = 988001 or email like 'rct-%@check.homita.example');
begin
    set local session_replication_role = replica;
    delete from event_user where user_id = any (v_ids);
    delete from event where calendar_id in (select id from calendar where home_id in
        (select id from home where id = 988001 or created_by = any (v_ids)));
    delete from calendar_user where calendar_id in (select id from calendar where home_id in
        (select id from home where id = 988001 or created_by = any (v_ids)));
    delete from calendar where home_id in (select id from home where id = 988001 or created_by = any (v_ids));
    delete from person where user_id = any (v_ids);
    delete from home_member where app_user_id = any (v_ids) or created_by = any (v_ids);
    delete from audit_log where home_id in (select id from home where id = 988001 or created_by = any (v_ids));
    delete from membership_permission where home_membership_id in (select id from home_membership where app_user_id = any (v_ids));
    delete from home_membership where app_user_id = any (v_ids);
    update app_user set default_home_id = null where id = any (v_ids);
    delete from home where id = 988001 or created_by = any (v_ids);
    delete from app_user where id = any (v_ids);
    delete from auth.users where email like 'rct-%@check.homita.example';
end $$;
select pg_temp.clean();
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca401', 'rct-a@check.homita.example', '{"name":"RCT-A"}');
insert into app_user (id, auth_uid, name, email) values
    (988001, '00000000-0000-4000-8000-0000000ca401', 'RCT-A', 'rct-a@check.homita.example');
set session_replication_role = default;
begin;
insert into home (id, name, status, is_personal, created_by) values (988001, 'RCT-Hogar', 'active', false, 988001);
insert into home_membership (home_id, app_user_id, role) values (988001, 988001, 'admin');
update app_user set default_home_id = 988001 where id = 988001;
commit;

do $$
declare
    v_cal bigint;
    v jsonb;
    v_home bigint;
    n0 bigint;
begin
    perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000ca401', true);
    perform set_config('request.headers', '{}', true);
    v_cal := (create_calendar('RCT-C', '#123123', true, true)::jsonb->>'id')::bigint;
    v := create_event(v_cal, 'RCT-E', '2026-05-05 10:00:00', 10, null)::jsonb;
    v := create_event(v_cal, 'RCT-E2', '2026-05-05 10:00:00', null, null, '2026-05-06')::jsonb;
    v := update_event((v->>'id')::bigint, 'RCT-E2b', '2026-05-05 11:00:00', 5, null, 'UTC')::jsonb;
    v := update_event((v->>'id')::bigint, 'RCT-E2c', '2026-05-05 11:00:00', null, null, 'UTC', null, true)::jsonb;
    v := set_event_alarm((v->>'id')::bigint, 7, 'UTC')::jsonb;
    if v->>'title' <> 'RCT-E2c' or (v->>'alarm')::int is distinct from 7 or v->'end_date' <> 'null'::jsonb
       or v ? 'alarm_source' or v ? 'all_day' then
        raise exception 'calendar_types_rollback RCT4: detalle %', v;
    end if;
    if json_array_length(get_events(p_calendar_id => v_cal, p_timezone => 'UTC')) <> 2
       or (select (c->>'upcoming_event_count') from json_array_elements(get_calendars()) c where (c->>'id')::bigint = v_cal) is null
       or (select c::jsonb ? 'type' from json_array_elements(get_calendars()) c where (c->>'id')::bigint = v_cal) then
        raise exception 'calendar_types_rollback RCT4: lecturas';
    end if;
    n0 := (select count(*) from calendar);
    v_home := (create_home('RCT-Nuevo', 'Europe/Madrid')::jsonb->>'id')::bigint;
    if (select count(*) from calendar) <> n0 then
        raise exception 'calendar_types_rollback RCT4: create_home creó calendario';
    end if;
end $$;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca402', 'rct-b@check.homita.example', '{"name":"RCT-B"}');
do $$
begin
    if exists (select 1 from calendar c join home h on h.id = c.home_id
               join app_user u on u.id = h.created_by where u.email = 'rct-b@check.homita.example') then
        raise exception 'calendar_types_rollback RCT4: el alta creó calendario';
    end if;
    if not exists (select 1 from home h join app_user u on u.id = h.created_by where u.email = 'rct-b@check.homita.example') then
        raise exception 'calendar_types_rollback RCT4: el alta no creó el hogar personal';
    end if;
    raise notice 'ok RCT4: llamadas con la aridad vieja funcionan y D4 ya no crea calendario (create_home y alta)';
end $$;
select pg_temp.clean();

\echo '-- rollback_0056 (segunda ejecución)'
-- @ROLLBACK:rollback_0056.sql@

do $$
declare
    v text := coalesce(pg_temp.state(), pg_temp.diff());
begin
    if v is not null then
        raise exception 'calendar_types_rollback RCT5: %', v;
    end if;
    raise notice 'ok RCT5: segunda ejecución del rollback sin error ni cambios';
end $$;

-- calendar_types_reapply_check.sql — Reaplica 0056 sobre la BD revertida por rollback_0056 (change
-- calendario-tipos-base). Solo BD local. ci.sh sustituye `-- @MIGRATION:<fichero>@` por
-- supabase/migrations/<fichero> (por stdin).
--
-- RACT1 0056 reaplicada: calendar_type con 2 filas y md5 de las 11 funciones = constantes de 0056
--       (DEPLOY_0056.md P4).
-- RACT2 los datos existentes no cambian: mismos calendarios, todos 'general' con defaults {} y los eventos
--       como sueltos sin campos nuevos (event.alarm null, details {}).
-- CT14  aplicar 0056 sobre datos existentes no crea calendarios (count antes = después).

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_types_reapply_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type') is not null then
        raise exception 'calendar_types_reapply_check: 0056 ya está aplicada (correr tras rollback_0056)';
    end if;
end $$;

create temp table ract_before as
select (select count(*) from calendar) as calendars, (select count(*) from event) as events,
       (select md5(string_agg(id::text || ':' || name || ':' || color, ',' order by id)) from calendar) as cal_fp;

\echo '-- 0056 reaplicada'
-- @MIGRATION:0056_calendario_tipos.sql@

create temp table ract_expected (sig text primary key, md5 text not null);
insert into ract_expected values
    ('create_calendar(text,text,boolean,boolean,text,text)', 'd2225787772cdf272dd29bed2c5dc34a'),
    ('create_event(bigint,text,text,integer,jsonb,text,boolean,text,text,text,jsonb,integer,boolean)', '4fa26944a1c3422f526858b5ffdc84ad'),
    ('create_home(text,text)', '60e6e8e8da7df466981d01427f4124b5'),
    ('fn_apply_event_alarm(bigint,bigint,date,integer,bigint)', '0e89f6b2670fb79b53bc226b74fbd9dd'),
    ('fn_auth_user_created()', '3f84a363cb6e231a1ecf8934d2465592'),
    ('get_calendars()', 'd32abe447de5e0e167c24dfa42641681'),
    ('get_event_detail(bigint)', '5b9dea05c67d534c35c3fa5d6dc31ff2'),
    ('get_events(text,text,boolean,text,boolean,bigint,bigint,text,integer,integer,text,boolean)', 'cae67568e4b4fd2ab6fec79ffabdc895'),
    ('set_event_alarm(bigint,integer,text,boolean)', '2d3be23d0c10590855e930b4b6f27584'),
    ('update_calendar(bigint,text,text,boolean,boolean,jsonb)', '910be8d46ad60b2a3ece8f1b59104723'),
    ('update_event(bigint,text,text,integer,jsonb,text,text,boolean,boolean,text,text,boolean,text,boolean,jsonb,integer,boolean,boolean)', '39cad684814a7675db5a93d561e71f55');

do $$
declare
    v text;
begin
    if (select count(*) from calendar_type) <> 2 then
        raise exception 'calendar_types_reapply RACT1: calendar_type sin semilla';
    end if;
    select string_agg(coalesce(e.sig, a.sig) || ' esperado ' || coalesce(e.md5, '-') || ' actual ' || coalesce(a.md5, '-'), '; ')
    into v
    from ract_expected e
    full join (select p.oid::regprocedure::text as sig, md5(pg_get_functiondef(p.oid)) as md5
               from pg_proc p
               where p.pronamespace = 'public'::regnamespace
                 and p.proname in ('create_event', 'update_event', 'set_event_alarm', 'create_calendar', 'update_calendar',
                                   'get_calendars', 'get_events', 'get_event_detail', 'create_home',
                                   'fn_auth_user_created', 'fn_apply_event_alarm')) a on a.sig = e.sig
    where e.sig is null or a.sig is null or e.md5 <> a.md5;
    if v is not null then
        raise exception 'calendar_types_reapply RACT1: %', v;
    end if;
    raise notice 'ok RACT1: 0056 reaplicada; calendar_type sembrado y md5 de las 11 funciones = constantes de 0056';
end $$;

do $$
begin
    if exists (select 1 from calendar where type <> 'general' or defaults <> '{}'::jsonb)
       or exists (select 1 from event where all_day or recurrence is not null or recurrence_until is not null
                  or notes is not null or details <> '{}'::jsonb or alarm is not null)
       or exists (select 1 from event_user where alarm_off)
       or (select events from ract_before) <> (select count(*) from event)
       or (select cal_fp from ract_before) is distinct from
          (select md5(string_agg(id::text || ':' || name || ':' || color, ',' order by id)) from calendar) then
        raise exception 'calendar_types_reapply RACT2: los datos existentes cambiaron';
    end if;
    raise notice 'ok RACT2: datos existentes intactos (calendarios general con {}, eventos sueltos sin campos nuevos)';
    if (select calendars from ract_before) <> (select count(*) from calendar) then
        raise exception 'calendar_types_reapply CT14: % calendarios antes, % después',
            (select calendars from ract_before), (select count(*) from calendar);
    end if;
    raise notice 'ok CT14: aplicar 0056 sobre datos existentes no crea calendarios (% antes y después)',
        (select calendars from ract_before);
end $$;

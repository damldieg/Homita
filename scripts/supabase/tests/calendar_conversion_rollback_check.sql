-- calendar_conversion_rollback_check.sql — rollback_0057.sql (change calendario-tipos-conversion). Solo BD
-- local, con 0057 aplicada. ci.sh sustituye `-- @ROLLBACK:<fichero>@` por scripts/supabase/rollback/<fichero>
-- (por stdin). El rollback se CONFIRMA de verdad: tras este check la BD queda sin 0057 (tabla y funciones)
-- hasta que se reaplique (calendar_conversion_reapply_check.sql), y sin la fila '0057' de
-- supabase_migrations.schema_migrations (borrada aquí, solo BD local, para que la ida y vuelta de 0056 no
-- aborte por su guarda LIFO; la reaplicación la reinserta).
--
-- RCV1 rollback_0057 aborta con una conversión aplicada sin revertir (filas en calendar_type_conversion)
--      salvo force, y no toca nada (tabla, funciones y copia intactas).
-- RCV2 con force (copia presente) deja sin tabla ni funciones de 0057; los datos convertidos se quedan
--      como están (el calendario sigue birthday y el evento sigue yearly).
-- RCV3 una segunda ejecución no falla y no cambia nada (idempotente).
-- RCV4 rollback_0056 aborta mientras '0057' esté registrada en schema_migrations (guarda LIFO, mensaje
--      'rollback_0056: hay migraciones posteriores') y no toca 0056; al final se borra la fila '0057'
--      (solo BD local; el guard de cabecera impide correr esto fuera de loopback).
--
-- Los rollbacks que deben abortar corren con ON_ERROR_STOP desactivado: la guarda aborta la transacción y
-- el resto del fichero falla con «current transaction is aborted» hasta el commit (que hace ROLLBACK). Es
-- ruido esperado.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_conversion_rollback_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type_conversion') is null then
        raise exception 'calendar_conversion_rollback_check: 0057 no está aplicada';
    end if;
    if not exists (select 1 from supabase_migrations.schema_migrations where version = '0057') then
        raise exception 'calendar_conversion_rollback_check: la fila ''0057'' no está registrada (db reset)';
    end if;
end $$;

create function pg_temp.funcs_0057() returns int
language sql as $$
    select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('convert_calendar_type', 'revert_calendar_type_conversion',
                        'fn_calendar_fold', 'fn_calendar_title_name')
$$;

-- ── Fixture (987xxx, auth_uid …0ca301): una conversión aplicada ──
create function pg_temp.clean() returns void
language plpgsql as $$
declare v_ids bigint[] := array(select id from app_user where id = 987001 or email like 'rcv-%@check.homita.example');
begin
    set local session_replication_role = replica;
    if to_regclass('public.calendar_type_conversion') is not null then
        delete from calendar_type_conversion where calendar_id in (select id from calendar
            where home_id in (select id from home where id = 987001 or created_by = any (v_ids)));
    end if;
    delete from event_user where user_id = any (v_ids);
    delete from event where calendar_id in (select id from calendar where home_id in
        (select id from home where id = 987001 or created_by = any (v_ids)));
    delete from calendar_user where calendar_id in (select id from calendar where home_id in
        (select id from home where id = 987001 or created_by = any (v_ids)));
    delete from calendar where home_id in (select id from home where id = 987001 or created_by = any (v_ids));
    delete from home_member where app_user_id = any (v_ids) or created_by = any (v_ids);
    delete from membership_permission where home_membership_id in (select id from home_membership where app_user_id = any (v_ids));
    delete from home_membership where app_user_id = any (v_ids);
    update app_user set default_home_id = null where id = any (v_ids);
    delete from home where id = 987001 or created_by = any (v_ids);
    delete from app_user where id = any (v_ids);
    delete from auth.users where email like 'rcv-%@check.homita.example';
end $$;
select pg_temp.clean();
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca301', 'rcv-a@check.homita.example', '{"name":"RCV-A"}');
insert into app_user (id, auth_uid, name, email) values
    (987001, '00000000-0000-4000-8000-0000000ca301', 'RCV-A', 'rcv-a@check.homita.example');
set session_replication_role = default;
begin;
insert into home (id, name, status, is_personal, created_by) values (987001, 'RCV-Hogar', 'active', false, 987001);
insert into home_membership (home_id, app_user_id, role) values (987001, 987001, 'admin');
update app_user set default_home_id = 987001 where id = 987001;
commit;

do $$
declare
    v_cal bigint;
begin
    perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000ca301', true);
    perform set_config('request.headers', '{}', true);
    insert into calendar (name, color, token, home_id) values ('RCV-C', '#123123', 'rcv-tok-1', 987001)
    returning id into v_cal;
    insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id)
    values (v_cal, 987001, 'owner', true, true, 987001);
    insert into event (calendar_id, title, date_at) values (v_cal, 'Cumple de RCV', '2019-03-05 10:00:00');
    perform convert_calendar_type(v_cal, 'birthday', false);
    if (select count(*) from calendar_type_conversion where calendar_id = v_cal) <> 2 then
        raise exception 'calendar_conversion_rollback RCV1: la conversión del fixture no dejó copia';
    end if;
end $$;

create temp table rcv_state as
select (select count(*) from calendar_type_conversion) as copias,
       (select pg_temp.funcs_0057()) as funcs;

-- ── RCV1: guarda de copias ──
\set ON_ERROR_STOP 0
\echo '-- RCV1: rollback_0057 con una conversión aplicada (se espera la guarda y errores de transacción abortada)'
-- @ROLLBACK:rollback_0057.sql@
rollback;
\set ON_ERROR_STOP 1

do $$
declare r record;
begin
    select * into r from rcv_state;
    if to_regclass('public.calendar_type_conversion') is null then
        raise exception 'calendar_conversion_rollback RCV1: la guarda borró la tabla';
    end if;
    if (select pg_temp.funcs_0057()) <> r.funcs or r.funcs <> 4 then
        raise exception 'calendar_conversion_rollback RCV1: funciones % (esperadas 4)', (select pg_temp.funcs_0057());
    end if;
    if (select count(*) from calendar_type_conversion) <> r.copias or r.copias < 2 then
        raise exception 'calendar_conversion_rollback RCV1: filas de copia %', (select count(*) from calendar_type_conversion);
    end if;
    raise notice 'ok RCV1: rollback_0057 aborta con conversiones sin revertir (salvo force) y no toca nada';
end $$;

-- ── RCV2: con force deja sin tabla ni funciones; los datos convertidos se quedan ──
set homita.rollback_0057_force = 'on';
\echo '-- RCV2: rollback_0057 con force (copia presente)'
-- @ROLLBACK:rollback_0057.sql@

do $$
begin
    if to_regclass('public.calendar_type_conversion') is not null
       or (select pg_temp.funcs_0057()) <> 0 then
        raise exception 'calendar_conversion_rollback RCV2: quedan objetos de 0057';
    end if;
    if not exists (select 1 from calendar where name = 'RCV-C' and type = 'birthday')
       or not exists (select 1 from event e join calendar c on c.id = e.calendar_id
                      where c.name = 'RCV-C' and e.title = 'Cumple de RCV' and e.recurrence = 'yearly') then
        raise exception 'calendar_conversion_rollback RCV2: la conversión aplicada no se quedó como estaba';
    end if;
    raise notice 'ok RCV2: con force (copia presente) deja sin tabla ni funciones; los datos convertidos se quedan';
end $$;

-- ── RCV3: segunda ejecución idempotente ──
\echo '-- RCV3: rollback_0057 (segunda ejecución)'
-- @ROLLBACK:rollback_0057.sql@

do $$
begin
    if to_regclass('public.calendar_type_conversion') is not null
       or (select pg_temp.funcs_0057()) <> 0 then
        raise exception 'calendar_conversion_rollback RCV3: la segunda ejecución cambió algo';
    end if;
    raise notice 'ok RCV3: segunda ejecución del rollback sin error ni cambios';
end $$;

-- ── RCV4: guarda LIFO de rollback_0056 mientras '0057' esté registrada ──
create temp table rcv_0056 as
select (select to_regclass('public.calendar_type')::text) as tabla,
       (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
         and p.proname in ('fn_calendar_defaults', 'fn_validate_calendar_defaults', 'fn_validate_event_details',
                           'fn_render_event_title', 'fn_event_alarm_effective', 'fn_event_occurrence_of',
                           'fn_apply_event_alarm_own', 'fn_share_calendar_with_home', 'fn_create_default_calendars')) as helpers;
\set ON_ERROR_STOP 0
\echo '-- RCV4: rollback_0056 con la fila ''0057'' registrada (se espera la guarda y errores de transacción abortada)'
-- @ROLLBACK:rollback_0056.sql@
rollback;
\set ON_ERROR_STOP 1

do $$
begin
    if (select to_regclass('public.calendar_type')::text) is distinct from (select tabla from rcv_0056)
       or (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
            and p.proname in ('fn_calendar_defaults', 'fn_validate_calendar_defaults', 'fn_validate_event_details',
                              'fn_render_event_title', 'fn_event_alarm_effective', 'fn_event_occurrence_of',
                              'fn_apply_event_alarm_own', 'fn_share_calendar_with_home', 'fn_create_default_calendars'))
          <> (select helpers from rcv_0056) then
        raise exception 'calendar_conversion_rollback RCV4: rollback_0056 cambió 0056 pese a la guarda';
    end if;
    if not exists (select 1 from supabase_migrations.schema_migrations where version = '0057') then
        raise exception 'calendar_conversion_rollback RCV4: la fila ''0057'' desapareció sin borrarse aquí';
    end if;
    -- Solo BD local (guard de cabecera): la ida y vuelta de 0056 abortaría con la fila registrada;
    -- la reaplicación (calendar_conversion_reapply_check.sql) la reinserta.
    delete from supabase_migrations.schema_migrations where version = '0057';
    raise notice 'ok RCV4: rollback_0056 aborta con ''0057'' registrada (LIFO) y no toca 0056; fila ''0057'' borrada (solo BD local)';
end $$;

select pg_temp.clean();

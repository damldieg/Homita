-- calendar_types_rollback_guard_check.sql — Guardas LIFO de rollback_0030 y rollback_0027 con 0056 aplicada
-- (change calendario-tipos-base). Solo BD local, con 0056 aplicada. ci.sh sustituye
-- `-- @ROLLBACK:<fichero>@` por scripts/supabase/rollback/<fichero> (por stdin).
--
-- Sin la guarda, rollback_0030 dejaría las firmas de 0029 junto a las de 0056 (llamadas por nombre
-- ambiguas) y rollback_0027 quitaría en silencio el calendario Cumpleaños del alta (D4).
--
-- GCT1 rollback_0030 aborta con 'rollback_0030: 0056 está aplicada' (ci.sh exige el mensaje) y no cambia nada.
-- GCT2 rollback_0027 aborta con 'rollback_0027: 0056 está aplicada' y no cambia nada.
--
-- Los rollbacks corren con ON_ERROR_STOP desactivado: la guarda aborta la transacción y el resto del fichero
-- falla con «current transaction is aborted» hasta el commit (que hace ROLLBACK). Es ruido esperado.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_types_rollback_guard_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type') is null then
        raise exception 'calendar_types_rollback_guard_check: 0056 no está aplicada';
    end if;
end $$;

-- Huella del esquema que tocan las dos guardas (firmas y md5 de las funciones, columnas de 0030/0056).
create function pg_temp.fingerprint() returns text
language sql as $$
    select md5(string_agg(x, '|' order by x)) from (
        select p.oid::regprocedure::text || ':' || md5(pg_get_functiondef(p.oid)) as x
        from pg_proc p
        where p.pronamespace = 'public'::regnamespace
          and p.proname in ('create_event', 'update_event', 'get_events', 'get_event_detail', 'fn_auth_user_created',
                            'fn_create_default_calendars')
        union all
        select table_name || '.' || column_name from information_schema.columns
        where table_schema = 'public' and table_name in ('event', 'event_user', 'calendar')
        union all
        select 'calendar_type:' || coalesce(to_regclass('public.calendar_type')::text, '-')
    ) s
$$;

create temp table gct_before as select pg_temp.fingerprint() as fp;

\set ON_ERROR_STOP 0
\echo '-- GCT1: rollback_0030 con 0056 aplicada (se espera la guarda y errores de transacción abortada)'
-- @ROLLBACK:rollback_0030.sql@
rollback;
\set ON_ERROR_STOP 1

do $$
begin
    if pg_temp.fingerprint() is distinct from (select fp from gct_before) then
        raise exception 'calendar_types_rollback_guard GCT1: rollback_0030 cambió el esquema';
    end if;
    raise notice 'ok GCT1: rollback_0030 abortó por la guarda de 0056 y el esquema no cambió';
end $$;

\set ON_ERROR_STOP 0
\echo '-- GCT2: rollback_0027 con 0056 aplicada (se espera la guarda y errores de transacción abortada)'
-- @ROLLBACK:rollback_0027.sql@
rollback;
\set ON_ERROR_STOP 1

do $$
begin
    if pg_temp.fingerprint() is distinct from (select fp from gct_before) then
        raise exception 'calendar_types_rollback_guard GCT2: rollback_0027 cambió el esquema';
    end if;
    raise notice 'ok GCT2: rollback_0027 abortó por la guarda de 0056 y el esquema no cambió';
end $$;

-- calendar_catalog_rollback_check.sql — rollback_0058.sql (change calendario-tipos-catalogo). Solo BD
-- local, con 0058 aplicada. ci.sh sustituye `-- @ROLLBACK:<fichero>@` por scripts/supabase/rollback/<fichero>
-- (por stdin). El rollback se CONFIRMA de verdad: tras este check la BD queda sin 0058 (6 tipos, trigger y
-- cuerpos 0058) hasta que se reaplique (calendar_catalog_reapply_check.sql), y sin la fila '0058' de
-- supabase_migrations.schema_migrations (borrada aquí, solo BD local, para que la ida y vuelta de
-- 0057/0056 no aborte por sus guardas LIFO; la reaplicación la reinserta).
--
-- RCAT1 rollback_0057 aborta mientras '0058' esté registrada (guarda LIFO) y no toca nada.
-- RCAT2 con un calendario de un tipo nuevo: rollback_0058 NO borra nada (tipos, funciones y trigger se
--       quedan; NOTICE, sin error) y la lógica sigue viva (crear vacation sin fin → 'Vacation end_date
--       is required'; md5 de las dos funciones intacto).
-- RCAT3 sin calendarios: 6 filas borradas (quedan general y birthday), trigger y fn_event_end_required
--       quitados y md5 de fn_validate_event_details/fn_render_event_title = cuerpos 0056. Lo esperado se
--       MIDE en esta sesión: los cuerpos 0056 (literales, copiados abajo) se instalan un instante para
--       capturar su md5 y se devuelven los de 0058 (guardados antes) — sin constantes fuera de línea.
-- RCAT4 segunda ejecución idempotente: nada cambia.
-- RCAT5 fila '0058' de schema_migrations borrada (solo BD local; guard de cabecera) para rollback_0057/0056.
--
-- Precondición verificada al empezar: 0 calendarios de los 6 tipos nuevos (los checks anteriores —CAT y
-- contract— crean y limpian los suyos). Si quedase alguno, rollback_0058 dejaría los tipos (por diseño) y
-- RACT1 (count=2) fallaría más adelante: se aborta aquí antes de seguir.
--
-- Los rollbacks que deben abortar corren con ON_ERROR_STOP desactivado: la guarda aborta la transacción y
-- el resto del fichero falla con «current transaction is aborted» hasta el commit (que hace ROLLBACK). Es
-- ruido esperado.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_catalog_rollback_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if not exists (select 1 from calendar_type where code = 'vacation') then
        raise exception 'calendar_catalog_rollback_check: 0058 no está aplicada';
    end if;
    if not exists (select 1 from supabase_migrations.schema_migrations where version = '0058') then
        raise exception 'calendar_catalog_rollback_check: la fila ''0058'' no está registrada (db reset)';
    end if;
    if exists (select 1 from calendar c
               where c.type in ('anniversary', 'health', 'school', 'vacation', 'bills', 'pet')) then
        raise exception 'calendar_catalog_rollback_check: quedan calendarios de tipos nuevos (los checks anteriores deben limpiarlos; si no, RACT1 fallaría)';
    end if;
end $$;

create function pg_temp.clean() returns void
language plpgsql as $$
declare v_ids bigint[] := array(select id from app_user where id = 986001 or email like 'rcat-%@check.homita.example');
begin
    set local session_replication_role = replica;
    delete from event_user where user_id = any (v_ids);
    delete from event where calendar_id in (select id from calendar where home_id = 986001);
    delete from calendar_user where calendar_id in (select id from calendar where home_id = 986001);
    delete from calendar where home_id = 986001;
    delete from home_member where app_user_id = any (v_ids) or home_id = 986001;
    delete from membership_permission where home_membership_id in (select id from home_membership where app_user_id = any (v_ids));
    delete from home_membership where app_user_id = any (v_ids);
    update app_user set default_home_id = null where id = any (v_ids);
    delete from home where id = 986001;
    delete from app_user where id = any (v_ids);
    delete from auth.users where email like 'rcat-%@check.homita.example';
end $$;

create function pg_temp.expect_err(p_label text, p_sql text, p_msg text, p_state text) returns void
language plpgsql as $$
begin
    begin
        execute p_sql;
    exception when others then
        if sqlerrm <> p_msg or sqlstate <> p_state then
            raise exception 'calendar_catalog_rollback %: % [%] (esperado % [%]) en %', p_label, sqlerrm, sqlstate, p_msg, p_state, p_sql;
        end if;
        return;
    end;
    raise exception 'calendar_catalog_rollback %: no falló: %', p_label, p_sql;
end $$;

create function pg_temp.as_user() returns void
language sql as $$
    select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000ca601', true),
           set_config('request.headers', '{}', true)
$$;

select pg_temp.clean();

-- ── Cuerpos 0058 guardados (se devuelven tras medir los 0056) ──
create temp table rcat_fn (sig text primary key, md5_0058 text not null, def_0058 text not null);
insert into rcat_fn
select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), pg_get_functiondef(p.oid)
from pg_proc p
where p.pronamespace = 'public'::regnamespace
  and p.proname in ('fn_validate_event_details', 'fn_render_event_title');
do $$
begin
    if (select count(*) from rcat_fn) <> 2 then
        raise exception 'calendar_catalog_rollback_check: faltan fn_validate_event_details/fn_render_event_title';
    end if;
end $$;

-- ── Md5 esperado de los cuerpos 0056: se instalan un instante (literales de 0056) y se devuelven los 0058 ──
-- fn_validate_event_details: cuerpo LITERAL de 0056_calendario_tipos.sql.
create or replace function fn_validate_event_details(p_type text, p_home_id bigint, p_details jsonb) returns void
language plpgsql stable security definer set search_path = public as $$
declare
    v_field jsonb;
    v_key text;
    v_val jsonb;
    v_num numeric;
begin
    if p_details is null or jsonb_typeof(p_details) <> 'object' or octet_length(p_details::text) > 4096 then
        raise exception 'Invalid details' using errcode = 'P0001';
    end if;
    -- R1-01: `year` validado en todos los tipos (mismo criterio que el campo year de birthday)
    v_val := p_details -> 'year';
    if v_val is not null and jsonb_typeof(v_val) <> 'null'
       and not (jsonb_typeof(v_val) = 'string' and btrim(v_val #>> '{}') = '') then
        if jsonb_typeof(v_val) <> 'number' then
            raise exception 'Invalid details' using errcode = 'P0001';
        end if;
        v_num := (v_val #>> '{}')::numeric;
        if v_num <> trunc(v_num) or v_num < 1900 or v_num > extract(year from now()) then
            raise exception 'Invalid details' using errcode = 'P0001';
        end if;
    end if;
    for v_field in
        select f.value from calendar_type ct, jsonb_array_elements(ct.fields) with ordinality f(value, ord)
        where ct.code = p_type order by f.ord
    loop
        v_key := v_field ->> 'key';
        v_val := p_details -> v_key;
        if v_val is null or jsonb_typeof(v_val) = 'null'
           or (jsonb_typeof(v_val) = 'string' and btrim(v_val #>> '{}') = '') then
            if coalesce((v_field ->> 'required')::boolean, false) then
                raise exception '% % is required', initcap(p_type), v_key using errcode = 'P0001';
            end if;
            continue;
        end if;
        if v_field ->> 'type' = 'text' then
            if jsonb_typeof(v_val) <> 'string'
               or char_length(v_val #>> '{}') > coalesce((v_field ->> 'max')::int, 100) then
                raise exception 'Invalid details' using errcode = 'P0001';
            end if;
        elsif v_field ->> 'type' = 'year' then
            if jsonb_typeof(v_val) <> 'number' then
                raise exception 'Invalid details' using errcode = 'P0001';
            end if;
            v_num := (v_val #>> '{}')::numeric;
            if v_num <> trunc(v_num) or v_num < 1900 or v_num > extract(year from now()) then
                raise exception 'Invalid details' using errcode = 'P0001';
            end if;
        elsif v_field ->> 'type' = 'person' then
            if jsonb_typeof(v_val) <> 'number' then
                raise exception 'Invalid person' using errcode = 'P0001';
            end if;
            v_num := (v_val #>> '{}')::numeric;
            if v_num <> trunc(v_num) or v_num < 1 or v_num > 9223372036854775807
               or not exists (select 1 from person p where p.id = v_num::bigint and p.home_id = p_home_id) then
                raise exception 'Invalid person' using errcode = 'P0001';
            end if;
        end if;
    end loop;
end $$;

-- fn_render_event_title: cuerpo LITERAL de 0056_calendario_tipos.sql.
create or replace function fn_render_event_title(p_template text, p_details jsonb) returns text
language plpgsql immutable set search_path = public as $$
declare
    v_out text := p_template;
    v_key text;
begin
    if p_template is null then
        return null;
    end if;
    for v_key in select distinct m[1] from regexp_matches(p_template, '\{([A-Za-z0-9_]+)\}', 'g') m loop
        v_out := replace(v_out, '{' || v_key || '}',
            coalesce(case when jsonb_typeof(p_details -> v_key) in ('string', 'number', 'boolean')
                          then p_details ->> v_key end, ''));
    end loop;
    return nullif(btrim(v_out), '');
end $$;

create temp table rcat_md5_0056 (sig text primary key, md5 text not null);
insert into rcat_md5_0056
select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid))
from pg_proc p
where p.pronamespace = 'public'::regnamespace
  and p.proname in ('fn_validate_event_details', 'fn_render_event_title');

-- devolver los cuerpos 0058 (los de antes de la medida)
do $rc$
declare
    r record;
begin
    for r in select def_0058 from rcat_fn order by sig loop
        execute r.def_0058;
    end loop;
end $rc$;

do $$
declare
    v text;
begin
    select string_agg(f.sig || ' esperado ' || md5_0058 || ' actual ' || coalesce(a.md5, '-'), '; ') into v
    from rcat_fn f
    left join (select p.oid::regprocedure::text as sig, md5(pg_get_functiondef(p.oid)) as md5
               from pg_proc p
               where p.pronamespace = 'public'::regnamespace
                 and p.proname in ('fn_validate_event_details', 'fn_render_event_title')) a on a.sig = f.sig
    where a.md5 is distinct from f.md5_0058;
    if v is not null then
        raise exception 'calendar_catalog_rollback_check: los cuerpos 0058 no se devolvieron tras medir: %', v;
    end if;
    if (select count(*) from rcat_md5_0056) <> 2 then
        raise exception 'calendar_catalog_rollback_check: md5 0056 sin medir';
    end if;
end $$;

-- ── RCAT1: guarda LIFO de rollback_0057 con '0058' registrada ──
create temp table rcat_before as
select (select count(*) from calendar_type) as tipos,
       (select to_regclass('public.calendar_type_conversion')::text) as conversion,
       (select count(*) from pg_trigger
        where tgrelid = 'public.event'::regclass and tgname = 'trg_event_end_required') as trg;
\set ON_ERROR_STOP 0
\echo '-- RCAT1: rollback_0057 con la fila ''0058'' registrada (se espera la guarda y errores de transacción abortada)'
-- @ROLLBACK:rollback_0057.sql@
rollback;
\set ON_ERROR_STOP 1

do $$
declare
    v text;
begin
    if (select tipos from rcat_before) <> (select count(*) from calendar_type)
       or (select conversion from rcat_before) is distinct from (select to_regclass('public.calendar_type_conversion')::text)
       or (select trg from rcat_before) <> (select count(*) from pg_trigger
            where tgrelid = 'public.event'::regclass and tgname = 'trg_event_end_required') then
        raise exception 'calendar_catalog_rollback RCAT1: rollback_0057 tocó algo con ''0058'' registrada';
    end if;
    select string_agg(f.sig || ' ' || a.md5, '; ') into v
    from rcat_fn f
    join (select p.oid::regprocedure::text as sig, md5(pg_get_functiondef(p.oid)) as md5
          from pg_proc p
          where p.pronamespace = 'public'::regnamespace
            and p.proname in ('fn_validate_event_details', 'fn_render_event_title')) a on a.sig = f.sig
    where a.md5 <> f.md5_0058;
    if v is not null then
        raise exception 'calendar_catalog_rollback RCAT1: rollback_0057 cambió los cuerpos: %', v;
    end if;
    if not exists (select 1 from supabase_migrations.schema_migrations where version = '0058') then
        raise exception 'calendar_catalog_rollback RCAT1: la fila ''0058'' desapareció';
    end if;
    raise notice 'ok RCAT1: rollback_0057 aborta con ''0058'' registrada (LIFO) y no toca nada';
end $$;

-- ── RCAT2: con un calendario de un tipo nuevo no se borra nada y la lógica queda ──
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca601', 'rcat-a@check.homita.example', '{"name":"RCAT-A"}');
insert into app_user (id, auth_uid, name, email) values
    (986001, '00000000-0000-4000-8000-0000000ca601', 'RCAT-A', 'rcat-a@check.homita.example');
set session_replication_role = default;
begin;
insert into home (id, name, status, is_personal, created_by) values (986001, 'RCAT-Hogar', 'active', false, 986001);
insert into home_membership (home_id, app_user_id, role) values (986001, 986001, 'admin');
update app_user set default_home_id = 986001 where id = 986001;
commit;
do $$
declare
    v_cal bigint;
begin
    insert into calendar (name, color, token, home_id, type) values ('RCAT-V', '#123456', 'rcat-tok-1', 986001, 'vacation')
    returning id into v_cal;
    insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id)
    values (v_cal, 986001, 'owner', true, true, 986001);
    insert into event (calendar_id, title, date_at, end_date) values (v_cal, 'RCAT-E', '2026-08-01 00:00:00', '2026-08-05');
end $$;

\echo '-- RCAT2: rollback_0058 con un calendario vacation (se espera NOTICE y nada borrado)'
-- @ROLLBACK:rollback_0058.sql@

do $$
declare
    v_cal bigint := (select id from calendar where name = 'RCAT-V');
begin
    if (select count(*) from calendar_type) <> 8 or (select count(*) from pg_trigger
        where tgrelid = 'public.event'::regclass and tgname = 'trg_event_end_required') <> 1
       or to_regprocedure('public.fn_event_end_required()') is null then
        raise exception 'calendar_catalog_rollback RCAT2: con calendarios se borró algo';
    end if;
    if exists (select 1 from rcat_fn f
               join (select p.oid::regprocedure::text as sig, md5(pg_get_functiondef(p.oid)) as md5
                     from pg_proc p
                     where p.pronamespace = 'public'::regnamespace
                       and p.proname in ('fn_validate_event_details', 'fn_render_event_title')) a on a.sig = f.sig
               where a.md5 <> f.md5_0058) then
        raise exception 'calendar_catalog_rollback RCAT2: los cuerpos 0058 no se quedaron';
    end if;
    -- la lógica sigue viva: vacation sin fin → el trigger
    perform pg_temp.as_user();
    perform pg_temp.expect_err('RCAT2', format($q$select create_event(%s, null, '2026-08-10 00:00:00', null, null, null, null, null, null, null, '{"destination": "Cádiz"}'::jsonb)$q$, v_cal),
        'Vacation end_date is required', 'P0001');
    if not exists (select 1 from event where calendar_id = v_cal and end_date = '2026-08-05') then
        raise exception 'calendar_catalog_rollback RCAT2: el evento del fixture cambió';
    end if;
    raise notice 'ok RCAT2: con un calendario vacation los 8 tipos, trigger y cuerpos 0058 se quedan; vacation sin fin sigue fallando';
end $$;

-- ── RCAT3: sin calendarios → 6 filas fuera, trigger y cuerpos 0056 ──
select pg_temp.clean();
do $$
begin
    if exists (select 1 from calendar c
               where c.type in ('anniversary', 'health', 'school', 'vacation', 'bills', 'pet')) then
        raise exception 'calendar_catalog_rollback RCAT3: quedan calendarios de tipos nuevos';
    end if;
end $$;

\echo '-- RCAT3: rollback_0058 sin calendarios de tipos nuevos'
-- @ROLLBACK:rollback_0058.sql@

do $$
declare
    v text;
begin
    if (select array_agg(code order by sort) from calendar_type) is distinct from array['general', 'birthday'] then
        raise exception 'calendar_catalog_rollback RCAT3: catálogo %', (select array_agg(code order by sort) from calendar_type);
    end if;
    if to_regprocedure('public.fn_event_end_required()') is not null
       or exists (select 1 from pg_trigger
                  where tgrelid = 'public.event'::regclass and tgname = 'trg_event_end_required') then
        raise exception 'calendar_catalog_rollback RCAT3: trigger o función sin quitar';
    end if;
    select string_agg(e.sig || ' esperado ' || e.md5 || ' actual ' || coalesce(a.md5, '-'), '; ') into v
    from rcat_md5_0056 e
    full join (select p.oid::regprocedure::text as sig, md5(pg_get_functiondef(p.oid)) as md5
               from pg_proc p
               where p.pronamespace = 'public'::regnamespace
                 and p.proname in ('fn_validate_event_details', 'fn_render_event_title')) a on a.sig = e.sig
    where e.sig is null or a.sig is null or e.md5 <> a.md5;
    if v is not null then
        raise exception 'calendar_catalog_rollback RCAT3: md5 ≠ cuerpos 0056: %', v;
    end if;
    -- sonda semántica: el cuerpo 0056 no conoce {clave.name} (deja el placeholder literal)
    if fn_render_event_title('{x.name}', '{"x": 1}'::jsonb) is distinct from '{x.name}' then
        raise exception 'calendar_catalog_rollback RCAT3: fn_render_event_title no es el cuerpo 0056';
    end if;
    raise notice 'ok RCAT3: sin calendarios se borran las 6 filas, trigger y fn_event_end_required; md5 de las 2 funciones = 0056';
end $$;

-- ── RCAT4: segunda ejecución idempotente ──
\echo '-- RCAT4: rollback_0058 (segunda ejecución)'
-- @ROLLBACK:rollback_0058.sql@

do $$
declare
    v text;
begin
    if (select count(*) from calendar_type) <> 2
       or to_regprocedure('public.fn_event_end_required()') is not null
       or exists (select 1 from pg_trigger
                  where tgrelid = 'public.event'::regclass and tgname = 'trg_event_end_required') then
        raise exception 'calendar_catalog_rollback RCAT4: la segunda ejecución cambió algo';
    end if;
    select string_agg(e.sig || ' ' || a.md5, '; ') into v
    from rcat_md5_0056 e
    join (select p.oid::regprocedure::text as sig, md5(pg_get_functiondef(p.oid)) as md5
          from pg_proc p
          where p.pronamespace = 'public'::regnamespace
            and p.proname in ('fn_validate_event_details', 'fn_render_event_title')) a on a.sig = e.sig
    where a.md5 <> e.md5;
    if v is not null then
        raise exception 'calendar_catalog_rollback RCAT4: md5 cambió: %', v;
    end if;
    raise notice 'ok RCAT4: segunda ejecución sin error ni cambios';
end $$;

-- ── RCAT5: fila '0058' fuera (solo BD local; rollback_0057/0056 abortarían con ella) ──
delete from supabase_migrations.schema_migrations where version = '0058';
do $$
begin
    if exists (select 1 from supabase_migrations.schema_migrations where version = '0058') then
        raise exception 'calendar_catalog_rollback RCAT5: la fila ''0058'' no se borró';
    end if;
    raise notice 'ok RCAT5: fila ''0058'' borrada de schema_migrations (solo BD local); la reaplicación de 0058 la reinserta';
end $$;

select pg_temp.clean();

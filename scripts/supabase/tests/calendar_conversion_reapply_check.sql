-- calendar_conversion_reapply_check.sql — Reaplica 0057_calendario_conversion.sql sobre la BD revertida por
-- rollback_0057 (change calendario-tipos-conversion). Solo BD local. ci.sh sustituye
-- `-- @MIGRATION:<fichero>@` por supabase/migrations/<fichero> (por stdin). Correr tras
-- calendar_conversion_rollback_check.sql (que además borró la fila '0057' de
-- supabase_migrations.schema_migrations para que rollback_0056 no aborte por su guarda LIFO).
--
-- RACV1 0057 reaplicada: tabla calendar_type_conversion (RLS sin policies, sin privilegios para
--      authenticated/anon), las 4 funciones con su ACL (RPC solo authenticated/service_role, helpers sin
--      execute para authenticated/anon) y la fila '0057' registrada de nuevo en schema_migrations.
--
-- La fila se reinserta con (version, statements, name) — columnas vistas en T1 — pero sin la lista de
-- statements del CLI (solo version importa para las guardas LIFO); `supabase db reset` la repone completa.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_conversion_reapply_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type_conversion') is not null then
        raise exception 'calendar_conversion_reapply_check: 0057 ya está aplicada (correr tras rollback_0057)';
    end if;
    if to_regclass('public.calendar_type') is null then
        raise exception 'calendar_conversion_reapply_check: 0056 no está aplicada (0057 la necesita)';
    end if;
end $$;

\echo '-- 0057 reaplicada'
-- @MIGRATION:0057_calendario_conversion.sql@

insert into supabase_migrations.schema_migrations (version, statements, name)
values ('0057', null, 'calendario_conversion')
on conflict (version) do nothing;

do $$
declare
    f text;
begin
    if to_regclass('public.calendar_type_conversion') is null then
        raise exception 'calendar_conversion_reapply RACV1: falta calendar_type_conversion';
    end if;
    if not (select relrowsecurity from pg_class where oid = 'public.calendar_type_conversion'::regclass)
       or (select count(*) from pg_policy where polrelid = 'public.calendar_type_conversion'::regclass) <> 0 then
        raise exception 'calendar_conversion_reapply RACV1: RLS de calendar_type_conversion';
    end if;
    foreach f in array array['select', 'insert', 'update', 'delete', 'truncate'] loop
        if has_table_privilege('authenticated', 'public.calendar_type_conversion', f)
           or has_table_privilege('anon', 'public.calendar_type_conversion', f) then
            raise exception 'calendar_conversion_reapply RACV1: % concedido sobre la copia', f;
        end if;
    end loop;
    foreach f in array array['fn_calendar_fold(text)', 'fn_calendar_title_name(text)'] loop
        if has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute') then
            raise exception 'calendar_conversion_reapply RACV1: % ejecutable por authenticated/anon', f;
        end if;
    end loop;
    foreach f in array array['convert_calendar_type(bigint,text,boolean)', 'revert_calendar_type_conversion(bigint)'] loop
        if not has_function_privilege('authenticated', f, 'execute')
           or has_function_privilege('anon', f, 'execute')
           or not has_function_privilege('service_role', f, 'execute') then
            raise exception 'calendar_conversion_reapply RACV1: ACL de %', f;
        end if;
    end loop;
    if not exists (select 1 from supabase_migrations.schema_migrations where version = '0057') then
        raise exception 'calendar_conversion_reapply RACV1: la fila ''0057'' no quedó registrada';
    end if;
    raise notice 'ok RACV1: 0057 reaplicada (tabla con RLS sin policies ni privilegios, 4 funciones con su ACL) y fila ''0057'' registrada';
end $$;

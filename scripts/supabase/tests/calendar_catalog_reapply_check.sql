-- calendar_catalog_reapply_check.sql — Reaplica 0060_calendario_catalogo.sql sobre la BD revertida por
-- rollback_0060 (change calendario-tipos-catalogo). Solo BD local. ci.sh sustituye
-- `-- @MIGRATION:<fichero>@` por supabase/migrations/<fichero> (por stdin). Correr tras
-- calendar_catalog_rollback_check.sql (que además borró la fila '0060' de
-- supabase_migrations.schema_migrations para que la ida y vuelta de 0057/0056 no aborte por sus
-- guardas LIFO); tras este check, ci.sh vuelve a correr calendar_catalog_check (CAT1-CAT6).
--
-- RACAT1 0060 reaplicada: 8 tipos en orden, trigger trg_event_end_required y fn_event_end_required (sin
--       EXECUTE para authenticated/anon), fn_render_event_title/fn_validate_event_details con cuerpos 0060
--       (sonda: {clave.name} resuelve; el trigger exige fin en vacation) y la fila '0060' registrada.
--
-- La fila se reinserta con (version, statements, name) — columnas vistas en T1 — pero sin la lista de
-- statements del CLI (solo version importa para las guardas LIFO); `supabase db reset` la repone completa.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_catalog_reapply_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type') is null then
        raise exception 'calendar_catalog_reapply_check: 0056 no está aplicada (0060 la necesita)';
    end if;
    if exists (select 1 from calendar_type where code = 'vacation') then
        raise exception 'calendar_catalog_reapply_check: 0060 ya está aplicada (correr tras rollback_0060)';
    end if;
    if to_regclass('public.calendar_type_conversion') is null then
        raise exception 'calendar_catalog_reapply_check: 0057 no está reaplicada (reaplicarla antes)';
    end if;
end $$;

\echo '-- 0060 reaplicada'
-- @MIGRATION:0060_calendario_catalogo.sql@

insert into supabase_migrations.schema_migrations (version, statements, name)
values ('0060', null, 'calendario_catalogo')
on conflict (version) do nothing;

do $$
declare
    v_cal bigint;
begin
    if (select array_agg(code order by sort) from calendar_type) is distinct from
       array['general', 'birthday', 'anniversary', 'health', 'school', 'vacation', 'bills', 'pet'] then
        raise exception 'calendar_catalog_reapply RACAT1: catálogo %', (select array_agg(code order by sort) from calendar_type);
    end if;
    if to_regprocedure('public.fn_event_end_required()') is null
       or not exists (select 1 from pg_trigger
                      where tgrelid = 'public.event'::regclass and tgname = 'trg_event_end_required') then
        raise exception 'calendar_catalog_reapply RACAT1: falta fn_event_end_required o su trigger';
    end if;
    if has_function_privilege('authenticated', 'fn_event_end_required()', 'execute')
       or has_function_privilege('anon', 'fn_event_end_required()', 'execute')
       or has_function_privilege('authenticated', 'fn_validate_event_details(text,bigint,jsonb)', 'execute')
       or has_function_privilege('anon', 'fn_render_event_title(text,jsonb)', 'execute') then
        raise exception 'calendar_catalog_reapply RACAT1: helpers ejecutables por authenticated/anon';
    end if;
    -- sonda de los cuerpos 0060: {clave.name} resuelve el nombre (el cuerpo 0056 dejaría el placeholder)
    if fn_render_event_title('{x.name}', '{"x": 999999999}'::jsonb) is distinct from null then
        raise exception 'calendar_catalog_reapply RACAT1: fn_render_event_title no es el cuerpo 0060';
    end if;
    -- sonda del trigger: evento vacation sin fin → 'Vacation end_date is required'
    insert into calendar (name, color, token, home_id, type)
    select 'RACAT-V', '#123456', 'racat-tok-1', (select min(id) from home), 'vacation'
    returning id into v_cal;
    -- insert directo: el trigger corre igual sin pasar por create_event
    begin
        insert into event (calendar_id, title, date_at) values (v_cal, 'RACAT-E', '2026-01-01 00:00:00');
        raise exception 'calendar_catalog_reapply RACAT1: vacation sin fin no falló';
    exception
        when others then
            if sqlerrm <> 'Vacation end_date is required' or sqlstate <> 'P0001' then
                raise exception 'calendar_catalog_reapply RACAT1: % [%]', sqlerrm, sqlstate;
            end if;
    end;
    delete from event where calendar_id = v_cal;
    delete from calendar where id = v_cal;
    if not exists (select 1 from supabase_migrations.schema_migrations where version = '0060') then
        raise exception 'calendar_catalog_reapply RACAT1: la fila ''0060'' no quedó registrada';
    end if;
    raise notice 'ok RACAT1: 0060 reaplicada (8 tipos, trigger y helpers con su ACL, {clave.name} y fin obligatorio) y fila ''0060'' registrada';
end $$;

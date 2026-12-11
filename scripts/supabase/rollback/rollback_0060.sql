-- rollback_0060.sql — Revierte 0060_calendario_catalogo.sql (change calendario-tipos-catalogo).
-- Se aplica ANTES de rollback_0057/0056 (orden LIFO; sus guardas abortan mientras '0060' esté
-- registrada en schema_migrations; si se borrase la fila a mano con los objetos de 0060 puestos,
-- rollback_0056 dejaría trg_event_end_required colgando de una función borrada).
--
-- Borra SOLO los 6 tipos NUEVOS que no tengan calendarios (general y birthday son de 0056) y, solo
-- si ya no queda ninguno de los 6, el trigger trg_event_end_required, fn_event_end_required y los
-- cuerpos 0056 literales de fn_validate_event_details y fn_render_event_title (misma técnica que
-- rollback_0056.sql: cuerpos copiados LITERALMENTE de 0056 — ojo: a columna 0, pg_get_functiondef
-- devuelve prosrc verbatim, así md5 = el de la 0056 recién aplicada; ver supabase/DEPLOY_0060.md).
--
-- Datos: NO se pierde nada. Si algún tipo nuevo sigue con calendarios (eventos creados con 0060),
-- NO se toca NADA (ni filas de otros tipos, ni funciones ni trigger: la validación number/pet y el
-- fin obligatorio siguen haciendo falta para esos eventos) y se avisa con NOTICE: estado consistente,
-- sin error. El usuario decide si borra/mueve esos calendarios y vuelve a correr el rollback.
--
-- Idempotente: una segunda ejecución no falla (if exists / create or replace) y no cambia nada.
-- supabase_migrations.schema_migrations: la fila '0060' no se borra aquí.
-- Comando (NO ejecutar en prod sin plan; primero la Edge anterior, luego la BD):
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f scripts/supabase/rollback/rollback_0060.sql

begin;

-- Guarda LIFO: una migración posterior a 0060 registrada debe revertirse antes.
do $$
begin
    if exists (select 1 from supabase_migrations.schema_migrations where version > '0060') then
        raise exception 'rollback_0060: hay migraciones posteriores a 0060 aplicadas; revertirlas antes (orden LIFO)';
    end if;
exception when undefined_table then
    null;  -- sin esquema supabase_migrations (BD local sin CLI): no hay nada que comprobar
end $$;

do $rb$
begin
    if to_regclass('public.calendar_type') is null then
        raise notice 'rollback_0060: 0056 no está aplicada (sin calendar_type); nada de 0060 que revertir';
    elsif exists (select 1 from calendar c
                  where c.type in ('anniversary', 'health', 'school', 'vacation', 'bills', 'pet')) then
        raise notice 'rollback_0060: quedan calendarios de los tipos nuevos; no se borra nada (tipos, funciones y trigger se quedan; la lógica de 0060 sigue haciendo falta)';
    else
        delete from calendar_type where code in ('anniversary', 'health', 'school', 'vacation', 'bills', 'pet');
        drop trigger if exists trg_event_end_required on event;
        drop function if exists fn_event_end_required();

        -- fn_validate_event_details: cuerpo LITERAL de 0056_calendario_tipos.sql (sin number, sin
        -- kind 'pet', sin marcador end_date). El cuerpo va a columna 0 dentro del $$…$$ (prosrc se
        -- guarda verbatim: así md5 de pg_get_functiondef = el de la 0056 recién aplicada).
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

        -- fn_render_event_title: cuerpo LITERAL de 0056_calendario_tipos.sql (immutable, sin
        -- `{clave.name}` ni lectura de person). Cuerpo a columna 0, igual que el anterior.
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

        -- ACL como en 0056 (las funciones vuelven a ser internas, sin EXECUTE para nadie de fuera).
        revoke execute on function fn_validate_event_details(text, bigint, jsonb),
            fn_render_event_title(text, jsonb) from public, anon, authenticated;

        raise notice 'rollback_0060: 6 tipos sin calendarios borrados; trigger y fn_event_end_required quitados; fn_validate_event_details y fn_render_event_title restaurados (0056)';
    end if;
end $rb$;

commit;

notify pgrst, 'reload schema';

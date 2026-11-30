-- rollback_0057.sql — Revierte 0057_calendario_conversion.sql (change calendario-tipos-conversion).
-- Borra SOLO objetos de 0057 (tabla calendar_type_conversion, RPC convert_calendar_type y
-- revert_calendar_type_conversion, helpers fn_calendar_fold y fn_calendar_title_name): 0057 no
-- reemplaza nada existente, así que no hay cuerpos que copiar ni md5 que medir. Las conversiones
-- aplicadas se quedan como están (los eventos convertidos siguen siendo válidos bajo 0056).
--
-- Datos que se PIERDEN: las copias previas (calendar_type_conversion) — las conversiones aplicadas
-- dejan de poder revertirse. Recuperación: pg_dump previo. Orden en prod: PRIMERO la Edge anterior
-- (la Edge nueva llama a las RPC de 0057), DESPUÉS esta BD. Idempotente: una segunda ejecución no
-- falla (if exists). supabase_migrations.schema_migrations: la fila '0057' no se borra aquí.
--
-- Guarda de copias: aborta si queda alguna conversión aplicada sin revertir (filas en
-- calendar_type_conversion), salvo `set homita.rollback_0057_force = 'on';` en la misma sesión
-- (decisión del usuario; ver supabase/DEPLOY_0057.md).

begin;

-- Guarda LIFO: una migración posterior a 0057 registrada debe revertirse antes.
do $$
begin
    if exists (select 1 from supabase_migrations.schema_migrations where version > '0057') then
        raise exception 'rollback_0057: hay migraciones posteriores a 0057 aplicadas; revertirlas antes (orden LIFO)';
    end if;
exception when undefined_table then
    null;  -- sin esquema supabase_migrations (BD local sin CLI): no hay nada que comprobar
end $$;

-- Guarda de copias: conversiones aplicadas sin revertir.
do $$
begin
    if to_regclass('public.calendar_type_conversion') is not null
       and exists (select 1 from calendar_type_conversion)
       and coalesce(current_setting('homita.rollback_0057_force', true), '') <> 'on' then
        raise exception 'rollback_0057: hay conversiones aplicadas sin revertir; revertirlas antes (revert_calendar_type_conversion) o set homita.rollback_0057_force = on';
    end if;
exception when undefined_table then
    null;
end $$;

drop function if exists convert_calendar_type(bigint, text, boolean);
drop function if exists revert_calendar_type_conversion(bigint);
drop function if exists fn_calendar_fold(text);
drop function if exists fn_calendar_title_name(text);
drop table if exists calendar_type_conversion;

commit;

notify pgrst, 'reload schema';

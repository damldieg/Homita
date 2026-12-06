-- recetas_comunes_rollback_check.sql — Tras rollback_0059.sql: el esquema vuelve al de 0048 (RRX1-RRX2).
\set ON_ERROR_STOP 1
do $$
begin
    if exists (select 1 from information_schema.columns where table_schema = 'public'
               and table_name = 'recipe' and column_name = 'source_recipe_id')
       or to_regprocedure('public.copy_recipe(bigint)') is not null
       or to_regprocedure('public.fn_meal_recipe_for_home(bigint, bigint, bigint)') is not null then
        raise exception 'recetas_comunes_rollback RRX1: quedan columna o funciones de 0059';
    end if;
    raise notice 'ok RRX1: sin source_recipe_id, copy_recipe ni fn_meal_recipe_for_home';
end $$;
do $$
begin
    if (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'upsert_meal_plan_items') <> 1
       or to_regprocedure('public.upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text)') is null
       or has_function_privilege('anon', 'upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text)', 'execute')
       or not has_function_privilege('authenticated', 'upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text)', 'execute') then
        raise exception 'recetas_comunes_rollback RRX2: upsert_meal_plan_items no es la de 0048';
    end if;
    raise notice 'ok RRX2: upsert_meal_plan_items vuelve a la firma de 0048 con sus grants';
end $$;

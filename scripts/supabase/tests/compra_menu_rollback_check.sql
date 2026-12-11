-- compra_menu_rollback_check.sql — Tras scripts/supabase/rollback/rollback_0061.sql (solo BD local):
--   psql -v ON_ERROR_STOP=1 -f compra_menu_rollback_check.sql
-- RCM1 sin columnas ni funciones de 0061; RCM2 firmas y grants de 0045/0059 de vuelta e índice (plan_id, agg_key).
\set ON_ERROR_STOP 1
do $$
begin
    if exists (select 1 from information_schema.columns where table_schema = 'public'
               and ((table_name = 'shopping_item' and column_name in ('optional', 'pantry', 'extra_qty'))
                 or (table_name = 'meal_plan' and column_name = 'shopping_on')
                 or (table_name = 'food' and column_name like 'purchase\_%')))
       or to_regprocedure('public.regenerate_meal_shopping(boolean, boolean)') is not null
       or to_regprocedure('public.fn_meal_shopping_lines(bigint, bigint)') is not null
       or to_regprocedure('public.fn_meal_shopping_src(bigint, bigint)') is not null
       or to_regprocedure('public.fn_meal_qty_to(numeric, text, text, numeric, text, numeric, text)') is not null then
        raise exception 'compra_menu_rollback RCM1: quedan columnas o funciones de 0061';
    end if;
    raise notice 'ok RCM1: sin columnas ni funciones de 0061';
end $$;
do $$
begin
    if to_regprocedure('public.upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean)') is null
       or (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'upsert_meal_plan_items') <> 1
       or to_regprocedure('public.update_shopping_item_qty(bigint, numeric, text)') is null
       or (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'update_shopping_item_qty') <> 1
       or not has_function_privilege('authenticated', 'upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean)', 'execute')
       or has_function_privilege('anon', 'update_shopping_item_qty(bigint, numeric, text)', 'execute')
       or has_function_privilege('authenticated', 'fn_meal_shopping_calc(bigint)', 'execute')
       or not exists (select 1 from pg_indexes where indexname = 'shopping_item_plan_agg_uq')
       or exists (select 1 from pg_indexes where indexname = 'shopping_item_home_agg_uq') then
        raise exception 'compra_menu_rollback RCM2: firmas, grants o índices de 0045/0059 sin restaurar';
    end if;
    raise notice 'ok RCM2: firmas, grants e índice de 0045/0059 restaurados';
end $$;

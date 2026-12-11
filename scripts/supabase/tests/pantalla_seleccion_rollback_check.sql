-- pantalla_seleccion_rollback_check.sql — tras rollback_0058 (dashboard-seleccion-inicial). Solo BD local.
-- RPS1 sin fn_display_seed_selection y fn_display_link_complete sin la llamada (cuerpo de 0055).
-- RPS2 borra la fila '0058' de supabase_migrations.schema_migrations (solo BD local): las guardas LIFO de los
--      rollbacks anteriores (p. ej. rollback_0057: «hay migraciones posteriores») abortarían con ella.
--      pantalla_seleccion_reapply_check.sql la reinserta al reaplicar.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'pantalla_seleccion_rollback_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regprocedure('public.fn_display_seed_selection(bigint)') is not null
       or pg_get_functiondef('public.fn_display_link_complete(bigint,uuid,jsonb)'::regprocedure) like '%fn_display_seed_selection%' then
        raise exception 'pantalla_seleccion_rollback RPS1: 0058 sigue aplicada';
    end if;
    raise notice 'ok RPS1: sin selección inicial (fn_display_link_complete de 0055)';
    delete from supabase_migrations.schema_migrations where version = '0058';
    raise notice 'ok RPS2: fila ''0058'' borrada (solo BD local)';
end $$;

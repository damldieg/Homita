-- pantalla_seleccion_reapply_check.sql — tras reaplicar 0058 (dashboard-seleccion-inicial). Solo BD local.
-- RAPS1 vuelve a registrar la fila '0058' en supabase_migrations.schema_migrations (la borró
--       pantalla_seleccion_rollback_check.sql) y comprueba que la selección inicial está puesta.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'pantalla_seleccion_reapply_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regprocedure('public.fn_display_seed_selection(bigint)') is null then
        raise exception 'pantalla_seleccion_reapply RAPS1: 0058 no está reaplicada';
    end if;
end $$;

insert into supabase_migrations.schema_migrations (version, statements, name)
values ('0058', null, 'pantalla_seleccion_inicial')
on conflict (version) do nothing;

do $$ begin raise notice 'ok RAPS1: 0058 reaplicada y registrada'; end $$;

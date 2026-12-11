-- rollback_0058_pantalla_seleccion_inicial.sql — revierte 0058: vuelve a fn_display_link_complete de 0055 (sin
-- selección inicial) y borra fn_display_seed_selection. La selección que 0058 dio a las pantallas (al vincular o por
-- backfill) se conserva: es una selección válida que se cambia desde Homita → Hogar → Pantallas. Idempotente.

begin;

create or replace function fn_display_link_complete(p_link_id bigint, p_auth_uid uuid, p_session jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_link home_display_link;
    v_app_user bigint;
    v_membership bigint;
    v_member bigint;
    v_display bigint;
begin
    select * into v_link from home_display_link where id = p_link_id for update;
    if not found or v_link.claimed_at is null or v_link.display_id is not null then
        raise exception 'Not Found';
    end if;
    select id into v_app_user from app_user where auth_uid = p_auth_uid;
    if v_app_user is null then raise exception 'Not Found'; end if;

    insert into home_membership (home_id, app_user_id, role)
    values (v_link.home_id, v_app_user, 'member')
    returning id into v_membership;
    insert into home_member (home_id, kind, name, app_user_id)
    values (v_link.home_id, 'display', v_link.display_name, v_app_user)
    returning id into v_member;
    -- Solo lectura, completar tareas y marcar la compra (0055): nada de crear, editar ni borrar.
    insert into membership_permission (home_membership_id, permission_code)
    values (v_membership, 'calendar.view'), (v_membership, 'task.view'), (v_membership, 'menu.view'),
           (v_membership, 'task.complete'), (v_membership, 'menu.shopping.check');

    insert into home_display (home_id, app_user_id, home_member_id, name, linked_by)
    values (v_link.home_id, v_app_user, v_member, v_link.display_name, v_link.claimed_by)
    returning id into v_display;
    -- Hogar por defecto de la cuenta: las lecturas de la pantalla (menú de hoy) sin cabecera lo usan
    update app_user set default_home_id = v_link.home_id where id = v_app_user and default_home_id is null;

    update home_display_link set display_id = v_display, session = p_session where id = p_link_id;
    return json_build_object('display_id', v_display);
end
$$;

drop function if exists fn_display_seed_selection(bigint);

commit;

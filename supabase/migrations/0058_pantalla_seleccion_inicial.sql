-- 0058_pantalla_seleccion_inicial.sql — Una pantalla recién vinculada ya enseña algo (dashboard-seleccion-inicial).
--
-- Problema: la pantalla del hogar (0049) es una cuenta propia y al vincularla empezaba sin calendarios ni listas.
-- `GET /event?dashboard=true` y `GET /task?dashboard=true` filtran por su selección, así que Hoy y Tareas salían
-- vacíos hasta que alguien la elegía en Homita → Hogar → Pantallas (y nada lo decía).
--
-- Cambio:
-- * fn_display_seed_selection(display): si la pantalla no tiene ni calendarios ni listas, copia los que quien la
--   vinculó (home_display.linked_by) tiene marcados para el dashboard en ese hogar y puede editar (dueño o can_edit),
--   la misma regla que exige fn_display_update al añadir (0054, R1-04). Solo service_role (lo llaman la vinculación
--   y el backfill); no está expuesta a authenticated.
-- * fn_display_link_complete (cuerpo de 0055) la llama al final.
-- * Backfill: las pantallas activas sin ninguna selección reciben la de quien las vinculó.
--
-- Aditiva e idempotente. Rollback: scripts/supabase/rollback/rollback_0058_pantalla_seleccion_inicial.sql.

create or replace function fn_display_seed_selection(p_display_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
    v_display home_display;
begin
    select * into v_display from home_display where id = p_display_id and revoked_at is null for update;
    if not found or v_display.linked_by is null then return; end if;
    -- Solo una pantalla sin nada elegido: una selección hecha a mano (aunque sea de una sola lista) se respeta.
    if exists (select 1 from home_display_calendar where display_id = p_display_id)
       or exists (select 1 from home_display_task_list where display_id = p_display_id) then
        return;
    end if;

    insert into home_display_calendar (display_id, calendar_id)
    select p_display_id, cu.calendar_id
    from calendar_user cu
    join calendar c on c.id = cu.calendar_id
    where cu.user_id = v_display.linked_by and cu.dashboard
      and (cu.role = 'owner' or cu.can_edit)
      and c.home_id = v_display.home_id
    on conflict do nothing;
    insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id)
    select dc.calendar_id, v_display.app_user_id, 'viewer', false, true, v_display.home_id
    from home_display_calendar dc where dc.display_id = p_display_id
    on conflict do nothing;
    update calendar_user set dashboard = true
    where user_id = v_display.app_user_id
      and calendar_id in (select calendar_id from home_display_calendar where display_id = p_display_id);

    insert into home_display_task_list (display_id, task_list_id)
    select p_display_id, tlu.task_list_id
    from task_list_user tlu
    join task_list tl on tl.id = tlu.task_list_id
    where tlu.user_id = v_display.linked_by and tlu.dashboard
      and (tlu.role = 'owner' or tlu.can_edit)
      and tl.home_id = v_display.home_id
    on conflict do nothing;
    insert into task_list_user (task_list_id, user_id, role, widget, dashboard, home_id)
    select dt.task_list_id, v_display.app_user_id, 'viewer', false, true, v_display.home_id
    from home_display_task_list dt where dt.display_id = p_display_id
    on conflict do nothing;
    update task_list_user set dashboard = true
    where user_id = v_display.app_user_id
      and task_list_id in (select task_list_id from home_display_task_list where display_id = p_display_id);
end
$$;

revoke execute on function fn_display_seed_selection(bigint) from public, anon, authenticated;
grant execute on function fn_display_seed_selection(bigint) to service_role;

-- Cuerpo de 0055 + la selección inicial al final.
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

    -- 0058: la pantalla empieza con lo que quien la vincula ve en su dashboard (y puede editar).
    perform fn_display_seed_selection(v_display);

    update home_display_link set display_id = v_display, session = p_session where id = p_link_id;
    return json_build_object('display_id', v_display);
end
$$;

-- Backfill: pantallas activas que siguen sin nada elegido.
select fn_display_seed_selection(d.id)
from home_display d
where d.revoked_at is null
  and not exists (select 1 from home_display_calendar where display_id = d.id)
  and not exists (select 1 from home_display_task_list where display_id = d.id);

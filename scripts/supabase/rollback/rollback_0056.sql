-- rollback_0056.sql — Revierte 0056_calendario_tipos.sql (change calendario-tipos-base).
-- Restaura las firmas y cuerpos previos, copiados LITERALMENTE de su última definición (así md5 de
-- pg_get_functiondef = constantes medidas sobre el reset 0001-0055; ver supabase/DEPLOY_0056.md):
--   create_event, update_event, get_events, get_event_detail  ← 0030_event_end_date.sql
--   set_event_alarm, create_calendar                          ← 0020_home_write_guards.sql
--   update_calendar, get_calendars                            ← 0029_acl_can_edit.sql
--   create_home                                               ← 0023_create_home_admin_member.sql
--   fn_auth_user_created (y su revoke)                        ← 0027_registro_con_codigo_sin_hogar.sql
-- con sus ACL (authenticated y service_role; sin PUBLIC/anon). fn_apply_event_alarm (0006) no se toca.
-- Borra los helpers de 0056, las columnas nuevas de event, event_user y calendar, y la tabla calendar_type.
--
-- Datos que se PIERDEN: recurrencias (las series quedan como eventos sueltos en su ancla), recurrence_until,
-- notas, details, avisos de evento (event.alarm), all_day, los «sin aviso» (event_user.alarm_off: la fila
-- queda con alarm null, que equivale a no tener aviso propio) y calendar.type/defaults. Los calendarios
-- «Cumpleaños» creados por D4 se quedan como calendarios normales (A8). Recuperación: pg_dump previo.
-- Orden en prod: PRIMERO la Edge anterior (la Edge nueva lee calendar.type/defaults), DESPUÉS esta BD.
-- Idempotente: una segunda ejecución no falla (if exists / create or replace).
-- supabase_migrations.schema_migrations: la fila '0056' no se borra aquí.

begin;

-- Guarda LIFO: una migración posterior a 0056 registrada debe revertirse antes.
do $$
begin
    if exists (select 1 from supabase_migrations.schema_migrations where version > '0056') then
        raise exception 'rollback_0056: hay migraciones posteriores a 0056 aplicadas; revertirlas antes (orden LIFO)';
    end if;
exception when undefined_table then
    null;  -- sin esquema supabase_migrations (BD local sin CLI): no hay nada que comprobar
end $$;

drop function if exists create_event(bigint, text, text, integer, jsonb, text, boolean, text, text, text, jsonb, integer, boolean);
drop function if exists update_event(bigint, text, text, integer, jsonb, text, text, boolean, boolean, text, text, boolean, text, boolean, jsonb, integer, boolean, boolean);
drop function if exists set_event_alarm(bigint, integer, text, boolean);
drop function if exists create_calendar(text, text, boolean, boolean, text, text);
drop function if exists update_calendar(bigint, text, text, boolean, boolean, jsonb);

-- ── 0030 ──
-- create_event: cuerpo de 0029 + p_end_date (validación RN-2 antes de cualquier efecto).
create or replace function create_event(p_calendar_id bigint, p_title text, p_date_at text, p_alarm integer, p_person_ids jsonb, p_end_date text default null) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_id bigint;
    v_home bigint;
    v_role user_role;
    v_persons bigint[];
    v_end date;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    -- H0: espejo de phpEmpty (null, '', '0') e inputDateHour (usecases/events.ts:91)
    if p_title is null or p_title = '' or p_title = '0'
       or p_date_at is null or p_date_at !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$' then
        raise exception 'Title and date_at are required if text is not provided' using errcode = 'P0001';
    end if;
    -- 0030 (RN-2): fin opcional, 'YYYY-MM-DD' estricto, no anterior al día de inicio
    if nullif(p_end_date, '') is not null then
        if p_end_date !~ '^\d{4}-\d{2}-\d{2}$' then
            raise exception 'Invalid end date' using errcode = 'P0001';
        end if;
        begin
            v_end := p_end_date::date;
        exception when others then
            raise exception 'Invalid end date' using errcode = 'P0001';
        end;
        if to_char(v_end, 'YYYY-MM-DD') <> p_end_date then
            raise exception 'Invalid end date' using errcode = 'P0001';
        end if;
        if v_end < p_date_at::timestamp::date then
            raise exception 'End date cannot be before start date' using errcode = 'P0001';
        end if;
    end if;
    -- 1.8 (§2.2/§2.3/§3.2): validación de personas → lock → ACL → event.create → event.assign
    v_persons := fn_person_ids_array(p_person_ids);
    v_home := fn_home_of_calendar(p_calendar_id);
    if v_home is null then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    perform fn_home_write_lock(v_home);
    select role into v_role from calendar_user where calendar_id = p_calendar_id and user_id = v_me for share;
    if v_role is null then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    -- 0029 (E2): tope adicional, permiso de edición en el ACL (owner o can_edit)
    if not fn_calendar_editable(p_calendar_id) then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    if not fn_has_permission(v_home, 'event.create') then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    -- Q-C (a): event.assign solo si el conjunto deja de ser vacío (null = no tocar; [] = vacío)
    if v_persons is not null and cardinality(v_persons) > 0
       and not fn_has_permission(v_home, 'event.assign') then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    insert into event (calendar_id, title, date_at, end_date)
    values (p_calendar_id, p_title, p_date_at::timestamp, v_end) returning id into v_id;
    perform fn_apply_event_alarm(v_id, null, null, p_alarm, v_me);
    if v_persons is not null and cardinality(v_persons) > 0 then
        perform fn_sync_assignments('event_person', 'event_id', v_id, p_person_ids);
    end if;
    return get_event_detail(v_id);
end $$;

-- update_event: cuerpo de 0029 + p_end_date / p_end_date_set (RN-2, RN-3, RN-4, A8).
create or replace function update_event(p_id bigint, p_title text, p_date_at text, p_alarm integer, p_person_ids jsonb, p_timezone text, p_end_date text default null, p_end_date_set boolean default false) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_routine_id bigint;
    v_routine_date date;
    v_home bigint;
    v_role user_role;
    v_persons bigint[];
    v_changed boolean;
    v_set boolean := coalesce(p_end_date_set, false) or nullif(p_end_date, '') is not null;
    v_new_end date;
    v_stored_end date;
    v_final_end date;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    -- H0: título/fecha ANTES de fn_materialize_my_routines (sin efectos si falla;
    -- usecases/events.ts:116)
    if p_title is null or p_title = '' or p_title = '0'
       or p_date_at is null or p_date_at !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$' then
        raise exception 'Event ID, title, and date_at are required' using errcode = 'P0001';
    end if;
    -- 0030 (RN-2): formato y rango del fin enviado, también antes de cualquier efecto
    if v_set and nullif(p_end_date, '') is not null then
        if p_end_date !~ '^\d{4}-\d{2}-\d{2}$' then
            raise exception 'Invalid end date' using errcode = 'P0001';
        end if;
        begin
            v_new_end := p_end_date::date;
        exception when others then
            raise exception 'Invalid end date' using errcode = 'P0001';
        end;
        if to_char(v_new_end, 'YYYY-MM-DD') <> p_end_date then
            raise exception 'Invalid end date' using errcode = 'P0001';
        end if;
        if v_new_end < p_date_at::timestamp::date then
            raise exception 'End date cannot be before start date' using errcode = 'P0001';
        end if;
    end if;
    -- 1.8 (§2.2/§2.3/§3.2/§3.8): validación de personas → lock → ACL → event.edit →
    -- event.assign si cambia el conjunto → materialización → lookup → escritura. Si validación,
    -- lock, ACL o permiso fallan, no hay efecto secundario (R1-06).
    v_persons := fn_person_ids_array(p_person_ids);
    v_home := fn_home_of_event(p_id);
    if v_home is null then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    perform fn_home_write_lock(v_home);
    select role into v_role from calendar_user
    where calendar_id = (select calendar_id from event where id = p_id) and user_id = v_me for share;
    if v_role is null then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    -- 0029 (E2): tope adicional, permiso de edición en el ACL (owner o can_edit)
    if not fn_calendar_editable((select calendar_id from event where id = p_id)) then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    if not fn_has_permission(v_home, 'event.edit') then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    -- Q-C (a): event.assign solo si el conjunto mostrado cambia (null = no tocar; A-13: sin sync
    -- si no hay cambio, para no escribir filas ocultas de event_person en sesión de rutina)
    v_changed := v_persons is not null and v_persons is distinct from fn_event_assigned_ids(p_id);
    if v_changed and not fn_has_permission(v_home, 'event.assign') then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    -- EventUpdate.php:14: materializeForUser ANTES del lookup (interno, sin service_role)
    perform fn_materialize_my_routines(p_timezone);
    select e.routine_id, e.routine_date, e.end_date into v_routine_id, v_routine_date, v_stored_end
    from event e where e.id = p_id;
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    -- 0030: fin efectivo. Ausente = conserva el guardado (A8: se revalida contra el nuevo inicio).
    if v_set then
        v_final_end := v_new_end;
    else
        v_final_end := v_stored_end;
        if v_final_end is not null and v_final_end < p_date_at::timestamp::date then
            raise exception 'End date cannot be before start date' using errcode = 'P0001';
        end if;
    end if;
    -- RN-4: los eventos de rutina no llevan fecha de fin
    if v_routine_id is not null and v_final_end is not null then
        raise exception 'Routine events cannot have an end date' using errcode = 'P0001';
    end if;
    -- Event::update (Event.php:221-227): sesión de rutina → routine_exception antes de escribir
    if v_routine_id is not null then
        insert into routine_exception (routine_id, routine_date, title, date_at, cancelled)
        values (v_routine_id, v_routine_date, p_title, p_date_at::timestamp, false)
        on conflict (routine_id, routine_date) do update
            set title = excluded.title, date_at = excluded.date_at, cancelled = excluded.cancelled;
    end if;
    update event set title = p_title, date_at = p_date_at::timestamp, end_date = v_final_end,
        updated_at = (now() at time zone 'UTC')
    where id = p_id;
    perform fn_apply_event_alarm(p_id, v_routine_id, v_routine_date, p_alarm, v_me);
    if v_changed then
        perform fn_sync_assignments('event_person', 'event_id', p_id, p_person_ids);
    end if;
    return get_event_detail(p_id);
end $$;

-- ACL de las firmas nuevas (mismo patrón que 0006/0020: sin PUBLIC/anon)
revoke execute on function create_event(bigint, text, text, integer, jsonb, text) from public, anon;
revoke execute on function update_event(bigint, text, text, integer, jsonb, text, text, boolean) from public, anon;
grant execute on function create_event(bigint, text, text, integer, jsonb, text) to authenticated, service_role;
grant execute on function update_event(bigint, text, text, integer, jsonb, text, text, boolean) to authenticated, service_role;

-- get_events: cuerpo de 0020 + 'end_date' en el JSON + solape RN-5. Firma y ACL intactas.
create or replace function get_events(p_start_date text default null::text, p_end_date text default null::text, p_routine boolean default null::boolean, p_timezone text default null::text, p_dashboard boolean default null::boolean, p_calendar_id bigint default null::bigint, p_person_id bigint default null::bigint, p_search text default null::text, p_limit integer default null::integer, p_offset integer default null::integer, p_order_mode text default null::text, p_widget boolean default null::boolean) returns json
language sql stable set search_path = public as $$
    select coalesce(
        json_agg(json_build_object(
            'id', ev.id,
            'calendar_id', ev.calendar_id,
            'routine_id', ev.routine_id,
            'routine_date', ev.routine_date,
            'calendar_color', ev.calendar_color,
            'calendar_name', ev.calendar_name,
            'title', ev.title,
            'date_at', ev.date_at,
            'end_date', ev.end_date,
            'alarm', ev.alarm,
            'persons', ev.persons,
            'created_at', ev.created_at,
            'updated_at', ev.updated_at
        ) order by (case when upper(coalesce(p_order_mode, '')) = 'DESC' then ev.date_at end) desc,
                   (case when upper(coalesce(p_order_mode, '')) = 'DESC' then null else ev.date_at end) asc,
                   ev.id asc),
        '[]'::json)
    from (
        select e.id,
               e.calendar_id,
               e.routine_id,
               to_char(e.routine_date, 'YYYY-MM-DD') as routine_date,
               c.color as calendar_color,
               c.name as calendar_name,
               e.title,
               to_char(e.date_at, 'YYYY-MM-DD HH24:MI:SS') as date_at,
               to_char(e.end_date, 'YYYY-MM-DD') as end_date,
               eu.alarm,
               coalesce(fn_event_persons(e.id), '[]'::json) as persons,
               to_char(e.created_at, 'YYYY-MM-DD HH24:MI:SS') as created_at,
               to_char(e.updated_at, 'YYYY-MM-DD HH24:MI:SS') as updated_at
        from event e
        -- 1.8 (§3.3): visibilidad ACL ∪ admin (Q1); la alarma es siempre la del llamante
        left join calendar_user cu on cu.calendar_id = e.calendar_id and cu.user_id = fn_my_user_id()
        inner join calendar c on c.id = e.calendar_id
        left join event_user eu on eu.event_id = e.id and eu.user_id = fn_my_user_id()
        where e.calendar_id in (select fn_visible_calendar_ids())
          and (p_calendar_id is null or p_calendar_id = 0 or e.calendar_id = p_calendar_id)
          and (p_search is null or e.title ilike '%' || p_search || '%')
          -- RN-5: sin end_date se reduce al predicado de 0020; con end_date el evento dura hasta
          -- el final de ese día (end_date + 1 día, exclusive)
          and (p_start_date is null or e.date_at >= p_start_date::timestamp
               or (e.end_date is not null and e.end_date::timestamp + interval '1 day' > p_start_date::timestamp))
          and (p_end_date is null or e.date_at <= p_end_date::timestamp)
          and (p_widget is null or cu.widget = p_widget)
          and (p_dashboard is null or cu.dashboard = p_dashboard)
          and (p_routine is null or (e.routine_id is not null) = p_routine)
          and (p_person_id is null or p_person_id = 0 or
               exists (select 1 from event_person ep2 where e.routine_id is null and ep2.event_id = e.id and ep2.person_id = p_person_id)
            or exists (select 1 from routine_person rp2 where rp2.routine_id = e.routine_id and rp2.person_id = p_person_id))
        order by (case when upper(coalesce(p_order_mode, '')) = 'DESC' then e.date_at end) desc,
                 (case when upper(coalesce(p_order_mode, '')) = 'DESC' then null else e.date_at end) asc,
                 e.id asc
        limit case when p_limit > 0 then p_limit end
        offset case when p_offset > 0 then p_offset end
    ) ev
$$;

-- get_event_detail: cuerpo de 0020 + 'end_date'.
create or replace function get_event_detail(p_id bigint) returns json
language plpgsql stable security definer set search_path = public as $$
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    if not fn_event_visible(p_id) then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    return (
        select json_build_object(
            'id', e.id, 'calendar_id', e.calendar_id, 'title', e.title,
            'date_at', to_char(e.date_at, 'YYYY-MM-DD HH24:MI:SS'),
            'end_date', to_char(e.end_date, 'YYYY-MM-DD'),
            'created_at', to_char(e.created_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_at', to_char(e.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'routine_id', e.routine_id,
            'routine_date', to_char(e.routine_date, 'YYYY-MM-DD'),
            'alarm', eu.alarm,
            'persons', coalesce(fn_event_persons(e.id), '[]'::json))
        from event e
        left join event_user eu on eu.event_id = e.id and eu.user_id = fn_my_user_id()
        where e.id = p_id
    );
end $$;

-- ── 0020 ──
create or replace function set_event_alarm(p_event_id bigint, p_alarm integer, p_timezone text) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_routine_id bigint;
    v_routine_date date;
    v_home bigint;
    v_role user_role;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    -- 1.8 (§2.2/§2.3): lock → ACL (alarma propia, event_user) → materialización → lookup →
    -- escritura. Sin permiso de contenido (solo escribe la fila event_user del llamante).
    v_home := fn_home_of_event(p_event_id);
    if v_home is null then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    perform fn_home_write_lock(v_home);
    select role into v_role from calendar_user
    where calendar_id = (select calendar_id from event where id = p_event_id) and user_id = v_me for share;
    if v_role is null then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    -- EventAlarm.php:13: materializeForUser ANTES del lookup (interno, sin service_role)
    perform fn_materialize_my_routines(p_timezone);
    select e.routine_id, e.routine_date into v_routine_id, v_routine_date
    from event e where e.id = p_event_id;
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    perform fn_apply_event_alarm(p_event_id, v_routine_id, v_routine_date, p_alarm, v_me);
    return get_event_detail(p_event_id);
end $$;

create or replace function create_calendar(p_name text, p_color text, p_widget boolean, p_dashboard boolean) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_home bigint;
    v_id bigint;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    -- 1.8 (§3.1): alta raíz — solo lock del hogar (miembro basta, Q2); sin ACL ni permiso
    perform fn_home_write_lock(v_home);
    insert into calendar (name, color, token, home_id)
    values (p_name, coalesce(p_color, '#6923E2'), fn_new_token(), v_home)
    returning id into v_id;
    insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id)
    values (v_id, v_me, 'owner', p_widget, p_dashboard, v_home);
    return (
        select json_build_object(
            'id', c.id, 'name', c.name, 'color', c.color, 'token', c.token,
            'created_at', to_char(c.created_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_at', to_char(c.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'home_id', c.home_id)
        from calendar c where c.id = v_id
    );
end $$;

revoke execute on function create_calendar(text, text, boolean, boolean) from public, anon;
revoke execute on function set_event_alarm(bigint, integer, text) from public, anon;
grant execute on function create_calendar(text, text, boolean, boolean) to authenticated, service_role;
grant execute on function set_event_alarm(bigint, integer, text) to authenticated, service_role;

-- ── 0029 ──
-- update_calendar: cuerpo de 0020_home_write_guards.sql; nombre/color/orden con permiso de edición (E3, respuesta 2).
create or replace function update_calendar(p_id bigint, p_name text, p_color text, p_widget boolean, p_dashboard boolean) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_role user_role;
    v_home bigint;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    -- 1.8 (§2.2/§2.3): lock del hogar primero → ACL tras el lock (for share) → owner → permiso
    v_home := fn_home_of_calendar(p_id);
    if v_home is null then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    perform fn_home_write_lock(v_home);
    select role into v_role from calendar_user where calendar_id = p_id and user_id = v_me for share;
    if v_role is null then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    -- Metadatos (name/color): owner + calendar.manage; solo widget/dashboard: basta la ACL (§5.1)
    if (p_name, p_color) is distinct from (select (name, color) from calendar where id = p_id)
       and (not fn_calendar_editable(p_id) or not fn_has_permission(v_home, 'calendar.manage')) then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    update calendar set name = p_name, color = p_color, updated_at = (now() at time zone 'UTC')
    where id = p_id;
    update calendar_user set widget = p_widget, dashboard = p_dashboard
    where calendar_id = p_id and user_id = v_me;
    return (
        select json_build_object(
            'id', c.id, 'name', c.name, 'color', c.color, 'token', c.token,
            'created_at', to_char(c.created_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_at', to_char(c.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'home_id', c.home_id)
        from calendar c where c.id = p_id
    );
end $$;

revoke execute on function update_calendar(bigint, text, text, boolean, boolean) from public, anon;
grant execute on function update_calendar(bigint, text, text, boolean, boolean) to authenticated, service_role;

-- get_calendars: cuerpo de 0020_home_write_guards.sql + clave aditiva `can_edit` (E6).
create or replace function get_calendars() returns json
language plpgsql stable security definer set search_path = public as $$
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    if fn_active_home_id() is not null then
        perform fn_require_member(fn_active_home_id());
    end if;
    return (
        select coalesce(json_agg(json_build_object(
            'id', c.id, 'name', c.name, 'color', c.color, 'token', c.token,
            'created_at', to_char(c.created_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_at', to_char(c.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'widget', coalesce(cu.widget, false)::int,
            'dashboard', coalesce(cu.dashboard, false)::int,
            'upcoming_event_count', coalesce(ec.cnt, 0),
            'home_id', c.home_id,
            'can_edit', coalesce(cu.role = 'owner' or cu.can_edit, false)
        ) order by c.name collate "C"), '[]'::json)
        from calendar c
        -- 1.8 (§3.3): ACL izquierda (admin sin ACL: widget/dashboard false, A-5) + visibilidad
        -- fn_visible_calendar_ids (ACL ∪ admin, Q1)
        left join calendar_user cu on cu.calendar_id = c.id and cu.user_id = fn_my_user_id()
        left join lateral (
            select count(*) as cnt from event e
            where e.calendar_id = c.id and e.routine_id is null
              and e.date_at >= (now() at time zone 'UTC')
        ) ec on true
        where c.id in (select fn_visible_calendar_ids())
          and (fn_active_home_id() is null or c.home_id = fn_active_home_id())
    );
end $$;

-- ── 0023 ──
create or replace function create_home(p_name text, p_timezone text) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_id bigint;
    v_name text;
    v_hm bigint;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    if btrim(coalesce(p_name, '')) = '' then
        raise exception 'Name is required' using errcode = 'P0001';
    end if;
    insert into home (name, timezone, created_by)
    values (btrim(p_name), coalesce(p_timezone, 'Europe/Madrid'), v_me)
    returning id into v_id;
    insert into home_membership (home_id, app_user_id, role) values (v_id, v_me, 'admin');
    -- Primer miembro: el propio admin (B068nfHn).
    select u.name into v_name from app_user u where u.id = v_me;
    insert into home_member (home_id, kind, name, status, app_user_id, created_by)
    values (v_id, 'adult', coalesce(nullif(btrim(v_name), ''), 'Admin'), 'active', v_me, v_me)
    returning id into v_hm;
    -- Fila person 1:1 con el home_member (mismo patrón que accept_home_invitation).
    insert into person (user_id, home_id, home_member_id, name, color)
    values (v_me, v_id, v_hm, coalesce(nullif(btrim(v_name), ''), 'Admin'), '#6923E2');
    return (
        select json_build_object(
            'id', h.id, 'name', h.name, 'timezone', h.timezone, 'is_personal', h.is_personal,
            'created_at', to_char(h.created_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_at', to_char(h.updated_at, 'YYYY-MM-DD HH24:MI:SS'))
        from home h where h.id = v_id
    );
end $$;

-- ── 0027 ──
create or replace function fn_auth_user_created() returns trigger
language plpgsql security definer set search_path = public as $$
declare
    v_user_id bigint;
    v_name text := coalesce(new.raw_user_meta_data->>'name', split_part(coalesce(new.email, ''), '@', 1));
    v_home bigint;
    v_hm bigint;
    v_color text;
    v_pname text;
begin
    insert into app_user (auth_uid, name, email, created_at, updated_at)
    values (new.id, v_name, new.email, (now() at time zone 'UTC'), (now() at time zone 'UTC'))
    on conflict (auth_uid) do nothing
    returning id into v_user_id;
    if v_user_id is null then
        select id into v_user_id from app_user where auth_uid = new.id;
    end if;
    if exists (select 1 from home_membership where app_user_id = v_user_id) then
        return new;  -- ya tiene hogar (usuario previo o re-ejecución): no duplicar
    end if;
    if coalesce(new.raw_user_meta_data->>'invitation_pending', '') = 'true' then
        return new;  -- registro con código: sin hogar personal; acepta la invitación después
    end if;
    insert into home (name, is_personal, created_by) values ('Hogar de ' || v_name, true, v_user_id)
    returning id into v_home;
    insert into home_membership (home_id, app_user_id, role) values (v_home, v_user_id, 'admin');
    update app_user set default_home_id = v_home where id = v_user_id;
    -- Primer miembro: el propio admin (como create_home, 0023); person 1:1 vinculada.
    -- Sin fn_validate_person_fields: lanzaría con nombre vacío o >50 y abortaría el alta en auth.users.
    v_pname := left(coalesce(nullif(btrim(v_name), ''), 'Admin'), 50);
    v_color := '#6923E2';
    select id into v_hm from home_member where home_id = v_home and app_user_id = v_user_id;
    if v_hm is null then
        insert into home_member (home_id, kind, name, color, status, app_user_id, created_by)
        values (v_home, 'adult', v_pname, v_color, 'active', v_user_id, v_user_id)
        returning id into v_hm;
    end if;
    if not exists (select 1 from person where home_member_id = v_hm) then
        insert into person (user_id, home_id, home_member_id, name, color)
        values (v_user_id, v_home, v_hm, v_pname, v_color);
    end if;
    return new;
end $$;
revoke execute on function fn_auth_user_created() from public, anon, authenticated;

-- ── Helpers, columnas y catálogo de 0056 ──
drop function if exists fn_create_default_calendars(bigint, bigint);
drop function if exists fn_share_calendar_with_home(bigint, bigint, bigint);
drop function if exists fn_apply_event_alarm_own(bigint, bigint, date, integer, boolean, bigint, boolean);
drop function if exists fn_event_occurrence_of(timestamp, text, date, timestamp, text);
drop function if exists fn_event_alarm_effective(bigint, boolean, integer, boolean, integer, jsonb, jsonb);
drop function if exists fn_render_event_title(text, jsonb);
drop function if exists fn_validate_event_details(text, bigint, jsonb);
drop function if exists fn_validate_calendar_defaults(jsonb);
drop function if exists fn_calendar_defaults(bigint);

alter table event_user drop constraint if exists event_user_alarm_off_check;
alter table event_user drop column if exists alarm_off;
alter table event drop constraint if exists event_recurrence_until_check;
alter table event drop constraint if exists event_recurrence_routine_check;
alter table event drop constraint if exists event_recurrence_end_date_check;
alter table event drop column if exists all_day;
alter table event drop column if exists recurrence;
alter table event drop column if exists recurrence_until;
alter table event drop column if exists notes;
alter table event drop column if exists details;
alter table event drop column if exists alarm;
alter table calendar drop column if exists type;
alter table calendar drop column if exists defaults;
drop table if exists calendar_type;

commit;

notify pgrst, 'reload schema';

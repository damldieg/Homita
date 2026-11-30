-- 0056_calendario_tipos.sql — change calendario-tipos-base (fase 01 de tipos de calendario, D-026).
-- Extensión ADITIVA al contrato PHP-compat (D-008): un cliente que no manda las claves nuevas ve el mismo
-- contrato (mismas claves, más claves nuevas al final de cada objeto).
--
-- Esquema:
--   * calendar_type (catálogo de solo lectura; semilla general y birthday). SELECT para authenticated.
--   * calendar.type (default 'general', FK) y calendar.defaults (objeto; claves recurrence, all_day, alarm,
--     title_template). Las filas existentes quedan en 'general' / {}.
--   * event: all_day, recurrence (yearly|monthly), recurrence_until, notes, details (objeto) y alarm (aviso
--     del evento, compartido por todos los miembros; solo lo escribe la clave nueva `event_alarm`).
--   * event_user.alarm_off: «sin aviso» explícito de una cuenta.
--
-- Aviso efectivo (fn_event_alarm_effective; lo devuelven get_events y get_event_detail como `alarm` +
-- `alarm_source`): rutina → solo el propio (sin herencia); propio (event_user.alarm) → 'own'; alarm_off →
-- (null, 'own'); llamante sin ACL (admin que ve sin fila en calendar_user) → (null, null); event.alarm →
-- 'event'; calendar.defaults.alarm → 'calendar' (clave presente con null = sin aviso); calendar_type →
-- 'type'. Los defaults NO se copian al evento: se heredan al leer. En calendarios 'general' sin defaults y
-- sin event.alarm (todo lo existente) el aviso efectivo es exactamente event_user.alarm, como antes.
--
-- «Sin aviso» (Q3): set_event_alarm(null) borra la fila propia (= vuelve a heredar); `alarm_off = true` la
-- marca como «sin aviso». En create/update, `alarm` null conserva una fila alarm_off (un cliente viejo que
-- leyó alarm null no reactiva el aviso) y el anti-fijado no crea una anulación igual a lo heredado (los
-- clientes viejos reenvían el `alarm` efectivo que leyeron). fn_apply_event_alarm (0006) no cambia.
--
-- Ocurrencias (D1): se calculan al leer en get_events. Rango cerrado = una fila por ocurrencia; solo start =
-- la primera ≥ start; solo end = la última ≤ end; sin rango = la primera con fecha ≥ hoy en p_timezone. La
-- fila lleva el id de la serie y `date_at` = fecha y hora de la ocurrencia; occurrence_date y years son
-- claves nuevas. La ocurrencia k es ancla + k años/meses (Postgres recorta al último día del mes). En
-- update, si `date_at` es una ocurrencia de la serie guardada se conserva el ancla (ancla protegida).
-- Tope (R1-04, D-027 b): en rango cerrado, como mucho 500 ocurrencias por serie (las primeras ≥ start);
-- el resto se trunca sin error. Solo end parte del menor de end y recurrence_until (R1-02). `years` solo
-- con details.year entero en 1..9999 (si no, null), y `year` se valida en todos los tipos (R1-01, D-027 c).
-- Pendiente para la fase 05 (D-027 d, R1-05): el marco pide solo start (hace 12 meses) y recibiría una sola
-- ocurrencia por serie; debe pedir rango cerrado antes de que haya series en uso.
--
-- D4: create_home y fn_auth_user_created (alta sin código) crean el calendario «Cumpleaños» (birthday)
-- del owner (fn_create_default_calendars). Los hogares existentes no cambian. share 'home' nunca da filas
-- calendar_user a cuentas de pantalla (R1-03, D-027 a).
--
-- Firmas nuevas por DROP + CREATE con DEFAULT en los parámetros nuevos (patrón 0030): las llamadas antiguas
-- siguen resolviendo. get_events (invoker, language sql), get_event_detail, get_calendars, create_home y
-- fn_auth_user_created se reemplazan sin cambiar la firma.
--
-- Reversa: scripts/supabase/rollback/rollback_0056.sql (pierde recurrencias, notas, details, avisos de
-- evento y alarm_off; ver supabase/DEPLOY_0056.md). Orden de despliegue: BD → Edge; rollback: Edge → BD.

begin;

-- ─────────────────── (a) Esquema ───────────────────

create table calendar_type (
    code text primary key,
    name text not null,
    icon text not null,
    color text not null,
    defaults jsonb not null default '{}' check (jsonb_typeof(defaults) = 'object'),
    fields jsonb not null default '[]' check (jsonb_typeof(fields) = 'array'),
    sort integer not null
);

insert into calendar_type (code, name, icon, color, defaults, fields, sort) values
    ('general', 'General', 'calendar', '#6923E2', '{}', '[]', 1),
    ('birthday', 'Cumpleaños', 'gift', '#EC4899',
     '{"recurrence": "yearly", "all_day": true, "alarm": 0, "title_template": "Cumpleaños de {name}"}',
     '[{"key": "name", "type": "text", "required": true, "max": 100},
       {"key": "person_id", "type": "person", "required": false},
       {"key": "year", "type": "year", "required": false}]',
     2);

alter table calendar_type enable row level security;
create policy calendar_type_select on calendar_type for select to authenticated using (true);
revoke all on table calendar_type from public, anon, authenticated;
grant select on table calendar_type to authenticated, service_role;
revoke insert, update, delete, truncate on table calendar_type from service_role;

alter table calendar
    add column type text not null default 'general' references calendar_type (code),
    add column defaults jsonb not null default '{}'
        constraint calendar_defaults_object check (jsonb_typeof(defaults) = 'object');

alter table event
    add column all_day boolean not null default false,
    add column recurrence text null constraint event_recurrence_check check (recurrence in ('yearly', 'monthly')),
    add column recurrence_until date null,
    add column notes text null constraint event_notes_check check (char_length(notes) <= 2000),
    add column details jsonb not null default '{}'
        constraint event_details_object check (jsonb_typeof(details) = 'object'),
    add column alarm integer null constraint event_alarm_check check (alarm >= 0),
    add constraint event_recurrence_until_check
        check (recurrence_until is null or (recurrence is not null and recurrence_until >= date_at::date)),
    add constraint event_recurrence_routine_check check (routine_id is null or recurrence is null),
    add constraint event_recurrence_end_date_check check (recurrence is null or end_date is null);

alter table event_user
    add column alarm_off boolean not null default false,
    add constraint event_user_alarm_off_check check (not alarm_off or alarm is null);

-- ─────────────────── (b) Helpers internos ───────────────────

-- Defaults efectivos de un calendario: los del tipo con los del calendario encima.
create or replace function fn_calendar_defaults(p_calendar_id bigint) returns jsonb
language sql stable security definer set search_path = public as $$
    select coalesce(ct.defaults, '{}'::jsonb) || c.defaults
    from calendar c
    left join calendar_type ct on ct.code = c.type
    where c.id = p_calendar_id
$$;

-- calendar.defaults: objeto con claves recurrence ('yearly'|'monthly'|null), all_day (bool), alarm (int ≥ 0
-- o null) y title_template (string ≤ 100). Otra clave o tipo → 'Invalid defaults'.
create or replace function fn_validate_calendar_defaults(p_defaults jsonb) returns void
language plpgsql immutable set search_path = public as $$
declare
    v_key text;
    v_val jsonb;
    v_num numeric;
begin
    if p_defaults is null or jsonb_typeof(p_defaults) <> 'object' then
        raise exception 'Invalid defaults' using errcode = 'P0001';
    end if;
    for v_key, v_val in select key, value from jsonb_each(p_defaults) loop
        if v_key = 'recurrence' then
            if not (jsonb_typeof(v_val) = 'null'
                    or (jsonb_typeof(v_val) = 'string' and v_val #>> '{}' in ('yearly', 'monthly'))) then
                raise exception 'Invalid defaults' using errcode = 'P0001';
            end if;
        elsif v_key = 'all_day' then
            if jsonb_typeof(v_val) <> 'boolean' then
                raise exception 'Invalid defaults' using errcode = 'P0001';
            end if;
        elsif v_key = 'alarm' then
            if jsonb_typeof(v_val) = 'null' then
                continue;
            end if;
            if jsonb_typeof(v_val) <> 'number' then
                raise exception 'Invalid defaults' using errcode = 'P0001';
            end if;
            v_num := (v_val #>> '{}')::numeric;
            if v_num <> trunc(v_num) or v_num < 0 or v_num > 2147483647 then
                raise exception 'Invalid defaults' using errcode = 'P0001';
            end if;
        elsif v_key = 'title_template' then
            if jsonb_typeof(v_val) <> 'string' or char_length(v_val #>> '{}') > 100 then
                raise exception 'Invalid defaults' using errcode = 'P0001';
            end if;
        else
            raise exception 'Invalid defaults' using errcode = 'P0001';
        end if;
    end loop;
end $$;

-- details de un evento según los `fields` del tipo: objeto ≤ 4 KB; obligatorios → '<Tipo> <clave> is
-- required' (p. ej. 'Birthday name is required'); text 1..max; year entero 1900..año actual; person =
-- persona del MISMO hogar que el calendario (guarda cross-tenant, 'Invalid person'). Claves fuera de
-- `fields` se permiten, salvo `year`: en cualquier tipo (también 'general', con details libres), si viene
-- (no null ni texto vacío) es un entero 1900..año actual (R1-01 de la revisión: `years` de get_events).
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

-- Título desde la plantilla del tipo/calendario: '{clave}' → details.clave (texto, número o booleano; si
-- no, ''). Resultado vacío → null.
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

-- Aviso efectivo (§3 del plan). Pura: sin lecturas. La usan get_events (invoker) y get_event_detail.
create or replace function fn_event_alarm_effective(
    p_routine_id bigint, p_has_acl boolean, p_eu_alarm integer, p_eu_off boolean, p_ev_alarm integer,
    p_cal_defaults jsonb, p_type_defaults jsonb, out alarm integer, out source text
) language sql immutable as $$
    select
        case
            when p_routine_id is not null then p_eu_alarm
            when p_eu_alarm is not null then p_eu_alarm
            when coalesce(p_eu_off, false) then null
            when not coalesce(p_has_acl, false) then null
            when p_ev_alarm is not null then p_ev_alarm
            when coalesce(p_cal_defaults ? 'alarm', false) then (p_cal_defaults ->> 'alarm')::integer
            when coalesce(p_type_defaults ? 'alarm', false) then (p_type_defaults ->> 'alarm')::integer
        end,
        case
            when p_routine_id is not null then case when p_eu_alarm is not null then 'own' end
            when p_eu_alarm is not null then 'own'
            when coalesce(p_eu_off, false) then 'own'
            when not coalesce(p_has_acl, false) then null
            when p_ev_alarm is not null then 'event'
            when coalesce(p_cal_defaults ? 'alarm', false) then 'calendar'
            when coalesce(p_type_defaults ? 'alarm', false) then 'type'
        end
$$;

-- Ocurrencia de una serie respecto de p_ts: 'next' = primera ≥ p_ts, 'prev' = última ≤ p_ts, 'exact' =
-- p_ts si es una ocurrencia. La k-ésima es ancla + k años/meses (sin acumular recortes); respeta p_until.
-- La ocurrencia k cae en el periodo (año o mes) del ancla + k, así que basta mirar k-1..k+1.
create or replace function fn_event_occurrence_of(
    p_anchor timestamp, p_recurrence text, p_until date, p_ts timestamp, p_mode text
) returns timestamp
language sql immutable set search_path = public as $$
    select x.occ
    from (
        select p_anchor + case when p_recurrence = 'yearly' then make_interval(years => g.k)
                               else make_interval(months => g.k) end as occ,
               g.k
        from (select case when p_recurrence = 'yearly'
                          then extract(year from p_ts)::int - extract(year from p_anchor)::int
                          else (extract(year from p_ts)::int * 12 + extract(month from p_ts)::int)
                               - (extract(year from p_anchor)::int * 12 + extract(month from p_anchor)::int)
                     end as kc) c
        cross join lateral generate_series(greatest(0, c.kc - 1), greatest(0, c.kc + 1)) g(k)
    ) x
    where p_anchor is not null and p_ts is not null and p_recurrence in ('yearly', 'monthly')
      and (p_until is null or x.occ::date <= p_until)
      and case p_mode when 'next' then x.occ >= p_ts
                      when 'prev' then x.occ <= p_ts
                      else x.occ = p_ts end
    order by case when p_mode = 'prev' then -x.k else x.k end
    limit 1
$$;

-- Escritura de la alarma propia en eventos (§3 «sin aviso»). Rutinas: delega en fn_apply_event_alarm
-- (alarm_off = null, las rutinas no heredan). Manual: alarm_off → fila (null, true); alarm → fila (alarm,
-- false) salvo anti-fijado (p_from_edit, sin fila propia y alarm = heredado); null → borra la fila, salvo
-- p_from_edit con una fila alarm_off (se conserva).
create or replace function fn_apply_event_alarm_own(
    p_event_id bigint, p_routine_id bigint, p_routine_date date, p_alarm integer, p_alarm_off boolean,
    p_user_id bigint, p_from_edit boolean
) returns void language plpgsql security definer set search_path = public as $$
declare
    v_found boolean;
    v_off boolean;
    v_inherited integer;
begin
    if p_alarm is not null and p_alarm < 0 then
        raise exception 'Alarm must be nonnegative minutes or null' using errcode = 'P0001';
    end if;
    if coalesce(p_alarm_off, false) and p_alarm is not null then
        raise exception 'Alarm must be null when alarm_off is true' using errcode = 'P0001';
    end if;
    if p_routine_id is not null then
        perform fn_apply_event_alarm(p_event_id, p_routine_id, p_routine_date, p_alarm, p_user_id);
        return;
    end if;
    if coalesce(p_alarm_off, false) then
        insert into event_user (event_id, user_id, alarm, alarm_off)
        values (p_event_id, p_user_id, null, true)
        on conflict (event_id, user_id) do update
            set alarm = null, alarm_off = true, updated_at = (now() at time zone 'UTC');
        return;
    end if;
    select true, eu.alarm_off into v_found, v_off
    from event_user eu where eu.event_id = p_event_id and eu.user_id = p_user_id;
    v_found := coalesce(v_found, false);
    if p_alarm is not null then
        if coalesce(p_from_edit, false) and not v_found then
            select (fn_event_alarm_effective(null, cu.id is not null, null, false, e.alarm, c.defaults, ct.defaults)).alarm
            into v_inherited
            from event e
            inner join calendar c on c.id = e.calendar_id
            left join calendar_type ct on ct.code = c.type
            left join calendar_user cu on cu.calendar_id = e.calendar_id and cu.user_id = p_user_id
            where e.id = p_event_id;
            if v_inherited is not distinct from p_alarm then
                return;
            end if;
        end if;
        insert into event_user (event_id, user_id, alarm, alarm_off)
        values (p_event_id, p_user_id, p_alarm, false)
        on conflict (event_id, user_id) do update
            set alarm = excluded.alarm, alarm_off = false, updated_at = (now() at time zone 'UTC');
        return;
    end if;
    if coalesce(p_from_edit, false) and v_found and v_off then
        return;
    end if;
    delete from event_user where event_id = p_event_id and user_id = p_user_id;
end $$;

-- Comparte un calendario con todas las cuentas actuales del hogar salvo p_except_user (D5): viewer con
-- can_edit = true, widget/dashboard true. Mismo on conflict que set_calendar_user_access (0029).
-- Nunca las cuentas de pantalla (home_member.kind = 'display' o con fila en home_display, D-027 a): su
-- selección de calendarios es solo de display.manage (home_display_calendar, 0049/0054).
create or replace function fn_share_calendar_with_home(p_calendar_id bigint, p_home_id bigint, p_except_user bigint)
returns void language sql security definer set search_path = public as $$
    insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id, can_edit)
    select p_calendar_id, hm.app_user_id, 'viewer', true, true, p_home_id, true
    from home_membership hm
    where hm.home_id = p_home_id and hm.app_user_id is distinct from p_except_user
      and not exists (select 1 from home_member m
                      where m.home_id = p_home_id and m.app_user_id = hm.app_user_id and m.kind = 'display')
      and not exists (select 1 from home_display d where d.app_user_id = hm.app_user_id)
    order by hm.app_user_id
    on conflict (calendar_id, user_id) do update set can_edit = excluded.can_edit
$$;

-- D4: calendarios por defecto de un hogar nuevo (hoy, «Cumpleaños» de tipo birthday del owner).
create or replace function fn_create_default_calendars(p_home_id bigint, p_owner bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
    v_cal bigint;
begin
    insert into calendar (name, color, token, home_id, type)
    select 'Cumpleaños', ct.color, fn_new_token(), p_home_id, ct.code
    from calendar_type ct where ct.code = 'birthday'
    returning id into v_cal;
    if v_cal is null then
        return;
    end if;
    insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id)
    values (v_cal, p_owner, 'owner', true, true, p_home_id);
    perform fn_share_calendar_with_home(v_cal, p_home_id, p_owner);
end $$;

revoke execute on function fn_calendar_defaults(bigint), fn_validate_calendar_defaults(jsonb),
    fn_validate_event_details(text, bigint, jsonb), fn_render_event_title(text, jsonb),
    fn_event_occurrence_of(timestamp, text, date, timestamp, text),
    fn_apply_event_alarm_own(bigint, bigint, date, integer, boolean, bigint, boolean),
    fn_share_calendar_with_home(bigint, bigint, bigint), fn_create_default_calendars(bigint, bigint)
    from public, anon, authenticated;
revoke execute on function fn_event_alarm_effective(bigint, boolean, integer, boolean, integer, jsonb, jsonb)
    from public, anon;
grant execute on function fn_event_alarm_effective(bigint, boolean, integer, boolean, integer, jsonb, jsonb)
    to authenticated, service_role;

-- ─────────────────── (c) Calendarios ───────────────────

drop function if exists create_calendar(text, text, boolean, boolean);
drop function if exists update_calendar(bigint, text, text, boolean, boolean);

-- create_calendar: cuerpo de 0020 + p_type (null = general; desconocido → 'Invalid calendar type'; color
-- null con tipo explícito = color del tipo) + p_share ('home' = todas las cuentas del hogar con edición;
-- exige calendar.manage, si no 42501 y no se crea nada).
create or replace function create_calendar(p_name text, p_color text, p_widget boolean, p_dashboard boolean, p_type text default null, p_share text default null) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_home bigint;
    v_id bigint;
    v_type text := coalesce(nullif(p_type, ''), 'general');
    v_type_color text;
    v_share boolean := false;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    select ct.color into v_type_color from calendar_type ct where ct.code = v_type;
    if not found then
        raise exception 'Invalid calendar type' using errcode = 'P0001';
    end if;
    if nullif(p_share, '') is not null then
        if p_share <> 'home' then
            raise exception 'Invalid share' using errcode = 'P0001';
        end if;
        v_share := true;
    end if;
    v_home := fn_home_for_root_create();
    -- 1.8 (§3.1): alta raíz — solo lock del hogar (miembro basta, Q2); sin ACL ni permiso
    perform fn_home_write_lock(v_home);
    -- 0056: compartir con el hogar es gestión del calendario (como set_calendar_user_access)
    if v_share and not fn_has_permission(v_home, 'calendar.manage') then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    insert into calendar (name, color, token, home_id, type)
    values (p_name,
            coalesce(p_color, case when nullif(p_type, '') is not null then v_type_color end, '#6923E2'),
            fn_new_token(), v_home, v_type)
    returning id into v_id;
    insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id)
    values (v_id, v_me, 'owner', p_widget, p_dashboard, v_home);
    if v_share then
        perform fn_share_calendar_with_home(v_id, v_home, v_me);
    end if;
    return (
        select json_build_object(
            'id', c.id, 'name', c.name, 'color', c.color, 'token', c.token,
            'created_at', to_char(c.created_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_at', to_char(c.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'home_id', c.home_id,
            'type', c.type, 'defaults', c.defaults)
        from calendar c where c.id = v_id
    );
end $$;

-- update_calendar: cuerpo de 0029 con coalesce (null = conserva; la Edge sin `defaults` manda siempre los
-- cuatro) + p_defaults (owner + calendar.manage; fn_validate_calendar_defaults; sustituye el objeto).
create or replace function update_calendar(p_id bigint, p_name text, p_color text, p_widget boolean, p_dashboard boolean, p_defaults jsonb default null) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_role user_role;
    v_home bigint;
    v_name text;
    v_color text;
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
    select name, color into v_name, v_color from calendar where id = p_id;
    -- Metadatos (name/color): owner + calendar.manage; solo widget/dashboard: basta la ACL (§5.1)
    if (coalesce(p_name, v_name), coalesce(p_color, v_color)) is distinct from (v_name, v_color)
       and (not fn_calendar_editable(p_id) or not fn_has_permission(v_home, 'calendar.manage')) then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    -- 0056: defaults del calendario, solo el owner con calendar.manage
    if p_defaults is not null then
        if v_role <> 'owner' or not fn_has_permission(v_home, 'calendar.manage') then
            raise exception 'Not Allowed' using errcode = '42501';
        end if;
        perform fn_validate_calendar_defaults(p_defaults);
    end if;
    update calendar set name = coalesce(p_name, name), color = coalesce(p_color, color),
        defaults = coalesce(p_defaults, defaults), updated_at = (now() at time zone 'UTC')
    where id = p_id;
    update calendar_user set widget = coalesce(p_widget, widget), dashboard = coalesce(p_dashboard, dashboard)
    where calendar_id = p_id and user_id = v_me;
    return (
        select json_build_object(
            'id', c.id, 'name', c.name, 'color', c.color, 'token', c.token,
            'created_at', to_char(c.created_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_at', to_char(c.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'home_id', c.home_id,
            'type', c.type, 'defaults', c.defaults)
        from calendar c where c.id = p_id
    );
end $$;

revoke execute on function create_calendar(text, text, boolean, boolean, text, text) from public, anon;
revoke execute on function update_calendar(bigint, text, text, boolean, boolean, jsonb) from public, anon;
grant execute on function create_calendar(text, text, boolean, boolean, text, text) to authenticated, service_role;
grant execute on function update_calendar(bigint, text, text, boolean, boolean, jsonb) to authenticated, service_role;

-- get_calendars: cuerpo de 0029 + type/defaults; upcoming_event_count suma las series con próxima
-- ocurrencia ≥ ahora (una por serie), lo mismo que listaría «Próximos».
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
            'can_edit', coalesce(cu.role = 'owner' or cu.can_edit, false),
            'type', c.type,
            'defaults', c.defaults
        ) order by c.name collate "C"), '[]'::json)
        from calendar c
        -- 1.8 (§3.3): ACL izquierda (admin sin ACL: widget/dashboard false, A-5) + visibilidad
        -- fn_visible_calendar_ids (ACL ∪ admin, Q1)
        left join calendar_user cu on cu.calendar_id = c.id and cu.user_id = fn_my_user_id()
        left join lateral (
            select count(*) as cnt from event e
            where e.calendar_id = c.id and e.routine_id is null
              and ((e.recurrence is null and e.date_at >= (now() at time zone 'UTC'))
                   or (e.recurrence is not null
                       and fn_event_occurrence_of(e.date_at, e.recurrence, e.recurrence_until,
                                                  (now() at time zone 'UTC'), 'next') is not null))
        ) ec on true
        where c.id in (select fn_visible_calendar_ids())
          and (fn_active_home_id() is null or c.home_id = fn_active_home_id())
    );
end $$;

-- ─────────────────── (d) Eventos: alta y edición ───────────────────

drop function if exists create_event(bigint, text, text, integer, jsonb, text);
drop function if exists update_event(bigint, text, text, integer, jsonb, text, text, boolean);

-- create_event: cuerpo de 0030 + all_day, recurrence, recurrence_until, notes, details, event_alarm y
-- alarm_off. Con p_details el título puede ir vacío (plantilla del tipo); sin p_details, H0 como siempre.
create or replace function create_event(p_calendar_id bigint, p_title text, p_date_at text, p_alarm integer, p_person_ids jsonb, p_end_date text default null, p_all_day boolean default null, p_recurrence text default null, p_recurrence_until text default null, p_notes text default null, p_details jsonb default null, p_event_alarm integer default null, p_alarm_off boolean default false) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_id bigint;
    v_home bigint;
    v_role user_role;
    v_persons bigint[];
    v_end date;
    v_title_empty boolean := p_title is null or p_title = '' or p_title = '0';
    v_type text;
    v_def jsonb;
    v_title text;
    v_date timestamp;
    v_all_day boolean;
    v_recurrence text;
    v_until date;
    v_details jsonb;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    -- H0: espejo de phpEmpty (null, '', '0') e inputDateHour (usecases/events.ts:91). 0056: con p_details
    -- el título vacío se resuelve después con la plantilla del tipo.
    if (v_title_empty and p_details is null)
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
    -- 0056: forma de las claves nuevas, antes de cualquier efecto
    if p_recurrence is not null and p_recurrence not in ('', 'yearly', 'monthly') then
        raise exception 'Invalid recurrence' using errcode = 'P0001';
    end if;
    if nullif(p_recurrence_until, '') is not null then
        if p_recurrence_until !~ '^\d{4}-\d{2}-\d{2}$' then
            raise exception 'Invalid recurrence until' using errcode = 'P0001';
        end if;
        begin
            v_until := p_recurrence_until::date;
        exception when others then
            raise exception 'Invalid recurrence until' using errcode = 'P0001';
        end;
        if to_char(v_until, 'YYYY-MM-DD') <> p_recurrence_until then
            raise exception 'Invalid recurrence until' using errcode = 'P0001';
        end if;
    end if;
    if p_notes is not null and char_length(p_notes) > 2000 then
        raise exception 'Invalid notes' using errcode = 'P0001';
    end if;
    if p_event_alarm is not null and p_event_alarm < 0 then
        raise exception 'Alarm must be nonnegative minutes or null' using errcode = 'P0001';
    end if;
    if coalesce(p_alarm_off, false) and p_alarm is not null then
        raise exception 'Alarm must be null when alarm_off is true' using errcode = 'P0001';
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
    -- 0056: tipo y defaults efectivos (tipo || calendario); se guardan all_day y recurrence, el aviso se
    -- hereda al leer (A1).
    select c.type into v_type from calendar c where c.id = p_calendar_id;
    v_def := fn_calendar_defaults(p_calendar_id);
    v_details := coalesce(p_details, '{}'::jsonb);
    perform fn_validate_event_details(v_type, v_home, v_details);
    v_all_day := coalesce(p_all_day, (v_def ->> 'all_day')::boolean, false);
    v_recurrence := case when p_recurrence is null then v_def ->> 'recurrence' else nullif(p_recurrence, '') end;
    v_title := case when v_title_empty then fn_render_event_title(v_def ->> 'title_template', v_details) else p_title end;
    if v_title is null then
        raise exception 'Title and date_at are required if text is not provided' using errcode = 'P0001';
    end if;
    v_date := p_date_at::timestamp;
    if v_all_day then
        v_date := date_trunc('day', v_date);
    end if;
    if v_until is not null then
        if v_recurrence is null then
            raise exception 'Invalid recurrence until' using errcode = 'P0001';
        end if;
        if v_until < v_date::date then
            raise exception 'Recurrence until cannot be before start date' using errcode = 'P0001';
        end if;
    end if;
    if v_recurrence is not null and v_end is not null then
        raise exception 'Recurring events cannot have an end date' using errcode = 'P0001';
    end if;
    insert into event (calendar_id, title, date_at, end_date, all_day, recurrence, recurrence_until, notes,
                       details, alarm)
    values (p_calendar_id, v_title, v_date, v_end, v_all_day, v_recurrence, v_until, nullif(p_notes, ''),
            v_details, p_event_alarm)
    returning id into v_id;
    perform fn_apply_event_alarm_own(v_id, null, null, p_alarm, p_alarm_off, v_me, true);
    if v_persons is not null and cardinality(v_persons) > 0 then
        perform fn_sync_assignments('event_person', 'event_id', v_id, p_person_ids);
    end if;
    return get_event_detail(v_id);
end $$;

-- update_event: cuerpo de 0030 + claves nuevas con el patrón ausente = conserva (p_*_set). Ancla protegida:
-- si el evento guardado es una serie y date_at es una de sus ocurrencias, se conserva el ancla.
create or replace function update_event(p_id bigint, p_title text, p_date_at text, p_alarm integer, p_person_ids jsonb, p_timezone text, p_end_date text default null, p_end_date_set boolean default false, p_all_day boolean default null, p_recurrence text default null, p_recurrence_until text default null, p_recurrence_until_set boolean default false, p_notes text default null, p_notes_set boolean default false, p_details jsonb default null, p_event_alarm integer default null, p_event_alarm_set boolean default false, p_alarm_off boolean default false) returns json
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
    v_until_set boolean := coalesce(p_recurrence_until_set, false) or nullif(p_recurrence_until, '') is not null;
    v_notes_set boolean := coalesce(p_notes_set, false) or p_notes is not null;
    v_ev_alarm_set boolean := coalesce(p_event_alarm_set, false) or p_event_alarm is not null;
    v_new_until date;
    v_cur event%rowtype;
    v_type text;
    v_date timestamp;
    v_all_day boolean;
    v_recurrence text;
    v_until date;
    v_details jsonb;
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
    -- 0056: forma de las claves nuevas, antes de cualquier efecto
    if p_recurrence is not null and p_recurrence not in ('', 'yearly', 'monthly') then
        raise exception 'Invalid recurrence' using errcode = 'P0001';
    end if;
    if v_until_set and nullif(p_recurrence_until, '') is not null then
        if p_recurrence_until !~ '^\d{4}-\d{2}-\d{2}$' then
            raise exception 'Invalid recurrence until' using errcode = 'P0001';
        end if;
        begin
            v_new_until := p_recurrence_until::date;
        exception when others then
            raise exception 'Invalid recurrence until' using errcode = 'P0001';
        end;
        if to_char(v_new_until, 'YYYY-MM-DD') <> p_recurrence_until then
            raise exception 'Invalid recurrence until' using errcode = 'P0001';
        end if;
    end if;
    if p_notes is not null and char_length(p_notes) > 2000 then
        raise exception 'Invalid notes' using errcode = 'P0001';
    end if;
    if p_event_alarm is not null and p_event_alarm < 0 then
        raise exception 'Alarm must be nonnegative minutes or null' using errcode = 'P0001';
    end if;
    if coalesce(p_alarm_off, false) and p_alarm is not null then
        raise exception 'Alarm must be null when alarm_off is true' using errcode = 'P0001';
    end if;
    if p_details is not null and (jsonb_typeof(p_details) <> 'object' or octet_length(p_details::text) > 4096) then
        raise exception 'Invalid details' using errcode = 'P0001';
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
    select e.* into v_cur from event e where e.id = p_id;
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    v_routine_id := v_cur.routine_id;
    v_routine_date := v_cur.routine_date;
    v_stored_end := v_cur.end_date;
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
    -- 0056: valores finales (ausente = conserva). Las rutinas no admiten recurrencia.
    if v_routine_id is not null and (nullif(p_recurrence, '') is not null or v_new_until is not null) then
        raise exception 'Routine events cannot have a recurrence' using errcode = 'P0001';
    end if;
    v_all_day := coalesce(p_all_day, v_cur.all_day);
    v_recurrence := case when p_recurrence is null then v_cur.recurrence else nullif(p_recurrence, '') end;
    v_until := case when v_until_set then v_new_until
                    when v_recurrence is null then null
                    else v_cur.recurrence_until end;
    if v_until is not null and v_recurrence is null then
        raise exception 'Invalid recurrence until' using errcode = 'P0001';
    end if;
    if v_recurrence is not null and v_final_end is not null then
        raise exception 'Recurring events cannot have an end date' using errcode = 'P0001';
    end if;
    if p_details is not null then
        select c.type into v_type from calendar c where c.id = v_cur.calendar_id;
        perform fn_validate_event_details(v_type, v_home, p_details);
        v_details := p_details;
    else
        v_details := v_cur.details;
    end if;
    v_date := p_date_at::timestamp;
    if v_all_day then
        v_date := date_trunc('day', v_date);
    end if;
    -- Ancla protegida: los clientes viejos editan desde la lista con la fecha de la ocurrencia
    if v_cur.recurrence is not null and v_date <> v_cur.date_at
       and fn_event_occurrence_of(v_cur.date_at, v_cur.recurrence, v_cur.recurrence_until, v_date, 'exact') is not null then
        v_date := v_cur.date_at;
    end if;
    if v_until is not null and v_until < v_date::date then
        raise exception 'Recurrence until cannot be before start date' using errcode = 'P0001';
    end if;
    -- Event::update (Event.php:221-227): sesión de rutina → routine_exception antes de escribir
    if v_routine_id is not null then
        insert into routine_exception (routine_id, routine_date, title, date_at, cancelled)
        values (v_routine_id, v_routine_date, p_title, v_date, false)
        on conflict (routine_id, routine_date) do update
            set title = excluded.title, date_at = excluded.date_at, cancelled = excluded.cancelled;
    end if;
    update event set title = p_title, date_at = v_date, end_date = v_final_end,
        all_day = v_all_day, recurrence = v_recurrence, recurrence_until = v_until,
        notes = case when v_notes_set then nullif(p_notes, '') else notes end,
        details = v_details,
        alarm = case when v_ev_alarm_set then p_event_alarm else alarm end,
        updated_at = (now() at time zone 'UTC')
    where id = p_id;
    perform fn_apply_event_alarm_own(p_id, v_routine_id, v_routine_date, p_alarm, p_alarm_off, v_me, true);
    if v_changed then
        perform fn_sync_assignments('event_person', 'event_id', p_id, p_person_ids);
    end if;
    return get_event_detail(p_id);
end $$;

-- ACL de las firmas nuevas (mismo patrón que 0030: sin PUBLIC/anon)
revoke execute on function create_event(bigint, text, text, integer, jsonb, text, boolean, text, text, text, jsonb, integer, boolean) from public, anon;
revoke execute on function update_event(bigint, text, text, integer, jsonb, text, text, boolean, boolean, text, text, boolean, text, boolean, jsonb, integer, boolean, boolean) from public, anon;
grant execute on function create_event(bigint, text, text, integer, jsonb, text, boolean, text, text, text, jsonb, integer, boolean) to authenticated, service_role;
grant execute on function update_event(bigint, text, text, integer, jsonb, text, text, boolean, boolean, text, text, boolean, text, boolean, jsonb, integer, boolean, boolean) to authenticated, service_role;

-- ─────────────────── (e) Alarma propia ───────────────────

drop function if exists set_event_alarm(bigint, integer, text);

-- set_event_alarm: cuerpo de 0020 + p_alarm_off. null borra la fila (vuelve a heredar); alarm_off = true
-- marca «sin aviso» (Q3).
create or replace function set_event_alarm(p_event_id bigint, p_alarm integer, p_timezone text, p_alarm_off boolean default false) returns json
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
    perform fn_apply_event_alarm_own(p_event_id, v_routine_id, v_routine_date, p_alarm, p_alarm_off, v_me, false);
    return get_event_detail(p_event_id);
end $$;

revoke execute on function set_event_alarm(bigint, integer, text, boolean) from public, anon;
grant execute on function set_event_alarm(bigint, integer, text, boolean) to authenticated, service_role;

-- ─────────────────── (f) Lectura de eventos ───────────────────

-- get_events: misma firma, invoker y ACL que 0030. Eventos sueltos (recurrence null): predicado RN-5 literal
-- de 0030. Series: ocurrencias calculadas (ver cabecera). Orden, limit y offset sobre las filas resultantes.
create or replace function get_events(p_start_date text default null::text, p_end_date text default null::text, p_routine boolean default null::boolean, p_timezone text default null::text, p_dashboard boolean default null::boolean, p_calendar_id bigint default null::bigint, p_person_id bigint default null::bigint, p_search text default null::text, p_limit integer default null::integer, p_offset integer default null::integer, p_order_mode text default null::text, p_widget boolean default null::boolean) returns json
language sql stable set search_path = public as $$
    select coalesce(
        json_agg(json_build_object(
            'id', ev.id,
            'calendar_id', ev.calendar_id,
            'routine_id', ev.routine_id,
            'routine_date', to_char(ev.routine_date, 'YYYY-MM-DD'),
            'calendar_color', ev.calendar_color,
            'calendar_name', ev.calendar_name,
            'title', ev.title,
            'date_at', to_char(ev.row_at, 'YYYY-MM-DD HH24:MI:SS'),
            'end_date', to_char(ev.end_date, 'YYYY-MM-DD'),
            'alarm', ev.alarm,
            'persons', coalesce(fn_event_persons(ev.id), '[]'::json),
            'created_at', to_char(ev.created_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_at', to_char(ev.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'all_day', ev.all_day,
            'recurrence', ev.recurrence,
            'recurrence_until', to_char(ev.recurrence_until, 'YYYY-MM-DD'),
            'notes', ev.notes,
            'details', ev.details,
            'calendar_type', ev.calendar_type,
            'occurrence_date', to_char(ev.occurrence_date, 'YYYY-MM-DD'),
            'years', ev.years,
            'event_alarm', ev.event_alarm,
            'alarm_source', ev.alarm_source
        ) order by (case when upper(coalesce(p_order_mode, '')) = 'DESC' then ev.row_at end) desc,
                   (case when upper(coalesce(p_order_mode, '')) = 'DESC' then null else ev.row_at end) asc,
                   ev.id asc),
        '[]'::json)
    from (
        select r.* from (
            -- Eventos sueltos: joins y filtros de 0030 (RN-5 literal)
            select e.id, e.calendar_id, e.routine_id, e.routine_date,
                   c.color as calendar_color, c.name as calendar_name, e.title,
                   e.date_at as row_at, e.end_date, ae.alarm, e.created_at, e.updated_at,
                   e.all_day, e.recurrence, e.recurrence_until, e.notes, e.details,
                   c.type as calendar_type, null::date as occurrence_date, null::integer as years,
                   e.alarm as event_alarm, ae.source as alarm_source
            from event e
            -- 1.8 (§3.3): visibilidad ACL ∪ admin (Q1); la alarma es siempre la del llamante
            left join calendar_user cu on cu.calendar_id = e.calendar_id and cu.user_id = fn_my_user_id()
            inner join calendar c on c.id = e.calendar_id
            left join calendar_type ct on ct.code = c.type
            left join event_user eu on eu.event_id = e.id and eu.user_id = fn_my_user_id()
            cross join lateral fn_event_alarm_effective(e.routine_id, cu.id is not null, eu.alarm, eu.alarm_off,
                                                        e.alarm, c.defaults, ct.defaults) ae
            where e.recurrence is null
              and e.calendar_id in (select fn_visible_calendar_ids())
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
            union all
            -- Series (0056): una fila por ocurrencia en rango cerrado; una por serie en rangos abiertos
            select e.id, e.calendar_id, e.routine_id, e.routine_date,
                   c.color as calendar_color, c.name as calendar_name, e.title,
                   o.occ as row_at, e.end_date, ae.alarm, e.created_at, e.updated_at,
                   e.all_day, e.recurrence, e.recurrence_until, e.notes, e.details,
                   c.type as calendar_type, o.occ::date as occurrence_date,
                   -- R1-01: years solo con details.year entero en 1..9999; fuera de rango = null, nunca error
                   case when e.recurrence = 'yearly' and jsonb_typeof(e.details -> 'year') = 'number'
                             and (e.details ->> 'year')::numeric between 1 and 9999
                             and (e.details ->> 'year')::numeric = trunc((e.details ->> 'year')::numeric)
                        then extract(year from o.occ)::integer - (e.details ->> 'year')::numeric::integer
                   end as years,
                   e.alarm as event_alarm, ae.source as alarm_source
            from event e
            left join calendar_user cu on cu.calendar_id = e.calendar_id and cu.user_id = fn_my_user_id()
            inner join calendar c on c.id = e.calendar_id
            left join calendar_type ct on ct.code = c.type
            left join event_user eu on eu.event_id = e.id and eu.user_id = fn_my_user_id()
            cross join lateral fn_event_alarm_effective(e.routine_id, cu.id is not null, eu.alarm, eu.alarm_off,
                                                        e.alarm, c.defaults, ct.defaults) ae
            -- Límites: lo = start, o hoy en p_timezone si no hay rango; hi = end. Periodo = año o mes.
            cross join lateral (
                select case when p_start_date is not null then p_start_date::timestamp
                            when p_end_date is null
                            then (now() at time zone coalesce(nullif(p_timezone, ''), 'UTC'))::date::timestamp
                       end as lo,
                       p_end_date::timestamp as hi
            ) b
            cross join lateral (
                select case when e.recurrence = 'yearly' then extract(year from e.date_at)::int
                            else extract(year from e.date_at)::int * 12 + extract(month from e.date_at)::int end as pa,
                       case when e.recurrence = 'yearly' then extract(year from b.lo)::int
                            else extract(year from b.lo)::int * 12 + extract(month from b.lo)::int end as plo,
                       case when e.recurrence = 'yearly' then extract(year from b.hi)::int
                            else extract(year from b.hi)::int * 12 + extract(month from b.hi)::int end as phi,
                       case when e.recurrence = 'yearly' then extract(year from e.recurrence_until)::int
                            else extract(year from e.recurrence_until)::int * 12 + extract(month from e.recurrence_until)::int end as pu
            ) p
            cross join lateral (
                -- solo end (R1-02): el periodo de partida es el menor de end y recurrence_until
                select case when b.lo is not null then greatest(0, p.plo - p.pa)
                            else greatest(0, least(p.phi, coalesce(p.pu, p.phi)) - p.pa - 1) end as k_lo
            ) kl
            cross join lateral (
                select x.occ
                from (
                    select e.date_at + case when e.recurrence = 'yearly' then make_interval(years => g.k)
                                            else make_interval(months => g.k) end as occ,
                           g.k
                    -- rango cerrado: como mucho 500 ocurrencias por serie (R1-04, truncado sin error)
                    from generate_series(
                        kl.k_lo,
                        least(case when b.hi is not null then least(p.phi - p.pa, kl.k_lo + 500)
                                   else kl.k_lo + 1 end,
                              coalesce(p.pu - p.pa, 2147483647))
                    ) g(k)
                ) x
                where (e.recurrence_until is null or x.occ::date <= e.recurrence_until)
                  and (b.lo is null or x.occ >= b.lo)
                  and (b.hi is null or x.occ <= b.hi)
                order by case when b.lo is null then -x.k else x.k end
                limit case when b.lo is not null and b.hi is not null then 500 else 1 end
            ) o
            where e.recurrence is not null
              and e.calendar_id in (select fn_visible_calendar_ids())
              and (p_calendar_id is null or p_calendar_id = 0 or e.calendar_id = p_calendar_id)
              and (p_search is null or e.title ilike '%' || p_search || '%')
              and (p_widget is null or cu.widget = p_widget)
              and (p_dashboard is null or cu.dashboard = p_dashboard)
              and (p_routine is null or (e.routine_id is not null) = p_routine)
              and (p_person_id is null or p_person_id = 0 or
                   exists (select 1 from event_person ep2 where e.routine_id is null and ep2.event_id = e.id and ep2.person_id = p_person_id)
                or exists (select 1 from routine_person rp2 where rp2.routine_id = e.routine_id and rp2.person_id = p_person_id))
        ) r
        order by (case when upper(coalesce(p_order_mode, '')) = 'DESC' then r.row_at end) desc,
                 (case when upper(coalesce(p_order_mode, '')) = 'DESC' then null else r.row_at end) asc,
                 r.id asc
        limit case when p_limit > 0 then p_limit end
        offset case when p_offset > 0 then p_offset end
    ) ev
$$;

-- get_event_detail: cuerpo de 0030 + claves nuevas; `alarm` = aviso efectivo. Devuelve la serie (ancla).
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
            'alarm', ae.alarm,
            'persons', coalesce(fn_event_persons(e.id), '[]'::json),
            'all_day', e.all_day,
            'recurrence', e.recurrence,
            'recurrence_until', to_char(e.recurrence_until, 'YYYY-MM-DD'),
            'notes', e.notes,
            'details', e.details,
            'calendar_type', c.type,
            'event_alarm', e.alarm,
            'alarm_source', ae.source)
        from event e
        inner join calendar c on c.id = e.calendar_id
        left join calendar_type ct on ct.code = c.type
        left join calendar_user cu on cu.calendar_id = e.calendar_id and cu.user_id = fn_my_user_id()
        left join event_user eu on eu.event_id = e.id and eu.user_id = fn_my_user_id()
        cross join lateral fn_event_alarm_effective(e.routine_id, cu.id is not null, eu.alarm, eu.alarm_off,
                                                    e.alarm, c.defaults, ct.defaults) ae
        where e.id = p_id
    );
end $$;

-- ─────────────────── (g) D4: Cumpleaños en hogares nuevos ───────────────────

-- create_home: cuerpo de 0023 + fn_create_default_calendars tras la persona.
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
    -- 0056 (D4): calendario Cumpleaños del owner.
    perform fn_create_default_calendars(v_id, v_me);
    return (
        select json_build_object(
            'id', h.id, 'name', h.name, 'timezone', h.timezone, 'is_personal', h.is_personal,
            'created_at', to_char(h.created_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_at', to_char(h.updated_at, 'YYYY-MM-DD HH24:MI:SS'))
        from home h where h.id = v_id
    );
end $$;

-- fn_auth_user_created: cuerpo de 0027 + fn_create_default_calendars en el hogar personal (no en la rama
-- invitation_pending ni en la de re-ejecución).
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
    -- 0056 (D4): calendario Cumpleaños del owner.
    perform fn_create_default_calendars(v_home, v_user_id);
    return new;
end $$;
revoke execute on function fn_auth_user_created() from public, anon, authenticated;

commit;

notify pgrst, 'reload schema';

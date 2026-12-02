-- calendar_catalog_check.sql — Catálogo de tipos de la fase 6 (0058_calendario_catalogo.sql, change
-- calendario-tipos-catalogo). Solo BD local, con 0058 aplicada:
--   psql -v ON_ERROR_STOP=1 -f calendar_catalog_check.sql
-- Cada bloque DO emite 'ok CATx: …' o aborta con 'calendar_catalog CATx: …'.
--
-- Fixture (ids 984xxx, auth_uid …0ca401): hogar H (984001) con A admin, su persona Ana (984001,
-- adult) y la mascota Rufo (home_member kind 'pet' sin cuenta, 0012:61; person.user_id = A).
--
-- CAT1  calendar_type: 8 filas EXACTAS y ordenadas por sort (general, birthday, anniversary, health,
--       school, vacation, bills, pet) con name/icon/color/defaults/fields de la semilla de 0058.
-- CAT2  obligatorios por tipo: sin what/patient/child/destination/pet → '<Tipo> <clave> is required'
--       y 0 eventos creados.
-- CAT3  fin obligatorio por tipo (trigger): Vacation sin end_date → 'Vacation end_date is required'
--       (también al limpiarlo en update); con end_date ok; School (end_required false) sin fin ok;
--       Salud: fn_calendar_defaults alarm 60, título «Dentista · Ana».
-- CAT4  number ≥ 0 y ≤ 1e9 (cost/amount: negativo, texto o > 1e9 → 'Invalid details'); mascota: persona
--       no pet → 'Invalid person', mascota ok.
-- CAT5  títulos de plantilla: Salud «Dentista · Ana», Mascota «Vacuna · Rufo», Pagos «Vence: Luz»
--       (número en details, no en el título); birthday inalterado («Cumpleaños de Leo»).
-- CAT6  General sin efecto del trigger: evento con y sin end_date ok; update de School sin fin ok.
-- CAT-clean  0 filas scratch al terminar.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_catalog_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type') is null then
        raise exception 'calendar_catalog_check: 0056 no está aplicada (falta calendar_type)';
    end if;
    if not exists (select 1 from calendar_type where code = 'vacation') then
        raise exception 'calendar_catalog_check: 0058 no está aplicada (falta vacation)';
    end if;
end $$;

create function pg_temp.clean() returns void
language plpgsql as $$
declare v_ids bigint[] := array(select id from app_user
    where id between 984001 and 984099 or email like 'cat-%@check.homita.example');
begin
    set local session_replication_role = replica;
    delete from event_user where user_id = any (v_ids)
       or event_id in (select e.id from event e join calendar c on c.id = e.calendar_id
                       where c.home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids)));
    delete from routine_event_alarm where user_id = any (v_ids);
    delete from routine_exception where routine_id in (select r.id from routine r join calendar c on c.id = r.calendar_id
        where c.home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids)));
    delete from event_person where event_id in (select e.id from event e join calendar c on c.id = e.calendar_id
        where c.home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids)));
    delete from routine_person where routine_id in (select r.id from routine r join calendar c on c.id = r.calendar_id
        where c.home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids)));
    delete from event where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids)));
    delete from routine where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids)));
    delete from calendar_user where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids)));
    delete from calendar where home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids));
    delete from home_invitation where home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids));
    delete from person where user_id = any (v_ids)
       or home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids));
    delete from home_display where app_user_id = any (v_ids)
       or home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids));
    delete from home_member where app_user_id = any (v_ids) or created_by = any (v_ids)
       or home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids));
    delete from membership_permission where home_membership_id in (select id from home_membership
        where app_user_id = any (v_ids) or home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids)));
    delete from audit_log where home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids));
    delete from home_membership where app_user_id = any (v_ids)
       or home_id in (select id from home where id between 984001 and 984099 or created_by = any (v_ids));
    update app_user set default_home_id = null where id = any (v_ids);
    delete from home where id between 984001 and 984099 or created_by = any (v_ids);
    delete from app_user where id = any (v_ids);
    delete from auth.users where email like 'cat-%@check.homita.example'
       or id::text like '00000000-0000-4000-8000-0000000ca4%';
end $$;

-- Ejecuta p_sql y exige el error (mensaje y SQLSTATE).
create function pg_temp.expect_err(p_label text, p_sql text, p_msg text, p_state text) returns void
language plpgsql as $$
begin
    begin
        execute p_sql;
    exception when others then
        if sqlerrm <> p_msg or sqlstate <> p_state then
            raise exception 'calendar_catalog %: % [%] (esperado % [%]) en %', p_label, sqlerrm, sqlstate, p_msg, p_state, p_sql;
        end if;
        return;
    end;
    raise exception 'calendar_catalog %: no falló: %', p_label, p_sql;
end $$;

create function pg_temp.as_user() returns void
language sql as $$
    select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000ca401', true),
           set_config('request.headers', '{}', true)
$$;

select pg_temp.clean();

-- ── Fixture ──
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca401', 'cat-a@check.homita.example', '{"name":"CAT-A"}');
insert into app_user (id, auth_uid, name, email) values
    (984001, '00000000-0000-4000-8000-0000000ca401', 'CAT-A', 'cat-a@check.homita.example');
set session_replication_role = default;

begin;
insert into home (id, name, status, is_personal, created_by) values (984001, 'CAT-Hogar H', 'active', false, 984001);
insert into home_membership (home_id, app_user_id, role) values (984001, 984001, 'admin');
update app_user set default_home_id = 984001 where id = 984001;
insert into home_member (id, home_id, kind, name, color, app_user_id, status) values
    (984001, 984001, 'adult', 'Ana', '#111111', 984001, 'active'),
    (984002, 984001, 'pet', 'Rufo', '#222222', null, 'active');
update home_member set created_by = 984001 where id = 984002;
insert into person (id, user_id, home_id, home_member_id, name, color) values
    (984001, 984001, 984001, 984001, 'Ana', '#111111'),
    (984002, 984001, 984001, 984002, 'Rufo', '#222222');
commit;

create temp table cat_ids (k text primary key, id bigint not null);

-- ── CAT1: catálogo exacto de 8 ──
do $$
declare
    v_codes text[];
    v_bad text;
begin
    select array_agg(code order by sort) into v_codes from calendar_type;
    if v_codes is distinct from array['general', 'birthday', 'anniversary', 'health', 'school',
                                      'vacation', 'bills', 'pet'] then
        raise exception 'calendar_catalog CAT1: catálogo %', v_codes;
    end if;
    with exp(code, name, icon, color, defaults, fields, sort) as (values
        ('general', 'General', 'calendar', '#6923E2', '{}'::jsonb, '[]'::jsonb, 1),
        ('birthday', 'Cumpleaños', 'gift', '#EC4899',
         '{"recurrence": "yearly", "all_day": true, "alarm": 0, "title_template": "Cumpleaños de {name}"}'::jsonb,
         '[{"key": "name", "type": "text", "required": true, "max": 100},
           {"key": "person_id", "type": "person", "required": false},
           {"key": "year", "type": "year", "required": false}]'::jsonb, 2),
        ('anniversary', 'Aniversarios', 'heart', '#E5527A',
         '{"recurrence": "yearly", "all_day": true, "alarm": 1440, "title_template": "Aniversario: {what}"}'::jsonb,
         '[{"key": "what", "type": "text", "required": true, "max": 100, "label": "Qué"},
           {"key": "year", "type": "year", "required": false, "label": "Año de inicio"}]'::jsonb, 3),
        ('health', 'Salud', 'cross.case', '#2E9E8F',
         '{"recurrence": null, "all_day": false, "alarm": 60, "title_template": "{specialty} · {patient.name}"}'::jsonb,
         '[{"key": "patient", "type": "person", "required": true, "label": "Paciente"},
           {"key": "place", "type": "text", "required": false, "max": 100, "label": "Lugar"},
           {"key": "specialty", "type": "text", "required": false, "max": 100, "label": "Especialidad"}]'::jsonb, 4),
        ('school', 'Colegio', 'graduationcap', '#4C7BD9',
         '{"recurrence": null, "all_day": true, "alarm": 780}'::jsonb,
         '[{"key": "child", "type": "person", "required": true, "label": "Niño/a"},
           {"key": "end_date", "type": "end_date", "end_required": false}]'::jsonb, 5),
        ('vacation', 'Vacaciones y viajes', 'airplane', '#F2994A',
         '{"recurrence": null, "all_day": true, "alarm": 10080, "title_template": "{destination}"}'::jsonb,
         '[{"key": "destination", "type": "text", "required": true, "max": 100, "label": "Destino"},
           {"key": "who", "type": "text", "required": false, "max": 100, "label": "Quiénes van"},
           {"key": "cost", "type": "number", "required": false, "label": "Coste"},
           {"key": "end_date", "type": "end_date", "end_required": true}]'::jsonb, 6),
        ('bills', 'Pagos y vencimientos', 'creditcard', '#8E6BD1',
         '{"recurrence": "yearly", "all_day": true, "alarm": 10080, "title_template": "Vence: {what}"}'::jsonb,
         '[{"key": "what", "type": "text", "required": true, "max": 100, "label": "Qué vence"},
           {"key": "amount", "type": "number", "required": false, "label": "Importe"},
           {"key": "owner", "type": "person", "required": false, "label": "Quién se encarga"}]'::jsonb, 7),
        ('pet', 'Mascota', 'pawprint', '#A9743F',
         '{"recurrence": "yearly", "all_day": true, "alarm": 1440, "title_template": "{what} · {pet.name}"}'::jsonb,
         '[{"key": "what", "type": "text", "required": true, "max": 100, "label": "Qué"},
           {"key": "pet", "type": "person", "required": true, "kind": "pet", "label": "Mascota"}]'::jsonb, 8)),
    act as (select code, name, icon, color, defaults, fields, sort from calendar_type)
    select string_agg(coalesce('sin ' || e.code, 'extra ' || a.code), ', ') into v_bad
    from exp e full join act a using (code, name, icon, color, defaults, fields, sort)
    where e.code is null or a.code is null;
    if v_bad is not null then
        raise exception 'calendar_catalog CAT1: filas distintas a la semilla: %', v_bad;
    end if;
    raise notice 'ok CAT1: calendar_type con 8 filas ordenadas y semilla exacta (defaults, fields con label, marcador end_date)';
end $$;

-- ── CAT2: obligatorios por tipo ──
do $$
declare
    v jsonb;
    n0 bigint := (select count(*) from event);
begin
    perform pg_temp.as_user();
    v := create_calendar('CAT-Aniv', null, true, true, 'anniversary', null)::jsonb;
    insert into cat_ids values ('cal_aniv', (v->>'id')::bigint);
    v := create_calendar('CAT-Salud', null, true, true, 'health', null)::jsonb;
    insert into cat_ids values ('cal_health', (v->>'id')::bigint);
    v := create_calendar('CAT-Colegio', null, true, true, 'school', null)::jsonb;
    insert into cat_ids values ('cal_school', (v->>'id')::bigint);
    v := create_calendar('CAT-Vac', null, true, true, 'vacation', null)::jsonb;
    insert into cat_ids values ('cal_vac', (v->>'id')::bigint);
    v := create_calendar('CAT-Pagos', null, true, true, 'bills', null)::jsonb;
    insert into cat_ids values ('cal_bills', (v->>'id')::bigint);
    v := create_calendar('CAT-Mascota', null, true, true, 'pet', null)::jsonb;
    insert into cat_ids values ('cal_pet', (v->>'id')::bigint);
    if (select count(distinct color) from calendar where name like 'CAT-%') <> 6 then
        raise exception 'calendar_catalog CAT2: color del tipo no aplicado';
    end if;
    perform pg_temp.expect_err('CAT2', format($q$select create_event(%s, null, '2026-01-10 00:00:00', null, null, null, null, null, null, null, '{}'::jsonb)$q$,
                                         (select id from cat_ids where k = 'cal_aniv')),
        'Anniversary what is required', 'P0001');
    perform pg_temp.expect_err('CAT2', format($q$select create_event(%s, null, '2026-01-10 00:00:00', null, null, null, null, null, null, null, '{"specialty": "Dentista"}'::jsonb)$q$,
                                         (select id from cat_ids where k = 'cal_health')),
        'Health patient is required', 'P0001');
    perform pg_temp.expect_err('CAT2', format($q$select create_event(%s, 'Excursión', '2026-01-10 00:00:00', null, null, null, null, null, null, null, '{}'::jsonb)$q$,
                                         (select id from cat_ids where k = 'cal_school')),
        'School child is required', 'P0001');
    perform pg_temp.expect_err('CAT2', format($q$select create_event(%s, null, '2026-07-10 00:00:00', null, null, '2026-07-20', null, null, null, null, '{}'::jsonb)$q$,
                                         (select id from cat_ids where k = 'cal_vac')),
        'Vacation destination is required', 'P0001');
    perform pg_temp.expect_err('CAT2', format($q$select create_event(%s, null, '2026-01-10 00:00:00', null, null, null, null, null, null, null, '{"what": "Vacuna"}'::jsonb)$q$,
                                         (select id from cat_ids where k = 'cal_pet')),
        'Pet pet is required', 'P0001');
    if (select count(*) from event) <> n0 then
        raise exception 'calendar_catalog CAT2: se crearon eventos tras los 400';
    end if;
    raise notice 'ok CAT2: faltar what/patient/child/destination/pet → <Tipo> <clave> is required (0 filas)';
end $$;

-- ── CAT3: fin obligatorio por tipo y defaults de Salud ──
do $$
declare
    v_cal bigint := (select id from cat_ids where k = 'cal_vac');
    v_health bigint := (select id from cat_ids where k = 'cal_health');
    v_school bigint := (select id from cat_ids where k = 'cal_school');
    v jsonb;
    n0 bigint;
begin
    perform pg_temp.as_user();
    -- Salud: default alarm 60, all_day false, sin recurrencia; título «{specialty} · {patient.name}»
    if (fn_calendar_defaults(v_health) ->> 'alarm')::int is distinct from 60 then
        raise exception 'calendar_catalog CAT3: fn_calendar_defaults de health %', fn_calendar_defaults(v_health);
    end if;
    v := create_event(v_health, null, '2026-05-12 10:30:00', null, null, null, null, null, null, null,
                      '{"patient": 984001, "specialty": "Dentista"}'::jsonb)::jsonb;
    if v->>'title' <> 'Dentista · Ana' or (v->>'all_day')::boolean or v->>'recurrence' is not null
       or v->>'date_at' <> '2026-05-12 10:30:00' or (v->>'alarm')::int is distinct from 60
       or v->>'alarm_source' <> 'type' then
        raise exception 'calendar_catalog CAT3: health %', v;
    end if;
    insert into cat_ids values ('ev_health', (v->>'id')::bigint);
    -- Vacation: sin end_date → trigger; con end_date ok
    n0 := (select count(*) from event);
    perform pg_temp.expect_err('CAT3', format($q$select create_event(%s, null, '2026-07-10 00:00:00', null, null, null, null, null, null, null, '{"destination": "Lisboa"}'::jsonb)$q$, v_cal),
        'Vacation end_date is required', 'P0001');
    if (select count(*) from event) <> n0 then
        raise exception 'calendar_catalog CAT3: el evento vacation se creó sin fin';
    end if;
    v := create_event(v_cal, null, '2026-07-10 00:00:00', null, null, '2026-07-20', null, null, null, null,
                      '{"destination": "Lisboa", "cost": 870.25}'::jsonb)::jsonb;
    if v->>'title' <> 'Lisboa' or v->>'end_date' <> '2026-07-20' or (v->>'all_day')::boolean is not true
       or (v->>'alarm')::int is distinct from 10080 or v->>'alarm_source' <> 'type' then
        raise exception 'calendar_catalog CAT3: vacation %', v;
    end if;
    insert into cat_ids values ('ev_vac', (v->>'id')::bigint);
    -- limpiar el fin de un evento vacation también dispara el trigger
    perform pg_temp.expect_err('CAT3', format($q$select update_event(%s, 'Lisboa', '2026-07-10 00:00:00', null, null, 'UTC', null, true)$q$,
                                         (select id from cat_ids where k = 'ev_vac')),
        'Vacation end_date is required', 'P0001');
    -- School (end_required false): sin fin ok
    v := create_event(v_school, 'Excursión', '2026-06-03 00:00:00', null, null, null, null, null, null, null,
                      '{"child": 984001}'::jsonb)::jsonb;
    if (v->>'end_date') is not null or (v->>'alarm')::int is distinct from 780 then
        raise exception 'calendar_catalog CAT3: school %', v;
    end if;
    insert into cat_ids values ('ev_school', (v->>'id')::bigint);
    raise notice 'ok CAT3: Vacation exige fin (create y update; con fin ok), School no; Salud alarm 60 y «Dentista · Ana»';
end $$;

-- ── CAT4: number y mascota ──
do $$
declare
    v_vac bigint := (select id from cat_ids where k = 'cal_vac');
    v_bills bigint := (select id from cat_ids where k = 'cal_bills');
    v_pet bigint := (select id from cat_ids where k = 'cal_pet');
    v jsonb;
begin
    perform pg_temp.as_user();
    -- number: negativo, texto y > 1e9 → 'Invalid details'
    perform pg_temp.expect_err('CAT4', format($q$select create_event(%s, null, '2026-07-10 00:00:00', null, null, '2026-07-20', null, null, null, null, '{"destination": "X", "cost": -5}'::jsonb)$q$, v_vac),
        'Invalid details', 'P0001');
    perform pg_temp.expect_err('CAT4', format($q$select create_event(%s, null, '2026-07-10 00:00:00', null, null, '2026-07-20', null, null, null, null, '{"destination": "X", "cost": "caro"}'::jsonb)$q$, v_vac),
        'Invalid details', 'P0001');
    perform pg_temp.expect_err('CAT4', format($q$select create_event(%s, null, '2026-01-10 00:00:00', null, null, null, null, null, null, null, '{"what": "Luz", "amount": 1000000001}'::jsonb)$q$, v_bills),
        'Invalid details', 'P0001');
    perform pg_temp.expect_err('CAT4', format($q$select create_event(%s, null, '2026-01-10 00:00:00', null, null, null, null, null, null, null, '{"what": "Luz", "amount": -0.5}'::jsonb)$q$, v_bills),
        'Invalid details', 'P0001');
    -- number válido (decimal) se guarda en details
    v := create_event(v_bills, null, '2026-01-10 00:00:00', null, null, null, null, null, null, null,
                      '{"what": "Luz", "amount": 1200.5, "owner": 984001}'::jsonb)::jsonb;
    if v->>'title' <> 'Vence: Luz' or v->'details' <> '{"what": "Luz", "amount": 1200.5, "owner": 984001}'::jsonb
       or (v->>'alarm')::int is distinct from 10080 then
        raise exception 'calendar_catalog CAT4: bills %', v;
    end if;
    -- mascota: persona no pet → 'Invalid person'; mascota ok
    perform pg_temp.expect_err('CAT4', format($q$select create_event(%s, null, '2026-02-01 00:00:00', null, null, null, null, null, null, null, '{"what": "Vacuna", "pet": 984001}'::jsonb)$q$, v_pet),
        'Invalid person', 'P0001');
    v := create_event(v_pet, null, '2026-02-01 00:00:00', null, null, null, null, null, null, null,
                      '{"what": "Vacuna", "pet": 984002}'::jsonb)::jsonb;
    if v->>'title' <> 'Vacuna · Rufo' or (v->>'alarm')::int is distinct from 1440
       or v->>'alarm_source' <> 'type' then
        raise exception 'calendar_catalog CAT4: pet %', v;
    end if;
    insert into cat_ids values ('ev_pet', (v->>'id')::bigint);
    raise notice 'ok CAT4: number ≥ 0 y ≤ 1e9 (guarda 1200.5); persona no pet → Invalid person, mascota ok';
end $$;

-- ── CAT5: títulos de plantilla y birthday inalterado ──
do $$
declare
    v jsonb;
begin
    perform pg_temp.as_user();
    if fn_render_event_title('{specialty} · {patient.name}', '{"specialty": "Dentista", "patient": 984001}'::jsonb)
       is distinct from 'Dentista · Ana'
       or fn_render_event_title('{pet.name} solo', '{"pet": 984002}'::jsonb) is distinct from 'Rufo solo'
       or fn_render_event_title('{quien.name}', '{"quien": 999999}'::jsonb) is distinct from null then
        raise exception 'calendar_catalog CAT5: {clave.name}';
    end if;
    if fn_render_event_title('{what}', '{"what": "X"}'::jsonb) is distinct from 'X'
       or fn_render_event_title('{patient.name}', '{}'::jsonb) is distinct from null then
        raise exception 'calendar_catalog CAT5: {clave} o marcador sin datos';
    end if;
    v := create_calendar('CAT-Cumple', null, true, true, 'birthday', null)::jsonb;
    insert into cat_ids values ('cal_bday', (v->>'id')::bigint);
    v := create_event((select id from cat_ids where k = 'cal_bday'), null, '2026-03-14 18:00:00', null, null,
                      null, null, null, null, null, '{"name": "Leo"}'::jsonb)::jsonb;
    if v->>'title' <> 'Cumpleaños de Leo' or (v->>'all_day')::boolean is not true
       or v->>'recurrence' <> 'yearly' or (v->>'alarm')::int is distinct from 0 then
        raise exception 'calendar_catalog CAT5: birthday %', v;
    end if;
    raise notice 'ok CAT5: {clave.name} resuelve el nombre; {clave} igual; birthday inalterado';
end $$;

-- ── CAT6: General sin efecto ──
do $$
declare
    v jsonb;
begin
    perform pg_temp.as_user();
    v := create_calendar('CAT-General', null, true, true, null, null)::jsonb;
    insert into cat_ids values ('cal_gen', (v->>'id')::bigint);
    v := create_event((select id from cat_ids where k = 'cal_gen'), 'CAT-Gen', '2026-04-01 09:00:00', null, null)::jsonb;
    if (v->>'end_date') is not null then
        raise exception 'calendar_catalog CAT6: general sin fin %', v;
    end if;
    insert into cat_ids values ('ev_gen', (v->>'id')::bigint);
    v := create_event((select id from cat_ids where k = 'cal_gen'), 'CAT-Gen2', '2026-04-02 09:00:00', null, null, '2026-04-03')::jsonb;
    if v->>'end_date' <> '2026-04-03' then
        raise exception 'calendar_catalog CAT6: general con fin %', v;
    end if;
    -- school (end_required false): quitar el fin de un evento school no dispara error
    v := update_event((select id from cat_ids where k = 'ev_school'), 'Excursión2', '2026-06-03 00:00:00',
                      null, null, 'UTC', null, true)::jsonb;
    if (v->>'end_date') is not null then
        raise exception 'calendar_catalog CAT6: update de school %', v;
    end if;
    -- un evento general se edita igual (el trigger no molesta)
    v := update_event((select id from cat_ids where k = 'ev_gen'), 'CAT-Gen editado', '2026-04-01 09:00:00',
                      null, null, 'UTC')::jsonb;
    if v->>'title' <> 'CAT-Gen editado' then
        raise exception 'calendar_catalog CAT6: update de general %', v;
    end if;
    raise notice 'ok CAT6: General con y sin end_date y update de School/General sin error';
end $$;

-- ── CAT-clean ──
select pg_temp.clean();
do $$
begin
    if exists (select 1 from app_user where id between 984001 and 984099 or email like 'cat-%@check.homita.example')
       or exists (select 1 from home where id between 984001 and 984099 or name like 'CAT-%')
       or exists (select 1 from calendar where name like 'CAT-%')
       or exists (select 1 from auth.users where email like 'cat-%@check.homita.example') then
        raise exception 'calendar_catalog CAT-clean: quedan filas scratch';
    end if;
    raise notice 'ok CAT-clean: 0 filas scratch';
end $$;

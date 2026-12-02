-- calendar_types_check.sql — Tipos de calendario (0056_calendario_tipos.sql, change calendario-tipos-base).
-- Solo BD local, con 0056 aplicada:  psql -v ON_ERROR_STOP=1 -f calendar_types_check.sql
-- Cada bloque DO emite 'ok CTx: …' o aborta con 'calendar_types CTx: …'.
--
-- Fixture (ids 985xxx, auth_uid …0ca101–…0ca107): hogar H (985001) con A admin, E adult (catálogo
-- completo), M adult sin calendar.manage y D, cuenta de pantalla (home_member kind 'display' + home_display,
-- como en link_complete de 0049); hogar B (985002) con X admin y una persona PB.
--
-- CT1  calendar_type: SUBCONJUNTO 0056 (general y birthday presentes y primeros por sort, ≥ 2 filas,
--      sin exigir el total: CT corre con 0056+0057 solas y con 0058 aplicada; el catálogo exacto de 8
--      lo aserta calendar_catalog_check.sql CAT1); SELECT para authenticated, nada para anon.
-- CT2  authenticated no escribe calendar_type (42501); helpers internos sin EXECUTE para authenticated
--      (fn_event_end_required, 0058, solo existe con 0058 aplicada, con su trigger trg_event_end_required);
--      fn_event_alarm_effective sí (la usa get_events, invoker).
-- CT3  columnas y checks nuevos (calendar.type/defaults, event.*, event_user.alarm_off).
-- CT4  create_calendar: tipo explícito (color del tipo), tipo desconocido, share inválido, sin tipo = general,
--      respuesta con type/defaults.
-- CT5  evento en birthday sin all_day/recurrence/aviso: all_day, yearly, 00:00, título de plantilla, alarm 0 'type'.
-- CT6  birthday sin details.name → 'Birthday name is required' y 0 filas; person de otro hogar, year y tamaño.
-- CT7  share 'home': todas las cuentas del hogar salvo el creador, viewer con can_edit.
-- CT7c share 'home' no da filas calendar_user a la cuenta de pantalla D (R1-03, D-027 a).
-- CT7b share 'home' sin calendar.manage → 42501 y sin calendario.
-- CT8  upcoming_event_count cuenta series con próxima ocurrencia (y no las vencidas por until).
-- CT9  update_calendar: defaults owner ok, editor 42501, claves inválidas 'Invalid defaults'; nulls conservan.
-- CT10 evento de rutina con recurrence → 'Routine events cannot have a recurrence'.
-- CT11 create_home crea «Cumpleaños» birthday del owner (D4).
-- CT12 alta sin código (trigger) crea «Cumpleaños» en el hogar personal.
-- CT13 alta con invitation_pending y aceptación de invitación no crean calendario.
-- CT-arity llamadas con la aridad de 0030 (create 5/6 args, update 6/8 args, set_event_alarm 3 args).
-- CT-compat en calendarios 'general' sin defaults y sin event.alarm: alarm efectivo = event_user.alarm,
--      alarm_source ∈ {null,'own'} y una fila por evento en get_events (todos los usuarios de la BD).
-- (CT14, «0 calendarios nuevos al aplicar 0056», va en calendar_types_reapply_check.sql.)
-- CT-clean 0 filas scratch al terminar.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_types_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type') is null then
        raise exception 'calendar_types_check: 0056 no está aplicada (falta calendar_type)';
    end if;
end $$;

create function pg_temp.clean() returns void
language plpgsql as $$
declare v_ids bigint[] := array(select id from app_user
    where id between 985001 and 985099 or email like 'ct-%@check.homita.example');
begin
    set local session_replication_role = replica;
    delete from event_user where user_id = any (v_ids)
       or event_id in (select e.id from event e join calendar c on c.id = e.calendar_id
                       where c.home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids)));
    delete from routine_event_alarm where user_id = any (v_ids);
    delete from routine_exception where routine_id in (select r.id from routine r join calendar c on c.id = r.calendar_id
        where c.home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids)));
    delete from event_person where event_id in (select e.id from event e join calendar c on c.id = e.calendar_id
        where c.home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids)));
    delete from routine_person where routine_id in (select r.id from routine r join calendar c on c.id = r.calendar_id
        where c.home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids)));
    delete from event where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids)));
    delete from routine where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids)));
    delete from calendar_user where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids)));
    delete from calendar where home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids));
    delete from home_invitation where home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids));
    delete from person where user_id = any (v_ids)
       or home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids));
    delete from home_display where app_user_id = any (v_ids)
       or home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids));
    delete from home_member where app_user_id = any (v_ids) or created_by = any (v_ids)
       or home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids));
    delete from membership_permission where home_membership_id in (select id from home_membership
        where app_user_id = any (v_ids) or home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids)));
    delete from audit_log where home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids));
    delete from home_membership where app_user_id = any (v_ids)
       or home_id in (select id from home where id between 985001 and 985099 or created_by = any (v_ids));
    update app_user set default_home_id = null where id = any (v_ids);
    delete from home where id between 985001 and 985099 or created_by = any (v_ids);
    delete from app_user where id = any (v_ids);
    delete from auth.users where email like 'ct-%@check.homita.example'
       or id::text like '00000000-0000-4000-8000-0000000ca1%';
end $$;

-- Ejecuta p_sql y exige el error (mensaje y SQLSTATE).
create function pg_temp.expect_err(p_label text, p_sql text, p_msg text, p_state text) returns void
language plpgsql as $$
begin
    begin
        execute p_sql;
    exception when others then
        if sqlerrm <> p_msg or sqlstate <> p_state then
            raise exception 'calendar_types %: % [%] (esperado % [%]) en %', p_label, sqlerrm, sqlstate, p_msg, p_state, p_sql;
        end if;
        return;
    end;
    raise exception 'calendar_types %: no falló: %', p_label, p_sql;
end $$;

create function pg_temp.as_user(p_n int) returns void
language sql as $$
    select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000ca1' || lpad(p_n::text, 2, '0'), true),
           set_config('request.headers', '{}', true)
$$;

select pg_temp.clean();

-- ── Fixture ──
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca101', 'ct-a@check.homita.example', '{"name":"CT-A"}'),
    ('00000000-0000-4000-8000-0000000ca102', 'ct-e@check.homita.example', '{"name":"CT-E"}'),
    ('00000000-0000-4000-8000-0000000ca103', 'ct-m@check.homita.example', '{"name":"CT-M"}'),
    ('00000000-0000-4000-8000-0000000ca104', 'ct-x@check.homita.example', '{"name":"CT-X"}'),
    ('00000000-0000-4000-8000-0000000ca107', 'ct-d@check.homita.example', '{"name":"CT-D"}');
insert into app_user (id, auth_uid, name, email) values
    (985001, '00000000-0000-4000-8000-0000000ca101', 'CT-A', 'ct-a@check.homita.example'),
    (985002, '00000000-0000-4000-8000-0000000ca102', 'CT-E', 'ct-e@check.homita.example'),
    (985003, '00000000-0000-4000-8000-0000000ca103', 'CT-M', 'ct-m@check.homita.example'),
    (985004, '00000000-0000-4000-8000-0000000ca104', 'CT-X', 'ct-x@check.homita.example'),
    (985007, '00000000-0000-4000-8000-0000000ca107', 'CT-D', 'ct-d@check.homita.example');
set session_replication_role = default;

begin;
insert into home (id, name, status, is_personal, created_by) values
    (985001, 'CT-Hogar H', 'active', false, 985001),
    (985002, 'CT-Hogar B', 'active', false, 985004);
insert into home_membership (id, home_id, app_user_id, role) values
    (985001, 985001, 985001, 'admin'),
    (985002, 985001, 985002, 'member'),
    (985003, 985001, 985003, 'member'),
    (985004, 985002, 985004, 'admin'),
    (985007, 985001, 985007, 'member');
update app_user set default_home_id = 985001 where id between 985001 and 985003 or id = 985007;
update app_user set default_home_id = 985002 where id = 985004;
insert into home_member (id, home_id, kind, name, color, app_user_id, status) values
    (985001, 985001, 'adult', 'CT-PA', '#111111', 985001, 'active'),
    (985002, 985002, 'adult', 'CT-PB', '#222222', 985004, 'active'),
    (985007, 985001, 'display', 'CT-Pantalla', '#333333', 985007, 'active');
insert into home_display (id, home_id, app_user_id, home_member_id, name, linked_by) values
    (985001, 985001, 985007, 985007, 'CT-Pantalla', 985001);
insert into person (id, user_id, home_id, home_member_id, name, color) values
    (985001, 985001, 985001, 985001, 'CT-PA', '#111111'),
    (985002, 985004, 985002, 985002, 'CT-PB', '#222222');
commit;
select fn_seed_kind_permissions(985002, 'adult');
select fn_seed_kind_permissions(985003, 'adult');
delete from membership_permission where home_membership_id = 985003 and permission_code = 'calendar.manage';

create temp table ct_ids (k text primary key, id bigint not null);
grant all on ct_ids to authenticated;

-- ── CT1: catálogo (subconjunto 0056) ──
do $$
declare
    v_codes text[];
begin
    select array_agg(code order by sort) into v_codes from calendar_type;
    -- 0058: CT corre con 0056+0057 solas (2 tipos) y con 0058 aplicada (8). Solo se exige el subconjunto
    -- 0056: general y birthday presentes y primeros por sort, ≥ 2 filas, sin exigir el total.
    if v_codes is null or cardinality(v_codes) < 2
       or v_codes[1:2] is distinct from array['general', 'birthday'] then
        raise exception 'calendar_types CT1: catálogo %', v_codes;
    end if;
    if (select defaults from calendar_type where code = 'birthday')
       <> '{"recurrence":"yearly","all_day":true,"alarm":0,"title_template":"Cumpleaños de {name}"}'::jsonb
       or (select defaults from calendar_type where code = 'general') <> '{}'::jsonb
       or (select jsonb_array_length(fields) from calendar_type where code = 'birthday') <> 3
       or (select color from calendar_type where code = 'birthday') <> '#EC4899' then
        raise exception 'calendar_types CT1: semilla distinta';
    end if;
    if not has_table_privilege('authenticated', 'public.calendar_type', 'select')
       or has_table_privilege('anon', 'public.calendar_type', 'select') then
        raise exception 'calendar_types CT1: SELECT authenticated/anon';
    end if;
    raise notice 'ok CT1: calendar_type con general y birthday primeros por sort (subconjunto 0056); SELECT solo para authenticated';
end $$;

-- ── CT2: sin escritura; helpers ──
do $$
declare
    f text;
begin
    foreach f in array array['insert', 'update', 'delete', 'truncate'] loop
        if has_table_privilege('authenticated', 'public.calendar_type', f)
           or has_table_privilege('anon', 'public.calendar_type', f) then
            raise exception 'calendar_types CT2: % concedido sobre calendar_type', f;
        end if;
    end loop;
    foreach f in array array['fn_calendar_defaults(bigint)', 'fn_validate_calendar_defaults(jsonb)',
        'fn_validate_event_details(text,bigint,jsonb)', 'fn_render_event_title(text,jsonb)',
        'fn_event_occurrence_of(timestamp,text,date,timestamp,text)',
        'fn_apply_event_alarm_own(bigint,bigint,date,integer,boolean,bigint,boolean)',
        'fn_share_calendar_with_home(bigint,bigint,bigint)', 'fn_create_default_calendars(bigint,bigint)'] loop
        if has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute') then
            raise exception 'calendar_types CT2: % ejecutable por authenticated/anon', f;
        end if;
    end loop;
    -- (R2-03) 0058: fn_event_end_required (trigger) solo existe con 0058 aplicada; si está, sin EXECUTE
    -- para authenticated/anon y con su trigger trg_event_end_required; sin 0058, ni función ni trigger.
    if to_regprocedure('public.fn_event_end_required()') is not null then
        if has_function_privilege('authenticated', 'fn_event_end_required()', 'execute')
           or has_function_privilege('anon', 'fn_event_end_required()', 'execute') then
            raise exception 'calendar_types CT2: fn_event_end_required ejecutable por authenticated/anon';
        end if;
        if not exists (select 1 from pg_trigger
                       where tgrelid = 'public.event'::regclass and tgname = 'trg_event_end_required') then
            raise exception 'calendar_types CT2: falta trg_event_end_required con 0058 aplicada';
        end if;
    else
        if exists (select 1 from pg_trigger
                   where tgrelid = 'public.event'::regclass and tgname = 'trg_event_end_required') then
            raise exception 'calendar_types CT2: trg_event_end_required sin 0058 aplicada';
        end if;
    end if;
    if not has_function_privilege('authenticated', 'fn_event_alarm_effective(bigint,boolean,integer,boolean,integer,jsonb,jsonb)', 'execute')
       or has_function_privilege('anon', 'fn_event_alarm_effective(bigint,boolean,integer,boolean,integer,jsonb,jsonb)', 'execute') then
        raise exception 'calendar_types CT2: ACL de fn_event_alarm_effective';
    end if;
    foreach f in array array['create_event(bigint,text,text,integer,jsonb,text,boolean,text,text,text,jsonb,integer,boolean)',
        'update_event(bigint,text,text,integer,jsonb,text,text,boolean,boolean,text,text,boolean,text,boolean,jsonb,integer,boolean,boolean)',
        'set_event_alarm(bigint,integer,text,boolean)', 'create_calendar(text,text,boolean,boolean,text,text)',
        'update_calendar(bigint,text,text,boolean,boolean,jsonb)'] loop
        if not has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute') then
            raise exception 'calendar_types CT2: ACL de %', f;
        end if;
    end loop;
end $$;
begin;
set local role authenticated;
do $$
begin
    begin
        insert into calendar_type (code, name, icon, color, sort) values ('x', 'X', 'x', '#000000', 9);
        raise exception 'calendar_types CT2: insert permitido';
    exception when insufficient_privilege then null;
    end;
    begin
        update calendar_type set name = 'X' where code = 'general';
        raise exception 'calendar_types CT2: update permitido';
    exception when insufficient_privilege then null;
    end;
    begin
        delete from calendar_type where code = 'general';
        raise exception 'calendar_types CT2: delete permitido';
    exception when insufficient_privilege then null;
    end;
    if (select count(*) from calendar_type) < 2 then
        raise exception 'calendar_types CT2: authenticated no lee el catálogo';
    end if;
    raise notice 'ok CT2: authenticated lee calendar_type y no lo escribe (42501); helpers internos sin EXECUTE (fn_event_end_required solo con 0058); RPC nuevas sin anon';
end $$;
rollback;

-- ── CT3: columnas y checks ──
do $$
declare
    v_cal bigint;
    v_ev bigint;
    v_sql text;
    v_bad text[] := array[
        $q$insert into event (calendar_id, title, date_at, recurrence) values (%s, 'x', '2026-01-01', 'weekly')$q$,
        $q$insert into event (calendar_id, title, date_at, notes) values (%s, 'x', '2026-01-01', repeat('n', 2001))$q$,
        $q$insert into event (calendar_id, title, date_at, details) values (%s, 'x', '2026-01-01', '[]')$q$,
        $q$insert into event (calendar_id, title, date_at, alarm) values (%s, 'x', '2026-01-01', -1)$q$,
        $q$insert into event (calendar_id, title, date_at, recurrence_until) values (%s, 'x', '2026-01-01', '2027-01-01')$q$,
        $q$insert into event (calendar_id, title, date_at, recurrence, recurrence_until) values (%s, 'x', '2026-05-01', 'yearly', '2026-04-30')$q$,
        $q$insert into event (calendar_id, title, date_at, recurrence, end_date) values (%s, 'x', '2026-05-01', 'yearly', '2026-05-02')$q$,
        $q$insert into event (calendar_id, title, date_at, recurrence, routine_id, routine_date) values (%s, 'x', '2026-05-01', 'yearly', 1, '2026-05-01')$q$];
begin
    insert into calendar (name, color, token, home_id) values ('CT-C3', '#123456', 'ct-tok-3', 985001)
    returning id into v_cal;
    if (select type from calendar where id = v_cal) <> 'general' or (select defaults from calendar where id = v_cal) <> '{}'::jsonb then
        raise exception 'calendar_types CT3: defaults de calendar';
    end if;
    begin
        update calendar set type = 'nope' where id = v_cal;
        raise exception 'calendar_types CT3: FK de calendar.type';
    exception when foreign_key_violation then null;
    end;
    begin
        update calendar set defaults = '[]' where id = v_cal;
        raise exception 'calendar_types CT3: check de calendar.defaults';
    exception when check_violation then null;
    end;
    insert into event (calendar_id, title, date_at) values (v_cal, 'CT-E3', '2026-01-01 10:00:00') returning id into v_ev;
    if (select row(all_day, recurrence, recurrence_until, notes, details, alarm)::text from event where id = v_ev)
       <> row(false, null::text, null::date, null::text, '{}'::jsonb, null::int)::text then
        raise exception 'calendar_types CT3: defaults de event';
    end if;
    foreach v_sql in array v_bad loop
        begin
            execute format(v_sql, v_cal);
            raise exception 'calendar_types CT3: no falló: %', v_sql;
        exception when check_violation then null;
        end;
    end loop;
    begin
        insert into event_user (event_id, user_id, alarm, alarm_off) values (v_ev, 985001, 10, true);
        raise exception 'calendar_types CT3: alarm_off con alarm';
    exception when check_violation then null;
    end;
    insert into event_user (event_id, user_id, alarm) values (v_ev, 985001, 5);
    if (select alarm_off from event_user where event_id = v_ev and user_id = 985001) is distinct from false then
        raise exception 'calendar_types CT3: event_user.alarm_off default';
    end if;
    delete from event_user where event_id = v_ev;
    delete from event where id = v_ev;
    delete from calendar where id = v_cal;
    raise notice 'ok CT3: calendar.type/defaults, event.* y event_user.alarm_off con sus checks';
end $$;

-- ── CT4: create_calendar con tipo ──
do $$
declare
    v jsonb;
    n0 bigint := (select count(*) from calendar);
begin
    perform pg_temp.as_user(1);
    v := create_calendar('CT-Cumple', null, true, true, 'birthday', null)::jsonb;
    if v->>'type' <> 'birthday' or v->>'color' <> '#EC4899' or v->'defaults' <> '{}'::jsonb
       or (select role from calendar_user where calendar_id = (v->>'id')::bigint and user_id = 985001) <> 'owner'
       or (select count(*) from calendar_user where calendar_id = (v->>'id')::bigint) <> 1 then
        raise exception 'calendar_types CT4: birthday %', v;
    end if;
    insert into ct_ids values ('cal_bday', (v->>'id')::bigint);
    v := create_calendar('CT-General', '#010203', true, false, null, null)::jsonb;
    if v->>'type' <> 'general' or v->>'color' <> '#010203' then
        raise exception 'calendar_types CT4: general %', v;
    end if;
    insert into ct_ids values ('cal_gen', (v->>'id')::bigint);
    v := create_calendar('CT-General2', null, true, true)::jsonb;
    if v->>'type' <> 'general' or v->>'color' <> '#6923E2' then
        raise exception 'calendar_types CT4: aridad vieja %', v;
    end if;
    insert into ct_ids values ('cal_gen2', (v->>'id')::bigint);
    perform pg_temp.expect_err('CT4', $q$select create_calendar('CT-Mal', null, true, true, 'nope', null)$q$,
        'Invalid calendar type', 'P0001');
    perform pg_temp.expect_err('CT4', $q$select create_calendar('CT-Mal', null, true, true, null, 'todos')$q$,
        'Invalid share', 'P0001');
    if (select count(*) from calendar) <> n0 + 3 then
        raise exception 'calendar_types CT4: filas tras errores';
    end if;
    raise notice 'ok CT4: create_calendar con tipo (color del tipo), sin tipo = general, tipo/share inválidos 400';
end $$;

-- ── CT5: alta por defecto en birthday ──
do $$
declare
    v jsonb;
    v_cal bigint := (select id from ct_ids where k = 'cal_bday');
begin
    perform pg_temp.as_user(1);
    v := create_event(v_cal, null, '2026-03-14 18:30:00', null, null, null, null, null, null, null,
                      '{"name": "Ana", "year": 1990}'::jsonb)::jsonb;
    if v->>'title' <> 'Cumpleaños de Ana' or (v->>'all_day')::boolean is not true or v->>'recurrence' <> 'yearly'
       or v->>'date_at' <> '2026-03-14 00:00:00' or (v->>'alarm')::int is distinct from 0
       or v->>'alarm_source' <> 'type' or v->>'calendar_type' <> 'birthday'
       or v->'event_alarm' <> 'null'::jsonb or v->'details' <> '{"name":"Ana","year":1990}'::jsonb then
        raise exception 'calendar_types CT5: %', v;
    end if;
    if exists (select 1 from event_user where event_id = (v->>'id')::bigint) then
        raise exception 'calendar_types CT5: se creó fila event_user sin aviso propio';
    end if;
    if (select row(all_day, recurrence, alarm)::text from event where id = (v->>'id')::bigint)
       <> row(true, 'yearly', null::int)::text then
        raise exception 'calendar_types CT5: fila guardada';
    end if;
    insert into ct_ids values ('ev_bday', (v->>'id')::bigint);
    -- título explícito y all_day/recurrence explícitos ganan a los defaults
    v := create_event(v_cal, 'Fiesta', '2026-04-01 17:00:00', null, null, null, false, '', null, null,
                      '{"name": "Leo"}'::jsonb)::jsonb;
    if v->>'title' <> 'Fiesta' or (v->>'all_day')::boolean or v->'recurrence' <> 'null'::jsonb
       or v->>'date_at' <> '2026-04-01 17:00:00' then
        raise exception 'calendar_types CT5: explícitos %', v;
    end if;
    raise notice 'ok CT5: birthday sin all_day/recurrence/aviso → all_day, yearly, 00:00, «Cumpleaños de Ana», alarm 0 (type)';
end $$;

-- ── CT6: validación de details ──
do $$
declare
    v_cal bigint := (select id from ct_ids where k = 'cal_bday');
    n0 bigint := (select count(*) from event);
begin
    perform pg_temp.as_user(1);
    perform pg_temp.expect_err('CT6', format($q$select create_event(%s, null, '2026-03-14 00:00:00', null, null, null, null, null, null, null, '{}'::jsonb)$q$, v_cal),
        'Birthday name is required', 'P0001');
    perform pg_temp.expect_err('CT6', format($q$select create_event(%s, 'Con título', '2026-03-14 00:00:00', null, null)$q$, v_cal),
        'Birthday name is required', 'P0001');
    perform pg_temp.expect_err('CT6', format($q$select create_event(%s, null, '2026-03-14 00:00:00', null, null, null, null, null, null, null, '{"name": "  "}'::jsonb)$q$, v_cal),
        'Birthday name is required', 'P0001');
    perform pg_temp.expect_err('CT6', format($q$select create_event(%s, null, '2026-03-14 00:00:00', null, null)$q$, v_cal),
        'Title and date_at are required if text is not provided', 'P0001');
    perform pg_temp.expect_err('CT6', format($q$select create_event(%s, null, '2026-03-14 00:00:00', null, null, null, null, null, null, null, '{"name": "A", "person_id": 985002}'::jsonb)$q$, v_cal),
        'Invalid person', 'P0001');
    perform pg_temp.expect_err('CT6', format($q$select create_event(%s, null, '2026-03-14 00:00:00', null, null, null, null, null, null, null, '{"name": "A", "year": 1800}'::jsonb)$q$, v_cal),
        'Invalid details', 'P0001');
    perform pg_temp.expect_err('CT6', format($q$select create_event(%s, null, '2026-03-14 00:00:00', null, null, null, null, null, null, null, '{"name": "A", "year": 3000}'::jsonb)$q$, v_cal),
        'Invalid details', 'P0001');
    perform pg_temp.expect_err('CT6', format($q$select create_event(%s, null, '2026-03-14 00:00:00', null, null, null, null, null, null, null, jsonb_build_object('name', 'A', 'x', repeat('y', 4100)))$q$, v_cal),
        'Invalid details', 'P0001');
    perform pg_temp.expect_err('CT6', format($q$select create_event(%s, null, '2026-03-14 00:00:00', null, null, null, null, null, null, null, jsonb_build_object('name', repeat('n', 101)))$q$, v_cal),
        'Invalid details', 'P0001');
    if (select count(*) from event) <> n0 then
        raise exception 'calendar_types CT6: se crearon filas';
    end if;
    -- persona del mismo hogar y claves libres: ok
    perform create_event(v_cal, null, '2026-06-01 00:00:00', null, null, null, null, null, null, null,
                         '{"name": "Pa", "person_id": 985001, "place": "Casa"}'::jsonb);
    raise notice 'ok CT6: sin details.name → Birthday name is required (0 filas); person de otro hogar, year y tamaño → 400';
end $$;

-- ── CT7 / CT7b: share home ──
do $$
declare
    v jsonb;
    n0 bigint;
begin
    perform pg_temp.as_user(1);
    v := create_calendar('CT-Compartido', null, true, true, 'birthday', 'home')::jsonb;
    if (select array_agg(user_id::text || ':' || role::text || ':' || can_edit::text || ':' || widget::text order by user_id)
        from calendar_user where calendar_id = (v->>'id')::bigint)
       is distinct from array['985001:owner:false:true', '985002:viewer:true:true', '985003:viewer:true:true'] then
        raise exception 'calendar_types CT7: ACL %', (select array_agg(row(user_id, role, can_edit)::text) from calendar_user where calendar_id = (v->>'id')::bigint);
    end if;
    insert into ct_ids values ('cal_shared', (v->>'id')::bigint);
    raise notice 'ok CT7: share home → todas las cuentas del hogar salvo el creador, viewer con can_edit';
    -- R1-03: la pantalla D es miembro de H, pero share 'home' no le da fila (ni la ve con dashboard=true)
    if exists (select 1 from calendar_user where calendar_id = (v->>'id')::bigint and user_id = 985007)
       or not exists (select 1 from home_membership where home_id = 985001 and app_user_id = 985007) then
        raise exception 'calendar_types CT7c: la pantalla tiene fila calendar_user o no es miembro';
    end if;
    perform pg_temp.as_user(7);
    if exists (select 1 from json_array_elements(get_calendars()) c where (c->>'id')::bigint = (v->>'id')::bigint) then
        raise exception 'calendar_types CT7c: la pantalla ve el calendario compartido';
    end if;
    perform pg_temp.as_user(1);
    raise notice 'ok CT7c: share home → 0 filas calendar_user para la cuenta de pantalla del hogar';

    perform pg_temp.as_user(3);
    n0 := (select count(*) from calendar);
    perform pg_temp.expect_err('CT7b', $q$select create_calendar('CT-NoManage', null, true, true, 'birthday', 'home')$q$,
        'Not Allowed', '42501');
    if (select count(*) from calendar) <> n0 then
        raise exception 'calendar_types CT7b: se creó el calendario';
    end if;
    -- sin share, M sí crea (alta raíz: basta ser miembro)
    v := create_calendar('CT-DeM', null, true, true, 'birthday', null)::jsonb;
    insert into ct_ids values ('cal_m', (v->>'id')::bigint);
    raise notice 'ok CT7b: share home sin calendar.manage → 42501 y sin calendario';
end $$;

-- ── CT8: upcoming_event_count ──
do $$
declare
    v_cal bigint := (select id from ct_ids where k = 'cal_gen');
    v_cnt int;
begin
    perform pg_temp.as_user(1);
    insert into event (calendar_id, title, date_at) values
        (v_cal, 'CT8-pasado', (now() at time zone 'UTC') - interval '2 days'),
        (v_cal, 'CT8-futuro', (now() at time zone 'UTC') + interval '2 days');
    insert into event (calendar_id, title, date_at, recurrence) values
        (v_cal, 'CT8-serie-anual', (now() at time zone 'UTC') - interval '3 years', 'yearly'),
        (v_cal, 'CT8-serie-mensual', (now() at time zone 'UTC') - interval '40 days', 'monthly');
    insert into event (calendar_id, title, date_at, recurrence, recurrence_until) values
        (v_cal, 'CT8-serie-vencida', (now() at time zone 'UTC') - interval '3 years', 'yearly',
         ((now() at time zone 'UTC') - interval '1 year')::date);
    select (c->>'upcoming_event_count')::int into v_cnt
    from json_array_elements(get_calendars()) c where (c->>'id')::bigint = v_cal;
    if v_cnt is distinct from 3 then
        raise exception 'calendar_types CT8: upcoming_event_count % (esperado 3)', v_cnt;
    end if;
    raise notice 'ok CT8: upcoming_event_count = sueltos futuros + series con próxima ocurrencia (no las vencidas)';
end $$;

-- ── CT9: defaults del calendario ──
do $$
declare
    v_cal bigint := (select id from ct_ids where k = 'cal_shared');
    v jsonb;
begin
    perform pg_temp.as_user(1);
    v := update_calendar(v_cal, null, null, null, null, '{"alarm": 30, "title_template": "Cumple {name}"}'::jsonb)::jsonb;
    if v->'defaults' <> '{"alarm": 30, "title_template": "Cumple {name}"}'::jsonb or v->>'name' <> 'CT-Compartido'
       or v->>'color' <> '#EC4899' or v->>'type' <> 'birthday' then
        raise exception 'calendar_types CT9: owner %', v;
    end if;
    if (select row(widget, dashboard)::text from calendar_user where calendar_id = v_cal and user_id = 985001) <> '(t,t)' then
        raise exception 'calendar_types CT9: null en widget/dashboard no conserva';
    end if;
    perform pg_temp.expect_err('CT9', format($q$select update_calendar(%s, null, null, null, null, '{"color": "x"}'::jsonb)$q$, v_cal),
        'Invalid defaults', 'P0001');
    perform pg_temp.expect_err('CT9', format($q$select update_calendar(%s, null, null, null, null, '{"alarm": -5}'::jsonb)$q$, v_cal),
        'Invalid defaults', 'P0001');
    perform pg_temp.expect_err('CT9', format($q$select update_calendar(%s, null, null, null, null, '{"recurrence": "weekly"}'::jsonb)$q$, v_cal),
        'Invalid defaults', 'P0001');
    perform pg_temp.expect_err('CT9', format($q$select update_calendar(%s, null, null, null, null, '[]'::jsonb)$q$, v_cal),
        'Invalid defaults', 'P0001');
    perform pg_temp.as_user(2);
    perform pg_temp.expect_err('CT9', format($q$select update_calendar(%s, null, null, null, null, '{}'::jsonb)$q$, v_cal),
        'Not Allowed', '42501');
    -- el editor sigue pudiendo cambiar nombre (0029) y solo sus flags
    v := update_calendar(v_cal, 'CT-Compartido2', '#EC4899', false, true)::jsonb;
    if v->>'name' <> 'CT-Compartido2' or v->'defaults' <> '{"alarm": 30, "title_template": "Cumple {name}"}'::jsonb then
        raise exception 'calendar_types CT9: editor sin defaults %', v;
    end if;
    perform pg_temp.as_user(1);
    v := create_event(v_cal, null, '2026-09-09 00:00:00', null, null, null, null, null, null, null, '{"name": "Eva"}'::jsonb)::jsonb;
    if v->>'title' <> 'Cumple Eva' or (v->>'alarm')::int is distinct from 30 or v->>'alarm_source' <> 'calendar' then
        raise exception 'calendar_types CT9: plantilla/aviso del calendario %', v;
    end if;
    raise notice 'ok CT9: defaults solo owner (editor 42501), claves inválidas 400, nulls conservan, plantilla y aviso del calendario';
end $$;

-- ── CT10: rutina con recurrence ──
do $$
declare
    v_cal bigint := (select id from ct_ids where k = 'cal_gen');
    v_ev bigint;
    v jsonb;
begin
    perform pg_temp.as_user(1);
    insert into routine (id, calendar_id, title, frequency, "interval", days, time, start_date, end_date, active, available_from)
    values (985001, v_cal, 'CT-Rutina', 'daily', 1, '[]'::jsonb, '09:30', '2026-01-01', null, false, '2026-01-01 00:00:00');
    insert into event (calendar_id, title, date_at, routine_id, routine_date)
    values (v_cal, 'CT-Rutina', '2030-01-02 09:30:00', 985001, '2030-01-02') returning id into v_ev;
    perform pg_temp.expect_err('CT10', format($q$select update_event(%s, 'CT-Rutina', '2030-01-02 09:30:00', null, null, 'UTC', null, false, null, 'yearly')$q$, v_ev),
        'Routine events cannot have a recurrence', 'P0001');
    perform pg_temp.expect_err('CT10', format($q$select update_event(%s, 'CT-Rutina', '2030-01-02 09:30:00', null, null, 'UTC', null, false, null, null, '2031-01-01', true)$q$, v_ev),
        'Routine events cannot have a recurrence', 'P0001');
    -- A6: notes/details/all_day sí se aceptan en eventos de rutina
    v := update_event(v_ev, 'CT-Rutina', '2030-01-02 09:30:00', null, null, 'UTC', null, false, null, null, null, false,
                      'nota', true, '{"x": 1}'::jsonb)::jsonb;
    if v->>'notes' <> 'nota' or v->'details' <> '{"x": 1}'::jsonb or v->'recurrence' <> 'null'::jsonb then
        raise exception 'calendar_types CT10: A6 %', v;
    end if;
    raise notice 'ok CT10: evento de rutina con recurrence/recurrence_until → Routine events cannot have a recurrence';
end $$;

-- ── CT11: create_home (D4) ──
do $$
declare
    v jsonb;
begin
    perform pg_temp.as_user(1);
    v := create_home('CT-Nuevo', 'Europe/Madrid')::jsonb;
    if (select array_agg(c.name || ':' || c.type || ':' || c.color || ':' || cu.user_id || ':' || cu.role
                         || ':' || cu.widget || ':' || cu.dashboard)
        from calendar c join calendar_user cu on cu.calendar_id = c.id where c.home_id = (v->>'id')::bigint)
       is distinct from array['Cumpleaños:birthday:#EC4899:985001:owner:true:true'] then
        raise exception 'calendar_types CT11: calendarios del hogar nuevo';
    end if;
    raise notice 'ok CT11: create_home crea «Cumpleaños» birthday del owner (sin más filas: D5 = cuentas actuales)';
end $$;

-- ── CT12 / CT13: alta por trigger e invitaciones ──
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca105', 'ct-nuevo@check.homita.example', '{"name":"CT-Nuevo"}'),
    ('00000000-0000-4000-8000-0000000ca106', 'ct-inv@check.homita.example', '{"name":"CT-Inv","invitation_pending":true}');
do $$
declare
    u app_user%rowtype;
    v_inv bigint;
    n0 bigint;
    v jsonb;
begin
    select * into u from app_user where email = 'ct-nuevo@check.homita.example';
    if (select array_agg(c.name || ':' || c.type || ':' || cu.user_id || ':' || cu.role)
        from calendar c join calendar_user cu on cu.calendar_id = c.id where c.home_id = u.default_home_id)
       is distinct from array['Cumpleaños:birthday:' || u.id || ':owner'] then
        raise exception 'calendar_types CT12: hogar personal sin Cumpleaños';
    end if;
    raise notice 'ok CT12: el alta sin código crea «Cumpleaños» birthday en el hogar personal';

    select id into v_inv from app_user where email = 'ct-inv@check.homita.example';
    if exists (select 1 from calendar_user where user_id = v_inv) or exists (select 1 from home where created_by = v_inv) then
        raise exception 'calendar_types CT13: invitation_pending creó hogar o calendario';
    end if;
    perform pg_temp.as_user(1);
    v := create_home_invitation(985001, 'adult', null, 'ct-inv@check.homita.example')::jsonb;
    n0 := (select count(*) from calendar);
    perform pg_temp.as_user(6);
    perform accept_home_invitation(v->>'code');
    if not exists (select 1 from home_membership where home_id = 985001 and app_user_id = v_inv) then
        raise exception 'calendar_types CT13: la invitación no se aceptó';
    end if;
    if (select count(*) from calendar) <> n0 or exists (select 1 from calendar_user where user_id = v_inv) then
        raise exception 'calendar_types CT13: aceptar la invitación creó calendario o ACL';
    end if;
    raise notice 'ok CT13: invitation_pending y aceptar una invitación no crean calendario';
end $$;

-- ── CT-arity: aridad de 0030 ──
do $$
declare
    v_cal bigint := (select id from ct_ids where k = 'cal_gen2');
    v jsonb;
    v2 jsonb;
    v_keys text[];
begin
    perform pg_temp.as_user(1);
    v := create_event(v_cal, 'CT-Ar5', '2026-05-05 10:00:00', 15, null)::jsonb;
    v2 := create_event(v_cal, 'CT-Ar6', '2026-05-05 10:00:00', null, '[]'::jsonb, '2026-05-06')::jsonb;
    if (v->>'alarm')::int is distinct from 15 or v->>'alarm_source' <> 'own' or v2->>'end_date' <> '2026-05-06'
       or v2->'alarm' <> 'null'::jsonb or v2->'alarm_source' <> 'null'::jsonb
       or (v->>'all_day')::boolean or v->'recurrence' <> 'null'::jsonb or v->'details' <> '{}'::jsonb then
        raise exception 'calendar_types CT-arity: create % %', v, v2;
    end if;
    select array_agg(k order by k) into v_keys from jsonb_object_keys(v) k;
    if not (v_keys @> array['alarm', 'calendar_id', 'created_at', 'date_at', 'end_date', 'id', 'persons',
                            'routine_date', 'routine_id', 'title', 'updated_at']) then
        raise exception 'calendar_types CT-arity: faltan claves de 0030 %', v_keys;
    end if;
    v := update_event((v->>'id')::bigint, 'CT-Ar5b', '2026-05-07 10:00:00', 20, null, 'UTC')::jsonb;
    if v->>'title' <> 'CT-Ar5b' or (v->>'alarm')::int is distinct from 20 then
        raise exception 'calendar_types CT-arity: update6 %', v;
    end if;
    v := update_event((v->>'id')::bigint, 'CT-Ar5c', '2026-05-07 10:00:00', null, null, 'UTC', '2026-05-08', true)::jsonb;
    if v->>'end_date' <> '2026-05-08' or v->'alarm' <> 'null'::jsonb
       or exists (select 1 from event_user where event_id = (v->>'id')::bigint) then
        raise exception 'calendar_types CT-arity: update8 (alarm null borra la propia) %', v;
    end if;
    v := set_event_alarm((v->>'id')::bigint, 45, 'UTC')::jsonb;
    if (v->>'alarm')::int is distinct from 45 then
        raise exception 'calendar_types CT-arity: set_event_alarm 3 args %', v;
    end if;
    v := set_event_alarm((v->>'id')::bigint, null, 'UTC')::jsonb;
    if v->'alarm' <> 'null'::jsonb or exists (select 1 from event_user where event_id = (v->>'id')::bigint) then
        raise exception 'calendar_types CT-arity: set_event_alarm null %', v;
    end if;
    raise notice 'ok CT-arity: create_event (5/6), update_event (6/8) y set_event_alarm (3) con la aridad de 0030 igual que antes';
end $$;

-- ── CT-compat: calendarios general sin defaults ──
do $$
declare
    u record;
    v_rows int := 0;
    v_bad text;
begin
    for u in select au.id, au.auth_uid from app_user au
             where au.auth_uid is not null and exists (select 1 from calendar_user cu where cu.user_id = au.id) loop
        perform set_config('request.jwt.claim.sub', u.auth_uid::text, true);
        perform set_config('request.headers', '{}', true);
        select format('usuario %s evento %s: alarm %s/%s source %s', u.id, x.id, x.alarm, eu.alarm, x.alarm_source)
        into v_bad
        from json_to_recordset(get_events(p_timezone => 'UTC')) as x(id bigint, alarm int, alarm_source text)
        join event e on e.id = x.id
        join calendar c on c.id = e.calendar_id
        left join event_user eu on eu.event_id = e.id and eu.user_id = u.id
        where c.type = 'general' and c.defaults = '{}'::jsonb and e.alarm is null and e.recurrence is null
          and (x.alarm is distinct from eu.alarm or coalesce(x.alarm_source, 'own') <> 'own')
        limit 1;
        if v_bad is not null then
            raise exception 'calendar_types CT-compat: %', v_bad;
        end if;
        select format('usuario %s: evento %s repetido', u.id, x.id) into v_bad
        from json_to_recordset(get_events(p_timezone => 'UTC')) as x(id bigint)
        join event e on e.id = x.id where e.recurrence is null
        group by x.id having count(*) > 1 limit 1;
        if v_bad is not null then
            raise exception 'calendar_types CT-compat: %', v_bad;
        end if;
        v_rows := v_rows + json_array_length(get_events(p_timezone => 'UTC'));
    end loop;
    if v_rows = 0 then
        raise exception 'calendar_types CT-compat: sin eventos que comprobar';
    end if;
    raise notice 'ok CT-compat: % filas; en calendarios general sin defaults alarm = event_user.alarm y una fila por evento', v_rows;
end $$;

-- ── CT-clean ──
select pg_temp.clean();
do $$
begin
    if exists (select 1 from app_user where id between 985001 and 985099 or email like 'ct-%@check.homita.example')
       or exists (select 1 from home where id between 985001 and 985099 or name like 'CT-%')
       or exists (select 1 from calendar where name like 'CT-%' or token like 'ct-tok-%')
       or exists (select 1 from auth.users where email like 'ct-%@check.homita.example') then
        raise exception 'calendar_types CT-clean: quedan filas scratch';
    end if;
    raise notice 'ok CT-clean: 0 filas scratch';
end $$;

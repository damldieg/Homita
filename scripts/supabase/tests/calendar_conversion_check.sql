-- calendar_conversion_check.sql — Conversión de tipo de calendario (0057_calendario_conversion.sql,
-- change calendario-tipos-conversion). Solo BD local, con 0057 aplicada:
--   psql -v ON_ERROR_STOP=1 -f calendar_conversion_check.sql
-- Cada bloque DO emite 'ok CVx: …' o aborta con 'calendar_conversion CVx: …'.
--
-- Fixture (ids 986xxx, auth_uid …0ca201–…0ca207): hogar H (986001) con A admin (owner de los
-- calendarios), E adult con ACL viewer+can_edit y D cuenta de pantalla (home_member kind 'display' +
-- home_display); hogar B (986002) con X admin. Calendarios de A: 'Cumpleaños CV' (general, 12
-- eventos: 9 convertibles + rutina + varios días + serie), 'Cumple duplicados CV' (general, 2
-- «Ana» el mismo día-mes), 'CV-Birthday' (birthday), tres 'CV-Drift-*' (general, 1 evento).
--
-- CV1  sin acceso a la copia: sin privilegios para authenticated/anon, RLS sin policies, helpers sin
--      EXECUTE, RPC solo authenticated/service_role; SELECT directo como authenticated falla.
-- CV2  vista previa (p_dry_run ausente/true/null) con plan por evento y SIN escrituras: md5 de
--      calendar, event y event_user y count(calendar_type_conversion) iguales.
-- CV12 la SELECT del informe (literal de precheck_0057_cumple.sql, con el email del fixture)
--      devuelve los mismos nombres y acciones que la vista previa de la RPC.
-- CV6  validación de p_type: null/''/desconocido → 'Invalid calendar type'; 'general' →
--      'Invalid conversion type'; igual al actual → 'Calendar type unchanged' (todas P0001).
-- CV3  aplicación: 9 convertidos / 3 saltados; details.name extraído del título (title intacto),
--      all_day, date_at a 00:00, recurrence del tipo, sin year; copia con cabecera + 9 detalles.
-- CV11 aviso propio previo (event_user.alarm 15) sigue 'own' tras convertir; 0 filas event_user nuevas.
-- CV5  authz: sin sesión → 'Not Allowed'; ACL viewer+can_edit → 42501; cuenta de otro hogar o sin ACL
--      → 'Not Found' P0002; en convert y revert.
-- CV4  duplicados: «Cumple Ana» 2019 y «Cumpleaños de Ana» 2021 (mismo nombre plegado y día-mes):
--      ambos convertidos y conservados; 'duplicates' marca el de 2021 con duplicate_of = el de 2019.
-- CV7  revert byte a byte: calendar, sus event y sus event_user (md5 de to_jsonb) como antes de
--      convertir, y sin filas en calendar_type_conversion del calendario.
-- CV8  sin conversión → 'Nothing to revert'; evento editado o borrado tras convertir, o defaults
--      editados (R1-01) → 'Conversion changed' sin escribir nada.
-- CV9  reconvertir tras revertir funciona (y se revierte de nuevo).
-- CV10 hogares nuevos: create_home trae «Cumpleaños» birthday del owner; fn_create_default_calendars
--      comparte (viewer+can_edit) con las cuentas no-pantalla del hogar y excluye a D (regresión 0056).
-- CV-clean 0 filas scratch al terminar (y copia vacía).

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_conversion_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type_conversion') is null then
        raise exception 'calendar_conversion_check: 0057 no está aplicada (falta calendar_type_conversion)';
    end if;
end $$;

create function pg_temp.clean() returns void
language plpgsql as $$
declare v_ids bigint[] := array(select id from app_user
    where id between 986001 and 986099 or email like 'cv-%@check.homita.example');
begin
    set local session_replication_role = replica;
    -- La copia se borra ANTES del calendario: con replication_role = replica los CASCADE de las
    -- FK están desactivados y quedarían filas huérfanas.
    delete from calendar_type_conversion where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids)));
    delete from event_user where user_id = any (v_ids)
       or event_id in (select e.id from event e join calendar c on c.id = e.calendar_id
                       where c.home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids)));
    delete from routine_event_alarm where user_id = any (v_ids);
    delete from routine_exception where routine_id in (select r.id from routine r join calendar c on c.id = r.calendar_id
        where c.home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids)));
    delete from event_person where event_id in (select e.id from event e join calendar c on c.id = e.calendar_id
        where c.home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids)));
    delete from routine_person where routine_id in (select r.id from routine r join calendar c on c.id = r.calendar_id
        where c.home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids)));
    delete from event where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids)));
    delete from routine where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids)));
    delete from calendar_user where calendar_id in (select id from calendar
        where home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids)));
    delete from calendar where home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids));
    delete from home_invitation where home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids));
    delete from person where user_id = any (v_ids)
       or home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids));
    delete from home_display where app_user_id = any (v_ids)
       or home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids));
    delete from home_member where app_user_id = any (v_ids) or created_by = any (v_ids)
       or home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids));
    delete from membership_permission where home_membership_id in (select id from home_membership
        where app_user_id = any (v_ids) or home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids)));
    delete from audit_log where home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids));
    delete from home_membership where app_user_id = any (v_ids)
       or home_id in (select id from home where id between 986001 and 986099 or created_by = any (v_ids));
    update app_user set default_home_id = null where id = any (v_ids);
    delete from home where id between 986001 and 986099 or created_by = any (v_ids);
    delete from app_user where id = any (v_ids);
    delete from auth.users where email like 'cv-%@check.homita.example'
       or id::text like '00000000-0000-4000-8000-0000000ca2%';
end $$;

-- Ejecuta p_sql y exige el error (mensaje y SQLSTATE).
create function pg_temp.expect_err(p_label text, p_sql text, p_msg text, p_state text) returns void
language plpgsql as $$
begin
    begin
        execute p_sql;
    exception when others then
        if sqlerrm <> p_msg or sqlstate <> p_state then
            raise exception 'calendar_conversion %: % [%] (esperado % [%]) en %', p_label, sqlerrm, sqlstate, p_msg, p_state, p_sql;
        end if;
        return;
    end;
    raise exception 'calendar_conversion %: no falló: %', p_label, p_sql;
end $$;

create function pg_temp.as_user(p_n int) returns void
language sql as $$
    select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000ca2' || lpad(p_n::text, 2, '0'), true),
           set_config('request.headers', '{}', true)
$$;

select pg_temp.clean();

-- ── Fixture ──
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca201', 'cv-a@check.homita.example', '{"name":"CV-A"}'),
    ('00000000-0000-4000-8000-0000000ca202', 'cv-e@check.homita.example', '{"name":"CV-E"}'),
    ('00000000-0000-4000-8000-0000000ca204', 'cv-x@check.homita.example', '{"name":"CV-X"}'),
    ('00000000-0000-4000-8000-0000000ca207', 'cv-d@check.homita.example', '{"name":"CV-D"}');
insert into app_user (id, auth_uid, name, email) values
    (986001, '00000000-0000-4000-8000-0000000ca201', 'CV-A', 'cv-a@check.homita.example'),
    (986002, '00000000-0000-4000-8000-0000000ca202', 'CV-E', 'cv-e@check.homita.example'),
    (986004, '00000000-0000-4000-8000-0000000ca204', 'CV-X', 'cv-x@check.homita.example'),
    (986007, '00000000-0000-4000-8000-0000000ca207', 'CV-D', 'cv-d@check.homita.example');
set session_replication_role = default;

begin;
insert into home (id, name, status, is_personal, created_by) values
    (986001, 'CV-Hogar H', 'active', false, 986001),
    (986002, 'CV-Hogar B', 'active', false, 986004);
insert into home_membership (id, home_id, app_user_id, role) values
    (986001, 986001, 986001, 'admin'),
    (986002, 986001, 986002, 'member'),
    (986003, 986001, 986007, 'member'),
    (986004, 986002, 986004, 'admin');
update app_user set default_home_id = 986001 where id in (986001, 986002, 986007);
update app_user set default_home_id = 986002 where id = 986004;
insert into home_member (id, home_id, kind, name, color, app_user_id, status) values
    (986001, 986001, 'adult', 'CV-PA', '#111111', 986001, 'active'),
    (986002, 986001, 'adult', 'CV-PE', '#222222', 986002, 'active'),
    (986003, 986001, 'display', 'CV-Pantalla', '#333333', 986007, 'active'),
    (986004, 986002, 'adult', 'CV-PX', '#444444', 986004, 'active');
insert into home_display (id, home_id, app_user_id, home_member_id, name, linked_by) values
    (986001, 986001, 986007, 986003, 'CV-Pantalla', 986001);
commit;
select fn_seed_kind_permissions(986002, 'adult');

create temp table cv_ids (k text primary key, id bigint not null);
-- Eventos de 'Cumpleaños CV': nombre esperado (fn_calendar_title_name) y acción prevista.
create temp table cv_exp (event_id bigint primary key, name text, title text not null, action text not null);

do $$
declare v jsonb;
begin
    perform pg_temp.as_user(1);
    v := create_calendar('Cumpleaños CV', null, true, true, null, null)::jsonb;
    insert into cv_ids values ('cal1', (v->>'id')::bigint);
    v := create_calendar('Cumple duplicados CV', null, true, true, null, null)::jsonb;
    insert into cv_ids values ('cal_dup', (v->>'id')::bigint);
    v := create_calendar('CV-Birthday', null, true, true, 'birthday', null)::jsonb;
    insert into cv_ids values ('cal_bday', (v->>'id')::bigint);
    v := create_calendar('CV-Drift-Edit', null, true, true, null, null)::jsonb;
    insert into cv_ids values ('cal_edit', (v->>'id')::bigint);
    v := create_calendar('CV-Drift-Del', null, true, true, null, null)::jsonb;
    insert into cv_ids values ('cal_del', (v->>'id')::bigint);
    v := create_calendar('CV-Drift-Def', null, true, true, null, null)::jsonb;
    insert into cv_ids values ('cal_def', (v->>'id')::bigint);
    -- E con ACL viewer+can_edit sobre el calendario de conversión (authz CV5)
    insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id, can_edit)
    values ((select id from cv_ids where k = 'cal1'), 986002, 'viewer', true, true, 986001, true);
end $$;

do $$
declare
    v_cal bigint := (select id from cv_ids where k = 'cal1');
    v_dup bigint := (select id from cv_ids where k = 'cal_dup');
    v_edit bigint := (select id from cv_ids where k = 'cal_edit');
    v_del bigint := (select id from cv_ids where k = 'cal_del');
    v_def bigint := (select id from cv_ids where k = 'cal_def');
    v_ev bigint;
begin
    insert into routine (id, calendar_id, title, frequency, "interval", days, time, start_date, end_date, active, available_from)
    values (986001, v_cal, 'CV-Rutina', 'daily', 1, '[]'::jsonb, '09:30', '2026-01-01', null, false, '2026-01-01 00:00:00');

    insert into event (calendar_id, title, date_at) values (v_cal, 'Cumpleaños de Ana', '2019-03-05 10:00:00') returning id into v_ev;
    insert into cv_exp values (v_ev, 'Ana', 'Cumpleaños de Ana', 'convert');
    insert into event (calendar_id, title, date_at) values (v_cal, 'CUMPLEAÑOS DE Luis', '2020-07-10 18:30:00') returning id into v_ev;
    insert into cv_exp values (v_ev, 'Luis', 'CUMPLEAÑOS DE Luis', 'convert');
    insert into event (calendar_id, title, date_at) values (v_cal, 'cumple de María José', '2018-12-24 09:15:00') returning id into v_ev;
    insert into cv_exp values (v_ev, 'María José', 'cumple de María José', 'convert');
    insert into event (calendar_id, title, date_at) values (v_cal, 'Cumple Pepe', '2019-06-15 20:00:00') returning id into v_ev;
    insert into cv_exp values (v_ev, 'Pepe', 'Cumple Pepe', 'convert');
    insert into event (calendar_id, title, date_at) values (v_cal, 'cumpleanos Eva', '2022-09-01 12:00:00') returning id into v_ev;
    insert into cv_exp values (v_ev, 'Eva', 'cumpleanos Eva', 'convert');
    insert into event (calendar_id, title, date_at) values (v_cal, 'Cumpleaños', '2019-01-20 11:00:00') returning id into v_ev;
    insert into cv_exp values (v_ev, null, 'Cumpleaños', 'convert');
    insert into event (calendar_id, title, date_at) values (v_cal, 'Cumple de', '2019-02-10 11:00:00') returning id into v_ev;
    insert into cv_exp values (v_ev, null, 'Cumple de', 'convert');
    insert into event (calendar_id, title, date_at) values (v_cal, 'Boda de Juan', '2019-05-05 16:00:00') returning id into v_ev;
    insert into cv_exp values (v_ev, 'Boda de Juan', 'Boda de Juan', 'convert');
    insert into event (calendar_id, title, date_at) values (v_cal, 'Cumplido Paco', '2019-04-01 10:30:00') returning id into v_ev;
    insert into cv_exp values (v_ev, 'Cumplido Paco', 'Cumplido Paco', 'convert');

    insert into event (calendar_id, title, date_at, routine_id, routine_date)
        values (v_cal, 'CV-Rutina', '2030-01-02 09:30:00', 986001, '2030-01-02') returning id into v_ev;
    insert into cv_exp values (v_ev, null, 'CV-Rutina', 'routine');
    insert into event (calendar_id, title, date_at, end_date)
        values (v_cal, 'CV-Viaje', '2026-05-10 08:00:00', '2026-05-12') returning id into v_ev;
    insert into cv_exp values (v_ev, null, 'CV-Viaje', 'multi_day');
    insert into event (calendar_id, title, date_at, recurrence)
        values (v_cal, 'CV-Serie mensual', '2019-08-08 08:00:00', 'monthly') returning id into v_ev;
    insert into cv_exp values (v_ev, null, 'CV-Serie mensual', 'recurring');

    insert into event (calendar_id, title, date_at) values (v_dup, 'Cumple Ana', '2019-03-05 10:00:00') returning id into v_ev;
    insert into cv_ids values ('ev_dup_a', v_ev);
    insert into event (calendar_id, title, date_at) values (v_dup, 'Cumpleaños de Ana', '2021-03-05 10:00:00') returning id into v_ev;
    insert into cv_ids values ('ev_dup_b', v_ev);

    insert into event (calendar_id, title, date_at) values (v_edit, 'Cumple de Ed', '2019-03-05 10:00:00') returning id into v_ev;
    insert into cv_ids values ('ev_edit', v_ev);
    insert into event (calendar_id, title, date_at) values (v_del, 'Cumple de Del', '2019-03-05 10:00:00') returning id into v_ev;
    insert into cv_ids values ('ev_del', v_ev);
    insert into event (calendar_id, title, date_at) values (v_def, 'Cumple de Def', '2019-03-05 10:00:00') returning id into v_ev;
    insert into cv_ids values ('ev_def', v_ev);
end $$;

-- ── CV1: sin acceso a la copia ──
do $$
declare
    f text;
begin
    foreach f in array array['select', 'insert', 'update', 'delete', 'truncate'] loop
        if has_table_privilege('authenticated', 'public.calendar_type_conversion', f)
           or has_table_privilege('anon', 'public.calendar_type_conversion', f) then
            raise exception 'calendar_conversion CV1: % concedido sobre calendar_type_conversion', f;
        end if;
    end loop;
    if not (select relrowsecurity from pg_class where oid = 'public.calendar_type_conversion'::regclass)
       or (select count(*) from pg_policy where polrelid = 'public.calendar_type_conversion'::regclass) <> 0 then
        raise exception 'calendar_conversion CV1: RLS de calendar_type_conversion';
    end if;
    foreach f in array array['fn_calendar_fold(text)', 'fn_calendar_title_name(text)'] loop
        if has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute') then
            raise exception 'calendar_conversion CV1: % ejecutable por authenticated/anon', f;
        end if;
    end loop;
    foreach f in array array['convert_calendar_type(bigint,text,boolean)', 'revert_calendar_type_conversion(bigint)'] loop
        if not has_function_privilege('authenticated', f, 'execute')
           or has_function_privilege('anon', f, 'execute')
           or has_function_privilege('public', f, 'execute')
           or not has_function_privilege('service_role', f, 'execute') then
            raise exception 'calendar_conversion CV1: ACL de %', f;
        end if;
    end loop;
    raise notice 'ok CV1: copia sin privilegios (RLS sin policies), helpers sin EXECUTE, RPC solo authenticated/service_role';
end $$;
begin;
set local role authenticated;
do $$
begin
    begin
        perform 1 from calendar_type_conversion;
        raise exception 'calendar_conversion CV1: select permitido sobre la copia';
    exception when insufficient_privilege then null;
    end;
    raise notice 'ok CV1b: SELECT directo sobre calendar_type_conversion como authenticated falla';
end $$;
rollback;

-- ── CV2: vista previa sin escrituras ──
do $$
declare
    v jsonb;
    v_cal bigint := (select id from cv_ids where k = 'cal1');
    v_elem jsonb;
    v_n int := 0;
    v_fp_cal text := (select md5(string_agg(to_jsonb(c)::text, '|' order by c.id)) from calendar c);
    v_fp_ev text := (select md5(string_agg(to_jsonb(e)::text, '|' order by e.id)) from event e);
    v_fp_eu text := (select md5(string_agg(to_jsonb(eu)::text, '|' order by eu.event_id, eu.user_id)) from event_user eu);
    v_cop bigint := (select count(*) from calendar_type_conversion);
    r record;
begin
    perform pg_temp.as_user(1);
    -- p_dry_run ausente = vista previa
    v := convert_calendar_type(v_cal, 'birthday')::jsonb;
    if v->>'calendar_id' <> v_cal::text or v->>'type' <> 'birthday'
       or v->>'dry_run' is distinct from 'true' or v->>'conversion_id' is not null
       or (v->>'converted')::int <> 9 or (v->>'skipped')::int <> 3 then
        raise exception 'calendar_conversion CV2: cabecera %', v;
    end if;
    for r in select e.id, e.title, e.date_at, x.name, x.action
             from cv_exp x join event e on e.id = x.event_id order by e.id loop
        select y into v_elem from jsonb_array_elements(v->'events') y where (y->>'id')::bigint = r.id;
        if v_elem is null then
            raise exception 'calendar_conversion CV2: el evento % no sale en la vista previa', r.id;
        end if;
        if r.action = 'convert' then
            if v_elem->>'action' <> 'convert'
               or v_elem->>'title' <> r.title
               or v_elem->>'date_at' <> to_char(r.date_at, 'YYYY-MM-DD HH24:MI:SS')
               or v_elem->>'reason' is not null
               or v_elem->>'name' is distinct from r.name
               or v_elem->>'new_date_at' <> to_char(date_trunc('day', r.date_at), 'YYYY-MM-DD HH24:MI:SS')
               or v_elem->>'recurrence' <> 'yearly' then
                raise exception 'calendar_conversion CV2: convert % %', r.id, v_elem;
            end if;
        else
            if v_elem->>'action' <> 'skip'
               or v_elem->>'title' <> r.title
               or v_elem->>'date_at' <> to_char(r.date_at, 'YYYY-MM-DD HH24:MI:SS')
               or v_elem->>'reason' <> r.action or v_elem->>'name' is not null
               or v_elem->>'new_date_at' is not null or v_elem->>'recurrence' is not null then
                raise exception 'calendar_conversion CV2: skip % %', r.id, v_elem;
            end if;
        end if;
        v_n := v_n + 1;
    end loop;
    if v_n <> jsonb_array_length(v->'events') or v->'duplicates' <> '[]'::jsonb then
        raise exception 'calendar_conversion CV2: % eventos / duplicados %', v_n, v->'duplicates';
    end if;
    -- p_dry_run true y null también son vista previa
    if (convert_calendar_type(v_cal, 'birthday', true)::jsonb->>'dry_run') is distinct from 'true'
       or (convert_calendar_type(v_cal, 'birthday', null)::jsonb->>'dry_run') is distinct from 'true' then
        raise exception 'calendar_conversion CV2: dry_run true/null';
    end if;
    if (select md5(string_agg(to_jsonb(c)::text, '|' order by c.id)) from calendar c) <> v_fp_cal
       or (select md5(string_agg(to_jsonb(e)::text, '|' order by e.id)) from event e) <> v_fp_ev
       or (select md5(string_agg(to_jsonb(eu)::text, '|' order by eu.event_id, eu.user_id)) from event_user eu) <> v_fp_eu
       or (select count(*) from calendar_type_conversion) <> v_cop then
        raise exception 'calendar_conversion CV2: la vista previa escribió';
    end if;
    raise notice 'ok CV2: vista previa (ausente/true/null) con plan por evento y sin escrituras (md5 calendar/event/event_user y 0 copias)';
end $$;

-- ── CV12: la SELECT del informe coincide con la vista previa ──
-- (literal de scripts/supabase/precheck/precheck_0057_cumple.sql; solo cambia el email del fixture)
-- nombre = el que mostraría la vista previa: extraído del título solo en los convert.
create temp table cv12_rows as
with yo as (
    select id from app_user where email = 'cv-a@check.homita.example'
), mis_hogares as (
    select home_id from home_membership where app_user_id = (select id from yo)
)
select c.id as calendar_id, c.name as calendario, e.id as event_id, e.title, e.date_at, e.end_date,
       e.routine_id,
       case when e.routine_id is null and e.end_date is null and e.recurrence is null
            then coalesce(nullif(e.details->>'name', ''), nullif(left(btrim(case
                when substring(lower(translate(e.title,
                    'ÁÀÄÂÉÈËÊÍÌÏÎÓÒÖÔÚÙÜÛÑÇáàäâéèëêíìïîóòöôúùüûñç',
                    'AAAAEEEEIIIIOOOOUUUUNCaaaaeeeeiiiioooouuuunc')
                    ) from '^\s*(cumpleanos\s+de|cumple\s+de|cumpleanos|cumple)(\s+|\s*[:,.\-–]\s*|$)') is not null
                then substr(e.title, length(substring(lower(translate(e.title,
                    'ÁÀÄÂÉÈËÊÍÌÏÎÓÒÖÔÚÙÜÛÑÇáàäâéèëêíìïîóòöôúùüûñç',
                    'AAAAEEEEIIIIOOOOUUUUNCaaaaeeeeiiiioooouuuunc')
                    ) from '^\s*(cumpleanos\s+de|cumple\s+de|cumpleanos|cumple)(\s+|\s*[:,.\-–]\s*|$)')) + 1)
                else e.title end), 100), ''))
            else nullif(e.details->>'name', '') end as nombre,
       case when e.routine_id is not null then 'routine'
            when e.end_date is not null then 'multi_day'
            when e.recurrence is not null then 'recurring'
            else 'convert' end as accion
from calendar c
join mis_hogares h on h.home_id = c.home_id
join event e on e.calendar_id = c.id
where lower(translate(c.name,
    'ÁÀÄÂÉÈËÊÍÌÏÎÓÒÖÔÚÙÜÛÑÇáàäâéèëêíìïîóòöôúùüûñç',
    'AAAAEEEEIIIIOOOOUUUUNCaaaaeeeeiiiioooouuuunc')) like 'cumple%'
order by c.id, e.date_at, e.id;

do $$
declare
    v jsonb;
    v_cal bigint := (select id from cv_ids where k = 'cal1');
    v_dup bigint := (select id from cv_ids where k = 'cal_dup');
    v_elem jsonb;
    v_acc text;
    r record;
begin
    perform pg_temp.as_user(1);
    v := convert_calendar_type(v_cal, 'birthday')::jsonb;
    if (select count(*) from cv12_rows where calendar_id = v_cal) <> jsonb_array_length(v->'events') then
        raise exception 'calendar_conversion CV12: filas del informe % vs eventos %',
            (select count(*) from cv12_rows where calendar_id = v_cal), jsonb_array_length(v->'events');
    end if;
    for r in select * from cv12_rows where calendar_id = v_cal loop
        select y into v_elem from jsonb_array_elements(v->'events') y where (y->>'id')::bigint = r.event_id;
        if v_elem is null then
            raise exception 'calendar_conversion CV12: el evento % no sale en la vista previa', r.event_id;
        end if;
        v_acc := case when v_elem->>'action' = 'convert' then 'convert' else v_elem->>'reason' end;
        if v_elem->>'name' is distinct from r.nombre or v_acc <> r.accion then
            raise exception 'calendar_conversion CV12: evento % informe (%, %) vs RPC (%, %)',
                r.event_id, r.nombre, r.accion, v_elem->>'name', v_acc;
        end if;
    end loop;
    if (select count(*) from cv12_rows where calendar_id = v_dup) <> 2
       or exists (select 1 from cv12_rows where calendar_id = v_dup
                   and (nombre <> 'Ana' or accion <> 'convert')) then
        raise exception 'calendar_conversion CV12: filas del calendario de duplicados %',
            (select string_agg(event_id || ':' || coalesce(nombre, '-') || ':' || accion, ', ')
             from cv12_rows where calendar_id = v_dup);
    end if;
    if exists (select 1 from cv12_rows where calendar_id not in (v_cal, v_dup)) then
        raise exception 'calendar_conversion CV12: el informe lista calendarios fuera del fixture';
    end if;
    raise notice 'ok CV12: la SELECT del informe devuelve los mismos nombres y acciones que la vista previa';
end $$;

-- ── CV6: validación de p_type ──
do $$
declare
    v_cal bigint := (select id from cv_ids where k = 'cal1');
    v_bday bigint := (select id from cv_ids where k = 'cal_bday');
begin
    perform pg_temp.as_user(1);
    perform pg_temp.expect_err('CV6', format($q$select convert_calendar_type(%s, null)$q$, v_cal),
        'Invalid calendar type', 'P0001');
    perform pg_temp.expect_err('CV6', format($q$select convert_calendar_type(%s, '')$q$, v_cal),
        'Invalid calendar type', 'P0001');
    perform pg_temp.expect_err('CV6', format($q$select convert_calendar_type(%s, 'nope')$q$, v_cal),
        'Invalid calendar type', 'P0001');
    perform pg_temp.expect_err('CV6', format($q$select convert_calendar_type(%s, 'general')$q$, v_cal),
        'Invalid conversion type', 'P0001');
    perform pg_temp.expect_err('CV6', format($q$select convert_calendar_type(%s, 'birthday')$q$, v_bday),
        'Calendar type unchanged', 'P0001');
    if (select count(*) from calendar_type_conversion) <> 0 then
        raise exception 'calendar_conversion CV6: la validación escribió en la copia';
    end if;
    raise notice 'ok CV6: p_type null/''''/desconocido → Invalid calendar type; general → Invalid conversion type; igual → Calendar type unchanged';
end $$;

-- ── Aviso propio previo + snapshots byte a byte (para CV3/CV7/CV11) ──
do $$
declare
    v_cal bigint := (select id from cv_ids where k = 'cal1');
    v_ana bigint := (select event_id from cv_exp where name = 'Ana');
begin
    perform pg_temp.as_user(1);
    perform set_event_alarm(v_ana, 15, 'UTC');
end $$;

create temp table cv_snap as
select (select md5(to_jsonb(c)::text) from calendar c where c.id = (select id from cv_ids where k = 'cal1')) as cal,
       (select md5(string_agg(to_jsonb(e)::text, '|' order by e.id)) from event e
        where e.calendar_id = (select id from cv_ids where k = 'cal1')) as ev,
       (select md5(string_agg(to_jsonb(eu)::text, '|' order by eu.event_id, eu.user_id)) from event_user eu
        join event e on e.id = eu.event_id
        where e.calendar_id = (select id from cv_ids where k = 'cal1')) as eu,
       (select count(*) from event_user eu join event e on e.id = eu.event_id
        where e.calendar_id = (select id from cv_ids where k = 'cal1')) as n_eu;

-- ── CV3: aplicación ──
do $$
declare
    v jsonb;
    v_cal bigint := (select id from cv_ids where k = 'cal1');
    v_fp_skip text;
    r record;
begin
    perform pg_temp.as_user(1);
    v_fp_skip := (select md5(string_agg(to_jsonb(e)::text, '|' order by e.id))
                  from event e join cv_exp x on x.event_id = e.id where x.action <> 'convert');
    v := convert_calendar_type(v_cal, 'birthday', false)::jsonb;
    if v->>'dry_run' is distinct from 'false' or v->>'conversion_id' is null
       or (v->>'converted')::int <> 9 or (v->>'skipped')::int <> 3 then
        raise exception 'calendar_conversion CV3: cabecera %', v;
    end if;
    if v->>'conversion_id' <> (select id::text from calendar_type_conversion
                               where calendar_id = v_cal and conversion_id is null) then
        raise exception 'calendar_conversion CV3: conversion_id %', v->>'conversion_id';
    end if;
    if (select row(type, defaults)::text from calendar where id = v_cal) <> row('birthday', '{}'::jsonb)::text then
        raise exception 'calendar_conversion CV3: calendar.type/defaults';
    end if;
    for r in select e.*, x.name as xname, x.action, x.title as xtitle
             from cv_exp x join event e on e.id = x.event_id order by e.id loop
        if r.action = 'convert' then
            if r.title <> r.xtitle or r.all_day is not true or r.recurrence <> 'yearly'
               or r.date_at <> date_trunc('day', r.date_at) or r.recurrence_until is not null
               or r.end_date is not null or r.alarm is not null
               or (r.details ? 'year')
               or (r.xname is not null and r.details->>'name' <> r.xname)
               or (r.xname is null and r.details ? 'name') then
                raise exception 'calendar_conversion CV3: evento % %', r.id, row(r.title, r.all_day, r.recurrence, r.date_at, r.details)::text;
            end if;
        end if;
    end loop;
    if (select md5(string_agg(to_jsonb(e)::text, '|' order by e.id))
        from event e join cv_exp x on x.event_id = e.id where x.action <> 'convert') <> v_fp_skip then
        raise exception 'calendar_conversion CV3: los saltados cambiaron';
    end if;
    if (select count(*) from calendar_type_conversion where calendar_id = v_cal) <> 10 then
        raise exception 'calendar_conversion CV3: filas de copia %',
            (select count(*) from calendar_type_conversion where calendar_id = v_cal);
    end if;
    if not exists (select 1 from calendar_type_conversion h
                   where h.calendar_id = v_cal and h.conversion_id is null and h.event_id is null
                     and h.applied_updated_at is null and h.to_type = 'birthday'
                     and h.previous->>'type' = 'general' and h.converted_by = 986001) then
        raise exception 'calendar_conversion CV3: cabecera de la copia';
    end if;
    if exists (select 1 from calendar_type_conversion d
               where d.conversion_id is not null and d.calendar_id = v_cal
                 and (d.event_id is null or d.previous->>'all_day' <> 'false'))
       or exists (select 1 from calendar_type_conversion d join event e on e.id = d.event_id
                  where d.conversion_id is not null and d.calendar_id = v_cal
                    and d.applied_updated_at <> e.updated_at) then
        raise exception 'calendar_conversion CV3: detalles de la copia';
    end if;
    raise notice 'ok CV3: 9 convertidos y 3 saltados; name extraído sin tocar title, all_day, 00:00, yearly, sin year; copia cabecera+detalles';
end $$;

-- ── CV11: aviso propio ──
do $$
declare
    v_ana bigint := (select event_id from cv_exp where name = 'Ana');
    v_alarm int;
    v_src text;
begin
    perform pg_temp.as_user(1);
    if (select count(*) from event_user eu join event e on e.id = eu.event_id
        where e.calendar_id = (select id from cv_ids where k = 'cal1')) <> (select n_eu from cv_snap)
       or (select n_eu from cv_snap) <> 1 then
        raise exception 'calendar_conversion CV11: filas event_user';
    end if;
    select fn.alarm, fn.source into v_alarm, v_src
    from event e
    join calendar c on c.id = e.calendar_id
    join calendar_type ct on ct.code = c.type
    left join event_user eu on eu.event_id = e.id and eu.user_id = 986001
    cross join lateral fn_event_alarm_effective(e.routine_id, true, eu.alarm, eu.alarm_off, e.alarm, c.defaults, ct.defaults) fn
    where e.id = v_ana;
    if v_alarm is distinct from 15 or v_src is distinct from 'own' then
        raise exception 'calendar_conversion CV11: aviso efectivo %/% (esperado 15/own)', v_alarm, v_src;
    end if;
    raise notice 'ok CV11: aviso propio (15) sigue ''own'' tras convertir; 0 filas event_user nuevas';
end $$;

-- ── CV5: authz ──
do $$
declare
    v_cal bigint := (select id from cv_ids where k = 'cal1');
begin
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.headers', '{}', true);
    perform pg_temp.expect_err('CV5', format($q$select convert_calendar_type(%s, 'birthday')$q$, v_cal),
        'Not Allowed', '42501');
    perform pg_temp.expect_err('CV5', format($q$select revert_calendar_type_conversion(%s)$q$, v_cal),
        'Not Allowed', '42501');
    perform pg_temp.as_user(2);  -- E: ACL viewer+can_edit, sin owner
    perform pg_temp.expect_err('CV5', format($q$select convert_calendar_type(%s, 'birthday')$q$, v_cal),
        'Not Allowed', '42501');
    perform pg_temp.expect_err('CV5', format($q$select revert_calendar_type_conversion(%s)$q$, v_cal),
        'Not Allowed', '42501');
    perform pg_temp.as_user(4);  -- X: admin de B, sin ACL sobre el calendario de A
    perform pg_temp.expect_err('CV5', format($q$select convert_calendar_type(%s, 'birthday')$q$, v_cal),
        'Not Found', 'P0002');
    perform pg_temp.expect_err('CV5', format($q$select revert_calendar_type_conversion(%s)$q$, v_cal),
        'Not Found', 'P0002');
    perform pg_temp.as_user(1);
    raise notice 'ok CV5: sin sesión → Not Allowed; viewer/can_edit → 42501; otro hogar o sin ACL → Not Found (convert y revert)';
end $$;

-- ── CV4: duplicados ──
do $$
declare
    v jsonb;
    v_dup bigint := (select id from cv_ids where k = 'cal_dup');
    v_a bigint := (select id from cv_ids where k = 'ev_dup_a');
    v_b bigint := (select id from cv_ids where k = 'ev_dup_b');
begin
    perform pg_temp.as_user(1);
    v := convert_calendar_type(v_dup, 'birthday', false)::jsonb;
    if v->'duplicates' <> jsonb_build_array(
           jsonb_build_object('id', v_b, 'duplicate_of', v_a, 'name', 'Ana', 'day', '03-05')) then
        raise exception 'calendar_conversion CV4: duplicates %', v->'duplicates';
    end if;
    if (select count(*) from event where id in (v_a, v_b) and all_day and recurrence = 'yearly'
        and date_at::time = '00:00') <> 2 then
        raise exception 'calendar_conversion CV4: los duplicados no se convirtieron y conservaron';
    end if;
    if (select count(*) from calendar_type_conversion where calendar_id = v_dup) <> 3 then
        raise exception 'calendar_conversion CV4: copia del calendario de duplicados';
    end if;
    raise notice 'ok CV4: ambos «Ana» convertidos y conservados; duplicates marca el de 2021 con duplicate_of = el de 2019';
end $$;

-- ── CV7: revert byte a byte ──
do $$
declare
    v jsonb;
    v_cal bigint := (select id from cv_ids where k = 'cal1');
begin
    perform pg_temp.as_user(1);
    v := revert_calendar_type_conversion(v_cal)::jsonb;
    if v->>'calendar_id' <> v_cal::text or v->>'type' <> 'general' or (v->>'restored')::int <> 9 then
        raise exception 'calendar_conversion CV7: salida %', v;
    end if;
    if (select md5(to_jsonb(c)::text) from calendar c where c.id = v_cal) <> (select cal from cv_snap)
       or (select md5(string_agg(to_jsonb(e)::text, '|' order by e.id)) from event e
           where e.calendar_id = v_cal) <> (select ev from cv_snap)
       or (select md5(string_agg(to_jsonb(eu)::text, '|' order by eu.event_id, eu.user_id)) from event_user eu
           join event e on e.id = eu.event_id where e.calendar_id = v_cal) <> (select eu from cv_snap)
       or exists (select 1 from calendar_type_conversion where calendar_id = v_cal) then
        raise exception 'calendar_conversion CV7: el revert no dejó todo byte a byte (o quedó copia)';
    end if;
    raise notice 'ok CV7: revert deja calendar, event y event_user byte a byte y borra la copia del calendario';
end $$;

-- ── CV8: Nothing to revert y deriva (R1-01) ──
do $$
declare
    v jsonb;
    v_cal bigint := (select id from cv_ids where k = 'cal1');
    v_bday bigint := (select id from cv_ids where k = 'cal_bday');
    v_edit bigint := (select id from cv_ids where k = 'cal_edit');
    v_del bigint := (select id from cv_ids where k = 'cal_del');
    v_def bigint := (select id from cv_ids where k = 'cal_def');
    v_ev bigint;
    v_fp text;
begin
    perform pg_temp.as_user(1);
    -- sin conversión
    perform pg_temp.expect_err('CV8', format($q$select revert_calendar_type_conversion(%s)$q$, v_cal),
        'Nothing to revert', 'P0001');
    perform pg_temp.expect_err('CV8', format($q$select revert_calendar_type_conversion(%s)$q$, v_bday),
        'Nothing to revert', 'P0001');

    -- evento editado tras convertir (updated_at distinto: now() no avanza dentro de la transacción)
    perform convert_calendar_type(v_edit, 'birthday', false);
    update event set title = 'Cumple de Ed!!', updated_at = (now() at time zone 'UTC') + interval '1 minute'
    where id = (select id from cv_ids where k = 'ev_edit');
    v_fp := (select md5(to_jsonb(c)::text) from calendar c where c.id = v_edit)
        || '|' || (select md5(string_agg(to_jsonb(e)::text, '|' order by e.id))
                   from event e where e.calendar_id = v_edit);
    perform pg_temp.expect_err('CV8', format($q$select revert_calendar_type_conversion(%s)$q$, v_edit),
        'Conversion changed', 'P0001');
    if (select md5(to_jsonb(c)::text) from calendar c where c.id = v_edit)
       || '|' || (select md5(string_agg(to_jsonb(e)::text, '|' order by e.id))
                  from event e where e.calendar_id = v_edit) <> v_fp
       or (select count(*) from calendar_type_conversion where calendar_id = v_edit) <> 2 then
        raise exception 'calendar_conversion CV8: el revert fallido modificó algo (evento editado)';
    end if;

    -- evento borrado tras convertir
    perform convert_calendar_type(v_del, 'birthday', false);
    v_ev := (select id from cv_ids where k = 'ev_del');
    delete from event where id = v_ev;
    if not exists (select 1 from calendar_type_conversion
                   where calendar_id = v_del and conversion_id is not null and event_id is null) then
        raise exception 'calendar_conversion CV8: el detalle del evento borrado no quedó huérfano';
    end if;
    v_fp := (select md5(to_jsonb(c)::text) from calendar c where c.id = v_del);
    perform pg_temp.expect_err('CV8', format($q$select revert_calendar_type_conversion(%s)$q$, v_del),
        'Conversion changed', 'P0001');
    if (select md5(to_jsonb(c)::text) from calendar c where c.id = v_del) <> v_fp
       or (select type from calendar where id = v_del) <> 'birthday' then
        raise exception 'calendar_conversion CV8: el revert fallido modificó algo (evento borrado)';
    end if;

    -- defaults del calendario editados tras convertir (R1-01)
    perform convert_calendar_type(v_def, 'birthday', false);
    perform update_calendar(v_def, null, null, null, null, '{"alarm": 30}'::jsonb);
    perform pg_temp.expect_err('CV8', format($q$select revert_calendar_type_conversion(%s)$q$, v_def),
        'Conversion changed', 'P0001');
    if (select defaults from calendar where id = v_def) <> '{"alarm": 30}'::jsonb
       or (select type from calendar where id = v_def) <> 'birthday' then
        raise exception 'calendar_conversion CV8: el revert fallido pisó los defaults editados';
    end if;
    raise notice 'ok CV8: Nothing to revert sin conversión; editado/borrado/defaults (R1-01) → Conversion changed sin escribir';
end $$;

-- ── CV9: reconvertir tras revertir ──
do $$
declare
    v jsonb;
    v_cal bigint := (select id from cv_ids where k = 'cal1');
begin
    perform pg_temp.as_user(1);
    v := convert_calendar_type(v_cal, 'birthday', false)::jsonb;
    if (v->>'converted')::int <> 9 or (select type from calendar where id = v_cal) <> 'birthday' then
        raise exception 'calendar_conversion CV9: reconvertir %', v;
    end if;
    v := revert_calendar_type_conversion(v_cal)::jsonb;
    if (v->>'restored')::int <> 9 or (select type from calendar where id = v_cal) <> 'general'
       or exists (select 1 from calendar_type_conversion where calendar_id = v_cal) then
        raise exception 'calendar_conversion CV9: revert tras reconvertir %', v;
    end if;
    raise notice 'ok CV9: reconvertir tras revertir funciona (y se revierte de nuevo)';
end $$;

-- ── CV10: hogares nuevos (regresión 0056) ──
do $$
declare
    v jsonb;
    v_home bigint;
    v_cal bigint;
begin
    perform pg_temp.as_user(1);
    v := create_home('CV-Nuevo', 'Europe/Madrid')::jsonb;
    v_home := (v->>'id')::bigint;
    if not exists (select 1 from calendar c join calendar_user cu on cu.calendar_id = c.id
                   where c.home_id = v_home and c.name = 'Cumpleaños' and c.type = 'birthday'
                     and cu.user_id = 986001 and cu.role = 'owner') then
        raise exception 'calendar_conversion CV10: create_home sin «Cumpleaños» birthday del owner';
    end if;
    -- share con las cuentas actuales del hogar (D5): viewer+can_edit salvo el owner y las pantallas
    perform fn_create_default_calendars(986001, 986001);
    select id into v_cal from calendar where home_id = 986001 and name = 'Cumpleaños';
    if (select array_agg(user_id || ':' || role || ':' || can_edit order by user_id)
        from calendar_user where calendar_id = v_cal)
       is distinct from array['986001:owner:false', '986002:viewer:true'] then
        raise exception 'calendar_conversion CV10: ACL del «Cumpleaños» compartido';
    end if;
    raise notice 'ok CV10: create_home trae «Cumpleaños» birthday del owner; el compartido da viewer+can_edit a las cuentas no-pantalla y excluye a D';
end $$;

-- ── CV-clean ──
select pg_temp.clean();
do $$
begin
    if exists (select 1 from app_user where id between 986001 and 986099 or email like 'cv-%@check.homita.example')
       or exists (select 1 from home where id between 986001 and 986099 or name like 'CV-%')
       or exists (select 1 from calendar where name like 'CV-%' or token like 'cv-tok-%'
                  or home_id in (select id from home where created_by = 986001))
       or exists (select 1 from calendar_type_conversion)
       or exists (select 1 from auth.users where email like 'cv-%@check.homita.example') then
        raise exception 'calendar_conversion CV-clean: quedan filas scratch';
    end if;
    raise notice 'ok CV-clean: 0 filas scratch (copia incluida)';
end $$;

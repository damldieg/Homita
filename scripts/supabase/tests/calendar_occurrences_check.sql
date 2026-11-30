-- calendar_occurrences_check.sql — Ocurrencias de series en get_events (0056_calendario_tipos.sql).
-- Solo BD local, con 0056 aplicada:  psql -v ON_ERROR_STOP=1 -f calendar_occurrences_check.sql
-- Cada bloque DO emite 'ok OCx: …' o aborta con 'calendar_occurrences OCx: …'.
--
-- Fixture (ids 986xxx, auth_uid …0ca201–…0ca203): hogar H (986001) con O owner de C1 y C2, V viewer con
-- edición en C1 (dashboard false, widget true); hogar B (986002) con Z, que no ve nada de H.
--   S1 anual  29-feb-2020 00:00 (details.year 2000)          en C1
--   S2 mensual 31-ene-2026 10:00                               en C1 (persona P asignada)
--   S3 anual  15-jun-2025 08:00 hasta 2028-12-31              en C1
--   S4 anual  en C2 (filtro calendar_id)                       «Otra serie»
--   E1 suelto 2026-03-10 09:00 en C1
--
-- OC1  rango cerrado de un año: una fila por ocurrencia; id de la serie, date_at = ocurrencia,
--      occurrence_date y years; el evento suelto sale una vez con occurrence_date null.
-- OC2  mensual en rango cerrado: una fila por mes.
-- OC3  anual en un rango de varios años.
-- OC4  29-feb → 28-feb en años no bisiestos y 29-feb en bisiestos; years correcto.
-- OC5  mensual del día 31 → último día del mes sin acumular (31-mar tras 28-feb).
-- OC6  solo start: la primera ocurrencia ≥ start, una fila por serie.
-- OC7  solo end: la última ocurrencia ≤ end, una fila por serie.
-- OC8  sin rango: la primera con fecha ≥ hoy (incluye la de hoy), una fila por serie; ids únicos.
-- OC9  recurrence_until corta las ocurrencias (rango cerrado, solo start y solo end: tras until sale la
--      última ≤ until, también con until en el mes de end antes del día del ancla; R1-02).
-- OC10 filtros calendar_id, search, dashboard, widget y person_id sobre series; otro hogar no ve nada.
-- OC11 ASC/DESC, limit y offset sobre ocurrencias.
-- OC12 ancla protegida en update (fecha de una ocurrencia conserva el ancla; otra fecha la mueve).
-- OC13 details.year fuera de rango (R1-01): el alta en un calendario general da 'Invalid details'; con filas
--      ya guardadas (insert directo, 1e20 y -2147483648) get_events responde en todos los modos con years null.
-- OC14 tope de 500 ocurrencias por serie en rango cerrado (R1-04): truncado sin error; por debajo, igual.
-- OC-clean 0 filas scratch al terminar.

\set ON_ERROR_STOP 1
do $$
begin
    if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then
        raise exception 'calendar_occurrences_check: solo BD local (socket o loopback); servidor %', host(inet_server_addr());
    end if;
    if to_regclass('public.calendar_type') is null then
        raise exception 'calendar_occurrences_check: 0056 no está aplicada';
    end if;
end $$;

create function pg_temp.clean() returns void
language plpgsql as $$
begin
    set local session_replication_role = replica;
    delete from event_user where user_id between 986001 and 986003
       or event_id in (select id from event where calendar_id between 986001 and 986009);
    delete from event_person where event_id in (select id from event where calendar_id between 986001 and 986009);
    delete from event where calendar_id between 986001 and 986009;
    delete from calendar_user where calendar_id between 986001 and 986009;
    delete from calendar where id between 986001 and 986009;
    delete from person where home_id in (986001, 986002);
    delete from home_member where home_id in (986001, 986002);
    delete from membership_permission where home_membership_id between 986001 and 986003;
    delete from home_membership where home_id in (986001, 986002);
    delete from audit_log where home_id in (986001, 986002);
    update app_user set default_home_id = null where id between 986001 and 986003;
    delete from home where id in (986001, 986002);
    delete from app_user where id between 986001 and 986003;
    delete from auth.users where id::text like '00000000-0000-4000-8000-0000000ca2%';
end $$;

create function pg_temp.as_user(p_n int) returns void
language sql as $$
    select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000ca2' || lpad(p_n::text, 2, '0'), true),
           set_config('request.headers', '{}', true)
$$;

-- Filas de get_events como tabla (id, date_at, occurrence_date, years) en el orden devuelto.
create function pg_temp.rows(p_json json) returns text[]
language sql as $$
    select coalesce(array_agg(x->>'id' || '@' || (x->>'date_at') || '@' || coalesce(x->>'occurrence_date', '-')
                              || '@' || coalesce(x->>'years', '-') order by o), array[]::text[])
    from json_array_elements(p_json) with ordinality t(x, o)
$$;

select pg_temp.clean();

-- ── Fixture ──
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data) values
    ('00000000-0000-4000-8000-0000000ca201', 'oc-o@check.homita.example', '{"name":"OC-O"}'),
    ('00000000-0000-4000-8000-0000000ca202', 'oc-v@check.homita.example', '{"name":"OC-V"}'),
    ('00000000-0000-4000-8000-0000000ca203', 'oc-z@check.homita.example', '{"name":"OC-Z"}');
insert into app_user (id, auth_uid, name, email) values
    (986001, '00000000-0000-4000-8000-0000000ca201', 'OC-O', 'oc-o@check.homita.example'),
    (986002, '00000000-0000-4000-8000-0000000ca202', 'OC-V', 'oc-v@check.homita.example'),
    (986003, '00000000-0000-4000-8000-0000000ca203', 'OC-Z', 'oc-z@check.homita.example');
set session_replication_role = default;

begin;
insert into home (id, name, status, is_personal, created_by) values
    (986001, 'OC-Hogar H', 'active', false, 986001),
    (986002, 'OC-Hogar B', 'active', false, 986003);
insert into home_membership (id, home_id, app_user_id, role) values
    (986001, 986001, 986001, 'admin'),
    (986002, 986001, 986002, 'member'),
    (986003, 986002, 986003, 'admin');
update app_user set default_home_id = 986001 where id in (986001, 986002);
update app_user set default_home_id = 986002 where id = 986003;
insert into home_member (id, home_id, kind, name, color, app_user_id, status) values
    (986001, 986001, 'adult', 'OC-P', '#111111', 986001, 'active');
insert into person (id, user_id, home_id, home_member_id, name, color) values (986001, 986001, 986001, 986001, 'OC-P', '#111111');
insert into calendar (id, name, color, token, home_id) values
    (986001, 'OC-C1', '#111111', 'oc-tok-1', 986001),
    (986002, 'OC-C2', '#222222', 'oc-tok-2', 986001);
insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id, can_edit) values
    (986001, 986001, 'owner', true, true, 986001, false),
    (986002, 986001, 'owner', true, true, 986001, false),
    (986001, 986002, 'viewer', true, false, 986001, true);
insert into event (id, calendar_id, title, date_at, recurrence, recurrence_until, all_day, details) values
    (986001, 986001, 'OC-S1 cumple', '2020-02-29 00:00:00', 'yearly', null, true, '{"name": "Bis", "year": 2000}'),
    (986002, 986001, 'OC-S2 mensual', '2026-01-31 10:00:00', 'monthly', null, false, '{}'),
    (986003, 986001, 'OC-S3 hasta', '2025-06-15 08:00:00', 'yearly', '2028-12-31', false, '{}'),
    (986004, 986002, 'OC-S4 otra serie', '2024-07-01 12:00:00', 'yearly', null, false, '{}');
insert into event (id, calendar_id, title, date_at) values
    (986005, 986001, 'OC-E1 suelto', '2026-03-10 09:00:00');
insert into event_person (event_id, person_id) values (986002, 986001);
commit;
select fn_seed_kind_permissions(986002, 'adult');

-- ── OC1: rango cerrado de un año ──
do $$
declare
    v text[];
begin
    perform pg_temp.as_user(1);
    v := pg_temp.rows(get_events(p_start_date => '2026-01-01 00:00:00', p_end_date => '2026-12-31 23:59:59',
                                 p_timezone => 'UTC', p_calendar_id => 986001, p_search => 'OC-S1'));
    if v is distinct from array['986001@2026-02-28 00:00:00@2026-02-28@26'] then
        raise exception 'calendar_occurrences OC1: S1 %', v;
    end if;
    v := pg_temp.rows(get_events(p_start_date => '2026-03-01 00:00:00', p_end_date => '2026-03-31 23:59:59',
                                 p_timezone => 'UTC', p_calendar_id => 986001));
    if v is distinct from array['986005@2026-03-10 09:00:00@-@-', '986002@2026-03-31 10:00:00@2026-03-31@-'] then
        raise exception 'calendar_occurrences OC1: marzo %', v;
    end if;
    raise notice 'ok OC1: rango cerrado → una fila por ocurrencia (id de la serie, date_at, occurrence_date, years); suelto una vez';
end $$;

-- ── OC2 / OC5: mensual del 31 ──
do $$
declare
    v text[];
begin
    perform pg_temp.as_user(1);
    v := pg_temp.rows(get_events(p_start_date => '2026-01-01 00:00:00', p_end_date => '2026-06-30 23:59:59',
                                 p_timezone => 'UTC', p_search => 'OC-S2'));
    if v is distinct from array['986002@2026-01-31 10:00:00@2026-01-31@-', '986002@2026-02-28 10:00:00@2026-02-28@-',
                                '986002@2026-03-31 10:00:00@2026-03-31@-', '986002@2026-04-30 10:00:00@2026-04-30@-',
                                '986002@2026-05-31 10:00:00@2026-05-31@-', '986002@2026-06-30 10:00:00@2026-06-30@-'] then
        raise exception 'calendar_occurrences OC2: %', v;
    end if;
    raise notice 'ok OC2: mensual en rango cerrado → una fila por mes';
    raise notice 'ok OC5: día 31 mensual → último día del mes sin acumular (28-feb, 31-mar, 30-abr)';
end $$;

-- ── OC3 / OC4: anual varios años, 29-feb ──
do $$
declare
    v text[];
begin
    perform pg_temp.as_user(1);
    v := pg_temp.rows(get_events(p_start_date => '2027-01-01 00:00:00', p_end_date => '2029-12-31 23:59:59',
                                 p_timezone => 'UTC', p_search => 'OC-S1'));
    if v is distinct from array['986001@2027-02-28 00:00:00@2027-02-28@27', '986001@2028-02-29 00:00:00@2028-02-29@28',
                                '986001@2029-02-28 00:00:00@2029-02-28@29'] then
        raise exception 'calendar_occurrences OC3: %', v;
    end if;
    -- el ancla misma (k = 0) y un rango antes del ancla
    v := pg_temp.rows(get_events(p_start_date => '2019-01-01 00:00:00', p_end_date => '2020-12-31 23:59:59',
                                 p_timezone => 'UTC', p_search => 'OC-S1'));
    if v is distinct from array['986001@2020-02-29 00:00:00@2020-02-29@20'] then
        raise exception 'calendar_occurrences OC3: ancla %', v;
    end if;
    raise notice 'ok OC3: anual en un rango de varios años';
    raise notice 'ok OC4: 29-feb → 28-feb en años no bisiestos y 29-feb en bisiestos; years = año - details.year';
end $$;

-- ── OC6: solo start ──
do $$
declare
    v text[];
begin
    perform pg_temp.as_user(1);
    v := pg_temp.rows(get_events(p_start_date => '2026-03-01 00:00:00', p_timezone => 'UTC', p_search => 'OC-S'));
    if v is distinct from array['986002@2026-03-31 10:00:00@2026-03-31@-', '986003@2026-06-15 08:00:00@2026-06-15@-',
                                '986004@2026-07-01 12:00:00@2026-07-01@-', '986001@2027-02-28 00:00:00@2027-02-28@27'] then
        raise exception 'calendar_occurrences OC6: %', v;
    end if;
    -- start exactamente en una ocurrencia la incluye
    v := pg_temp.rows(get_events(p_start_date => '2026-02-28 10:00:00', p_timezone => 'UTC', p_search => 'OC-S2'));
    if v is distinct from array['986002@2026-02-28 10:00:00@2026-02-28@-'] then
        raise exception 'calendar_occurrences OC6: borde %', v;
    end if;
    raise notice 'ok OC6: solo start → primera ocurrencia ≥ start, una fila por serie';
end $$;

-- ── OC7: solo end ──
do $$
declare
    v text[];
begin
    perform pg_temp.as_user(1);
    v := pg_temp.rows(get_events(p_end_date => '2026-03-15 00:00:00', p_timezone => 'UTC', p_search => 'OC-S'));
    if v is distinct from array['986003@2025-06-15 08:00:00@2025-06-15@-', '986004@2025-07-01 12:00:00@2025-07-01@-',
                                '986001@2026-02-28 00:00:00@2026-02-28@26', '986002@2026-02-28 10:00:00@2026-02-28@-'] then
        raise exception 'calendar_occurrences OC7: %', v;
    end if;
    -- end antes del ancla: sin fila
    v := pg_temp.rows(get_events(p_end_date => '2026-01-30 00:00:00', p_timezone => 'UTC', p_search => 'OC-S2'));
    if cardinality(v) <> 0 then
        raise exception 'calendar_occurrences OC7: antes del ancla %', v;
    end if;
    raise notice 'ok OC7: solo end → última ocurrencia ≤ end, una fila por serie';
end $$;

-- ── OC8: sin rango ──
do $$
declare
    v json;
    v_today date := (now() at time zone 'UTC')::date;
    v_exp text;
    r record;
begin
    perform pg_temp.as_user(1);
    -- serie anual cuya ocurrencia de este año es hoy (si hoy no es 29-feb)
    if to_char(v_today, 'MM-DD') <> '02-29' then
        insert into event (id, calendar_id, title, date_at, recurrence)
        values (986006, 986002, 'OC-S6 hoy', (v_today - interval '1 year')::timestamp, 'yearly');
    end if;
    v := get_events(p_timezone => 'UTC', p_search => 'OC-S');
    if (select count(*) from json_array_elements(v)) <> (select count(distinct x->>'id') from json_array_elements(v) x) then
        raise exception 'calendar_occurrences OC8: ids repetidos';
    end if;
    for r in select e.id, e.date_at, e.recurrence, e.recurrence_until from event e
             where e.calendar_id in (986001, 986002) and e.recurrence is not null loop
        v_exp := to_char(fn_event_occurrence_of(r.date_at, r.recurrence, r.recurrence_until, v_today::timestamp, 'next'),
                         'YYYY-MM-DD HH24:MI:SS');
        if v_exp is distinct from (select x->>'date_at' from json_array_elements(v) x where (x->>'id')::bigint = r.id) then
            raise exception 'calendar_occurrences OC8: serie % → % (esperado %)', r.id,
                (select x->>'date_at' from json_array_elements(v) x where (x->>'id')::bigint = r.id), v_exp;
        end if;
    end loop;
    if to_char(v_today, 'MM-DD') <> '02-29'
       and (select x->>'occurrence_date' from json_array_elements(v) x where (x->>'id')::bigint = 986006)
           <> to_char(v_today, 'YYYY-MM-DD') then
        raise exception 'calendar_occurrences OC8: la ocurrencia de hoy no sale';
    end if;
    delete from event where id = 986006;
    raise notice 'ok OC8: sin rango → próxima ocurrencia con fecha ≥ hoy (incluida la de hoy), una fila por serie';
end $$;

-- ── OC9: recurrence_until ──
do $$
declare
    v text[];
begin
    perform pg_temp.as_user(1);
    v := pg_temp.rows(get_events(p_start_date => '2025-01-01 00:00:00', p_end_date => '2031-12-31 23:59:59',
                                 p_timezone => 'UTC', p_search => 'OC-S3'));
    if v is distinct from array['986003@2025-06-15 08:00:00@2025-06-15@-', '986003@2026-06-15 08:00:00@2026-06-15@-',
                                '986003@2027-06-15 08:00:00@2027-06-15@-', '986003@2028-06-15 08:00:00@2028-06-15@-'] then
        raise exception 'calendar_occurrences OC9: rango %', v;
    end if;
    v := pg_temp.rows(get_events(p_start_date => '2028-07-01 00:00:00', p_timezone => 'UTC', p_search => 'OC-S3'));
    if cardinality(v) <> 0 then
        raise exception 'calendar_occurrences OC9: tras until %', v;
    end if;
    -- R1-02: solo end tras until → la última ≤ until (OC-S3 termina en 2028-12-31)
    v := pg_temp.rows(get_events(p_end_date => '2031-01-01 00:00:00', p_timezone => 'UTC', p_search => 'OC-S3'));
    if v is distinct from array['986003@2028-06-15 08:00:00@2028-06-15@-'] then
        raise exception 'calendar_occurrences OC9: solo end tras until %', v;
    end if;
    -- R1-02: mensual día 15 con until el 10 de mayo; end en junio y en el propio mayo → 15 de abril
    insert into event (id, calendar_id, title, date_at, recurrence, recurrence_until)
    values (986007, 986001, 'OC-S7 mensual until', '2026-01-15 09:00:00', 'monthly', '2026-05-10');
    v := pg_temp.rows(get_events(p_end_date => '2026-06-20 00:00:00', p_timezone => 'UTC', p_search => 'OC-S7'));
    if v is distinct from array['986007@2026-04-15 09:00:00@2026-04-15@-'] then
        raise exception 'calendar_occurrences OC9: mensual until mes siguiente %', v;
    end if;
    v := pg_temp.rows(get_events(p_end_date => '2026-05-20 00:00:00', p_timezone => 'UTC', p_search => 'OC-S7'));
    if v is distinct from array['986007@2026-04-15 09:00:00@2026-04-15@-'] then
        raise exception 'calendar_occurrences OC9: mensual until mismo mes %', v;
    end if;
    v := pg_temp.rows(get_events(p_end_date => '2026-03-20 00:00:00', p_timezone => 'UTC', p_search => 'OC-S7'));
    if v is distinct from array['986007@2026-03-15 09:00:00@2026-03-15@-'] then
        raise exception 'calendar_occurrences OC9: mensual end antes de until %', v;
    end if;
    delete from event where id = 986007;
    raise notice 'ok OC9: recurrence_until corta las ocurrencias (rango cerrado, solo start y solo end tras until)';
end $$;

-- ── OC10: filtros ──
do $$
declare
    v text[];
    a constant text := '2026-01-01 00:00:00';
    b constant text := '2026-02-28 23:59:59';
begin
    perform pg_temp.as_user(1);
    v := pg_temp.rows(get_events(p_start_date => a, p_end_date => '2026-12-31 23:59:59', p_timezone => 'UTC', p_calendar_id => 986002));
    if v is distinct from array['986004@2026-07-01 12:00:00@2026-07-01@-'] then
        raise exception 'calendar_occurrences OC10: calendar_id %', v;
    end if;
    v := pg_temp.rows(get_events(p_start_date => a, p_end_date => b, p_timezone => 'UTC', p_person_id => 986001));
    if v is distinct from array['986002@2026-01-31 10:00:00@2026-01-31@-', '986002@2026-02-28 10:00:00@2026-02-28@-'] then
        raise exception 'calendar_occurrences OC10: person_id %', v;
    end if;
    perform pg_temp.as_user(2);
    v := pg_temp.rows(get_events(p_start_date => a, p_end_date => b, p_timezone => 'UTC', p_dashboard => true));
    if cardinality(v) <> 0 then
        raise exception 'calendar_occurrences OC10: dashboard true (V tiene dashboard false) %', v;
    end if;
    v := pg_temp.rows(get_events(p_start_date => a, p_end_date => b, p_timezone => 'UTC', p_widget => true, p_search => 'mensual'));
    if v is distinct from array['986002@2026-01-31 10:00:00@2026-01-31@-', '986002@2026-02-28 10:00:00@2026-02-28@-'] then
        raise exception 'calendar_occurrences OC10: widget/search %', v;
    end if;
    v := pg_temp.rows(get_events(p_start_date => a, p_end_date => b, p_timezone => 'UTC', p_routine => true));
    if cardinality(v) <> 0 then
        raise exception 'calendar_occurrences OC10: routine true %', v;
    end if;
    perform pg_temp.as_user(3);
    if json_array_length(get_events(p_timezone => 'UTC')) <> 0
       or json_array_length(get_events(p_start_date => '2000-01-01 00:00:00', p_end_date => '2040-01-01 00:00:00', p_timezone => 'UTC')) <> 0 then
        raise exception 'calendar_occurrences OC10: el otro hogar ve ocurrencias';
    end if;
    raise notice 'ok OC10: filtros calendar_id, person_id, dashboard, widget, search y routine sobre series; otro hogar no ve nada';
end $$;

-- ── OC11: orden, limit y offset ──
do $$
declare
    v text[];
begin
    perform pg_temp.as_user(1);
    v := pg_temp.rows(get_events(p_start_date => '2026-01-01 00:00:00', p_end_date => '2026-12-31 23:59:59', p_timezone => 'UTC',
                                 p_search => 'OC-S2', p_limit => 2, p_offset => 1));
    if v is distinct from array['986002@2026-02-28 10:00:00@2026-02-28@-', '986002@2026-03-31 10:00:00@2026-03-31@-'] then
        raise exception 'calendar_occurrences OC11: ASC limit/offset %', v;
    end if;
    v := pg_temp.rows(get_events(p_start_date => '2026-01-01 00:00:00', p_end_date => '2026-12-31 23:59:59', p_timezone => 'UTC',
                                 p_search => 'OC-S2', p_order_mode => 'DESC', p_limit => 2));
    if v is distinct from array['986002@2026-12-31 10:00:00@2026-12-31@-', '986002@2026-11-30 10:00:00@2026-11-30@-'] then
        raise exception 'calendar_occurrences OC11: DESC %', v;
    end if;
    -- mezcla de series y sueltos ordenada por la fecha de la fila
    v := pg_temp.rows(get_events(p_start_date => '2026-02-01 00:00:00', p_end_date => '2026-03-31 23:59:59', p_timezone => 'UTC',
                                 p_calendar_id => 986001));
    if v is distinct from array['986001@2026-02-28 00:00:00@2026-02-28@26', '986002@2026-02-28 10:00:00@2026-02-28@-',
                                '986005@2026-03-10 09:00:00@-@-', '986002@2026-03-31 10:00:00@2026-03-31@-'] then
        raise exception 'calendar_occurrences OC11: mezcla %', v;
    end if;
    raise notice 'ok OC11: ASC/DESC, limit y offset sobre ocurrencias (mezcladas con eventos sueltos)';
end $$;

-- ── OC12: ancla protegida ──
do $$
declare
    v jsonb;
begin
    perform pg_temp.as_user(1);
    -- un cliente viejo edita desde la lista: manda la fecha de la ocurrencia (31-mar); el ancla no se mueve
    v := update_event(986002, 'OC-S2 mensual editada', '2026-03-31 10:00:00', null, null, 'UTC')::jsonb;
    if v->>'date_at' <> '2026-01-31 10:00:00' or v->>'title' <> 'OC-S2 mensual editada' or v->>'recurrence' <> 'monthly' then
        raise exception 'calendar_occurrences OC12: ocurrencia movió el ancla %', v;
    end if;
    -- 30-abr también es ocurrencia (recortada) de la serie del 31
    v := update_event(986002, 'OC-S2 mensual', '2026-04-30 10:00:00', null, null, 'UTC')::jsonb;
    if v->>'date_at' <> '2026-01-31 10:00:00' then
        raise exception 'calendar_occurrences OC12: 30-abr movió el ancla %', v;
    end if;
    -- otra hora no es ocurrencia: mueve la serie
    v := update_event(986002, 'OC-S2 mensual', '2026-03-31 11:00:00', null, null, 'UTC')::jsonb;
    if v->>'date_at' <> '2026-03-31 11:00:00' then
        raise exception 'calendar_occurrences OC12: no movió con una fecha que no es ocurrencia %', v;
    end if;
    -- la serie del 31 sigue intacta desde el ancla nueva (30-abr, 31-may)
    if pg_temp.rows(get_events(p_start_date => '2026-04-01 00:00:00', p_end_date => '2026-05-31 23:59:59', p_timezone => 'UTC',
                               p_search => 'OC-S2'))
       is distinct from array['986002@2026-04-30 11:00:00@2026-04-30@-', '986002@2026-05-31 11:00:00@2026-05-31@-'] then
        raise exception 'calendar_occurrences OC12: serie tras mover';
    end if;
    -- el detalle devuelve la serie (ancla), no una ocurrencia
    if get_event_detail(986001)::jsonb->>'date_at' <> '2020-02-29 00:00:00' then
        raise exception 'calendar_occurrences OC12: detalle no es el ancla';
    end if;
    raise notice 'ok OC12: update con la fecha de una ocurrencia conserva el ancla; otra fecha la mueve; detalle = ancla';
end $$;

-- ── OC13: details.year fuera de rango (R1-01) ──
do $$
declare
    v json;
    v_y text;
    n0 bigint := (select count(*) from event);
begin
    perform pg_temp.as_user(1);
    -- alta por la API: year se valida también en calendarios general (C1 es general)
    for v_y in select unnest(array['1e20', '-2147483648', '1800', '3000', '2000.5', '"1990"', 'true']) loop
        begin
            perform create_event(986001, 'OC-Y alta', '2026-03-14 00:00:00', null, null, null, null, 'yearly', null, null,
                                 ('{"year": ' || v_y || '}')::jsonb);
            raise exception 'calendar_occurrences OC13: alta con year % no falló', v_y;
        exception when others then
            if sqlerrm <> 'Invalid details' or sqlstate <> 'P0001' then
                raise exception 'calendar_occurrences OC13: year % → % [%]', v_y, sqlerrm, sqlstate;
            end if;
        end;
    end loop;
    if (select count(*) from event) <> n0 then
        raise exception 'calendar_occurrences OC13: se crearon filas';
    end if;
    -- details libres en general siguen valiendo (year null o vacío = ausente)
    v := create_event(986001, 'OC-Y libre', '2026-03-14 00:00:00', null, null, null, null, 'yearly', null, null,
                      '{"place": "Casa", "year": null}'::jsonb);
    delete from event where id = (v::jsonb->>'id')::bigint;
    -- filas ya guardadas con year fuera de rango (insert directo): get_events responde y years = null
    insert into event (id, calendar_id, title, date_at, recurrence, details) values
        (986008, 986001, 'OC-Y grande', '2020-03-14 00:00:00', 'yearly', '{"year": 1e20}'),
        (986009, 986001, 'OC-Y negativo', '2020-03-15 00:00:00', 'yearly', '{"year": -2147483648}');
    for v in
        select get_events(p_start_date => '2026-01-01 00:00:00', p_end_date => '2027-12-31 23:59:59', p_timezone => 'UTC', p_search => 'OC-Y')
        union all select get_events(p_start_date => '2026-01-01 00:00:00', p_timezone => 'UTC', p_search => 'OC-Y')
        union all select get_events(p_end_date => '2026-12-31 00:00:00', p_timezone => 'UTC', p_search => 'OC-Y')
        union all select get_events(p_timezone => 'UTC', p_search => 'OC-Y')
    loop
        if json_array_length(v) = 0
           or exists (select 1 from json_array_elements(v) x where x->>'years' is not null) then
            raise exception 'calendar_occurrences OC13: %', v;
        end if;
    end loop;
    if json_array_length(get_events(p_start_date => '2026-01-01 00:00:00', p_end_date => '2027-12-31 23:59:59',
                                    p_timezone => 'UTC', p_search => 'OC-Y')) <> 4 then
        raise exception 'calendar_occurrences OC13: rango cerrado no da 4 filas';
    end if;
    delete from event where id in (986008, 986009);
    raise notice 'ok OC13: year fuera de rango → alta Invalid details (también en general); filas guardadas → get_events responde con years null';
end $$;

-- ── OC14: tope de 500 ocurrencias por serie (R1-04) ──
do $$
declare
    v text[];
begin
    perform pg_temp.as_user(1);
    insert into event (id, calendar_id, title, date_at, recurrence)
    values (986007, 986001, 'OC-Tope', '1990-01-01 08:00:00', 'monthly');
    v := pg_temp.rows(get_events(p_start_date => '1990-01-01 00:00:00', p_end_date => '2290-01-01 00:00:00',
                                 p_timezone => 'UTC', p_search => 'OC-Tope'));
    if cardinality(v) <> 500 or v[1] <> '986007@1990-01-01 08:00:00@1990-01-01@-'
       or v[500] <> '986007@2031-08-01 08:00:00@2031-08-01@-' then
        raise exception 'calendar_occurrences OC14: mensual % filas (% … %)', cardinality(v), v[1], v[cardinality(v)];
    end if;
    -- el tope cuenta desde start (las primeras 500 ≥ start)
    v := pg_temp.rows(get_events(p_start_date => '2100-01-15 00:00:00', p_end_date => '9999-12-31 00:00:00',
                                 p_timezone => 'UTC', p_search => 'OC-Tope', p_order_mode => 'DESC'));
    if cardinality(v) <> 500 or v[500] <> '986007@2100-02-01 08:00:00@2100-02-01@-' then
        raise exception 'calendar_occurrences OC14: desde start % filas (último %)', cardinality(v), v[cardinality(v)];
    end if;
    -- por debajo del tope, sin cambios: 10 años = 120
    v := pg_temp.rows(get_events(p_start_date => '2000-01-01 00:00:00', p_end_date => '2009-12-31 23:59:59',
                                 p_timezone => 'UTC', p_search => 'OC-Tope'));
    if cardinality(v) <> 120 then
        raise exception 'calendar_occurrences OC14: 10 años % filas', cardinality(v);
    end if;
    update event set recurrence = 'yearly' where id = 986007;
    v := pg_temp.rows(get_events(p_start_date => '0001-01-01 00:00:00', p_end_date => '9999-12-31 00:00:00',
                                 p_timezone => 'UTC', p_search => 'OC-Tope'));
    if cardinality(v) <> 500 or v[500] <> '986007@2489-01-01 08:00:00@2489-01-01@-' then
        raise exception 'calendar_occurrences OC14: anual % filas (último %)', cardinality(v), v[cardinality(v)];
    end if;
    delete from event where id = 986007;
    raise notice 'ok OC14: rango cerrado → como mucho 500 ocurrencias por serie (truncado sin error); por debajo, igual';
end $$;

-- ── OC-clean ──
select pg_temp.clean();
do $$
begin
    if exists (select 1 from app_user where id between 986001 and 986003)
       or exists (select 1 from home where id in (986001, 986002))
       or exists (select 1 from event where id between 986001 and 986009) then
        raise exception 'calendar_occurrences OC-clean: quedan filas scratch';
    end if;
    raise notice 'ok OC-clean: 0 filas scratch';
end $$;

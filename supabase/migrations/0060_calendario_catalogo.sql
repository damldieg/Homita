-- 0060_calendario_catalogo.sql — change calendario-tipos-catalogo (fase 06 de tipos de calendario).
-- Siembra 6 tipos nuevos en calendar_type (anniversary, health, school, vacation, bills, pet) con los
-- defaults y fields de la tabla «Catálogo de tipos predefinidos» del informe (docs/calendario-tipos/).
-- ADITIVO: no toca tablas, columnas, firmas ni create_event/update_event (0056/0057 intactas; D-008).
--
-- Qué añade:
--   * Semilla de 6 tipos (insert como postgres; service_role no escribe calendar_type, 0056:72-74) con
--     `label` español en cada campo y sorts 3..8 (general 1, birthday 2 siguen de 0056).
--   * fn_validate_event_details (create or replace, misma firma): cuerpo 0056 + (1) tipo de campo
--     `number` (número ≥ 0 y ≤ 1e9: importe de Pagos, coste de Vacaciones), (2) en `person`, si el
--     campo trae `"kind":"pet"`, la persona debe ser del mismo hogar y su home_member kind 'pet'
--     (Mascota), (3) salta las entradas `type='end_date'` (marcador de fin, no un detail).
--   * fn_render_event_title (create or replace, misma firma, pasa a stable security definer): además
--     de `{clave}`, el placeholder `{clave.name}`: si details->clave es un número, sustituye por el
--     name de esa persona ('' si no existe). Así Salud y Mascota pintan el nombre, no el id.
--   * Fin obligatorio por tipo: un `fields` puede llevar el marcador {"key":"end_date",
--     "type":"end_date","end_required":true|false} (SIN `required`: no es un detail obligatorio; los
--     lectores de `required` —camposRequeridos de Kito/TS, iOS— no lo ven como campo). Lo hace cumplir
--     el trigger trg_event_end_required (BEFORE INSERT OR UPDATE OF end_date, calendar_id en event)
--     con fn_event_end_required: lee el tipo del calendario y lanza '<Tipo> end_date is required'
--     (P0001) si el marcador exige fin y end_date es null. Así NO se redefinen create_event ni
--     update_event (13 y 18 args, ~150 líneas) y el rollback de esto es un drop trigger.
--   * El aviso del tipo (defaults.alarm) sigue siendo ÚNICO (D-026): Salud 60 min, Colegio 780 (día
--     antes 20:00 con ancla 9:00), Vacaciones/Pagos 10080, Aniversario/Mascota 1440.
--
-- fn_validate_calendar_defaults NO se amplía (lista cerrada): los defaults sembrados solo usan
-- recurrence, all_day, alarm y title_template.
--
-- Reversa: scripts/supabase/rollback/rollback_0060.sql (borra SOLO los 6 tipos sin calendarios; si
-- alguno está en uso, deja todo y avisa; restaura los cuerpos 0056 de las dos funciones). Se aplica
-- ANTES de rollback_0057/0056 (orden LIFO). Orden de despliegue: BD → Edge → iOS; rollback inverso
-- (iOS/Edge toleran tipos ausentes y number/end_date desconocidos). Nada en producción desde aquí.

begin;

-- ─────────────────── (a) Catálogo: 6 tipos nuevos ───────────────────

-- Iconos SF Symbols (iOS pinta el fallback `calendar` si no lo conoce); colores hex como birthday.
-- `label` español por campo (iOS lo pinta y cae a la clave); claves en inglés.
insert into calendar_type (code, name, icon, color, defaults, fields, sort) values
    ('anniversary', 'Aniversarios', 'heart', '#E5527A',
     '{"recurrence": "yearly", "all_day": true, "alarm": 1440, "title_template": "Aniversario: {what}"}',
     '[{"key": "what", "type": "text", "required": true, "max": 100, "label": "Qué"},
       {"key": "year", "type": "year", "required": false, "label": "Año de inicio"}]',
     3),
    ('health', 'Salud', 'cross.case', '#2E9E8F',
     '{"recurrence": null, "all_day": false, "alarm": 60, "title_template": "{specialty} · {patient.name}"}',
     '[{"key": "patient", "type": "person", "required": true, "label": "Paciente"},
       {"key": "place", "type": "text", "required": false, "max": 100, "label": "Lugar"},
       {"key": "specialty", "type": "text", "required": false, "max": 100, "label": "Especialidad"}]',
     4),
    ('school', 'Colegio', 'graduationcap', '#4C7BD9',
     '{"recurrence": null, "all_day": true, "alarm": 780}',
     '[{"key": "child", "type": "person", "required": true, "label": "Niño/a"},
       {"key": "end_date", "type": "end_date", "end_required": false}]',
     5),
    ('vacation', 'Vacaciones y viajes', 'airplane', '#F2994A',
     '{"recurrence": null, "all_day": true, "alarm": 10080, "title_template": "{destination}"}',
     '[{"key": "destination", "type": "text", "required": true, "max": 100, "label": "Destino"},
       {"key": "who", "type": "text", "required": false, "max": 100, "label": "Quiénes van"},
       {"key": "cost", "type": "number", "required": false, "label": "Coste"},
       {"key": "end_date", "type": "end_date", "end_required": true}]',
     6),
    ('bills', 'Pagos y vencimientos', 'creditcard', '#8E6BD1',
     '{"recurrence": "yearly", "all_day": true, "alarm": 10080, "title_template": "Vence: {what}"}',
     '[{"key": "what", "type": "text", "required": true, "max": 100, "label": "Qué vence"},
       {"key": "amount", "type": "number", "required": false, "label": "Importe"},
       {"key": "owner", "type": "person", "required": false, "label": "Quién se encarga"}]',
     7),
    ('pet', 'Mascota', 'pawprint', '#A9743F',
     '{"recurrence": "yearly", "all_day": true, "alarm": 1440, "title_template": "{what} · {pet.name}"}',
     '[{"key": "what", "type": "text", "required": true, "max": 100, "label": "Qué"},
       {"key": "pet", "type": "person", "required": true, "kind": "pet", "label": "Mascota"}]',
     8)
on conflict (code) do nothing;

-- ─────────────────── (b) Validación de details ───────────────────

-- Cuerpo de 0056 (misma firma) + tres ramas 0060: number, kind 'pet' en person y salto del marcador
-- end_date. Obligatorios → '<Tipo> <clave> is required'; text 1..max; year 1900..año actual; person =
-- persona del MISMO hogar (y mascota si el campo trae kind 'pet'); number ≥ 0 y ≤ 1e9.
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
        -- 0060: el marcador {"type":"end_date"} NO es un detail: el fin va en la columna end_date y lo
        -- exige trg_event_end_required; nunca se valida (ni se exige) como clave de details.
        if v_field ->> 'type' = 'end_date' then
            continue;
        end if;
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
        elsif v_field ->> 'type' = 'number' then
            -- 0060: número (json finito) ≥ 0 y ≤ 1e9 (importe de Pagos, coste de Vacaciones)
            if jsonb_typeof(v_val) <> 'number' then
                raise exception 'Invalid details' using errcode = 'P0001';
            end if;
            v_num := (v_val #>> '{}')::numeric;
            if v_num < 0 or v_num > 1e9 then
                raise exception 'Invalid details' using errcode = 'P0001';
            end if;
        elsif v_field ->> 'type' = 'person' then
            if jsonb_typeof(v_val) <> 'number' then
                raise exception 'Invalid person' using errcode = 'P0001';
            end if;
            v_num := (v_val #>> '{}')::numeric;
            -- 0060: con "kind":"pet" la persona debe ser además mascota del hogar
            -- (person.home_member_id → home_member.kind = 'pet'; 0012:52,61).
            if v_num <> trunc(v_num) or v_num < 1 or v_num > 9223372036854775807
               or not exists (select 1 from person p where p.id = v_num::bigint and p.home_id = p_home_id
                              and ((v_field ->> 'kind') is distinct from 'pet'
                                   or exists (select 1 from home_member m
                                              where m.id = p.home_member_id and m.kind = 'pet'))) then
                raise exception 'Invalid person' using errcode = 'P0001';
            end if;
        end if;
    end loop;
end $$;

-- ─────────────────── (c) Título con nombre de persona ───────────────────

-- Cuerpo de 0056 + placeholder 0060 `{clave.name}`: si details->clave es un número, sustituye por el
-- name de esa persona ('' si no existe o no es número). Pasa a stable security definer porque lee
-- person (seguro: create_event valida antes que la persona es del mismo hogar; sin EXECUTE para
-- authenticated/anon, como el resto de helpers). `{clave}` sigue igual; vacío → null.
create or replace function fn_render_event_title(p_template text, p_details jsonb) returns text
language plpgsql stable security definer set search_path = public as $$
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
    -- 0060: {clave.name} → person.name del id en details.clave (clave ≠ 'name': no choca con el
    -- {name} de birthday).
    for v_key in select distinct m[1] from regexp_matches(p_template, '\{([A-Za-z0-9_]+)\.name\}', 'g') m loop
        v_out := replace(v_out, '{' || v_key || '.name}',
            coalesce(case when jsonb_typeof(p_details -> v_key) = 'number'
                          then (select p.name from person p where p.id = (p_details ->> v_key)::bigint)
                     end, ''));
    end loop;
    return nullif(btrim(v_out), '');
end $$;

-- ─────────────────── (d) Fin obligatorio por tipo ───────────────────

-- Lee el marcador end_date (end_required) del tipo del calendario del evento nuevo: si el tipo exige
-- fin y NEW.end_date es null → '<Tipo> end_date is required' (P0001). Sin marcador o sin 0060: no-op.
create or replace function fn_event_end_required() returns trigger
language plpgsql stable security definer set search_path = public as $$
declare
    v_type text;
    v_req boolean;
begin
    select c.type, f.value ->> 'end_required' into v_type, v_req
    from calendar c
    join calendar_type ct on ct.code = c.type
    cross join lateral jsonb_array_elements(ct.fields) f(value)
    where c.id = new.calendar_id and f.value ->> 'type' = 'end_date';
    if coalesce(v_req, false) and new.end_date is null then
        raise exception '% end_date is required', initcap(v_type) using errcode = 'P0001';
    end if;
    return new;
end $$;

-- Solo dispara cuando el fin o el calendario cambian (update_event siempre escribe end_date en el
-- SET; mover un evento a un calendario vacation también se comprueba). Coste: un join por PK.
create trigger trg_event_end_required before insert or update of end_date, calendar_id on event
    for each row execute function fn_event_end_required();

-- ACL como el resto de helpers internos de 0056 (sin EXECUTE para public/anon/authenticated).
revoke execute on function fn_validate_event_details(text, bigint, jsonb),
    fn_render_event_title(text, jsonb), fn_event_end_required() from public, anon, authenticated;

commit;

notify pgrst, 'reload schema';

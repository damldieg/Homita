// event (Event*.php). GET /event materializa con service_role (como PHP escribe durante la
// lectura); los writes materializan dentro de la RPC (fn_materialize_my_routines, sin service_role).
import {
    filterBool, getInput, inputDateHour, inputInt, inputString, inputTimezone, contractEmpty, contractInput,
    contractInt, contractStr, contractTimestamp,
} from "../_shared/contract.ts";
import {
    errCalendarIdRequired, errEventAlarmIdRequired, errEventIdRequired, errEventTextOnly,
    errEventUpdateRequired, errInvalidTimezone, errNotFound500, rpcError, rpcPass,
} from "../_shared/errors.ts";
import { appUserRow, materializeRoutines, rpc } from "../_shared/supabase.ts";
import {
    alarmOffOf, allDayOf, detailsOf, eventAlarmOf, notesOf, personIdsOf, recurrenceOf, recurrenceUntilOf,
    validateAlarm, validateEventEndDate,
} from "../_shared/validate.ts";

// getFilterString de ModelAbstract: truthy → trim(strval); vacío/'0' → sin filtro
const filterString = (input: Record<string, unknown>, key: string): string | null => {
    const v = getInput(input, key);
    return v ? contractStr(String(v)) : null;
};

// getFilterBool: sin key (o null) → null; resto filter_var ?? null
const filterBoolOrNull = (input: Record<string, unknown>, key: string): boolean | null => {
    const v = getInput(input, key);
    return v === null ? null : filterBool(v);
};

const materialize = async (uid: string, token: string, tz: string): Promise<Response | null> => {
    const me = await appUserRow(uid, token);
    if (me === null) return errNotFound500();
    const mat = await materializeRoutines(me.id, tz);
    if (!mat.ok) return rpcError(await mat.json().catch(() => null));
    return null;
};

// GET /event (EventIndex.php → Event::findWithFilters): filtros del contrato. `q` se ignora como
// en PHP (solo existe `search`, Event.php:96) — T3.
export const handleEvent = async (req: Request, token: string, uid: string): Promise<Response> => {
    const input = await contractInput(req);
    const tz = inputTimezone(input);
    if (tz === "INVALID") return errInvalidTimezone();
    const fail = await materialize(uid, token, tz);
    if (fail) return fail;

    const res = await rpc("get_events", {
        p_start_date: contractTimestamp(filterString(input, "start_date")),
        p_end_date: contractTimestamp(filterString(input, "end_date")),
        p_routine: filterBoolOrNull(input, "routine"),
        p_timezone: tz,
        p_dashboard: filterBoolOrNull(input, "dashboard"),
        p_calendar_id: contractInt(filterString(input, "calendar_id")),
        p_person_id: contractInt(filterString(input, "person_id")),
        p_search: filterString(input, "search"),
        p_limit: contractInt(filterString(input, "limit")),
        p_offset: contractInt(filterString(input, "offset")),
        p_order_mode: contractStr(filterString(input, "order_mode"))?.toUpperCase() ?? "ASC",
        p_widget: filterBoolOrNull(input, "widget"),
    }, token);
    if (!res.ok) return rpcError(await res.json().catch(() => null));
    return new Response(await res.text(), { headers: { "Content-Type": "application/json" } });
};

// GET /event/detail (EventDetail.php): tz → materializa → id → Event::findByIdAndUser
export const handleEventDetail = async (req: Request, token: string, uid: string): Promise<Response> => {
    const input = await contractInput(req);
    const tz = inputTimezone(input);
    if (tz === "INVALID") return errInvalidTimezone();
    const fail = await materialize(uid, token, tz);
    if (fail) return fail;
    const id = inputInt(input, "id");
    if (contractEmpty(id)) return errEventIdRequired();
    return rpcPass(await rpc("get_event_detail", { p_id: id }, token));
};

// POST /event/create (EventCreate.php): alarm → person_ids → calendar_id → title/date_at → M. T14:
// el camino `text` (Gemini) está diferido → 400 con el mensaje PHP (desviación documentada).
export const handleEventCreate = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const calendarId = inputInt(input, "calendar_id");
    const text = inputString(input, "text");
    const title = inputString(input, "title");
    const dateAt = inputDateHour(input, "date_at");
    // Routine::validateAlarm ANTES de person_ids y del resto de checks (EventCreate.php:20-22):
    // alarm negativo → 400 `Alarm must be nonnegative minutes or null` con precedencia PHP.
    const alarm = validateAlarm(inputInt(input, "alarm"));
    if (alarm instanceof Response) return alarm;
    const personIds = await personIdsOf(input, token);
    if (personIds instanceof Response) return personIds;

    if (contractEmpty(calendarId)) return errCalendarIdRequired();
    if ("details" in input) {
        // 0056: con `details` el título es opcional (plantilla del tipo, la resuelve la RPC); date_at no.
        if (dateAt === null) return errEventTextOnly();
    } else {
        if (contractEmpty(text) && (contractEmpty(title) || contractEmpty(dateAt))) return errEventTextOnly();
        // PHP: $title && $dateAt → manual; si no → Gemini (diferido, Q2)
        if (contractEmpty(title) || dateAt === null) return errEventTextOnly();
    }
    // end_date opcional (0030): tras los checks PHP de alarm/person_ids/title/date_at
    const endDate = validateEventEndDate(input, dateAt);
    if ("err" in endDate) return endDate.err;
    const extra = eventExtraArgs(input, dateAt, alarm, false);
    if (extra instanceof Response) return extra;

    return rpcPass(await rpc("create_event", {
        p_calendar_id: calendarId,
        p_title: contractEmpty(title) ? null : title,
        p_date_at: dateAt,
        p_alarm: alarm,
        p_person_ids: personIds,
        p_end_date: endDate.value,
        ...extra,
    }, token));
};

// 0056 (calendario-tipos-base): parámetros de las claves nuevas de event/create y event/update. Solo se
// añaden si la clave viene en el body (sin ellas, el body de la RPC es el de siempre). En update, las que
// distinguen borrar de conservar van con su p_*_set.
const eventExtraArgs = (
    input: Record<string, unknown>,
    dateAt: string | null,
    alarm: number | null,
    update: boolean,
): Record<string, unknown> | Response => {
    const out: Record<string, unknown> = {};
    const allDay = allDayOf(input);
    if (allDay instanceof Response) return allDay;
    if (allDay !== undefined) out.p_all_day = allDay;
    const recurrence = recurrenceOf(input);
    if (recurrence instanceof Response) return recurrence;
    if (recurrence !== undefined) out.p_recurrence = recurrence;
    const until = recurrenceUntilOf(input, dateAt);
    if (until instanceof Response) return until;
    if (until.present) {
        out.p_recurrence_until = until.value;
        if (update) out.p_recurrence_until_set = true;
    }
    const notes = notesOf(input);
    if (notes instanceof Response) return notes;
    if (notes.present) {
        out.p_notes = notes.value;
        if (update) out.p_notes_set = true;
    }
    const details = detailsOf(input);
    if (details instanceof Response) return details;
    if (details !== undefined) out.p_details = details;
    const eventAlarm = eventAlarmOf(input);
    if (eventAlarm instanceof Response) return eventAlarm;
    if (eventAlarm.present) {
        out.p_event_alarm = eventAlarm.value;
        if (update) out.p_event_alarm_set = true;
    }
    const alarmOff = alarmOffOf(input, alarm);
    if (alarmOff instanceof Response) return alarmOff;
    if (alarmOff !== undefined) out.p_alarm_off = alarmOff;
    return out;
};

// PATCH /event/update (EventUpdate.php): person_ids → id/title/date_at → M → exception si sesión
export const handleEventUpdate = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const tz = inputTimezone(input);
    if (tz === "INVALID") return errInvalidTimezone();
    const id = inputInt(input, "id");
    const title = inputString(input, "title");
    const dateAt = inputDateHour(input, "date_at");
    // Routine::validateAlarm ANTES de person_ids (EventUpdate.php:19-21): alarm negativo → 400
    const alarm = validateAlarm(inputInt(input, "alarm"));
    if (alarm instanceof Response) return alarm;
    const personIds = await personIdsOf(input, token);
    if (personIds instanceof Response) return personIds;

    if (contractEmpty(id) || contractEmpty(title) || contractEmpty(dateAt)) return errEventUpdateRequired();
    // end_date (0030): clave presente (también null/'') = fijar o borrar; ausente = conservar
    const endDate = validateEventEndDate(input, dateAt);
    if ("err" in endDate) return endDate.err;
    const extra = eventExtraArgs(input, dateAt, alarm, true);
    if (extra instanceof Response) return extra;
    return rpcPass(await rpc("update_event", {
        p_id: id, p_title: title, p_date_at: dateAt, p_alarm: alarm,
        p_person_ids: personIds, p_timezone: tz,
        p_end_date: endDate.value, p_end_date_set: endDate.present,
        ...extra,
    }, token));
};

// DELETE /event/delete (EventDelete.php): id → M → exception cancelled si sesión
export const handleEventDelete = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const tz = inputTimezone(input);
    if (tz === "INVALID") return errInvalidTimezone();
    const id = inputInt(input, "id");
    if (contractEmpty(id)) return errEventIdRequired();
    return rpcPass(await rpc("delete_event", { p_id: id, p_timezone: tz }, token));
};

// PATCH /event/alarm (EventAlarm.php): event_id → M → EventUser::apply (rutina: routine_event_alarm
// + event_user; manual: null borra, si no upsert). La validación de `alarm` NO se hace aquí: en PHP
// la hace EventUser::apply:18 DESPUÉS del lookup M (EventAlarm.php:22-24) — vive en
// fn_apply_event_alarm (0006) para conservar la precedencia (M 500 antes que alarm 400).
export const handleEventAlarm = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const tz = inputTimezone(input);
    if (tz === "INVALID") return errInvalidTimezone();
    const eventId = inputInt(input, "event_id");
    const alarm = inputInt(input, "alarm");
    if (contractEmpty(eventId)) return errEventAlarmIdRequired();
    // 0056: alarm_off = «sin aviso» propio (alarm null sigue borrando la fila: vuelve a heredar)
    const alarmOff = alarmOffOf(input, alarm);
    if (alarmOff instanceof Response) return alarmOff;
    return rpcPass(await rpc("set_event_alarm", {
        p_event_id: eventId, p_alarm: alarm, p_timezone: tz,
        ...(alarmOff === undefined ? {} : { p_alarm_off: alarmOff }),
    }, token));
};

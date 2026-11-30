// Tests de la Edge del change calendario-tipos-base (0056): validaciones puras de las claves nuevas
// (_shared/validate.ts) y mapeo de calendar/create, calendar/update, calendar/detail y GET /calendar/type.
// Sin BD ni red: fetch se sustituye por un stub. La semántica en BD la cubren calendar_types_check.sql,
// calendar_occurrences_check.sql y calendar_alarm_check.sql; aquí se fija que sin claves nuevas el body de
// la RPC es IDÉNTICO al de antes de 0056 y que las claves nuevas se validan y mapean.
import { assert, assertEquals } from "jsr:@std/assert@1";

Deno.env.set("SUPABASE_URL", "http://stub.local");
Deno.env.set("SUPABASE_ANON_KEY", "anon");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");

const {
    alarmOffOf, allDayOf, calendarDefaultsOf, calendarTypeOf, detailsOf, eventAlarmOf, notesOf, recurrenceOf,
    recurrenceUntilOf, shareOf,
} = await import("../_shared/validate.ts");
const { handleCalendarCreate, handleCalendarDetail, handleCalendarTypes, handleCalendarUpdate } = await import(
    "../usecases/calendars.ts"
);
const { rpcError } = await import("../_shared/errors.ts");

const errOf = async (r: unknown): Promise<{ status: number; error: string }> => {
    assert(r instanceof Response, `esperaba Response, llegó ${JSON.stringify(r)}`);
    return { status: r.status, error: (await r.json()).error };
};
const bad = (error: string) => ({ status: 400, error });

// ── validaciones puras ──

Deno.test("allDayOf: ausente/null → undefined; bool y 0/1; el resto 400", async () => {
    assertEquals(allDayOf({}), undefined);
    assertEquals(allDayOf({ all_day: null }), undefined);
    assertEquals(allDayOf({ all_day: true }), true);
    assertEquals(allDayOf({ all_day: false }), false);
    assertEquals(allDayOf({ all_day: 1 }), true);
    assertEquals(allDayOf({ all_day: 0 }), false);
    for (const v of ["true", 2, {}, []]) assertEquals(await errOf(allDayOf({ all_day: v })), bad("Invalid all_day"));
});

Deno.test("recurrenceOf: yearly|monthly; null/'' → ''; ausente → undefined; el resto 400", async () => {
    assertEquals(recurrenceOf({}), undefined);
    assertEquals(recurrenceOf({ recurrence: null }), "");
    assertEquals(recurrenceOf({ recurrence: "" }), "");
    assertEquals(recurrenceOf({ recurrence: "yearly" }), "yearly");
    assertEquals(recurrenceOf({ recurrence: "monthly" }), "monthly");
    for (const v of ["weekly", "YEARLY", 1, true]) {
        assertEquals(await errOf(recurrenceOf({ recurrence: v })), bad("Invalid recurrence"));
    }
});

Deno.test("recurrenceUntilOf: presente/valor, ida y vuelta y rango", async () => {
    const start = "2026-03-14 00:00:00";
    assertEquals(recurrenceUntilOf({}, start), { present: false, value: null });
    assertEquals(recurrenceUntilOf({ recurrence_until: null }, start), { present: true, value: null });
    assertEquals(recurrenceUntilOf({ recurrence_until: "" }, start), { present: true, value: null });
    assertEquals(recurrenceUntilOf({ recurrence_until: "2030-03-14" }, start), { present: true, value: "2030-03-14" });
    assertEquals(recurrenceUntilOf({ recurrence_until: "2026-03-14" }, start), { present: true, value: "2026-03-14" });
    for (const v of ["2030-02-30", "2030-3-1", "14/03/2030", 2030, true]) {
        assertEquals(await errOf(recurrenceUntilOf({ recurrence_until: v }, start)), bad("Invalid recurrence until"));
    }
    assertEquals(await errOf(recurrenceUntilOf({ recurrence_until: "2026-03-13" }, start)),
        bad("Recurrence until cannot be before start date"));
});

Deno.test("notesOf: ≤ 2000, null/'' → null, presente/ausente", async () => {
    assertEquals(notesOf({}), { present: false, value: null });
    assertEquals(notesOf({ notes: null }), { present: true, value: null });
    assertEquals(notesOf({ notes: "" }), { present: true, value: null });
    assertEquals(notesOf({ notes: "n".repeat(2000) }), { present: true, value: "n".repeat(2000) });
    assertEquals(await errOf(notesOf({ notes: "n".repeat(2001) })), bad("Invalid notes"));
    assertEquals(await errOf(notesOf({ notes: 5 })), bad("Invalid notes"));
});

Deno.test("detailsOf: objeto ≤ 4096 bytes; null → {}; array, escalar o grande → 400", async () => {
    assertEquals(detailsOf({}), undefined);
    assertEquals(detailsOf({ details: null }), {});
    assertEquals(detailsOf({ details: { name: "Ana", year: 1990 } }), { name: "Ana", year: 1990 });
    for (const v of [[], "x", 3, true, { x: "y".repeat(4100) }]) {
        assertEquals(await errOf(detailsOf({ details: v })), bad("Invalid details"));
    }
});

Deno.test("eventAlarmOf: int ≥ 0 o null, presente/ausente", async () => {
    assertEquals(eventAlarmOf({}), { present: false, value: null });
    assertEquals(eventAlarmOf({ event_alarm: null }), { present: true, value: null });
    assertEquals(eventAlarmOf({ event_alarm: 0 }), { present: true, value: 0 });
    assertEquals(eventAlarmOf({ event_alarm: 1440 }), { present: true, value: 1440 });
    for (const v of [-1, 1.5, "10", true]) {
        assertEquals(await errOf(eventAlarmOf({ event_alarm: v })), bad("Alarm must be nonnegative minutes or null"));
    }
});

Deno.test("alarmOffOf: bool o 0/1; con alarm no nulo → 400", async () => {
    assertEquals(alarmOffOf({}, null), undefined);
    assertEquals(alarmOffOf({ alarm_off: null }, 10), undefined);
    assertEquals(alarmOffOf({ alarm_off: true }, null), true);
    assertEquals(alarmOffOf({ alarm_off: false }, 10), false);
    assertEquals(alarmOffOf({ alarm_off: 1 }, null), true);
    assertEquals(await errOf(alarmOffOf({ alarm_off: "yes" }, null)), bad("Invalid alarm_off"));
    assertEquals(await errOf(alarmOffOf({ alarm_off: true }, 10)), bad("Alarm must be null when alarm_off is true"));
});

Deno.test("calendarTypeOf, shareOf y calendarDefaultsOf", async () => {
    assertEquals(calendarTypeOf({}), undefined);
    assertEquals(calendarTypeOf({ type: null }), undefined);
    assertEquals(calendarTypeOf({ type: "birthday" }), "birthday");
    for (const v of ["", "  ", "x".repeat(33), 3]) {
        assertEquals(await errOf(calendarTypeOf({ type: v })), bad("Invalid calendar type"));
    }
    assertEquals(shareOf({}), undefined);
    assertEquals(shareOf({ share: null }), undefined);
    assertEquals(shareOf({ share: "" }), undefined);
    assertEquals(shareOf({ share: "home" }), "home");
    for (const v of ["all", "HOME", true]) assertEquals(await errOf(shareOf({ share: v })), bad("Invalid share"));
    assertEquals(calendarDefaultsOf({}), undefined);
    assertEquals(calendarDefaultsOf({ defaults: { alarm: 10 } }), { alarm: 10 });
    for (const v of [null, [], "x", 1]) {
        assertEquals(await errOf(calendarDefaultsOf({ defaults: v })), bad("Invalid defaults"));
    }
});

Deno.test("RPC_STATUS: los mensajes nuevos de la RPC son 400", async () => {
    for (const m of ["Invalid calendar type", "Invalid share", "Invalid defaults", "Invalid details",
        "Birthday name is required", "Invalid recurrence", "Invalid recurrence until",
        "Recurrence until cannot be before start date", "Recurring events cannot have an end date",
        "Routine events cannot have a recurrence", "Invalid notes", "Alarm must be null when alarm_off is true"]) {
        const r = rpcError({ message: m });
        assertEquals({ status: r.status, error: (await r.json()).error }, bad(m));
    }
});

// ── handlers con fetch falso ──

type Call = { url: string; body: Record<string, unknown> | null };

const jsonRes = (status: number, body: unknown): Response =>
    new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const withFetch = async (
    handler: (url: string, body: unknown) => Response,
    fn: (calls: Call[]) => Promise<void>,
): Promise<void> => {
    const original = globalThis.fetch;
    const calls: Call[] = [];
    globalThis.fetch = ((input: string | URL | Request, init?: RequestInit) => {
        const url = String(input instanceof Request ? input.url : input);
        const body = init?.body ? JSON.parse(String(init.body)) : null;
        calls.push({ url, body });
        return Promise.resolve(handler(url, body));
    }) as typeof fetch;
    try {
        await fn(calls);
    } finally {
        globalThis.fetch = original;
    }
};

const req = (method: string, path: string, body?: unknown): Request =>
    new Request(`http://x${path}`, {
        method, headers: { "Content-Type": "application/json" },
        body: body === undefined ? undefined : JSON.stringify(body),
    });

const okCal = () => jsonRes(200, { id: 7, name: "Casa", color: "#111111", type: "general", defaults: {} });

Deno.test("POST /calendar/create sin claves nuevas: body idéntico al de antes de 0056", async () => {
    await withFetch(() => okCal(), async (calls) => {
        const res = await handleCalendarCreate(req("POST", "/calendar/create", { name: "Casa", color: "#111111" }), "jwt");
        assertEquals(res.status, 201);
        assertEquals(calls.length, 1);
        assertEquals(calls[0].body, { p_name: "Casa", p_color: "#111111", p_widget: true, p_dashboard: true });
    });
});

Deno.test("POST /calendar/create sin type ni color: quirk 500 de PHP intacto y sin RPC", async () => {
    await withFetch(() => okCal(), async (calls) => {
        const res = await handleCalendarCreate(req("POST", "/calendar/create", { name: "Casa" }), "jwt");
        assertEquals(res.status, 500);
        assert(((await res.json()).error as string).startsWith("App\\Models\\Calendar::create(): Argument #2"));
        assertEquals(calls.length, 0);
    });
});

Deno.test("POST /calendar/create con type y share: p_type/p_share; color ausente sin quirk", async () => {
    await withFetch(() => okCal(), async (calls) => {
        const res = await handleCalendarCreate(
            req("POST", "/calendar/create", { name: "Cumpleaños", type: "birthday", share: "home" }), "jwt");
        assertEquals(res.status, 201);
        assertEquals(calls[0].body, {
            p_name: "Cumpleaños", p_color: null, p_widget: true, p_dashboard: true, p_type: "birthday", p_share: "home",
        });
    });
});

Deno.test("POST /calendar/create con type/share inválidos: 400 sin RPC", async () => {
    await withFetch(() => okCal(), async (calls) => {
        assertEquals(await errOf(await handleCalendarCreate(req("POST", "/calendar/create", { name: "X", type: "" }), "jwt")),
            bad("Invalid calendar type"));
        assertEquals(await errOf(await handleCalendarCreate(req("POST", "/calendar/create", { name: "X", color: "#111111", share: "all" }), "jwt")),
            bad("Invalid share"));
        assertEquals(calls.length, 0);
    });
});

Deno.test("PATCH /calendar/update sin defaults: body idéntico y 400 de PHP si falta name/color", async () => {
    await withFetch(() => okCal(), async (calls) => {
        await handleCalendarUpdate(req("PATCH", "/calendar/update", { id: 7, name: "Casa", color: "#111111", widget: false }), "jwt");
        assertEquals(calls[0].body, { p_id: 7, p_name: "Casa", p_color: "#111111", p_widget: false, p_dashboard: true });
        const res = await handleCalendarUpdate(req("PATCH", "/calendar/update", { id: 7, name: "Casa" }), "jwt");
        assertEquals(await errOf(res), bad("Calendar ID, name and color are required"));
        assertEquals(calls.length, 1);
    });
});

Deno.test("PATCH /calendar/update con defaults: solo id obligatorio; ausentes → null", async () => {
    await withFetch(() => okCal(), async (calls) => {
        await handleCalendarUpdate(req("PATCH", "/calendar/update", { id: 7, defaults: { alarm: 30 } }), "jwt");
        assertEquals(calls[0].body, {
            p_id: 7, p_name: null, p_color: null, p_widget: null, p_dashboard: null, p_defaults: { alarm: 30 },
        });
        assertEquals(await errOf(await handleCalendarUpdate(req("PATCH", "/calendar/update", { defaults: {} }), "jwt")),
            bad("Calendar ID is required"));
        assertEquals(await errOf(await handleCalendarUpdate(req("PATCH", "/calendar/update", { id: 7, defaults: [] }), "jwt")),
            bad("Invalid defaults"));
        assertEquals(calls.length, 1);
    });
});

Deno.test("GET /calendar/detail lee type y defaults; GET /calendar/type ordena por sort", async () => {
    await withFetch((url) => url.includes("/calendar_type") ? jsonRes(200, [{ code: "general" }, { code: "birthday" }])
        : jsonRes(200, [{ id: 7, created_at: "2026-01-01T00:00:00", updated_at: "2026-01-01T00:00:00", type: "general", defaults: {} }]),
    async (calls) => {
        const res = await handleCalendarDetail(req("GET", "/calendar/detail?id=7"), "jwt");
        assertEquals(res.status, 200);
        assert(calls[0].url.includes("select=id,name,color,token,created_at,updated_at,home_id,type,defaults&"));
        const types = await handleCalendarTypes(req("GET", "/calendar/type"), "jwt");
        assertEquals(await types.json(), [{ code: "general" }, { code: "birthday" }]);
        assert(calls[1].url.endsWith("/rest/v1/calendar_type?select=code,name,icon,color,defaults,fields,sort&order=sort.asc"));
    });
});

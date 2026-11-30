// Tests de la Edge del change calendario-tipos-base (0056) en event/create, event/update y event/alarm.
// Sin BD ni red: fetch se sustituye por un stub. Fija que sin claves nuevas el body de la RPC es IDÉNTICO
// al de antes de 0056 (snapshot de claves), el título opcional solo con `details`, las precedencias PHP
// (alarm negativo antes que person_ids) y los 400 locales sin llamar a la RPC.
import { assertEquals } from "jsr:@std/assert@1";

Deno.env.set("SUPABASE_URL", "http://stub.local");
Deno.env.set("SUPABASE_ANON_KEY", "anon");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");

const { handleEventAlarm, handleEventCreate, handleEventUpdate } = await import("../usecases/events.ts");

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

const req = (method: string, path: string, body: unknown): Request =>
    new Request(`http://x${path}`, { method, headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });

const okEvent = () => jsonRes(200, { id: 9, title: "Cena", date_at: "2026-05-05 21:00:00" });
const rpcBody = (calls: Call[], rpc: string) => calls.find((x) => x.url.endsWith(`/rpc/${rpc}`))?.body ?? null;
const errOf = async (r: Response) => ({ status: r.status, error: (await r.json()).error });
const bad = (error: string) => ({ status: 400, error });

const CREATE_KEYS = ["p_alarm", "p_calendar_id", "p_date_at", "p_end_date", "p_person_ids", "p_title"];
const UPDATE_KEYS = ["p_alarm", "p_date_at", "p_end_date", "p_end_date_set", "p_id", "p_person_ids", "p_timezone", "p_title"];

Deno.test("POST /event/create sin claves nuevas: body idéntico (snapshot de claves y valores)", async () => {
    await withFetch(() => okEvent(), async (calls) => {
        const res = await handleEventCreate(req("POST", "/event/create",
            { calendar_id: 3, title: "Cena", date_at: "2026-05-05 21:00:00", alarm: 15 }), "jwt");
        assertEquals(res.status, 200);
        const body = rpcBody(calls, "create_event")!;
        assertEquals(Object.keys(body).sort(), CREATE_KEYS);
        assertEquals(body, { p_calendar_id: 3, p_title: "Cena", p_date_at: "2026-05-05 21:00:00", p_alarm: 15,
            p_person_ids: null, p_end_date: null });
    });
});

Deno.test("POST /event/create sin título ni details: el 400 de siempre, sin RPC", async () => {
    await withFetch(() => okEvent(), async (calls) => {
        const res = await handleEventCreate(req("POST", "/event/create", { calendar_id: 3, date_at: "2026-05-05 21:00:00" }), "jwt");
        assertEquals(await errOf(res), bad("Title and date_at are required if text is not provided"));
        assertEquals(calls.length, 0);
    });
});

Deno.test("POST /event/create con details: título opcional (p_title null) y claves nuevas mapeadas", async () => {
    await withFetch(() => okEvent(), async (calls) => {
        const res = await handleEventCreate(req("POST", "/event/create", {
            calendar_id: 3, date_at: "2026-03-14 00:00:00", details: { name: "Ana", year: 1990 },
            all_day: true, recurrence: "yearly", recurrence_until: "2040-03-14", notes: "tarta", event_alarm: 0,
        }), "jwt");
        assertEquals(res.status, 200);
        assertEquals(rpcBody(calls, "create_event"), {
            p_calendar_id: 3, p_title: null, p_date_at: "2026-03-14 00:00:00", p_alarm: null, p_person_ids: null,
            p_end_date: null, p_all_day: true, p_recurrence: "yearly", p_recurrence_until: "2040-03-14",
            p_notes: "tarta", p_details: { name: "Ana", year: 1990 }, p_event_alarm: 0,
        });
    });
});

Deno.test("POST /event/create con details pero sin date_at válido: 400 de siempre", async () => {
    await withFetch(() => okEvent(), async (calls) => {
        const res = await handleEventCreate(req("POST", "/event/create", { calendar_id: 3, details: { name: "Ana" } }), "jwt");
        assertEquals(await errOf(res), bad("Title and date_at are required if text is not provided"));
        assertEquals(calls.length, 0);
    });
});

Deno.test("POST /event/create: alarm negativo gana a person_ids y a las claves nuevas (precedencia PHP)", async () => {
    await withFetch(() => okEvent(), async (calls) => {
        const res = await handleEventCreate(req("POST", "/event/create", {
            calendar_id: 3, title: "X", date_at: "2026-05-05 21:00:00", alarm: -5, person_ids: "no", recurrence: "weekly",
        }), "jwt");
        assertEquals(await errOf(res), bad("Alarm must be nonnegative minutes or null"));
        assertEquals(calls.length, 0);
    });
});

Deno.test("POST /event/create: claves nuevas inválidas → 400 sin RPC", async () => {
    const base = { calendar_id: 3, title: "X", date_at: "2026-05-05 21:00:00" };
    const cases: [Record<string, unknown>, string][] = [
        [{ all_day: "si" }, "Invalid all_day"],
        [{ recurrence: "weekly" }, "Invalid recurrence"],
        [{ recurrence_until: "2026-05-04" }, "Recurrence until cannot be before start date"],
        [{ recurrence_until: "2026-02-30" }, "Invalid recurrence until"],
        [{ notes: "n".repeat(2001) }, "Invalid notes"],
        [{ details: [] }, "Invalid details"],
        [{ event_alarm: -1 }, "Alarm must be nonnegative minutes or null"],
        [{ alarm: 10, alarm_off: true }, "Alarm must be null when alarm_off is true"],
        [{ alarm_off: "x" }, "Invalid alarm_off"],
    ];
    await withFetch(() => okEvent(), async (calls) => {
        for (const [extra, msg] of cases) {
            assertEquals(await errOf(await handleEventCreate(req("POST", "/event/create", { ...base, ...extra }), "jwt")), bad(msg));
        }
        assertEquals(calls.length, 0);
    });
});

Deno.test("PATCH /event/update sin claves nuevas: body idéntico (snapshot de claves)", async () => {
    await withFetch(() => okEvent(), async (calls) => {
        await handleEventUpdate(req("PATCH", "/event/update",
            { id: 9, title: "Cena", date_at: "2026-05-05 21:00:00", alarm: 15, timezone: "Europe/Madrid" }), "jwt");
        const body = rpcBody(calls, "update_event")!;
        assertEquals(Object.keys(body).sort(), UPDATE_KEYS);
        assertEquals(body, { p_id: 9, p_title: "Cena", p_date_at: "2026-05-05 21:00:00", p_alarm: 15, p_person_ids: null,
            p_timezone: "Europe/Madrid", p_end_date: null, p_end_date_set: false });
    });
});

Deno.test("PATCH /event/update con claves nuevas: p_*_set al estar presentes (también null)", async () => {
    await withFetch(() => okEvent(), async (calls) => {
        await handleEventUpdate(req("PATCH", "/event/update", {
            id: 9, title: "Cena", date_at: "2026-05-05 21:00:00", recurrence: null, recurrence_until: null,
            notes: null, event_alarm: null, alarm_off: true, all_day: false, details: { place: "Casa" },
        }), "jwt");
        assertEquals(rpcBody(calls, "update_event"), {
            p_id: 9, p_title: "Cena", p_date_at: "2026-05-05 21:00:00", p_alarm: null, p_person_ids: null,
            p_timezone: "UTC", p_end_date: null, p_end_date_set: false, p_all_day: false, p_recurrence: "",
            p_recurrence_until: null, p_recurrence_until_set: true, p_notes: null, p_notes_set: true,
            p_details: { place: "Casa" }, p_event_alarm: null, p_event_alarm_set: true, p_alarm_off: true,
        });
    });
});

Deno.test("PATCH /event/update: el título sigue siendo obligatorio aunque venga details", async () => {
    await withFetch(() => okEvent(), async (calls) => {
        const res = await handleEventUpdate(req("PATCH", "/event/update",
            { id: 9, date_at: "2026-05-05 21:00:00", details: { name: "Ana" } }), "jwt");
        assertEquals(await errOf(res), bad("Event ID, title, and date_at are required"));
        assertEquals(calls.length, 0);
    });
});

Deno.test("PATCH /event/alarm: sin alarm_off body idéntico; con alarm_off p_alarm_off; conflicto 400 sin RPC", async () => {
    await withFetch(() => okEvent(), async (calls) => {
        await handleEventAlarm(req("PATCH", "/event/alarm", { event_id: 9, alarm: 10 }), "jwt");
        assertEquals(rpcBody(calls, "set_event_alarm"), { p_event_id: 9, p_alarm: 10, p_timezone: "UTC" });
        await handleEventAlarm(req("PATCH", "/event/alarm", { event_id: 9, alarm: null, alarm_off: true }), "jwt");
        assertEquals(calls[1].body, { p_event_id: 9, p_alarm: null, p_timezone: "UTC", p_alarm_off: true });
        const res = await handleEventAlarm(req("PATCH", "/event/alarm", { event_id: 9, alarm: 10, alarm_off: true }), "jwt");
        assertEquals(await errOf(res), bad("Alarm must be null when alarm_off is true"));
        assertEquals(calls.length, 2);
    });
});

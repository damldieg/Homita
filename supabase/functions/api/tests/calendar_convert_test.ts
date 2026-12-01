// Tests de la Edge del change calendario-tipos-conversion (0057): dry_run de _shared/validate.ts,
// mapeo de POST /calendar/convert y POST /calendar/convert/revert, y los status de RPC_STATUS
// ('Not Allowed' 403, validación 400, 'Conversion changed' 409, 'Not Found' 500). Sin BD ni red:
// fetch se sustituye por un stub. La semántica en BD la cubren calendar_conversion_check.sql y
// calendar_conversion_{rollback,reapply}_check.sql; aquí se fija que el body de la RPC lleva los
// args exactos (dry_run ausente → true, como el default de p_dry_run) y que los 400 locales no
// llegan a llamar a la RPC.
import { assert, assertEquals } from "jsr:@std/assert@1";

Deno.env.set("SUPABASE_URL", "http://stub.local");
Deno.env.set("SUPABASE_ANON_KEY", "anon");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");

const { dryRunOf } = await import("../_shared/validate.ts");
const { handleCalendarConvert, handleCalendarConvertRevert } = await import("../usecases/calendars.ts");
const { rpcError } = await import("../_shared/errors.ts");

const errOf = async (r: unknown): Promise<{ status: number; error: string }> => {
    assert(r instanceof Response, `esperaba Response, llegó ${JSON.stringify(r)}`);
    return { status: r.status, error: (await r.json()).error };
};
const bad = (error: string) => ({ status: 400, error });

// ── dryRunOf (validación pura) ──

Deno.test("dryRunOf: ausente/null → true; bool y 0/1; el resto 400", async () => {
    assertEquals(dryRunOf({}), true);
    assertEquals(dryRunOf({ dry_run: null }), true);
    assertEquals(dryRunOf({ dry_run: true }), true);
    assertEquals(dryRunOf({ dry_run: false }), false);
    assertEquals(dryRunOf({ dry_run: 1 }), true);
    assertEquals(dryRunOf({ dry_run: 0 }), false);
    for (const v of ["yes", "true", 2, {}, []]) assertEquals(await errOf(dryRunOf({ dry_run: v })), bad("Invalid dry_run"));
});

// ── RPC_STATUS: los mensajes nuevos de la RPC ──

Deno.test("RPC_STATUS: conversión → 400/409; 'Not Allowed' 403; 'Not Found' 500", async () => {
    for (const [m, s] of [["Invalid conversion type", 400], ["Calendar type unchanged", 400],
        ["Nothing to revert", 400], ["Invalid dry_run", 400], ["Conversion changed", 409],
        ["Not Allowed", 403], ["Not Found", 500]] as const) {
        const r = rpcError({ message: m });
        assertEquals({ status: r.status, error: (await r.json()).error }, { status: s, error: m });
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

const okPlan = () =>
    jsonRes(200, { calendar_id: 7, type: "birthday", dry_run: true, converted: 1, skipped: 0, events: [] });

const rpcBody = (calls: Call[], name: string, nth = 1): Record<string, unknown> | null => {
    const found = calls.filter((x) => x.url.endsWith(`/rpc/${name}`));
    assert(found.length >= nth, `esperaba ${nth}+ llamadas a rpc/${name}, hubo ${found.length}`);
    return found[nth - 1].body;
};

Deno.test("POST /calendar/convert: dry_run ausente/null → true; bool y 0/1 mapeados", async () => {
    await withFetch(() => okPlan(), async (calls) => {
        await handleCalendarConvert(req("POST", "/calendar/convert", { calendar_id: 7, type: "birthday" }), "jwt");
        assertEquals(rpcBody(calls, "convert_calendar_type"), {
            p_calendar_id: 7, p_type: "birthday", p_dry_run: true,
        });
        await handleCalendarConvert(
            req("POST", "/calendar/convert", { calendar_id: "7", type: "birthday", dry_run: null }), "jwt");
        assertEquals(rpcBody(calls, "convert_calendar_type", 2), { p_calendar_id: 7, p_type: "birthday", p_dry_run: true });
        await handleCalendarConvert(
            req("POST", "/calendar/convert", { calendar_id: 7, type: "birthday", dry_run: false }), "jwt");
        assertEquals(rpcBody(calls, "convert_calendar_type", 3), { p_calendar_id: 7, p_type: "birthday", p_dry_run: false });
        await handleCalendarConvert(
            req("POST", "/calendar/convert", { calendar_id: 7, type: "birthday", dry_run: 0 }), "jwt");
        assertEquals(rpcBody(calls, "convert_calendar_type", 4), { p_calendar_id: 7, p_type: "birthday", p_dry_run: false });
        await handleCalendarConvert(
            req("POST", "/calendar/convert", { calendar_id: 7, type: "birthday", dry_run: 1 }), "jwt");
        assertEquals(rpcBody(calls, "convert_calendar_type", 5), { p_calendar_id: 7, p_type: "birthday", p_dry_run: true });
        assertEquals(calls.length, 5);
    });
});

Deno.test("POST /calendar/convert: 400 locales sin llamar a la RPC", async () => {
    await withFetch(() => okPlan(), async (calls) => {
        assertEquals(await errOf(await handleCalendarConvert(req("POST", "/calendar/convert", { type: "birthday" }), "jwt")),
            bad("Calendar ID is required"));
        assertEquals(await errOf(await handleCalendarConvert(req("POST", "/calendar/convert", { calendar_id: 7 }), "jwt")),
            bad("Invalid calendar type"));
        assertEquals(await errOf(await handleCalendarConvert(req("POST", "/calendar/convert", { calendar_id: 7, type: "" }), "jwt")),
            bad("Invalid calendar type"));
        assertEquals(await errOf(await handleCalendarConvert(req("POST", "/calendar/convert", { calendar_id: 7, type: 3 }), "jwt")),
            bad("Invalid calendar type"));
        assertEquals(await errOf(await handleCalendarConvert(
            req("POST", "/calendar/convert", { calendar_id: 7, type: "birthday", dry_run: "yes" }), "jwt")),
            bad("Invalid dry_run"));
        assertEquals(calls.length, 0);
    });
});

Deno.test("POST /calendar/convert: mapeo de errores de la RPC (403/400/409/500)", async () => {
    const cases: [string, number][] = [
        ["Not Allowed", 403],
        ["Invalid calendar type", 400],
        ["Invalid conversion type", 400],
        ["Calendar type unchanged", 400],
        ["Conversion changed", 409],
        ["Not Found", 500],
    ];
    for (const [message, status] of cases) {
        await withFetch(() => jsonRes(400, { message }), async (calls) => {
            const res = await handleCalendarConvert(
                req("POST", "/calendar/convert", { calendar_id: 7, type: "birthday", dry_run: false }), "jwt");
            assertEquals({ status: res.status, error: (await res.json()).error }, { status, error: message });
            assertEquals(calls.length, 1);
        });
    }
});

Deno.test("POST /calendar/convert/revert: p_calendar_id; sin calendar_id → 400 sin RPC", async () => {
    await withFetch(() => jsonRes(200, { calendar_id: 7, type: "general", restored: 3 }), async (calls) => {
        const res = await handleCalendarConvertRevert(req("POST", "/calendar/convert/revert", { calendar_id: 7 }), "jwt");
        assertEquals(res.status, 200);
        assertEquals(rpcBody(calls, "revert_calendar_type_conversion"), { p_calendar_id: 7 });
        assertEquals(await errOf(await handleCalendarConvertRevert(req("POST", "/calendar/convert/revert", {}), "jwt")),
            bad("Calendar ID is required"));
        // inputInt acepta string numérico (getInputInt de PHP): "9" → 9
        assertEquals((await handleCalendarConvertRevert(
            req("POST", "/calendar/convert/revert", { calendar_id: "9" }), "jwt")).status, 200);
        assertEquals(rpcBody(calls, "revert_calendar_type_conversion", 2), { p_calendar_id: 9 });
        assertEquals(calls.length, 2);
    });
});

Deno.test("POST /calendar/convert/revert: 'Nothing to revert' 400, 'Conversion changed' 409, 'Not Found' 500", async () => {
    const cases: [string, number][] = [
        ["Nothing to revert", 400],
        ["Conversion changed", 409],
        ["Not Allowed", 403],
        ["Not Found", 500],
    ];
    for (const [message, status] of cases) {
        await withFetch(() => jsonRes(400, { message }), async (calls) => {
            const res = await handleCalendarConvertRevert(req("POST", "/calendar/convert/revert", { calendar_id: 7 }), "jwt");
            assertEquals({ status: res.status, error: (await res.json()).error }, { status, error: message });
            assertEquals(calls.length, 1);
        });
    }
});

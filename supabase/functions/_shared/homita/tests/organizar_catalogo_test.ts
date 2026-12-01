// Helpers del catálogo de tipos (`organizar/catalogo.ts`): puros (espejo de `fn_calendar_defaults` y
// `fn_render_event_title`) y lectura cacheada del catálogo con el lector del contexto.
import { assertEquals } from "jsr:@std/assert@1";
import { camposRequeridos, catalogoDe, defaultsDe, esTipo, renderTitulo, repetirA } from "../organizar/catalogo.ts";
import type { FilaTipo } from "../organizar/catalogo.ts";
import type { OrgCtx } from "../organizar/tipos.ts";

const BIRTHDAY: FilaTipo = {
    code: "birthday",
    name: "Cumpleaños",
    defaults: { recurrence: "yearly", all_day: true, alarm: 0, title_template: "Cumpleaños de {name}" },
    fields: [
        { key: "name", type: "text", required: true, max: 100 },
        { key: "person_id", type: "person", required: false },
        { key: "year", type: "year", required: false },
    ],
};
const GENERAL: FilaTipo = { code: "general", defaults: {}, fields: [] };

Deno.test("esTipo: solo los calendarios con tipo distinto de general", () => {
    assertEquals([esTipo("birthday"), esTipo("general"), esTipo(undefined), esTipo(""), esTipo(null)], [true, false, false, false, false]);
});

Deno.test("camposRequeridos: las claves required del tipo", () => {
    assertEquals(camposRequeridos(BIRTHDAY), ["name"]);
    assertEquals(camposRequeridos(GENERAL), []);
    assertEquals(camposRequeridos(undefined), []);
});

Deno.test("defaultsDe: los del catálogo con los del calendario encima", () => {
    assertEquals(defaultsDe(BIRTHDAY, {}), BIRTHDAY.defaults);
    assertEquals(defaultsDe(BIRTHDAY, { all_day: false }), { recurrence: "yearly", all_day: false, alarm: 0, title_template: "Cumpleaños de {name}" });
    assertEquals(defaultsDe(undefined, { x: 1 }), { x: 1 });
    assertEquals(defaultsDe(GENERAL, undefined), {});
});

Deno.test("repetirA: anual/mensual/nunca → recurrence del api", () => {
    assertEquals([repetirA("anual"), repetirA("mensual"), repetirA("nunca"), repetirA(undefined), repetirA("diario")],
        ["yearly", "monthly", "", undefined, undefined]);
});

Deno.test("renderTitulo: espejo de fn_render_event_title", () => {
    assertEquals(renderTitulo("Cumpleaños de {name}", { name: "Carmen" }), "Cumpleaños de Carmen");
    assertEquals(renderTitulo("Cumpleaños de {name}", { name: "Carmen", year: 1948 }), "Cumpleaños de Carmen");
    assertEquals(renderTitulo("Cumpleaños de {name}", {}), "Cumpleaños de");
    assertEquals(renderTitulo("{name}", { name: 1948 }), "1948");
    assertEquals(renderTitulo("{ok}", { ok: true }), "true");
    assertEquals(renderTitulo("{name}", {}), null);
    assertEquals(renderTitulo(null, {}), null);
    assertEquals(renderTitulo(undefined, {}), null);
});

Deno.test("catalogoDe: lee calendar/type una vez y lo cachea por contexto", async () => {
    let lecturas = 0;
    const ctx: OrgCtx = {
        homeId: "1",
        timezone: "Europe/Madrid",
        now: new Date(),
        leer: (ruta) => {
            assertEquals(ruta, "calendar/type");
            lecturas++;
            return Promise.resolve([BIRTHDAY, GENERAL]);
        },
    };
    assertEquals(await catalogoDe(ctx), [BIRTHDAY, GENERAL]);
    assertEquals(await catalogoDe(ctx), [BIRTHDAY, GENERAL]);
    assertEquals(lecturas, 1);
});

Deno.test("catalogoDe: null si no hay lector o la lectura no es una lista", async () => {
    const base: OrgCtx = { homeId: "1", timezone: "Europe/Madrid", now: new Date() };
    assertEquals(await catalogoDe(base), null);
    assertEquals(await catalogoDe({ ...base, leer: () => Promise.resolve({ error: "x" }) }), null);
});

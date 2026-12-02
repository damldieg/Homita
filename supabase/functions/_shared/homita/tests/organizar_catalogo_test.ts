// Helpers del catálogo de tipos (`organizar/catalogo.ts`): puros (espejo de `fn_calendar_defaults` y
// `fn_render_event_title`) y lectura cacheada del catálogo con el lector del contexto.
import { assertEquals } from "jsr:@std/assert@1";
import { camposRequeridos, catalogoDe, defaultsDe, descripcionTipos, esTipo, renderTitulo, repetirA } from "../organizar/catalogo.ts";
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
// Tipo 0058 con el marcador `end_date` (fin por tipo, no un detail) y campos `text`/`number`.
const VACATION: FilaTipo = {
    code: "vacation",
    name: "Vacaciones y viajes",
    defaults: { recurrence: null, all_day: true, alarm: 10080, title_template: "{destination}" },
    fields: [
        { key: "destination", type: "text", required: true, max: 100, label: "Destino" },
        { key: "who", type: "text", required: false, max: 100, label: "Quiénes van" },
        { key: "cost", type: "number", required: false, label: "Coste" },
        { key: "end_date", type: "end_date", end_required: true },
    ],
};

Deno.test("esTipo: solo los calendarios con tipo distinto de general", () => {
    assertEquals([esTipo("birthday"), esTipo("general"), esTipo(undefined), esTipo(""), esTipo(null)], [true, false, false, false, false]);
});

Deno.test("camposRequeridos: las claves required del tipo", () => {
    assertEquals(camposRequeridos(BIRTHDAY), ["name"]);
    assertEquals(camposRequeridos(GENERAL), []);
    assertEquals(camposRequeridos(undefined), []);
});

Deno.test("camposRequeridos: el marcador end_date nunca es un detalle obligatorio", () => {
    assertEquals(camposRequeridos(VACATION), ["destination"]);
    // Defensa: aunque el marcador trajera `required` heredado, sigue sin ser un detail.
    const heredado: FilaTipo = { code: "school", fields: [{ key: "end_date", type: "end_date", required: true }] };
    assertEquals(camposRequeridos(heredado), []);
});

Deno.test("descripcionTipos: lista code: nombre del catálogo; vacío sin catálogo", () => {
    assertEquals(descripcionTipos([BIRTHDAY, GENERAL]), "birthday: Cumpleaños, general: general");
    assertEquals(descripcionTipos([]), "");
    assertEquals(descripcionTipos(null), "");
    assertEquals(descripcionTipos(undefined), "");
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

Deno.test("renderTitulo: {clave.name} resuelve el nombre de la persona (espejo 0058)", () => {
    const nombres = { "20": "Ana", "21": "Rufo" };
    assertEquals(renderTitulo("{specialty} · {patient.name}", { specialty: "Dentista", patient: 20 }, nombres), "Dentista · Ana");
    assertEquals(renderTitulo("Vacuna · {pet.name}", { pet: 21 }, nombres), "Vacuna · Rufo");
    // Sin `nombres` (o id sin entrada) queda '': el título lo rellena quien sí puede leer `person`.
    assertEquals(renderTitulo("{patient.name}", { patient: 20 }, nombres), "Ana");
    assertEquals(renderTitulo("{patient.name}", { patient: 20 }), null);
    assertEquals(renderTitulo("{patient.name}", { patient: 99 }, nombres), null);
    // Solo resuelve ids numéricos (fn_render_event_title exige jsonb 'number'); {clave} sigue igual.
    assertEquals(renderTitulo("{patient.name}", { patient: "20" }, nombres), null);
    assertEquals(renderTitulo("Paciente {patient} y {patient.name}", { patient: 20 }, nombres), "Paciente 20 y Ana");
    assertEquals(renderTitulo("{name} y {pet.name}", { name: "Carmen", pet: 21 }, nombres), "Carmen y Rufo");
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

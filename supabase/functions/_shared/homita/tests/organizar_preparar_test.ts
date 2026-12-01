// `preparar*` de «organizar»: la lógica que comparten Kito y el MCP (cuerpo, rellenado de ediciones, «falta»).
import { assert, assertEquals } from "jsr:@std/assert@1";
import { prepararBorrarLista, prepararCrearLista, prepararEditarLista } from "../organizar/listas.ts";
import { prepararCompletarTarea, prepararCrearTarea, prepararEditarTarea } from "../organizar/tareas.ts";
import { prepararCrearEvento, prepararEditarEvento } from "../organizar/eventos.ts";
import { prepararCrearRutina, prepararEditarRutina } from "../organizar/rutinas.ts";
import { personaConCuenta, prepararCrearCalendario, prepararEditarCalendario } from "../organizar/calendarios.ts";
import type { OrgCtx, Preparacion } from "../organizar/tipos.ts";

const respuesta = (data: unknown) => ({ ok: true, status: 200, data });
const ctx = (leer: Record<string, unknown> = {}, detalles: Record<string, unknown> = {}, over: Partial<OrgCtx> = {}): OrgCtx => ({
    homeId: "7", timezone: "Europe/Madrid", now: new Date("2026-11-25T10:00:00Z"), appUserId: "501",
    leer: (ruta) => Promise.resolve(leer[ruta] ?? []),
    escribir: (_m, ruta) => Promise.resolve(respuesta(detalles[ruta] ?? {})),
    ...over,
});
const accion = (p: Preparacion) => {
    assert("accion" in p, `se esperaba una acción y llegó ${JSON.stringify(p)}`);
    return p.accion;
};
const valor = (p: Preparacion) => {
    assert("valor" in p, "se esperaba un resultado terminado");
    return p.valor;
};

// Catálogo mínimo de Cumpleaños (0056) y calendario tipado para los casos de crear evento.
const BIRTHDAY = {
    code: "birthday",
    defaults: { recurrence: "yearly", all_day: true, alarm: 0, title_template: "Cumpleaños de {name}" },
    fields: [
        { key: "name", type: "text", required: true, max: 100 },
        { key: "person_id", type: "person", required: false },
        { key: "year", type: "year", required: false },
    ],
};
const cumple = (personas: Record<string, unknown>[] = [], escribir?: OrgCtx["escribir"]): OrgCtx =>
    ctx(
        { calendar: [{ id: 3, name: "Cumpleaños", type: "birthday", defaults: {} }], "calendar/type": [BIRTHDAY], person: personas },
        {},
        escribir ? { escribir } : {},
    );

Deno.test("listas: alta con color por defecto y clave calculada del cuerpo; falta sin nombre", async () => {
    let visto: unknown;
    const p = await prepararCrearLista({ nombre: " Viaje " }, (cuerpo) => {
        visto = cuerpo;
        return "clave-1";
    });
    assertEquals(accion(p), { op: "crear_lista", args: { name: "Viaje", color: "#6923E2", client_request_id: "clave-1" }, nombre: "Viaje" });
    assertEquals(visto, { name: "Viaje", color: "#6923E2" });
    assertEquals(valor(await prepararCrearLista({})), { falta: ["nombre"] });
    assertEquals((valor(await prepararCrearLista({ nombre: "A", color: "rojo" })) as { ok: boolean }).ok, false);
});

Deno.test("listas: editar rellena sort/widget/dashboard; borrar da nombre y pendientes", async () => {
    const c = ctx({ "task-list": [{ id: 1, name: "Casa", color: "#112233", sort: "title", widget: 0, dashboard: 1, pending_task_count: 3 }] });
    assertEquals(accion(await prepararEditarLista({ id: 1, nombre: "Casa 2" }, c)).args, {
        id: 1, name: "Casa 2", color: "#112233", sort: "title", widget: false, dashboard: true,
    });
    const b = await prepararBorrarLista({ id: 1 }, c);
    assertEquals(accion(b).args, { id: 1 });
    assertEquals((b as { extra: unknown }).extra, { nombre: "Casa", pendientes: 3 });
    assertEquals(valor(await prepararBorrarLista({ id: 9 }, c)), { ok: false, error: "Ya no existe." });
});

Deno.test("tareas: varias listas → falta con opciones; alta con vence en UTC; completar sin completada = true", async () => {
    const dos = ctx({ "task-list": [{ id: 1, name: "Casa" }, { id: 2, name: "Compra" }] }, { "task/detail": { id: 5, title: "Pan" } });
    assertEquals(valor(await prepararCrearTarea({ titulo: "Pan" }, dos)), { falta: ["lista"], opciones: [{ id: 1, nombre: "Casa" }, { id: 2, nombre: "Compra" }] });
    const p = await prepararCrearTarea({ titulo: "Pan", lista_id: 2, vence: "2026-11-27" }, dos);
    assertEquals(accion(p).args, { task_list_id: 2, title: "Pan", due_at: "2026-11-27 22:59:00" });
    assertEquals(accion(await prepararCompletarTarea({ id: 5 }, dos)).args, { id: 5, completed: true });
    assertEquals(accion(await prepararCompletarTarea({ id: 5, completada: false }, dos)).args, { id: 5, completed: false });
});

Deno.test("tareas: editar rellena el título y conserva lo demás", async () => {
    const c = ctx({}, { "task/detail": { id: 5, title: "Llamar", priority: "media" } });
    assertEquals(accion(await prepararEditarTarea({ id: 5, prioridad: "baja" }, c)).args, { id: 5, title: "Llamar", priority: "baja" });
    assertEquals(valor(await prepararEditarTarea({ id: 5 }, c)), { falta: ["qué cambiar"] });
});

Deno.test("eventos: editar conserva la alarma y la hora; alta con calendario único", async () => {
    const c = ctx({ calendar: [{ id: 10, name: "Familia" }] }, { "event/detail": { id: 6, title: "Cena", date_at: "2026-12-01 20:30:00", alarm: 15 } });
    assertEquals(accion(await prepararEditarEvento({ id: 6, inicio: "2026-12-03" }, c)).args, {
        id: 6, title: "Cena", date_at: "2026-12-03 20:30:00", alarm: 15,
    });
    assertEquals(accion(await prepararCrearEvento({ titulo: "Cena", inicio: "2026-12-01 20:30" }, c)).args, {
        calendar_id: 10, title: "Cena", date_at: "2026-12-01 20:30:00",
    });
    assertEquals(valor(await prepararCrearEvento({ titulo: "Cena", inicio: "2026-12-01" }, c)), { falta: ["inicio (fecha y hora)"] });
});

Deno.test("eventos: cumpleaños con solo fecha → all_day, recurrence y details (título omitido)", async () => {
    const p = await prepararCrearEvento({ inicio: "2026-03-14", de_quien: "Carmen", anio: 1948 }, cumple());
    assertEquals(accion(p).args, {
        calendar_id: 3,
        date_at: "2026-03-14 00:00:00",
        all_day: true,
        recurrence: "yearly",
        details: { name: "Carmen", year: 1948 },
    });
});

Deno.test("eventos: cumpleaños sin de_quien → falta sin escribir", async () => {
    let escrituras = 0;
    const c = cumple([], () => {
        escrituras++;
        return Promise.resolve(respuesta({}));
    });
    assertEquals(valor(await prepararCrearEvento({ inicio: "2026-03-14", anio: 1948 }, c)), { falta: ["de quién es"] });
    assertEquals(escrituras, 0);
});

Deno.test("eventos: de_quien persona fuera del hogar → falta sin escribir; del hogar → name y person_id", async () => {
    let escrituras = 0;
    const fuera = cumple([{ id: 20, name: "Lucía", home_id: 8 }], () => {
        escrituras++;
        return Promise.resolve(respuesta({}));
    });
    assertEquals(valor(await prepararCrearEvento({ inicio: "2026-03-14", de_quien: 20 }, fuera)), { falta: ["de quién es"] });
    assertEquals(escrituras, 0);

    const enCasa = cumple([{ id: 20, name: "Carmen", home_id: 7, app_user_id: null }]);
    assertEquals(accion(await prepararCrearEvento({ inicio: "2026-03-14", de_quien: 20, anio: 1948 }, enCasa)).args.details,
        { name: "Carmen", person_id: 20, year: 1948 });
});

Deno.test("eventos: fin en una serie no manda end_date; en general sin repetición sí", async () => {
    const serie = accion(await prepararCrearEvento({ inicio: "2026-03-14", de_quien: "Carmen", fin: "2026-03-16" }, cumple())).args;
    assertEquals(serie.recurrence, "yearly");
    assert(!("end_date" in serie), "serie + end_date no conviven");

    const general = ctx({ calendar: [{ id: 10, name: "Familia" }] });
    assertEquals(accion(await prepararCrearEvento({ titulo: "Viaje", inicio: "2026-12-01 10:00", fin: "2026-12-03" }, general)).args.end_date, "2026-12-03");
    const anual = accion(await prepararCrearEvento({ titulo: "Viaje", inicio: "2026-12-01 10:00", fin: "2026-12-03", repetir: "anual" }, general)).args;
    assertEquals(anual.recurrence, "yearly");
    assert(!("end_date" in anual), "repetir anual + end_date no conviven");
});

Deno.test("eventos: todo_el_dia en general, repetir nunca y notas/hasta llegan al api", async () => {
    const general = ctx({ calendar: [{ id: 10, name: "Familia" }] });
    const todoElDia = accion(await prepararCrearEvento({ titulo: "Fiesta", inicio: "2026-12-01", todo_el_dia: true }, general)).args;
    assertEquals(todoElDia.date_at, "2026-12-01 00:00:00");
    assertEquals(todoElDia.all_day, true);

    const nunca = accion(await prepararCrearEvento({ inicio: "2026-03-14", de_quien: "Carmen", repetir: "nunca" }, cumple())).args;
    assertEquals(nunca.recurrence, "");

    const conDetalle = accion(await prepararCrearEvento({ titulo: "Viaje", inicio: "2026-12-01 10:00", repetir: "mensual", hasta: "2027-06-01", notas: "Reservar hotel" }, general)).args;
    assertEquals(conDetalle.recurrence, "monthly");
    assertEquals(conDetalle.recurrence_until, "2027-06-01");
    assertEquals(conDetalle.notes, "Reservar hotel");
});

Deno.test("rutinas: semanal exige días; editar reconstruye el objeto completo y hasta vacío = no termina", async () => {
    const rutina = { id: 7, title: "Regar", frequency: "weekly", interval: 2, days: [1, 3], time: "08:30:00", start_date: "2026-11-01", end_date: "2027-01-01", active: true };
    const c = ctx({ calendar: [{ id: 10, name: "Familia" }] }, { "routine/detail": rutina });
    assertEquals(valor(await prepararCrearRutina({ titulo: "R", hora: "08:00", frecuencia: "semanal" }, c)), { falta: ["días"] });
    assertEquals(accion(await prepararEditarRutina({ id: 7, hasta: "" }, c)).args, {
        id: 7, title: "Regar", frequency: "weekly", interval: 2, days: [1, 3], time: "08:30", start_date: "2026-11-01", end_date: null, active: true,
    });
    assert(!("person_ids" in accion(await prepararEditarRutina({ id: 7, hora: "09:00" }, c)).args), "no se mandan personas: el api las conserva");
});

Deno.test("calendarios: sin con quién → falta; sin cuenta → error sin crear; la propia persona no se comparte", async () => {
    const personas = [
        { id: 20, name: "Lucía", app_user_id: 502, home_id: 7 }, { id: 21, name: "Pedro", app_user_id: null, home_id: 7 },
        { id: 22, name: "Yo", app_user_id: 501, home_id: 7 },
    ];
    const c = ctx({ person: personas, calendar: [{ id: 10, name: "Familia", color: "#aa0000", widget: 1, dashboard: 0 }] });
    assertEquals(valor(await prepararCrearCalendario({ nombre: "F" }, c)), { falta: ["con quién se comparte (o solo para ti)"] });
    const sin = valor(await prepararCrearCalendario({ nombre: "F", compartir_con: [{ persona_id: 21 }] }, c)) as { sin_cuenta: string[] };
    assertEquals(sin.sin_cuenta, ["Pedro"]);
    const ok = accion(await prepararCrearCalendario({ nombre: "F", compartir_con: [{ persona_id: 20, puede_editar: true }, { persona_id: 22 }] }, c));
    assertEquals(ok.args, { name: "F", color: "#6923E2", compartir: [{ user_id: 502, can_edit: true, nombre: "Lucía" }] });
    assertEquals(accion(await prepararEditarCalendario({ id: 10, color: "#FFFFFF" }, c)).args, {
        id: 10, name: "Familia", color: "#FFFFFF", widget: true, dashboard: false,
    });
    assertEquals(personaConCuenta(personas, "7", 22, "501"), { propia: true });
    assertEquals(personaConCuenta(personas, "7", 99, "501"), { error: "Esa persona ya no existe en el hogar." });
});

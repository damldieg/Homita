// mcp-recetas-presupuesto: editar_menu (reemplazar casillas, menú aceptado solo con menu_aceptado), errores con motivo,
// leer/editar/borrar receta, crear alimentos que faltan con sus alérgenos y el presupuesto semanal.
import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@1";
import { crearMundo, llamarTool } from "./util.ts";
import { casilla, mundoMenus, perfilBase, SEMANA } from "./util_menus.ts";
import { crearMundo as mundoKito } from "../../asistente/tests/menus_util.ts";
import { motivoPlan } from "../../_shared/homita/util-escritura.ts";
import { compactarPerfil } from "../../_shared/homita/menus-lectura.ts";

type Obj = Record<string, unknown>;

// ── editar_menu ──

const PLAN = (over: Obj = {}) => ({
    id: 5, week_start: SEMANA, status: "draft", revision: 3, origin: "user", unchecked_item_ids: [1, 2],
    items: [
        casilla(1, "2030-01-07", "lunch", "Milanesa"), // ocupada normal
        casilla(3, "2030-01-09", "dinner", "Paella", { state: "locked" }),
    ],
    ...over,
});
const T = (fecha: string, franja: string, titulo: string, extra: Obj = {}) => ({ fecha, franja, tipo: "texto", titulo, ...extra });
const preparar = (plan: Obj = PLAN()) => {
    const a = mundoKito({ perfil: perfilBase({ schedule: [] }) });
    a.ponerPlan(plan);
    return { a, m: mundoMenus(a) };
};

Deno.test("editar_menu reemplaza una casilla ocupada en la misma casilla; cambiar_casillas sigue sin tocarla", async () => {
    const { a, m } = preparar();
    const antes = await llamarTool(m, "cambiar_casillas", { plan_id: 5, expected_revision: 3, cambios: [T("2030-01-07", "lunch", "Lentejas")] });
    assertEquals(antes.resultado?.isError, true);
    const { resultado, datos } = await llamarTool(m, "editar_menu", { plan_id: 5, expected_revision: 3, cambios: [T("2030-01-07", "lunch", "Lentejas")] });
    assertEquals(resultado?.isError, undefined, JSON.stringify(datos));
    const item = (a.escrituras.at(-1)!.cuerpo.items as Obj[])[0];
    assertEquals([item.id, item.title, item.state], [1, "Lentejas", null]);
    assertEquals(a.escrituras.at(-1)!.cuerpo.edit_accepted, undefined);
    assertEquals((a.plan()!.items as Obj[]).find((i) => i.id === 1)!.title, "Lentejas");
});

Deno.test("editar_menu nunca toca una casilla bloqueada y quitar vacía una ocupada", async () => {
    const { a, m } = preparar();
    const { datos } = await llamarTool(m, "editar_menu", {
        plan_id: 5, expected_revision: 3, cambios: [T("2030-01-09", "dinner", "x"), { fecha: "2030-01-07", franja: "lunch", quitar: true }],
    });
    const d = datos as Obj;
    assertEquals(a.escrituras[0].cuerpo.delete_ids, [1]);
    assertEquals((d.rechazadas as Obj[]).length, 1);
    assertStringIncludes(String((d.rechazadas as Obj[])[0].motivo), "bloqueada");
});

Deno.test("editar_menu con menú aceptado: sin menu_aceptado no escribe; con él envía edit_accepted, vuelve a borrador y avisa", async () => {
    const { a, m } = preparar(PLAN({ status: "accepted" }));
    const sin = await llamarTool(m, "editar_menu", { plan_id: 5, expected_revision: 3, cambios: [T("2030-01-07", "lunch", "Lentejas")] });
    assertEquals(sin.resultado?.isError, true);
    assertStringIncludes(sin.resultado?.content[0].text ?? "", "expresamente");
    assertEquals(a.escrituras, []);
    const con = await llamarTool(m, "editar_menu", {
        plan_id: 5, expected_revision: 3, menu_aceptado: true, cambios: [T("2030-01-07", "lunch", "Lentejas")],
    });
    assertEquals(con.resultado?.isError, undefined, JSON.stringify(con.datos));
    assertEquals(a.escrituras[0].cuerpo.edit_accepted, true);
    assertEquals(a.plan()!.status, "draft");
    assertStringIncludes(String((con.datos as Obj).aviso_aceptado), "aceptar_menu");
});

Deno.test("cambiar_casillas con menú aceptado sugiere editar_menu", async () => {
    const { a, m } = preparar(PLAN({ status: "accepted" }));
    const { resultado } = await llamarTool(m, "cambiar_casillas", { plan_id: 5, expected_revision: 3, cambios: [T("2030-01-08", "lunch", "x")] });
    assertEquals(resultado?.isError, true);
    assertStringIncludes(resultado?.content[0].text ?? "", "editar_menu");
    assertEquals(a.escrituras, []);
});

Deno.test("error del servidor con detalle: el motivo dice qué casilla y por qué", async () => {
    const m2 = mundoMenus(mundoKito({ perfil: perfilBase({ schedule: [] }) }), undefined, {
        escribir: {
            "PATCH meal/plan/items": () => ({ ok: false, status: 400, data: { error: "Invalid meal plan", detail: "slot_taken" }, error: "Invalid meal plan", detalle: "slot_taken" }) as never,
        },
    });
    const { resultado } = await llamarTool(m2, "guardar_borrador", {
        rango: { desde: { fecha: "2030-01-07", franja: "lunch" }, hasta: { fecha: "2030-01-07", franja: "lunch" } },
        casillas: [T("2030-01-07", "lunch", "x")],
    });
    assertStringIncludes(resultado?.content[0].text ?? "", "ya hay otro plato en esa misma casilla");
});

Deno.test("motivoPlan: código con n.º de casilla -> día y franja; desconocido -> undefined", () => {
    const items = [{ day: "2030-01-07", slot: "lunch" }, { day: "2030-01-08", slot: "dinner" }];
    assertEquals(motivoPlan("recipe_not_found:2", items), "la receta no existe en el recetario del hogar (casilla 2030-01-08 dinner)");
    assertEquals(motivoPlan("plan_accepted"), "el menú de esa semana ya está aceptado");
    assertEquals(motivoPlan("recipe_not_found:3"), "la receta no existe en el recetario del hogar (casilla 3 de la petición)");
    assertEquals(motivoPlan("otra_cosa:1"), undefined);
    assertEquals(motivoPlan(undefined), undefined);
});

// ── recetas ──

const RECETA = { id: 40, home_id: 7, name: "Tarta", servings: 6, minutes: 50, slots: ["snack"], steps: ["Mezclar", "Hornear"],
    ingredients: [{ food_id: 1, label: "Huevo", quantity: 3, unit: "ud", optional: false }], allergens: ["huevo"], source_recipe_id: null };
const PRECARGADA = { ...RECETA, id: 9, home_id: null, country: "ES", name: "Sopa" };
const FOOD = [{ id: 1, home_id: null, name: "Huevo", allergens: ["huevo"] }];

Deno.test("leer_receta: ingredientes, pasos y alérgenos; precargada marcada", async () => {
    const m = crearMundo({ "recipe/detail": RECETA });
    const { datos } = await llamarTool(m, "leer_receta", { receta_id: 40 });
    const d = datos as Obj;
    assertEquals([d.receta_id, d.nombre, d.precargada, (d.pasos as unknown[]).length], [40, "Tarta", false, 2]);
    assertEquals((d.ingredientes as Obj[])[0], { alimento_id: 1, texto: "Huevo", cantidad: 3, unidad: "ud", opcional: false });
    assertEquals(m.llamadas.find((l) => l.ruta === "recipe/detail")!.params.id, "40");
    const p = await llamarTool(crearMundo({ "recipe/detail": PRECARGADA }), "leer_receta", { receta_id: 9 });
    assertEquals((p.datos as Obj).precargada, true);
});

Deno.test("editar_receta: solo envía lo que cambia; una precargada se copia antes y se edita la copia", async () => {
    const m = crearMundo({ "recipe/detail": RECETA, food: FOOD }, {}, {}, {
        "PATCH recipe/update": (c: Obj) => ({ ok: true, status: 200, data: { ...RECETA, name: c.name ?? RECETA.name } }),
    } as never);
    const { datos } = await llamarTool(m, "editar_receta", { receta_id: 40, nombre: "Tarta de manzana" });
    assertEquals(m.escrituras.map((e) => `${e.metodo} ${e.ruta}`), ["PATCH recipe/update"]);
    assertEquals(m.escrituras[0].cuerpo, { id: 40, name: "Tarta de manzana" });
    assertEquals((datos as Obj).nombre, "Tarta de manzana");

    const mp = crearMundo({ "recipe/detail": PRECARGADA }, {}, {}, {
        "POST recipe/copy": { ok: true, status: 201, data: { ...PRECARGADA, id: 77, home_id: 7, source_recipe_id: 9 } },
        "PATCH recipe/update": (c: Obj) => ({ ok: true, status: 200, data: { ...PRECARGADA, id: c.id, home_id: 7, source_recipe_id: 9 } }),
    } as never);
    const r = await llamarTool(mp, "editar_receta", { receta_id: 9, raciones: 2 });
    assertEquals(mp.escrituras.map((e) => `${e.metodo} ${e.ruta}`), ["POST recipe/copy", "PATCH recipe/update"]);
    assertEquals(mp.escrituras[1].cuerpo.id, 77);
    assertStringIncludes(String((r.datos as Obj).aviso), "77");
});

Deno.test("borrar_receta: sin confirmado no borra; con confirmado borra; precargada no se borra", async () => {
    const m = crearMundo({ "recipe/detail": RECETA }, {}, {}, { "DELETE recipe/delete": { ok: true, status: 200, data: { success: true } } } as never);
    const sin = await llamarTool(m, "borrar_receta", { receta_id: 40 });
    assertEquals((sin.datos as Obj).requiere_confirmacion, true);
    assertEquals(m.escrituras, []);
    const con = await llamarTool(m, "borrar_receta", { receta_id: 40, confirmado: true });
    assertEquals((con.datos as Obj).ok, true);
    assertEquals(m.escrituras.map((e) => [e.ruta, e.cuerpo.id]), [["recipe/delete", 40]]);
    const mp = crearMundo({ "recipe/detail": PRECARGADA });
    const p = await llamarTool(mp, "borrar_receta", { receta_id: 9, confirmado: true });
    assertEquals(p.resultado?.isError, true);
    assertEquals(mp.escrituras, []);
});

Deno.test("guardar_receta con crear_alimentos_faltantes: exige alérgenos, crea el alimento y lo enlaza", async () => {
    const creada = { ok: true, status: 201, data: { id: 50, name: "Sopa", ingredients: [], allergens: [] } };
    const sinAlerg = crearMundo({ food: FOOD }, {}, {}, { "POST recipe/create": creada } as never);
    const r1 = await llamarTool(sinAlerg, "guardar_receta", {
        nombre: "Sopa", pasos: ["Hervir"], crear_alimentos_faltantes: true, ingredientes: [{ texto: "Huevo" }, { texto: "Puerro" }],
    });
    assertEquals(r1.resultado?.isError, true);
    assertEquals((r1.datos as Obj).sin_alergenos, ["Puerro"]);
    assertEquals(sinAlerg.escrituras, []);

    const m = crearMundo({ food: FOOD }, {}, {}, {
        "POST food/create": { ok: true, status: 201, data: { id: 88, name: "Puerro" } },
        "POST recipe/create": creada,
    } as never);
    const r2 = await llamarTool(m, "guardar_receta", {
        nombre: "Sopa", pasos: ["Hervir"], crear_alimentos_faltantes: true,
        ingredientes: [{ texto: "Huevo", cantidad: 2 }, { texto: "Puerro", alergenos: [], seccion: "verdura", cantidad: 1, unidad: "ud" }],
    });
    assertEquals(r2.resultado?.isError, undefined, JSON.stringify(r2.datos));
    assertEquals(m.escrituras.map((e) => e.ruta), ["food/create", "recipe/create"]);
    assertEquals(m.escrituras[0].cuerpo, { name: "Puerro", section: "verdura", default_unit: "ud" });
    const ings = m.escrituras[1].cuerpo.ingredients as Obj[];
    assertEquals(ings.map((i) => [i.food_id, i.label, i.quantity]), [[1, "Huevo", 2], [88, "Puerro", 1]]);
    assertEquals(((r2.datos as Obj).alimentos_creados as Obj[])[0].alimento_id, 88);
});

// ── presupuesto ──

Deno.test("leer_perfil devuelve presupuesto_semanal (o null)", () => {
    const ctx = { homeId: "7", timezone: "Europe/Madrid", now: new Date("2030-01-07T10:00:00Z"), leer: () => Promise.resolve(null) };
    const con = compactarPerfil({ profile: { budget_weekly: 120.5 }, slots: [], members: [] }, ctx);
    assertEquals((con.hogar as Obj).presupuesto_semanal, 120.5);
    const sin = compactarPerfil({ profile: {}, slots: [], members: [] }, ctx);
    assertEquals((sin.hogar as Obj).presupuesto_semanal, null);
});

Deno.test("fijar_presupuesto: solo envía budget_weekly (redondeado) y devuelve el valor guardado", async () => {
    const m = crearMundo({ "meal/profile": { profile: { budget_weekly: 99.99 }, slots: [], members: [] } }, {}, {}, {
        "PATCH meal/profile": { ok: true, status: 200, data: { success: true } },
    } as never);
    const { datos } = await llamarTool(m, "fijar_presupuesto", { euros: 99.994 });
    assertEquals(m.escrituras[0].cuerpo, { budget_weekly: 99.99 });
    assertEquals((datos as Obj).presupuesto_semanal, 99.99);
    const neg = await llamarTool(m, "fijar_presupuesto", { euros: -1 });
    assert(neg.resultado?.isError === true || neg.rpc.error !== undefined);
});

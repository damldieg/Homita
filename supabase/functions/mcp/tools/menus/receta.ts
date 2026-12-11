// guardar_receta y crear_alimento. Una receta del MCP lleva pasos e ingredientes enlazados al catálogo de alimentos
// (sin enlazar el servidor no puede comprobar alergias ni generar la Compra). Los alimentos que no existen se dan de
// alta con `crear_alimento` o, si se pide con `crear_alimentos_faltantes: true`, aquí mismo; en ese caso cada
// ingrediente nuevo DEBE traer sus `alergenos` (lista vacía = ninguno): un alimento creado sin saberlo daría por buena
// una receta frente a una alergia.
import { McpServer, z } from "../../deps.ts";
import { alimentoPorNombre } from "../../../_shared/homita/alimentos.ts";
import { idReceta } from "../../../_shared/homita/idempotencia.ts";
import { arr, entero, FRANJAS, obj, str } from "../../../_shared/homita/menus.ts";
import type { Obj } from "../../../_shared/homita/menus.ts";
import { ErrorEscritura } from "../../errores.ts";
import type { Entorno } from "../../entorno.ts";
import { ANOTACIONES_ESCRITURA, AVISO_DATOS, campoHogar, campoZona, datosDe, escribirEnHogar } from "../comun.ts";
import type { EscrituraCtx } from "../comun.ts";

const MAX_PASOS = 50;
const MAX_PASO_CHARS = 500;
const MAX_INGREDIENTES = 60;
export const UNIDADES = ["g", "kg", "ml", "l", "ud", "cda", "cdta", "pizca"] as const;
const MAX_ALERGENOS = 14;

const error = (texto: string, extra: Obj = {}): Obj => ({ ok: false, error: texto, ...extra });

/** Valida y enlaza los ingredientes de entrada (alimento_id o texto exacto del catálogo; con `crearFaltantes`, crea los
 * que falten con sus alérgenos). Devuelve los ingredientes del api o un error para el modelo. */
export const prepararIngredientes = async (
    ctx: EscrituraCtx, crudos: Obj[], crearFaltantes: boolean,
): Promise<{ ingredientes: Obj[]; creados: Obj[] } | { error: Obj }> => {
    if (crudos.length === 0) {
        return { error: error("Una receta necesita ingredientes: sin ellos no se puede comprobar contra alergias ni generar la Compra. Pasa `ingredientes` con alimento_id (buscar_alimento) o texto.") };
    }
    if (crudos.length > MAX_INGREDIENTES) return { error: error(`Como máximo ${MAX_INGREDIENTES} ingredientes.`) };
    const ingredientes: Obj[] = [];
    const creados: Obj[] = [];
    const faltan: string[] = [];
    const sinAlergenos: string[] = [];
    const pendientes: { i: number; c: Obj; texto: string }[] = [];
    for (const [i, c] of crudos.entries()) {
        const donde = `ingrediente ${i + 1}`;
        const texto = str(c.texto, 120);
        const alimentoId = c.alimento_id === undefined || c.alimento_id === null ? undefined : entero(c.alimento_id);
        if (c.alimento_id !== undefined && c.alimento_id !== null && alimentoId === undefined) return { error: error(`${donde}: alimento_id no válido.`) };
        if (alimentoId === undefined && texto === undefined) return { error: error(`${donde}: pasa alimento_id (de buscar_alimento) o texto.`) };
        if (c.unidad !== undefined && !(UNIDADES as readonly string[]).includes(String(c.unidad))) return { error: error(`${donde}: unidad no válida.`) };
        if (c.cantidad !== undefined && !(typeof c.cantidad === "number" && Number.isFinite(c.cantidad) && c.cantidad >= 0)) {
            return { error: error(`${donde}: cantidad no válida.`) };
        }
        let foodId = alimentoId;
        if (foodId === undefined) {
            const hit = await alimentoPorNombre(ctx.leer, texto as string);
            if (hit === null) {
                if (!crearFaltantes) faltan.push(texto as string);
                else if (!Array.isArray(c.alergenos)) sinAlergenos.push(texto as string);
                else pendientes.push({ i: ingredientes.length, c, texto: texto as string });
                ingredientes.push({});
                continue;
            }
            foodId = hit.id as number;
        }
        ingredientes.push({ food_id: foodId });
    }
    if (faltan.length > 0) {
        return { error: error(
            `Estos ingredientes no están en el catálogo de alimentos: ${faltan.map((f) => `«${f}»`).join(", ")}. Créalos con crear_alimento (o usa un alimento_id de buscar_alimento), o repite con crear_alimentos_faltantes: true y los alérgenos de cada uno.`,
            { sin_alimento: faltan },
        ) };
    }
    if (sinAlergenos.length > 0) {
        return { error: error(
            `Para crear estos alimentos nuevos necesito sus alérgenos (alergenos: [] si no tienen ninguno): ${sinAlergenos.map((f) => `«${f}»`).join(", ")}. No los invento: sin ellos no se pueden comprobar las alergias.`,
            { sin_alergenos: sinAlergenos },
        ) };
    }
    for (const p of pendientes) {
        const r = await crearAlimento(ctx, { nombre: p.texto, alergenos: p.c.alergenos, seccion: p.c.seccion, unidad: p.c.unidad });
        if (r.ok !== true) return { error: error(`No he podido crear el alimento «${p.texto}»: ${String(r.error ?? "error")}`) };
        creados.push({ nombre: r.nombre, alimento_id: r.alimento_id, creado: r.creado });
        ingredientes[p.i] = { food_id: r.alimento_id };
    }
    return {
        ingredientes: ingredientes.map((ing, i) => {
            const c = crudos[i];
            const texto = str(c.texto, 120);
            return {
                ...ing,
                ...(texto !== undefined ? { label: texto } : {}),
                ...(c.cantidad !== undefined ? { quantity: c.cantidad } : {}),
                ...(c.unidad !== undefined ? { unit: c.unidad } : {}),
                ...(c.opcional === true ? { optional: true } : {}),
            };
        }),
        creados,
    };
};

/** Pasos de entrada validados, o un error para el modelo. */
export const prepararPasos = (crudo: unknown): { pasos: string[] } | { error: Obj } => {
    const pasos = arr(crudo).map((p) => str(p, MAX_PASO_CHARS + 1));
    if (pasos.length === 0) return { error: error("Una receta necesita pasos: añade al menos uno (un texto por paso).") };
    if (pasos.length > MAX_PASOS || pasos.some((p) => p === undefined || p.length > MAX_PASO_CHARS)) {
        return { error: error(`Los pasos deben ser textos de hasta ${MAX_PASO_CHARS} caracteres, como máximo ${MAX_PASOS}.`) };
    }
    return { pasos: pasos as string[] };
};

/** Receta del api en la forma del MCP. */
export const recetaMcp = (receta: Obj): Obj => ({
    receta_id: receta.id ?? null,
    nombre: receta.name ?? null,
    raciones: receta.servings ?? null,
    minutos: receta.minutes ?? null,
    franjas: arr(receta.slots),
    pasos: arr(receta.steps),
    ingredientes: arr(receta.ingredients).map(obj).map((i) => ({
        alimento_id: i.food_id ?? null, texto: i.label ?? null, cantidad: i.quantity ?? null, unidad: i.unit ?? null, opcional: i.optional === true,
    })),
    alergenos: arr(receta.allergens),
    precargada: receta.home_id === null,
    ...(receta.source_recipe_id !== undefined && receta.source_recipe_id !== null ? { copia_de: receta.source_recipe_id } : {}),
});

/** `guardar_receta`: validación y mapeo (alimento_id -> food_id; texto -> alimento exacto del catálogo) y alta. */
export const guardarReceta = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const nombre = str(a.nombre, 120);
    if (nombre === undefined) return error("La receta necesita un nombre.");
    const pp = prepararPasos(a.pasos);
    if ("error" in pp) return pp.error;
    const pi = await prepararIngredientes(ctx, arr(a.ingredientes).map(obj), a.crear_alimentos_faltantes === true);
    if ("error" in pi) return pi.error;
    const franjas = arr(a.franjas).filter((f): f is string => typeof f === "string" && (FRANJAS as readonly string[]).includes(f));
    const cuerpo: Obj = {
        name: nombre, servings: entero(a.raciones) ?? 4, steps: pp.pasos, ingredients: pi.ingredientes, origin: "kito",
        ...(entero(a.minutos) !== undefined ? { minutes: entero(a.minutos) } : {}),
        ...(franjas.length > 0 ? { slots: franjas } : {}),
    };
    cuerpo.client_request_id = await idReceta(ctx.uid, ctx.homeId, cuerpo);
    let receta: Obj;
    try {
        receta = obj(datosDe(await ctx.escribir("POST", "recipe/create", cuerpo)));
    } catch (e) {
        if (e instanceof ErrorEscritura && e.status === 400) {
            return error("No se ha podido guardar la receta: revisa que cada alimento_id sea del catálogo del hogar (buscar_alimento), y las cantidades y unidades.");
        }
        throw e;
    }
    const r = recetaMcp(receta);
    return {
        ok: true,
        receta_id: r.receta_id,
        nombre: r.nombre ?? nombre,
        ingredientes: r.ingredientes,
        alergenos: r.alergenos,
        ...(pi.creados.length > 0 ? { alimentos_creados: pi.creados } : {}),
        nota: "Guardar la misma receta otra vez no la duplica.",
    };
};

/** `crear_alimento`: reutiliza el que ya existe con ese nombre; si no, lo crea. */
export const crearAlimento = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const nombre = str(a.nombre, 120);
    if (nombre === undefined) return error("El alimento necesita un nombre.");
    const existente = await alimentoPorNombre(ctx.leer, nombre);
    if (existente !== null) return { ok: true, alimento_id: existente.id, nombre: existente.name, creado: false };
    if (a.unidad !== undefined && !(UNIDADES as readonly string[]).includes(String(a.unidad))) return error("Unidad no válida.");
    const alergenos = arr(a.alergenos).map((x) => str(x, 40));
    if (alergenos.length > MAX_ALERGENOS || alergenos.some((x) => x === undefined)) return error("Los alérgenos son textos cortos (como máximo 14).");
    const cuerpo: Obj = {
        name: nombre,
        ...(str(a.seccion, 40) !== undefined ? { section: str(a.seccion, 40) } : {}),
        ...(a.unidad !== undefined ? { default_unit: a.unidad } : {}),
        ...(alergenos.length > 0 ? { allergens: alergenos } : {}),
    };
    const r = await ctx.escribir("POST", "food/create", cuerpo);
    if (!r.ok) {
        // Carrera: otro lo creó entre la búsqueda y el alta (índice único por hogar y nombre) -> se reutiliza.
        if (r.status === 400) {
            const ya = await alimentoPorNombre(ctx.leer, nombre);
            if (ya !== null) return { ok: true, alimento_id: ya.id, nombre: ya.name, creado: false };
        }
        datosDe(r);
    }
    const creado = obj(r.data);
    return { ok: true, alimento_id: creado.id ?? null, nombre: creado.name ?? nombre, creado: true };
};

export const registrarReceta = (server: McpServer, env: Entorno): void => {
    server.registerTool("guardar_receta", {
        title: "Guardar una receta",
        description:
            `Guarda una receta nueva en el recetario del hogar. Obligatorios: nombre, pasos (al menos uno) e ingredientes (al menos uno). Cada ingrediente lleva alimento_id (de buscar_alimento) o texto: con texto solo se enlaza si coincide exactamente con un alimento del catálogo; si no existe, devuelve error y debes crearlo antes con crear_alimento, o pasa crear_alimentos_faltantes: true y, en cada ingrediente nuevo, sus alergenos (lista vacía si no tiene ninguno; no los inventes) y se crean solos. Úsala también para platos de fuera o inventados que quieras poner en el menú: guárdalos aquí ANTES de guardar_borrador, para que la Compra los incluya. Guardar dos veces la misma receta no la duplica. Devuelve receta_id para usarlo en guardar_borrador. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            nombre: z.string().describe("Nombre de la receta."),
            raciones: z.number().int().positive().optional().describe("Raciones (por defecto 4)."),
            minutos: z.number().int().positive().optional().describe("Tiempo total de preparación."),
            franjas: z.array(z.enum(FRANJAS)).optional().describe("Franjas en las que encaja."),
            pasos: z.array(z.string()).describe("Pasos de la receta, uno por elemento. Obligatorio, al menos uno."),
            ingredientes: z.array(z.object({
                alimento_id: z.number().int().positive().optional().describe("Id de buscar_alimento."),
                texto: z.string().optional().describe("Nombre del alimento; se enlaza solo si coincide exactamente con el catálogo."),
                cantidad: z.number().nonnegative().optional(),
                unidad: z.enum(UNIDADES).optional(),
                opcional: z.boolean().optional().describe("Solo para extras o guarniciones prescindibles, nunca el ingrediente que da nombre al plato. Sale en la Compra marcado como opcional."),
                alergenos: z.array(z.string()).optional().describe("Solo para un alimento nuevo con crear_alimentos_faltantes: sus alérgenos ([] = ninguno)."),
                seccion: z.string().optional().describe("Solo para un alimento nuevo: sección de la compra."),
            })).describe("Ingredientes. Obligatorio, al menos uno."),
            crear_alimentos_faltantes: z.boolean().optional().describe("true: crea en el catálogo los ingredientes de texto que no existan (cada uno con sus alergenos)."),
        }),
        annotations: ANOTACIONES_ESCRITURA,
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => guardarReceta(ctx, resto)));

    server.registerTool("crear_alimento", {
        title: "Crear un alimento",
        description:
            `Da de alta un alimento en el catálogo del hogar (para usarlo como ingrediente o en la Compra). Si ya existe uno con ese nombre lo reutiliza (creado: false) y no duplica. Devuelve alimento_id. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            nombre: z.string().describe("Nombre del alimento."),
            seccion: z.string().optional().describe("Sección de la compra (por defecto «otros»)."),
            unidad: z.enum(UNIDADES).optional().describe("Unidad por defecto (g si se omite)."),
            alergenos: z.array(z.string()).optional().describe("Alérgenos que contiene (textos cortos, como los de buscar_alimento)."),
        }),
        annotations: ANOTACIONES_ESCRITURA,
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => crearAlimento(ctx, resto)));
};

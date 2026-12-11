// leer_receta, editar_receta y borrar_receta. Las recetas precargadas (comunes, sin hogar) no se editan ni se borran:
// editar una precargada crea antes su copia en el hogar (POST recipe/copy, la misma que usa el menú) y edita la copia.
// Borrar pide confirmación como los borrar_* de organizar: primera llamada sin `confirmado`.
import { McpServer, z } from "../../deps.ts";
import { arr, entero, FRANJAS, obj, str } from "../../../_shared/homita/menus.ts";
import type { Obj } from "../../../_shared/homita/menus.ts";
import { ErrorApi } from "../../errores.ts";
import type { Entorno } from "../../entorno.ts";
import {
    ANOTACIONES_ESCRITURA, ANOTACIONES_LECTURA, AVISO_DATOS, campoHogar, campoZona, datosDe, escribirEnHogar, leerEnHogar,
} from "../comun.ts";
import type { EscrituraCtx } from "../comun.ts";
import type { Leer } from "../../../_shared/homita/tipos.ts";
import { campoConfirmado } from "../organizar/comun.ts";
import { prepararIngredientes, prepararPasos, recetaMcp, UNIDADES } from "./receta.ts";

const error = (texto: string, extra: Obj = {}): Obj => ({ ok: false, error: texto, ...extra });

/** Detalle de una receta del hogar o precargada; `null` si no existe o no es visible. */
const detalle = async (leer: Leer, id: number): Promise<Obj | null> => {
    try {
        return obj(await leer("recipe/detail", { id: String(id) }));
    } catch (e) {
        if (e instanceof ErrorApi && (e.status === 404 || e.status === 400)) return null;
        throw e;
    }
};

export const leerReceta = async (leer: Leer, a: Obj): Promise<Obj> => {
    const id = entero(a.receta_id);
    if (id === undefined) return { error: "receta_id no válido (sale de buscar_recetas, leer_semana o guardar_receta)." };
    const r = await detalle(leer, id);
    if (r === null) return { error: "Esa receta no existe o no es de este hogar." };
    return {
        ...recetaMcp(r),
        ...(r.home_id === null ? { nota: "Es una receta precargada: se puede usar tal cual en el menú; si la editas se crea una copia en el hogar." } : {}),
    };
};

export const editarReceta = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const id = entero(a.receta_id);
    if (id === undefined) return error("receta_id no válido.");
    const actual = await detalle(ctx.leer, id);
    if (actual === null) return error("Esa receta no existe o no es de este hogar.");
    const cuerpo: Obj = {};
    if (a.nombre !== undefined) {
        const nombre = str(a.nombre, 120);
        if (nombre === undefined) return error("El nombre no puede estar vacío (máximo 120 caracteres).");
        cuerpo.name = nombre;
    }
    if (a.raciones !== undefined) cuerpo.servings = entero(a.raciones);
    if (a.minutos !== undefined) cuerpo.minutes = a.minutos === null ? null : entero(a.minutos);
    if (a.franjas !== undefined) cuerpo.slots = arr(a.franjas).filter((f) => (FRANJAS as readonly string[]).includes(String(f)));
    if (a.pasos !== undefined) {
        const pp = prepararPasos(a.pasos);
        if ("error" in pp) return pp.error;
        cuerpo.steps = pp.pasos;
    }
    let creados: Obj[] = [];
    if (a.ingredientes !== undefined) {
        const pi = await prepararIngredientes(ctx, arr(a.ingredientes).map(obj), a.crear_alimentos_faltantes === true);
        if ("error" in pi) return pi.error;
        cuerpo.ingredients = pi.ingredientes;
        creados = pi.creados;
    }
    if (Object.keys(cuerpo).length === 0) return error("No has pasado nada que cambiar (nombre, raciones, minutos, franjas, pasos o ingredientes).");
    // Precargada: se edita su copia del hogar (la crea si no existe).
    let objetivo = id;
    let copiada = false;
    if (actual.home_id === null) {
        const copia = obj(datosDe(await ctx.escribir("POST", "recipe/copy", { id })));
        objetivo = entero(copia.id) ?? id;
        copiada = true;
    }
    const r = obj(datosDe(await ctx.escribir("PATCH", "recipe/update", { id: objetivo, ...cuerpo })));
    return {
        ok: true,
        ...recetaMcp(r),
        ...(creados.length > 0 ? { alimentos_creados: creados } : {}),
        ...(copiada
            ? { aviso: `Era una receta precargada: he guardado los cambios en su copia del hogar (receta_id ${objetivo}). Usa ese id a partir de ahora.` }
            : { nota: "Las casillas del menú que ya usan esta receta verán los cambios (y la Compra, si el menú está aceptado, al sincronizarse)." }),
    };
};

export const borrarReceta = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const id = entero(a.receta_id);
    if (id === undefined) return error("receta_id no válido.");
    const actual = await detalle(ctx.leer, id);
    if (actual === null) return { ok: true, ya_estaba: true, hecho: "Ya no existe." };
    if (actual.home_id === null) return error("Es una receta precargada: no se puede borrar. Si no la quieren, simplemente no la uses.");
    const nombre = str(actual.name, 120) ?? "";
    if (a.confirmado !== true) {
        return {
            ejecutado: false,
            requiere_confirmacion: true,
            se_borraria: `la receta «${nombre}» (los menús que la usan conservan el nombre del plato, pero pierden sus ingredientes para la Compra)`,
            mensaje: "No se ha borrado nada. Cuéntale a la persona lo que se borraría y pregúntale si quiere hacerlo; solo si dice que sí, vuelve a llamar con confirmado: true.",
        };
    }
    datosDe(await ctx.escribir("DELETE", "recipe/delete", { id }));
    return { ok: true, hecho: `He borrado la receta «${nombre}».`, receta_id: id };
};

const INGREDIENTE = z.object({
    alimento_id: z.number().int().positive().optional().describe("Id de buscar_alimento."),
    texto: z.string().optional().describe("Nombre del alimento; se enlaza solo si coincide exactamente con el catálogo."),
    cantidad: z.number().nonnegative().optional(),
    unidad: z.enum(UNIDADES).optional(),
    opcional: z.boolean().optional().describe("Solo para extras o guarniciones prescindibles, nunca el ingrediente que da nombre al plato. Sale en la Compra marcado como opcional."),
    alergenos: z.array(z.string()).optional().describe("Solo para un alimento nuevo con crear_alimentos_faltantes: sus alérgenos ([] = ninguno)."),
    seccion: z.string().optional().describe("Solo para un alimento nuevo: sección de la compra."),
});

export const registrarRecetasGestion = (server: McpServer, env: Entorno): void => {
    server.registerTool("leer_receta", {
        title: "Leer una receta",
        description:
            `Una receta completa por receta_id: raciones, minutos, franjas, pasos, ingredientes (con alimento_id, cantidad y unidad) y alérgenos. Dice si es precargada. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            receta_id: z.number().int().positive().describe("Id de la receta (buscar_recetas, leer_semana o guardar_receta)."),
        }),
        annotations: ANOTACIONES_LECTURA,
    }, ({ hogar, timezone, ...resto }) => leerEnHogar(env, { hogar, timezone }, (ctx) => leerReceta(ctx.leer!, resto)));

    server.registerTool("editar_receta", {
        title: "Editar una receta",
        description:
            `Cambia una receta: pasa receta_id y solo lo que cambia (nombre, raciones, minutos, franjas, pasos o ingredientes). Los pasos y los ingredientes, si vienen, REEMPLAZAN la lista entera: léela antes con leer_receta. Ingredientes como en guardar_receta (con crear_alimentos_faltantes y sus alérgenos si hay alimentos nuevos). Una receta precargada no se edita: se crea su copia en el hogar, se edita la copia y se devuelve su nuevo receta_id. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            receta_id: z.number().int().positive(),
            nombre: z.string().optional(),
            raciones: z.number().int().positive().optional(),
            minutos: z.number().int().positive().nullable().optional().describe("null quita el tiempo."),
            franjas: z.array(z.enum(FRANJAS)).optional(),
            pasos: z.array(z.string()).optional().describe("Lista completa de pasos (reemplaza la actual)."),
            ingredientes: z.array(INGREDIENTE).optional().describe("Lista completa de ingredientes (reemplaza la actual)."),
            crear_alimentos_faltantes: z.boolean().optional(),
        }),
        annotations: ANOTACIONES_ESCRITURA,
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => editarReceta(ctx, resto)));

    server.registerTool("borrar_receta", {
        title: "Borrar una receta",
        description:
            `BORRA una receta del recetario del hogar (las precargadas no se borran). Primera llamada SIN confirmado: no borra y te dice qué se borraría; cuéntaselo a la persona, espera un sí explícito y solo entonces repite con confirmado: true. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            receta_id: z.number().int().positive(),
            confirmado: campoConfirmado,
        }),
        annotations: { ...ANOTACIONES_ESCRITURA, destructiveHint: true },
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => borrarReceta(ctx, resto)));
};

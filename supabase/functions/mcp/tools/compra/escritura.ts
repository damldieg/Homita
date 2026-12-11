// apuntar_compra, marcar_comprado, editar_articulo_compra, quitar_articulo_compra y regenerar_compra. Solo lo que la
// persona pide: los ingredientes del menú entran solos en la Compra al aceptarlo. Éxito parcial: cada artículo va por
// separado y se informa de los que fallan. 0061: una línea por alimento (apuntar el mismo alimento suma en su línea).
import { McpServer, z } from "../../deps.ts";
import { idCompra } from "../../../_shared/homita/idempotencia.ts";
import { arr, entero, norm, obj, str } from "../../../_shared/homita/menus.ts";
import type { Obj } from "../../../_shared/homita/menus.ts";
import { textoDeEscritura } from "../../errores.ts";
import type { Entorno } from "../../entorno.ts";
import { ANOTACIONES_ESCRITURA, AVISO_DATOS, campoHogar, campoZona, escribirEnHogar } from "../comun.ts";
import type { EscrituraCtx } from "../comun.ts";

const MAX_ARTICULOS = 20;
const MAX_ITEMS = 50;
/** Claves distintas que se prueban para un mismo artículo si el anterior ya no existe o no está pendiente. */
const MAX_INTENTOS = 5;
const UNIDADES = ["g", "kg", "ml", "l", "ud", "cda", "cdta", "pizca", "bote", "cabeza", "manojo", "paquete"] as const;
const ESTADOS = ["pending", "checked", "skipped"] as const;

/** Fecha local (AAAA-MM-DD) de ahora en la zona del usuario: la «ventana» de idempotencia de la compra. */
const diaLocal = (ctx: EscrituraCtx): string => ctx.now.toLocaleDateString("sv-SE", { timeZone: ctx.timezone });

const texto = (r: { status: number; error?: string }): string => textoDeEscritura(r.status, r.error);

/** `apuntar_compra`: hasta 20 artículos; mismo artículo (mismo contenido) el mismo día local = un solo apunte mientras siga pendiente; si se borró o se marcó, se apunta de nuevo. */
export const apuntarCompra = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const lista = arr(a.articulos).map(obj);
    if (lista.length === 0) return { ok: false, error: "Pasa al menos un artículo." };
    if (lista.length > MAX_ARTICULOS) return { ok: false, error: `Como máximo ${MAX_ARTICULOS} artículos por llamada.` };
    const dia = diaLocal(ctx);
    const apuntados: Obj[] = [];
    const fallos: string[] = [];
    for (const [i, art] of lista.entries()) {
        const etiqueta = str(art.etiqueta, 120);
        const alimentoId = art.alimento_id === undefined || art.alimento_id === null ? undefined : entero(art.alimento_id);
        const donde = etiqueta !== undefined ? `«${etiqueta}»` : `artículo ${i + 1}`;
        if (art.alimento_id !== undefined && art.alimento_id !== null && alimentoId === undefined) {
            fallos.push(`${donde}: alimento_id no válido`);
            continue;
        }
        if (etiqueta === undefined && alimentoId === undefined) {
            fallos.push(`${donde}: pasa etiqueta o alimento_id`);
            continue;
        }
        if (art.unidad !== undefined && !(UNIDADES as readonly string[]).includes(String(art.unidad))) {
            fallos.push(`${donde}: unidad no válida`);
            continue;
        }
        if (art.cantidad !== undefined && !(typeof art.cantidad === "number" && Number.isFinite(art.cantidad) && art.cantidad >= 0)) {
            fallos.push(`${donde}: cantidad no válida`);
            continue;
        }
        const cuerpo: Obj = {
            ...(etiqueta !== undefined ? { label: etiqueta } : {}),
            ...(alimentoId !== undefined ? { food_id: alimentoId } : {}),
            ...(art.cantidad !== undefined ? { quantity: art.cantidad } : {}),
            ...(art.unidad !== undefined ? { unit: art.unidad } : {}),
        };
        // La clave sale del contenido (etiqueta normalizada, alimento, cantidad y unidad) y del día. Un reintento
        // idéntico devuelve el mismo artículo; pero si ese artículo ya no existe (404) o ya no está pendiente (se marcó
        // comprado o «ya lo tengo»), devolverlo sería decirle al cliente que quedó apuntado cuando no es así: se
        // vuelve a crear con la clave siguiente (`intento`), que también es determinista.
        const contenido = {
            e: etiqueta === undefined ? null : norm(etiqueta), a: alimentoId ?? null, c: art.cantidad ?? null, u: art.unidad ?? null,
        };
        let r: { ok: boolean; status: number; data: unknown; error?: string } = { ok: false, status: 500, data: null };
        for (let intento = 0; intento < MAX_INTENTOS; intento++) {
            cuerpo.client_request_id = await idCompra(ctx.uid, ctx.homeId, dia, intento === 0 ? contenido : { ...contenido, intento });
            r = await ctx.escribir("POST", "shopping/item/create", cuerpo);
            const viejo = r.ok && obj(r.data).state !== undefined && obj(r.data).state !== "pending";
            if (!(viejo || r.status === 404 || (r.status === 500 && r.error === "Not Found"))) break;
        }
        if (r.ok) {
            const d = obj(r.data);
            apuntados.push({ item_id: d.id ?? null, etiqueta: d.label ?? etiqueta ?? null });
        } else {
            fallos.push(`${donde}: ${texto(r)}`);
        }
    }
    const valor: Obj = { ok: fallos.length === 0, apuntados, ...(fallos.length > 0 ? { fallos } : {}) };
    // Si no se apuntó nada, es un error de herramienta.
    return apuntados.length === 0 ? { ...valor, error: fallos.join("; ") } : valor;
};

/** `marcar_comprado`: marca, desmarca (pending) o «ya lo tengo» (skipped). Idempotente por naturaleza. */
export const marcarComprado = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const ids = arr(a.item_ids).map(entero);
    if (ids.length === 0) return { ok: false, error: "Pasa al menos un artículo (item_ids de ver_compra)." };
    if (ids.length > MAX_ITEMS) return { ok: false, error: `Como máximo ${MAX_ITEMS} artículos por llamada.` };
    if (ids.some((n) => n === undefined)) return { ok: false, error: "item_ids debe ser una lista de ids numéricos de ver_compra." };
    const estado = String(a.estado);
    if (!(ESTADOS as readonly string[]).includes(estado)) return { ok: false, error: "estado debe ser checked, pending o skipped." };
    const actualizados: number[] = [];
    const fallos: { item_id: number; error: string }[] = [];
    for (const id of [...new Set(ids as number[])]) {
        const r = await ctx.escribir("PATCH", "shopping/item/check", { id, state: estado });
        if (r.ok) actualizados.push(id);
        else fallos.push({ item_id: id, error: texto(r) });
    }
    const valor: Obj = { ok: fallos.length === 0, estado, actualizados, ...(fallos.length > 0 ? { fallos } : {}) };
    return actualizados.length === 0 ? { ...valor, error: fallos.map((f) => `${f.item_id}: ${f.error}`).join("; ") } : valor;
};

const ESTADO_ES: Record<string, string> = { pending: "pendiente", checked: "comprado", skipped: "ya lo tengo" };

/** Resumen de un artículo devuelto por el api (fn_shopping_item_json). */
const resumen = (d: Obj): Obj => ({
    item_id: d.id ?? null, articulo: d.label ?? null, cantidad: d.quantity ?? null, unidad: d.unit ?? null,
    estado: typeof d.state === "string" ? (ESTADO_ES[d.state] ?? d.state) : null,
});

/** `editar_articulo_compra`: corrige cantidad (con unidad) y/o etiqueta de un artículo, sin crear líneas nuevas. */
export const editarArticulo = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const id = entero(a.item_id);
    if (id === undefined) return { ok: false, error: "Pasa item_id (de ver_compra)." };
    const etiqueta = a.etiqueta === undefined ? undefined : str(a.etiqueta, 120);
    if (a.etiqueta !== undefined && (etiqueta === undefined || etiqueta.trim() === "")) return { ok: false, error: "etiqueta no válida." };
    const tieneCantidad = a.cantidad !== undefined && a.cantidad !== null;
    if (tieneCantidad && !(typeof a.cantidad === "number" && Number.isFinite(a.cantidad) && a.cantidad >= 0)) {
        return { ok: false, error: "cantidad no válida." };
    }
    if (a.unidad !== undefined && !(UNIDADES as readonly string[]).includes(String(a.unidad))) return { ok: false, error: "unidad no válida." };
    if (a.unidad !== undefined && !tieneCantidad) return { ok: false, error: "La unidad va con la cantidad: pasa también cantidad." };
    if (!tieneCantidad && etiqueta === undefined) return { ok: false, error: "No has pasado nada que cambiar (cantidad, unidad o etiqueta)." };
    const cuerpo: Obj = {
        id, ...(tieneCantidad ? { quantity: a.cantidad } : {}), ...(a.unidad !== undefined ? { unit: a.unidad } : {}),
        ...(etiqueta !== undefined ? { label: etiqueta.trim() } : {}),
    };
    const r = await ctx.escribir("PATCH", "shopping/item/update", cuerpo);
    if (!r.ok) return { ok: false, error: texto(r) };
    return {
        ok: true, articulo: resumen(obj(r.data)),
        ...(tieneCantidad ? { nota: "La cantidad queda fijada a mano: si cambia el menú, esta línea ya no se recalcula sola." } : {}),
    };
};

/** `quitar_articulo_compra`: quita artículos de la lista (no es «ya lo tengo»). */
export const quitarArticulos = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const ids = arr(a.item_ids).map(entero);
    if (ids.length === 0) return { ok: false, error: "Pasa al menos un artículo (item_ids de ver_compra)." };
    if (ids.length > MAX_ITEMS) return { ok: false, error: `Como máximo ${MAX_ITEMS} artículos por llamada.` };
    if (ids.some((n) => n === undefined)) return { ok: false, error: "item_ids debe ser una lista de ids numéricos de ver_compra." };
    const quitados: number[] = [];
    const fallos: { item_id: number; error: string }[] = [];
    for (const id of [...new Set(ids as number[])]) {
        const r = await ctx.escribir("DELETE", "shopping/item/delete", { id });
        if (r.ok) quitados.push(id);
        else fallos.push({ item_id: id, error: texto(r) });
    }
    const valor: Obj = { ok: fallos.length === 0, quitados, ...(fallos.length > 0 ? { fallos } : {}) };
    return quitados.length === 0 ? { ...valor, error: fallos.map((f) => `${f.item_id}: ${f.error}`).join("; ") } : valor;
};

const lineas = (v: unknown): Obj[] => arr(v).map(obj).map((x) => ({ item_id: x.id ?? null, articulo: x.label ?? null, cantidad: x.quantity ?? null, unidad: x.unit ?? null }));

/** `regenerar_compra`: rehace la Compra del menú. Sin `confirmado` solo dice qué cambiaría. */
export const regenerarCompra = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const quitarManuales = a.quitar_manuales_duplicados === true;
    const confirmado = a.confirmado === true;
    const r = await ctx.escribir("POST", "shopping/regenerate", { drop_manual: quitarManuales, dry_run: !confirmado });
    if (!r.ok) return { ok: false, error: texto(r) };
    const d = obj(r.data);
    const base: Obj = {
        ya_lo_tengo_del_menu: lineas(d.skipped),
        editados_a_mano: lineas(d.edited),
        manuales_duplicados: lineas(d.manual_duplicates),
    };
    if (!confirmado) {
        return {
            ok: true, confirmado: false, ...base,
            mensaje: "No se ha cambiado nada. Al rehacer, las líneas del menú marcadas «ya lo tengo» y las editadas a mano vuelven a su cantidad calculada" +
                (quitarManuales ? " y se quitan los manuales duplicados" : " (los manuales duplicados se quedan; pasa quitar_manuales_duplicados: true para quitarlos)") +
                ". Lo comprado y lo quitado no se toca. Cuéntaselo a la persona y, solo si dice que sí, repite con confirmado: true.",
        };
    }
    return { ok: true, confirmado: true, ...base, manuales_quitados: d.manual_dropped === true, sincronizacion: d.sync ?? null };
};

export const registrarCompraEscritura = (server: McpServer, env: Entorno): void => {
    server.registerTool("apuntar_compra", {
        title: "Apuntar en la compra",
        description:
            `Apunta artículos sueltos en la Compra del hogar (hasta ${MAX_ARTICULOS}). Úsala solo si la persona lo pide («apunta leche y huevos»): los ingredientes del menú entran solos al aceptarlo. Cada artículo lleva etiqueta o alimento_id. Hay una sola línea por alimento: si ya está pendiente en la lista (del menú o a mano), la cantidad se SUMA a esa línea (convirtiendo unidades si se puede) y no se crea otra. Para CORREGIR una cantidad no uses esto: usa editar_articulo_compra. Reintentar es seguro dentro del mismo día (no suma dos veces). Si algunos fallan, devuelve los apuntados y los fallos. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            articulos: z.array(z.object({
                etiqueta: z.string().optional().describe("Nombre del artículo (obligatorio si no hay alimento_id)."),
                alimento_id: z.number().int().positive().optional().describe("Id de buscar_alimento."),
                cantidad: z.number().nonnegative().optional(),
                unidad: z.enum(UNIDADES).optional(),
            })).describe(`1 a ${MAX_ARTICULOS} artículos.`),
        }),
        annotations: ANOTACIONES_ESCRITURA,
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => apuntarCompra(ctx, resto)));

    server.registerTool("marcar_comprado", {
        title: "Marcar artículos de la compra",
        description:
            `Marca artículos de la Compra como comprados (checked), los desmarca (pending) o los da por tenidos (skipped, «ya lo tengo»: solo si la persona dice que ya lo tiene en casa). item_ids salen de ver_compra (hasta ${MAX_ITEMS}). Para corregir una cantidad usa editar_articulo_compra y para quitar algo de la lista quitar_articulo_compra; no uses skipped para eso. Repetirlo es seguro. Si algunos fallan, devuelve los actualizados y los fallos. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            item_ids: z.array(z.number().int().positive()).describe(`Ids de artículos de ver_compra (1 a ${MAX_ITEMS}).`),
            estado: z.enum(ESTADOS).describe("checked = comprado; pending = desmarcar; skipped = ya lo tengo."),
        }),
        annotations: { ...ANOTACIONES_ESCRITURA, idempotentHint: true },
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => marcarComprado(ctx, resto)));

    server.registerTool("editar_articulo_compra", {
        title: "Corregir un artículo de la compra",
        description:
            `Corrige un artículo de la Compra (item_id de ver_compra): cantidad (con unidad si cambia) y/o etiqueta. No crea líneas nuevas. Una cantidad corregida queda fijada a mano: si luego cambia el menú, esa línea ya no se recalcula sola. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            item_id: z.number().int().positive().describe("Id del artículo (ver_compra)."),
            cantidad: z.number().nonnegative().optional(),
            unidad: z.enum(UNIDADES).optional().describe("Solo con cantidad."),
            etiqueta: z.string().optional().describe("Nuevo nombre del artículo."),
        }),
        annotations: { ...ANOTACIONES_ESCRITURA, idempotentHint: true },
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => editarArticulo(ctx, resto)));

    server.registerTool("quitar_articulo_compra", {
        title: "Quitar artículos de la compra",
        description:
            `Quita artículos de la lista de la Compra (item_ids de ver_compra, hasta ${MAX_ITEMS}) cuando la persona pide quitarlos. No es «ya lo tengo»: un artículo del menú quitado desaparece de la lista sin marcarse y la sincronización no lo vuelve a poner; uno apuntado a mano se borra. Repetirlo es seguro. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            item_ids: z.array(z.number().int().positive()).describe(`Ids de artículos de ver_compra (1 a ${MAX_ITEMS}).`),
        }),
        annotations: { ...ANOTACIONES_ESCRITURA, destructiveHint: true, idempotentHint: true },
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => quitarArticulos(ctx, resto)));

    server.registerTool("regenerar_compra", {
        title: "Rehacer la compra del menú",
        description:
            `Rehace la Compra a partir de los menús aceptados: las líneas del menú marcadas «ya lo tengo» y las corregidas a mano vuelven a su cantidad calculada (raciones, sobras y una línea por alimento); con quitar_manuales_duplicados quita además los artículos apuntados a mano del mismo alimento que una línea del menú. Lo comprado y lo quitado no se toca. Primera llamada SIN confirmado: no cambia nada y dice qué cambiaría; cuéntaselo a la persona y solo con su sí repite con confirmado: true. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            quitar_manuales_duplicados: z.boolean().optional().describe("true para quitar también los manuales que duplican una línea del menú."),
            confirmado: z.boolean().optional().describe("Déjalo sin poner la primera vez (solo dice qué cambiaría). true solo con el sí de la persona."),
        }),
        annotations: { ...ANOTACIONES_ESCRITURA, destructiveHint: true },
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => regenerarCompra(ctx, resto)));
};

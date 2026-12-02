// Catálogo de tipos de calendario (GET /calendar/type, 0056). Se lee una vez por petición con el lector del
// contexto (RLS, mismo hogar) y se usa para validar `tipo`, pedir los obligatorios del tipo y resolver sus
// defaults. Los helpers de plantilla y defaults son el espejo en TS de `fn_calendar_defaults` y
// `fn_render_event_title` (0056), para no duplicar el catálogo ni su lógica.
import type { Obj, OrgCtx } from "./tipos.ts";

/** Fila del catálogo (`calendar_type`): `code`, nombre, defaults, fields y metadatos. */
export interface FilaTipo {
    code: string;
    name?: string;
    icon?: string;
    color?: string;
    defaults?: Obj;
    fields?: Obj[];
    sort?: number;
}

/** `true` si el tipo no es el general: un calendario «tipado» (p. ej. `birthday`). */
export const esTipo = (tipo: unknown): boolean =>
    typeof tipo === "string" && tipo !== "" && tipo !== "general";

/** Claves obligatorias de los `fields` del tipo (p. ej. birthday → `["name"]`). El marcador `end_date`
 *  (fin por tipo, 0058) no es un detail: se excluye siempre, aunque trajera `required` heredado. */
export const camposRequeridos = (tipo: FilaTipo | undefined): string[] =>
    (tipo?.fields ?? [])
        .filter((f): f is Obj =>
            f !== null && typeof f === "object" && f.required === true && f.type !== "end_date")
        .map((f) => String(f.key));

/** Defaults efectivos: los del catálogo con los del calendario encima (espejo de `fn_calendar_defaults`). */
export const defaultsDe = (tipo: FilaTipo | undefined, calDefaults: Obj | undefined): Obj => ({
    ...(tipo?.defaults ?? {}),
    ...(calDefaults ?? {}),
});

/** `repetir` en español → `recurrence` del api (`''` = nunca, borra la serie). */
export const repetirA = (repetir: unknown): "yearly" | "monthly" | "" | undefined => {
    if (repetir === "anual") return "yearly";
    if (repetir === "mensual") return "monthly";
    if (repetir === "nunca") return "";
    return undefined;
};

/** Tipos del catálogo como lista `code: nombre` (p. ej. `birthday: Cumpleaños`); vacío si no hay catálogo. */
export const descripcionTipos = (catalogo: FilaTipo[] | null | undefined): string =>
    (catalogo ?? []).map((t) => `${t.code}: ${String(t.name ?? t.code)}`).join(", ");

/** Título desde la plantilla del tipo: `{clave}` → `details.clave` (texto, número o booleano; si no, '') y,
 *  desde 0058, `{clave.name}` → nombre de la persona `details.clave` (si es un id; `nombres` lo resuelve y
 *  sin él queda ''). Resultado vacío → `null` (espejo de `fn_render_event_title`). */
export const renderTitulo = (
    template: string | null | undefined,
    details: Obj,
    nombres?: Record<string, string>,
): string | null => {
    if (template === null || template === undefined) return null;
    let out = template;
    for (const clave of new Set([...template.matchAll(/\{([A-Za-z0-9_]+)\}/g)].map((m) => m[1]))) {
        const v = details[clave];
        const rep = typeof v === "string" || typeof v === "number" || typeof v === "boolean" ? String(v) : "";
        out = out.split(`{${clave}}`).join(rep);
    }
    for (const clave of new Set([...template.matchAll(/\{([A-Za-z0-9_]+)\.name\}/g)].map((m) => m[1]))) {
        const v = details[clave];
        const rep = typeof v === "number" ? (nombres?.[String(v)] ?? "") : "";
        out = out.split(`{${clave}.name}`).join(rep);
    }
    const t = out.trim();
    return t === "" ? null : t;
};

const cache = new WeakMap<OrgCtx, Promise<FilaTipo[] | null>>();

const calcular = async (c: OrgCtx): Promise<FilaTipo[] | null> => {
    if (!c.leer) return null;
    const r = await c.leer("calendar/type");
    if (!Array.isArray(r)) return null;
    return r.filter((x): x is FilaTipo =>
        x !== null && typeof x === "object" && typeof (x as FilaTipo).code === "string");
};

/** Filas del catálogo de tipos; `null` si no se pudo leer (no es «sin tipos»). Una lectura por petición. */
export const catalogoDe = (c: OrgCtx): Promise<FilaTipo[] | null> => {
    let p = cache.get(c);
    if (!p) {
        p = calcular(c);
        cache.set(c, p);
    }
    return p;
};

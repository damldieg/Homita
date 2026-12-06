// Traducción de un error del api a una frase para el modelo (sin detalles técnicos). La usan Kito y, como base, el MCP.
// Movido sin cambios desde `asistente/skills/menus/util.ts`.
import type { Obj } from "./menus.ts";

/** Respuesta de una escritura al api (forma estructural de `RespuestaApi` de Kito). */
export interface RespuestaEscritura {
    ok: boolean;
    status: number;
    data: unknown;
    error?: string;
    /** 0059: código del caso de 'Invalid meal plan' (`recipe_not_found:2`: código y n.º de casilla, desde 1). */
    detalle?: string;
}

/** Qué significa cada código de detalle de 'Invalid meal plan' (0059). */
const MOTIVOS_PLAN: Record<string, string> = {
    bad_request: "la petición no es válida (semana, revisión u origen)",
    week_start_day: "esa fecha no es el primer día de la semana del hogar",
    plan_accepted: "el menú de esa semana ya está aceptado",
    item_locked: "la casilla está bloqueada por la persona",
    item_shape: "la casilla no tiene un formato válido",
    item_state: "el estado de la casilla no es válido",
    item_day: "el día no está dentro de la semana del plan",
    item_kind: "el tipo de casilla no es válido",
    item_not_found: "esa casilla ya no existe en el plan",
    recipe_not_found: "la receta no existe en el recetario del hogar",
    recipe_required: "una casilla de receta necesita receta_id",
    recipe_not_allowed: "solo las casillas de tipo receta llevan receta_id",
    title_required: "falta el título del plato",
    cook_not_member: "quien cocina no es una persona del hogar",
    member_shape: "la lista de personas no es válida",
    member_not_in_home: "alguna persona no es del hogar",
    slot_taken: "ya hay otro plato en esa misma casilla (día y franja)",
    item_value: "algún valor de la casilla no es válido (raciones o posición)",
};

/**
 * Frase del motivo de un 'Invalid meal plan' a partir de su detalle. Con `items` (las casillas enviadas, en orden) dice
 * también qué casilla falló (día y franja). Sin detalle conocido, `undefined`.
 */
export const motivoPlan = (detalle: string | undefined, items: Obj[] = []): string | undefined => {
    if (typeof detalle !== "string") return undefined;
    const [codigo, n] = detalle.split(":");
    const motivo = MOTIVOS_PLAN[codigo];
    if (motivo === undefined) return undefined;
    const item = n === undefined ? undefined : items[Number(n) - 1];
    const donde = item !== undefined && typeof item.day === "string"
        ? ` (casilla ${item.day} ${String(item.slot ?? "")})`
        : n !== undefined ? ` (casilla ${n} de la petición)` : "";
    return `${motivo}${donde}`;
};

/** Frase para el modelo a partir de un error del api (sin detalles técnicos). */
export const errorEscritura = (r: RespuestaEscritura): Obj => {
    if (r.status === 409) {
        return { ok: false, revision_vieja: true, error: "El menú ha cambiado desde que lo leí. Léelo otra vez con leer_semana y vuelve a intentarlo." };
    }
    if (r.status === 403) return { ok: false, error: "No tienes permiso para hacer eso en el menú del hogar." };
    if (r.status === 404 || (r.status === 500 && r.error === "Not Found")) return { ok: false, error: "Ya no existe." };
    if (r.status === 400) {
        const motivo = motivoPlan(r.detalle)
            ?? (typeof r.error === "string" && r.error.trim() !== "" ? r.error.trim().slice(0, 160) : "datos no válidos");
        return { ok: false, error: `No se ha podido guardar: ${motivo}.` };
    }
    return { ok: false, error: "No he podido guardarlo ahora mismo." };
};

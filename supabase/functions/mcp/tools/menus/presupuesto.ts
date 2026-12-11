// fijar_presupuesto: presupuesto semanal orientativo de la comida (€) del perfil de comidas. Solo envía budget_weekly
// a PATCH meal/profile (el resto del perfil no se toca desde el MCP). Necesita permiso de editar el perfil.
import { McpServer, z } from "../../deps.ts";
import { leerPerfil, obj } from "../../../_shared/homita/menus.ts";
import type { Obj } from "../../../_shared/homita/menus.ts";
import type { Entorno } from "../../entorno.ts";
import { ANOTACIONES_ESCRITURA, AVISO_DATOS, campoHogar, campoZona, datosDe, escribirEnHogar } from "../comun.ts";
import type { EscrituraCtx } from "../comun.ts";

const MAX_EUROS = 999999.99;

export const fijarPresupuesto = async (ctx: EscrituraCtx, a: Obj): Promise<Obj> => {
    const euros = a.euros;
    if (euros !== null && !(typeof euros === "number" && Number.isFinite(euros) && euros >= 0 && euros <= MAX_EUROS)) {
        return { ok: false, error: `euros debe ser un número entre 0 y ${MAX_EUROS}, o null para quitarlo.` };
    }
    const valor = euros === null ? null : Math.round((euros as number) * 100) / 100;
    datosDe(await ctx.escribir("PATCH", "meal/profile", { budget_weekly: valor }));
    const p = obj((await leerPerfil(ctx.leer)).profile);
    const guardado = p.budget_weekly === null || p.budget_weekly === undefined ? null : Number(p.budget_weekly);
    return {
        ok: true,
        presupuesto_semanal: guardado,
        hecho: guardado === null ? "He quitado el presupuesto semanal." : `Presupuesto semanal: ${guardado} €.`,
    };
};

export const registrarPresupuesto = (server: McpServer, env: Entorno): void => {
    server.registerTool("fijar_presupuesto", {
        title: "Fijar el presupuesto semanal de comida",
        description:
            `Guarda el presupuesto semanal orientativo de la comida del hogar, en euros (null lo quita). Úsalo solo cuando la persona te diga la cifra. leer_perfil lo devuelve como presupuesto_semanal. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            euros: z.number().nonnegative().nullable().describe("Euros por semana (p. ej. 120). null para quitarlo."),
        }),
        annotations: ANOTACIONES_ESCRITURA,
    }, ({ hogar, timezone, ...resto }) => escribirEnHogar(env, { hogar, timezone }, (ctx) => fijarPresupuesto(ctx, resto)));
};

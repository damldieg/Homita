import { McpServer, z } from "../../deps.ts";
import { verCompra } from "../../../_shared/homita/compra.ts";
import type { Entorno } from "../../entorno.ts";
import { ANOTACIONES_LECTURA, AVISO_DATOS, campoHogar, campoZona, leerEnHogar } from "../comun.ts";

export const registrarVerCompra = (server: McpServer, env: Entorno): void => {
    server.registerTool("ver_compra", {
        title: "Ver la compra",
        description:
            `La lista de la compra del hogar: una línea por alimento con id (item_id para editar, quitar o marcar), cantidad, sección, estado (pendiente, comprado, ya lo tengo, o «despensa: comprobar» para especias y básicos), opcional y las recetas que lo piden. Va por páginas: si hay_mas, pide la siguiente con cursor = siguiente_cursor (o sube limite, hasta 200). Con \`plan_id\` (de leer_semana) devuelve en cambio lo que entraría en la compra desde ese menú, sin guardar nada. ${AVISO_DATOS}`,
        inputSchema: z.object({
            hogar: campoHogar,
            timezone: campoZona,
            plan_id: z.number().int().positive().optional().describe("Id de un menú: previsualiza su compra."),
            solo_pendientes: z.boolean().optional().describe("true para ver solo lo pendiente de comprar."),
            cursor: z.string().optional().describe("siguiente_cursor de la respuesta anterior, para la página siguiente."),
            limite: z.number().int().min(1).max(200).optional().describe("Artículos por página (por defecto 50, máximo 200)."),
        }),
        annotations: ANOTACIONES_LECTURA,
    }, ({ hogar, timezone, plan_id, solo_pendientes, cursor, limite }) =>
        leerEnHogar(env, { hogar, timezone }, (ctx) => verCompra({ plan_id, solo_pendientes, cursor, limite }, ctx)));
};

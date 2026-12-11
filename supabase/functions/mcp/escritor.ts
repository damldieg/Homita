// Escritor del MCP: la lista blanca PROPIA de rutas de escritura. Son las comunes de menús y las de organizar (las mismas
// que usa Kito, incluido compartir un calendario y los 3 GET de detalle) más las tres que solo tiene el MCP: aceptar el
// menú, crear un alimento y marcar un artículo de la compra, y (mcp-recetas-presupuesto) editar/copiar/borrar recetas y
// el perfil de comidas (fijar_presupuesto), y (compra-menu-arreglos) corregir, quitar y rehacer la Compra. Nada más: archivar o copiar menús, el horario, las alarmas, la
// administración del hogar ni las invitaciones no se pueden llamar desde aquí.
import { handleFoodCreate, handleRecipeCopy, handleRecipeDelete, handleRecipeUpdate } from "../api/usecases/recipes.ts";
import { handleMealPlanAccept, handleMealProfileUpdate } from "../api/usecases/meals.ts";
import {
    handleShoppingItemCheck, handleShoppingItemDelete, handleShoppingItemQty, handleShoppingRegenerate,
} from "../api/usecases/shopping.ts";
import { crearEscritorCon, RUTAS_MENUS_COMUNES, RUTAS_ORGANIZAR } from "../_shared/homita/escritor.ts";
import type { EscribirFn, RutasEscritura } from "../_shared/homita/escritor.ts";

export const RUTAS_MCP: RutasEscritura = {
    ...RUTAS_MENUS_COMUNES,
    ...RUTAS_ORGANIZAR,
    "POST meal/plan/accept": (r, t) => handleMealPlanAccept(r, t),
    "POST food/create": (r, t) => handleFoodCreate(r, t),
    "PATCH shopping/item/check": (r, t) => handleShoppingItemCheck(r, t),
    // mcp-recetas-presupuesto: editar, copiar y borrar recetas (editar_receta, borrar_receta) y el perfil de comidas
    // (solo lo usa fijar_presupuesto, que envía únicamente budget_weekly).
    "PATCH recipe/update": (r, t) => handleRecipeUpdate(r, t),
    "POST recipe/copy": (r, t) => handleRecipeCopy(r, t),
    "DELETE recipe/delete": (r, t) => handleRecipeDelete(r, t),
    "PATCH meal/profile": (r, t) => handleMealProfileUpdate(r, t),
    // compra-menu-arreglos (0061): corregir y quitar artículos de la Compra y rehacerla (editar_articulo_compra,
    // quitar_articulo_compra, regenerar_compra).
    "PATCH shopping/item/update": (r, t) => handleShoppingItemQty(r, t),
    "DELETE shopping/item/delete": (r, t) => handleShoppingItemDelete(r, t),
    "POST shopping/regenerate": (r, t) => handleShoppingRegenerate(r, t),
};

/** Escritor con el JWT del usuario y su zona sobre `RUTAS_MCP`. Lo ejecuta quien llama dentro de `runInHome`. */
export const crearEscritorMcp = (token: string, uid: string, tz: string): EscribirFn =>
    crearEscritorCon(RUTAS_MCP, token, uid, tz);

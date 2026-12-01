// calendar + calendar/user (Calendar*.php). Matriz §3 owner/viewer en las RPC (0006/0008).
import { fmt, inputBool, inputEmail, inputInt, inputString, json, contractEmpty, contractInput } from "../_shared/contract.ts";
import {
    errCalendarIdRequired, errCalendarUpdateRequired, errCalendarUserCreateRequired,
    errCalendarUserIdRequired, errCalendarUserDeleteRequired, errCalendarUserAccessRequired, errInvalidCalendarType,
    errNameRequired, errNotFound500,
    error, rpcPass,
} from "../_shared/errors.ts";
import { rpc, selectRows } from "../_shared/supabase.ts";
import { currentHome } from "../_shared/home.ts";
import { calendarDefaultsOf, calendarTypeOf, dryRunOf, shareOf } from "../_shared/validate.ts";

// 0056: type y defaults al final (claves aditivas)
const CAL_COLS = "id,name,color,token,created_at,updated_at,home_id,type,defaults";

// PHP quirk: Calendar::create($name, $color) con color null → TypeError 500 (CalendarCreate.php:21
// no hace fallback como TaskListCreate: pasa null explícito, el default '#6923E2' de la firma NO
// aplica). Mensaje = TypeError del motor con su sufijo de traza, replicado byte a byte salvo la
// ruta del sufijo: PHP imprime la absoluta de su despliegue y la Edge la canónica del repo
// (desviación documentada en contract-inventory.md / ARCHITECTURE.md).
const COLOR_TYPE_ERROR_MESSAGE =
    "App\\Models\\Calendar::create(): Argument #2 ($color) must be of type string, null given, " +
    "called in api/src/Controllers/CalendarCreate.php on line 21";

const calRow = (r: Record<string, unknown>): Record<string, unknown> => ({
    ...r,
    created_at: fmt(r.created_at as string),
    updated_at: fmt(r.updated_at as string),
});

// GET /calendar (CalendarIndex.php → Calendar::findByUser)
export const handleCalendarIndex = async (_req: Request, token: string): Promise<Response> =>
    rpcPass(await rpc("get_calendars", {}, token));

// GET /calendar/detail (CalendarDetail.php): id → M (RLS) → Calendar::findById (sin flags/count).
// Con X-Home-Id el recurso debe ser del hogar activo (§2.2/D-2): filtro home_id=eq (sin
// cabecera, sin filtro).
export const handleCalendarDetail = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const id = inputInt(input, "id");
    if (contractEmpty(id)) return errCalendarIdRequired();
    const homeFilter = currentHome() === null ? "" : `&home_id=eq.${currentHome()}`;
    const rows = await selectRows("calendar", `id=eq.${id}&select=${CAL_COLS}&limit=1${homeFilter}`, token);
    if (rows.length === 0) return errNotFound500();
    return json(calRow(rows[0]));
};

// POST /calendar/create (CalendarCreate.php): creador = owner; respuesta 201 con Calendar::findById
export const handleCalendarCreate = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const name = inputString(input, "name");
    const color = inputString(input, "color");
    const widget = inputBool(input, "widget", true);
    const dashboard = inputBool(input, "dashboard", true);
    if (contractEmpty(name)) return errNameRequired();
    // 0056: type (código del catálogo) y share ('home'), solo si vienen; con type, color ausente = el del tipo
    const type = calendarTypeOf(input);
    if (type instanceof Response) return type;
    const share = shareOf(input);
    if (share instanceof Response) return share;
    if (color === null && type === undefined) return error(COLOR_TYPE_ERROR_MESSAGE, 500);
    return rpcPass(
        await rpc("create_calendar", {
            p_name: name, p_color: color, p_widget: widget, p_dashboard: dashboard,
            ...(type === undefined ? {} : { p_type: type }),
            ...(share === undefined ? {} : { p_share: share }),
        }, token),
        201,
    );
};

// PATCH /calendar/update (CalendarUpdate.php): name/color compartidos → owner (403 si viewer y
// cambian); widget/dashboard → self-row (matriz §3)
export const handleCalendarUpdate = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    // 0056: con la clave `defaults` (solo owner) el resto es opcional: ausente = conserva (null a la RPC)
    if ("defaults" in input) return calendarUpdateDefaults(input, token);
    const id = inputInt(input, "id");
    const name = inputString(input, "name");
    const color = inputString(input, "color");
    const widget = inputBool(input, "widget", true);
    const dashboard = inputBool(input, "dashboard", true);
    if (contractEmpty(id) || contractEmpty(name) || contractEmpty(color)) return errCalendarUpdateRequired();
    return rpcPass(
        await rpc("update_calendar",
            { p_id: id, p_name: name, p_color: color, p_widget: widget, p_dashboard: dashboard }, token),
    );
};

const calendarUpdateDefaults = async (input: Record<string, unknown>, token: string): Promise<Response> => {
    const id = inputInt(input, "id");
    if (contractEmpty(id)) return errCalendarIdRequired();
    const defaults = calendarDefaultsOf(input);
    if (defaults instanceof Response) return defaults;
    const name = inputString(input, "name");
    const color = inputString(input, "color");
    return rpcPass(await rpc("update_calendar", {
        p_id: id,
        p_name: contractEmpty(name) ? null : name,
        p_color: contractEmpty(color) ? null : color,
        p_widget: inputBool(input, "widget"),
        p_dashboard: inputBool(input, "dashboard"),
        p_defaults: defaults,
    }, token));
};

// GET /calendar/type (0056, ruta aditiva sin equivalente PHP): catálogo de tipos, ordenado por sort.
export const handleCalendarTypes = async (_req: Request, token: string): Promise<Response> =>
    json(await selectRows("calendar_type", "select=code,name,icon,color,defaults,fields,sort&order=sort.asc", token));

// POST /calendar/convert (0057, ruta aditiva): vista previa (dry_run, default true) o conversión del
// tipo del calendario. owner + calendar.manage en la RPC ('Not Allowed' → 403); calendario ajeno o
// inexistente → 500 'Not Found' (como el resto de calendar/*). Los errores de tipo/conversión salen
// de la RPC vía RPC_STATUS (400/409).
export const handleCalendarConvert = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const calendarId = inputInt(input, "calendar_id");
    if (contractEmpty(calendarId)) return errCalendarIdRequired();
    const type = calendarTypeOf(input);
    if (type instanceof Response) return type;
    if (type === undefined) return errInvalidCalendarType();
    const dryRun = dryRunOf(input);
    if (dryRun instanceof Response) return dryRun;
    return rpcPass(
        await rpc("convert_calendar_type", { p_calendar_id: calendarId, p_type: type, p_dry_run: dryRun }, token),
    );
};

// POST /calendar/convert/revert (0057, ruta aditiva): restaura la última conversión del calendario
// desde la copia y la borra. Deriva (evento editado/borrado o calendario cambiado tras convertir) →
// 409 'Conversion changed' sin escribir nada; sin conversión → 400 'Nothing to revert'.
export const handleCalendarConvertRevert = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const calendarId = inputInt(input, "calendar_id");
    if (contractEmpty(calendarId)) return errCalendarIdRequired();
    return rpcPass(await rpc("revert_calendar_type_conversion", { p_calendar_id: calendarId }, token));
};

// DELETE /calendar/delete (CalendarDelete.php): M + owner (desviación Q5)
export const handleCalendarDelete = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const id = inputInt(input, "id");
    if (contractEmpty(id)) return errCalendarIdRequired();
    return rpcPass(await rpc("delete_calendar", { p_id: id }, token));
};

// GET /calendar/user (CalendarUserIndex.php): quirk PHP `=== 0` — id ausente llega al check de
// membresía → 500 Not Found (como PHP)
export const handleCalendarUserIndex = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const calendarId = inputInt(input, "calendar_id");
    if (calendarId === 0) return errCalendarUserIdRequired();
    return rpcPass(await rpc("get_calendar_users", { p_calendar_id: calendarId }, token));
};

// POST /calendar/user (CalendarUserCreate.php): M + owner; User::findByEmail → 500 Not Found (Q6)
export const handleCalendarUserCreate = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const calendarId = inputInt(input, "calendar_id");
    const email = inputEmail(input, "email");
    if (contractEmpty(calendarId) || contractEmpty(email)) return errCalendarUserCreateRequired();
    return rpcPass(await rpc("add_calendar_user", { p_calendar_id: calendarId, p_email: email }, token));
};

// DELETE /calendar/user (CalendarUserDelete.php): quirk `=== 0` + M → S (400) → O (403) en la RPC
export const handleCalendarUserDelete = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const calendarId = inputInt(input, "calendar_id");
    const userId = inputInt(input, "user_id");
    if (calendarId === 0 || userId === 0) return errCalendarUserDeleteRequired();
    return rpcPass(await rpc("remove_calendar_user", { p_calendar_id: calendarId, p_user_id: userId }, token));
};

// PATCH /calendar/user (0029, ruta nueva): el owner cambia el permiso de un miembro entre lectura
// y edición. Si la cuenta es del hogar y no estaba en el ACL, la agrega (compartir sin email).
// Errores de la RPC: no owner / propia fila / otro owner / cuenta fuera del hogar → 403
// 'Not Allowed'; calendario ajeno o inexistente → 500 'Not Found' (como el resto de calendar/user).
export const handleCalendarUserAccess = async (req: Request, token: string): Promise<Response> => {
    const input = await contractInput(req);
    const calendarId = inputInt(input, "calendar_id");
    const userId = inputInt(input, "user_id");
    const canEdit = inputBool(input, "can_edit");
    if (contractEmpty(calendarId) || contractEmpty(userId) || canEdit === null) return errCalendarUserAccessRequired();
    return rpcPass(await rpc("set_calendar_user_access",
        { p_calendar_id: calendarId, p_user_id: userId, p_can_edit: canEdit }, token));
};

// Preparación de las operaciones de eventos: crear, editar y borrar.
import { booleano, detalle, entero, enteroNoNeg, falta, filas, ids, objeto, resolverDestino, texto, YA_NO_EXISTE } from "./argumentos.ts";
import { camposRequeridos, catalogoDe, defaultsDe, esTipo, renderTitulo, repetirA } from "./catalogo.ts";
import { fraseEdicion } from "./frases.ts";
import { paredTexto, parsearPared } from "./tiempo.ts";
import { listo } from "./tipos.ts";
import type { Input, Obj, OrgCtx, Preparacion } from "./tipos.ts";
import { personasDelHogar } from "../personas.ts";

const ERROR_INICIO = { ok: false, error: "«inicio» debe ser AAAA-MM-DD HH:MM (hora local)." };
const ERROR_FIN = { ok: false, error: "«fin» debe ser una fecha AAAA-MM-DD." };
const ERROR_HASTA = { ok: false, error: "«hasta» debe ser una fecha AAAA-MM-DD." };

/** Etiqueta del mensaje de «falta» para cada campo obligatorio del tipo (`name` → «de quién es»). */
const CAMPO_FALTA: Record<string, string> = { name: "de quién es" };

/** 'AAAA-MM-DD' → fecha de fin; `null` si no es válida. */
const finDe = (v: string): string | null => {
    const p = parsearPared(v);
    return p === null || p.h !== null ? null : paredTexto(p).slice(0, 10);
};

/** « del 12/01 a las 20:30» a partir de `date_at`; vacío si no tiene esa forma. */
export const cuando = (dateAt: unknown): string => {
    const m = /^\d{4}-(\d{2})-(\d{2}) (\d{2}:\d{2})/.exec(String(dateAt));
    return m ? ` del ${m[2]}/${m[1]} a las ${m[3]}` : "";
};

export const prepararCrearEvento = async (input: Input, c: OrgCtx): Promise<Preparacion> => {
    const titulo = texto(input, "titulo");
    const inicio = texto(input, "inicio");
    const pared = inicio === undefined ? null : parsearPared(inicio);
    const cal = await resolverDestino(c, "calendar", "calendario", entero(input, "calendario_id"));
    if ("error" in cal) return listo({ ok: false, error: cal.error });
    if ("falta" in cal) {
        // Sin calendario elegido no se sabe si es tipado: se pide título e inicio con hora como siempre.
        const faltan = [titulo ? "" : "titulo", inicio === undefined || (pared !== null && pared.h === null) ? "inicio (fecha y hora)" : "",
            "calendario"].filter((x) => x);
        return listo({ ...cal.falta, falta: faltan });
    }

    const tipado = esTipo(cal.type);
    const todoElDia = booleano(input, "todo_el_dia");
    const soloFecha = pared !== null && pared.h === null;
    // Fecha sin hora: solo si todo_el_dia o el calendario es de un tipo; en «general» sin todo_el_dia se
    // mantiene el «falta inicio (fecha y hora)» actual. En tipado el título es opcional (la RPC lo rellena).
    const faltaInicio = inicio === undefined || (soloFecha && todoElDia !== true && !tipado);
    const faltan = [
        !tipado && !titulo ? "titulo" : "",
        faltaInicio ? "inicio (fecha y hora)" : "",
    ].filter((x) => x);
    if (faltan.length) return listo(falta(faltan));
    if (pared === null) return listo(ERROR_INICIO);

    const personas = ids(input, "persona_ids");
    if (personas === null) return listo({ ok: false, error: "persona_ids debe ser una lista de ids." });
    const finTxt = texto(input, "fin");
    const fin = finTxt === undefined ? undefined : finDe(finTxt);
    if (fin === null) return listo(ERROR_FIN);
    const alarma = enteroNoNeg(input, "alarma_min");

    const repetir = repetirA(texto(input, "repetir"));
    const hastaTxt = texto(input, "hasta");
    const hasta = hastaTxt === undefined ? undefined : finDe(hastaTxt);
    if (hasta === null) return listo(ERROR_HASTA);
    const notas = texto(input, "notas");

    // Año de nacimiento (details.year): entero 1900..año actual (la RPC repite el rango, defensa en profundidad).
    const anioRaw = input["anio"];
    let anio: number | undefined;
    if (anioRaw !== undefined && anioRaw !== null) {
        const n = entero(input, "anio");
        const actual = c.now.getFullYear();
        if (n === undefined || n < 1900 || n > actual) {
            return listo({ ok: false, error: `«año» debe ser un entero entre 1900 y ${actual}.` });
        }
        anio = n;
    }

    let details: Obj | undefined;
    let defaults: Obj = {};
    let template: string | null = null;
    if (tipado) {
        const catalogo = await catalogoDe(c);
        const tipo = catalogo?.find((t) => t.code === cal.type) ?? undefined;
        defaults = defaultsDe(tipo, cal.defaults);
        template = typeof defaults.title_template === "string" ? defaults.title_template : null;

        // `de_quien` es texto (nombre) o entero (persona del hogar, gana el id): → details.name / details.person_id.
        const deQuienId = entero(input, "de_quien");
        const deQuienNombre = deQuienId === undefined ? texto(input, "de_quien") : undefined;
        details = {};
        if (deQuienId !== undefined) {
            const todas = await filas(c.leer, "person");
            if (todas === null) return listo({ ok: false, error: "No he podido leer las personas del hogar ahora mismo." });
            const persona = personasDelHogar(todas, c.homeId).find((p) => Number(p.id) === deQuienId);
            if (!persona) return listo(falta(["de quién es"]));
            details.name = String(persona.name);
            details.person_id = deQuienId;
        } else if (deQuienNombre !== undefined) {
            details.name = deQuienNombre;
        }
        if (anio !== undefined) details.year = anio;

        const faltanTipo = camposRequeridos(tipo).filter((clave) => {
            const v = details![clave];
            return v === undefined || v === null || (typeof v === "string" && v.trim() === "");
        });
        if (faltanTipo.length) return listo(falta(faltanTipo.map((clave) => CAMPO_FALTA[clave] ?? clave)));
    }

    // En tipado, si no vienen `todo_el_dia`/`repetir`, se mandan los defaults del tipo (mismo valor que el default).
    let allDay = todoElDia;
    if (soloFecha) allDay = true;
    else if (allDay === undefined && tipado) allDay = defaults.all_day === true;

    let recurrence: string | undefined = repetir;
    if (recurrence === undefined && tipado) {
        recurrence = typeof defaults.recurrence === "string" ? defaults.recurrence : undefined;
    }
    const hayRecurrencia = recurrence !== undefined && recurrence !== "";

    const args: Obj = { calendar_id: cal.id, date_at: paredTexto(pared!) };
    if (titulo !== undefined) args.title = titulo;
    if (allDay !== undefined) args.all_day = allDay;
    if (recurrence !== undefined) args.recurrence = recurrence;
    if (hasta !== undefined) args.recurrence_until = hasta;
    if (notas !== undefined) args.notes = notas;
    if (details !== undefined && Object.keys(details).length > 0) args.details = details;
    if (alarma !== undefined) args.alarm = alarma;
    if (personas) args.person_ids = personas;
    // Serie + end_date no conviven (la RPC lo rechaza): solo se manda end_date si no hay recurrencia.
    if (fin && !hayRecurrencia) args.end_date = fin;

    const tituloEvento = titulo ?? (tipado && details ? renderTitulo(template, details) : undefined) ?? cal.nombre;
    return {
        accion: { op: "crear_evento", args, nombre: cal.nombre },
        frase: `Creo el evento «${tituloEvento}»${cuando(args.date_at)} en «${cal.nombre}»`,
        extra: { calendario: cal.nombre, inicio: args.date_at },
    };
};

export const prepararEditarEvento = async (input: Input, c: OrgCtx): Promise<Preparacion> => {
    const id = entero(input, "id");
    const titulo = texto(input, "titulo");
    const inicio = texto(input, "inicio");
    const finTxt = texto(input, "fin");
    const personas = ids(input, "persona_ids");
    const alarma = enteroNoNeg(input, "alarma_min");
    const todoElDia = booleano(input, "todo_el_dia");
    const repetir = repetirA(texto(input, "repetir"));
    const hastaTxt = texto(input, "hasta");
    const notas = texto(input, "notas");
    // `de_quien` es texto (nombre) o entero (persona del hogar, gana el id): → details.name / details.person_id.
    const deQuienId = entero(input, "de_quien");
    const deQuienNombre = deQuienId === undefined ? texto(input, "de_quien") : undefined;
    const anioRaw = input["anio"];
    const cambia = titulo !== undefined || inicio !== undefined || finTxt !== undefined || personas !== undefined ||
        alarma !== undefined || todoElDia !== undefined || repetir !== undefined || hastaTxt !== undefined ||
        notas !== undefined || deQuienId !== undefined || deQuienNombre !== undefined ||
        (anioRaw !== undefined && anioRaw !== null);
    const pide = [id === undefined ? "evento" : "", !cambia ? "qué cambiar" : ""].filter((x) => x);
    if (pide.length) return listo(falta(pide));
    const pared = inicio === undefined ? undefined : parsearPared(inicio);
    if (pared === null) return listo(ERROR_INICIO);
    const fin = finTxt === undefined ? undefined : finDe(finTxt);
    if (fin === null) return listo(ERROR_FIN);
    if (personas === null) return listo({ ok: false, error: "persona_ids debe ser una lista de ids." });
    const hasta = hastaTxt === undefined ? undefined : finDe(hastaTxt);
    if (hasta === null) return listo(ERROR_HASTA);

    const cur = await detalle(c, "event/detail", id!);
    if (cur === null) return listo(YA_NO_EXISTE);
    const dateAtActual = String(cur.date_at);
    const tipado = esTipo(cur.calendar_type);

    // Año de nacimiento (details.year): mismo rango que en crear (la RPC lo repite).
    let anio: number | undefined;
    if (anioRaw !== undefined && anioRaw !== null) {
        const n = entero(input, "anio");
        const actual = c.now.getFullYear();
        if (n === undefined || n < 1900 || n > actual) {
            return listo({ ok: false, error: `«año» debe ser un entero entre 1900 y ${actual}.` });
        }
        anio = n;
    }

    // details se fusiona con cur.details cuando cambia de_quien/anio (la RPC sustituye el objeto entero).
    let details: Obj | undefined;
    let template: string | null = null;
    if (tipado && (deQuienId !== undefined || deQuienNombre !== undefined || anio !== undefined)) {
        const catalogo = await catalogoDe(c);
        const tipo = catalogo?.find((t) => t.code === cur.calendar_type) ?? undefined;
        const defaults = defaultsDe(tipo, undefined);
        template = typeof defaults.title_template === "string" ? defaults.title_template : null;
        details = { ...objeto(cur.details) };
        if (deQuienId !== undefined) {
            const todas = await filas(c.leer, "person");
            if (todas === null) return listo({ ok: false, error: "No he podido leer las personas del hogar ahora mismo." });
            const persona = personasDelHogar(todas, c.homeId).find((p) => Number(p.id) === deQuienId);
            if (!persona) return listo(falta(["de quién es"]));
            details.name = String(persona.name);
            details.person_id = deQuienId;
        } else if (deQuienNombre !== undefined) {
            details.name = deQuienNombre;
            // Nombre suelto: desvincula la persona anterior para que el details refleje solo lo nuevo.
            delete details.person_id;
        }
        if (anio !== undefined) details.year = anio;
    }

    // Título: el explícito gana; si cambia details en un calendario tipado se regenera desde la plantilla
    // (update hace `set title = p_title`, sin fn_render_event_title); render vacío → conservar cur.title.
    let title: unknown = titulo ?? cur.title;
    if (titulo === undefined && details !== undefined) {
        const regenerado = renderTitulo(template, details);
        if (regenerado !== null) title = regenerado;
    }

    // Recurrencia efectiva para decidir end_date: la que pide el usuario o, si no, la guardada (R1-02b).
    const recurrenciaEfectiva = repetir !== undefined ? repetir : (typeof cur.recurrence === "string" ? cur.recurrence : "");
    const hayRecurrencia = recurrenciaEfectiva !== undefined && recurrenciaEfectiva !== "";

    // (a) title/date_at/alarm siempre rellenadas de cur.*; (b) notes/end_date/recurrence_until solo si vienen;
    // (c) all_day/recurrence/details ausentes = no enviar (conserva).
    const args: Obj = {
        id,
        title,
        date_at: pared ? paredTexto(pared, dateAtActual.slice(11, 16)) : dateAtActual,
        alarm: alarma ?? cur.alarm ?? null,
    };
    if (notas !== undefined) args.notes = notas;
    if (hasta !== undefined) args.recurrence_until = hasta;
    if (todoElDia !== undefined) args.all_day = todoElDia;
    if (repetir !== undefined) args.recurrence = repetir;
    if (details !== undefined && Object.keys(details).length > 0) args.details = details;
    // Serie + end_date no conviven (la RPC lo rechaza): solo se manda end_date si no hay recurrencia efectiva.
    if (fin && !hayRecurrencia) args.end_date = fin;
    if (personas) args.person_ids = personas;

    return {
        accion: { op: "editar_evento", args, nombre: String(cur.title) },
        frase: fraseEdicion(`Edito el evento «${cur.title}»${cuando(dateAtActual)}`, [
            ["título", cur.title, titulo], ["inicio", dateAtActual, pared ? args.date_at : undefined],
            ["último día", cur.end_date, fin ?? undefined], ["personas", cur.person_ids, personas ?? undefined],
            ["alarma (min)", cur.alarm, alarma],
        ]),
    };
};

export const prepararBorrarEvento = async (input: Input, c: OrgCtx): Promise<Preparacion> => {
    const id = entero(input, "id");
    if (id === undefined) return listo(falta(["evento"]));
    const cur = await detalle(c, "event/detail", id);
    if (cur === null) return listo(YA_NO_EXISTE);
    return {
        accion: { op: "borrar_evento", args: { id }, nombre: String(cur.title) },
        frase: `Borro el evento «${cur.title}»${cuando(cur.date_at)}`,
        extra: { nombre: String(cur.title), cuando: cuando(cur.date_at) },
    };
};

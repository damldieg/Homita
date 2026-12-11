// apuntar_compra y marcar_comprado (criterio 11): idempotencia por día, éxito parcial, desmarcar.
import { assert, assertEquals, assertNotEquals, assertStringIncludes } from "jsr:@std/assert@1";
import { crearMundo, llamarTool } from "./util.ts";
import type { EscrituraFalsa } from "./util.ts";

const CREA: EscrituraFalsa = (cuerpo, n) => ({ ok: true, status: 201, data: { id: 100 + n, label: cuerpo.label } });

Deno.test("apuntar_compra: POST shopping/item/create por artículo con client_request_id y hogar", async () => {
    const m = crearMundo({}, {}, {}, { "POST shopping/item/create": CREA });
    const { resultado, datos } = await llamarTool(m, "apuntar_compra", {
        articulos: [{ etiqueta: "Leche", cantidad: 2, unidad: "l" }, { alimento_id: 5 }],
    });
    assertEquals(resultado?.isError, undefined);
    assertEquals(m.escrituras.length, 2);
    assertEquals(m.escrituras[0].cuerpo.label, "Leche");
    assertEquals(m.escrituras[0].cuerpo.quantity, 2);
    assertEquals(m.escrituras[0].cuerpo.unit, "l");
    assertEquals(m.escrituras[1].cuerpo.food_id, 5);
    assertEquals(m.escrituras[0].hogar, "7");
    assert(/^[0-9a-f-]{36}$/.test(String(m.escrituras[0].cuerpo.client_request_id)));
    assertNotEquals(m.escrituras[0].cuerpo.client_request_id, m.escrituras[1].cuerpo.client_request_id);
    assertEquals((datos as { ok: boolean }).ok, true);
});

Deno.test("idempotencia por día: mismo artículo el mismo día = mismo id (aunque cambie mayúsculas); otro día, otro", async () => {
    const dia = (iso: string) => crearMundo({}, { now: () => new Date(iso) }, {}, { "POST shopping/item/create": CREA });
    const id = async (m: ReturnType<typeof crearMundo>, etiqueta: string) => {
        await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta }] });
        return m.escrituras.at(-1)!.cuerpo.client_request_id;
    };
    const a = dia("2030-01-07T10:00:00Z");
    const mismo = await id(a, "Leche");
    assertEquals(await id(a, "leche"), mismo);
    assertEquals(await id(dia("2030-01-07T20:00:00Z"), "Leche"), mismo);
    assertNotEquals(await id(dia("2030-01-08T10:00:00Z"), "Leche"), mismo);
    assertNotEquals(await id(a, "Pan"), mismo);
});

Deno.test("apuntar_compra: éxito parcial, todo falla -> error, validaciones sin llamar", async () => {
    const parcial = crearMundo({}, {}, {}, {
        "POST shopping/item/create": (c, n) => n === 2 ? { ok: false, status: 403, data: null } : { ok: true, status: 201, data: { id: n, label: c.label } },
    });
    const { resultado, datos } = await llamarTool(parcial, "apuntar_compra", { articulos: [{ etiqueta: "A" }, { etiqueta: "B" }, { etiqueta: "C" }] });
    assertEquals(resultado?.isError, undefined);
    const d = datos as { ok: boolean; apuntados: unknown[]; fallos: string[] };
    assertEquals([d.ok, d.apuntados.length, d.fallos.length], [false, 2, 1]);
    assertStringIncludes(d.fallos[0], "«B»");

    const todo = crearMundo({}, {}, {}, { "POST shopping/item/create": { ok: false, status: 500, data: null } });
    assertEquals((await llamarTool(todo, "apuntar_compra", { articulos: [{ etiqueta: "A" }] })).resultado?.isError, true);

    for (const articulos of [[], [{}], [{ etiqueta: "A", unidad: "tazas" }], [{ etiqueta: "A", cantidad: -1 }], Array(21).fill({ etiqueta: "A" })]) {
        const m = crearMundo();
        assertEquals((await llamarTool(m, "apuntar_compra", { articulos })).resultado?.isError, true, JSON.stringify(articulos).slice(0, 40));
        assertEquals(m.escrituras, []);
    }
});

Deno.test("marcar_comprado: checked, desmarcar con pending y skipped; ids repetidos una sola vez", async () => {
    for (const estado of ["checked", "pending", "skipped"]) {
        const m = crearMundo({}, {}, {}, { "PATCH shopping/item/check": { ok: true, status: 200, data: {} } });
        const { resultado, datos } = await llamarTool(m, "marcar_comprado", { item_ids: [3, 4, 3], estado });
        assertEquals(resultado?.isError, undefined);
        assertEquals(m.escrituras.map((e) => e.cuerpo), [{ id: 3, state: estado }, { id: 4, state: estado }]);
        assertEquals(datos, { ok: true, estado, actualizados: [3, 4] });
        assertEquals(m.escrituras[0].hogar, "7");
    }
});

Deno.test("marcar_comprado: éxito parcial, todo falla -> error; estado inválido o sin ids no llama", async () => {
    const m = crearMundo({}, {}, {}, { "PATCH shopping/item/check": (c) => c.id === 4 ? { ok: false, status: 404, data: null } : { ok: true, status: 200, data: {} } });
    const { resultado, datos } = await llamarTool(m, "marcar_comprado", { item_ids: [3, 4], estado: "checked" });
    assertEquals(resultado?.isError, undefined);
    assertEquals((datos as { actualizados: number[] }).actualizados, [3]);
    assertEquals((datos as { fallos: { item_id: number }[] }).fallos[0].item_id, 4);
    const t = crearMundo({}, {}, {}, { "PATCH shopping/item/check": { ok: false, status: 404, data: null } });
    assertEquals((await llamarTool(t, "marcar_comprado", { item_ids: [4], estado: "checked" })).resultado?.isError, true);
    for (const args of [{ item_ids: [], estado: "checked" }, { item_ids: [1], estado: "hecho" }, { item_ids: Array.from({ length: 51 }, (_, i) => i + 1), estado: "checked" }]) {
        const x = crearMundo();
        assertEquals((await llamarTool(x, "marcar_comprado", args)).resultado?.isError, true);
        assertEquals(x.escrituras, []);
    }
});

Deno.test("editar_articulo_compra: PATCH shopping/item/update con cantidad, unidad y etiqueta; sin nada o mal → no llama", async () => {
    const m = crearMundo({}, {}, {}, { "PATCH shopping/item/update": (c) => ({ ok: true, status: 200, data: { id: c.id, label: c.label ?? "Lomo", quantity: c.quantity ?? 600, unit: c.unit ?? "g", state: "pending" } }) });
    const { resultado, datos } = await llamarTool(m, "editar_articulo_compra", { item_id: 9, cantidad: 700, unidad: "g", etiqueta: " Lomo fresco " });
    assertEquals(resultado?.isError, undefined);
    assertEquals(m.escrituras[0].cuerpo, { id: 9, quantity: 700, unit: "g", label: "Lomo fresco" });
    assertEquals(m.escrituras[0].hogar, "7");
    assertEquals((datos as { articulo: Record<string, unknown> }).articulo, { item_id: 9, articulo: "Lomo fresco", cantidad: 700, unidad: "g", estado: "pendiente" });
    await llamarTool(m, "editar_articulo_compra", { item_id: 9, etiqueta: "Lomo" });
    assertEquals(m.escrituras[1].cuerpo, { id: 9, label: "Lomo" });
    for (const args of [{ item_id: 9 }, { item_id: 9, unidad: "g" }, { item_id: 9, cantidad: -1 }, { item_id: 9, etiqueta: "  " }, { item_id: 9, cantidad: 1, unidad: "saco" }]) {
        const x = crearMundo();
        assertEquals((await llamarTool(x, "editar_articulo_compra", args)).resultado?.isError, true, JSON.stringify(args));
        assertEquals(x.escrituras, []);
    }
});

Deno.test("quitar_articulo_compra: DELETE shopping/item/delete por id (sin repetir), éxito parcial", async () => {
    const m = crearMundo({}, {}, {}, { "DELETE shopping/item/delete": (c) => c.id === 4 ? { ok: false, status: 404, data: null } : { ok: true, status: 200, data: { id: c.id, deleted: true } } });
    const { resultado, datos } = await llamarTool(m, "quitar_articulo_compra", { item_ids: [3, 3, 4] });
    assertEquals(resultado?.isError, undefined);
    assertEquals(m.escrituras.map((e) => [e.metodo, e.ruta, e.cuerpo.id]), [["DELETE", "shopping/item/delete", 3], ["DELETE", "shopping/item/delete", 4]]);
    assertEquals((datos as { quitados: number[] }).quitados, [3]);
    const x = crearMundo();
    assertEquals((await llamarTool(x, "quitar_articulo_compra", { item_ids: [] })).resultado?.isError, true);
    assertEquals(x.escrituras, []);
});

Deno.test("regenerar_compra: sin confirmado solo vista previa (dry_run); con confirmado rehace y pasa drop_manual", async () => {
    const vista = { dry_run: true, skipped: [{ id: 1, label: "Limón", quantity: 3, unit: "ud" }], edited: [], manual_duplicates: [{ id: 7, label: "Limón", quantity: 6, unit: "ud" }] };
    const m = crearMundo({}, {}, {}, { "POST shopping/regenerate": (c) => ({ ok: true, status: 200, data: c.dry_run ? vista : { ...vista, dry_run: false, manual_dropped: true, sync: { added: 1, updated: 0, removed: 0 } } }) });
    const r1 = await llamarTool(m, "regenerar_compra", { quitar_manuales_duplicados: true });
    assertEquals(m.escrituras[0].cuerpo.dry_run, true);
    assertEquals(m.escrituras[0].cuerpo.drop_manual, true);
    const d1 = r1.datos as Record<string, unknown>;
    assertEquals([d1.confirmado, (d1.ya_lo_tengo_del_menu as unknown[]).length, (d1.manuales_duplicados as unknown[]).length], [false, 1, 1]);
    assertStringIncludes(String(d1.mensaje), "confirmado: true");
    const r2 = await llamarTool(m, "regenerar_compra", { quitar_manuales_duplicados: true, confirmado: true });
    assertEquals(m.escrituras[1].cuerpo.dry_run, false);
    assertEquals((r2.datos as Record<string, unknown>).manuales_quitados, true);
});

// Servidor falso de artículos: replay por client_request_id (devuelve el artículo tal como está, 404 si se borró).
const servidorCompra = () => {
    const porClave = new Map<string, number>();
    const items = new Map<number, { id: number; label: unknown; state: string }>();
    let sig = 1;
    return {
        items,
        porClave,
        crea: ((c: Record<string, unknown>) => {
            const k = String(c.client_request_id);
            if (porClave.has(k)) {
                const it = items.get(porClave.get(k)!);
                return it ? { ok: true, status: 201, data: { ...it } } : { ok: false, status: 404, data: null, error: "Not Found" };
            }
            const it = { id: sig++, label: c.label, state: "pending" };
            items.set(it.id, it);
            porClave.set(k, it.id);
            return { ok: true, status: 201, data: { ...it } };
        }) as EscrituraFalsa,
    };
};
const ids = (d: unknown) => ((d as { apuntados: { item_id: number }[] }).apuntados).map((a) => a.item_id);

Deno.test("reintento idéntico el mismo día: mismo artículo, sin duplicar", async () => {
    const srv = servidorCompra();
    const m = crearMundo({}, {}, {}, { "POST shopping/item/create": srv.crea });
    const a = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Leche" }] });
    const b = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "leche" }] });
    assertEquals(ids(a.datos), ids(b.datos));
    assertEquals(srv.items.size, 1);
    assertEquals(m.escrituras.length, 2);
});

Deno.test("reintento tras borrar el artículo (404 del replay): se recrea con otra clave y el cliente recibe el nuevo", async () => {
    const srv = servidorCompra();
    const m = crearMundo({}, {}, {}, { "POST shopping/item/create": srv.crea });
    const a = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Leche" }] });
    srv.items.delete(ids(a.datos)[0]);
    const b = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Leche" }] });
    assertEquals(b.resultado?.isError, undefined);
    assertNotEquals(ids(b.datos)[0], ids(a.datos)[0]);
    assertEquals(srv.items.get(ids(b.datos)[0])?.state, "pending");
    assertEquals(m.escrituras.length, 3, "alta, replay 404 y alta con la clave siguiente");
    assertNotEquals(m.escrituras[2].cuerpo.client_request_id, m.escrituras[1].cuerpo.client_request_id);
    // un tercer intento idéntico vuelve a ser idempotente sobre el artículo recreado
    const c = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Leche" }] });
    assertEquals(ids(c.datos), ids(b.datos));
});

Deno.test("reintento cuando el artículo ya está comprado o «ya lo tengo»: se vuelve a apuntar como pendiente", async () => {
    const srv = servidorCompra();
    const m = crearMundo({}, {}, {}, { "POST shopping/item/create": srv.crea });
    const a = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Pan" }] });
    srv.items.get(ids(a.datos)[0])!.state = "checked";
    const b = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Pan" }] });
    assertNotEquals(ids(b.datos)[0], ids(a.datos)[0]);
    assertEquals(srv.items.get(ids(b.datos)[0])?.state, "pending");
    assertEquals(srv.items.size, 2);
});

Deno.test("mismo día con etiqueta distinta (o alimento distinto): artículo nuevo", async () => {
    const srv = servidorCompra();
    const m = crearMundo({}, {}, {}, { "POST shopping/item/create": srv.crea });
    const a = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Leche" }] });
    const b = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Leche entera" }] });
    const c = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Leche", alimento_id: 5 }] });
    assertEquals(new Set([...ids(a.datos), ...ids(b.datos), ...ids(c.datos)]).size, 3);
    assertEquals(srv.items.size, 3);
});

Deno.test("si el servidor sigue dando 404 en todos los intentos: fallo del artículo, sin bucle infinito", async () => {
    const m = crearMundo({}, {}, {}, { "POST shopping/item/create": { ok: false, status: 404, data: null, error: "Not Found" } });
    const { resultado } = await llamarTool(m, "apuntar_compra", { articulos: [{ etiqueta: "Leche" }] });
    assertEquals(resultado?.isError, true);
    assertEquals(m.escrituras.length, 5);
});

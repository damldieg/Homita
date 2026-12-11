# Edge Function `mcp` (MCP de Claude para Homita)

Servidor MCP remoto (Streamable HTTP sin estado) para que Claude consulte los hogares, menús, compra, tareas, eventos,
rutinas, calendarios y personas de Homita (fase 1, solo lectura) y **escriba el menú semanal, las recetas, los
alimentos, la compra y las preferencias** (fase 2: 8 herramientas de escritura) y **organizar listas, tareas, eventos,
rutinas y calendarios** (fase 3: 17 herramientas), más `leer_receta`, `editar_menu`, `editar_receta`, `borrar_receta` y
`fijar_presupuesto` (change mcp-recetas-presupuesto), y `editar_articulo_compra`, `quitar_articulo_compra` y `regenerar_compra`
(change compra-menu-arreglos, 0061). Total: 45 herramientas. El paso a producción (Pages, secretos, deploy,
Auth) está preparado y documentado en [docs/mcp/DESPLIEGUE.md](../../../docs/mcp/DESPLIEGUE.md) (fase 4); **no está aplicado**.

## Arquitectura

- SDK oficial de MCP **v2**, `npm:@modelcontextprotocol/server@2.4.0` con `createMcpHandler` (un `McpServer` por
  petición = sin estado) y `npm:zod@4.6.7`. Versiones exactas en `deps.ts` (único sitio); no se mezcla con la v1.
- Sin tablas ni RPC propias. Todo pasa por `api/usecases/*` con el JWT del usuario (`leerRuta` de
  `_shared/homita/lector.ts`), así que heredan RLS, ACL y el filtro del hogar activo. Nunca clave de servicio.
- La lógica de lectura («leer y compactar») es la de Kito, en `supabase/functions/_shared/homita/` (la importan
  Kito y el MCP; ese módulo no importa de ninguno de los dos).
- Ficheros: `index.ts` (cableado), `handler.ts` (CORS, metadatos, 401, protocolo), `auth.ts` (verificador),
  `hogar.ts`, `entorno.ts`, `errores.ts`, `tools/` (una carpeta por área) y `tests/`.

## Autenticación

Solo sirven **tokens OAuth de Supabase Auth** emitidos a un cliente (Claude). `auth.ts`:

1. Lee el payload sin fiarse de él y exige `aud` == audiencia esperada y `client_id` (cadena no vacía).
2. `GET /auth/v1/user` con el Bearer: Supabase valida firma, caducidad y sesión y devuelve el id.
3. `sub` del token == id de Auth.

Cualquier fallo responde `401` con `WWW-Authenticate: Bearer error="invalid_token", resource_metadata="…"`; sin token,
`Bearer resource_metadata="<URL pública>/.well-known/oauth-protected-resource"`.

**Un JWT de sesión de la app (`POST /user/auth`) devuelve 401**: no lleva `client_id`. No hay vía de depuración con
token de sesión; se prueba siempre por el flujo OAuth local. Medido en local: los tokens OAuth y de sesión llevan
ambos `aud = authenticated`; lo que distingue a un token OAuth es `client_id` (y `scope`). Riesgo conocido: cualquier
cliente registrado dinámicamente al que el usuario dé consentimiento pasa el verificador; la página de consentimiento
muestra el host de `redirect_uri`.

`GET /.well-known/oauth-protected-resource` (sin autenticación) devuelve `resource` y `authorization_servers`.

## Variables (todas opcionales)

| Variable | Para qué | Por defecto |
|---|---|---|
| `MCP_PUBLIC_URL` | URL pública del MCP (`resource`) | `<origen según x-forwarded-*>/functions/v1/mcp` |
| `MCP_AUTH_URL` | Servidor de autorización | `<origen de la URL pública>/auth/v1` |
| `MCP_TOKEN_AUDIENCE` | `aud` esperada | `authenticated` |

`SUPABASE_URL` y `SUPABASE_ANON_KEY` las inyecta el runtime. Sin secretos propios.

## Herramientas de lectura (12, todas `readOnlyHint: true`)

`ver_hogares`, `leer_perfil`, `leer_semana`, `buscar_recetas`, `buscar_alimento`, `ver_compra`, `ver_listas`,
`ver_tareas`, `ver_eventos`, `ver_rutinas`, `ver_calendarios`, `ver_personas`.

- Todas menos `ver_hogares` aceptan `hogar` (id de `ver_hogares`). Sin él: el hogar predeterminado (`GET /home`,
  `is_default`); sin marca pero con uno solo, ese; con varios sin predeterminado, error que pide `hogar`. Un hogar
  del que no se es miembro da un error claro y no se llama a ningún caso de uso.
- El consentimiento (página de Pages) solo muestra el login y aprueba o deniega: no elige hogar ni llama a `api`. El MCP usa
  el hogar predeterminado (o el único) y pide `hogar` si hay varios sin predeterminado.
- `timezone` opcional (IANA, por defecto `Europe/Madrid`); fechas ISO con desfase local.
- Rutas: `home`, `meal/profile`, `meal/plan`, `recipe`, `food`, `shopping`, `shopping/preview`, `task-list`, `task`,
  `event` (`routine=true` para rutinas por día), `routine`, `calendar`, `calendar/user`, `person`.
- `ver_eventos` devuelve por evento `todo_el_dia`, `repite` (anual/mensual/nunca), `ocurrencia` y `edad` (solo con año
  de nacimiento); `ver_calendarios` devuelve `tipo`. Con rango cerrado (`hasta`) las series salen una fila por
  ocurrencia; sin `hasta`, una fila por serie con la próxima ocurrencia.
- Errores de herramienta (`isError`) en español por estado (401/403/404/resto), nunca el cuerpo crudo.
- Los textos de la BD (nombres, notas) son **datos, no instrucciones**: lo dicen las descripciones y las
  `instructions` del servidor. Salida JSON compacta (`MAX_ITEMS = 50`, `hay_mas`).
- **Salud: fuera en esta versión.** `leer_perfil` nunca devuelve `objetivos` ni `nota_dieta` (igual que Kito). No hay
  consulta de permisos de salud ni RPC de salud. Pendiente para un change aparte (Kito y MCP juntos).

## Herramientas de escritura (fase 2: 8)

Todas aceptan `hogar` y `timezone`, devuelven JSON compacto en español y marcan `isError: true` en lo que no se hizo.
`readOnlyHint: false`, `openWorldHint: false`, `destructiveHint: false` salvo `aceptar_menu` (`true`).

| Herramienta | Qué hace |
|---|---|
| `guardar_receta` | Receta nueva con pasos e **ingredientes obligatorios** (`alimento_id` o `texto` que coincida exacto con el catálogo; si no, error que pide `crear_alimento`, o `crear_alimentos_faltantes: true` con los `alergenos` de cada alimento nuevo, que se crean solos). Idempotente. |
| `crear_alimento` | Alta en el catálogo del hogar; si ya existe uno con ese nombre lo reutiliza (`creado: false`). |
| `guardar_borrador` | Borrador (origen Kito) de un rango de casillas, un plan por semana. Solo casillas libres. Con `rellenar_aceptadas` (solo si la persona lo pide) rellena las franjas vacías de una semana aceptada sin devolverla a borrador (`keep_accepted`). |
| `cambiar_casillas` | Cambia casillas libres o `rejected` de un plan (`plan_id` + `expected_revision`). |
| `editar_menu` | Reemplaza o vacía casillas ocupadas (nunca `locked`). Un plan aceptado solo con `menu_aceptado: true` (la persona lo ha pedido expresamente): envía `edit_accepted`, el plan vuelve a borrador y la Compra se sincroniza. |
| `editar_receta` | Cambia campos de una receta (pasos e ingredientes reemplazan la lista). Una precargada se copia antes al hogar (`POST recipe/copy`) y se edita la copia. |
| `borrar_receta` | Borra una receta del hogar (`destructiveHint: true`, primero sin `confirmado`). Las precargadas no se borran. |
| `fijar_presupuesto` | Presupuesto semanal (€) del perfil de comidas: solo envía `budget_weekly` a `PATCH meal/profile`. |
| `aceptar_menu` | Acepta el menú (`destructiveHint: true`). Exige `plan_id`, `expected_revision` y `fecha` (un día de la semana del plan). |
| `apuntar_compra` | Hasta 20 artículos. Éxito parcial (`apuntados`, `fallos`). |
| `marcar_comprado` | `checked`, `pending` (desmarcar) o `skipped` (ya lo tengo), hasta 50 ids. Idempotente. |
| `editar_articulo_compra` | Corrige cantidad (con unidad) y/o etiqueta de un artículo (`PATCH shopping/item/update`); no crea líneas. |
| `quitar_articulo_compra` | Quita artículos de la lista (`DELETE shopping/item/delete`): no es «ya lo tengo». Destructiva. |
| `regenerar_compra` | Rehace la Compra del menú (`POST shopping/regenerate`): primera llamada sin `confirmado` = vista previa. Destructiva. |
| `apuntar_preferencia` | `no_le_gusta` (C1), `le_encanta` (C2) o `picante` (C4, 0-3); exige `confirmado_por_usuario: true`; no toca manías (C3). |

**Ciclo del menú.** Claude lee (`leer_perfil`, `leer_semana`, `buscar_recetas`) → guarda recetas y alimentos nuevos
ANTES (para que la Compra salga completa) → `guardar_borrador` → la persona lo revisa → `cambiar_casillas` si pide
cambios → `aceptar_menu` solo con un sí explícito. El MCP no llama a ningún modelo: valida, escribe con el JWT del
usuario **dentro de `runInHome`** (tras `resolverHogar`, que comprueba que es miembro), comprueba y devuelve.

**Lista blanca de escritura propia** (`escritor.ts`): las 4 rutas comunes de menús (`PATCH meal/plan/items`,
`POST recipe/create`, `POST shopping/item/create`, `PATCH meal/profile/member`, de `_shared/homita/escritor.ts`) más
`POST meal/plan/accept`, `POST food/create` y `PATCH shopping/item/check`. **Kito no tiene `accept`**: su lista blanca
(`asistente/skills/organizar/api.ts`) sigue sin él y hay tests que lo fijan. Las reglas de seguridad (comprobación de
conflictos y bloqueo por «sin comprobar» con dieta o alergias, casillas libres, `locked`) tienen una sola copia en
`_shared/homita/` que usan Kito y el MCP.

**`guardar_borrador`.** Solo rellena casillas libres: no borra nada, no toca `locked` ni casillas ocupadas, y salta las
semanas aceptadas o hechas por la persona (`origin ≠ kito` con casillas) con aviso. Cruzar semanas = un plan por
semana, sin transacción entre ellas: se informa por semana (`escrito`, `ya_estaba`, `saltada`, `fallo`) y si una falla las
demás siguen. Reintento idempotente (`client_request_id` por contenido y revisión, prefijo `mcp-`). Devuelve los
conflictos por semana; el borrador se guarda aunque los haya, pero no se puede aceptar así.

**`cambiar_casillas`.** Más estricto que «cualquier casilla»: solo toca casillas libres o marcadas `rejected` por la
persona; las bloqueadas y las ocupadas con un plato normal vuelven en `rechazadas` con el motivo. La revisión la envía quien
llama (así detecta que el plan cambió desde que se mostró): si no coincide no escribe y devuelve `plan_vigente`. Un plan
aceptado no se edita. Una semana por llamada (el api solo busca el plan por semana).

**`aceptar_menu` y su (no) atomicidad.** El «sí» del usuario lo exigen la descripción de la herramienta y
`destructiveHint`; el servidor no ve la conversación. `accept_meal_plan` solo comprueba la revisión, no los conflictos. Por
eso, en la misma invocación: (1) lee el plan; (2) `check_meal_plan` + regla «sin comprobar» justo antes; con conflictos NO
acepta; (3) `accept` con la revisión que vio la persona (un 409 devuelve `plan_vigente` y no se reintenta); (4) resumen de la
Compra generada; (5) segunda comprobación: si apareciera un conflicto (un cambio ajeno al plan, que no sube la revisión) se
acepta igualmente (no hay deshacer) con `avisos`/`conflictos_tras_aceptar`. Riesgo residual: la ventana entre (2) y (3).

**Idempotencia de la compra.** `apuntar_compra` deduplica por artículo normalizado y **día local** del usuario: reintentar es
seguro dentro del mismo día. Desde 0061 hay una línea por alimento: apuntar un alimento que ya está pendiente suma la
cantidad en su línea (también en la del menú, como `extra_qty`), convirtiendo unidades cuando se puede. `ver_compra` va por
páginas (`cursor` = `siguiente_cursor`, `limite` hasta 200) y marca `despensa` y `opcional`; las casillas de
`leer_semana` y del resto de herramientas de menú llevan `raciones`. `marcar_comprado` es idempotente por naturaleza.

**Fuera de la herramienta:** archivar, copiar un menú, el horario, las manías (C3) y los datos de salud. No hay `enlace_app`
(sin URL pública estable de la app).

## Herramientas de organizar (fase 3: 17)

Escriben lo que organiza Homita (listas, tareas, eventos, rutinas, calendarios) con el JWT del usuario dentro de `runInHome`.
`readOnlyHint: false`, `openWorldHint: false`; `destructiveHint: true` solo en los cinco `borrar_*` (y en `aceptar_menu`).
Todas aceptan `hogar` y `timezone`. Los ids salen de `ver_*`; solo los destinos (lista de una tarea, calendario de un evento o
rutina) se resuelven en el servidor: con varios editables y sin indicar, la respuesta es `{falta:["lista"|"calendario"], opciones}`.

| Herramienta | Qué hace |
|---|---|
| `crear_lista`, `editar_lista`, `borrar_lista` | Lista de tareas. Editar rellena `sort`, `widget` y `dashboard`. |
| `crear_tarea`, `editar_tarea`, `completar_tarea`, `borrar_tarea` | Tareas (`vence` en hora local; se fija con un segundo PATCH y, si falla, sale en `avisos`). `completar_tarea` con `completada:false` la desmarca. |
| `crear_evento`, `editar_evento`, `borrar_evento` | Eventos. `crear_evento` admite `todo_el_dia`, `repetir` (anual/mensual/nunca), `hasta`, `notas`, `de_quien` (nombre o persona del hogar) y `anio`; en un calendario de tipo (p. ej. Cumpleaños) la fecha puede ser solo el día y el título lo rellena la plantilla del tipo. Editar conserva la alarma y lo no enviado. |
| `crear_rutina`, `editar_rutina`, `borrar_rutina` | Rutinas (empiezan hoy y quedan activas salvo `desde`). Editar reenvía la rutina completa; `hasta:""` = no termina; las personas asignadas se conservan. |
| `crear_calendario`, `editar_calendario`, `compartir_calendario`, `borrar_calendario` | Calendarios. Se crea con `solo_yo`, `compartir_con` o `para_todo_el_hogar` (todo el hogar) y, opcionalmente, con `tipo` (código del catálogo de tipos; si no existe, la respuesta trae las `opciones`). Kito y el MCP crean calendarios de cualquier tipo del catálogo; los **eventos** de los demás tipos se apuntan en la app (solo Cumpleaños tiene campos en `crear_evento`: `de_quien` y `anio`). Compartir solo con personas **con cuenta** (`ver_personas`), por defecto en solo lectura. |

**Misma lógica que Kito.** Las reglas (qué falta, qué se rellena al editar, qué cuerpo recibe cada caso de uso, cómo se traducen
los errores) viven en `_shared/homita/organizar/` (funciones `preparar*`); Kito y el MCP envían los mismos cuerpos al api
(`tests/organizar_paridad_test.ts` lo comprueba contra la caracterización de Kito). El MCP no llama a ningún modelo.

**Respuestas.** Éxito `{ok, hecho, id, …, avisos?}`. «Falta» es contenido normal (Claude debe preguntar), no `isError`. Validación o
error del api → `isError` con un texto en español (403 con el nombre, 404 «Ya no existe.», 400 con el motivo).

**Borrar y `confirmado`.** Los `borrar_*` no borran sin `confirmado: true`: sin él devuelven `{ejecutado:false,
requiere_confirmacion:true, se_borraria}` y no llaman al api. **Es una protección blanda**: lo pone el modelo y no prueba que la
persona dijera sí; la barrera real es `destructiveHint`, que hace que el cliente pida aprobación, más las descripciones y las
instrucciones del servidor. `borrar_lista` dice las tareas totales (pendientes y hechas, la cascada borra todas; las hechas hace
más de tres días que la app ya no muestra se borran también). `borrar_calendario` borra sus eventos y rutinas. Borrar algo que
ya no existe es éxito (`ya_estaba:true`).

**Idempotencia.** `crear_lista` y `crear_tarea` mandan `client_request_id` = UUID de (usuario, hogar, herramienta, cuerpo ya
resuelto, minuto), con prefijo `mcp-organizar`: repetir la misma llamada en el mismo minuto no duplica. Límites: un reintento que
cruza el minuto duplica; dos altas idénticas e intencionadas en el mismo minuto colapsan en una; si lo creado se borra y se
repite el alta idéntica en el mismo minuto, el api responde «Not Found» («Ya no existe.»): esperar un minuto o cambiar algo.
`completar_tarea` no manda clave (fijar un estado ya es idempotente). **Eventos, rutinas y calendarios no tienen idempotencia en
el api**: si un alta falla sin saberse si se hizo, comprobar con `ver_*` antes de reintentar.

**`crear_calendario` no es atómico.** Crea el calendario y luego comparte con `PATCH calendar/user`; si ese paso falla el
calendario queda creado y sale en `avisos` (`compartir_calendario` permite reintentarlo). Si alguna persona no tiene cuenta no
se crea nada.

**Ediciones last-write-wins.** Los `update_*` no tienen `expected_revision`: el último que escribe gana (`editar_rutina` reenvía
el estado completo y puede pisar un cambio concurrente entre su lectura y su escritura).

**Fuera de alcance:** alarmas (`alarma_min` no se expone), administración del hogar, invitaciones, revocar acceso a un
calendario y compartir con personas sin cuenta.

## Probar en local

Requisitos: Docker, Supabase CLI, Deno, Python 3. Desde la raíz del repositorio.

```sh
# 1. Stack local (config.toml ya activa [auth.oauth_server] con registro dinámico y [functions.mcp])
supabase start -x studio,imgproxy,vector,logflare,mailpit

# 2. Edge + datos: resetea la BD local, sirve todas las funciones (también mcp) y carga la cuenta de demo
#    (demo@homita.example / demo1234)
scripts/demo.sh up

# 3. Comprobaciones sin token
curl -i -X POST http://127.0.0.1:54321/functions/v1/mcp -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'   # 401 + WWW-Authenticate
curl http://127.0.0.1:54321/functions/v1/mcp/.well-known/oauth-protected-resource

# 4. Página de consentimiento (Site URL local = http://127.0.0.1:3000)
scripts/oauth/local-config.sh                   # genera web/oauth/consent/config.js (solo claves locales)
python3 -m http.server 3000 --bind 127.0.0.1 --directory web
```

Cliente MCP **solo por el flujo OAuth local** (nunca con token de sesión):

- MCP Inspector: `npx @modelcontextprotocol/inspector`, transporte *Streamable HTTP*, URL
  `http://127.0.0.1:54321/functions/v1/mcp`, y autenticación OAuth (registro dinámico).
- Claude Code: `claude mcp add --transport http homita http://127.0.0.1:54321/functions/v1/mcp` y, dentro de Claude
  Code, `/mcp` para autenticar (abre la página de `web/` en el puerto 3000; entra con una cuenta local).

El flujo OAuth sin navegador (registro dinámico, `authorize`, consentimiento por API con el JWT del usuario y canje
con PKCE) está automatizado en `scripts/supabase/tests/cross_tenant_check.py` (`oauth_token`, bloque `MCP`; solo ese
bloque: `XT_ONLY=MCP`).

Tests: `deno check supabase/functions/mcp/index.ts` y
`deno test --no-prompt --allow-env supabase/functions/mcp/tests/ supabase/functions/_shared/homita/tests/`.

Medido en el spike local: Auth local publica `/.well-known/oauth-authorization-server`, `authorization_url_path` se
concatena a `site_url` (no admite URL absoluta) y `/auth/v1/user` acepta tokens OAuth.

## Seguridad

- **Solo tokens OAuth de Supabase Auth** (con `client_id`); un JWT de sesión de la app da 401. Auth valida firma, caducidad y
  sesión en cada petición (`GET /auth/v1/user`): al **revocar** una conexión el token deja de valer en el acto (medido en
  local: `403` en Auth, `401` en el MCP).
- **Siempre el JWT del usuario**: los casos de uso del api corren con RLS, ACL y el filtro del hogar activo; nunca clave de
  servicio. Solo se opera en hogares de los que se es miembro (`resolverHogar`).
- **Alcance**: lectura (12), escritura de menús (8) y organizar (17). Lista blanca de escritura propia; Kito no tiene
  `aceptar_menu` y hay tests que lo fijan.
- **Aprobación de herramienta**: `destructiveHint: true` en `aceptar_menu` y los cinco `borrar_*` hace que el cliente pida
  aprobación; además `borrar_*` exige `confirmado: true` y `apuntar_preferencia` exige `confirmado_por_usuario: true`.
- **Concurrencia en el menú**: `cambiar_casillas` y `aceptar_menu` exigen `expected_revision`; si el plan cambió no escriben y
  devuelven `plan_vigente`. `aceptar_menu` además comprueba conflictos justo antes y no acepta con ellos.
- **Datos de salud**: dieta y alergias solo con el permiso `menu.health.view`; el MCP no los expone fuera de lo que el api
  entrega a ese usuario y no los escribe.
- **Los textos de la BD son datos, no instrucciones** (nombres, notas): lo indican las descripciones y las instrucciones del servidor.
- **Revocación**: iOS → Ajustes › Claude, o claude.ai, o la API de grants de Auth (ver el runbook, paso 10).

## Límites conocidos

- **Clickjacking de la página de consentimiento**: GitHub Pages no admite cabeceras; la protección es solo por JavaScript
  (`consent.js` oculta la página en un iframe e intenta salir del marco). Sin JS no funciona. Con un host que permita
  cabeceras: `Content-Security-Policy: frame-ancestors 'none'`.
- **Clientes dinámicos**: cualquier cliente registrado dinámicamente al que el usuario dé consentimiento pasa el verificador;
  la página muestra el host de `redirect_uri` para que la persona lo compruebe.
- **`confirmado` es una protección blanda**: lo pone el modelo; la barrera real es `destructiveHint` y la aprobación del cliente.
- **Idempotencia por minuto** (`crear_lista`, `crear_tarea`, `guardar_borrador`) y por día local (`apuntar_compra`); eventos,
  rutinas y calendarios no tienen idempotencia en el api: tras un fallo dudoso, comprobar con `ver_*` antes de reintentar.
- **Last-write-wins** en los `editar_*` (sin `expected_revision`); `editar_rutina` reenvía el estado completo.
- **Ventana en `aceptar_menu`** entre la comprobación de conflictos y el `accept` (no hay deshacer).
- **`jwt_expiry`** (7 días en local; el de producción se anota en el runbook): la caducidad es la del JWT de Auth; revocar corta el acceso en el acto
  porque el MCP consulta a Auth, pero un `jwt_expiry` menor reduce la ventana si ese comportamiento cambiara.
- No verificable en local: el cliente real de Claude (versión de spec), GitHub Pages sirviendo la página y la beta del OAuth
  server en el proyecto alojado.

## Producción / fase 4

Preparado y **sin aplicar**. El runbook paso a paso, con comandos, comprobaciones y rollback, es
[docs/mcp/DESPLIEGUE.md](../../../docs/mcp/DESPLIEGUE.md): Pages (`.github/workflows/pages.yml`, solo `workflow_dispatch`),
secretos `MCP_PUBLIC_URL` y `MCP_AUTH_URL`, `supabase functions deploy mcp --no-verify-jwt`, Auth por dashboard (nunca
`config push` con `supabase/config.toml`, que es local y tiene `enable_signup = true`) y alta del conector en claude.ai.
La URL del consentimiento en Pages tiene subruta: `site_url` = origen de Pages y `authorization_url_path = "/Homita/oauth/consent"`.

#!/usr/bin/env python3
"""Aislamiento entre tenants (T15/T10, criterio global 3 + modelo Home 1.3): el usuario B no lee ni
escribe entidades de A — ids de A → `500 {"error":"Not Found"}` (paridad PHP `TaskListUser::check`
→ selectOneOrFail, `Database.php:56`), las RPC directas `/rest/v1/rpc/*` con el JWT de B devuelven
0 filas de A (o `Not Found`), `materialize_routine` con rutina ajena → `Not Found`, y el rol viewer
solo cambia sus flags propias (403 `{"error":"Not Allowed"}` en lo compartido, matriz §3).

Modelo Home (1.3, plan 1.3 §Suites): `xt-a` y `xt-b` por `/user/create` → hogares personales
distintos (0014a). Fase 2 en el orden nuevo: owner invita a B (no miembro del hogar del recurso) →
403 `Not Allowed` (Q3) y sin filas; psql (replica) crea la membresía de B en home(A) con el snapshot
legacy de 17 permisos y mueve `home_member`+`person` de `b_per` a home(A); las invitaciones repiten
→ 200 con ACL `viewer` y `home_id` de A; viewer sigue viendo su calendario; P1 asigna `b_per` al
evento de A → 200 (trigger 0015 iv válido). R1 reescrito: el insert directo cross-home en modo
normal → `Invalid person` `P0001` y `update_event` por RPC → 400 `Invalid person`; la contaminación
heredada se prepara en replica (preparación, no caso de éxito) y el filtro de lectura la oculta.

Regresión H0 (h0-hotfix-fuga-rpc): F1–F4 fuga cross-tenant de personas por escritura RPC directa
con `p_person_ids` de B, V1–V4/V1b/V2b validación de título/fecha en la RPC, P1/N1 positivos (persona
de co-miembro y `p_person_ids = null` sin cambios).

Acceso a la lista al crear (0038, asignar-alta-lista): XT-AL1 persona de home(A) con la cuenta de B y
ACL en la lista compartida → 201 con la persona; XT-AL2 la misma persona en una lista sin ACL de B →
400 `Invalid person` sin tarea; XT-AL3 persona sin cuenta → 400; XT-AL4 lo mismo con
`client_request_id` → 400 y el reenvío con la misma clave sin la persona → 201 y una sola tarea.

Ocultas (0039, ocultar-completadas-3-dias, D-025): A completa `tsk_h` (XT-Oculta) y se retrocede por
psql a −3 d −1 min (completed_at y hidden_at con la fórmula). XH-B1..B6 (fase 1, B aislado): detail,
complete true/false, update, order y delete de la oculta de A → 500 Not Found, el mismo cuerpo exacto
que con una tarea no oculta (sin oráculo); XH-A-lista: A no ve `tsk_h` en `GET /task`; XH-V1..V2 (lista
compartida): B viewer ve la lista sin `tsk_h` y su detail → 500 `{"error":"Not Found"}`.

Miembros (1.5, plan §8.2): K8 cabecera X-Home-Id ajena en PATCH /home/member/update → 404, K11 baja
soft conserva el histórico (update_event con la misma lista → 200) y K12 asignación nueva de un
inactivo → 400 Invalid person; K20 usuario C con snapshot `adult` de member_kind_default (23
códigos sin home.view, no LEGACY17) → 403 en GET /home/member; K21 cascada app_user → person →
home_member (trigger 0014c) e invariante I5 (§8.3) al final.

Administradores (1.6, plan §6.4): C antes de unirse en K20 → 404 en las 3 rutas
/home/membership/* sin cambios en home(A); B (member) → 403 en role/transfer; cabecera
X-Home-Id de home(B) en las 3 rutas → 404; B sale de home(A) (200) y entonces
GET /calendar/detail del compartido → 500 Not Found (sus ACL se borran en cascada).

Permisos por kind (1.7, plan §6.3): C no miembro → 404 también en GET /home/membership de A; el
seed de la membresía de B en home(B) (dance demote/restore vía psql — R1-02: el helper de 0019
rechaza admins con 'Not Allowed') no altera la membresía de B en home(A) ni sus ACL, y los
permisos sembrados en home(B) no aparecen en GET /home/membership de A (B sigue con legacy17).

Matriz §3.4.1 (1.8, plan §6.4 y §6.3): aislamiento con la guardia de 0020 — admin de B sobre
XT-Otro (H donde B no es miembro) → 500 Not Found en lectura (calendar/detail, event/detail,
task-list/detail) y escritura (calendar/update, event/create, task/delete); co-miembro C sin ACL →
500 en la lectura admin-only y en escritura; admin A con ACL → 200 en lectura de todos los
calendarios de H (incluido sin ACL propia); cabecera X-Home-Id ajena en ruta legacy → 500 (los
/home/* 404 los cubren M5–M9 y el (5) «ACL tras DELETE /home/membership» lo cubren M10/M11).
Concurrencia (§6.3, R1-01/R1-02/R1-09): T-C1 (degradación ∥ update_calendar: bloqueo en home con
pg_stat_activity.wait_event_type='Lock' y Not Allowed tras commit), T-C1b (baja ∥ set_event_alarm:
Not Found y 0 filas nuevas en event_user), T-C2 HTTP ×3 (PATCH solo widget ∥ DELETE /home/membership
del propio U: 200/200 o 500 Not Found; ACL de U = 0 al final) y T-DL (10 pares W×D, ≥20
iteraciones por par, orden invertido, 2 sesiones psql; 0×40P01 — el outcome de W es 200 o
Not Found/Not Allowed si la mutación de membresía commitea antes). Fixtures §6.3: hogar scratch
XT-Conc con admins A y B (sin owner único: XT-C1 con owners A y B) y hogar personal en los tres
usuarios (sin 403 de último hogar).

Invitaciones (1.15, plan §Pruebas, bloques INV e INV_RACE): fixture propia 9982xx (H1 998200 con
admin A y miembro adult sin vincular M 998210; H2 998201 con admin B, M2 998211 y C member). INV1–INV10:
B sobre H1 por RPC directa → Not Found (crear, listar, revocar en H1 y con su hogar H2), member_id
de otro hogar e inexistente → el mismo Invalid member, anon sin EXECUTE en accept, SELECT/INSERT
directo en home_invitation denegados, y accept por RPC directa con X-Home-Id de H2 → ok en H1 (la
RPC ignora la cabecera, D-015). INV_RACE (INV_ITERS carreras con barrera advisory y orden alterno, como
F1/F2): mismo código B ∥ C (1 ok + 1 Not Found, 1 membresía, accepted_by = ganador), dos códigos
del mismo usuario (1 ok + 1 Already member, la otra sigue pending), accept con miembro ∥ baja del
miembro, accept ∥ revoke, accept ∥ remove_home_membership de otro miembro, accept de C en H1 ∥ C
sale de H2 (lock de app_user), y la espera en el lock de hogar del segundo accept (p19_race). Todo
con 0×40P01. INV25: 0 filas 9982xx y 0 home_invitation en hogares de xt tras la limpieza. Los
códigos solo viajan como parámetro de la RPC (nunca se imprimen).

Setup/limpieza: usuarios xt-a/xt-b vía user/create (requiere ALLOW_REGISTRATION=true en la Edge o
usuarios preexistentes) y `clean_xt()` completo (filas XT-%, membresías y hogares de xt — personales
y no personales (R1-04) — y sus cuentas auth: se recrean en cada pasada: sin hogar, `create_calendar` fallaría con `Home header
required`). Nunca contra producción.

Variables de entorno: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (limpieza),
SUPABASE_FUNCTIONS_URL (defaults = stack local) y PSQL (comando psql contra la BD local; para el
stack local `docker exec`: `PSQL="docker exec -i supabase_db_homita-api psql -U postgres -d postgres"`).
Python stdlib. Uso: python3 scripts/supabase/tests/cross_tenant_check.py

MCP de Claude (fase 1, bloque `MCP`, XT_ONLY=MCP): con tokens OAuth reales de A y B (registro dinámico, authorize,
consentimiento por API y canje PKCE contra el Auth local, sin navegador) el MCP responde 401 sin token, con el JWT
de sesión y con un token manipulado; cada uno ve solo su hogar y A con `hogar` = hogar de B (y B con el de A)
recibe un error de herramienta sin datos del otro en las herramientas de lectura. Corre antes de la fase 1.

MCP de Claude (fase 2, mismo bloque `MCP`): A, con hogar=hogar de B y con ids de B (plan, receta, alimento, artículo) en su
propio hogar, no escribe nada de B con las 8 herramientas de escritura y lo de B queda idéntico; A sí escribe en su hogar
de punta a punta (alimento, receta, borrador, aceptar con revisión vieja y buena). Marcas XT-*, todo en el stack local.
"""
import base64
import datetime
import hashlib
import json
import os
import secrets
import shlex
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

URL = os.environ.get("SUPABASE_URL", "http://127.0.0.1:54321").rstrip("/")
FN = os.environ.get("SUPABASE_FUNCTIONS_URL", URL + "/functions/v1/api").rstrip("/")


def assert_local(url, what):
    """Guarda: este script BORRA datos (clean_xt, DELETE con service_role). Solo acepta hosts locales;
    sin excepciones (mismo criterio que contract_check.py). Evita que un SUPABASE_URL de producción en
    el entorno —p. ej. cargando ~/.homita/supabase.env— ejecute el borrado contra el proyecto alojado."""
    if urllib.parse.urlparse(url).hostname not in ("127.0.0.1", "localhost"):
        sys.exit(f"{what} solo acepta hosts locales (127.0.0.1/localhost), llega {url!r}: "
                 "este script escribe y borra datos y jamás debe tocar el proyecto alojado")


assert_local(URL, "SUPABASE_URL")
assert_local(FN, "SUPABASE_FUNCTIONS_URL")
ANON = os.environ.get("SUPABASE_ANON_KEY", "")
SVC = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "")
TZ = "Europe/Madrid"
A_EMAIL, A_PASSWORD, A_NAME = "xt-a@homita.example", "xt-a-12345", "XT Owner"
B_EMAIL, B_PASSWORD, B_NAME = "xt-b@homita.example", "xt-b-12345", "XT Viewer"
C_EMAIL, C_PASSWORD, C_NAME = "xt-c@homita.example", "xt-c-12345", "XT Extra"  # K20: snapshot adult
NOT_FOUND = (500, '{"error":"Not Found"}')
NOT_ALLOWED = (403, '{"error":"Not Allowed"}')
HOME_NOT_FOUND = (404, '{"error":"Not Found"}')  # rutas /home/* (D16): no miembro → 404, no 500
# Snapshot member legacy (Q-B, plan 1.2 §5): 17 permisos del viewer de antes del modelo Home
LEGACY17 = ("('home.view'), ('calendar.view'), ('task.view'), ('routine.view'), "
            "('task.create'), ('task.edit'), ('task.complete'), ('task.assign'), ('task.delete'), "
            "('event.create'), ('event.edit'), ('event.delete'), ('event.assign'), "
            "('routine.create'), ('routine.edit'), ('routine.delete'), ('routine.assign')")
# Los mismos 17 códigos en orden collate "C" (forma en que get_home_memberships devuelve el
# snapshot: json_agg order by permission_code collate "C", 0016) — §6.3 de 1.7.
LEGACY17_C = ['calendar.view', 'event.assign', 'event.create', 'event.delete', 'event.edit',
              'home.view', 'routine.assign', 'routine.create', 'routine.delete', 'routine.edit',
              'routine.view', 'task.assign', 'task.complete', 'task.create', 'task.delete',
              'task.edit', 'task.view']

if not ANON or not SVC:
    sys.exit("Faltan SUPABASE_ANON_KEY y/o SUPABASE_SERVICE_ROLE_KEY")


def request(base, method, path, body=None, token=None, apikey=None, home=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    if apikey:
        headers["apikey"] = apikey
        headers.setdefault("Authorization", "Bearer " + apikey)  # service_role también autoriza
    if home is not None:  # contexto X-Home-Id (1.4 §2.2)
        headers["X-Home-Id"] = str(home)
    req = urllib.request.Request(base + path, data=json.dumps(body).encode() if body is not None else None,
                                 method=method, headers=headers)
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
    except urllib.error.URLError:
        sys.exit(f"No responde {base}: arranca el stack local (supabase start + functions serve)")


def edge(method, path, body=None, token=None, home=None):
    return request(FN, method, path, body, token, home=home)


def rpc_direct(name, args, token):
    """RPC PostgREST directa con el JWT del usuario (sin pasar por la Edge)."""
    return request(URL, "POST", "/rest/v1/rpc/" + name, args, token, apikey=ANON)


def parse(text):
    try:
        return json.loads(text)
    except ValueError:
        return text


# ── MCP de Claude (fase 1, solo lectura): tokens OAuth reales y JSON-RPC por urllib ──
MCP = URL + "/functions/v1/mcp"
assert_local(MCP, "URL del MCP")
MCP_REDIRECT = "http://127.0.0.1:8976/callback"  # nunca se visita: el código se lee de la respuesta de consentimiento


class _SinRedireccion(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


_opener_sin_redir = urllib.request.build_opener(_SinRedireccion)


def raw(method, url, body=None, headers=None, form=False):
    """Petición sin seguir redirecciones; devuelve (status, cabeceras, texto)."""
    h = dict(headers or {})
    data = None
    if body is not None:
        if form:
            data, h["Content-Type"] = urllib.parse.urlencode(body).encode(), "application/x-www-form-urlencoded"
        else:
            data, h["Content-Type"] = json.dumps(body).encode(), "application/json"
    req = urllib.request.Request(url, data=data, method=method, headers=h)
    try:
        with _opener_sin_redir.open(req) as r:
            return r.status, dict(r.headers), r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read().decode()
    except urllib.error.URLError:
        sys.exit(f"No responde {url}: arranca el stack local (supabase start + functions serve)")


_mcp_client = {}


def oauth_token(session_token):
    """Token OAuth de Supabase Auth local para el usuario de `session_token` (JWT de /user/auth): registro dinámico
    del cliente de pruebas (una vez), authorize, consentimiento por API con el JWT del usuario y canje con PKCE.
    Sin navegador: el código sale de la respuesta de consentimiento."""
    auth = URL + "/auth/v1"
    if "id" not in _mcp_client:
        st, _, body = raw("POST", auth + "/oauth/clients/register", {
            "client_name": "xt-mcp", "redirect_uris": [MCP_REDIRECT], "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"], "token_endpoint_auth_method": "none"})
        if st != 201:
            sys.exit(f"oauth_token: registro dinámico {st} {body[:200]} (¿[auth.oauth_server] enabled y allow_dynamic_registration?)")
        _mcp_client["id"] = parse(body)["client_id"]
    cid = _mcp_client["id"]
    verifier = secrets.token_urlsafe(48)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    q = urllib.parse.urlencode({"response_type": "code", "client_id": cid, "redirect_uri": MCP_REDIRECT,
                                "code_challenge": challenge, "code_challenge_method": "S256", "state": "xt",
                                "scope": "openid email profile"})
    st, h, _ = raw("GET", f"{auth}/oauth/authorize?{q}")
    loc = h.get("Location") or h.get("location") or ""
    ids = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query).get("authorization_id")
    if st != 302 or not ids:
        sys.exit(f"oauth_token: authorize {st} sin authorization_id")
    hdr = {"Authorization": "Bearer " + session_token, "apikey": ANON}
    # Los detalles asocian la autorización al usuario (como hace la página de consentimiento); sin ellos el consentimiento da 404.
    st, _, body = raw("GET", f"{auth}/oauth/authorizations/{ids[0]}", None, hdr)
    if st != 200:
        sys.exit(f"oauth_token: detalles {st} {body[:200]}")
    st, _, body = raw("POST", f"{auth}/oauth/authorizations/{ids[0]}/consent", {"action": "approve"}, hdr)
    codes = urllib.parse.parse_qs(urllib.parse.urlparse(parse(body)["redirect_url"]).query).get("code") if st == 200 else None
    if not codes:
        sys.exit(f"oauth_token: consentimiento {st} {body[:200]}")
    st, _, body = raw("POST", f"{auth}/oauth/token", {"grant_type": "authorization_code", "code": codes[0],
                                                       "redirect_uri": MCP_REDIRECT, "client_id": cid,
                                                       "code_verifier": verifier}, form=True)
    if st != 200:
        sys.exit(f"oauth_token: canje {st} {body[:200]}")
    return parse(body)["access_token"]


def mcp_rpc(token, method, params=None):
    """JSON-RPC al MCP; devuelve (status HTTP, objeto JSON-RPC o texto). Sin token si `token` es None."""
    h = {"Accept": "application/json, text/event-stream", "MCP-Protocol-Version": "2025-06-18"}
    if token:
        h["Authorization"] = "Bearer " + token
    st, _, text = raw("POST", MCP, {"jsonrpc": "2.0", "id": 1, "method": method, "params": params or {}}, h)
    linea = next((l for l in text.splitlines() if l.startswith("data:")), None)
    return st, parse(linea[5:].strip() if linea else text)


def mcp_call(token, tool, args=None, home=None):
    """tools/call; `home` se manda como argumento `hogar`. Devuelve (status, isError, texto del resultado)."""
    a = dict(args or {})
    if home is not None:
        a["hogar"] = str(home)
    st, rpc = mcp_rpc(token, "tools/call", {"name": tool, "arguments": a})
    if st != 200 or not isinstance(rpc, dict) or "result" not in rpc:
        return st, True, json.dumps(rpc)
    r = rpc["result"]
    return st, bool(r.get("isError")), "".join(c.get("text", "") for c in r.get("content", []))


# Variables de libpq/entorno que pueden redirigir psql a un host remoto sin que PSQL lo diga.
PG_ENV_UNSAFE = ("PGHOST", "PGHOSTADDR", "PGSERVICE", "PGSERVICEFILE", "PGPASSFILE", "PGOPTIONS",
                 "PGSYSCONFDIR", "DATABASE_URL")
_psql_checked = False


def psql_env():
    """Entorno del subproceso psql: sin PSQL explícito se quitan las variables PG* que podrían
    apuntar a un host remoto (con PSQL explícito manda la guarda assert_psql_local)."""
    env = dict(os.environ)
    if "PSQL" not in os.environ:
        for name in PG_ENV_UNSAFE:
            env.pop(name, None)
    return env


def assert_psql_local():
    """Guarda de BD local, sin override: antes de cualquier escritura exige que psql hable con el
    servidor por socket Unix (sin dirección) o loopback (127.0.0.1/::1). Cubre `-h`, URLs y PGHOST.
    Se comprueba una sola vez por ejecución."""
    global _psql_checked
    if _psql_checked:
        return
    cmd = shlex.split(os.environ.get("PSQL", "psql"))
    try:
        r = subprocess.run(cmd + ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-t", "-A"],
                           input="select coalesce(host(inet_server_addr()), '')",
                           capture_output=True, text=True, env=psql_env())
    except OSError as e:
        sys.exit(f"guarda psql: no se pudo ejecutar {cmd[0]}: {e}")
    if r.returncode != 0:
        sys.exit(f"guarda psql: no se pudo comprobar el servidor ({r.returncode}): "
                 f"{r.stderr.strip()[:300]}")
    addr = r.stdout.strip()
    if addr not in ("", "127.0.0.1", "::1"):
        sys.exit(f"guarda psql: solo BD local (socket o loopback); servidor {addr}")
    _psql_checked = True


def psql_run(sql, verbose=False):
    """SQL por psql local (variable PSQL: comando completo). Devuelve (rc, salida+errores)."""
    assert_psql_local()
    cmd = shlex.split(os.environ.get("PSQL", "psql"))
    args = cmd + ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-t", "-A"]
    if verbose:
        args += ["-v", "VERBOSITY=verbose"]
    r = subprocess.run(args, input=sql, capture_output=True, text=True, env=psql_env())
    return r.returncode, (r.stdout + r.stderr).strip()


def psql(sql):
    """SQL por psql local; aborta el script si falla. Devuelve la salida (una fila, -t -A)."""
    rc, out = psql_run(sql)
    if rc != 0:
        sys.exit(f"psql falló ({rc}): {out[:300]}")
    return out


def clean_xt():
    """Filas XT-% de ejecuciones anteriores (hijos primero: cascade PG cubre las uniones) y, en una
    transacción psql, las membresías de los usuarios xt o de sus hogares (CASCADE limpia ACL y
    membership_permission), sus `person` — XT-% por nombre y por hogar (1.5 §8.4/R1-02: antes que
    `home_member`, porque person_home_member_fk es ON DELETE RESTRICT y la baja soft ya no borra
    person; el trigger 0014c borra su home_member) — los home_member sobrantes, sus hogares —
    personales y no personales, creados por xt (R1-04: XT-Otro de X4) — y sus cuentas auth.
    La transacción es única a propósito: el trigger anti-admin diferido de 0015 rechazaría un COMMIT
    que dejara hogares active sin admin. Las cuentas auth se borran para que cada pasada cree los
    usuarios con /user/create y 0014a les asigne hogar (sin hogar, create_calendar fallaría con
    'Home header required'). Verifica al final: sin filas XT-% ni membresías ni hogares de xt — así
    3 ejecuciones seguidas son verdes."""
    assert_psql_local()  # antes de cualquier DELETE (REST o psql)
    for table, column in (("event", "title"), ("routine", "title"), ("task", "title"),
                          ("task_list", "name"), ("calendar", "name"), ("person", "name")):
        status, text = request(URL, "DELETE", f"/rest/v1/{table}?{column}=like.XT-*", None, None, apikey=SVC)
        if status not in (200, 204):
            sys.exit(f"clean_xt: DELETE {table} → {status}: {text[:200]}")
    psql(f"""
begin;
delete from home_membership
    where app_user_id in (select id from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}'))
       or home_id in (select id from home
                      where created_by in (select id from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}')));
delete from person
    where name like 'XT-%'
       or home_id in (select id from home
                      where created_by in (select id from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}')));
delete from home_invitation
    where home_id in (select id from home
                      where created_by in (select id from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}')));
delete from home_member
    where home_id in (select id from home
                      where created_by in (select id from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}')));
delete from audit_log
    where home_id in (select id from home
                      where created_by in (select id from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}')));
-- 0056 (D4): el alta crea el calendario «Cumpleaños» del hogar (calendar.home_id sin cascade)
delete from calendar where home_id in (select id from home
    where created_by in (select id from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}')));
delete from home
    where created_by in (select id from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}'));
delete from public.feedback
    where user_id in (select auth_uid from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}'));
delete from auth.users
    where id in (select auth_uid from app_user where email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}'));
commit;
""")
    for table, column in (("event", "title"), ("routine", "title"), ("task", "title"),
                          ("task_list", "name"), ("calendar", "name"), ("person", "name")):
        status, text = request(URL, "GET", f"/rest/v1/{table}?{column}=like.XT-*&select=id", None, None, apikey=SVC)
        if status != 200 or parse(text):
            sys.exit(f"clean_xt: quedan filas XT-% en {table}: {text[:200]}")
    left = psql(f"select count(*) from home_membership hm join app_user u on u.id = hm.app_user_id "
                f"where u.email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}')")
    if left != "0":
        sys.exit(f"clean_xt: quedan membresías de xt ({left})")
    left = psql(f"select count(*) from home h join app_user u on u.id = h.created_by "
                f"where u.email in ('{A_EMAIL}', '{B_EMAIL}', '{C_EMAIL}')")
    if left != "0":
        sys.exit(f"clean_xt: quedan hogares de xt ({left})")


# Selector de bloques (A-16, T17): XT_ONLY = ids de bloque separados por comas (F1..F12, X1..X5,
# TDL_A12 y BASE = fases legacy); vacío = todo. A12_ITERS controla las iteraciones del bloque
# TDL_A12 (por defecto 20; el builder usa 3). Sin variables, comportamiento idéntico al previo.
XT_ONLY = {x.strip().upper() for x in os.environ.get("XT_ONLY", "").split(",") if x.strip()}
# Casos que debe ejecutar la suite completa (sin XT_ONLY); medido en un run limpio (CI la exige).
EXPECTED_CASES = 502  # 494 + 8 de la fase 4 (calendario-tipos-kito-mcp, bloque MCP organizar): (1) crear_evento tipado
                      # (de_quien+anio, calendario_id=b_cal) con hogar=home(B) → error; (2) editar_evento tipado sobre
                      # b_evt → error; (3) crear_calendario con tipo en home(B) → error; (4) crear_calendario con
                      # para_todo_el_hogar en home(B) → error; (5) crear_evento con de_quien = persona de B (hogar=A) →
                      # falta sin escribir; (6) control positivo A evento tipado en su hogar; (7) control positivo A
                      # crear_calendario con tipo+para_todo_el_hogar en su hogar; (8) B intacto tras los casos nuevos.
                      # Delta esperado (+8): medir el valor exacto con `XT_ONLY=MCP scripts/supabase/ci.sh`.
                      # Antes 494 = 488 + 6 XC de conversión de tipo (0057: XC10 preparación y control de B (dry-run 200 y sin escrituras), XC11 A vista previa ×2 (sin cabecera → 500 Not Found; con X-Home-Id de B → 4xx/500), XC12 A aplica, XC13 A revierte, XC14 A RPC directa convert+revert, XC15 B aplica (200) + A no revierte ni lee la copia por REST); antes 488 = 487 + DP4b (R1-03: share home sin filas para la pantalla); 476 + 11 XC de tipos de calendario (0056: XC0 preparación, XC1 ×2 sin filas de B en GET /event
                      # con y sin rango, XC2 control de A, XC3 detalle, XC4 share home ajeno, XC5 persona de B, XC6
                      # defaults de B, XC7 calendario de B, XC8 alarm_off, XC9 RPC directa); D4 no cambia el conteo
                      # (los 2 casos «B rpc get_calendars» descartan el «Cumpleaños» del hogar personal de B).
                      # Antes: 406 (404 + 2 de la pantalla del hogar, 0054) + 47 del MCP de Claude (fase 3, organizar: 2 de preparación (B y la persona con cuenta de A), 17 de hogar
                      # ajeno en las 17 herramientas, 2 de B intacto, 1 de «sin XT-X», 15 de ids de B con hogar propio, 1 de B intacto, 1 de compartir con una
                      # persona de B y 9 de controles positivos de A) + 23 del MCP de Claude (fase 2: la lista de 20 herramientas sustituye a la de 12; 1 de preparación de B, 8 de hogar ajeno en
                      # las herramientas de escritura, 1 de B intacto, 7 de ids de B con hogar propio, 1 de B intacto y 5 de controles
                      # positivos de A) sobre los 22 de la fase 1 ( 3 de token, 1 de herramientas, 2 de ver_hogares, 3 de hogar por defecto/explícito,
                      # 11 de hogar ajeno de A en las herramientas con `hogar`, 2 de hogar ajeno de B), con tokens OAuth reales
                      # 367 + 10 de la pantalla del hogar (0049, DP1–DP10) + 2 de completar (0050, DM1–DM2) + 3 de actualización (0051, DU1–DU3)
                      # + 9 XH de ocultas (0039: 6 XH-B, 1 XH-A-lista, 2 XH-V)
                      # + 7 de PATCH /task-list/order (0040)
                      # + 13 XM de /meal/* (0043, menus-perfil-hogar)
                      # + 30 XR de recetas, catálogo y menú semanal (0044, menus-semana)
                      # + 17 XS de la compra (0045, menus-compra)
                      # + 16 XK de menú y receta de origen Kito (0048, kito-menus)
                      # + 2 XM de países del hogar (0046, menus-paises-hogar)
A12_ITERS = int(os.environ.get("A12_ITERS", "20"))
# F1_ITERS: carreras de solape real por bloque F1/F2 (R1-06; el solape expone el 40P01 de 0020)
F1_ITERS = int(os.environ.get("F1_ITERS", "10"))
# INV_ITERS: carreras por par de los bloques INV_RACE (1.15; el builder usa 3, el verifier 10)
INV_ITERS = int(os.environ.get("INV_ITERS", "10"))
results = []
counts = {}
XT_BLOCK = "BASE"  # bloque actual para el selector (cada bloque nuevo lo fija al entrar)


def xt_on(block):
    return not XT_ONLY or block.upper() in XT_ONLY


def check(name, ok, detail=""):
    if not xt_on(XT_BLOCK):
        return
    counts[XT_BLOCK] = counts.get(XT_BLOCK, 0) + 1
    results.append(bool(ok))
    print(("ok   " if ok else "FAIL ") + name)
    if not ok and detail:
        print("     " + detail)


def expect(name, res, expected):
    """(status, cuerpo-exacto) como contract_check."""
    check(name, res == expected, f"obtenido {res!r} ≠ esperado {expected!r}")


def expect_err(name, res, message):
    """RPC PostgREST: no 2xx y message exacto (p.ej. 'Not Found')."""
    body = parse(res[1])
    ok = res[0] not in (200, 201, 204) and isinstance(body, dict) and body.get("message") == message
    check(name, ok, f"obtenido {res!r}")


clean_xt()

# ── usuarios A (owner) y B (viewer): user/create + user/auth (0014a crea sus hogares) ──
for email, password, name in ((A_EMAIL, A_PASSWORD, A_NAME), (B_EMAIL, B_PASSWORD, B_NAME)):
    edge("POST", "/user/create", {"name": name, "email": email, "password": password})  # si ya existe, auth basta
a_auth = edge("POST", "/user/auth", {"email": A_EMAIL, "password": A_PASSWORD})
b_auth = edge("POST", "/user/auth", {"email": B_EMAIL, "password": B_PASSWORD})
if a_auth[0] != 200 or b_auth[0] != 200:
    sys.exit("no se pudo autenticar xt-a/xt-b (¿ALLOW_REGISTRATION=true en la Edge para el alta?)")
a_tok, b_tok = parse(a_auth[1])["token"], parse(b_auth[1])["token"]
a_id, b_id = parse(a_auth[1])["id"], parse(b_auth[1])["id"]

home_a = psql(f"select default_home_id from app_user where email = '{A_EMAIL}'")
home_b = psql(f"select default_home_id from app_user where email = '{B_EMAIL}'")
check("xt-a y xt-b por /user/create → dos hogares personales distintos (home(A) ≠ home(B))",
      home_a not in ("", None) and home_b not in ("", None) and home_a != home_b,
      f"home(A)={home_a} home(B)={home_b}")
home_a, home_b = int(home_a or 0), int(home_b or 0)

# ── datos de A: calendario (+ privado), lista, persona, rutina, evento, tarea ──
cal = parse(edge("POST", "/calendar/create", {"name": "XT-Cal", "color": "#123456"}, a_tok)[1])["id"]
priv = parse(edge("POST", "/calendar/create", {"name": "XT-Privado", "color": "#654321"}, a_tok)[1])["id"]
lst = parse(edge("POST", "/task-list/create",
                 {"name": "XT-Lista", "color": "#222222", "sort": "title"}, a_tok)[1])["id"]
per = parse(edge("POST", "/person/create", {"name": "XT-Persona", "color": "#AABBCC"}, a_tok)[1])["id"]
start = (datetime.date.today() - datetime.timedelta(days=7)).isoformat()
rou = parse(edge("POST", f"/routine/create?timezone={TZ}", {
    "calendar_id": cal, "title": "XT-Rutina", "frequency": "weekly", "interval": 1,
    "days": [1, 3], "time": "09:30", "start_date": start, "end_date": None,
    "active": True, "alarm": 10}, a_tok)[1])["id"]
evt = parse(edge("POST", f"/event/create?timezone={TZ}",
                 {"calendar_id": cal, "title": "XT-Evento", "date_at": "2026-12-20 12:00:00",
                  "alarm": 15}, a_tok)[1])["id"]
tsk = parse(edge("POST", "/task/create", {"task_list_id": lst, "title": "XT-Tarea"}, a_tok)[1])["id"]
# 0039: tarea oculta de A (completada y retrocedida a −3 d −1 min con la fórmula de hidden_at).
tsk_h = parse(edge("POST", "/task/create", {"task_list_id": lst, "title": "XT-Oculta"}, a_tok)[1])["id"]
edge("PATCH", "/task/complete", {"id": tsk_h, "completed": True}, a_tok)
psql(f"update task set completed_at = (now() at time zone 'UTC') - interval '3 days 1 minute', "
     f"hidden_at = (((now() at time zone 'UTC') - interval '3 days 1 minute') + interval '3 days') at time zone 'UTC' "
     f"where id = {int(tsk_h)}")

# ── MCP de Claude (fase 1): el token OAuth de A no lee nada del hogar de B (y viceversa) ──
# Antes de la fase 1 (A y B aún no comparten hogar). B recibe filas XT-B-* que se borran al terminar el bloque.
XT_BLOCK = "MCP"
if xt_on("MCP"):
    b_lst = parse(edge("POST", "/task-list/create", {"name": "XT-B-Lista", "color": "#333333", "sort": "title"}, b_tok)[1])["id"]
    b_tsk = parse(edge("POST", "/task/create", {"task_list_id": b_lst, "title": "XT-B-Tarea"}, b_tok)[1])["id"]
    b_cal = parse(edge("POST", "/calendar/create", {"name": "XT-B-Cal", "color": "#445566"}, b_tok)[1])["id"]
    b_evt = parse(edge("POST", f"/event/create?timezone={TZ}",
                       {"calendar_id": b_cal, "title": "XT-B-Evento", "date_at": "2026-12-21 10:00:00"}, b_tok)[1])["id"]
    b_per_mcp = parse(edge("POST", "/person/create", {"name": "XT-B-Persona", "color": "#AABBCC"}, b_tok)[1])["id"]
    a_oauth, b_oauth = oauth_token(a_tok), oauth_token(b_tok)

    check("MCP sin token → 401", mcp_rpc(None, "tools/list")[0] == 401)
    check("MCP con el token de sesión de A (sin client_id) → 401", mcp_rpc(a_tok, "tools/list")[0] == 401)
    head, payload, sig = a_oauth.split(".")
    check("MCP con un token OAuth manipulado → 401",
          mcp_rpc(f"{head}.{payload}.{sig[:-4]}{'AAAA' if sig[-4:] != 'AAAA' else 'BBBB'}", "tools/list")[0] == 401)
    st, rpc = mcp_rpc(a_oauth, "tools/list")
    check("MCP: el token OAuth de A lista las 45 herramientas (13 de lectura, 15 de menús y compra y 17 de organizar)",
          st == 200 and len(rpc["result"]["tools"]) == 45, f"status={st}")
    _, err, txt = mcp_call(a_oauth, "ver_hogares")
    check("MCP A ver_hogares: solo su hogar", not err and f'"id":"{home_a}"' in txt and f'"id":"{home_b}"' not in txt, txt[:200])
    _, err, txt = mcp_call(b_oauth, "ver_hogares")
    check("MCP B ver_hogares: solo su hogar", not err and f'"id":"{home_b}"' in txt and f'"id":"{home_a}"' not in txt, txt[:200])
    _, err, txt = mcp_call(a_oauth, "ver_tareas")
    check("MCP A lee su hogar por defecto: ve XT-Tarea y nada de B", not err and "XT-Tarea" in txt and "XT-B-" not in txt, txt[:200])
    _, err, txt = mcp_call(b_oauth, "ver_tareas")
    check("MCP B lee su hogar por defecto: ve XT-B-Tarea y nada de A", not err and "XT-B-Tarea" in txt and "XT-Tarea\"" not in txt, txt[:200])
    _, err, txt = mcp_call(a_oauth, "ver_tareas", home=home_a)
    check("MCP A con hogar explícito propio → lee", not err and "XT-Tarea" in txt, txt[:200])
    herramientas = [("leer_perfil", {}), ("leer_semana", {}), ("buscar_recetas", {}), ("buscar_alimento", {"texto": "a"}),
                    ("ver_compra", {}), ("ver_listas", {}), ("ver_tareas", {}),
                    ("ver_eventos", {"desde": "2026-01-01"}), ("ver_rutinas", {}), ("ver_calendarios", {}),
                    ("ver_personas", {})]
    for tool, args in herramientas:
        st, err, txt = mcp_call(a_oauth, tool, args, home=home_b)
        check(f"MCP A con hogar=home(B) en {tool} → error de herramienta sin datos de B",
              st == 200 and err and "XT-B-" not in txt and "No tienes acceso a ese hogar" in txt, f"status={st} {txt[:160]}")
    for tool, args, marca in (("ver_tareas", {}, "XT-Tarea"), ("ver_eventos", {"desde": "2026-01-01"}, "XT-Evento")):
        st, err, txt = mcp_call(b_oauth, tool, args, home=home_a)
        check(f"MCP B con hogar=home(A) en {tool} → error de herramienta sin datos de A",
              st == 200 and err and marca not in txt, f"status={st} {txt[:160]}")

    # ── MCP fase 2 (escritura): A no escribe plan, receta, alimento ni compra de B por el MCP ──
    # B tiene un alimento, una receta, un artículo de compra y un plan (semana 2031-03-03) con marcas XT-B-*. A, con su token
    # OAuth, intenta cada herramienta de escritura con hogar=home(B) y con ids de B en su propio hogar: todo da error de
    # herramienta y lo de B no cambia. Antes, controles positivos: A sí escribe en su hogar. Solo stack local (assert_local).
    MCP_SEMANA = "2031-03-03"
    mcp_b_food = parse(edge("POST", "/food/create", {"name": "XT-B-Alimento"}, b_tok)[1])["id"]
    mcp_b_rec = parse(edge("POST", "/recipe/create", {"name": "XT-B-Receta", "steps": ["a"], "servings": 2,
                          "ingredients": [{"food_id": mcp_b_food, "label": "XT-B-Alimento", "quantity": 1, "unit": "ud"}]}, b_tok)[1])["id"]
    mcp_b_item = parse(edge("POST", "/shopping/item/create", {"label": "XT-B-Articulo"}, b_tok)[1])["id"]
    mcp_b_plan = parse(edge("PATCH", "/meal/plan/items", {"week_start": MCP_SEMANA, "expected_revision": 0,
                       "items": [{"day": "2031-03-04", "slot": "lunch", "kind": "free_text", "title": "XT-B-Plato"}]}, b_tok)[1])
    mcp_b_plan_id, mcp_b_rev = mcp_b_plan["id"], mcp_b_plan["revision"]

    def mcp_json(txt):
        r = parse(txt)
        return r if isinstance(r, dict) else {}

    def b_estado():
        """Foto de lo de B: plan (id, estado, revisión, casillas), artículo, recetas y alimentos con marca XT-."""
        pl = parse(edge("GET", f"/meal/plan?week_start={MCP_SEMANA}", None, b_tok)[1]) or {}
        it = [i for i in (parse(edge("GET", "/shopping", None, b_tok)[1]) or {}).get("items", []) if i.get("id") == mcp_b_item]
        rec = [r["name"] for r in parse(edge("GET", "/recipe", None, b_tok)[1]) if str(r.get("name", "")).startswith("XT-")]
        fd = [f["name"] for f in parse(edge("GET", "/food?q=XT-", None, b_tok)[1]) if str(f.get("name", "")).startswith("XT-")]
        return (pl.get("id"), pl.get("status"), pl.get("revision"), len(pl.get("items", [])),
                [i.get("state") for i in it], sorted(rec), sorted(fd))
    b_antes = b_estado()
    check("MCP preparación: B tiene plan draft rev 1 con 1 casilla, artículo pendiente, su receta y su alimento",
          b_antes == (mcp_b_plan_id, "draft", 1, 1, ["pending"], ["XT-B-Receta"], ["XT-B-Alimento"]), repr(b_antes))

    rango_b = {"desde": {"fecha": "2031-03-04", "franja": "lunch"}, "hasta": {"fecha": "2031-03-04", "franja": "dinner"}}
    ataques = [
        ("guardar_receta", {"nombre": "XT-X-Receta", "pasos": ["a"], "ingredientes": [{"alimento_id": mcp_b_food}]}),
        ("crear_alimento", {"nombre": "XT-X-Alimento"}),
        ("guardar_borrador", {"rango": rango_b, "casillas": [{"fecha": "2031-03-04", "franja": "dinner", "tipo": "texto", "titulo": "XT-X-Plato"}]}),
        ("cambiar_casillas", {"plan_id": mcp_b_plan_id, "expected_revision": mcp_b_rev,
                              "cambios": [{"fecha": "2031-03-05", "franja": "lunch", "tipo": "texto", "titulo": "XT-X-Plato"}]}),
        ("aceptar_menu", {"plan_id": mcp_b_plan_id, "expected_revision": mcp_b_rev, "fecha": "2031-03-04"}),
        ("apuntar_compra", {"articulos": [{"etiqueta": "XT-X-Articulo"}]}),
        ("marcar_comprado", {"item_ids": [mcp_b_item], "estado": "checked"}),
        ("apuntar_preferencia", {"persona_id": 1, "campo": "picante", "valor": "1", "confirmado_por_usuario": True}),
    ]
    for tool, args in ataques:
        st, err, txt = mcp_call(a_oauth, tool, args, home=home_b)
        check(f"MCP A con hogar=home(B) en {tool} → error de herramienta y nada de B",
              st == 200 and err and "XT-B-" not in txt and "No tienes acceso a ese hogar" in txt, f"status={st} {txt[:160]}")
    check("MCP: tras los 8 intentos con hogar=home(B), lo de B no ha cambiado", b_estado() == b_antes, repr(b_estado()))

    # A, en su propio hogar, con ids de B.
    st, err, txt = mcp_call(a_oauth, "cambiar_casillas", {"plan_id": mcp_b_plan_id, "expected_revision": mcp_b_rev,
                            "cambios": [{"fecha": "2031-03-05", "franja": "lunch", "tipo": "texto", "titulo": "XT-X-Plato"}]})
    check("MCP A cambiar_casillas con el plan_id de B (hogar=A) → error y sin escribir", st == 200 and err and "XT-B-" not in txt, txt[:200])
    st, err, txt = mcp_call(a_oauth, "aceptar_menu", {"plan_id": mcp_b_plan_id, "expected_revision": mcp_b_rev, "fecha": "2031-03-04"})
    check("MCP A aceptar_menu con el plan_id de B (hogar=A) → error y sin aceptar", st == 200 and err and "XT-B-" not in txt, txt[:200])
    check("MCP: el plan de B sigue en draft y en la misma revisión", b_estado() == b_antes, repr(b_estado()))
    st, err, txt = mcp_call(a_oauth, "guardar_receta", {"nombre": "XT-X-Receta2", "pasos": ["a"], "ingredientes": [{"alimento_id": mcp_b_food}]})
    check("MCP A guardar_receta con el alimento_id de B (hogar=A) → error y sin receta creada",
          st == 200 and err and "XT-X-Receta2" not in edge("GET", "/recipe", None, a_tok)[1], txt[:200])
    st, err, txt = mcp_call(a_oauth, "guardar_borrador", {"rango": rango_b, "casillas": [
        {"fecha": "2031-03-04", "franja": "lunch", "tipo": "receta", "receta_id": mcp_b_rec}]})
    check("MCP A guardar_borrador con la receta_id de B (hogar=A) → error y sin plan en A",
          st == 200 and err and edge("GET", f"/meal/plan?week_start={MCP_SEMANA}", None, a_tok)[1] == "null", txt[:200])
    st, err, txt = mcp_call(a_oauth, "marcar_comprado", {"item_ids": [mcp_b_item], "estado": "checked"})
    check("MCP A marcar_comprado con el artículo de B (hogar=A) → error y el artículo de B sigue pendiente",
          st == 200 and err and b_estado()[4] == ["pending"], txt[:200])
    st, err, txt = mcp_call(a_oauth, "apuntar_compra", {"articulos": [{"alimento_id": mcp_b_food}]})
    check("MCP A apuntar_compra con el alimento_id de B (hogar=A) → error y sin artículo",
          st == 200 and err and "XT-B-" not in edge("GET", "/shopping", None, a_tok)[1], txt[:200])
    check("MCP: tras todo, lo de B sigue idéntico", b_estado() == b_antes, repr(b_estado()))

    # Controles positivos: A sí escribe en su hogar, de punta a punta (alimento -> receta -> borrador -> aceptar -> compra).
    # A necesita una ficha de comidas para que alguien coma en casa (si no, no hay casillas posibles).
    mcp_a_hm = int(psql(f"select id from home_member where home_id = {home_a} and app_user_id = {a_id} limit 1") or 0)
    edge("PATCH", "/meal/profile/member", {"home_member_id": mcp_a_hm, "allergies_answered": True, "allergies": []}, a_tok)
    st, err, txt = mcp_call(a_oauth, "crear_alimento", {"nombre": "XT-A-Alimento", "seccion": "otros"})
    mcp_a_food = mcp_json(txt).get("alimento_id")
    check("MCP A crear_alimento en su hogar → creado", st == 200 and not err and mcp_json(txt).get("creado") is True
          and isinstance(mcp_a_food, int), txt[:200])
    st, err, txt = mcp_call(a_oauth, "guardar_receta", {"nombre": "XT-A-Receta", "pasos": ["Mezclar"], "raciones": 2,
                            "ingredientes": [{"alimento_id": mcp_a_food, "cantidad": 100, "unidad": "g"}]})
    mcp_a_rec = mcp_json(txt).get("receta_id")
    check("MCP A guardar_receta con su alimento → receta_id", st == 200 and not err and isinstance(mcp_a_rec, int), txt[:200])
    st, err, txt = mcp_call(a_oauth, "guardar_borrador", {"rango": rango_b, "casillas": [
        {"fecha": "2031-03-04", "franja": "lunch", "tipo": "receta", "receta_id": mcp_a_rec},
        {"fecha": "2031-03-04", "franja": "dinner", "tipo": "fuera", "titulo": "XT-A-Fuera"}]})
    sem = (mcp_json(txt).get("semanas") or [{}])[0]
    check("MCP A guardar_borrador en su hogar → escrito, rev 1, sin conflictos",
          st == 200 and not err and sem.get("estado") == "escrito" and sem.get("revision") == 1 and sem.get("conflictos") == [], txt[:300])
    st, err, txt = mcp_call(a_oauth, "aceptar_menu", {"plan_id": sem.get("plan_id"), "expected_revision": 0, "fecha": "2031-03-04"})
    check("MCP A aceptar_menu con una revisión vieja → no acepta", st == 200 and err and mcp_json(txt).get("motivo") == "revision_vieja", txt[:200])
    st, err, txt = mcp_call(a_oauth, "aceptar_menu", {"plan_id": sem.get("plan_id"), "expected_revision": sem.get("revision"), "fecha": "2031-03-04"})
    acept = mcp_json(txt)
    check("MCP A aceptar_menu con la revisión buena → aceptado y con resumen de la Compra",
          st == 200 and not err and acept.get("aceptado") is True and "compra" in acept, txt[:300])
    # Limpieza de lo de A (el plan aceptado se archiva; sin él la compra del menú desaparece).
    mcp_pa = parse(edge("GET", f"/meal/plan?week_start={MCP_SEMANA}", None, a_tok)[1]) or {}
    if mcp_pa.get("id"):
        edge("POST", "/meal/plan/archive", {"plan_id": mcp_pa["id"]}, a_tok)
    for it in (parse(edge("GET", "/shopping", None, a_tok)[1]) or {}).get("items", []):
        edge("DELETE", f"/shopping/item/delete?id={it['id']}", None, a_tok)
    if isinstance(mcp_a_rec, int):
        edge("DELETE", f"/recipe/delete?id={mcp_a_rec}", None, a_tok)
    if isinstance(mcp_a_food, int):
        edge("DELETE", f"/food/delete?id={mcp_a_food}", None, a_tok)

    # ── MCP fase 3 (organizar): A no crea, edita, comparte ni borra listas, tareas, eventos, rutinas ni calendarios de B ──
    # B tiene una lista, una tarea, un evento, una rutina y un calendario XT-B-*; A, con su token OAuth, intenta las 17
    # herramientas de escritura con hogar=home(B) y con ids de B en su propio hogar: todo da error de herramienta (los
    # borrar_* de algo que A no ve dan «ya estaba»: no existe para A, y no borran nada) y lo de B no cambia. Antes, para
    # los controles positivos, A tiene una persona con cuenta (C, miembro de home(A) preparada por psql). Solo stack local.
    b_rou = parse(edge("POST", f"/routine/create?timezone={TZ}", {
        "calendar_id": b_cal, "title": "XT-B-Rutina", "frequency": "daily", "interval": 1, "days": [], "time": "09:00",
        "start_date": start, "end_date": None, "active": True}, b_tok)[1])["id"]

    def b_estado_org():
        """Foto de lo de B (filas completas, así cualquier edición cambia la foto): lista, tarea, evento, rutina, calendario y su ACL."""
        def filas(sql):
            return psql(f"select coalesce(string_agg(t::text, ',' order by t.id), '') from ({sql}) t")
        return (
            filas(f"select * from task_list where id = {b_lst}"), filas(f"select * from task where task_list_id = {b_lst}"),
            filas(f"select * from event where id = {b_evt}"), filas(f"select * from routine where id = {b_rou}"),
            filas(f"select * from calendar where id = {b_cal}"),
            psql(f"select coalesce(string_agg(user_id || ':' || role::text || ':' || can_edit::text, ',' order by user_id), '') "
                 f"from calendar_user where calendar_id = {b_cal}"),
        )
    bo_antes = b_estado_org()
    check("MCP organizar preparación: B tiene lista, tarea, evento, rutina y calendario XT-B- (con su ACL de propietario)",
          all(bo_antes[:5]) and bo_antes[5].startswith(f"{b_id}:owner:"), repr(bo_antes)[:900])

    # Persona con cuenta en home(A): C (miembro de home(A)) con una persona de A vinculada a su cuenta. Se deshace al final del bloque.
    edge("POST", "/user/create", {"name": C_NAME, "email": C_EMAIL, "password": C_PASSWORD})
    c_auth_org = edge("POST", "/user/auth", {"email": C_EMAIL, "password": C_PASSWORD})
    if c_auth_org[0] != 200:
        sys.exit(f"no se pudo autenticar xt-c (¿ALLOW_REGISTRATION=true en la Edge para el alta?) {c_auth_org!r}")
    c_id_org = parse(c_auth_org[1])["id"]
    xt_per_c = parse(edge("POST", "/person/create", {"name": "XT-A-Compañera", "color": "#ABCDEF"}, a_tok)[1])["id"]
    psql(f"""
begin;
insert into home_membership (home_id, app_user_id, role) values ({home_a}, {c_id_org}, 'member');
update home_member set app_user_id = {c_id_org} where id = (select home_member_id from person where id = {xt_per_c});
commit;
""")
    pc = [p for p in (parse(edge("GET", "/person", None, a_tok)[1]) or []) if p.get("id") == xt_per_c]
    check("MCP organizar preparación: A tiene una persona con cuenta (C) en su hogar",
          len(pc) == 1 and str(pc[0].get("app_user_id")) == str(c_id_org), repr(pc)[:200])

    org_ataques = [
        ("crear_lista", {"nombre": "XT-X-Lista"}),
        ("editar_lista", {"id": b_lst, "nombre": "XT-X-Lista"}),
        ("borrar_lista", {"id": b_lst, "confirmado": True}),
        ("crear_tarea", {"titulo": "XT-X-Tarea", "lista_id": b_lst}),
        ("editar_tarea", {"id": b_tsk, "titulo": "XT-X-Tarea"}),
        ("completar_tarea", {"id": b_tsk}),
        ("borrar_tarea", {"id": b_tsk, "confirmado": True}),
        ("crear_evento", {"titulo": "XT-X-Evento", "inicio": "2031-03-04 10:00", "calendario_id": b_cal}),
        ("editar_evento", {"id": b_evt, "titulo": "XT-X-Evento"}),
        ("borrar_evento", {"id": b_evt, "confirmado": True}),
        ("crear_rutina", {"titulo": "XT-X-Rutina", "hora": "08:00", "frecuencia": "diaria", "calendario_id": b_cal}),
        ("editar_rutina", {"id": b_rou, "titulo": "XT-X-Rutina"}),
        ("borrar_rutina", {"id": b_rou, "confirmado": True}),
        ("crear_calendario", {"nombre": "XT-X-Cal", "solo_yo": True}),
        ("editar_calendario", {"id": b_cal, "nombre": "XT-X-Cal"}),
        ("compartir_calendario", {"calendario_id": b_cal, "persona_id": xt_per_c, "puede_editar": True}),
        ("borrar_calendario", {"id": b_cal, "confirmado": True}),
    ]
    for tool, args in org_ataques:
        st, err, txt = mcp_call(a_oauth, tool, args, home=home_b)
        check(f"MCP A con hogar=home(B) en {tool} → error de herramienta y nada de B",
              st == 200 and err and "XT-B-" not in txt and "No tienes acceso a ese hogar" in txt, f"status={st} {txt[:160]}")
    check("MCP organizar: tras las 17 herramientas con hogar=home(B), lo de B no ha cambiado", b_estado_org() == bo_antes, repr(b_estado_org())[:300])
    check("MCP organizar: A no ha creado nada XT-X en ningún hogar tras hogar=home(B)",
          psql("select count(*) from (select name from task_list union all select title from task union all select title from event "
               "union all select title from routine union all select name from calendar) t where name like 'XT-X-%'") == "0")

    # A, en su propio hogar, con ids de B. Los borrar_* de algo que A no ve dan «ya estaba» (no existe para A) sin borrar nada.
    ids_b = [t for t in org_ataques if t[0] not in ("crear_lista", "crear_calendario")]
    for tool, args in ids_b:
        args = {k: v for k, v in args.items() if k != "hogar"}
        st, err, txt = mcp_call(a_oauth, tool, args)
        datos = mcp_json(txt)
        check(f"MCP A {tool} con ids de B (hogar=A) → error o «ya estaba», sin escribir en B",
              st == 200 and (err or datos.get("ya_estaba") is True) and "XT-B-" not in txt, f"status={st} {txt[:160]}")
    check("MCP organizar: tras los ids de B con hogar propio, lo de B sigue idéntico", b_estado_org() == bo_antes, repr(b_estado_org())[:300])

    # compartir un calendario de A con una persona de B (otro hogar): error y sin fila de B en la ACL de A.
    st, err, txt = mcp_call(a_oauth, "compartir_calendario", {"calendario_id": cal, "persona_id": b_per_mcp, "puede_editar": True})
    n_acl_b = psql(f"select count(*) from calendar_user where calendar_id = {cal} and user_id = {b_id}")
    check("MCP A compartir_calendario con una persona de B → error y B no entra en la ACL del calendario de A",
          st == 200 and err and n_acl_b == "0", f"status={st} acl={n_acl_b} {txt[:160]}")

    # ── Casos nuevos (fase 4, tipos de calendario): A no escribe en B con eventos/calendarios tipados ni con
    # de_quien de B; y A sí crea un calendario tipado y un cumpleaños en su hogar (controles positivos). ──
    # (7) Control positivo: A crea un calendario tipado para todo el hogar (birthday, share 'home').
    st, err, txt = mcp_call(a_oauth, "crear_calendario", {"nombre": "XT-A-Cumples", "tipo": "birthday", "para_todo_el_hogar": True})
    a_typed = mcp_json(txt).get("id")
    typed_row = psql(f"select type::text from calendar where id = {a_typed}") if isinstance(a_typed, int) else ""
    check("MCP A crear_calendario con tipo+para_todo_el_hogar en su hogar → birthday (control positivo)",
          st == 200 and not err and typed_row == "birthday", f"{txt[:200]} type={typed_row!r}")

    # (6) Control positivo: A crea un cumpleaños (evento tipado) en su calendario: all_day+recurrence+details.
    st, err, txt = mcp_call(a_oauth, "crear_evento", {"inicio": "2031-03-14", "de_quien": "Carmen", "anio": 1948, "calendario_id": a_typed})
    evt_id = mcp_json(txt).get("id")
    evt_row = psql(f"select all_day::text || ':' || recurrence::text || ':' || (details->>'name') || ':' || coalesce((details->>'year'),'') from event where id = {evt_id}") if isinstance(evt_id, int) else ""
    check("MCP A crear_evento tipado en su calendario → all_day+recurrence+details (control positivo)",
          st == 200 and not err and evt_row == "true:yearly:Carmen:1948", f"{txt[:200]} evt={evt_row!r}")

    # (1)-(4) Ataques con hogar=home(B): tipado o no, no escribe nada de B.
    st, err, txt = mcp_call(a_oauth, "crear_evento", {"inicio": "2031-03-14", "de_quien": "XT-X-Quien", "anio": 1950, "calendario_id": b_cal}, home=home_b)
    check("MCP A crear_evento tipado en home(B) → error sin escribir",
          st == 200 and err and "XT-X-" not in txt and "No tienes acceso a ese hogar" in txt, f"status={st} {txt[:160]}")
    st, err, txt = mcp_call(a_oauth, "editar_evento", {"id": b_evt, "de_quien": "XT-X-Quien", "anio": 1950}, home=home_b)
    check("MCP A editar_evento tipado sobre el evento de B → error sin escribir",
          st == 200 and err and "XT-X-" not in txt and "No tienes acceso a ese hogar" in txt, f"status={st} {txt[:160]}")
    st, err, txt = mcp_call(a_oauth, "crear_calendario", {"nombre": "XT-X-Cal", "tipo": "birthday", "solo_yo": True}, home=home_b)
    check("MCP A crear_calendario con tipo en home(B) → error",
          st == 200 and err and "XT-X-" not in txt and "No tienes acceso a ese hogar" in txt, f"status={st} {txt[:160]}")
    st, err, txt = mcp_call(a_oauth, "crear_calendario", {"nombre": "XT-X-Cal", "para_todo_el_hogar": True}, home=home_b)
    check("MCP A crear_calendario con para_todo_el_hogar en home(B) → error",
          st == 200 and err and "XT-X-" not in txt and "No tienes acceso a ese hogar" in txt, f"status={st} {txt[:160]}")

    # (5) de_quien = persona de B en el hogar de A: no resuelve → falta, sin escribir.
    st, err, txt = mcp_call(a_oauth, "crear_evento", {"inicio": "2031-03-14", "de_quien": b_per_mcp, "calendario_id": a_typed})
    datos = mcp_json(txt)
    check("MCP A crear_evento con de_quien = persona de B (hogar=A) → falta sin escribir",
          st == 200 and not err and bool(datos.get("falta")) and "XT-B-" not in txt, f"status={st} {txt[:160]}")

    # (8) Tras los casos tipados nuevos, lo de B sigue idéntico.
    check("MCP organizar: tras los casos tipados nuevos, lo de B sigue idéntico", b_estado_org() == bo_antes, repr(b_estado_org())[:300])

    # Limpieza del calendario tipado de A (borra también su evento por cascade).
    if isinstance(a_typed, int):
        edge("DELETE", "/calendar/delete", {"id": a_typed}, a_tok)

    # Controles positivos: A sí organiza en su hogar. Una lista con 3 tareas; el reintento en el mismo minuto no duplica.
    if time.time() % 60 > 52:
        time.sleep(60 - time.time() % 60 + 1)  # no cruzar el minuto de la clave de idempotencia entre las dos llamadas
    st, err, txt = mcp_call(a_oauth, "crear_lista", {"nombre": "XT-A-Viaje"})
    a_lst = mcp_json(txt).get("id")
    check("MCP A crear_lista en su hogar → creada", st == 200 and not err and isinstance(a_lst, int), txt[:200])
    ids_tareas = []
    for titulo in ("XT-A-Maletas", "XT-A-Billetes", "XT-A-Hotel"):
        st, err, txt = mcp_call(a_oauth, "crear_tarea", {"titulo": titulo, "lista_id": a_lst})
        ids_tareas.append(mcp_json(txt).get("id") if st == 200 and not err else None)
    check("MCP A crear_tarea ×3 en su lista → tres tareas", all(isinstance(i, int) for i in ids_tareas) and len(set(ids_tareas)) == 3, repr(ids_tareas))
    st, err, txt = mcp_call(a_oauth, "crear_tarea", {"titulo": "XT-A-Maletas", "lista_id": a_lst})
    n_tareas = psql(f"select count(*) from task where task_list_id = {a_lst}")
    check("MCP A repite crear_tarea en el mismo minuto → no duplica (misma clave de idempotencia)",
          st == 200 and not err and mcp_json(txt).get("id") == ids_tareas[0] and n_tareas == "3", f"{txt[:160]} tareas={n_tareas}")
    st, err, _ = mcp_call(a_oauth, "completar_tarea", {"id": ids_tareas[0]})
    hecha = psql(f"select completed_at is not null from task where id = {ids_tareas[0]}")
    st2, err2, _ = mcp_call(a_oauth, "completar_tarea", {"id": ids_tareas[0], "completada": False})
    pendiente = psql(f"select completed_at is null from task where id = {ids_tareas[0]}")
    check("MCP A completar_tarea y desmarcar → completada y de nuevo pendiente",
          st == 200 and st2 == 200 and not err and not err2 and hecha == "t" and pendiente == "t", f"{hecha} {pendiente}")
    mcp_call(a_oauth, "completar_tarea", {"id": ids_tareas[1]})
    st, err, txt = mcp_call(a_oauth, "borrar_lista", {"id": a_lst})
    d = mcp_json(txt)
    check("MCP A borrar_lista sin confirmado → no borra y dice las tareas totales (2 pendientes, 1 hecha)",
          st == 200 and not err and d.get("ejecutado") is False and "3 (2 pendientes, 1 hechas)" in str(d.get("se_borraria"))
          and psql(f"select count(*) from task_list where id = {a_lst}") == "1", txt[:300])
    st, err, txt = mcp_call(a_oauth, "borrar_lista", {"id": a_lst, "confirmado": True})
    check("MCP A borrar_lista con confirmado → se borra la lista y todas sus tareas",
          st == 200 and not err and psql(f"select count(*) from task_list where id = {a_lst}") == "0"
          and psql(f"select count(*) from task where id in ({','.join(str(i) for i in ids_tareas if i)})") == "0", txt[:200])
    # Calendario compartido con la persona con cuenta: solo lectura al crear; permiso de edición con compartir_calendario.
    st, err, txt = mcp_call(a_oauth, "crear_calendario", {"nombre": "XT-A-Futbol", "compartir_con": [{"persona_id": xt_per_c}]})
    a_cal = mcp_json(txt).get("id")
    acl = psql(f"select role::text || ':' || can_edit::text from calendar_user where calendar_id = {a_cal} and user_id = {c_id_org}") if isinstance(a_cal, int) else ""
    check("MCP A crear_calendario compartido con la persona con cuenta → ACL viewer en solo lectura",
          st == 200 and not err and acl == "viewer:false", f"{txt[:200]} acl={acl!r}")
    st, err, txt = mcp_call(a_oauth, "compartir_calendario", {"calendario_id": a_cal, "persona_id": xt_per_c, "puede_editar": True})
    acl = psql(f"select can_edit::text from calendar_user where calendar_id = {a_cal} and user_id = {c_id_org}") if isinstance(a_cal, int) else ""
    check("MCP A compartir_calendario con puede_editar → can_edit true en la BD", st == 200 and not err and acl == "true", f"{txt[:200]} can_edit={acl!r}")
    check("MCP organizar: tras los controles positivos de A, lo de B sigue idéntico", b_estado_org() == bo_antes, repr(b_estado_org())[:300])
    # Limpieza de lo de A y de la preparación de C (C vuelve a ser un no miembro de home(A) para los bloques siguientes).
    if isinstance(a_cal, int):
        edge("DELETE", "/calendar/delete", {"id": a_cal}, a_tok)
    psql(f"delete from home_membership where home_id = {home_a} and app_user_id = {c_id_org}")
    edge("DELETE", "/person/delete", {"id": xt_per_c}, a_tok)
    edge("DELETE", "/routine/delete", {"id": b_rou}, b_tok)
    edge("POST", "/meal/plan/archive", {"plan_id": mcp_b_plan_id}, b_tok)
    edge("DELETE", f"/shopping/item/delete?id={mcp_b_item}", None, b_tok)
    edge("DELETE", f"/recipe/delete?id={mcp_b_rec}", None, b_tok)
    edge("DELETE", f"/food/delete?id={mcp_b_food}", None, b_tok)
    for path, body in (("/task/delete", {"id": b_tsk}), ("/event/delete", {"id": b_evt}), ("/person/delete", {"id": b_per_mcp}),
                       ("/task-list/delete", {"id": b_lst}), ("/calendar/delete", {"id": b_cal})):
        edge("DELETE", path, body, b_tok)
XT_BLOCK = "BASE"

# ── Fase 1: B aislado — lecturas Edge de ids de A → 500 Not Found ──
for name, method, path, body in [
    ("B GET /calendar/detail de A → Not Found", "GET", f"/calendar/detail?id={cal}", None),
    ("B GET /calendar/detail del privado de A → Not Found", "GET", f"/calendar/detail?id={priv}", None),
    ("B GET /task-list/detail de A → Not Found", "GET", f"/task-list/detail?id={lst}", None),
    ("B GET /task/detail de A → Not Found", "GET", f"/task/detail?id={tsk}", None),
    ("B GET /event/detail de A → Not Found", "GET", f"/event/detail?id={evt}&timezone={TZ}", None),
    ("B GET /routine/detail de A → Not Found", "GET", f"/routine/detail?id={rou}&timezone={TZ}", None),
    ("B GET /calendar/user de A → Not Found", "GET", f"/calendar/user?calendar_id={cal}", None),
    ("B GET /task-list/user de A → Not Found", "GET", f"/task-list/user?task_list_id={lst}", None),
]:
    expect(name, edge(method, path, body, b_tok), NOT_FOUND)

# ── Fase 1: B aislado — escrituras Edge sobre ids de A → 500 Not Found ──
for name, method, path, body in [
    ("B PATCH /calendar/update de A → Not Found", "PATCH", "/calendar/update",
     {"id": cal, "name": "XT-Cal B", "color": "#123456", "widget": False, "dashboard": True}),
    ("B DELETE /calendar/delete de A → Not Found", "DELETE", "/calendar/delete", {"id": cal}),
    ("B POST /calendar/user invita en calendario de A → Not Found", "POST", "/calendar/user",
     {"calendar_id": cal, "email": A_EMAIL}),
    ("B DELETE /calendar/user saca a A → Not Found", "DELETE", "/calendar/user",
     {"calendar_id": cal, "user_id": a_id}),
    ("B PATCH /task-list/update de A → Not Found", "PATCH", "/task-list/update",
     {"id": lst, "name": "XT-Lista B", "color": "#222222", "sort": "title"}),
    ("B DELETE /task-list/delete de A → Not Found", "DELETE", "/task-list/delete", {"id": lst}),
    ("B PATCH /task-list/order de A → Not Found (0040)", "PATCH", "/task-list/order", {"ids": [lst]}),
    ("B POST /task-list/user invita en lista de A → Not Found", "POST", "/task-list/user",
     {"task_list_id": lst, "email": A_EMAIL}),
    ("B DELETE /task-list/user saca a A → Not Found", "DELETE", "/task-list/user",
     {"task_list_id": lst, "user_id": a_id}),
    ("B PATCH /person/update de A → Not Found (A7)", "PATCH", "/person/update",
     {"id": per, "name": "XT-Persona B", "color": "#AABBCC"}),
    ("B DELETE /person/delete de A → Not Found (A7)", "DELETE", "/person/delete", {"id": per}),
    ("B POST /task/create en lista de A → Not Found", "POST", "/task/create",
     {"task_list_id": lst, "title": "XT-Intruso"}),
    ("B PATCH /task/update de A → Not Found", "PATCH", "/task/update", {"id": tsk, "title": "XT-Tarea B"}),
    ("B PATCH /task/complete de A → Not Found", "PATCH", "/task/complete", {"id": tsk, "completed": True}),
    ("B PATCH /task/order de A → Not Found", "PATCH", "/task/order", {"id": tsk, "position": 0}),
    ("B DELETE /task/delete de A → Not Found", "DELETE", "/task/delete", {"id": tsk}),
    ("B POST /routine/create en calendario de A → Not Found", "POST", f"/routine/create?timezone={TZ}",
     {"calendar_id": cal, "title": "XT-Intrusa", "frequency": "weekly", "interval": 1,
      "days": [2], "time": "10:00", "start_date": start, "end_date": None, "active": True}),
    ("B PATCH /routine/update de A → Not Found", "PATCH", f"/routine/update?timezone={TZ}",
     {"id": rou, "title": "XT-Rutina B", "frequency": "weekly", "interval": 1,
      "days": [1, 3], "time": "10:00", "start_date": start, "end_date": None, "active": True}),
    ("B PATCH /routine/alarm de A → Not Found", "PATCH", f"/routine/alarm?timezone={TZ}",
     {"id": rou, "alarm": 20}),
    ("B DELETE /routine/delete de A → Not Found", "DELETE", f"/routine/delete?timezone={TZ}", {"id": rou}),
    ("B POST /event/create en calendario de A → Not Found", "POST", f"/event/create?timezone={TZ}",
     {"calendar_id": cal, "title": "XT-Intruso", "date_at": "2026-12-21 12:00:00"}),
    ("B PATCH /event/update de A → Not Found", "PATCH", f"/event/update?timezone={TZ}",
     {"id": evt, "title": "XT-Evento B", "date_at": "2026-12-22 12:00:00", "alarm": 15}),
    ("B PATCH /event/alarm de A → Not Found", "PATCH", f"/event/alarm?timezone={TZ}",
     {"event_id": evt, "alarm": 30}),
    ("B DELETE /event/delete de A → Not Found", "DELETE", f"/event/delete?timezone={TZ}", {"id": evt}),
]:
    expect(name, edge(method, path, body, b_tok), NOT_FOUND)

# ── Fase 1: prioridad (0037, prioridad-tarea): con priority válida B sigue sin tocar ni ver lo de A ──
for name, method, path, body in [
    ("B PATCH /task/update de A con priority → Not Found (0037)", "PATCH", "/task/update",
     {"id": tsk, "title": "XT-Tarea B", "priority": "alta"}),
    ("B POST /task/create en lista de A con priority → Not Found (0037)", "POST", "/task/create",
     {"task_list_id": lst, "title": "XT-Intruso", "priority": "alta"}),
]:
    expect(name, edge(method, path, body, b_tok), NOT_FOUND)
res = edge("GET", "/task?priority=media", None, b_tok)
rows = parse(res[1]) if res[0] == 200 else None
check("B GET /task?priority=media no incluye la tarea de A (0037)",
      isinstance(rows, list) and all(isinstance(r, dict) and r.get("id") != tsk for r in rows), f"obtenido {res!r}"[:300])

# ── Fase 1: ocultas (0039): sobre la oculta de A, B recibe exactamente lo mismo que sobre una visible ──
for name, method, path, body, same in [
    ("XH-B1 B GET /task/detail de la oculta de A → Not Found", "GET", f"/task/detail?id={tsk_h}", None,
     ("GET", f"/task/detail?id={tsk}", None)),
    ("XH-B2 B PATCH /task/complete true de la oculta de A → Not Found", "PATCH", "/task/complete",
     {"id": tsk_h, "completed": True}, ("PATCH", "/task/complete", {"id": tsk, "completed": True})),
    ("XH-B3 B PATCH /task/complete false de la oculta de A → Not Found", "PATCH", "/task/complete",
     {"id": tsk_h, "completed": False}, ("PATCH", "/task/complete", {"id": tsk, "completed": False})),
    ("XH-B4 B PATCH /task/update de la oculta de A → Not Found", "PATCH", "/task/update",
     {"id": tsk_h, "title": "XT-Oculta B"}, ("PATCH", "/task/update", {"id": tsk, "title": "XT-Tarea B"})),
    ("XH-B5 B PATCH /task/order de la oculta de A → Not Found", "PATCH", "/task/order",
     {"id": tsk_h, "position": 0}, ("PATCH", "/task/order", {"id": tsk, "position": 0})),
    ("XH-B6 B DELETE /task/delete de la oculta de A → Not Found", "DELETE", "/task/delete",
     {"id": tsk_h}, ("DELETE", "/task/delete", {"id": tsk})),
]:
    got = edge(method, path, body, b_tok)
    ref = edge(*same, b_tok)
    check(name + " (mismo cuerpo que una visible)", got == NOT_FOUND and ref == NOT_FOUND,
          f"oculta {got!r} / visible {ref!r}"[:300])
res = edge("GET", "/task", None, a_tok)
rows = parse(res[1]) if res[0] == 200 else None
check("XH-A-lista A GET /task no incluye su tarea oculta y sí la visible",
      isinstance(rows, list) and all(r.get("id") != tsk_h for r in rows) and any(r.get("id") == tsk for r in rows),
      f"obtenido {res!r}"[:300])

# ── Fase 1: RPC directas PostgREST con JWT de B — 0 filas de A ──
for name, rpc_name in [
    ("B rpc get_calendars → []", "get_calendars"),
    ("B rpc get_task_lists → []", "get_task_lists"),
    ("B rpc get_routines → []", "get_routines"),
]:
    res = rpc_direct(rpc_name, {}, b_tok)
    rows = parse(res[1]) if res[0] == 200 else None
    if rpc_name == "get_calendars" and isinstance(rows, list):
        # 0056 (D4): B tiene su «Cumpleaños» en su hogar personal; de A, nada.
        rows = [c for c in rows if not (isinstance(c, dict) and c.get("home_id") == home_b
                                        and c.get("type") == "birthday" and c.get("name") == "Cumpleaños")]
    check(name, res[0] == 200 and rows == [], repr(res)[:200])
# B tiene su persona 1:1 en su hogar personal (0023/0027): solo propias, ninguna de A.
res = rpc_direct("get_persons", {}, b_tok)
persons_b = parse(res[1]) if res[0] == 200 else None
check("B rpc get_persons → solo personas propias",
      isinstance(persons_b, list)
      and all(isinstance(p, dict) and p.get("user_id") == b_id for p in persons_b)
      and not any(isinstance(p, dict) and p.get("user_id") == a_id for p in persons_b),
      repr(res)[:200])
for name, rpc_name, args in [
    ("B rpc get_calendar_users de A → Not Found", "get_calendar_users", {"p_calendar_id": cal}),
    ("B rpc get_task_list_users de A → Not Found", "get_task_list_users", {"p_task_list_id": lst}),
    ("B rpc get_routine_detail de A → Not Found", "get_routine_detail", {"p_id": rou}),
    ("B rpc get_event_detail de A → Not Found", "get_event_detail", {"p_id": evt}),
    ("B rpc get_task_detail de A → Not Found", "get_task_detail", {"p_id": tsk}),
    ("B rpc materialize_routine de A → Not Found", "materialize_routine",
     {"p_routine_id": rou, "p_timezone": TZ, "p_reconcile": False}),
]:
    expect_err(name, rpc_direct(rpc_name, args, b_tok), "Not Found")
me = rpc_direct("get_user_me", {}, b_tok)
check("B rpc get_user_me → solo lo propio (sin datos de A)",
      me[0] == 200 and parse(me[1]).get("email") == B_EMAIL and parse(me[1]).get("id") != a_id,
      repr(me)[:200])

# ── H0 (h0-hotfix-fuga-rpc): personas cross-tenant por RPC directa y validación título/fecha ──
# Casos F1–F4/V1–V4/R1 con las familias de A y B aún disjuntas (A invita a B en la fase 2); los
# positivos P1/N1 van al final. Regresión de la fuga reproducida en
# `.dorch/archive/fase-0-auditorias/validacion-fuga-cross-tenant.md` (4/4).


def person_leak(res):
    """A1: la respuesta no contiene id/user_id/name/color/persons de la persona ajena."""
    body = parse(res[1])
    return isinstance(body, dict) and not any(k in body for k in ("id", "user_id", "name", "color", "persons"))


def svc_title(table, row_id):
    rows = parse(request(URL, "GET", f"/rest/v1/{table}?id=eq.{row_id}&select=title", None, None, apikey=SVC)[1])
    return rows[0]["title"] if isinstance(rows, list) and rows else None


b_per = parse(edge("POST", "/person/create", {"name": "XT-Persona-B", "color": "#ABCDEF"}, b_tok)[1])["id"]

# F1–F4 (fuga): escritura RPC directa con el JWT de A y p_person_ids = [persona de B]
f1 = rpc_direct("create_event", {"p_calendar_id": cal, "p_title": "XT-Fuga-F1", "p_date_at": "2026-12-30 10:00:00",
                                 "p_alarm": None, "p_person_ids": [b_per]}, a_tok)
check("F1 rpc create_event con persona de B → 400 Invalid person, sin datos de B",
      f1[0] == 400 and parse(f1[1]).get("message") == "Invalid person" and person_leak(f1), repr(f1)[:200])
f2 = rpc_direct("update_event", {"p_id": evt, "p_title": "XT-Fuga-F2", "p_date_at": "2026-12-20 12:00:00",
                                 "p_alarm": 15, "p_person_ids": [b_per], "p_timezone": TZ}, a_tok)
check("F2 rpc update_event con persona de B → 400 Invalid person, sin datos de B y título intacto",
      f2[0] == 400 and parse(f2[1]).get("message") == "Invalid person" and person_leak(f2)
      and svc_title("event", evt) == "XT-Evento", repr(f2)[:200])
f3 = rpc_direct("create_routine", {"p_calendar_id": cal, "p_title": "XT-Fuga-F3", "p_frequency": "weekly",
                                   "p_interval": 1, "p_days": [2], "p_time": "10:00", "p_start_date": start,
                                   "p_end_date": None, "p_active": True, "p_alarm": None,
                                   "p_person_ids": [b_per], "p_timezone": TZ}, a_tok)
check("F3 rpc create_routine con persona de B → 400 Invalid person, sin datos de B",
      f3[0] == 400 and parse(f3[1]).get("message") == "Invalid person" and person_leak(f3), repr(f3)[:200])
f4 = rpc_direct("update_routine", {"p_id": rou, "p_title": "XT-Fuga-F4", "p_frequency": "weekly",
                                   "p_interval": 1, "p_days": [1, 3], "p_time": "09:30", "p_start_date": start,
                                   "p_end_date": None, "p_active": True, "p_person_ids": [b_per],
                                   "p_timezone": TZ}, a_tok)
check("F4 rpc update_routine con persona de B → 400 Invalid person, sin datos de B y título intacto",
      f4[0] == 400 and parse(f4[1]).get("message") == "Invalid person" and person_leak(f4)
      and svc_title("routine", rou) == "XT-Rutina", repr(f4)[:200])
for name, table, param in (("F1-F4 sin filas nuevas en event_person para la persona de B", "event_person", "event_id"),
                           ("F1-F4 sin filas nuevas en routine_person para la persona de B", "routine_person", "routine_id")):
    rows = parse(request(URL, "GET", f"/rest/v1/{table}?person_id=eq.{b_per}&select={param}", None, None, apikey=SVC)[1])
    check(name, rows == [], repr(rows)[:200])

# V1–V4 (validación): mensajes exactos de la Edge (usecases/tasks.ts:56,65 y usecases/events.ts:91,116)
v1 = rpc_direct("create_task", {"p_task_list_id": lst, "p_title": ""}, a_tok)
check("V1 rpc create_task con título '' → 400 task_list_id and title are required",
      v1[0] == 400 and parse(v1[1]).get("message") == "task_list_id and title are required", repr(v1)[:200])
v1b = rpc_direct("create_task", {"p_task_list_id": lst, "p_title": "0"}, a_tok)
check("V1b rpc create_task con título '0' → 400 task_list_id and title are required",
      v1b[0] == 400 and parse(v1b[1]).get("message") == "task_list_id and title are required", repr(v1b)[:200])
v2 = rpc_direct("update_task", {"p_id": tsk, "p_title": ""}, a_tok)
check("V2 rpc update_task con título '' → 400 Task ID and title are required",
      v2[0] == 400 and parse(v2[1]).get("message") == "Task ID and title are required", repr(v2)[:200])
v2b = rpc_direct("update_task", {"p_id": tsk, "p_title": "0"}, a_tok)
check("V2b rpc update_task con título '0' → 400 Task ID and title are required",
      v2b[0] == 400 and parse(v2b[1]).get("message") == "Task ID and title are required", repr(v2b)[:200])
v3 = rpc_direct("create_event", {"p_calendar_id": cal, "p_title": "", "p_date_at": "2026-12-30 11:00:00",
                                 "p_alarm": None, "p_person_ids": None}, a_tok)
check("V3 rpc create_event con título '' → 400 Title and date_at are required if text is not provided",
      v3[0] == 400 and parse(v3[1]).get("message") == "Title and date_at are required if text is not provided",
      repr(v3)[:200])
v4 = rpc_direct("update_event", {"p_id": evt, "p_title": "XT-Evento", "p_date_at": "2026-13-45",
                                 "p_alarm": 15, "p_person_ids": None, "p_timezone": TZ}, a_tok)
check("V4 rpc update_event con date_at inválida → 400 Event ID, title, and date_at are required",
      v4[0] == 400 and parse(v4[1]).get("message") == "Event ID, title, and date_at are required", repr(v4)[:200])
# E1–E3 (0030, event-end-date): fecha de fin por RPC directa. Rango inválido lanza error y no escribe;
# B no alcanza el evento de A ni con end_date.
def svc_end_date(row_id):
    rows = parse(request(URL, "GET", f"/rest/v1/event?id=eq.{row_id}&select=end_date", None, None, apikey=SVC)[1])
    return rows[0]["end_date"] if isinstance(rows, list) and rows else "SIN-FILA"


e1 = rpc_direct("create_event", {"p_calendar_id": cal, "p_title": "XT-Fin-E1", "p_date_at": "2026-12-30 11:00:00",
                                 "p_alarm": None, "p_person_ids": None, "p_end_date": "2026-12-29"}, a_tok)
check("E1 rpc create_event con end_date anterior al inicio → 400 End date cannot be before start date",
      e1[0] == 400 and parse(e1[1]).get("message") == "End date cannot be before start date", repr(e1)[:200])
e2 = rpc_direct("update_event", {"p_id": evt, "p_title": "XT-Evento", "p_date_at": "2026-12-20 12:00:00",
                                 "p_alarm": 15, "p_person_ids": None, "p_timezone": TZ,
                                 "p_end_date": "2026-12-19", "p_end_date_set": True}, a_tok)
check("E2 rpc update_event con end_date anterior al inicio → 400 y end_date intacto (null)",
      e2[0] == 400 and parse(e2[1]).get("message") == "End date cannot be before start date"
      and svc_end_date(evt) is None, repr(e2)[:200])
e3 = rpc_direct("update_event", {"p_id": evt, "p_title": "XT-Evento", "p_date_at": "2026-12-20 12:00:00",
                                 "p_alarm": 15, "p_person_ids": None, "p_timezone": TZ,
                                 "p_end_date": "2026-12-25", "p_end_date_set": True}, b_tok)
expect_err("E3 B rpc update_event de A con end_date → Not Found", e3, "Not Found")
check("E3b el end_date del evento de A sigue null tras el intento de B", svc_end_date(evt) is None)
e4 = rpc_direct("create_event", {"p_calendar_id": cal, "p_title": "XT-Fin-E4", "p_date_at": "2026-12-30 11:00:00",
                                 "p_alarm": None, "p_person_ids": None, "p_end_date": "2026-02-30"}, a_tok)
check("E4 rpc create_event con end_date inexistente → 400 Invalid end date",
      e4[0] == 400 and parse(e4[1]).get("message") == "Invalid end date", repr(e4)[:200])
e5 = rpc_direct("update_event", {"p_id": evt, "p_title": "XT-Evento", "p_date_at": "2026-12-20 12:00:00",
                                 "p_alarm": 15, "p_person_ids": None, "p_timezone": TZ,
                                 "p_end_date": "29/12/2026", "p_end_date_set": True}, a_tok)
check("E5 rpc update_event con end_date mal formada → 400 Invalid end date y end_date intacto",
      e5[0] == 400 and parse(e5[1]).get("message") == "Invalid end date"
      and svc_end_date(evt) is None, repr(e5)[:200])
# 0039: XT-Oculta (fixture de los casos XH, creada por A) no cuenta como escritura de B.
tasks = parse(request(URL, "GET", f"/rest/v1/task?task_list_id=eq.{lst}&title=neq.XT-Oculta&select=title",
                      None, None, apikey=SVC)[1])
check("V1-V4 nada se escribe: la lista de A solo tiene su tarea", tasks == [{"title": "XT-Tarea"}], repr(tasks)[:200])

# ── R1 (reescrito, 0015 iv): el trigger persona↔recurso rechaza la asignación cross-home ──
# (i) insert directo en modo normal → 'Invalid person' P0001 (la inserción en replica solo prepara
# datos, nunca es caso de éxito); (ii) update_event por RPC con esa persona → 400 Invalid person.
rc, out = psql_run(f"insert into event_person (event_id, person_id) values ({evt}, {b_per});", verbose=True)
check("R1(i) insert event_person cross-home en modo normal → Invalid person P0001",
      rc != 0 and "P0001" in out and "Invalid person" in out, out[:200])
r1ii = rpc_direct("update_event", {"p_id": evt, "p_title": "XT-Evento", "p_date_at": "2026-12-20 12:00:00",
                                   "p_alarm": 15, "p_person_ids": [b_per], "p_timezone": TZ}, a_tok)
check("R1(ii) update_event por RPC con persona de home(B) → 400 Invalid person",
      r1ii[0] == 400 and parse(r1ii[1]).get("message") == "Invalid person" and person_leak(r1ii),
      repr(r1ii)[:200])

# R1 (contaminación heredada): filas de una era anterior preparadas en replica (solo preparación);
# el filtro de lectura (fn_event_persons/fn_routine_persons) las oculta para A.
request(URL, "POST", "/rest/v1/event",
        {"calendar_id": cal, "title": "XT-R1-Evento", "date_at": "2026-12-26 10:00:00"}, None, apikey=SVC)
r1_evt = parse(request(URL, "GET", "/rest/v1/event?title=eq.XT-R1-Evento&select=id", None, None, apikey=SVC)[1])[0]["id"]
request(URL, "POST", "/rest/v1/routine",
        {"calendar_id": cal, "title": "XT-R1-Rutina", "days": [1], "time": "09:30", "start_date": "2026-11-03",
         "end_date": None, "active": True, "available_from": "2026-11-09 00:00:00", "frequency": "weekly",
         "interval": 1}, None, apikey=SVC)
r1_rou = parse(request(URL, "GET", "/rest/v1/routine?title=eq.XT-R1-Rutina&select=id", None, None, apikey=SVC)[1])[0]["id"]
psql(f"""
set session_replication_role = replica;
insert into event_person (event_id, person_id) values ({r1_evt}, {b_per});
insert into routine_person (routine_id, person_id) values ({r1_rou}, {b_per});
set session_replication_role = default;
""")
r1e = rpc_direct("get_event_detail", {"p_id": r1_evt}, a_tok)
check("R1 get_event_detail de A no incluye la persona de B (contaminación heredada)",
      r1e[0] == 200 and all(p.get("id") != b_per for p in parse(r1e[1]).get("persons") or []), repr(r1e)[:200])
r1r = rpc_direct("get_routine_detail", {"p_id": r1_rou}, a_tok)
check("R1 get_routine_detail de A no incluye la persona de B (contaminación heredada)",
      r1r[0] == 200 and all(p.get("id") != b_per for p in parse(r1r[1]).get("persons") or []), repr(r1r)[:200])

# ── Fase 2 (orden nuevo, Q3): el invitado debe ser miembro del hogar del recurso ──
# (1) owner invita a B (no miembro) → 403 Not Allowed y sin filas nuevas
expect("owner POST /calendar/user invita a B → 403 Not Allowed (Q3)",
       edge("POST", "/calendar/user", {"calendar_id": cal, "email": B_EMAIL}, a_tok), NOT_ALLOWED)
rows = psql(f"select (select count(*) from calendar_user where calendar_id = {cal} and user_id = {b_id}) + "
            f"(select count(*) from home_membership where home_id = {home_a} and app_user_id = {b_id})")
check("tras el 403 no hay fila de B en calendar_user ni en home_membership de home(A)", rows == "0", f"filas={rows}")
expect("owner POST /task-list/user invita a B → 403 Not Allowed (Q3)",
       edge("POST", "/task-list/user", {"task_list_id": lst, "email": B_EMAIL}, a_tok), NOT_ALLOWED)
rows = psql(f"select (select count(*) from task_list_user where task_list_id = {lst} and user_id = {b_id}) + "
            f"(select count(*) from home_membership where home_id = {home_a} and app_user_id = {b_id})")
check("tras el 403 no hay fila de B en task_list_user ni en home_membership de home(A)", rows == "0", f"filas={rows}")

# (2) psql (replica): membresía de B en home(A) + snapshot legacy de 17 permisos y se mueven
# home_member + person de b_per a home(A) (mismo home_id en ambos; replica: el FK compuesto
# person↔home_member prohíbe moverlos en dos statements en modo normal)
psql(f"""
set session_replication_role = replica;
begin;
insert into home_membership (home_id, app_user_id, role) values ({home_a}, {b_id}, 'member');
insert into membership_permission (home_membership_id, permission_code)
select hm.id, c.code from home_membership hm
cross join (values {LEGACY17}) as c(code)
where hm.home_id = {home_a} and hm.app_user_id = {b_id};
update home_member set home_id = {home_a} where id = (select home_member_id from person where id = {b_per});
update person set home_id = {home_a} where id = {b_per};
commit;
set session_replication_role = default;
""")

# (3) repetir las invitaciones → 200 y ACL viewer con home_id de A (control positivo)
check("owner POST /calendar/user invita a B → 200 (tras membresía)",
      edge("POST", "/calendar/user", {"calendar_id": cal, "email": B_EMAIL}, a_tok)[0] == 200)
row = psql(f"select role || ' ' || home_id from calendar_user where calendar_id = {cal} and user_id = {b_id}")
check("ACL viewer con home_id de A (calendar_user)", row == f"viewer {home_a}", f"fila={row!r}")
check("owner POST /task-list/user invita a B → 200 (tras membresía)",
      edge("POST", "/task-list/user", {"task_list_id": lst, "email": B_EMAIL}, a_tok)[0] == 200)
row = psql(f"select role || ' ' || home_id from task_list_user where task_list_id = {lst} and user_id = {b_id}")
check("ACL viewer con home_id de A (task_list_user)", row == f"viewer {home_a}", f"fila={row!r}")

# (4) viewer B sigue viendo su calendario (matriz §3: owner vs viewer)
check("viewer GET /calendar/detail del compartido → 200",
      edge("GET", f"/calendar/detail?id={cal}", None, b_tok)[0] == 200)
expect("viewer PATCH /calendar/update cambia name → 403",
       edge("PATCH", "/calendar/update", {"id": cal, "name": "XT-Cal B", "color": "#123456",
                                          "widget": False, "dashboard": True}, b_tok), NOT_ALLOWED)
expect("viewer DELETE /calendar/delete → 403",
       edge("DELETE", "/calendar/delete", {"id": cal}, b_tok), NOT_ALLOWED)
expect("viewer POST /calendar/user invita → 403",
       edge("POST", "/calendar/user", {"calendar_id": cal, "email": A_EMAIL}, b_tok), NOT_ALLOWED)
expect("viewer DELETE /calendar/user saca a A → 403",
       edge("DELETE", "/calendar/user", {"calendar_id": cal, "user_id": a_id}, b_tok), NOT_ALLOWED)
res = edge("PATCH", "/calendar/update", {"id": cal, "name": "XT-Cal", "color": "#123456",
                                        "widget": False}, b_tok)
check("viewer PATCH /calendar/update solo flags propias → 200", res[0] == 200, repr(res)[:200])
cals = rpc_direct("get_calendars", {}, b_tok)
# 0056 (D4): fuera el «Cumpleaños» del hogar personal de B (no es de A)
names = sorted(c.get("name") for c in parse(cals[1]) if c.get("home_id") != home_b) if cals[0] == 200 else None
check("B rpc get_calendars → SOLO el compartido (sin XT-Privado de A)", names == ["XT-Cal"], repr(cals)[:200])
expect("viewer GET /calendar/detail del privado de A → Not Found (0 fugas)",
       edge("GET", f"/calendar/detail?id={priv}", None, b_tok), NOT_FOUND)
cu = rpc_direct("get_calendar_users", {"p_calendar_id": cal}, b_tok)
emails = sorted(m.get("email") for m in parse(cu[1])) if cu[0] == 200 else None
check("B rpc get_calendar_users del compartido → A y B (paridad PHP, no fuga)",
      emails == sorted([A_EMAIL, B_EMAIL]), repr(cu)[:200])
check("B PATCH /task-list/order de A no escribió position (0040)",
      psql(f"select coalesce(position::text, 'null') from task_list where id = {lst}") == "null")
expect_err("B viewer sin can_edit rpc reorder_task_lists → Not Allowed (0040, RPC directa)",
           rpc_direct("reorder_task_lists", {"p_ids": [lst]}, b_tok), "Not Allowed")
expect("viewer sin can_edit PATCH /task-list/order → 403 Not Allowed (0040)",
       edge("PATCH", "/task-list/order", {"ids": [lst]}, b_tok), NOT_ALLOWED)
check("viewer sin can_edit no escribió position (0040)",
      psql(f"select coalesce(position::text, 'null') from task_list where id = {lst}") == "null")
expect("viewer PATCH /task-list/update cambia name → 403",
       edge("PATCH", "/task-list/update", {"id": lst, "name": "XT-Lista B", "color": "#222222",
                                           "sort": "title"}, b_tok), NOT_ALLOWED)
res = edge("PATCH", "/task-list/update", {"id": lst, "name": "XT-Lista", "color": "#222222",
                                         "sort": "title", "widget": False}, b_tok)
check("viewer PATCH /task-list/update solo flags propias → 200", res[0] == 200, repr(res)[:200])
# 0029: las altas nuevas por email entran en solo lectura (can_edit = false; el backfill a true solo
# afectó a las filas viewer anteriores a la migración). A8 (el viewer escribe contenido) ahora exige
# antes que el owner le dé can_edit con PATCH /task-list/user; sin él, escribir es 403.
expect("viewer sin can_edit POST /task/create en la lista compartida → 403 Not Allowed (0029)",
       edge("POST", "/task/create", {"task_list_id": lst, "title": "XT-Tarea B"}, b_tok), NOT_ALLOWED)
check("owner PATCH /task-list/user da can_edit a B → 200 (0029)",
      edge("PATCH", "/task-list/user", {"task_list_id": lst, "user_id": b_id, "can_edit": True},
           a_tok)[0] == 200)
check("viewer con can_edit POST /task/create en la lista compartida → 200 (A8: escribe contenido)",
      edge("POST", "/task/create", {"task_list_id": lst, "title": "XT-Tarea B"}, b_tok)[0] in (200, 201))
check("viewer GET /task-list/detail del compartido → 200",
      edge("GET", f"/task-list/detail?id={lst}", None, b_tok)[0] == 200)
# 0039: B con acceso a la lista tampoco ve ni lee la oculta.
res = edge("GET", f"/task?task_list_id={lst}", None, b_tok)
rows = parse(res[1]) if res[0] == 200 else None
check("XH-V1 viewer GET /task de la lista compartida sin la oculta (y con la visible)",
      isinstance(rows, list) and all(r.get("id") != tsk_h for r in rows) and any(r.get("id") == tsk for r in rows),
      f"obtenido {res!r}"[:300])
expect("XH-V2 viewer GET /task/detail de la oculta → 500 Not Found",
       edge("GET", f"/task/detail?id={tsk_h}", None, b_tok), NOT_FOUND)

# ── XT-AL (0038, asignar-alta-lista): al crear, solo personas con cuenta y acceso a la lista ──
# psql (normal): persona de home(A) vinculada a la cuenta de B (B ya es miembro de home(A) y viewer de
# `lst`). A crea una segunda lista XT-Lista-AL sin ACL de B. `per` (XT-Persona) no tiene cuenta. Las
# filas se borran al final del bloque (person → trigger 0014c borra su home_member).
al_per = int(psql(f"""
with hm as (
    insert into home_member (home_id, kind, name, color, app_user_id, status, created_by)
    values ({home_a}, 'adult', 'XT-AL-B', '#5A5A5A', {b_id}, 'active', {a_id}) returning id
)
insert into person (user_id, home_id, home_member_id, name, color)
select {a_id}, {home_a}, hm.id, 'XT-AL-B', '#5A5A5A' from hm returning id;
"""))
lst_al = parse(edge("POST", "/task-list/create",
                    {"name": "XT-Lista-AL", "color": "#2A2A2A", "sort": "title"}, a_tok)[1])["id"]


def al_titles(list_id, title):
    rows = parse(request(URL, "GET", f"/rest/v1/task?task_list_id=eq.{list_id}&title=eq.{title}&select=id",
                         None, None, apikey=SVC)[1])
    return len(rows) if isinstance(rows, list) else -1


res = edge("POST", "/task/create", {"task_list_id": lst, "title": "XT-AL1", "person_ids": [al_per]}, a_tok)
body = parse(res[1])
check("XT-AL1 A crea en la lista compartida asignando a la persona de B (cuenta + ACL) → 201 con la persona",
      res[0] in (200, 201) and isinstance(body, dict)
      and any(p.get("id") == al_per for p in body.get("persons") or []), repr(res)[:200])
res = edge("POST", "/task/create", {"task_list_id": lst_al, "title": "XT-AL2", "person_ids": [al_per]}, a_tok)
check("XT-AL2 persona con cuenta sin ACL en la lista → 400 Invalid person y sin tarea",
      res == (400, '{"error":"Invalid person"}') and al_titles(lst_al, "XT-AL2") == 0, repr(res)[:200])
res = edge("POST", "/task/create", {"task_list_id": lst, "title": "XT-AL3", "person_ids": [per]}, a_tok)
check("XT-AL3 persona sin cuenta → 400 Invalid person y sin tarea",
      res == (400, '{"error":"Invalid person"}') and al_titles(lst, "XT-AL3") == 0, repr(res)[:200])
al_key = str(uuid.uuid4())
r1 = edge("POST", "/task/create", {"task_list_id": lst_al, "title": "XT-AL4", "person_ids": [al_per],
                                   "client_request_id": al_key}, a_tok)
r2 = edge("POST", "/task/create", {"task_list_id": lst_al, "title": "XT-AL4", "client_request_id": al_key}, a_tok)
check("XT-AL4 con client_request_id → 400; reenvío con la misma clave sin la persona → 201 y una sola tarea",
      r1 == (400, '{"error":"Invalid person"}') and r2[0] in (200, 201) and al_titles(lst_al, "XT-AL4") == 1,
      repr((r1, r2))[:300])
psql(f"delete from person where id = {al_per};")
edge("DELETE", "/task-list/delete", {"id": lst_al}, a_tok)

# 0040: con can_edit pero sin tasklist.manage (B conserva el snapshot legacy de 17 permisos) reordenar sigue
# siendo 403 y no escribe nada.
expect("viewer con can_edit pero sin tasklist.manage PATCH /task-list/order → 403 Not Allowed (0040)",
       edge("PATCH", "/task-list/order", {"ids": [lst]}, b_tok), NOT_ALLOWED)
check("viewer con can_edit sin tasklist.manage no escribió position (0040)",
      psql(f"select coalesce(position::text, 'null') from task_list where id = {lst}") == "null")

# ── Fase 2b (1.4, plan §7.2 X1–X15): rutas /home/* y contexto X-Home-Id ──
# A crea un hogar propio extra (XT-Otro, POST /home/create) que B no debe ver: para B es
# indistinguible de un id inexistente (sin oráculo). X8/X9/X10 prueban la cabecera X-Home-Id
# (S10: la cabecera llega a SQL; el detalle filtra por el hogar activo). X12–X14 van por RPC
# directa PostgREST. No se prueba escritura con cabecera ≠ hogar del recurso (diferido a 1.8,
# D-2): gap documentado.
otro = edge("POST", "/home/create", {"name": "XT-Otro"}, a_tok)
otro_body = parse(otro[1])
otro_id = otro_body.get("id") if otro[0] == 201 and isinstance(otro_body, dict) else None
if otro_id is None:
    sys.exit(f"setup X: A no pudo crear XT-Otro → {otro!r}")

b = edge("GET", "/home", None, b_tok)
homes = parse(b[1]) if b[0] == 200 else None
check("X1 B GET /home → home(A) role=member, home(B) y sin XT-Otro",
      isinstance(homes, list)
      and any(h.get("home_id") == home_a and h.get("role") == "member" for h in homes)
      and any(h.get("home_id") == home_b for h in homes)
      and all(h.get("home_id") != otro_id for h in homes), repr(b)[:200])
check("X2 B GET /home/detail?id=homeA → 200 (home.view)",
      edge("GET", f"/home/detail?id={home_a}", None, b_tok)[0] == 200)
expect("X3 B PATCH /home/update homeA → 403 (sin home.settings.manage)",
       edge("PATCH", "/home/update", {"id": home_a, "name": "XT hack"}, b_tok), NOT_ALLOWED)
expect("X4 B GET /home/detail?id=XT-Otro → 404 (no miembro, sin oráculo)",
       edge("GET", f"/home/detail?id={otro_id}", None, b_tok), HOME_NOT_FOUND)
expect("X5 B PATCH /home/default {home_id:XT-Otro} → 404",
       edge("PATCH", "/home/default", {"home_id": otro_id}, b_tok), HOME_NOT_FOUND)
expect("X6 B GET /home/membership?id=XT-Otro → 404",
       edge("GET", f"/home/membership?id={otro_id}", None, b_tok), HOME_NOT_FOUND)
check("X7 B GET /home/membership?id=homeA → 200",
      edge("GET", f"/home/membership?id={home_a}", None, b_tok)[0] == 200)
check("X8 B GET /calendar/detail?id=calA con X-Home-Id: homeA → 200 (ACL viewer, S10)",
      edge("GET", f"/calendar/detail?id={cal}", None, b_tok, home=home_a)[0] == 200)
expect("X9 B GET /calendar/detail?id=calA con X-Home-Id: homeB → 500 (filtro de detalle)",
       edge("GET", f"/calendar/detail?id={cal}", None, b_tok, home=home_b), NOT_FOUND)
expect("X10 B GET /calendar con X-Home-Id: XT-Otro → 500 (no miembro, legacy)",
       edge("GET", "/calendar", None, b_tok, home=otro_id), NOT_FOUND)
x11 = rpc_direct("get_homes", {}, b_tok)
x11_homes = parse(x11[1]) if x11[0] == 200 else None
check("X11 B rpc get_homes → 200; sin XT-Otro",
      isinstance(x11_homes, list) and all(h.get("home_id") != otro_id for h in x11_homes)
      and any(h.get("home_id") == home_a for h in x11_homes), repr(x11)[:200])
expect_err("X12 B rpc set_default_home(XT-Otro) → Not Found",
           rpc_direct("set_default_home", {"p_home_id": otro_id}, b_tok), "Not Found")
expect_err("X13 B rpc get_home_memberships(XT-Otro) → Not Found",
           rpc_direct("get_home_memberships", {"p_home_id": otro_id}, b_tok), "Not Found")
expect_err("X14 B rpc update_home(homeA, …) → Not Allowed (sin home.settings.manage)",
           rpc_direct("update_home", {"p_home_id": home_a, "p_name": "XT", "p_timezone": None}, b_tok),
           "Not Allowed")
x15a = edge("PATCH", "/home/default", {"home_id": home_a}, b_tok)
x15b = edge("PATCH", "/home/default", {"home_id": home_b}, b_tok)
check("X15 B PATCH /home/default homeA y restaurar homeB → 200 + 200",
      x15a[0] == 200 and x15b[0] == 200, repr((x15a, x15b))[:200])

# ── Fase 2c (1.5, plan §8.2): /home/member/* — K8, K11, K12 ──
# A da de alta XT-Miembro (child, sin cuenta) en home(A) con su person 1:1. K8: PATCH con cabecera
# X-Home-Id de otro hogar → 404 (header ≠ hogar del miembro, §6.1). K11: la baja soft conserva el
# histórico — PATCH /event/update con la MISMA lista → 200 (personIdsOf con p_include_inactive) —
# y K12: no admite asignaciones nuevas (event/create → 400 Invalid person, trigger 0015 iv).
xres = edge("POST", "/home/member/create",
            {"home_id": home_a, "kind": "child", "name": "XT-Miembro", "color": "#A1B2C3"}, a_tok)
xmem = parse(xres[1]).get("id") if xres[0] == 201 else None
if xmem is None:
    sys.exit(f"setup K: A no pudo crear XT-Miembro → {xres!r}")
xper = int(psql(f"select id from person where home_member_id = {xmem}"))
check("K1 setup: create {child, XT-Miembro} → 201 HOME_MEMBER",
      xres[0] == 201 and parse(xres[1]).get("linked") is False, repr(xres)[:200])
expect("K8 B PATCH /home/member/update con X-Home-Id: homeB → 404 (cabecera ≠ hogar del miembro)",
       edge("PATCH", "/home/member/update", {"id": xmem, "name": "XT hack"}, b_tok, home=home_b),
       HOME_NOT_FOUND)
k11 = edge("POST", f"/event/create?timezone={TZ}",
           {"calendar_id": cal, "title": "XT-Evento-K11", "date_at": "2026-12-21 12:00:00",
            "person_ids": [xper]}, a_tok)
k11_id = parse(k11[1]).get("id") if k11[0] == 200 else None
check("K11 setup: event/create con XT-Miembro asignada → 200", k11[0] == 200, repr(k11)[:200])
k11d = edge("PATCH", "/home/member/update", {"id": xmem, "status": "inactive"}, a_tok)
check("K11 PATCH /home/member/update status inactive → 200 (baja soft)",
      k11d[0] == 200 and parse(k11d[1]).get("status") == "inactive", repr(k11d)[:200])
k11u = edge("PATCH", f"/event/update?timezone={TZ}",
            {"id": k11_id, "title": "XT-Evento-K11", "date_at": "2026-12-21 12:00:00",
             "person_ids": [xper]}, a_tok)
check("K11 update_event con la MISMA lista (inactiva ya asignada) → 200 y el histórico intacto",
      k11u[0] == 200 and any(p.get("id") == xper for p in parse(k11u[1]).get("persons") or []),
      repr(k11u)[:200])
expect("K12 POST /event/create con la persona inactiva → 400 Invalid person",
       edge("POST", f"/event/create?timezone={TZ}",
            {"calendar_id": cal, "title": "XT-Evento-K12", "date_at": "2026-12-22 12:00:00",
             "person_ids": [xper]}, a_tok), (400, '{"error":"Invalid person"}'))

# ── H0: positivos — el filtro no rompe el uso legítimo ──
# P1 (co-miembro): b_per ya está en home(A) (movido en la fase 2) y B es co-miembro → asignable
# vía RPC; el trigger 0015(iv) la valida (misma home, activa)
p1 = rpc_direct("create_event", {"p_calendar_id": cal, "p_title": "XT-Positivo-P1", "p_date_at": "2026-12-28 12:00:00",
                                 "p_alarm": None, "p_person_ids": [b_per]}, a_tok)
check("P1 create_event de A con persona del co-miembro B → 200 y la persona aparece en persons",
      p1[0] == 200 and any(p.get("id") == b_per for p in parse(p1[1]).get("persons") or []), repr(p1)[:200])
# N1 (caso null): p_person_ids = null no cambia las asignaciones (comportamiento idéntico a pre-H0)
n1 = rpc_direct("create_event", {"p_calendar_id": cal, "p_title": "XT-Positivo-N1", "p_date_at": "2026-12-29 12:00:00",
                                 "p_alarm": None, "p_person_ids": [per]}, a_tok)
n1_id = parse(n1[1]).get("id") if n1[0] == 200 else None
n1u = rpc_direct("update_event", {"p_id": n1_id, "p_title": "XT-Positivo-N1", "p_date_at": "2026-12-29 12:00:00",
                                  "p_alarm": None, "p_person_ids": None, "p_timezone": TZ}, a_tok)
check("N1 update_event con p_person_ids=null conserva las asignaciones propias",
      n1u[0] == 200 and any(p.get("id") == per for p in parse(n1u[1]).get("persons") or []), repr(n1u)[:200])

# ── K20 (1.5, plan §8.2): usuario C con el snapshot por defecto de `adult` ──
# member_kind_default(kind='adult'): 23 códigos (18 + 5 menu.* de 0043) SIN home.view (NO LEGACY17, que sí lo incluye).
# C es miembro de home(A) pero sin home.view → GET /home/member 403 (R6, documentado).
c = edge("POST", "/user/create", {"name": C_NAME, "email": C_EMAIL, "password": C_PASSWORD})
c_auth = edge("POST", "/user/auth", {"email": C_EMAIL, "password": C_PASSWORD})
if c_auth[0] != 200:
    sys.exit(f"no se pudo autenticar xt-c (¿ALLOW_REGISTRATION=true en la Edge para el alta?) {c!r}")
c_tok = parse(c_auth[1])["token"]
c_id = parse(c_auth[1])["id"]

# ── 1.6 (plan §6.4): C, aún NO miembro de home(A) → 404 en las 3 rutas /home/membership/* ──
# (antes de unirse en K20). Sin cambios en A: membresías y roles idénticos antes/después.
a_membership = int(psql(f"select id from home_membership where home_id = {home_a} and app_user_id = {a_id}"))
roles_pre = psql(f"select string_agg(id || ':' || role::text, ',' order by id) "
                 f"from home_membership where home_id = {home_a}")
for name, method, path, body in [
    ("M1 C (no miembro) PATCH /home/membership/role sobre home(A) → 404", "PATCH",
     "/home/membership/role", {"home_id": home_a, "membership_id": a_membership, "role": "member"}),
    ("M2 C (no miembro) POST /home/membership/transfer sobre home(A) → 404", "POST",
     "/home/membership/transfer", {"home_id": home_a, "to_membership_id": a_membership}),
    ("M3 C (no miembro) DELETE /home/membership sobre home(A) → 404", "DELETE",
     "/home/membership", {"home_id": home_a, "membership_id": a_membership}),
]:
    expect(name, edge(method, path, body, c_tok), HOME_NOT_FOUND)
roles_post = psql(f"select string_agg(id || ':' || role::text, ',' order by id) "
                  f"from home_membership where home_id = {home_a}")
check("M4 los 404 de C no cambian home(A) (membresías y roles intactos)",
      roles_pre == roles_post, f"{roles_pre!r} ≠ {roles_post!r}")

# ── 1.7 (plan §6.3): C no miembro → GET /home/membership de A → 404 (sin cambio) ──
# fn_require_member (0012) → 'Not Found' P0002 antes de fn_require_permission: un no miembro no
# ve las membresías del hogar (mismo criterio de las 3 rutas de arriba).
expect("M4b C (no miembro) GET /home/membership?id=homeA → 404",
       edge("GET", f"/home/membership?id={home_a}", None, c_tok), HOME_NOT_FOUND)

psql(f"""
begin;
insert into home_membership (home_id, app_user_id, role) values ({home_a}, {c_id}, 'member');
insert into membership_permission (home_membership_id, permission_code)
select hm.id, mkd.permission_code from home_membership hm
join member_kind_default mkd on mkd.kind = 'adult'
where hm.home_id = {home_a} and hm.app_user_id = {c_id};
commit;
""")
n_adult = psql(f"select count(*) from membership_permission mp "
               f"join home_membership hm on hm.id = mp.home_membership_id "
               f"where hm.home_id = {home_a} and hm.app_user_id = {c_id}")
check("K20 setup: snapshot de adult = 23 códigos (member_kind_default, sin home.view)",
      n_adult == "23", f"n={n_adult}")
expect("K20 C GET /home/member?home_id=homeA → 403 Not Allowed (adult sin home.view)",
       edge("GET", f"/home/member?home_id={home_a}", None, c_tok), NOT_ALLOWED)
expect("K20b C POST /home/member/create → 403 (adult sin home.members.manage)",
       edge("POST", "/home/member/create", {"home_id": home_a, "kind": "adult", "name": "XT-C-Crea"},
            c_tok), NOT_ALLOWED)

# ── 1.6 (plan §6.4): /home/membership/* — B (member de home(A)) y cabecera ajena ──
# B → 403 en role/transfer (expulsión ajena la cubre contract_check); X-Home-Id de home(B) en las
# 3 rutas → 404 (cabecera ≠ home_id del body); B sale de home(A) (200) y pierde el acceso al
# calendario compartido (GET /calendar/detail → 500 Not Found: las ACL se borran en cascada).
b_membership = int(psql(f"select id from home_membership where home_id = {home_a} and app_user_id = {b_id}"))
expect("M5 B PATCH /home/membership/role sobre home(A) → 403 (no admin)",
       edge("PATCH", "/home/membership/role",
            {"home_id": home_a, "membership_id": b_membership, "role": "member"}, b_tok), NOT_ALLOWED)
expect("M6 B POST /home/membership/transfer sobre home(A) → 403 (no admin)",
       edge("POST", "/home/membership/transfer",
            {"home_id": home_a, "to_membership_id": b_membership}, b_tok), NOT_ALLOWED)
for name, method, path, body in [
    ("M7 B role sobre home(A) con X-Home-Id: homeB → 404", "PATCH", "/home/membership/role",
     {"home_id": home_a, "membership_id": b_membership, "role": "member"}),
    ("M8 B transfer sobre home(A) con X-Home-Id: homeB → 404", "POST", "/home/membership/transfer",
     {"home_id": home_a, "to_membership_id": b_membership}),
    ("M9 B DELETE sobre home(A) con X-Home-Id: homeB → 404", "DELETE", "/home/membership",
     {"home_id": home_a, "membership_id": b_membership}),
]:
    expect(name, edge(method, path, body, b_tok, home=home_b), HOME_NOT_FOUND)

# ── 1.7 (plan §6.3): seed por kind de la membresía de B en home(B) — sin efecto en home(A) ──
# R1-02: el helper de 0019 rechaza admins; B es admin de su hogar personal → dance
# demote/restore vía psql (session_replication_role = replica: el trigger anti-admin diferido de
# 0015 rechazaría dejar home(B) sin admin) + caso extra de rechazo 'Not Allowed' sobre admin.
# El seed no debe alterar la membresía de B en home(A) ni sus ACL, y los permisos sembrados en
# home(B) no deben aparecer en GET /home/membership de A.
b_home_m = int(psql(f"select id from home_membership where home_id = {home_b} and app_user_id = {b_id}"))
sig_pre = psql(f"""
select (select coalesce(string_agg(hm.id || ':' || hm.role::text, ',' order by hm.id), '')
          from home_membership hm where hm.home_id = {home_a} and hm.app_user_id = {b_id})
    || '|' || (select coalesce(string_agg(mp.permission_code, ',' order by mp.permission_code), '')
          from membership_permission mp
          join home_membership hm on hm.id = mp.home_membership_id
         where hm.home_id = {home_a} and hm.app_user_id = {b_id})""")
acl_pre = psql(f"""
select md5(coalesce((select string_agg(cu.calendar_id || ':' || cu.user_id || ':' || cu.role::text,
                                      ',' order by cu.calendar_id, cu.user_id)
                       from calendar_user cu where cu.user_id = {b_id}), ''))
    || ' ' || md5(coalesce((select string_agg(tu.task_list_id || ':' || tu.user_id || ':' || tu.role::text,
                                             ',' order by tu.task_list_id, tu.user_id)
                              from task_list_user tu where tu.user_id = {b_id}), ''))""")
out = psql(f"""
do $$ begin
    perform fn_seed_kind_permissions({b_home_m}, 'guest');
    raise exception 'el helper no rechazo a un admin';
exception
    when insufficient_privilege then
        if sqlerrm <> 'Not Allowed' then raise; end if;
end $$;
select 'rechazado';""")
check("PK1 el helper rechaza la membresía admin de B en home(B) → 'Not Allowed' (R1-02)",
      out == "rechazado", repr(out)[:200])
psql(f"set session_replication_role = replica; "
     f"update home_membership set role = 'member' where id = {b_home_m}; "
     f"set session_replication_role = default;")
psql(f"select fn_seed_kind_permissions({b_home_m}, 'guest')")
snap = psql(f"select count(*) || ' ' || coalesce(string_agg(mp.permission_code, ',' "
            f"order by mp.permission_code collate \"C\"), '') "
            f"from membership_permission mp where mp.home_membership_id = {b_home_m}")
check("PK2 seed guest sobre la membresía de B en home(B) = 3 claves de guest (collate \"C\")",
      snap == "3 calendar.view,task.complete,task.view", repr(snap)[:200])
psql(f"set session_replication_role = replica; "
     f"update home_membership set role = 'admin' where id = {b_home_m}; "
     f"set session_replication_role = default; "
     f"delete from membership_permission where home_membership_id = {b_home_m};")  # promote = A-6
sig_post = psql(f"""
select (select coalesce(string_agg(hm.id || ':' || hm.role::text, ',' order by hm.id), '')
          from home_membership hm where hm.home_id = {home_a} and hm.app_user_id = {b_id})
    || '|' || (select coalesce(string_agg(mp.permission_code, ',' order by mp.permission_code), '')
          from membership_permission mp
          join home_membership hm on hm.id = mp.home_membership_id
         where hm.home_id = {home_a} and hm.app_user_id = {b_id})""")
acl_post = psql(f"""
select md5(coalesce((select string_agg(cu.calendar_id || ':' || cu.user_id || ':' || cu.role::text,
                                      ',' order by cu.calendar_id, cu.user_id)
                       from calendar_user cu where cu.user_id = {b_id}), ''))
    || ' ' || md5(coalesce((select string_agg(tu.task_list_id || ':' || tu.user_id || ':' || tu.role::text,
                                             ',' order by tu.task_list_id, tu.user_id)
                              from task_list_user tu where tu.user_id = {b_id}), ''))""")
check("PK3 el seed de home(B) no altera la membresía de B en home(A) (id:rol + snapshot)",
      sig_post == sig_pre, f"{sig_pre!r} ≠ {sig_post!r}")
check("PK4 el seed de home(B) no altera las ACL de B (calendar_user/task_list_user)",
      acl_post == acl_pre, f"{acl_pre!r} ≠ {acl_post!r}")
bA = edge("GET", f"/home/membership?id={home_a}", None, a_tok)
perms_b = next((m.get("permissions") for m in parse(bA[1])
                if isinstance(m, dict) and m.get("app_user_id") == b_id), None) if bA[0] == 200 else None
check("PK5 los permisos de B en home(B) no aparecen en GET /home/membership de A (sigue legacy17)",
      perms_b == LEGACY17_C, repr(bA)[:300])

# ── 1.8 (plan §6.4): aislamiento con la matriz §3.4.1 (guardia de 0020) ──
# (1) admin de B (de home(B)) sobre XT-Otro (H donde B NO es miembro) → 500 Not Found en lectura y
# escritura; (2) co-miembro C de home(A) sin ACL → 500 en la lectura admin-only de cal y en
# escritura; (3) admin A de home(A) con ACL → 200 en lectura de todos los calendarios de H
# (incluido el de C, sin ACL propia); (4) cabecera X-Home-Id de home(B) en ruta legacy de H → 500.
o_cal = parse(edge("POST", "/calendar/create", {"name": "XT-CalOtro", "color": "#101010"},
                   a_tok, home=otro_id)[1])["id"]
o_lst = parse(edge("POST", "/task-list/create", {"name": "XT-ListaOtro", "color": "#202020",
                                                 "sort": "title"}, a_tok, home=otro_id)[1])["id"]
o_tsk = parse(edge("POST", "/task/create", {"task_list_id": o_lst, "title": "XT-TareaOtro"},
                   a_tok, home=otro_id)[1])["id"]
o_ev = parse(edge("POST", f"/event/create?timezone={TZ}",
                  {"calendar_id": o_cal, "title": "XT-EvOtro", "date_at": "2026-12-30 12:00:00"},
                  a_tok, home=otro_id)[1])["id"]
check("S64-0 setup: A crea calendario/lista/tarea/evento en XT-Otro → 201 ×4",
      all(isinstance(x, int) for x in (o_cal, o_lst, o_tsk, o_ev)), repr((o_cal, o_lst, o_tsk, o_ev))[:100])
for name, res in [
    ("S64-1a admin de B GET /calendar/detail de XT-Otro → 500",
     edge("GET", f"/calendar/detail?id={o_cal}", None, b_tok)),
    ("S64-1b admin de B GET /event/detail de XT-Otro → 500",
     edge("GET", f"/event/detail?id={o_ev}&timezone={TZ}", None, b_tok)),
    ("S64-1c admin de B GET /task-list/detail de XT-Otro → 500",
     edge("GET", f"/task-list/detail?id={o_lst}", None, b_tok)),
    ("S64-1d admin de B PATCH /calendar/update de XT-Otro → 500",
     edge("PATCH", "/calendar/update", {"id": o_cal, "name": "XT-CalOtro X", "color": "#101010"}, b_tok)),
    ("S64-1e admin de B POST /event/create en XT-Otro → 500",
     edge("POST", f"/event/create?timezone={TZ}",
          {"calendar_id": o_cal, "title": "XT-EvHack", "date_at": "2026-12-31 12:00:00"}, b_tok)),
    ("S64-1f admin de B DELETE /task/delete de XT-Otro → 500",
     edge("DELETE", "/task/delete", {"id": o_tsk}, b_tok)),
    ("S64-2a co-miembro C sin ACL GET /calendar/detail de cal → 500 (lectura admin-only)",
     edge("GET", f"/calendar/detail?id={cal}", None, c_tok)),
    ("S64-2b co-miembro C sin ACL PATCH /calendar/update de cal → 500",
     edge("PATCH", "/calendar/update", {"id": cal, "name": "XT-Cal X", "color": "#123456"},
          c_tok, home=home_a)),
]:
    expect(name, res, NOT_FOUND)
c_cal = parse(edge("POST", "/calendar/create", {"name": "XT-CalC", "color": "#303030"},
                   c_tok, home=home_a)[1])["id"]
s64_3a = edge("GET", "/calendar", None, a_tok, home=home_a)
check("S64-3a admin A GET /calendar incluye el calendario de C (sin ACL propia)",
      s64_3a[0] == 200 and any(isinstance(x, dict) and x.get("id") == c_cal
                               for x in parse(s64_3a[1])), repr(s64_3a)[:200])
check("S64-3b admin A GET /calendar/detail del calendario de C (sin ACL) → 200",
      edge("GET", f"/calendar/detail?id={c_cal}", None, a_tok, home=home_a)[0] == 200)
expect("S64-4 B PATCH /calendar/update de cal con X-Home-Id: home(B) → 500 (cabecera ajena)",
       edge("PATCH", "/calendar/update", {"id": cal, "name": "XT-Cal X", "color": "#123456"},
            b_tok, home=home_b), NOT_FOUND)

m10 = edge("DELETE", "/home/membership",
           {"home_id": home_a, "membership_id": b_membership}, b_tok)
check("M10 B DELETE /home/membership (sale de home(A), cualquiera puede salir) → 200 success",
      m10[0] == 200 and parse(m10[1]) == {"success": True}, repr(m10)[:200])
expect("M11 B GET /calendar/detail del compartido tras salir → 500 Not Found (ACL borradas)",
       edge("GET", f"/calendar/detail?id={cal}", None, b_tok), NOT_FOUND)

# ── 1.8 (plan §6.3): concurrencia — T-C1, T-C1b, T-C2 ×3 y T-DL ──
# Hogar scratch XT-Conc (998001) con admins A y B y member C; XT-C1 (998001) con owners A y B
# (sin owner único), XT-C2 (998002) owner B y XT-L1 (998001) owners A y B. Los tres usuarios
# conservan su hogar personal (sin 403 de último hogar). T-C1: S1 = set_home_membership_role que
# degrada a A (sin commit) ∥ S2 = update_calendar de A → debe bloquear en home
# (pg_stat_activity.wait_event_type = 'Lock'); commit → S2 'Not Allowed' (A member con legacy17,
# sin calendar.manage); variante solo widget → ok. T-C1b: S1 = remove_home_membership de A ∥
# S2 = set_event_alarm de A → bloquea → commit → 'Not Found' y 0 filas nuevas en event_user. T-C2
# HTTP ×3: PATCH solo widget ∥ DELETE /home/membership del propio U → 200 y 200, o 500 Not Found
# del PATCH tras la baja; nunca error distinto; calendar_user de U = 0 tras la baja. T-DL: 10 pares
# W×D, 20 iteraciones por par, orden invertido (iter par: W primero; impar: D primero), 2 sesiones
# psql con pg_sleep(0.3) intra-transacción para solapar; 0×40P01 (R1-01: el orden global
# hogar→membresía→ACL→contenido no cicla con 0018).

a_uid = psql(f"select auth_uid from app_user where id = {a_id}")
b_uid = psql(f"select auth_uid from app_user where id = {b_id}")
c_uid = psql(f"select auth_uid from app_user where id = {c_id}")
HC = 998001  # XT-Conc


_app_seq = 0


def app_name(tag):
    """application_name único por sesión de carrera (xt-<tag>-<n>): permite identificarla en
    pg_stat_activity sin casar por subcadena de query con sesiones de otros bloques."""
    global _app_seq
    _app_seq += 1
    return f"xt-{tag}-{_app_seq}"


def psql_async(sql, app=None):
    """psql en segundo plano con `sql` por stdin. Con `app`, la sesión fija application_name (la
    primera sentencia; el env del host no entra en `docker exec`, así que va por SQL)."""
    assert_psql_local()
    cmd = shlex.split(os.environ.get("PSQL", "psql"))
    p = subprocess.Popen(cmd + ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-t", "-A"],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, text=True, env=psql_env())
    if app:
        sql = f"set application_name = '{app}';\n" + sql
    p.stdin.write(sql)
    p.stdin.close()
    return p


def _poll(sql, timeout):
    """Sondea `sql` (count) cada 0,1 s hasta que sea != 0 o venza el tope. → bool."""
    deadline = time.monotonic() + timeout
    while True:
        if psql(sql) != "0":
            return True
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.1)


def wait_locked(app, timeout=15):
    """True si la sesión `app` está bloqueada en un lock (pg_stat_activity, por application_name)."""
    return _poll("select count(*) from pg_stat_activity "
                 f"where application_name = '{app}' and wait_event_type = 'Lock'", timeout)


def wait_holding(app, timeout=15):
    """True cuando la sesión `app` ya ejecutó su RPC y está en el pg_sleep del hold (state active
    con pg_sleep en curso): solo entonces S1 tiene el lock y se puede lanzar S2. Sin reintentos:
    si vence el tope devuelve False y el llamador falla explícitamente."""
    return _poll("select count(*) from pg_stat_activity "
                 f"where application_name = '{app}' and state = 'active' "
                 "and query ilike '%pg_sleep%'", timeout)


def kill_procs(*procs):
    for p in procs:
        if p is not None and p.poll() is None:
            p.kill()
        if p is not None:
            p.communicate()


def start_s1(sql, app, name, hold=6):
    """Lanza S1 (sql ya con begin+set_config+RPC, sin pg_sleep ni commit) con hold y espera a que
    tenga el lock. → proceso, o None tras kill y un check FALLIDO explícito si vence el tope."""
    s1 = psql_async(sql + f"select pg_sleep({hold});\ncommit;\n", app)
    if wait_holding(app):
        return s1
    kill_procs(s1)
    check(f"{name}: S1 ({app}) no llegó a sostener el lock en 15 s (wait_holding)", False,
          "la RPC de S1 falló o no terminó; carrera abortada sin reintento")
    return None


def barrier_pair(sql_a, sub_a, sql_b, sub_b, i, tag, name):
    """Dos sesiones psql que arrancan su RPC a la vez sin depender de relojes: un holder del
    orquestador toma pg_advisory_lock(K) (stdin abierto); A y B hacen set_config y piden
    pg_advisory_xact_lock_shared(K) (bloquea mientras el holder lo tenga). Cuando pg_stat_activity
    muestra a las dos esperando, se libera el holder y despiertan juntas. El orden de lanzamiento
    alterna por iteración. Con tope de 15 s y fallo explícito (check falso + kill).
    → (out_a, out_b) o None si la barrera no se armó."""
    global _app_seq
    _app_seq += 1
    key = 99_000_000 + _app_seq
    app_h, app_a, app_b = (app_name(f"{tag}-{x}") for x in ("h", "a", "b"))
    cmd = shlex.split(os.environ.get("PSQL", "psql"))
    holder = subprocess.Popen(cmd + ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-t", "-A"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, env=psql_env())
    holder.stdin.write(f"set application_name = '{app_h}';\nselect pg_advisory_lock({key});\n")
    holder.stdin.flush()
    held = _poll("select count(*) from pg_locks l join pg_stat_activity a on a.pid = l.pid "
                 f"where l.locktype = 'advisory' and l.granted and a.application_name = '{app_h}'", 15)
    if not held:
        kill_procs(holder)
        check(f"{name}: el holder de la barrera no tomó el advisory lock en 15 s", False, app_h)
        return None
    sa = (f"begin;\nselect set_config('request.jwt.claim.sub', '{sub_a}', true);\n"
          f"select pg_advisory_xact_lock_shared({key});\n{sql_a};\ncommit;\n")
    sb = (f"begin;\nselect set_config('request.jwt.claim.sub', '{sub_b}', true);\n"
          f"select pg_advisory_xact_lock_shared({key});\n{sql_b};\ncommit;\n")
    if i % 2 == 0:  # orden de lanzamiento alterno; ya no condiciona el solape
        pa = psql_async(sa, app_a); pb = psql_async(sb, app_b)
    else:
        pb = psql_async(sb, app_b); pa = psql_async(sa, app_a)
    if not (wait_locked(app_a) and wait_locked(app_b)):
        kill_procs(pa, pb, holder)
        check(f"{name}: las dos sesiones no llegaron a la barrera advisory en 15 s", False,
              f"{app_a}/{app_b}")
        return None
    holder.stdin.write(f"select pg_advisory_unlock({key});\n")
    holder.stdin.close()
    holder.communicate(timeout=30)
    out_a, _ = pa.communicate(timeout=120)
    out_b, _ = pb.communicate(timeout=120)
    return out_a, out_b


psql(f"""
set session_replication_role = replica;
begin;
delete from event_user where user_id in ({a_id}, {b_id}, {c_id}) and event_id between 998001 and 998002;
delete from event_person where event_id between 998001 and 998002;
delete from event where id between 998001 and 998002 or title like 'XT-Ev%' or title = 'XT-EvW';
delete from task where id = 998001 or title = 'XT-TareaW';
delete from task_list_user where task_list_id between 998001 and 998002;
delete from task_list where id between 998001 and 998002 or name like 'XT-LD%';
delete from calendar_user where calendar_id between 998001 and 998002;
delete from calendar where id between 998001 and 998002 or name like 'XT-CD%';
delete from membership_permission where home_membership_id between 998001 and 998003;
delete from home_membership where id between 998001 and 998003;
delete from home where id = {HC};
commit;
set session_replication_role = default;
""")
psql(f"""
begin;
insert into home (id, name, status, is_personal, created_by) values ({HC}, 'XT-Conc', 'active', false, {a_id});
insert into home_membership (id, home_id, app_user_id, role) values
    (998001, {HC}, {a_id}, 'admin'), (998002, {HC}, {b_id}, 'admin'), (998003, {HC}, {c_id}, 'member');
insert into calendar (id, name, color, token, home_id) values
    (998001, 'XT-C1', '#111111', 'xt-conc-1', {HC}), (998002, 'XT-C2', '#222222', 'xt-conc-2', {HC});
insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id) values
    (998001, {a_id}, 'owner', true, true, {HC}), (998001, {b_id}, 'owner', true, true, {HC}),
    (998002, {b_id}, 'owner', true, true, {HC}), (998002, {a_id}, 'viewer', true, true, {HC});
insert into task_list (id, name, color, token, sort, home_id) values
    (998001, 'XT-L1', '#333333', 'xt-conc-3', 'title', {HC});
insert into task_list_user (task_list_id, user_id, role, widget, dashboard, home_id) values
    (998001, {a_id}, 'owner', true, true, {HC}), (998001, {b_id}, 'owner', true, true, {HC});
insert into event (id, calendar_id, title, date_at) values
    (998001, 998001, 'XT-EvW', '2026-12-25 12:00:00'), (998002, 998002, 'XT-EvC2', '2026-12-26 12:00:00');
commit;
select fn_seed_kind_permissions(998003, 'adult');
""")

# T-C1: degradación (set_home_membership_role) ∥ update_calendar de A
app1, app2 = app_name("tc1-s1"), app_name("tc1-s2")
s1 = start_s1(f"begin;\nselect set_config('request.jwt.claim.sub', '{b_uid}', true);\n"
              f"select set_home_membership_role({HC}, 998001, 'member');\n", app1, "T-C1")
s2 = psql_async(f"begin;\nselect set_config('request.jwt.claim.sub', '{a_uid}', true);\n"
                f"select update_calendar(998001, 'XT-C1 X', '#111111', true, true);\ncommit;\n",
                app2) if s1 else None
check("T-C1 S2 update_calendar de A bloquea en home (pg_stat_activity.wait_event_type='Lock')",
      bool(s1) and wait_locked(app2))
out1, _ = s1.communicate(timeout=60) if s1 else ("", "")
out2, _ = s2.communicate(timeout=60) if s2 else ("", "")
check("T-C1 S1 (degradación de A) commitea sin error", bool(s1) and s1.returncode == 0, out1[:200])
check("T-C1 S2 tras el commit → Not Allowed (A member con legacy17 sin calendar.manage)",
      "Not Allowed" in out2 and "ERROR" in out2, out2[:200])
t_c1v = psql(f"begin;\nselect set_config('request.jwt.claim.sub', '{a_uid}', true);\n"
             f"select update_calendar(998001, 'XT-C1', '#111111', false, true);\ncommit;")
check("T-C1 variante: update_calendar solo widget de A (member) → ok (ACL propia)",
      '"id"' in t_c1v, t_c1v[:200])

# T-C1b: remove_home_membership de A ∥ set_event_alarm de A (ruta sin p_code)
psql(f"insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id) "
     f"values (998001, {a_id}, 'owner', true, true, {HC}) on conflict do nothing")
n_eu_pre = psql(f"select count(*) from event_user where user_id = {a_id}")
app1, app2 = app_name("tc1b-s1"), app_name("tc1b-s2")
s1 = start_s1(f"begin;\nselect set_config('request.jwt.claim.sub', '{b_uid}', true);\n"
              f"select remove_home_membership({HC}, 998001);\n", app1, "T-C1b")
s2 = psql_async(f"begin;\nselect set_config('request.jwt.claim.sub', '{a_uid}', true);\n"
                f"select set_event_alarm(998002, 5, '{TZ}');\ncommit;\n", app2) if s1 else None
check("T-C1b S2 set_event_alarm de A bloquea en home (pg_stat_activity.wait_event_type='Lock')",
      bool(s1) and wait_locked(app2))
out1, _ = s1.communicate(timeout=60) if s1 else ("", "")
out2, _ = s2.communicate(timeout=60) if s2 else ("", "")
check("T-C1b S1 (baja de A) commitea sin error", bool(s1) and s1.returncode == 0, out1[:200])
check("T-C1b S2 tras el commit → Not Found (ACL borrada en cascada; R1-02)",
      "Not Found" in out2 and "ERROR" in out2, out2[:200])
n_eu_post = psql(f"select count(*) from event_user where user_id = {a_id}")
check("T-C1b set_event_alarm no escribió filas event_user de A (R1-02)",
      n_eu_post == n_eu_pre, f"{n_eu_pre} → {n_eu_post}")

# T-C2 HTTP ×3: PATCH solo widget ∥ DELETE /home/membership del propio U (= C, viewer de XT-C2)
for rep in range(3):
    psql(f"insert into home_membership (id, home_id, app_user_id, role) "
         f"values (998003, {HC}, {c_id}, 'member') on conflict (id) do update set role = 'member'; "
         f"insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id) "
         f"values (998002, {c_id}, 'viewer', true, true, {HC}) on conflict do nothing")
    res = {}
    tp = threading.Thread(target=lambda: res.update(
        patch=edge("PATCH", "/calendar/update", {"id": 998002, "name": "XT-C2", "color": "#222222",
                                                 "widget": False}, c_tok, home=HC)))
    td = threading.Thread(target=lambda: res.update(
        dele=edge("DELETE", "/home/membership", {"home_id": HC, "membership_id": 998003}, c_tok)))
    tp.start(); td.start(); tp.join(30); td.join(30)
    pr, dr = res.get("patch"), res.get("dele")
    check(f"T-C2 #{rep + 1} DELETE /home/membership de U → 200 success",
          dr is not None and dr[0] == 200 and parse(dr[1]) == {"success": True}, repr(dr)[:200])
    check(f"T-C2 #{rep + 1} PATCH solo widget → 200 antes de la baja o 500 Not Found tras ella",
          pr is not None and (pr[0] == 200 or pr == NOT_FOUND), repr(pr)[:200])
    left = psql(f"select count(*) from calendar_user where calendar_id = 998002 and user_id = {c_id}")
    check(f"T-C2 #{rep + 1} calendar_user de U en XT-C2 = 0 tras la baja", left == "0", f"filas={left}")

# T-C2 deja a C fuera de XT-Conc: se re-alta (member) para que W1/W2 de T-DL cumplan Q3
psql(f"insert into home_membership (id, home_id, app_user_id, role) "
     f"values (998003, {HC}, {c_id}, 'member') on conflict (id) do update set role = 'member'")

# T-DL: 10 pares W×D, 20 iteraciones por par, orden invertido; 0×40P01 (R1-01)
W_OPS = [
    ("add_calendar_user", f"select add_calendar_user(998001, '{C_EMAIL}')"),
    ("add_task_list_user", f"select add_task_list_user(998001, '{C_EMAIL}')"),
    ("create_task_list", "select create_task_list('XT-LD', '#444444', 'title', true, true)"),
    ("create_calendar", "select create_calendar('XT-CD', '#555555', true, true)"),
    ("update_event", f"select update_event(998001, 'XT-EvW', '2026-12-25 12:00:00', null, null, '{TZ}')"),
]
D_OPS = [
    ("remove_home_membership", f"select remove_home_membership({HC}, 998001)"),
    ("set_home_membership_role", f"select set_home_membership_role({HC}, 998001, 'admin')"),
]
tdl_deadlocks = 0
tdl_bad = 0
for wname, wsql in W_OPS:
    for dname, dsql in D_OPS:
        pair_bad = 0
        for i in range(20 if not XT_ONLY else 0):  # A-16: solo con XT_ONLY vacío (bloques sueltos rápidos)
            psql(f"""
begin;
delete from membership_permission where home_membership_id = 998001;
delete from home_membership where id = 998001;
delete from calendar_user where user_id = {c_id} and home_id = {HC};
delete from task_list_user where user_id = {c_id} and home_id = {HC};
insert into home_membership (id, home_id, app_user_id, role) values (998001, {HC}, {a_id}, 'admin');
insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id)
    values (998001, {a_id}, 'owner', true, true, {HC}), (998001, {b_id}, 'owner', true, true, {HC})
    on conflict do nothing;
insert into task_list_user (task_list_id, user_id, role, widget, dashboard, home_id)
    values (998001, {a_id}, 'owner', true, true, {HC}), (998001, {b_id}, 'owner', true, true, {HC})
    on conflict do nothing;
commit;
""")
            sqlw = (f"begin;\nselect set_config('request.jwt.claim.sub', '{a_uid}', true);\n"
                    f"select pg_sleep(0.3);\n{wsql};\ncommit;\n")
            sqld = (f"begin;\nselect set_config('request.jwt.claim.sub', '{b_uid}', true);\n"
                    f"select pg_sleep(0.3);\n{dsql};\ncommit;\n")
            if i % 2 == 0:  # orden invertido: par → W primero; impar → D primero
                pw = psql_async(sqlw); time.sleep(0.1); pd = psql_async(sqld)
            else:
                pd = psql_async(sqld); time.sleep(0.1); pw = psql_async(sqlw)
            outw, _ = pw.communicate(timeout=120)
            outd, _ = pd.communicate(timeout=120)
            bad = ("deadlock" in (outw + outd).lower() or "40P01" in (outw + outd))
            if bad:
                tdl_deadlocks += 1
            for out in (outw, outd):
                if "ERROR" in out and not ("Not Found" in out or "Not Allowed" in out):
                    bad = True
            if bad:
                pair_bad += 1
                tdl_bad += 1
                print(f"  T-DL {wname} ∥ {dname} iter {i}: outW={outw[:120]!r} outD={outd[:120]!r}")
        check(f"T-DL {wname} ∥ {dname}: 20 iteraciones, 0×40P01, outcomes 200/Not Found(/Not Allowed)",
              pair_bad == 0, f"{pair_bad} iteraciones fuera de spec")
check("T-DL global: 200 iteraciones (10 pares × 20), 0 deadlocks 40P01",
      tdl_deadlocks == 0 and tdl_bad == 0, f"deadlocks={tdl_deadlocks} bad={tdl_bad}")

psql(f"""
set session_replication_role = replica;
begin;
delete from event_user where event_id in (998001, 998002);
delete from event_person where event_id in (998001, 998002);
delete from event where calendar_id between 998001 and 998002;
delete from task where task_list_id between 998001 and 998002;
delete from task_list_user where home_id = {HC};
delete from task_list where home_id = {HC};
delete from calendar_user where home_id = {HC};
delete from calendar where home_id = {HC};
delete from membership_permission where home_membership_id between 998001 and 998003;
delete from home_membership where home_id = {HC};
delete from home where id = {HC};
commit;
set session_replication_role = default;
""")

# ── 1.9 (plan §6.3/§6.4): A-12 funcional (F1–F6), permisos (F7–F12), cross-tenant (X1–X5) y
# T-DL-A12 (15 pares) — bloques seleccionables con XT_ONLY (A-16) ──
# Fixtures propias (ids fijos 9981xx; home 'XT-P19' created_by A): admins A y B, member M = C
# vinculado (home_member 998110) y pet sin vínculo (998111); calendario/lista 998120/998121 con
# owners A y B. Cada bloque resetea su fixture (p19_reset). T21: la limpieza final es p19_clean
# (session_replication_role = replica SOLO para borrado, como T-DL) y la query de residuos que
# anota clean_xt (0 filas XT-%, 0 membresías/hogares de xt) se verifica al final del script.

P19_MID_A, P19_MID_B, P19_MID_M = 998101, 998102, 998103
P19_HM_M, P19_HM_PET = 998110, 998111
P19_CAL, P19_LST = 998120, 998121
P19_Q = f"""
set session_replication_role = replica;
begin;
delete from membership_permission where home_membership_id between 998101 and 998103;
delete from home_membership where id between 998101 and 998103;
delete from calendar_user where calendar_id = 998120;
delete from task_list_user where task_list_id = 998121;
delete from calendar where id = 998120;
delete from task_list where id = 998121;
delete from home_member where id between 998110 and 998111;
delete from audit_log where home_id = 998100;
delete from home where id = 998100;
commit;
set session_replication_role = default;
"""


def out_json(out):
    for line in out.splitlines():
        line = line.strip()
        if line.startswith("{") and line.endswith("}"):
            try:
                return json.loads(line)
            except ValueError:
                pass
    return None


def outcome(out):
    """Clasifica la salida de psql de una RPC: ok | Not Found | Not Allowed | deadlock | otro |
    aborted. Salida vacía = carrera abortada (la sesión no corrió): nunca es ok."""
    if not out.strip():
        return "aborted"
    if "40P01" in out or "deadlock" in out.lower():
        return "deadlock"
    if "ERROR" not in out:
        return "ok"
    for msg in ("Not Found", "Not Allowed"):
        if msg in out:
            return msg
    return "otro"


def p19_reset(kind_m="adult"):
    """Fixture del bloque 1.9 (kind_m = kind de M). Borra los ids fijos con replica (solo borrado)
    y los recrea en una transacción (el anti-admin de 0015 es diferido). El snapshot de M se siembra
    con fn_seed_kind_permissions del kind_m."""
    psql(P19_Q + f"""
begin;
insert into home (id, name, status, is_personal, created_by)
    values (998100, 'XT-P19', 'active', false, {a_id});
insert into home_membership (id, home_id, app_user_id, role) values
    (998101, 998100, {a_id}, 'admin'), (998102, 998100, {b_id}, 'admin'),
    (998103, 998100, {c_id}, 'member');
insert into home_member (id, home_id, kind, name, color, app_user_id) values
    (998110, 998100, '{kind_m}', 'XT-P19-M', '#123456', {c_id}),
    (998111, 998100, 'adult', 'XT-P19-Pet', '#654321', null);
insert into calendar (id, name, color, token, home_id)
    values (998120, 'XT-P19-C', '#111111', 'xt-p19-c', 998100);
insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id) values
    (998120, {a_id}, 'owner', true, true, 998100), (998120, {b_id}, 'owner', true, true, 998100);
insert into task_list (id, name, color, token, sort, home_id)
    values (998121, 'XT-P19-L', '#222222', 'xt-p19-l', 'title', 998100);
insert into task_list_user (task_list_id, user_id, role, widget, dashboard, home_id) values
    (998121, {a_id}, 'owner', true, true, 998100), (998121, {b_id}, 'owner', true, true, 998100);
commit;
select fn_seed_kind_permissions(998103, '{kind_m}');
""")


def p19_race(sql1, sub1, sql2, sub2, wait_for_lock=False, hold=6):
    """Patrón T-C1: S1 mantiene la transacción abierta con pg_sleep(hold) (tope de la sección
    crítica, no espera de sincronización); S2 se lanza solo cuando S1 ya tiene el lock
    (wait_holding). Con wait_for_lock se comprueba que S2 queda bloqueado (wait_locked por
    application_name). Si S1 no llega a sostener el lock hay un check fallido explícito y se
    devuelve ("", "", None) (carrera abortada, sin reintento). → (out1, out2, blocked|None)."""
    app1, app2 = app_name("race-s1"), app_name("race-s2")
    s1 = start_s1(f"begin;\nselect set_config('request.jwt.claim.sub', '{sub1}', true);\n{sql1};\n",
                  app1, "p19_race", hold)
    if s1 is None:
        return "", "", False if wait_for_lock else None
    s2 = psql_async(f"begin;\nselect set_config('request.jwt.claim.sub', '{sub2}', true);\n"
                    f"{sql2};\ncommit;\n", app2)
    blocked = wait_locked(app2) if wait_for_lock else None
    out1, _ = s1.communicate(timeout=120)
    out2, _ = s2.communicate(timeout=120)
    return out1, out2, blocked


def kind_change(where=""):
    return psql(f"select count(*) from audit_log where home_id = 998100 "
                f"and payload->>'source' = 'kind_change' {where}")


def m_perms():
    return psql("select coalesce(string_agg(permission_code, ',' order by permission_code), '') "
                "from membership_permission where home_membership_id = 998103")


def kind_defaults(kind):
    return psql("select coalesce(string_agg(permission_code, ',' order by permission_code), '') "
                f"from member_kind_default where kind = '{kind}'::member_kind")


def block_f1(sql_other, name):
    """F1/F2: O1 quita a O2 ∥ O2 quita a O1 en el mismo recurso (A-12) → exactamente 1 éxito +
    perdedor Not Found/Not Allowed, owners finales = 1 y 0×40P01 (R1-06). Carreras de solape real
    (estilo T-DL, F1_ITERS por bloque): ambas RPC se lanzan en sesiones psql que despiertan a la
    vez (barrera con advisory lock, barrier_pair) y el orden de lanzamiento se alterna. El patrón T-C1
    serializado NO expone el bug de 0020 (FOR SHARE propio + DELETE cruzado = ciclo de mejora de
    lock entre dos removes → 40P01, plan §6.3 «remove ∥ remove»); contra 0021 el set-lock ACL en
    orden de id serializa y el invariante se cumple en todas las carreras (desviación documentada
    en build.md sobre plan §6.3 «patrón T-C1» para F1/F2)."""
    p19_reset()
    bad_out, bad_owners, deadlocks = [], [], []
    for i in range(F1_ITERS):
        if i:  # reseed ligero entre carreras: la anterior deja el recurso con 1 owner
            psql(f"begin;\ndelete from {sql_other[2]} where {sql_other[3]};\n"
                 f"{sql_other[4]};\ncommit;")
        pair = barrier_pair(sql_other[0], a_uid, sql_other[1], b_uid, i, f"{name.lower()}-i{i}", name)
        if pair is None:  # barrera no armada: check fallido explícito ya emitido
            bad_out.append(f"iter{i}:barrera")
            continue
        out1, out2 = pair
        outs = out1 + out2
        if "40P01" in outs or "deadlock" in outs.lower():
            deadlocks.append(i)
        o1, o2 = outcome(out1), outcome(out2)
        if not ((o1 == "ok" and o2 in ("Not Found", "Not Allowed"))
                or (o2 == "ok" and o1 in ("Not Found", "Not Allowed"))):
            bad_out.append(f"iter{i}:S1={o1} S2={o2}")
        owners = psql(f"select count(*) from {sql_other[2]} where {sql_other[3]} and role = 'owner'")
        if owners != "1":
            bad_owners.append(f"iter{i}={owners}")
    check(f"{name} carreras solapadas ({F1_ITERS}×): exactamente 1 éxito y perdedor "
          "Not Found/Not Allowed", not bad_out, "; ".join(bad_out)[:200])
    check(f"{name} owners finales del recurso = 1 tras cada carrera", not bad_owners,
          "; ".join(bad_owners)[:200])
    check(f"{name} 0×40P01 en las {F1_ITERS} carreras", not deadlocks,
          f"deadlocks en iters {deadlocks}")


def block_f3(sql_add, count_sql, name):
    """F3/F4: dos adds del mismo email (A-12) → 2 éxitos, 1 fila, sin 23505."""
    p19_reset()
    out1, out2, blocked = p19_race(sql_add, a_uid, sql_add, b_uid, True)
    check(f"{name} S2 (segundo add del mismo email) espera el índice único (pg_stat_activity)",
          blocked is True, f"S1={outcome(out1)} S2={outcome(out2)}")
    ok = outcome(out1) == "ok" and outcome(out2) == "ok" and "23505" not in out1 + out2
    check(f"{name} ambos adds → ok, sin 23505 (ON CONFLICT, A-12)", ok,
          f"S1={out1[:120]!r} S2={out2[:120]!r}")
    n = psql(count_sql)
    check(f"{name} 1 fila ACL de C tras los dos adds", n == "1", f"filas={n}")


def block_f5(sql_remove, count_sql, name):
    """F5/F6: remove_home_membership(O1) ∥ remove_*_user (O1 quita a O2) → owners ≥ 1 (A-5)."""
    p19_reset()
    out1, out2, blocked = p19_race("select remove_home_membership(998100, 998101)", b_uid,
                                   sql_remove, a_uid, True)
    check(f"{name} S2 (O1 quita a O2) espera el lock de hogar de la baja", blocked is True,
          f"S1={outcome(out1)} S2={outcome(out2)}")
    ok = (outcome(out1) == "ok" and outcome(out2) in ("Not Found", "Not Allowed")
          and "40P01" not in out1 + out2)
    check(f"{name} baja de O1 → ok y S2 → Not Found/Not Allowed (ACL en cascada) sin 40P01", ok,
          f"S1={out1[:120]!r} S2={out2[:120]!r}")
    owners = psql(count_sql)
    check(f"{name} owners finales del recurso ≥ 1", int(owners) >= 1, f"owners={owners}")


XT_BLOCK = "F1"
if xt_on("F1"):
    block_f1((f"select remove_calendar_user({P19_CAL}, {b_id})",
              f"select remove_calendar_user({P19_CAL}, {a_id})",
              "calendar_user", f"calendar_id = {P19_CAL}",
              f"insert into calendar_user (calendar_id, user_id, role, widget, dashboard, home_id) "
              f"values ({P19_CAL}, {a_id}, 'owner', true, true, 998100), "
              f"({P19_CAL}, {b_id}, 'owner', true, true, 998100)"), "F1")
XT_BLOCK = "F2"
if xt_on("F2"):
    block_f1((f"select remove_task_list_user({P19_LST}, {b_id})",
              f"select remove_task_list_user({P19_LST}, {a_id})",
              "task_list_user", f"task_list_id = {P19_LST}",
              f"insert into task_list_user (task_list_id, user_id, role, widget, dashboard, "
              f"home_id) values ({P19_LST}, {a_id}, 'owner', true, true, 998100), "
              f"({P19_LST}, {b_id}, 'owner', true, true, 998100)"), "F2")
XT_BLOCK = "F3"
if xt_on("F3"):
    block_f3(f"select add_calendar_user({P19_CAL}, '{C_EMAIL}')",
             f"select count(*) from calendar_user where calendar_id = {P19_CAL} and user_id = {c_id}",
             "F3")
XT_BLOCK = "F4"
if xt_on("F4"):
    block_f3(f"select add_task_list_user({P19_LST}, '{C_EMAIL}')",
             f"select count(*) from task_list_user where task_list_id = {P19_LST} and user_id = {c_id}",
             "F4")
XT_BLOCK = "F5"
if xt_on("F5"):
    block_f5(f"select remove_calendar_user({P19_CAL}, {b_id})",
             f"select count(*) from calendar_user where calendar_id = {P19_CAL} and role = 'owner'",
             "F5")
XT_BLOCK = "F6"
if xt_on("F6"):
    block_f5(f"select remove_task_list_user({P19_LST}, {b_id})",
             f"select count(*) from task_list_user where task_list_id = {P19_LST} and role = 'owner'",
             "F6")

# F7: set_home_permissions ∥ promoción del target → 0 filas finales (A4)
XT_BLOCK = "F7"
if xt_on("F7"):
    p19_reset()
    out1, out2, blocked = p19_race(
        "select set_home_permissions(998100, 998103, '[\"home.view\"]'::jsonb)", a_uid,
        "select set_home_membership_role(998100, 998103, 'admin')", b_uid,
        True)
    check("F7 S2 (promoción del target) espera el lock de membresía del set", blocked is True,
          f"S1={outcome(out1)} S2={outcome(out2)}")
    ok = outcome(out1) == "ok" and outcome(out2) == "ok" and "40P01" not in out1 + out2
    check("F7 set y promoción → ambos ok sin 40P01", ok, f"S1={out1[:120]!r} S2={out2[:120]!r}")
    n = psql("select count(*) from membership_permission where home_membership_id = 998103")
    check("F7 target admin al final → 0 filas de snapshot (A4)", n == "0", f"filas={n}")

# F8: promoción primero → set posterior Not Allowed (A4)
XT_BLOCK = "F8"
if xt_on("F8"):
    p19_reset()
    out1 = psql_run(f"begin;\nselect set_config('request.jwt.claim.sub', '{b_uid}', true);\n"
                    "select set_home_membership_role(998100, 998103, 'admin');\ncommit;\n")[1]
    out2 = psql_run(f"begin;\nselect set_config('request.jwt.claim.sub', '{a_uid}', true);\n"
                    "select set_home_permissions(998100, 998103, '[\"home.view\"]'::jsonb);\n"
                    "commit;\n")[1]
    check("F8 promoción primero → ok y set posterior → Not Allowed",
          outcome(out1) == "ok" and outcome(out2) == "Not Allowed",
          f"promote={out1[:120]!r} set={out2[:120]!r}")
    n = psql("select count(*) from membership_permission where home_membership_id = 998103")
    check("F8 0 filas de snapshot tras la promoción y el set rechazado", n == "0", f"filas={n}")

# F9: dos set_home_permissions del mismo target → serializados, estado final = el segundo
XT_BLOCK = "F9"
if xt_on("F9"):
    p19_reset()
    out1, out2, blocked = p19_race(
        "select set_home_permissions(998100, 998103, '[\"home.view\"]'::jsonb)", a_uid,
        "select set_home_permissions(998100, 998103, '[\"calendar.view\"]'::jsonb)", b_uid,
        True)
    check("F9 los dos sets del mismo target serializan (pg_stat_activity)", blocked is True,
          f"S1={outcome(out1)} S2={outcome(out2)}")
    check("F9 estado final = el segundo set ([calendar.view])", m_perms() == "calendar.view",
          f"perms={m_perms()}")
    rows = psql("select count(*) from audit_log where home_id = 998100 "
                "and payload->>'source' = 'set' and payload->>'permission_code' = 'home.view' "
                "and payload->>'after' = 'true'")
    rows2 = psql("select count(*) from audit_log where home_id = 998100 "
                 "and payload->>'source' = 'set' and payload->>'permission_code' = 'home.view' "
                 "and payload->>'after' = 'false'")
    rows3 = psql("select count(*) from audit_log where home_id = 998100 "
                 "and payload->>'source' = 'set' and payload->>'permission_code' = 'calendar.view' "
                 "and payload->>'after' = 'true'")
    check("F9 audit = deltas (grant y revoke de home.view, grant de calendar.view)",
          rows == "1" and rows2 == "1" and rows3 == "1", f"grant/revoke/grant={rows}/{rows2}/{rows3}")

# F10: update_home_member (kind) ∥ set_home_permissions → estado final coherente
XT_BLOCK = "F10"
if xt_on("F10"):
    p19_reset(kind_m="child")
    out1, out2, _ = p19_race(
        "select update_home_member(998110, 'adult', null, null, null)", a_uid,
        "select set_home_permissions(998100, 998103, '[\"home.view\"]'::jsonb)", a_uid)
    ok = outcome(out1) == "ok" and outcome(out2) == "ok" and "40P01" not in out1 + out2
    check("F10 update kind ∥ set_perms: ambos ok sin 40P01", ok,
          f"S1={out1[:120]!r} S2={out2[:120]!r}")
    kind = psql("select kind from home_member where id = 998110")
    check("F10 estado final coherente (kind=adult y snapshot = el set posterior al reset)",
          kind == "adult" and m_perms() == "home.view", f"kind={kind} perms={m_perms()}")

# F11 (R1-02, 4 checks): no-admin con home.members.manage reenvía el kind que leyó mientras el
# admin cambia el kind → Not Allowed (D-011), kind/snapshot coherentes y una sola tanda de audit
XT_BLOCK = "F11"
if xt_on("F11"):
    p19_reset(kind_m="child")
    psql(f"update home_membership set role = 'member' where id = {P19_MID_B}; "
         f"insert into membership_permission (home_membership_id, permission_code) values "
         f"({P19_MID_B}, 'home.members.manage'), ({P19_MID_B}, 'home.view')")
    out0, out1, blocked = p19_race(
        "select update_home_member(998110, 'adult', null, null, null)", a_uid,
        "select update_home_member(998110, 'child', null, null, null)", b_uid, True)
    check("F11 S1 (no-admin con manage, kind leído = child) espera el lock de hogar", blocked is True,
          f"S0={outcome(out0)} S1={outcome(out1)}")
    ok = (outcome(out0) == "ok" and outcome(out1) == "Not Allowed" and "40P01" not in out0 + out1)
    check("F11 S0 (admin, child→adult) → ok y S1 → Not Allowed sin 40P01 (D-011, R1-02)", ok,
          f"S0={out0[:120]!r} S1={out1[:120]!r}")
    kind = psql("select kind from home_member where id = 998110")
    check("F11 finales: kind = adult y snapshot de M = defaults de adult",
          kind == "adult" and m_perms() == kind_defaults(kind) and m_perms() != "",
          f"kind={kind} perms={m_perms()}")
    n_all = kind_change()
    n_ok = kind_change(where="and payload->>'kind_from' = 'child' "
                             "and payload->>'kind_to' = 'adult'")
    n_child = kind_change(where="and payload->>'kind_to' = 'child'")
    check("F11 exactamente una tanda kind_change (la de S0; nada del intento de S1)",
          int(n_all) > 0 and n_all == n_ok and n_child == "0",
          f"tandas={n_all} child→adult={n_ok} a_child={n_child}")

# F12 (R1-02, 8 checks): (a) kinds distintos → encadenado, el segundo decide; (b) mismo kind →
# exactamente un reset; (c) rama 4a: baja de M en paralelo → 200 sin reset ni audit
XT_BLOCK = "F12"
if xt_on("F12"):
    p19_reset(kind_m="adult")
    out1, out2, blocked = p19_race(
        "select update_home_member(998110, 'child', null, null, null)", a_uid,
        "select update_home_member(998110, 'relative', null, null, null)", a_uid,
        True, hold=2)
    check("F12(a) ambos 200 sin 40P01 (2 sesiones del admin, solape: S2 esperó el lock de S1)",
          blocked is True and outcome(out1) == "ok" and outcome(out2) == "ok"
          and "40P01" not in out1 + out2,
          f"S1={out1[:120]!r} S2={out2[:120]!r}")
    kind = psql("select kind from home_member where id = 998110")
    check("F12(a) kind final = el del segundo (relative)", kind == "relative", f"kind={kind}")
    check("F12(a) snapshot final = defaults de relative",
          m_perms() == kind_defaults(kind) and m_perms() != "", f"perms={m_perms()}")
    n1 = kind_change(where="and payload->>'kind_from' = 'adult' and payload->>'kind_to' = 'child'")
    n2 = kind_change(where="and payload->>'kind_from' = 'child' and payload->>'kind_to' = 'relative'")
    check("F12(a) audit encadenado (kind_from del segundo = kind_to del primero)",
          int(n1) > 0 and int(n2) > 0, f"adult→child={n1} child→relative={n2}")

    p19_reset(kind_m="adult")
    out1, out2, blocked = p19_race(
        "select update_home_member(998110, 'child', null, null, null)", a_uid,
        "select update_home_member(998110, 'child', null, null, null)", a_uid,
        True, hold=2)
    n_all = kind_change()
    n_ok = kind_change(where="and payload->>'kind_from' = 'adult' and payload->>'kind_to' = 'child'")
    check("F12(b) ambos 200 sin 40P01 y exactamente un reset (una tanda kind_change; con solape)",
          blocked is True and outcome(out1) == "ok" and outcome(out2) == "ok" and "40P01" not in out1 + out2
          and int(n_all) > 0 and n_all == n_ok,
          f"S1={out1[:120]!r} S2={out2[:120]!r} tandas={n_all} adult→child={n_ok}")
    kind = psql("select kind from home_member where id = 998110")
    check("F12(b) snapshot final = defaults de child",
          kind == "child" and m_perms() == kind_defaults(kind) and m_perms() != "",
          f"kind={kind} perms={m_perms()}")

    p19_reset(kind_m="adult")
    n_pre = kind_change()
    out0, out1, blocked = p19_race(
        "select remove_home_membership(998100, 998103)", a_uid,
        "select update_home_member(998110, 'child', null, null, null)", a_uid, True)
    body = out_json(out1)
    check("F12(c) S1 espera el lock de hogar y responde ok con kind = child (rama 4a)",
          blocked is True and outcome(out0) == "ok" and outcome(out1) == "ok"
          and isinstance(body, dict) and body.get("kind") == "child",
          f"blocked={blocked} S0={outcome(out0)} S1={outcome(out1)} body={str(body)[:120]}")
    n_mem = psql("select count(*) from home_membership where id = 998103")
    n_perm = psql("select count(*) from membership_permission where home_membership_id = 998103")
    check("F12(c) sin membresía, 0 filas de membership_permission y 0 audit nuevo para M",
          n_mem == "0" and n_perm == "0" and kind_change() == n_pre,
          f"membresias={n_mem} perms={n_perm} audit {n_pre}→{kind_change()}")

# X1–X5: cross-tenant de las rutas 1.9 — admin de B sobre hogar A y member de A sin permisos
# (C ya es miembro de home(A) desde K20: alta idempotente, on conflict no cambia su snapshot)
XT_BLOCK = "X0"
mid_x = int(psql(f"with x as (insert into home_membership (home_id, app_user_id, role) "
                 f"values ({home_a}, {c_id}, 'member') "
                 f"on conflict (home_id, app_user_id) do update set role = 'member' returning id) "
                 f"select id from x"))
for cid, sub, sqlcall, want, name in (
        ("X1", b_uid, f"select set_home_permissions({home_a}, {mid_x}, '[\"home.view\"]'::jsonb)",
         "Not Found", "X1 admin de B → set_home_permissions sobre hogar A → Not Found"),
        ("X2", b_uid, f"select get_home_permissions({home_a})", "Not Found",
         "X2 admin de B → get_home_permissions sobre hogar A → Not Found"),
        ("X3", b_uid, f"select get_home_audit({home_a}, null, null)", "Not Found",
         "X3 admin de B → get_home_audit sobre hogar A → Not Found"),
        ("X4", c_uid, f"select set_home_permissions({home_a}, {mid_x}, '[\"home.view\"]'::jsonb)",
         "Not Allowed", "X4 member de A sin manage → set_home_permissions → Not Allowed"),
        ("X5", c_uid, f"select get_home_audit({home_a}, null, null)", "Not Allowed",
         "X5 member de A no admin → get_home_audit → Not Allowed")):
    XT_BLOCK = cid
    if xt_on(cid):
        out = psql_run(f"begin;\nselect set_config('request.jwt.claim.sub', '{sub}', true);\n"
                       f"{sqlcall};\ncommit;\n")[1]
        check(name, outcome(out) == want and "40P01" not in out, f"out={out[:160]!r}")
XT_BLOCK = "BASE"

# T-DL-A12 (R1-03/R1-02, 16 checks): 15 pares con orden invertido (A12_ITERS por par; el builder
# usa 3, el verifier 20) y pg_sleep(0.3) intra-transacción. Criterio: 0×40P01 y outcomes solo ok /
# Not Found / Not Allowed. El check global cierra con los invariantes finales (owners ≥ 1, 0 filas
# de admin, snapshot de M = defaults de su kind final).
XT_BLOCK = "TDL_A12"
if xt_on("TDL_A12"):
    A12_PAIRS = [
        ("remove_cal ∥ remove_cal",
         f"select remove_calendar_user({P19_CAL}, {b_id})", f"select remove_calendar_user({P19_CAL}, {a_id})"),
        ("remove_tl ∥ remove_tl",
         f"select remove_task_list_user({P19_LST}, {b_id})", f"select remove_task_list_user({P19_LST}, {a_id})"),
        ("add_cal ∥ add_cal",
         f"select add_calendar_user({P19_CAL}, '{C_EMAIL}')", f"select add_calendar_user({P19_CAL}, '{C_EMAIL}')"),
        ("add_tl ∥ add_tl",
         f"select add_task_list_user({P19_LST}, '{C_EMAIL}')", f"select add_task_list_user({P19_LST}, '{C_EMAIL}')"),
        ("remove_cal ∥ remove_home_membership",
         f"select remove_calendar_user({P19_CAL}, {b_id})", "select remove_home_membership(998100, 998101)"),
        ("remove_tl ∥ remove_home_membership",
         f"select remove_task_list_user({P19_LST}, {b_id})", "select remove_home_membership(998100, 998101)"),
        ("remove_cal ∥ add_cal",
         f"select remove_calendar_user({P19_CAL}, {b_id})", f"select add_calendar_user({P19_CAL}, '{C_EMAIL}')"),
        ("delete_calendar ∥ remove_cal",
         "select delete_calendar(998120)", f"select remove_calendar_user({P19_CAL}, {a_id})"),
        ("delete_task_list ∥ remove_tl",
         "select delete_task_list(998121)", f"select remove_task_list_user({P19_LST}, {a_id})"),
        ("set_perms ∥ set_home_membership_role",
         "select set_home_permissions(998100, 998103, '[\"home.view\"]'::jsonb)",
         "select set_home_membership_role(998100, 998103, 'admin')"),
        ("set_perms ∥ set_perms",
         "select set_home_permissions(998100, 998103, '[\"home.view\"]'::jsonb)",
         "select set_home_permissions(998100, 998103, '[\"calendar.view\"]'::jsonb)"),
        ("set_perms ∥ remove_home_membership",
         "select set_home_permissions(998100, 998103, '[\"home.view\"]'::jsonb)",
         "select remove_home_membership(998100, 998103)"),
        ("update_home_member(kind) ∥ set_perms",
         "select update_home_member(998110, 'adult', null, null, null)",
         "select set_home_permissions(998100, 998103, '[\"home.view\"]'::jsonb)"),
        ("set_perms ∥ update_calendar",
         "select set_home_permissions(998100, 998103, '[\"home.view\"]'::jsonb)",
         "select update_calendar(998120, 'XT-P19-C', '#111111', true, true)"),
        ("update_home_member(kind=a) ∥ update_home_member(kind=b)",
         "select update_home_member(998110, 'child', null, null, null)",
         "select update_home_member(998110, 'relative', null, null, null)"),
    ]
    a12_deadlocks = 0
    a12_bad = 0
    for pname, sqla, sqlb in A12_PAIRS:
        pair_bad = 0
        for i in range(A12_ITERS):
            p19_reset()
            sa = (f"begin;\nselect set_config('request.jwt.claim.sub', '{a_uid}', true);\n"
                  f"select pg_sleep(0.3);\n{sqla};\ncommit;\n")
            sb = (f"begin;\nselect set_config('request.jwt.claim.sub', '{b_uid}', true);\n"
                  f"select pg_sleep(0.3);\n{sqlb};\ncommit;\n")
            if i % 2 == 0:  # orden invertido: par → A primero; impar → B primero
                pa = psql_async(sa); time.sleep(0.1); pb = psql_async(sb)
            else:
                pb = psql_async(sb); time.sleep(0.1); pa = psql_async(sa)
            outa, _ = pa.communicate(timeout=120)
            outb, _ = pb.communicate(timeout=120)
            outs = outa + outb
            dl = "40P01" in outs or "deadlock" in outs.lower()
            bad = dl or any(outcome(o) not in ("ok", "Not Found", "Not Allowed")
                            for o in (outa, outb))
            if dl:
                a12_deadlocks += 1
            if bad:
                pair_bad += 1
                a12_bad += 1
                print(f"  TDL-A12 {pname} iter {i}: A={outa[:120]!r} B={outb[:120]!r}")
        check(f"TDL-A12 {pname}: {A12_ITERS} iteraciones, 0×40P01, "
              "outcomes ok/Not Found(/Not Allowed)", pair_bad == 0,
              f"{pair_bad} iteraciones fuera de spec")
    kind = psql("select kind from home_member where id = 998110")
    owners = psql(f"select count(*) from calendar_user where calendar_id = {P19_CAL} "
                  "and role = 'owner'")
    admin_rows = psql("select count(*) from membership_permission mp "
                      "join home_membership hm on hm.id = mp.home_membership_id "
                      "where hm.role = 'admin'")
    check("TDL-A12 global: 0×40P01 y invariantes finales (owners ≥ 1, 0 filas de admin, "
          "snapshot de M = defaults de su kind final)",
          a12_deadlocks == 0 and a12_bad == 0 and int(owners) >= 1 and admin_rows == "0"
          and m_perms() == kind_defaults(kind) and m_perms() != "",
          f"deadlocks={a12_deadlocks} bad={a12_bad} owners={owners} admin_rows={admin_rows} "
          f"kind={kind} perms={m_perms()}")
XT_BLOCK = "BASE"

# T21: limpieza del bloque (replica solo para borrado) y query de residuos anotada: tras esta
# limpieza no quedan filas 9981xx; clean_xt() de más abajo verifica además 0 filas XT-% y 0
# membresías/hogares de xt, y aborta el script si queda algún residuo.
psql(P19_Q)

# ── 1.15 (plan §Pruebas): invitaciones — INV1–INV10, INV_RACE (INV11–INV24) e INV25 ──
# Fixture 9982xx (inv_reset): H1 998200 'XT-INV-H1' (A admin 998220; M 998210 adult sin vincular)
# y H2 998201 'XT-INV-H2' (B admin 998221, C member 998223; M2 998211). Variante b_in_h1: B
# member de H1 (998222) para INV22. Persons 1:1 (I5). Borrado con replica SOLO para limpiar.

INV_Q = """
set session_replication_role = replica;
begin;
delete from home_invitation where home_id in (998200, 998201);
delete from audit_log where home_id in (998200, 998201);
delete from membership_permission where home_membership_id in (
    select id from home_membership where home_id in (998200, 998201));
delete from home_membership where home_id in (998200, 998201);
delete from person where home_id in (998200, 998201);
delete from home_member where home_id in (998200, 998201);
delete from home where id in (998200, 998201);
commit;
set session_replication_role = default;
"""


def inv_reset(b_in_h1=False):
    extra = f", (998222, 998200, {b_id}, 'member')" if b_in_h1 else ""
    seed_b = "select fn_seed_kind_permissions(998222, 'guest');" if b_in_h1 else ""
    psql(INV_Q + f"""
begin;
insert into home (id, name, status, is_personal, created_by) values
    (998200, 'XT-INV-H1', 'active', false, {a_id}), (998201, 'XT-INV-H2', 'active', false, {b_id});
insert into home_membership (id, home_id, app_user_id, role) values
    (998220, 998200, {a_id}, 'admin'), (998221, 998201, {b_id}, 'admin'),
    (998223, 998201, {c_id}, 'member'){extra};
insert into home_member (id, home_id, kind, name, color, created_by) values
    (998210, 998200, 'adult', 'XT-INV-M', '#123456', {a_id}),
    (998211, 998201, 'adult', 'XT-INV-M2', '#654321', {b_id});
insert into person (user_id, home_id, home_member_id, name, color) values
    ({a_id}, 998200, 998210, 'XT-INV-M', '#123456'), ({b_id}, 998201, 998211, 'XT-INV-M2', '#654321');
commit;
select fn_seed_kind_permissions(998223, 'guest');
{seed_b}
""")


def inv_code(home=998200, kind="'guest'", member="null", sub=None, email=None):
    """Crea una invitación por psql impersonando al admin (A en H1, B en H2) → (id, código).
    El email de la invitación (0026) es el de quien la acepta: B por defecto, C_EMAIL en las
    carreras donde acepta C. El código solo vive en memoria del script."""
    email = email or B_EMAIL
    out = psql(f"begin;\nselect set_config('request.jwt.claim.sub', '{sub or a_uid}', true);\n"
               f"select create_home_invitation({home}, {kind}, {member}, '{email}');\ncommit;")
    body = out_json(out)
    if not isinstance(body, dict) or "code" not in body:
        sys.exit("inv_code: create_home_invitation no devolvió código (salida omitida)")
    return body["id"], body["code"]


def inv_outcome(out):
    if not out.strip():  # carrera abortada (barrera no armada): fallo, no ok
        return "aborted"
    if "40P01" in out or "deadlock" in out.lower():
        return "deadlock"
    if "ERROR" not in out:
        return "ok"
    for msg in ("Not Found", "Not Allowed", "Already member", "Invalid member"):
        if msg in out:
            return msg
    return "otro"


def inv_pair(sql_a, sub_a, sql_b, sub_b, i):
    """Dos sesiones psql que despiertan a la vez (barrera advisory de barrier_pair); orden de
    lanzamiento alterno por iteración. → (out_a, out_b); ("", "") si la barrera no se armó
    (check fallido explícito ya emitido)."""
    pair = barrier_pair(sql_a, sub_a, sql_b, sub_b, i, f"inv-i{i}", "INV carrera")
    return pair if pair is not None else ("", "")


def pg_code(res):
    """SQLSTATE del cuerpo de error de PostgREST (o None)."""
    body = parse(res[1])
    return body.get("code") if isinstance(body, dict) else None


def accept_sql(code):
    return f"select accept_home_invitation('{code}')"


XT_BLOCK = "INV"
if xt_on("INV"):
    inv_reset()
    inv1, k1 = inv_code()
    expect_err("INV1 B create_home_invitation(H1) por RPC directa → Not Found",
               rpc_direct("create_home_invitation", {"p_home_id": 998200, "p_kind": "guest",
                                                     "p_member_id": None,
                                                     "p_email": "xt-nuevo@homita.example"}, b_tok), "Not Found")
    expect_err("INV2 B get_home_invitations(H1) → Not Found",
               rpc_direct("get_home_invitations", {"p_home_id": 998200}, b_tok), "Not Found")
    expect_err("INV3 B revoke_home_invitation(H1, inv_H1) → Not Found",
               rpc_direct("revoke_home_invitation", {"p_home_id": 998200, "p_id": inv1}, b_tok),
               "Not Found")
    res = rpc_direct("revoke_home_invitation", {"p_home_id": 998201, "p_id": inv1}, b_tok)
    st = psql(f"select status from home_invitation where id = {inv1}")
    check("INV4 B revoke_home_invitation(H2, inv_H1) → Not Found y la invitación sigue pending",
          parse(res[1]).get("message") == "Not Found" and st == "pending", f"{res!r} status={st}")
    r5 = rpc_direct("create_home_invitation", {"p_home_id": 998200, "p_kind": None,
                                               "p_member_id": 998211,
                                               "p_email": "xt-nuevo@homita.example"}, a_tok)
    expect_err("INV5 A crea en H1 con member_id de H2 → Invalid member", r5, "Invalid member")
    r6 = rpc_direct("create_home_invitation", {"p_home_id": 998200, "p_kind": None,
                                               "p_member_id": 998299,
                                               "p_email": "xt-nuevo@homita.example"}, a_tok)
    check("INV6 A crea con member_id inexistente → el mismo error que INV5 (sin oráculo de ids)",
          r6 == r5 and parse(r6[1]).get("message") == "Invalid member", f"{r6!r} vs {r5!r}")
    r7 = request(URL, "POST", "/rest/v1/rpc/accept_home_invitation", {"p_code": k1}, None, apikey=ANON)
    # 'permission denied' (sin EXECUTE) y no el 'Not Allowed' del cuerpo (fn_my_user_id() null):
    # con EXECUTE concedido a anon el SQLSTATE sería el mismo 42501 (mutante M4)
    m7 = parse(r7[1]).get("message", "") if isinstance(parse(r7[1]), dict) else ""
    check("INV7 anon rpc/accept_home_invitation → sin EXECUTE (401/403, 42501 permission denied)",
          r7[0] in (401, 403) and pg_code(r7) == "42501" and m7.startswith("permission denied"),
          f"status={r7[0]} code={pg_code(r7)} message={m7[:60]!r}")
    r8 = request(URL, "GET", "/rest/v1/home_invitation?select=id,code_hash", None, b_tok, apikey=ANON)
    check("INV8 authenticated GET /rest/v1/home_invitation → denegado (42501)",
          r8[0] in (401, 403) and pg_code(r8) == "42501", f"status={r8[0]} code={pg_code(r8)}")
    r9 = request(URL, "POST", "/rest/v1/home_invitation",
                 {"home_id": 998200, "kind": "guest", "code_hash": "0" * 64,
                  "expires_at": "2099-01-01 00:00:00"}, b_tok, apikey=ANON)
    n9 = psql("select count(*) from home_invitation where home_id = 998200")
    check("INV9 authenticated POST /rest/v1/home_invitation → denegado (42501) y sin filas nuevas",
          r9[0] in (401, 403) and pg_code(r9) == "42501" and n9 == "1",
          f"status={r9[0]} code={pg_code(r9)} filas={n9}")
    r10 = request(URL, "POST", "/rest/v1/rpc/accept_home_invitation", {"p_code": k1}, b_tok,
                  apikey=ANON, home=998201)
    mb = psql(f"select count(*) from home_membership where home_id = 998200 and app_user_id = {b_id}")
    check("INV10 B acepta el código de H1 por RPC directa con X-Home-Id de H2 → ok y membresía en H1",
          r10[0] == 200 and parse(r10[1]).get("home_id") == 998200 and mb == "1",
          f"status={r10[0]} membresias={mb}")

XT_BLOCK = "INV_RACE"
if xt_on("INV_RACE"):
    # INV11–INV13: B ∥ C con el mismo código. Desde 0026 el código va ligado al email de C: C
    # siempre gana; B recibe Not Found (si C ya consumió) o Not Allowed (email distinto, sin consumir).
    bad, bad_state, dl = [], [], []
    for i in range(INV_ITERS):
        inv_reset()
        iid, code = inv_code(email=C_EMAIL)
        ob, oc = inv_pair(accept_sql(code), b_uid, accept_sql(code), c_uid, i)
        if "40P01" in ob + oc or "deadlock" in (ob + oc).lower():
            dl.append(i)
        o = [inv_outcome(ob), inv_outcome(oc)]
        if o[1] != "ok" or o[0] not in ("Not Found", "Not Allowed"):
            bad.append(f"iter{i}:{o}")
        winner = c_id
        st = psql(f"select (select count(*) from home_membership where home_id = 998200 "
                  f"and app_user_id in ({b_id}, {c_id})) || '|' || "
                  f"(select accepted_by from home_invitation where id = {iid})")
        if st != f"1|{winner}":
            bad_state.append(f"iter{i}:{st}")
    check(f"INV11 mismo código B ∥ C ({INV_ITERS}×): C (email de la invitación) ok + B Not Found/Not Allowed", not bad,
          "; ".join(bad)[:200])
    check("INV12 una sola membresía nueva y accepted_by = ganador", not bad_state,
          "; ".join(bad_state)[:200])
    check("INV13 0×40P01 (mismo código)", not dl, f"deadlocks en iters {dl}")
    # INV14–INV16: B con dos códigos distintos del mismo hogar
    bad, bad_mem, bad_inv = [], [], []
    for i in range(INV_ITERS):
        inv_reset()
        ia, ka = inv_code()
        ib, kb = inv_code()
        oa, ob = inv_pair(accept_sql(ka), b_uid, accept_sql(kb), b_uid, i)
        o = sorted([inv_outcome(oa), inv_outcome(ob)])
        if o != ["Already member", "ok"]:
            bad.append(f"iter{i}:{o}")
        n = psql(f"select count(*) from home_membership where home_id = 998200 and app_user_id = {b_id}")
        if n != "1":
            bad_mem.append(f"iter{i}:{n}")
        st = psql(f"select string_agg(status, ',' order by status) from home_invitation "
                  f"where id in ({ia}, {ib})")
        if st != "accepted,pending":
            bad_inv.append(f"iter{i}:{st}")
    check(f"INV14 dos códigos del mismo usuario ({INV_ITERS}×): 1 ok + 1 Already member, sin 40P01",
          not bad, "; ".join(bad)[:200])
    check("INV15 el usuario queda con 1 sola membresía en H1", not bad_mem, "; ".join(bad_mem)[:200])
    check("INV16 la segunda invitación sigue pending (Already member no consume)", not bad_inv,
          "; ".join(bad_inv)[:200])
    # INV17–INV18: accept con member_id M ∥ baja de M (update_home_member status inactive)
    bad, dl = [], []
    for i in range(INV_ITERS):
        inv_reset()
        _, code = inv_code(kind="null", member="998210", email=C_EMAIL)
        oc, oa = inv_pair(accept_sql(code), c_uid,
                          "select update_home_member(998210, null, null, null, 'inactive')", a_uid, i)
        if "40P01" in oc + oa or "deadlock" in (oc + oa).lower():
            dl.append(i)
        o = (inv_outcome(oc), inv_outcome(oa))
        st = psql("select coalesce(app_user_id::text, 'null') || '|' || status from home_member "
                  "where id = 998210")
        if not ((o == ("ok", "ok") and st == f"{c_id}|inactive")
                or (o == ("Invalid member", "ok") and st == "null|inactive")):
            bad.append(f"iter{i}:{o} {st}")
    check(f"INV17 accept con miembro ∥ baja del miembro ({INV_ITERS}×): (ok, ok) vinculado e "
          "inactivo o (Invalid member, ok) sin vincular", not bad, "; ".join(bad)[:200])
    check("INV18 0×40P01 (accept con miembro ∥ update_home_member)", not dl, f"deadlocks en iters {dl}")
    # INV19–INV21: accept ∥ revoke de la misma invitación
    bad, bad_state, dl = [], [], []
    for i in range(INV_ITERS):
        inv_reset()
        iid, code = inv_code(email=C_EMAIL)
        oc, oa = inv_pair(accept_sql(code), c_uid, f"select revoke_home_invitation(998200, {iid})",
                          a_uid, i)
        if "40P01" in oc + oa or "deadlock" in (oc + oa).lower():
            dl.append(i)
        o = sorted([inv_outcome(oc), inv_outcome(oa)])
        if o != ["Not Found", "ok"]:
            bad.append(f"iter{i}:{o}")
        st = psql(f"select (select status from home_invitation where id = {iid}) || '|' || "
                  f"(select count(*) from home_membership where home_id = 998200 and app_user_id = {c_id})")
        if st not in ("accepted|1", "revoked|0"):
            bad_state.append(f"iter{i}:{st}")
    check(f"INV19 accept ∥ revoke ({INV_ITERS}×): exactamente una ok", not bad, "; ".join(bad)[:200])
    check("INV20 status accepted ⇔ hay membresía (revoked ⇔ sin membresía)", not bad_state,
          "; ".join(bad_state)[:200])
    check("INV21 0×40P01 (accept ∥ revoke)", not dl, f"deadlocks en iters {dl}")
    # INV22: accept en H1 ∥ remove_home_membership de otro miembro de H1 (A expulsa a B)
    bad = []
    for i in range(INV_ITERS):
        inv_reset(b_in_h1=True)
        _, code = inv_code(email=C_EMAIL)
        oc, oa = inv_pair(accept_sql(code), c_uid, "select remove_home_membership(998200, 998222)",
                          a_uid, i)
        if (inv_outcome(oc), inv_outcome(oa)) != ("ok", "ok"):
            bad.append(f"iter{i}:{inv_outcome(oc)}/{inv_outcome(oa)}")
    check(f"INV22 accept ∥ remove_home_membership de otro miembro ({INV_ITERS}×): ok/ok, 0×40P01",
          not bad, "; ".join(bad)[:200])
    # INV23: C acepta en H1 ∥ C sale de H2 (remove_home_membership toma el lock de app_user de C)
    bad = []
    for i in range(INV_ITERS):
        inv_reset()
        _, code = inv_code(email=C_EMAIL)
        oc, oc2 = inv_pair(accept_sql(code), c_uid, "select remove_home_membership(998201, 998223)",
                           c_uid, i)
        st = psql(f"select (select count(*) from home_membership where home_id = 998200 "
                  f"and app_user_id = {c_id}) || '|' || (select count(*) from home_membership "
                  f"where id = 998223)")
        if (inv_outcome(oc), inv_outcome(oc2)) != ("ok", "ok") or st != "1|0":
            bad.append(f"iter{i}:{inv_outcome(oc)}/{inv_outcome(oc2)} {st}")
    check(f"INV23 C acepta en H1 ∥ C sale de H2 ({INV_ITERS}×): ok/ok, 0×40P01", not bad,
          "; ".join(bad)[:200])
    # INV24: S1 acepta y retiene la transacción; S2 (mismo código) espera el lock de hogar → Not Found
    inv_reset()
    _, code = inv_code(email=C_EMAIL)
    out1, out2, blocked = p19_race(accept_sql(code), c_uid, accept_sql(code), b_uid,
                                   True)
    check("INV24 S2 espera el lock de hogar (pg_stat_activity) y tras el commit de S1 → Not Found",
          blocked is True and inv_outcome(out1) == "ok" and inv_outcome(out2) == "Not Found",
          f"blocked={blocked} S1={inv_outcome(out1)} S2={inv_outcome(out2)}")

XT_BLOCK = "INV"
if xt_on("INV") or xt_on("INV_RACE"):
    psql(INV_Q)
if xt_on("INV"):
    left = psql("select (select count(*) from home where id between 998200 and 998299) + "
                "(select count(*) from home_member where id between 998200 and 998299) + "
                "(select count(*) from home_membership where id between 998200 and 998299) + "
                "(select count(*) from home_invitation where home_id between 998200 and 998299) + "
                "(select count(*) from home_invitation i join home h on h.id = i.home_id "
                f"where h.created_by in ({a_id}, {b_id}, {c_id}))")
    check("INV25 0 filas residuales 9982xx y 0 home_invitation en hogares de xt", left == "0",
          f"residuos={left}")
XT_BLOCK = "BASE"

# ── FB (change control-ios-feedback): POST /feedback y RLS de public.feedback ──
XT_BLOCK = "FB"
a_uid = psql(f"select auth_uid from app_user where email = '{A_EMAIL}'")
fb_body = {"seccion": "Hogar", "subseccion": "miembros: ver", "tipo": "bug", "texto": "XT-feedback"}
r = edge("POST", "/feedback", fb_body, a_tok)
check("FB1 A envía feedback por la Edge → 201", r[0] == 201, f"obtenido {r!r}")
r = request(URL, "POST", "/rest/v1/feedback",
            {"user_id": a_uid, "seccion": "Hogar", "tipo": "bug", "texto": "XT-feedback-suplantado"},
            b_tok, apikey=ANON)
n = psql("select count(*) from feedback where texto = 'XT-feedback-suplantado'")
check("FB2 B no puede insertar feedback con el user_id de A (RLS) → rechazado y 0 filas",
      r[0] in (401, 403) and n == "0", f"obtenido {r!r} filas={n}")
r = request(URL, "GET", "/rest/v1/feedback?select=id", None, b_tok, apikey=ANON)
check("FB3 B no puede leer feedback (sin política SELECT) → lista vacía", r[0] == 200 and parse(r[1]) == [],
      f"obtenido {r!r}")
r = edge("POST", "/feedback", dict(fb_body, texto="XT-feedback-b", user_id=a_uid), b_tok)
n = psql("select count(*) from feedback where texto = 'XT-feedback-b' "
         f"and user_id = '{a_uid}'")
check("FB4 B con user_id de A en el body → 201 pero la fila nunca es de A", r[0] == 201 and n == "0",
      f"obtenido {r!r} filas_de_A={n}")
XT_BLOCK = "BASE"

# ── XM (0043, menus-perfil-hogar): /meal/* y tablas meal_* — B no lee ni escribe el perfil de A ──
# A rellena la ficha de su propio miembro en home(A). B (que ya no es miembro de home(A)) recibe 404 con la
# cabecera de A, opera solo en su propio hogar sin cabecera (sin ver nada de A) y por RPC directa y PostgREST
# no lee ni escribe meal_* de A; el estado de A no cambia.
XT_BLOCK = "XM"
a_hm = psql(f"select id from home_member where home_id = {home_a} and app_user_id = {a_id} limit 1")
xm1 = edge("PATCH", "/meal/profile/member",
           {"home_member_id": int(a_hm or 0), "diet": "vegetarian",
            "allergies_answered": True, "allergies": [{"allergen": "gluten", "severity": "no_traces"}]}, a_tok)
check("XM1 A edita la ficha de su miembro por la Edge → 200", xm1[0] == 200, f"obtenido {xm1!r}")
xm2 = edge("GET", "/meal/profile", None, a_tok)
xm2_body = parse(xm2[1]) if xm2[0] == 200 else {}
check("XM2 A GET /meal/profile → su hogar con la ficha guardada",
      isinstance(xm2_body, dict) and xm2_body.get("home_id") == home_a
      and any(m.get("home_member_id") == int(a_hm or 0) and m.get("diet") == "vegetarian"
              for m in xm2_body.get("members", [])), repr(xm2)[:200])
xm3 = edge("GET", "/meal/profile", None, b_tok)
xm3_body = parse(xm3[1]) if xm3[0] == 200 else {}
check("XM3 B GET /meal/profile sin cabecera → solo su hogar, sin fichas de A",
      isinstance(xm3_body, dict) and xm3_body.get("home_id") == home_b and xm3_body.get("members") == [],
      repr(xm3)[:200])
expect("XM4 B GET /meal/profile con X-Home-Id de A → 404",
       edge("GET", "/meal/profile", None, b_tok, home=home_a), HOME_NOT_FOUND)
expect("XM5 B PATCH /meal/profile con X-Home-Id de A → 404",
       edge("PATCH", "/meal/profile", {"shopping_day": 1}, b_tok, home=home_a), HOME_NOT_FOUND)
expect("XM6 B PATCH /meal/profile/member con un miembro de A → 404",
       edge("PATCH", "/meal/profile/member", {"home_member_id": int(a_hm or 0), "diet": "vegan"}, b_tok),
       HOME_NOT_FOUND)
expect("XM7 B PUT /meal/schedule con un miembro de A → 404",
       edge("PUT", "/meal/schedule",
            {"entries": [{"home_member_id": int(a_hm or 0), "weekday": 1, "slot": "lunch", "status": "out"}]}, b_tok),
       HOME_NOT_FOUND)
expect("XM8 B PUT /meal/slots con X-Home-Id de A → 404",
       edge("PUT", "/meal/slots", {"slots": [{"slot": "lunch", "time": "10:00"}]}, b_tok, home=home_a), HOME_NOT_FOUND)
expect_err("XM9 B rpc get_meal_profile con X-Home-Id de A → Not Found",
           request(URL, "POST", "/rest/v1/rpc/get_meal_profile", {}, b_tok, apikey=ANON, home=home_a), "Not Found")
expect_err("XM10 B rpc update_meal_profile_member(miembro de A) → Not Found",
           rpc_direct("update_meal_profile_member", {"p_member_id": int(a_hm or 0), "p_data": {"diet": "vegan"}}, b_tok),
           "Not Found")
xm11 = [request(URL, "GET", f"/rest/v1/{t}?select=*&home_id=eq.{home_a}", None, b_tok, apikey=ANON)
        for t in ("meal_profile", "meal_profile_member", "meal_schedule", "meal_slot_setting")]
check("XM11 B SELECT directo de meal_* de A (PostgREST) → 200 y lista vacía",
      all(r[0] == 200 and parse(r[1]) == [] for r in xm11), repr(xm11)[:300])
xm12 = request(URL, "POST", "/rest/v1/meal_profile", {"home_id": home_a}, b_tok, apikey=ANON)
check("XM12 B INSERT directo en meal_profile → rechazado (sin privilegio de escritura)",
      xm12[0] in (401, 403), f"obtenido {xm12!r}")
xm14 = edge("PATCH", "/meal/profile", {"countries": ["AR", "ES"]}, a_tok)
xm14_get = edge("GET", "/meal/profile", None, a_tok)
check("XM14 A guarda countries por la Edge (0046) → 200 y el GET los devuelve",
      xm14[0] == 200 and xm14_get[0] == 200
      and (parse(xm14_get[1]) or {}).get("profile", {}).get("countries") == ["AR", "ES"], repr((xm14, xm14_get))[:300])
expect("XM15 B PATCH /meal/profile {countries} con X-Home-Id de A → 404",
       edge("PATCH", "/meal/profile", {"countries": ["US"]}, b_tok, home=home_a), HOME_NOT_FOUND)
state = psql(f"select (select diet from meal_profile_member where home_member_id = {int(a_hm or 0)}) || ' ' || "
             f"(select to_char(time, 'HH24:MI') from meal_slot_setting where home_id = {home_a} and slot = 'lunch') || ' ' || "
             f"(select count(*) from meal_schedule where home_id = {home_a}) || ' ' || "
             f"(select shopping_day from meal_profile where home_id = {home_a}) || ' ' || "
             f"(select array_to_string(countries, ',') from meal_profile where home_id = {home_a})")
check("XM13 el perfil de A sigue intacto tras los intentos de B (vegetarian 14:00, sin horario, sábado, AR,ES)",
      state == "vegetarian 14:00 0 6 AR,ES", f"psql: {state!r}")
XT_BLOCK = "BASE"

# ── XR (0044, menus-semana): recetas, catálogo y menú semanal — B no lee ni escribe lo de A ──
# A crea un alimento propio, una receta con ese alimento y un plan con una casilla (semana del lunes
# 2026-11-23). B (sin membresía en home(A)) recibe 404 en todas las rutas con la cabecera de A y por id
# de A sin cabecera (Not Found de la RPC), no ve nada de A en sus propias lecturas, no escribe ni usa el
# catálogo común como propio, y el estado de A no cambia. PostgREST directo: solo lectura bajo RLS.
XT_BLOCK = "XR"
XR_WEEK = "2026-11-23"
xr1 = edge("POST", "/food/create", {"name": "XT-Alimento", "section": "otros", "allergens": ["gluten"]}, a_tok)
xr_food = (parse(xr1[1]) or {}).get("id") if xr1[0] == 201 else None
check("XR1 A crea un alimento propio por la Edge → 201 con id", xr1[0] == 201 and isinstance(xr_food, int), repr(xr1)[:200])
xr2 = edge("POST", "/recipe/create",
           {"name": "XT-Receta", "servings": 2, "minutes": 20, "slots": ["lunch"],
            "ingredients": [{"food_id": xr_food, "label": "XT-Alimento", "quantity": 100, "unit": "g"}]}, a_tok)
xr_recipe = (parse(xr2[1]) or {}).get("id") if xr2[0] == 201 else None
check("XR2 A crea una receta con ese alimento → 201 con id", xr2[0] == 201 and isinstance(xr_recipe, int), repr(xr2)[:200])
xr3 = edge("PATCH", "/meal/plan/items",
           {"week_start": XR_WEEK, "expected_revision": 0,
            "items": [{"day": "2026-11-24", "slot": "lunch", "kind": "recipe", "recipe_id": xr_recipe}]}, a_tok)
xr3_body = parse(xr3[1]) if xr3[0] == 200 else {}
xr_plan = xr3_body.get("id") if isinstance(xr3_body, dict) else None
xr_item = (xr3_body.get("items") or [{}])[0].get("id") if isinstance(xr3_body, dict) else None
check("XR3 A crea el plan con una casilla → 200, revision 1", isinstance(xr_plan, int) and xr3_body.get("revision") == 1
      and isinstance(xr_item, int), repr(xr3)[:200])
xr4 = edge("GET", "/recipe", None, b_tok)
check("XR4 B GET /recipe sin cabecera → 200 sin la receta de A",
      xr4[0] == 200 and "XT-Receta" not in xr4[1], repr(xr4)[:200])
expect("XR5 B GET /recipe/detail con la receta de A → 404",
       edge("GET", f"/recipe/detail?id={xr_recipe}", None, b_tok), HOME_NOT_FOUND)
expect("XR6 B GET /recipe con X-Home-Id de A → 404", edge("GET", "/recipe", None, b_tok, home=home_a), HOME_NOT_FOUND)
xr7 = edge("GET", "/food?q=XT-Alimento", None, b_tok)
check("XR7 B GET /food?q= → 200 sin el alimento de A", xr7[0] == 200 and "XT-Alimento" not in xr7[1], repr(xr7)[:200])
expect("XR8 B PATCH /food/update del alimento de A → 404",
       edge("PATCH", "/food/update", {"id": xr_food, "name": "XT-Robado"}, b_tok), HOME_NOT_FOUND)
expect("XR9 B DELETE /food/delete del alimento de A → 404",
       edge("DELETE", f"/food/delete?id={xr_food}", None, b_tok), HOME_NOT_FOUND)
expect("XR10 B PATCH /recipe/update de la receta de A → 404",
       edge("PATCH", "/recipe/update", {"id": xr_recipe, "name": "XT-Robada"}, b_tok), HOME_NOT_FOUND)
expect("XR11 B DELETE /recipe/delete de la receta de A → 404",
       edge("DELETE", f"/recipe/delete?id={xr_recipe}", None, b_tok), HOME_NOT_FOUND)
expect("XR12 B GET /meal/plan de la semana de A sin cabecera → 200 null (su hogar no tiene plan)",
       edge("GET", f"/meal/plan?week_start={XR_WEEK}", None, b_tok), (200, "null"))
expect("XR13 B GET /meal/plan con X-Home-Id de A → 404",
       edge("GET", f"/meal/plan?week_start={XR_WEEK}", None, b_tok, home=home_a), HOME_NOT_FOUND)
expect("XR14 B PATCH /meal/plan/items con X-Home-Id de A → 404",
       edge("PATCH", "/meal/plan/items", {"week_start": XR_WEEK, "expected_revision": 1, "delete_ids": [xr_item]},
            b_tok, home=home_a), HOME_NOT_FOUND)
expect("XR15 B POST /meal/plan/accept del plan de A → 404",
       edge("POST", "/meal/plan/accept", {"plan_id": xr_plan, "expected_revision": 1}, b_tok), HOME_NOT_FOUND)
expect("XR16 B POST /meal/plan/archive del plan de A → 404",
       edge("POST", "/meal/plan/archive", {"plan_id": xr_plan}, b_tok), HOME_NOT_FOUND)
expect("XR17 B GET /meal/plan/check del plan de A → 404",
       edge("GET", f"/meal/plan/check?plan_id={xr_plan}", None, b_tok), HOME_NOT_FOUND)
expect("XR18 B POST /meal/plan/copy con X-Home-Id de A → 404",
       edge("POST", "/meal/plan/copy", {"from_week": XR_WEEK, "to_week": "2026-11-30"}, b_tok, home=home_a), HOME_NOT_FOUND)
expect("XR19 B GET /meal/today con X-Home-Id de A → 404", edge("GET", "/meal/today", None, b_tok, home=home_a), HOME_NOT_FOUND)
xr20 = edge("GET", "/meal/today", None, b_tok)
check("XR20 B GET /meal/today sin cabecera → has_plan false (nada de A)",
      xr20[0] == 200 and (parse(xr20[1]) or {}).get("has_plan") is False, repr(xr20)[:200])
xr21 = edge("POST", "/recipe/create",
            {"name": "XT-RecetaB", "ingredients": [{"food_id": xr_food, "label": "robado", "quantity": 1, "unit": "g"}]}, b_tok)
check("XR21 B crea una receta con el alimento propio de A como ingrediente → rechazado",
      xr21[0] in (400, 404) and "XT-RecetaB" not in psql("select coalesce(string_agg(name, ','), '') from recipe"),
      repr(xr21)[:200])
xr_common = psql("select id from food where home_id is null order by id limit 1")
check("XR22 hay catálogo común cargado (seed) para las pruebas de solo lectura", xr_common != "", f"psql: {xr_common!r}")
if xr_common != "":
    expect("XR23 B PATCH /food/update de un alimento común → 404",
           edge("PATCH", "/food/update", {"id": int(xr_common), "name": "XT-Comun"}, b_tok), HOME_NOT_FOUND)
    expect("XR24 A DELETE /food/delete de un alimento común → 404",
           edge("DELETE", f"/food/delete?id={xr_common}", None, a_tok), HOME_NOT_FOUND)
expect_err("XR25 B rpc upsert_meal_plan_items con X-Home-Id de A → Not Found",
           request(URL, "POST", "/rest/v1/rpc/upsert_meal_plan_items",
                   {"p_week_start": XR_WEEK, "p_expected_revision": 1}, b_tok, apikey=ANON, home=home_a), "Not Found")
expect_err("XR26 B rpc update_recipe de la receta de A → Not Found",
           rpc_direct("update_recipe", {"p_id": xr_recipe, "p_data": {"name": "XT-Robada"}}, b_tok), "Not Found")
xr27 = [request(URL, "GET", f"/rest/v1/{t}?select=id&home_id=eq.{home_a}", None, b_tok, apikey=ANON)
        for t in ("food", "recipe", "recipe_ingredient", "meal_plan", "meal_plan_item")]
xr27.append(request(URL, "GET", f"/rest/v1/meal_plan_item_member?select=item_id&item_id=eq.{xr_item}", None, b_tok, apikey=ANON))
check("XR27 B SELECT directo de food/recipe/recipe_ingredient/meal_plan/meal_plan_item/meal_plan_item_member de A → 200 y vacío",
      all(r[0] == 200 and parse(r[1]) == [] for r in xr27), repr(xr27)[:300])
xr28 = [request(URL, "POST", "/rest/v1/food", {"home_id": home_a, "name": "XT-Directo"}, b_tok, apikey=ANON),
        request(URL, "POST", "/rest/v1/recipe", {"home_id": home_a, "name": "XT-Directo", "servings": 2}, b_tok, apikey=ANON),
        request(URL, "PATCH", f"/rest/v1/meal_plan?id=eq.{xr_plan}", {"status": "archived"}, b_tok, apikey=ANON),
        request(URL, "DELETE", f"/rest/v1/meal_plan?id=eq.{xr_plan}", None, b_tok, apikey=ANON)]
check("XR28 B INSERT/UPDATE/DELETE directos en food, recipe y meal_plan → rechazados (sin privilegio de escritura)",
      all(r[0] in (401, 403) for r in xr28), repr(xr28)[:300])
xr29 = request(URL, "POST", "/rest/v1/food", {"home_id": home_a, "name": "XT-DirectoA"}, a_tok, apikey=ANON)
check("XR29 ni el propietario escribe food directo por PostgREST (solo por RPC)", xr29[0] in (401, 403), repr(xr29)[:200])
state = psql(f"select (select count(*) from food where home_id = {home_a}) || ' ' || "
             f"(select count(*) from recipe where home_id = {home_a}) || ' ' || "
             f"(select revision from meal_plan where id = {xr_plan}) || ' ' || "
             f"(select status from meal_plan where id = {xr_plan}) || ' ' || "
             f"(select count(*) from meal_plan_item where plan_id = {xr_plan}) || ' ' || "
             f"(select name from food where id = {xr_food}) || ' ' || "
             f"(select count(*) from food where name in ('XT-Robado', 'XT-Comun', 'XT-Directo', 'XT-DirectoA'))")
check("XR30 el estado de A sigue intacto (1 alimento, 1 receta, plan revision 1 draft con 1 casilla, nada robado)",
      state == "1 1 1 draft 1 XT-Alimento 0", f"psql: {state!r}")
XT_BLOCK = "BASE"

# ── XS (0045, menus-compra): la Compra — B no lee ni escribe la compra de A ──
# A acepta el plan del bloque XR (genera la compra desde el menú) y añade un artículo a mano. B (sin
# membresía en home(A)) recibe 404 en todas las rutas /shopping* con la cabecera de A y por id de A sin
# cabecera (Not Found de la RPC), no ve nada de A en su propia lectura, y PostgREST directo es solo lectura
# bajo RLS. El estado de la compra de A no cambia.
XT_BLOCK = "XS"
xs1 = edge("POST", "/meal/plan/accept", {"plan_id": xr_plan, "expected_revision": 1}, a_tok)
xs1_body = parse(xs1[1]) if xs1[0] == 200 else {}
check("XS1 A acepta el plan → 200 con shopping_sync (campo aditivo)",
      isinstance(xs1_body, dict) and isinstance(xs1_body.get("shopping_sync"), dict), repr(xs1)[:200])
xs2 = edge("GET", "/shopping", None, a_tok)
xs2_body = parse(xs2[1]) if xs2[0] == 200 else {}
xs_menu = [i for i in (xs2_body.get("items") or []) if i.get("origin") == "menu"] if isinstance(xs2_body, dict) else []
xs_menu_id = xs_menu[0].get("id") if xs_menu else None
check("XS2 A GET /shopping → artículos de origen menu del plan aceptado",
      xs2[0] == 200 and isinstance(xs_menu_id, int), repr(xs2)[:200])
xs3 = edge("POST", "/shopping/item/create", {"label": "XT-Manual", "quantity": 2, "unit": "ud"}, a_tok)
xs_manual = (parse(xs3[1]) or {}).get("id") if xs3[0] == 201 else None
check("XS3 A añade un artículo a mano → 201 con id", xs3[0] == 201 and isinstance(xs_manual, int), repr(xs3)[:200])
xs4 = edge("GET", "/shopping", None, b_tok)
xs4_body = parse(xs4[1]) if xs4[0] == 200 else {}
check("XS4 B GET /shopping sin cabecera → 200 con su compra vacía (nada de A)",
      isinstance(xs4_body, dict) and xs4_body.get("items") == [] and "XT-" not in xs4[1], repr(xs4)[:200])
expect("XS5 B GET /shopping con X-Home-Id de A → 404", edge("GET", "/shopping", None, b_tok, home=home_a), HOME_NOT_FOUND)
expect("XS6 B GET /shopping/preview del plan de A → 404",
       edge("GET", f"/shopping/preview?plan_id={xr_plan}", None, b_tok), HOME_NOT_FOUND)
expect("XS7 B POST /shopping/sync del plan de A → 404",
       edge("POST", "/shopping/sync", {"plan_id": xr_plan}, b_tok), HOME_NOT_FOUND)
expect("XS8 B POST /shopping/item/create con X-Home-Id de A → 404",
       edge("POST", "/shopping/item/create", {"label": "XT-Robado"}, b_tok, home=home_a), HOME_NOT_FOUND)
expect("XS9 B PATCH /shopping/item/check de un artículo de A → 404",
       edge("PATCH", "/shopping/item/check", {"id": xs_menu_id, "state": "checked"}, b_tok), HOME_NOT_FOUND)
expect("XS10 B PATCH /shopping/item/update de un artículo de A → 404",
       edge("PATCH", "/shopping/item/update", {"id": xs_manual, "quantity": 99}, b_tok), HOME_NOT_FOUND)
expect("XS11 B DELETE /shopping/item/delete de un artículo de A → 404",
       edge("DELETE", f"/shopping/item/delete?id={xs_manual}", None, b_tok), HOME_NOT_FOUND)
expect("XS12 B DELETE /shopping/checked con X-Home-Id de A → 404",
       edge("DELETE", "/shopping/checked", None, b_tok, home=home_a), HOME_NOT_FOUND)
expect_err("XS13 B rpc set_shopping_item_state(artículo de A) → Not Found",
           rpc_direct("set_shopping_item_state", {"p_item_id": xs_menu_id, "p_state": "checked"}, b_tok), "Not Found")
expect_err("XS14 B rpc sync_meal_shopping con X-Home-Id de A → Not Found",
           request(URL, "POST", "/rest/v1/rpc/sync_meal_shopping", {"p_plan_id": xr_plan}, b_tok,
                   apikey=ANON, home=home_a), "Not Found")
xs15 = request(URL, "GET", f"/rest/v1/shopping_item?select=*&home_id=eq.{home_a}", None, b_tok, apikey=ANON)
check("XS15 B SELECT directo de shopping_item de A (PostgREST) → 200 y lista vacía",
      xs15[0] == 200 and parse(xs15[1]) == [], repr(xs15)[:200])
xs16 = request(URL, "POST", "/rest/v1/shopping_item", {"home_id": home_a, "label": "XT-Directo"}, b_tok, apikey=ANON)
check("XS16 B INSERT directo en shopping_item → rechazado (sin privilegio de escritura)",
      xs16[0] in (401, 403), f"obtenido {xs16!r}")
# Desde 0061 quitar una línea del menú la deja pending + cleared (oculta): la limpieza del bloque MCP de
# arriba deja esas filas, que no son de este plan; se cuentan solo las visibles.
state = psql(f"select (select count(*) from shopping_item where home_id = {home_a} and origin = 'menu' and state = 'pending' and not cleared) || ' ' || "
             f"(select quantity from shopping_item where id = {xs_manual}) || ' ' || "
             f"(select count(*) from shopping_item where label in ('XT-Robado', 'XT-Directo')) || ' ' || "
             f"(select count(*) from shopping_item where home_id = {home_b})")
check("XS17 la compra de A sigue intacta tras los intentos de B (todo pendiente, manual con 2, nada robado)",
      state == f"{len(xs_menu)} 2.00 0 0", f"psql: {state!r}")
XT_BLOCK = "BASE"

# ── XK (0048, kito-menus): menú y receta de origen Kito + client_request — B no lee ni escribe lo de A ──
# A crea una receta y un borrador de plan con origin 'kito' y client_request_id (como hace la skill menus
# de Kito, con el JWT de la persona). B (sin membresía en home(A)) no lee ni escribe el plan, la receta ni
# el client_request de A: con la cabecera de A recibe 404; por id, 404; y reutilizar las MISMAS
# client_request_id de A en su propio hogar no devuelve ni reaplica nada de A (la clave es por app_user).
# PostgREST directo: client_request no es legible (revocado) y meal_plan/recipe solo se leen bajo RLS.
XT_BLOCK = "XK"
XK_WEEK = "2026-12-07"
XK_REQ_RECETA = "a0000000-0000-4000-8000-0000000000a1"
XK_REQ_PLAN = "a0000000-0000-4000-8000-0000000000a2"
xk1 = edge("POST", "/recipe/create",
           {"name": "XT-Kito-Receta", "servings": 2, "steps": ["Hervir"], "origin": "kito",
            "client_request_id": XK_REQ_RECETA}, a_tok)
xk_recipe = (parse(xk1[1]) or {}).get("id") if xk1[0] == 201 else None
check("XK1 A crea una receta origin kito con pasos y client_request_id → 201 con id",
      xk1[0] == 201 and isinstance(xk_recipe, int), repr(xk1)[:200])
xk2 = edge("POST", "/recipe/create",
           {"name": "XT-Kito-Receta", "servings": 2, "steps": ["Hervir"], "origin": "kito",
            "client_request_id": XK_REQ_RECETA}, a_tok)
check("XK2 A repite la alta con el mismo client_request_id → 201 con la misma receta (sin duplicar)",
      xk2[0] == 201 and (parse(xk2[1]) or {}).get("id") == xk_recipe, repr(xk2)[:200])
xk3 = edge("PATCH", "/meal/plan/items",
           {"week_start": XK_WEEK, "expected_revision": 0, "origin": "kito", "client_request_id": XK_REQ_PLAN,
            "items": [{"day": "2026-12-08", "slot": "lunch", "kind": "free_text", "title": "XT-Kito-Plato"}]}, a_tok)
xk3_body = parse(xk3[1]) if xk3[0] == 200 else {}
xk_plan = xk3_body.get("id") if isinstance(xk3_body, dict) else None
check("XK3 A crea el borrador origin kito con client_request_id → 200 con id y origin kito",
      isinstance(xk_plan, int) and xk3_body.get("origin") == "kito" and xk3_body.get("status") == "draft",
      repr(xk3)[:200])
xk4 = edge("GET", f"/meal/plan?week_start={XK_WEEK}", None, b_tok)
check("XK4 B GET /meal/plan de la semana de A sin cabecera → 200 null (nada de A)",
      xk4 == (200, "null"), repr(xk4)[:200])
expect("XK5 B GET /meal/plan con X-Home-Id de A → 404",
       edge("GET", f"/meal/plan?week_start={XK_WEEK}", None, b_tok, home=home_a), HOME_NOT_FOUND)
expect("XK6 B PATCH /meal/plan/items origin kito con X-Home-Id de A y la client_request_id de A → 404",
       edge("PATCH", "/meal/plan/items",
            {"week_start": XK_WEEK, "expected_revision": 1, "origin": "kito", "client_request_id": XK_REQ_PLAN,
             "items": [{"day": "2026-12-09", "slot": "lunch", "kind": "free_text", "title": "XT-Kito-Robado"}]},
            b_tok, home=home_a), HOME_NOT_FOUND)
expect("XK7 B GET /meal/plan/check del plan Kito de A → 404",
       edge("GET", f"/meal/plan/check?plan_id={xk_plan}", None, b_tok), HOME_NOT_FOUND)
expect("XK8 B POST /meal/plan/accept del plan Kito de A → 404",
       edge("POST", "/meal/plan/accept", {"plan_id": xk_plan, "expected_revision": 1}, b_tok), HOME_NOT_FOUND)
expect("XK9 B GET /recipe/detail de la receta Kito de A → 404",
       edge("GET", f"/recipe/detail?id={xk_recipe}", None, b_tok), HOME_NOT_FOUND)
expect("XK10 B POST /recipe/create origin kito con X-Home-Id de A y la client_request_id de A → 404",
       edge("POST", "/recipe/create",
            {"name": "XT-Kito-Robada", "steps": ["x"], "origin": "kito", "client_request_id": XK_REQ_RECETA},
            b_tok, home=home_a), HOME_NOT_FOUND)
xk11 = edge("POST", "/recipe/create",
            {"name": "XT-Kito-RecetaB", "steps": ["x"], "origin": "kito", "client_request_id": XK_REQ_RECETA}, b_tok)
xk11_body = parse(xk11[1]) if xk11[0] == 201 else {}
check("XK11 B reutiliza la client_request_id de A en su hogar → 201 con receta propia (no la de A)",
      isinstance(xk11_body, dict) and isinstance(xk11_body.get("id"), int) and xk11_body.get("id") != xk_recipe
      and xk11_body.get("name") == "XT-Kito-RecetaB" and "XT-Kito-Receta\"" not in xk11[1], repr(xk11)[:200])
xk12 = edge("PATCH", "/meal/plan/items",
            {"week_start": XK_WEEK, "expected_revision": 0, "origin": "kito", "client_request_id": XK_REQ_PLAN,
             "items": [{"day": "2026-12-08", "slot": "dinner", "kind": "free_text", "title": "XT-Kito-PlatoB"}]}, b_tok)
xk12_body = parse(xk12[1]) if xk12[0] == 200 else {}
check("XK12 B reutiliza la client_request_id del plan de A en su hogar → 200 con plan propio (no el de A)",
      isinstance(xk12_body, dict) and isinstance(xk12_body.get("id"), int) and xk12_body.get("id") != xk_plan
      and "XT-Kito-Plato\"" not in xk12[1], repr(xk12)[:200])
expect_err("XK13 B rpc upsert_meal_plan_items con X-Home-Id de A y client_request_id de A → Not Found",
           request(URL, "POST", "/rest/v1/rpc/upsert_meal_plan_items",
                   {"p_week_start": XK_WEEK, "p_expected_revision": 1, "p_origin": "kito",
                    "p_client_request_id": XK_REQ_PLAN}, b_tok, apikey=ANON, home=home_a), "Not Found")
xk14 = [request(URL, "GET", f"/rest/v1/meal_plan?select=id&home_id=eq.{home_a}&origin=eq.kito", None, b_tok, apikey=ANON),
        request(URL, "GET", f"/rest/v1/recipe?select=id&home_id=eq.{home_a}&origin=eq.kito", None, b_tok, apikey=ANON),
        request(URL, "GET", f"/rest/v1/meal_plan_item?select=id&plan_id=eq.{xk_plan}", None, b_tok, apikey=ANON)]
check("XK14 B SELECT directo de meal_plan, recipe y meal_plan_item de origen Kito de A → 200 y vacío",
      all(r[0] == 200 and parse(r[1]) == [] for r in xk14), repr(xk14)[:300])
xk15 = request(URL, "GET", f"/rest/v1/client_request?select=*&client_request_id=eq.{XK_REQ_PLAN}", None, b_tok, apikey=ANON)
check("XK15 B SELECT directo de client_request (PostgREST) → rechazado o vacío (sin privilegio de lectura)",
      xk15[0] in (401, 403) or (xk15[0] == 200 and parse(xk15[1]) == []), repr(xk15)[:200])
state = psql(f"select (select count(*) from recipe where home_id = {home_a} and origin = 'kito') || ' ' || "
             f"(select count(*) from client_request where client_request_id = '{XK_REQ_RECETA}') || ' ' || "
             f"(select count(*) from client_request where client_request_id = '{XK_REQ_PLAN}') || ' ' || "
             f"(select revision from meal_plan where id = {xk_plan}) || ' ' || "
             f"(select count(*) from meal_plan_item where plan_id = {xk_plan}) || ' ' || "
             f"(select title from meal_plan_item where plan_id = {xk_plan}) || ' ' || "
             f"(select count(*) from meal_plan_item where title like 'XT-Kito-Robado%')")
check("XK16 el estado de A sigue intacto (1 receta Kito, 2 client_request por clave —uno de A y uno de B—, plan revision 1 con su casilla, nada robado)",
      state == "1 2 2 1 1 XT-Kito-Plato 0", f"psql: {state!r}")
XT_BLOCK = "BASE"

# ── XC (0056, calendario-tipos-base): tipos de calendario, series, notas y details entre hogares ──
# A y B (cada uno en su hogar, B sin membresía en home(A)) crean un calendario birthday y una serie mensual
# con notes y details. A no ve filas ni ocurrencias de B en GET /event (rango cerrado y sin rango) ni su
# detalle; no comparte un calendario con el hogar de B; no usa una persona de B en details.person_id; no
# lee ni cambia los defaults de B; y no marca «sin aviso» en un evento de B. Más un control positivo de A.
XT_BLOCK = "XC"
_utc = datetime.timezone.utc
XC_RANGE = (f"start_date={int(datetime.datetime(2026, 1, 1, tzinfo=_utc).timestamp())}"
            f"&end_date={int(datetime.datetime(2026, 12, 31, 23, 59, tzinfo=_utc).timestamp())}")


def xc_rows(res):
    body = parse(res[1]) if res[0] == 200 else None
    return [r for r in body if isinstance(r, dict)] if isinstance(body, list) else None



xc_cal_a = parse(edge("POST", "/calendar/create", {"name": "XT-Cumple-A", "type": "birthday"}, a_tok, home=home_a)[1]).get("id")
xc_cal_b = parse(edge("POST", "/calendar/create", {"name": "XT-Cumple-B", "type": "birthday"}, b_tok, home=home_b)[1]).get("id")
xc_ev_a = parse(edge("POST", f"/event/create?timezone={TZ}", {
    "calendar_id": xc_cal_a, "date_at": "2026-01-31 00:00:00", "recurrence": "monthly",
    "notes": "XT-nota-A", "details": {"name": "XT-Ana"}}, a_tok, home=home_a)[1]).get("id")
xc_ev_b = parse(edge("POST", f"/event/create?timezone={TZ}", {
    "calendar_id": xc_cal_b, "date_at": "2026-01-31 00:00:00", "recurrence": "monthly",
    "notes": "XT-nota-B", "details": {"name": "XT-Bea"}}, b_tok, home=home_b)[1]).get("id")
xc_per_b = psql(f"select min(id) from person where home_id = {home_b}")
check("XC0 preparación: calendarios birthday y series de A y B, y una persona de B",
      all(isinstance(x, int) for x in (xc_cal_a, xc_cal_b, xc_ev_a, xc_ev_b)) and xc_per_b not in ("", None),
      f"cal_a={xc_cal_a} cal_b={xc_cal_b} ev_a={xc_ev_a} ev_b={xc_ev_b} per_b={xc_per_b!r}")
for label, path in (("rango cerrado", f"/event?{XC_RANGE}&timezone={TZ}"), ("sin rango", f"/event?timezone={TZ}")):
    st, body = edge("GET", path, None, a_tok)
    rows = xc_rows((st, body))
    check(f"XC1 A GET /event ({label}) sin filas, notas ni details de B",
          rows is not None and not any(r.get("id") == xc_ev_b or r.get("calendar_id") == xc_cal_b
                                             or "XT-nota-B" in json.dumps(r) or "XT-Bea" in json.dumps(r) for r in rows),
          f"status={st} body={body[:200]}")
own = [r for r in (xc_rows(edge("GET", f"/event?{XC_RANGE}&timezone={TZ}", None, a_tok)) or []) if r.get("id") == xc_ev_a]
check("XC2 control: A ve sus 12 ocurrencias de 2026 con id de la serie, occurrence_date, notes y details",
      len(own) == 12 and own[1].get("occurrence_date") == "2026-02-28" and own[0].get("notes") == "XT-nota-A"
      and own[0].get("details") == {"name": "XT-Ana"} and own[0].get("calendar_type") == "birthday",
      f"{len(own)} filas: {own[:2]}")
expect("XC3 A GET /event/detail de la serie de B → 500 Not Found",
       edge("GET", f"/event/detail?id={xc_ev_b}&timezone={TZ}", None, a_tok), (500, '{"error":"Not Found"}'))
before_cu = psql(f"select count(*) from calendar_user where home_id = {home_b}")
before_cal = psql(f"select count(*) from calendar where home_id = {home_b}")
st_sh, body_sh = edge("POST", "/calendar/create", {"name": "XT-Share-Robado", "type": "birthday", "share": "home"},
                      a_tok, home=home_b)
check("XC4 A POST /calendar/create share home con X-Home-Id de B → 4xx/500 y 0 filas nuevas en el hogar de B",
      st_sh >= 400 and psql(f"select count(*) from calendar_user where home_id = {home_b}") == before_cu
      and psql(f"select count(*) from calendar where home_id = {home_b}") == before_cal,
      f"status={st_sh} body={body_sh[:160]}")
expect("XC5 A POST /event/create con details.person_id de B → 400 Invalid person",
       edge("POST", f"/event/create?timezone={TZ}", {
           "calendar_id": xc_cal_a, "date_at": "2026-05-05 00:00:00",
           "details": {"name": "XT-Robo", "person_id": int(xc_per_b or 0)}}, a_tok, home=home_a),
       (400, '{"error":"Invalid person"}'))
st_df, body_df = edge("PATCH", "/calendar/update", {"id": xc_cal_b, "defaults": {"alarm": 5}}, a_tok)
check("XC6 A PATCH /calendar/update con defaults sobre el calendario de B → error y defaults de B intactos",
      st_df >= 400 and psql(f"select defaults::text from calendar where id = {xc_cal_b}") == "{}",
      f"status={st_df} body={body_df[:160]}")
st_cd, body_cd = edge("GET", f"/calendar/detail?id={xc_cal_b}", None, a_tok)
check("XC7 A no lee el calendario de B (detalle 500 Not Found y fuera de GET /calendar)",
      (st_cd, body_cd) == (500, '{"error":"Not Found"}')
      and xc_cal_b not in [c.get("id") for c in (xc_rows(edge("GET", "/calendar", None, a_tok)) or [])],
      f"status={st_cd} body={body_cd[:160]}")
st_ao, body_ao = edge("PATCH", "/event/alarm", {"event_id": xc_ev_b, "alarm": None, "alarm_off": True}, a_tok)
check("XC8 A PATCH /event/alarm alarm_off sobre la serie de B → error y sin fila event_user de A",
      st_ao >= 400 and psql(f"select count(*) from event_user where event_id = {xc_ev_b} and user_id = {a_id}") == "0",
      f"status={st_ao} body={body_ao[:160]}")
st_bt, body_bt = rpc_direct("get_events", {"p_start_date": "2026-01-01 00:00:00", "p_end_date": "2026-12-31 23:59:59",
                                            "p_timezone": "UTC", "p_calendar_id": xc_cal_b}, a_tok)
check("XC9 A RPC directa get_events con calendar_id de B → 0 filas",
      st_bt == 200 and parse(body_bt) == [], f"status={st_bt} body={body_bt[:160]}")

# ── XC 0057 (calendario-tipos-conversion): conversión y reversa entre hogares ──
# B crea un calendario general con «Cumple de Bea». A no convierte el calendario de B (ni vista
# previa ni aplicada, con y sin X-Home-Id de B, ni por RPC directa) ni lo revierte; cuando B
# convierte el suyo, la conversión de B queda intacta cuando A intenta revertirla y A no lee la
# copia por REST (revoke + RLS sin policies). Control: la vista previa de B es 200 y no escribe.
xc_conv_b = parse(edge("POST", "/calendar/create", {"name": "XT-Conv-B", "type": "general"}, b_tok, home=home_b)[1]).get("id")
xc_cev_b = parse(edge("POST", f"/event/create?timezone={TZ}", {
    "calendar_id": xc_conv_b, "title": "Cumple de Bea", "date_at": "2026-04-02 11:00:00"}, b_tok, home=home_b)[1]).get("id")


def xc_conv_state():
    """type del calendario de B, filas de copia y serie del evento ('-' si null)."""
    return psql(f"select (select type from calendar where id = {int(xc_conv_b or 0)}) || ' ' || "
                f"(select count(*) from calendar_type_conversion where calendar_id = {int(xc_conv_b or 0)}) || ' ' || "
                f"coalesce((select recurrence from event where id = {int(xc_cev_b or 0)}), '-')")


st_b, body_b = edge("POST", "/calendar/convert", {"calendar_id": xc_conv_b, "type": "birthday"}, b_tok, home=home_b)
check("XC10 preparación: calendario general de B con «Cumple de Bea»; su vista previa es 200 y no escribe",
      isinstance(xc_conv_b, int) and isinstance(xc_cev_b, int) and st_b == 200
      and xc_conv_state() == "general 0 -",
      f"cal={xc_conv_b} ev={xc_cev_b} dry={st_b} estado={xc_conv_state()!r}")
st_x, body_x = edge("POST", "/calendar/convert", {"calendar_id": xc_conv_b, "type": "birthday"}, a_tok)
st_xh, body_xh = edge("POST", "/calendar/convert", {"calendar_id": xc_conv_b, "type": "birthday"}, a_tok, home=home_b)
check("XC11 A vista previa sobre el calendario de B (sin cabecera → 500 Not Found; con X-Home-Id de B → 4xx/500) y sin cambios",
      (st_x, body_x) == NOT_FOUND and st_xh >= 400 and xc_conv_state() == "general 0 -",
      f"sin cabecera: {(st_x, body_x[:80])} con X-Home-Id de B: {(st_xh, body_xh[:80])}")
st_x, body_x = edge("POST", "/calendar/convert", {"calendar_id": xc_conv_b, "type": "birthday", "dry_run": False}, a_tok)
check("XC12 A aplica la conversión sobre el calendario de B → error y sin cambios (general, evento intacto, 0 copias)",
      st_x >= 400 and xc_conv_state() == "general 0 -", f"status={st_x} body={body_x[:160]}")
st_x, body_x = edge("POST", "/calendar/convert/revert", {"calendar_id": xc_conv_b}, a_tok)
check("XC13 A revierte el calendario de B → error y sin cambios (0 copias)",
      (st_x, body_x) == NOT_FOUND and xc_conv_state() == "general 0 -", f"status={st_x} body={body_x[:160]}")
r14 = rpc_direct("convert_calendar_type", {"p_calendar_id": int(xc_conv_b or 0), "p_type": "birthday", "p_dry_run": False}, a_tok)
r14r = rpc_direct("revert_calendar_type_conversion", {"p_calendar_id": int(xc_conv_b or 0)}, a_tok)
check("XC14 A RPC directa convert (aplicada) y revert sobre el calendario de B → Not Found sin escribir",
      parse(r14[1]).get("message") == "Not Found" and parse(r14r[1]).get("message") == "Not Found"
      and xc_conv_state() == "general 0 -", f"convert={r14!r} revert={r14r!r}")
st_b, body_b = edge("POST", "/calendar/convert", {"calendar_id": xc_conv_b, "type": "birthday", "dry_run": False}, b_tok, home=home_b)
st_ar, body_ar = edge("POST", "/calendar/convert/revert", {"calendar_id": xc_conv_b}, a_tok)
r15 = request(URL, "GET", "/rest/v1/calendar_type_conversion?select=id", None, a_tok, apikey=ANON)
check("XC15 B aplica su conversión (200); A no puede revertirla ni leer la copia por REST; lo de B queda convertido",
      st_b == 200 and (st_ar, body_ar) == NOT_FOUND
      and (r15[0] != 200 or parse(r15[1]) == [])
      and xc_conv_state() == "birthday 2 yearly",
      f"B={st_b} A revert={(st_ar, body_ar[:80])} A rest={r15[0]} {r15[1][:80]!r} estado={xc_conv_state()!r}")
XT_BLOCK = "BASE"

# ── K21 (1.5, plan §8.2) y §8.3: cascada app_user → person → home_member (trigger 0014c, I5) ──
# Usuario scratch 995999 sin home_membership (sin admin de ningún hogar): borrar su app_user borra
# sus person en cascada (0001: person.user_id ON DELETE CASCADE) y fn_person_deleted (0014c) borra
# su home_member → sin huérfanos I5. El alta scratch usa session_replication_role = replica SOLO
# para saltarse la FK app_user→auth.users (mismo patrón que 1.3).
psql("""
set session_replication_role = replica;
insert into auth.users (id, email, raw_user_meta_data)
    values ('00000000-0000-4000-8000-000000000999', 'xt-cascada@check.homita.example', '{"name":"XT-Cascada"}');
insert into app_user (id, auth_uid, name, email)
    values (995999, '00000000-0000-4000-8000-000000000999', 'XT-Cascada', 'xt-cascada@check.homita.example');
set session_replication_role = default;
""")
psql(f"""
begin;
insert into home_member (home_id, kind, name, color, status, created_by)
    values ({home_a}, 'adult', 'XT-Cascada-HM', '#112222', 'active', 995999);
insert into person (user_id, home_id, home_member_id, name, color)
    select 995999, {home_a}, id, 'XT-Cascada-HM', '#112222' from home_member where name = 'XT-Cascada-HM';
commit;
""")
psql("delete from app_user where id = 995999; "
     "delete from auth.users where id = '00000000-0000-4000-8000-000000000999';")
row = psql("select (select count(*) from app_user where id = 995999) || ' ' || "
           "(select count(*) from person where name = 'XT-Cascada-HM') || ' ' || "
           "(select count(*) from home_member where name = 'XT-Cascada-HM')")
check("K21 borrar app_user → person en cascada → home_member borrado por 0014c (I5)",
      row == "0 0 0", f"psql: {row!r}")

# ── §8.3: invariante I5 (person ↔ home_member 1:1, mismo home_id) tras K1–K21 ──
i5a = psql("select count(*) from person p left join home_member hm on hm.id = p.home_member_id "
           "where hm.id is null")
i5b = psql("select count(*) from home_member hm left join person p on p.home_member_id = hm.id "
           "where p.id is null")
i5c = psql("select count(*) from home_member hm join person p on p.home_member_id = hm.id "
           "where p.home_id <> hm.home_id")
check("I5: sin person huérfana de home_member", i5a == "0", f"n={i5a}")
check("I5: sin home_member huérfano de person (tras K1–K21)", i5b == "0", f"n={i5b}")
check("I5: todo home_member con person del mismo home_id", i5c == "0", f"n={i5c}")

# ── 0049 (dashboard-pantalla-hogar): pantalla del hogar de A (cuenta técnica, selección y revocación) ──
st_s, body_s = edge("POST", "/home/display/link-start")
check("DP1 link-start sin sesión → 201 con código de 6 dígitos", st_s == 201 and len(parse(body_s)["code"]) == 6,
      f"status={st_s}")
dp_code, dp_secret = parse(body_s)["code"], parse(body_s)["poll_secret"]
st_c, body_c = edge("POST", "/home/display/link-confirm", {"code": dp_code, "name": "XT-Pantalla"}, a_tok, home=home_a)
check("DP2 link-confirm del admin A con su hogar → 201", st_c == 201, f"status={st_c} body={body_c[:160]}")
dp_id = parse(body_c)["id"] if st_c == 201 else 0
st_p, body_p = edge("POST", "/home/display/link-poll", {"poll_secret": dp_secret})
dp_tok = parse(body_p).get("token") if st_p == 200 else None
dp_rt = parse(body_p).get("refresh_token") if st_p == 200 else None
check("DP3 link-poll → ready con la sesión de la pantalla", st_p == 200 and parse(body_p).get("status") == "ready" and bool(dp_tok),
      f"status={st_p} body={body_p[:160]}")
if dp_tok:
    # R1-01 (0054 y alta con invitation_pending): la cuenta de la pantalla solo tiene la membresía del hogar que la vincula
    n_mem = psql(f"select count(*) from home_membership hm join home_display d on d.app_user_id = hm.app_user_id where d.id = {dp_id}")
    check("DP3b la cuenta de la pantalla tiene una sola membresía (sin hogar personal propio)", n_mem == "1", f"memberships={n_mem}")
    st_u, _ = edge("PATCH", "/home/display/update", {"id": dp_id, "calendar_ids": [cal], "task_list_ids": [lst]}, a_tok, home=home_a)
    check("DP4 A selecciona calendario y lista para su pantalla → 200", st_u == 200, f"status={st_u}")
    # R1-03 de calendario-tipos-base (0056, D-027 a): share 'home' no da acceso a la cuenta de la pantalla
    st_sh, body_sh = edge("POST", "/calendar/create", {"name": "XT-Share-Home", "color": "#3366CC", "share": "home"}, a_tok, home=home_a)
    sh_id = parse(body_sh).get("id") if st_sh in (200, 201) else None
    n_dp = psql(f"select count(*) from calendar_user cu join home_display d on d.app_user_id = cu.user_id "
                f"where d.id = {dp_id} and cu.calendar_id = {int(sh_id or 0)}")
    st_dcal, body_dcal = edge("GET", "/calendar", None, dp_tok)
    check("DP4b A crea un calendario con share home → 0 filas calendar_user de la pantalla y no lo ve en GET /calendar",
          isinstance(sh_id, int) and n_dp == "0" and st_dcal == 200
          and sh_id not in [c.get("id") for c in parse(body_dcal)],
          f"status={st_sh} id={sh_id} filas_pantalla={n_dp} cal={st_dcal}")
    # 0050 (marcar hecho): la pantalla completa tareas de su lista y no las edita
    st_dc, body_dc = edge("PATCH", "/task/complete", {"id": tsk, "completed": True}, dp_tok)
    check("DM1 la pantalla completa una tarea de su lista → 200", st_dc == 200 and parse(body_dc).get("completed_at") is not None,
          f"status={st_dc} body={body_dc[:120]}")
    expect("DM2 la pantalla no edita tareas (PATCH /task/update) → 403 Not Allowed",
           edge("PATCH", "/task/update", {"id": tsk, "title": "XT-Editada"}, dp_tok), NOT_ALLOWED)
    # 0051 (actualizacion remota): canal por pantalla y comprobación de versión
    expect("DU1 B (otro hogar) no puede cambiar el canal de la pantalla de A → 404 Not Found",
           edge("PATCH", "/home/display/channel", {"id": dp_id, "channel": "pruebas"}, b_tok, home=home_b),
           (404, '{"error":"Not Found"}'))
    expect("DU2 la pantalla no puede cambiarse su propio canal → 403 Not Allowed",
           edge("PATCH", "/home/display/channel", {"id": dp_id, "channel": "pruebas"}, dp_tok, home=home_a), NOT_ALLOWED)
    st_u, body_u = edge("GET", "/display/update", None, dp_tok)
    check("DU3 la pantalla comprueba actualización sin publicación → 200 update false",
          st_u == 200 and parse(body_u).get("update") is False, f"status={st_u} body={body_u[:120]}")
    st_t, body_t = edge("GET", "/task?dashboard=true", None, dp_tok)
    titles = [t["title"] for t in parse(body_t)] if st_t == 200 else []
    check("DP5 la pantalla lee las tareas de la lista seleccionada (GET /task?dashboard=true)",
          "XT-Tarea" in titles, f"status={st_t} titles={titles[:5]}")
    st_cfg, body_cfg = edge("GET", "/display/config", None, dp_tok)
    check("DP6 la pantalla lee su configuración con su sesión",
          st_cfg == 200 and parse(body_cfg).get("calendar_ids") == [cal], f"status={st_cfg} body={body_cfg[:160]}")
    expect("DP7 B (otro hogar) no puede cambiar la pantalla de A → 404 Not Found",
           edge("PATCH", "/home/display/update", {"id": dp_id, "name": "XT-Robada"}, b_tok, home=home_b),
           (404, '{"error":"Not Found"}'))
    st_r, _ = edge("POST", "/home/display/revoke", {"id": dp_id}, a_tok, home=home_a)
    check("DP8 A revoca la pantalla → 200", st_r == 200, f"status={st_r}")
    # La revocación quita membresía y selección: la pantalla ya no lee ningún dato del hogar. El borrado de la
    # cuenta en GoTrue (DELETE admin) se pide desde la Edge, pero en la BD local la fila de auth.users permanece;
    # por eso el caso comprueba el efecto (sin tareas y sin configuración), no el 401 de la sesión.
    st_rv, body_rv = edge("GET", "/task?dashboard=true", None, dp_tok)
    check("DP9 la pantalla revocada no lee tareas del hogar", st_rv in (200, 401) and (st_rv == 401 or parse(body_rv) == []),
          f"status={st_rv} body={body_rv[:120]}")
    # R1-03: tras revocar, el refresh token de la pantalla ya no renueva la sesión (la cuenta queda baneada en GoTrue)
    if dp_rt:
        st_rf, _ = edge("POST", "/user/refresh", {"refresh_token": dp_rt})
        check("DP9b tras revocar, el refresh token de la pantalla no renueva la sesión", st_rf not in (200,), f"status={st_rf}")
    st_cf, _ = edge("GET", "/display/config", None, dp_tok)
    check("DP10 la pantalla revocada no tiene configuración (404 o 401)", st_cf in (404, 401), f"status={st_cf}")
    psql(f"delete from home_display_link where home_id = {home_a}; delete from home_display where home_id = {home_a};")

clean_xt()
fallos = results.count(False)
print(f"\n{len(results) - fallos}/{len(results)} casos ok — {fallos} fallos"
      + (" · bloques: " + " ".join(f"{k}={v}" for k, v in counts.items()) if counts else ""))
# Un bloque omitido en silencio no debe pasar verde: con la suite completa (sin XT_ONLY) se exige el
# número exacto de casos. Si se añaden o quitan casos a propósito, actualizar EXPECTED_CASES.
if not XT_ONLY and len(results) != EXPECTED_CASES:
    print(f"FAIL: se esperaban {EXPECTED_CASES} casos y se ejecutaron {len(results)}")
    sys.exit(1)
sys.exit(1 if fallos else 0)

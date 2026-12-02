# Catálogo de tipos de calendario (fase 06, migración 0058)

Estado del catálogo completo de `calendar_type` tras `supabase/migrations/0058_calendario_catalogo.sql`
(change `calendario-tipos-catalogo`). **Nada se ha aplicado en producción**: la migración corre en el
stack local y en el CI; en prod la aplica el merge a `master` (D-022) con la guía de
`supabase/DEPLOY_0058.md`.

El aviso es único por evento (D-026) y va en minutos: con `all_day`, minutos antes de la hora ancla
(9:00 por defecto; 1440 = día antes a las 9:00, 780 = día antes a las 20:00, 10080 = 7 días antes);
con hora, minutos antes del evento.

| sort | code | Nombre | Icono (SF) | Color | Defaults (recurrence / all_day / alarm / plantilla) | `fields` |
|---|---|---|---|---|---|---|
| 1 | `general` | General | `calendar` | — | lo que elijas / sin aviso | ninguno extra (0056) |
| 2 | `birthday` | Cumpleaños | `gift` | — | yearly / all_day / 0 (9:00) / «Cumpleaños de {name}» | `name` persona req, `year` año (0056) |
| 3 | `anniversary` | Aniversarios | `heart` | `#E5527A` | yearly / all_day / 1440 / «Aniversario: {what}» | `what` text req max100 («Qué»), `year` year («Año de inicio») |
| 4 | `health` | Salud | `cross.case` | `#2E9E8F` | sin repetición / con hora / 60 / «{specialty} · {patient.name}» | `patient` persona req («Paciente»), `place` text max100 («Lugar»), `specialty` text max100 («Especialidad») |
| 5 | `school` | Colegio | `graduationcap` | `#4C7BD9` | sin repetición / all_day / 780 / sin plantilla | `child` persona req («Niño/a»), marcador `end_date` con `end_required:false` |
| 6 | `vacation` | Vacaciones y viajes | `airplane` | `#F2994A` | sin repetición / all_day / 10080 / «{destination}» | `destination` text req max100 («Destino»), `who` text max100 («Quiénes van»), `cost` number («Coste»), marcador `end_date` con `end_required:true` |
| 7 | `bills` | Pagos y vencimientos | `creditcard` | `#8E6BD1` | yearly / all_day / 10080 / «Vence: {what}» | `what` text req max100 («Qué vence»), `amount` number («Importe»), `owner` persona («Quién se encarga») |
| 8 | `pet` | Mascota | `pawprint` | `#A9743F` | yearly / all_day / 1440 / «{what} · {pet.name}» | `what` text req max100 («Qué»), `pet` persona req con `kind:"pet"` («Mascota») |

Notas de diseño (decididas con Damian, 2026-12-02):

- **Salud:** un único aviso de 60 min (D-026: un aviso por evento); el «1 día antes» queda fuera hasta
  que haya dos avisos. **Colegio** 780 = día antes 20:00 con ancla 9:00; con otra ancla se desplaza.
- **Pagos** «o cada mes»: default `yearly`; el usuario cambia a mensual por evento. **Mascota**
  «cada N meses»: solo `monthly`/`yearly` existen; N≠1 queda fuera.
- **`{patient.name}` / `{pet.name}`**: el título resuelve el **nombre** de la persona, no el id
  (decisión 1.4); la clave ≠ `name` evita chocar con el `{name}` de birthday.
- **Marcador `end_date`**: `{"key":"end_date","type":"end_date","end_required":true|false}`, **sin**
  `required` (no es un detail obligatorio; `camposRequeridos` de Kito/TS e iOS no lo ven). Lo hace
  cumplir el trigger `trg_event_end_required` → `'<Tipo> end_date is required'`.
- **Kito/MCP** crean calendarios de los 6 tipos desde el catálogo; crear **eventos** de los tipos
  nuevos desde Kito queda fuera de alcance (documentado en `functions/mcp/README.md`).

## Comandos

Nada de esto se ejecuta en producción desde el build; en prod, ver `supabase/DEPLOY_0058.md`
(cada paso requiere confirmación explícita del usuario).

```sh
# Aplicar en local (orden de migración 0056 → 0057 → 0058)
supabase db reset                # aplica supabase/migrations/ sobre la BD local

# Revertir (orden LIFO: rollback_0058 ANTES que rollback_0057/rollback_0056)
psql "$DB_URL" -v ON_ERROR_STOP=1 -f scripts/supabase/rollback/rollback_0058.sql
```

`rollback_0058.sql` es idempotente, no pierde datos y va en una transacción: borra **solo los 6 tipos
sin calendarios**; si alguno sigue con calendarios, no toca nada (la lógica de 0058 sigue haciendo
falta) y avisa con NOTICE. Solo si no queda ninguno de los 6 quita el trigger y `fn_event_end_required`
y restaura los cuerpos 0056 de `fn_validate_event_details` y `fn_render_event_title`. La fila `'0058'`
de `schema_migrations` no se borra. Despliegue: BD → Edge (Kito/MCP; la `api` no cambia) → iOS;
rollback inverso (clientes y Edge toleran tipos ausentes).

El catálogo exacto lo asercionan `scripts/supabase/tests/calendar_catalog_check.sql` (CAT1..CAT6) y la
ida y vuelta `calendar_catalog_rollback_check.sql` (RCAT1..RCAT5) + `calendar_catalog_reapply_check.sql`
(RACAT1) en `scripts/supabase/ci.sh`.

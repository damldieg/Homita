# Homita: tipos de calendario

Informe de la auditoría del 2026-11-28 (master `0ea315b`). Versión viva: https://claude.ai/artifact/Ji3F57SuBqMqQA1FDAKF9J

Los tipos de calendario se pueden hacer sin romper nada, pero antes hacen falta tres cosas que Homita no tiene: eventos que se repitan, eventos de todo el día y un aviso por defecto que llegue a todos los del calendario. Se proponen seis fases (backend, conversión de «Cumpleaños» sin perder datos, formulario iOS, Kito y MCP, dashboard y resto de tipos). Los prompts dorch están en `prompts/` con las opciones recomendadas.

## Decisiones para Damian

| # | Pregunta | Recomiendo | Alternativa |
| --- | --- | --- | --- |
| D1 | ¿Cómo se repiten los cumpleaños? | Repetición en el propio evento, calculada al leer (una fila por serie, visible cualquier año) | Añadir «anual» a rutinas: menos trabajo, pero solo 90 días vista y salen en Rutinas con «Hecha» |
| D2 | Aviso por defecto de Cumpleaños | El mismo día a las 9:00 | «30 min antes», que en un evento de todo el día sería las 23:30 de la víspera; o 1 día antes |
| D3 | ¿Uno o dos avisos por evento? | Uno por ahora (cabe en el modelo actual) | Dos avisos («1 día antes» y «el mismo día»): cambia `event_user` y las tres apps |
| D4 | ¿Cumpleaños en todos los hogares? | Automático en hogares nuevos; en los existentes, sugerencia de un toque (o Convertir si ya tienen uno) | Crearlo también en los existentes: duplicaría el de Damian |
| D5 | «Para todo el hogar» y miembros futuros | Fase 1: añade a las cuentas actuales al crear | Pertenencia implícita para que entren los nuevos: más cambio en el ACL |
| D6 | Borrar un año suelto de una serie | Después (excepciones); de momento editar o borrar es toda la serie | Excepciones desde la fase 1 |
| D7 | Tipos en la primera entrega | Cumpleaños y General; el resto en la fase 6 | Los ocho a la vez |
| D8 | Orden con el MCP | Después de `mcp-organizar` (fase 3 del MCP) | Antes: habría que tocar el escritor de Kito dos veces |

## Cómo funcionan hoy los calendarios

Hoy un calendario es solo nombre + color + ACL, y un evento es título + fecha-hora + fin opcional: no hay tipos, ni repetición de eventos, ni «todo el día», y el aviso es personal de quien lo crea.

### Modelo de datos

| Pieza | Qué guarda | Dónde |
| --- | --- | --- |
| `calendar` | `name`, `color`, `token`, `home_id` | 0001, 0012 |
| `calendar_user` | ACL por cuenta: `role` owner/viewer, `can_edit`, flags `widget`/`dashboard` propios | 0001, 0029 |
| `event` | `title`, `date_at` (hora local flotante), `end_date` (día, opcional), `routine_id`/`routine_date` si viene de rutina | 0001, 0030 |
| `event_user` | `alarm` (minutos antes) **por cuenta** | 0001 |
| `event_person` | personas asignadas (miembros del hogar, también mascotas y sin cuenta) | 0001, 0024 |
| `routine` | `frequency` daily/weekly/monthly, `interval`, `days`, `time` HH:MM obligatoria | 0001, 0006 |
| `home_display_calendar` | qué calendarios ve cada pantalla de pared | 0049 |

### Hallazgos

1. **Los eventos no se repiten.** La única repetición es la de rutinas, y no tiene «anual». Además las rutinas se materializan como filas `event` solo 90 días hacia delante (`fn_materialize_one`, 0007), viven en el segmento Rutinas (no en Eventos) y tienen semántica de hábito («Hecha», Live Activity). No sirven para cumpleaños.
2. **No existe «todo el día».** iOS asume 00:00 = todo el día solo en el resumen diario (`DailySummaryPlanner.swift:41`); el formulario siempre pide hora y el dashboard pinta «00:00» (`TodayScreen.kt:286`, `CalendarScreen.kt:202`).
3. **El aviso es solo de quien crea el evento.** `create_event` llama a `fn_apply_event_alarm(…, v_me)`: si la pareja apunta un cumpleaños, no avisa al otro. No hay aviso por defecto del calendario.
4. **Avisos cortos y limitados.** El servidor acepta cualquier entero ≥ 0, pero iOS solo ofrece Sin aviso / 0 / 10 / 20 / 30 / 40 / 60 min (`FormFields.swift:7`). No hay «1 día antes» ni dos avisos.
5. **Las notificaciones solo miran 7 días** (`NotificationPlanner.horizonDays = 7`, `HomitaSync.swift:110`). Un aviso de «1 semana antes» nunca se programaría.
6. **Texto desfasado en el formulario:** «El aviso en este iPhone llegará con las notificaciones (fase 3)» sigue ahí aunque los avisos locales ya existen.
7. **Elegir calendario muestra todos, también los de solo lectura** (`EventDetailView.swift:75`, sin filtrar `canEdit`), y preselecciona el primero de la lista.
8. **«Personas» no dice para qué es.** Es asignación (de quién es el evento), pero aparece como lista larga de casillas.
9. **Al crear un calendario no se puede decidir con quién se comparte** (`CalendarDetailView.swift:79`): hay que guardar, volver a entrar y dar acceso uno a uno. Tampoco existe «para todo el hogar».
10. **No hay notas, lugar ni hora de fin.** Kito lo reconoce: «La descripción no se puede guardar». `end_date` es solo día.
11. **El botón de guardar está al final del scroll** y el panel de avisos ocupa media pantalla (captura `docs/images/ios-auditoria/34-form-nuevo-evento.png`).
12. **Kito ya crea calendarios y eventos** (`skills/organizar/`) y la fase 3 del MCP reutilizará ese escritor: cualquier campo nuevo debe entrar ahí para los tres clientes.

## Diseño propuesto

Un tipo de calendario es una plantilla del catálogo que da valores por defecto a los eventos nuevos de ese calendario; los valores se copian al evento al crearlo, así que luego se cambian libremente y un cambio del catálogo nunca toca eventos existentes.

### Modelo de datos (todo aditivo, contrato PHP-compat intacto)

| Cambio | Para qué |
| --- | --- |
| Tabla `calendar_type` (`code`, `name`, `icon`, `color`, `defaults jsonb`, `fields jsonb`, `sort`), sembrada por migración, solo lectura | El catálogo: Cumpleaños, Aniversarios, Salud… y `general` (lo de hoy) |
| `calendar.type text not null default 'general'` → `calendar_type` | El tipo del calendario; todos los actuales quedan en `general` |
| `calendar.defaults jsonb` | Ajustes propios del calendario que pisan los del tipo |
| `event.all_day boolean default false` | Todo el día explícito; `date_at` guarda el día a las 00:00 para clientes antiguos |
| `event.recurrence text null` (`yearly` · `monthly`) + `event.recurrence_until date null` | Repetición de eventos; semanal y diaria siguen siendo rutinas |
| `event.notes text null` | Notas libres |
| `event.details jsonb default '{}'` | Campos propios del tipo: `name`, `person_id`, `year`, `place`… validados con `calendar_type.fields` |

### Repetición: se calcula al leer, no se materializa

Un evento con `recurrence` es una serie de una sola fila. `get_events` genera las ocurrencias del rango pedido y devuelve cada una con `occurrence_date` y el mismo `id` de la serie.

- 29 de febrero: en años no bisiestos cae el 28.
- Mensual el día 31: cae el último día del mes (misma regla que las rutinas mensuales).
- Editar cambia toda la serie. Borrar pregunta «toda la serie»; «solo este año» queda para una fase posterior (decisión abierta D6).
- La edad o los años salen de `details.year`; `get_events` devuelve `years` calculado.
- iOS usa `id + occurrence_date` como identidad de fila.

### Avisos

- **Aviso por defecto del calendario para todos sus miembros.** El aviso efectivo de cada cuenta es: su anulación en `event_user` (incluido «Sin aviso» explícito) → el aviso del evento → `calendar.defaults` → el del tipo.
- **Avisos de todo el día con hora ancla.** Para `all_day`, el aviso son minutos antes de las 09:00 del día (0 = ese día a las 9:00, 1440 = el día antes). La hora ancla es una preferencia de cada usuario en Ajustes › Notificaciones.
- **Horizonte de notificaciones:** de 7 días a 7 días + el aviso más largo (tope 30), dentro del límite de 60 avisos pendientes de iOS.

### API (rutas existentes, claves nuevas opcionales)

- `GET /calendar/type` (nueva): el catálogo con defaults y campos.
- `POST /calendar/create`: `type` y `share` (`home` = todas las cuentas del hogar con edición).
- `POST /event/create` y `PATCH /event/update`: `all_day`, `recurrence`, `recurrence_until`, `notes`, `details`. **Si faltan, la RPC aplica los defaults del tipo**: así Kito, el MCP y la app Android antigua también crean cumpleaños anuales.
- `GET /event`: añade `all_day`, `recurrence`, `occurrence_date`, `years`, `notes`, `details`, `calendar_type`.

## Catálogo de tipos predefinidos

Empezar con Cumpleaños y General y añadir el resto en una fase corta posterior. «Aviso» en todo el día usa la hora ancla (9:00 por defecto).

| Tipo | Repite | Todo el día | Aviso por defecto | Campos que pide | Título automático |
| --- | --- | --- | --- | --- | --- |
| **Cumpleaños** | Cada año | Sí | El mismo día a las 9:00 | De quién (obligatorio), año de nacimiento (opcional → edad), notas (ideas de regalo) | «Cumpleaños de {nombre}» |
| **Aniversarios** | Cada año | Sí | El día antes a las 9:00 | Qué se celebra / quiénes, año de inicio (→ «15 años») | «Aniversario: {qué}» |
| **Salud** (médico, dentista, vacunas) | No | No | 1 día antes y 1 h antes (si se aprueban dos avisos; si no, 1 h) | Paciente (persona, obligatorio), centro o lugar, especialidad | «{especialidad} · {paciente}» |
| **Colegio** | No | Sí | El día antes a las 20:00 | Niño o niña (persona), fin opcional para periodos de vacaciones | El que se escriba |
| **Vacaciones y viajes** | No | Sí, fecha de fin obligatoria | 7 días antes | Destino, quién va | «{destino}» |
| **Pagos y vencimientos** (ITV, seguro, IBI, DNI) | Cada año (o cada mes) | Sí | 7 días antes | Qué vence, importe opcional, quién se encarga | «Vence: {qué}» |
| **Mascota** | Cada año o cada N meses | Sí | El día antes a las 9:00 | Mascota (persona tipo mascota) | «{qué} · {mascota}» |
| **General** | Lo que elijas | Lo que elijas | Sin aviso (como hoy) | Ninguno extra | El que se escriba |

Todos los defaults se pueden cambiar en cada evento y, para todo el calendario, en su ficha («Aviso por defecto»). Lo que tiene semántica de hábito sigue siendo una rutina. Idea futura: un calendario **Festivos** de solo lectura por comunidad autónoma (fuera de este cambio).

## Migrar el calendario «Cumpleaños» de producción

Convertir el calendario actual en lugar de crear uno nuevo: mismo `id`, mismos miembros y eventos; solo cambian tipo y campos. Se hace desde la app con «Convertir en Cumpleaños», que primero enseña una vista previa, no con SQL a mano en producción.

1. **Antes de nada (Damian, solo lectura):** una consulta que lista los eventos del calendario (título, fecha, hora). Queda preparada en el prompt de la fase 2.
2. **RPC `convert_calendar_type(p_calendar_id, p_type, p_dry_run)`**, solo owner. Con `p_dry_run = true` devuelve qué haría con cada evento, sin escribir.
3. **Qué hace con cada evento:**
    - `all_day = true` y `recurrence = 'yearly'`; la serie empieza en la fecha que ya tenía, los años pasados no se rellenan.
    - Saca el nombre del título quitando prefijos típicos («Cumple de», «Cumpleaños», «Cumple») y lo guarda en `details.name`. **El título original no se toca.**
    - `details.year` queda vacío (la fecha guardada es la de este año, no la de nacimiento).
    - **Duplicados:** mismo nombre y mismo día y mes en años distintos: la vista previa los marca y se conserva el más antiguo; los demás no se borran solos.
    - Eventos de varios días o de rutina: se dejan como están y se avisa.
4. **Copia de seguridad:** antes de escribir guarda las filas originales en `calendar_type_conversion`. El rollback restaura desde ahí.
5. **Avisos:** el calendario hereda el aviso del tipo para todos sus miembros; los avisos manuales previos se respetan como anulación propia.

La misma acción sirve a cualquier hogar con un calendario de cumpleaños hecho a mano (se ofrece si hay un calendario `general` cuyo nombre empieza por «cumple»). **Hogares nuevos:** «Cumpleaños» se crea automáticamente, compartido con todo el hogar. En los existentes no se crea nada solo: sugerencia de un toque.

## Rediseño del formulario

Pasar de paneles grandes con listas de radios a filas compactas estilo Calendario de iOS: cada ajuste ocupa una línea con su valor y se abre en un menú. El calendario va arriba porque su tipo cambia el resto del formulario.

### Evento nuevo (general)

```text
Cancelar          Nuevo evento          Añadir
┌───────────────────────────────────────┐
│ Título (teclado abierto)              │
│ ● Familia                           › │
├───────────────────────────────────────┤
│ Todo el día                     [  ] │
│ Empieza        12 nov 2026    20:00 │
│ Termina        12 nov 2026    21:00 │
│ Se repite                  Nunca  › │
├───────────────────────────────────────┤
│ Aviso              30 min antes  › │
│ Para    (Ana) (Leo) (Urki) (+)      │
│ Notas                               │
└───────────────────────────────────────┘
```

### Evento nuevo en un calendario Cumpleaños

```text
Cancelar        Nuevo cumpleaños        Añadir
┌───────────────────────────────────────┐
│ ¿De quién es?  [Abuela Carmen   ]    │
│   o elige: (Ana) (Leo) (Urki)        │
│ Cumpleaños                         › │
├───────────────────────────────────────┤
│ Día                      14 de marzo │
│ Año de nacimiento        1948 (opc.) │
│ → «Cumple 79 el 14 de marzo de 2027» │
├───────────────────────────────────────┤
│ Aviso       El mismo día, 9:00   › │
│ Ideas de regalo                     │
│ Se repite cada año · Todo el día   │
└───────────────────────────────────────┘
```

### Qué cambia y por qué

| Hoy | Propuesta |
| --- | --- |
| Calendario: radios con todos, también los de solo lectura, preseleccionado el primero | Fila con punto de color que abre un menú solo con calendarios editables; recuerda el último usado y, desde un calendario concreto, viene fijado |
| Aviso: 7 radios que ocupan media pantalla, máximo 60 min, texto de «fase 3» | Una fila con el valor; menú con opciones según el evento. Con hora: Al empezar, 5, 10, 15, 30 min, 1 h, 2 h, 1 día, 2 días, 1 semana. Todo el día: El mismo día, 1 día antes, 2 días, 1 semana (a la hora ancla). Debajo: «Todos los del calendario reciben este aviso» |
| Personas: panel con casillas por persona | Fila «Para» con avatares en chips horizontales. En Cumpleaños, Salud y Mascota la persona es «de quién es», con un solo elegido |
| Fecha y hora siempre; fin solo día | Interruptor Todo el día; Empieza y Termina con hora; fila Se repite (Nunca, Cada año, Cada mes) |
| Sin notas | Campo Notas (y los campos propios del tipo) |
| Botón Crear al final del scroll | Añadir en la barra superior, activo en cuanto el título es válido; teclado abierto en el título |

### Calendario nuevo

Empieza eligiendo tipo en una cuadrícula de tarjetas (icono, nombre, una línea). El tipo rellena nombre, color y aviso por defecto. Después, una sola pantalla con nombre, color, «¿Con quién lo compartes?» (Todo el hogar · Solo yo · Elegir personas, con lectura o edición) y Aviso por defecto. Compartir se decide al crear, no después. El detalle del evento también gana: Cumpleaños enseña «Cumple 79» y las ideas de regalo.

## Permisos, Kito, MCP y dashboard

No hace falta ningún permiso nuevo: los tipos encajan en las dos capas actuales (ACL del calendario + catálogo del hogar).

| Acción | Quién puede | Capa |
| --- | --- | --- |
| Leer el catálogo de tipos | Cualquier cuenta | Tabla pública de solo lectura |
| Crear calendario con tipo | Quien hoy puede crear calendarios | `calendar.manage` |
| Cambiar tipo, defaults o convertir | Owner del calendario | Como renombrar (metadatos) |
| Crear o editar eventos, repetición, notas, campos | Owner o miembro con `can_edit` + `event.create` / `event.edit` | Igual que hoy |
| Asignar personas («de quién es») | `event.assign` | Igual que hoy |
| Mi aviso propio | Cualquier miembro, sobre su fila | Igual que `set_event_alarm` |

**«Para todo el hogar»** en la primera fase es un atajo: al crear se añaden todas las cuentas actuales del hogar con edición. Los miembros que entren después no se añaden solos (decisión abierta D5). Las cross-tenant checks deben cubrir que A no ve ocurrencias ni el `details` de un calendario de B.

**Kito.** `crear_evento` gana `todo_el_dia`, `repetir`, `notas` y `de_quien`; `crear_calendario` gana `tipo`. Si el calendario es de un tipo, la herramienta pide los campos obligatorios de ese tipo. La consulta entiende «¿cuándo es el cumple de…?» y «próximos cumpleaños» leyendo series.

**MCP.** Lanzar los tipos **después** de `mcp-organizar`: los campos nuevos se añaden una vez en el módulo compartido y Kito y Claude los ganan a la vez. Como la RPC aplica los defaults del tipo, un evento creado en Cumpleaños ya será anual y de todo el día aunque el MCP no conozca los campos.

**Dashboard.** Recibe las ocurrencias por `GET /event` sin cambios. Necesita: no pintar «00:00» en eventos `all_day`, un icono por tipo y la edad si viene `years`. La app Android antigua (`apps/control`) sigue funcionando porque todo es aditivo.

## Fases y prompts dorch

| # | Change | Qué entrega | Depende de |
| --- | --- | --- | --- |
| 1 | `calendario-tipos-base` | Migración 0055: catálogo, `calendar.type`/`defaults`, campos nuevos de `event`, ocurrencias en `get_events`, defaults del tipo en las RPC, aviso heredado, `GET /calendar/type`, rollback y tests | master |
| 2 | `calendario-tipos-conversion` | `convert_calendar_type` con vista previa y copia de seguridad, Cumpleaños automático en hogares nuevos, consulta de solo lectura | 1 |
| 3 | `calendario-formulario-ios` | Formulario de evento nuevo, alta de calendario con tipo y compartir, acción Convertir, todo el día con hora ancla, horizonte de avisos | 1 y 2 |
| 4 | `calendario-tipos-kito-mcp` | Campos nuevos en el escritor compartido, consultas de cumpleaños, ayuda | 1 y `mcp-organizar` |
| 5 | `calendario-tipos-dashboard` | Todo el día sin «00:00», icono por tipo, edad | 1 |
| 6 | `calendario-tipos-catalogo` | Resto de tipos | 3 |

Las fases 4 y 5 pueden ir en paralelo a la 3. Ninguna toca producción: las migraciones y el despliegue los aplica Damian con los comandos y el rollback de cada informe.

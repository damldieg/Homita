Nuevo change dorch `calendario-formulario-ios` (Homita). Paso 3 de 6. Requiere 01 y 02 en master. Solo iOS.

## Contexto
Te paso `brief.md` y el informe (sección «Rediseño del formulario», con los dos bocetos). Lee
`Features/Events/EventDetailView.swift`, `Features/Shared/FormFields.swift`, `Features/Calendars/CalendarDetailView.swift`,
`Notifications/NotificationPlanner.swift`, `HomitaSync.swift`, `Model/Models.swift` y `docs/design/ios/`. Captura actual:
`docs/images/ios-auditoria/34-form-nuevo-evento.png`.

## Qué hacer
1. **Change dorch.** `.dorch/changes/calendario-formulario-ios/`, rama `dc/calendario-formulario-ios`, worktree
   `../Homita-calendario-formulario-ios`. **Antes de implementar, para y propón** capturas o un boceto SwiftUI de las
   dos pantallas (evento general y cumpleaños) y del alta de calendario.
2. **Modelos**: `CalendarEntry.type`, `CalendarTypeEntry` (`GET calendar/type`), `EventEntry` con `all_day`,
   `recurrence`, `occurrence_date`, `years`, `notes`, `details`, `alarm_source`; identidad de fila
   `id + occurrence_date`. Todo tolera su ausencia (backend antiguo).
3. **Formulario de evento** en filas compactas: título con foco; fila de calendario (menú solo con `canEdit`, recuerda
   el último usado, fijado si se abre desde un calendario); Todo el día; Empieza/Termina; Se repite; Aviso como fila
   con menú (opciones según todo el día o con hora; nota «Todos los del calendario reciben este aviso» cuando hereda);
   «Para» con chips de avatares; Notas; Añadir en la barra. Quita el texto «(fase 3)». El tipo del calendario
   reconfigura el formulario desde `fields` (en Cumpleaños: «¿De quién es?» con texto o persona, día, año opcional
   con vista «Cumple N», ideas de regalo). Borrar una serie avisa que borra todos los años.
4. **Alta de calendario**: primero cuadrícula de tipos; luego nombre, color, «¿Con quién lo compartes?» (Todo el hogar ·
   Solo yo · Elegir) y aviso por defecto. En edición, aviso por defecto y la acción **Convertir en Cumpleaños** (solo
   owner, calendario general cuyo nombre empieza por «cumple»), que enseña la vista previa de 02 y confirma.
   En la lista de calendarios, sugerencia de un toque «Crear Cumpleaños» si el hogar no tiene ninguno.
5. **Avisos**: `NotificationPlanner` usa `all_day` y la hora ancla (nueva preferencia en Ajustes › Notificaciones,
   09:00 por defecto); horizonte = 7 días + aviso más largo, tope 30; ids de notificación por ocurrencia. Resumen diario
   usa `all_day` en lugar de la regla 00:00 (mantenla solo si no viene la clave).
6. **Vista de eventos y detalle**: «Todo el día» en vez de hora, icono por tipo y «Cumple N» cuando hay `years`.

## Tests
`swift test` (base actual, 0 fallos) con nuevos: decodificación tolerante, identidad por ocurrencia, planner con todo
el día y hora ancla, horizonte, formulario reconfigurado por tipo, filtro de calendarios editables.
`xcodebuild build -scheme ControlApp` Debug y Release. UI tests solo si te los pido.

## Reglas
- Nada en producción: no apliques migraciones remotas ni despliegues Edge; deja comandos y rollback documentados.
- Sin push ni PR sin `authorized: push pr gh` en status.md. Sin merge.
- Commits en español, `Área: frase`, con `Co-Authored-By: Claude Haiku 5.5 <noreply@anthropic.com>`.
- No leas `~/.homita/supabase.env`.

## Al terminar, infórmame de
Hashes, capturas antes/después, tests, desviaciones del boceto.

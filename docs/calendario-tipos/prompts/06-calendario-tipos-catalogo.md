Nuevo change dorch `calendario-tipos-catalogo` (Homita). Paso 6 de 6. Requiere 01–03 en master.

## Contexto
Te paso `brief.md` y la tabla «Catálogo de tipos predefinidos» del informe.

## Qué hacer
1. **Change dorch.** `.dorch/changes/calendario-tipos-catalogo/`, rama `dc/calendario-tipos-catalogo`, worktree
   `../Homita-calendario-tipos-catalogo`.
2. Migración que siembra en `calendar_type`: anniversary, health, school, vacation, bills, pet, con los defaults y campos
   de la tabla (Salud con un solo aviso de 60 min si no hay dos avisos; Vacaciones con fecha de fin obligatoria; Mascota
   con persona de tipo mascota). Rollback que solo borra tipos sin calendarios.
3. iOS: iconos y textos de la cuadrícula de tipos; el formulario ya se reconfigura por `fields`, añade lo que falte.
4. Kito: la ayuda y la lista de tipos de `crear_calendario` se leen del catálogo, sin lista fija.

## Tests
SQL: defaults y obligatorios de cada tipo. `swift test` y `xcodebuild` Debug/Release. Deno de `asistente`.

## Reglas
- Nada en producción: no apliques migraciones remotas ni despliegues Edge; deja comandos y rollback documentados.
- Sin push ni PR sin `authorized: push pr gh` en status.md. Sin merge.
- Commits en español, `Área: frase`, con `Co-Authored-By: Claude Haiku 5.5 <noreply@anthropic.com>`.
- No leas `~/.homita/supabase.env`.

## Al terminar, infórmame de
Hashes, tests, capturas de la cuadrícula y desviaciones.

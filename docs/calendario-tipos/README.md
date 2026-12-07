# Tipos de calendario en Homita (Cumpleaños y compañía) con claude CLI + dorch-claude

Informe completo en este repo: `informe.md` (versión viva: https://claude.ai/artifact/Ji3F57SuBqMqQA1FDAKF9J). Resumen y decisiones en `brief.md`.

1. En el Mac, `cd` al repo Homita y `git fetch`.
2. Para cada fase, en orden, abre dorch-claude y pásale el prompt (`prompts/0N-*.md`) junto con `brief.md`.
3. Cuando dorch termine, revisa su informe. Para push y PR añade `authorized: push pr gh` al `status.md` del change.
4. No empieces una fase hasta que sus dependencias estén en master.

Orden: 01 base (backend) → 02 conversión → 03 formulario iOS. La 04 (Kito y MCP) necesita 01 y `mcp-organizar` en master.
La 05 (dashboard) solo necesita la 01 y puede ir en paralelo a la 03. La 06 (resto de tipos) va al final: catálogo sembrado y
comandos de aplicar/rollback de la migración 0060 en `catalogo.md` (orden LIFO; nada aplicado en producción).

Tu calendario «Cumpleaños» real se convierte desde la app (Convertir en Cumpleaños, con vista previa) cuando 01–03 estén
desplegadas. Antes, corre tú la consulta de solo lectura que deja la fase 02 para ver cómo están escritos los títulos.

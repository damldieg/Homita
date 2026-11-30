-- precheck_0057_cumple.sql — Informe de SOLO LECTURA antes de desplegar 0057_calendario_conversion.sql
-- (change calendario-tipos-conversion, gate P0 de DEPLOY_0057.md). Un único SELECT autocontenido: no llama
-- a ninguna función de 0057 (el plegado y la extracción del nombre van inline), así que funciona en la BD
-- de producción ANTES de aplicar la migración. No se ejecuta contra producción sin la aprobación
-- explícita del usuario; la salida se guarda en .dorch/changes/calendario-tipos-conversion/ para el
-- go/no-go.
--
-- Uso (Session pooler; sin credenciales en git): sustituir <tu-email> por la cuenta con la que se
-- decidió correr el informe y ejecutar:
--   psql "$DB_URL" -X -v ON_ERROR_STOP=1 -f precheck_0057_cumple.sql
--
-- Devuelve, por hogar de la cuenta: calendarios cuyo nombre plegado empieza por «cumple» y, de cada
-- evento, el título, fechas, rutina, el nombre que extraería la conversión (solo en los convert; mismo
-- regexp/translate que fn_calendar_title_name, inline) y la acción prevista (routine | multi_day |
-- recurring | convert). Comparar con la vista previa de POST /calendar/convert (dry_run) tras desplegar:
-- mismos nombres y acciones (verificado en CI por CV12 de calendar_conversion_check.sql, con el SELECT
-- literal de este fichero).

with yo as (
    select id from app_user where email = '<tu-email>'
), mis_hogares as (
    select home_id from home_membership where app_user_id = (select id from yo)
)
select c.id as calendar_id, c.name as calendario, e.id as event_id, e.title, e.date_at, e.end_date,
       e.routine_id,
       case when e.routine_id is null and e.end_date is null and e.recurrence is null
            then coalesce(nullif(e.details->>'name', ''), nullif(left(btrim(case
                when substring(lower(translate(e.title,
                    'ÁÀÄÂÉÈËÊÍÌÏÎÓÒÖÔÚÙÜÛÑÇáàäâéèëêíìïîóòöôúùüûñç',
                    'AAAAEEEEIIIIOOOOUUUUNCaaaaeeeeiiiioooouuuunc')
                    ) from '^\s*(cumpleanos\s+de|cumple\s+de|cumpleanos|cumple)(\s+|\s*[:,.\-–]\s*|$)') is not null
                then substr(e.title, length(substring(lower(translate(e.title,
                    'ÁÀÄÂÉÈËÊÍÌÏÎÓÒÖÔÚÙÜÛÑÇáàäâéèëêíìïîóòöôúùüûñç',
                    'AAAAEEEEIIIIOOOOUUUUNCaaaaeeeeiiiioooouuuunc')
                    ) from '^\s*(cumpleanos\s+de|cumple\s+de|cumpleanos|cumple)(\s+|\s*[:,.\-–]\s*|$)')) + 1)
                else e.title end), 100), ''))
            else nullif(e.details->>'name', '') end as nombre,
       case when e.routine_id is not null then 'routine'
            when e.end_date is not null then 'multi_day'
            when e.recurrence is not null then 'recurring'
            else 'convert' end as accion
from calendar c
join mis_hogares h on h.home_id = c.home_id
join event e on e.calendar_id = c.id
where lower(translate(c.name,
    'ÁÀÄÂÉÈËÊÍÌÏÎÓÒÖÔÚÙÜÛÑÇáàäâéèëêíìïîóòöôúùüûñç',
    'AAAAEEEEIIIIOOOOUUUUNCaaaaeeeeiiiioooouuuunc')) like 'cumple%'
order by c.id, e.date_at, e.id;

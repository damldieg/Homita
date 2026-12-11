-- 0061_compra_menu_arreglos.sql — change compra-menu-arreglos (pedido de Damian, 2026-12-11): la Compra que sale del
-- menú (sesión real con el MCP, planes 13 y 14). Una sola transacción, sobre 0045/0055/0059.
--
-- 1. Raciones de la casilla: cantidad = ingrediente × raciones de la casilla / raciones de la receta. Raciones de la
--    casilla = `servings` si la persona (o Claude) las fijó; si no, el número de comensales; si no hay, las de la receta.
--    upsert_meal_plan_items ya no copia las raciones de la receta en `servings` cuando no vienen (antes los comensales
--    ganaban siempre y las raciones se ignoraban). Datos: las casillas con servings = raciones de la receta pasan a
--    nulo, así su cantidad no cambia (ya se calculaba por comensales); las que tenían otras raciones pasan a contar.
-- 2. Sobras: las raciones de una casilla «sobras» se suman a la casilla cocinada (receta) anterior más cercana
--    (día, franja, posición) del hogar. Sin raciones ni comensales, las sobras repiten las raciones de esa casilla.
-- 3. Opcionales: entran en la Compra con `optional` (la línea es opcional si lo es en todas sus recetas). Datos: un
--    ingrediente opcional cuyo nombre forma parte del nombre de la receta («Entraña con …») deja de ser opcional.
-- 4. Una línea por alimento en toda la Compra del hogar: la sincronización deja de ser por plan y suma todos los
--    menús con compra (meal_plan.shopping_on: aceptados alguna vez), restando lo ya comprado, «ya lo tengo» o quitado
--    (por casilla, con las `sources` de esos artículos). Índice único (home_id, agg_key) solo para pendientes
--    visibles. `ud` pasa a g con grams_per_unit cuando el alimento sale también en g en cualquier menú. Un apunte a
--    mano del mismo alimento se suma a la línea pendiente (convirtiendo unidades si se puede) y la sincronización
--    funde los manuales pendientes en la línea del menú (`extra_qty`, en la unidad base de la línea).
-- 5. Quitar un artículo del menú ya no lo marca «ya lo tengo»: queda oculto (cleared) en pending. update_shopping_item_qty
--    gana p_label y la cantidad pasa a opcional (cambiar solo la etiqueta). regenerate_meal_shopping recalcula la
--    Compra (con vista previa) y puede quitar los manuales que duplican una línea del menú.
-- 7. Unidades de compra y despensa: food gana purchase_unit (bote, cabeza, manojo, paquete) con purchase_per y
--    purchase_of; esos alimentos salen en su unidad de compra (Ajo 5 ud → 1 cabeza). Especias, aceites y vinagres,
--    sal, azúcar y pimienta, y las medidas pequeñas (cda, cdta, pizca) sin unidad de compra salen como `pantry`
--    («despensa: comprobar»), sin cantidades fraccionadas (con la cantidad solo si es g o ml). El agua no sale.
-- 8. Ingredientes sin enlazar: alimentos comunes nuevos (Lacón, Tocino), enlace por nombre exacto de los ingredientes
--    con food_id nulo (de todas las recetas) y fn_meal_recipe_set_ingredients enlaza solo por nombre exacto.
-- 9. upsert_meal_plan_items gana p_keep_accepted: con un plan aceptado, rellena solo casillas vacías (sin ids ni
--    borrados) y el plan sigue aceptado; la Compra se sincroniza.
--
-- Rollback: scripts/supabase/rollback/rollback_0061.sql (cuerpos de 0045/0059, sin columnas nuevas).

begin;

-- ─────────────────── (a) Columnas ───────────────────

alter table shopping_item add column optional boolean not null default false;
alter table shopping_item add column pantry boolean not null default false;
alter table shopping_item add column extra_qty numeric(12, 2) check (extra_qty >= 0);
alter table shopping_item drop constraint if exists shopping_item_unit_check;
alter table shopping_item add constraint shopping_item_unit_check
    check (unit in ('g', 'kg', 'ml', 'l', 'ud', 'cda', 'cdta', 'pizca', 'bote', 'cabeza', 'manojo', 'paquete'));

alter table meal_plan add column shopping_on boolean not null default false;
update meal_plan p set shopping_on = true
where p.status = 'accepted' or exists (select 1 from shopping_item s where s.plan_id = p.id and s.origin = 'menu');

alter table food add column purchase_unit text check (purchase_unit in ('bote', 'cabeza', 'manojo', 'paquete'));
alter table food add column purchase_per numeric(10, 2) check (purchase_per > 0);
alter table food add column purchase_of text check (purchase_of in ('g', 'ml', 'ud', 'cdta'));
alter table food add constraint food_purchase_ck check (
    (purchase_unit is null and purchase_per is null and purchase_of is null)
    or (purchase_unit is not null and purchase_per is not null and purchase_of is not null));

-- ─────────────────── (b) Catálogo común: alimentos que faltaban y unidades de compra ───────────────────

insert into food (home_id, name, section, allergens, default_unit, grams_per_unit) values
    (null, 'Lacón', 'embutido', array[]::text[], 'g', null),
    (null, 'Tocino', 'carne', array[]::text[], 'g', null)
on conflict (name_norm) where home_id is null do nothing;

update food f set purchase_unit = v.u, purchase_per = v.per, purchase_of = v.de
from (values
    ('ajo', 'cabeza', 10, 'ud'),
    ('perejil', 'manojo', 50, 'g'), ('cilantro', 'manojo', 50, 'g'), ('albahaca', 'manojo', 50, 'g'),
    ('menta', 'manojo', 50, 'g'),
    ('mostaza', 'bote', 50, 'cdta'), ('mayonesa', 'bote', 50, 'cdta'), ('ketchup', 'bote', 50, 'cdta'),
    ('salsa de soja', 'bote', 50, 'cdta'), ('salsa barbacoa', 'bote', 50, 'cdta'), ('salsa pesto', 'bote', 30, 'cdta'),
    ('miel', 'bote', 50, 'cdta'), ('mermelada', 'bote', 50, 'cdta'), ('crema de cacao', 'bote', 50, 'cdta'),
    ('crema de cacahuete', 'bote', 50, 'cdta'), ('tahini', 'bote', 50, 'cdta'), ('miso', 'bote', 50, 'cdta'),
    ('cacao en polvo', 'paquete', 50, 'cdta'), ('levadura quimica', 'paquete', 20, 'cdta'),
    ('semillas de sesamo', 'paquete', 50, 'cdta'), ('semillas de chia', 'paquete', 50, 'cdta')
) as v(n, u, per, de)
where f.home_id is null and f.name_norm = v.n and f.purchase_unit is null;

-- ─────────────────── (c) Datos de recetas ───────────────────

-- Ingredientes sin enlazar: nombre exacto (normalizado) de un alimento del hogar de la receta o, si no, del común.
update recipe_ingredient ri set food_id = coalesce(
        (select f.id from food f where ri.home_id is not null and f.home_id = ri.home_id and f.name_norm = fn_meal_norm(ri.label)),
        (select f.id from food f where f.home_id is null and f.name_norm = fn_meal_norm(ri.label)))
where ri.food_id is null
  and (exists (select 1 from food f where ri.home_id is not null and f.home_id = ri.home_id and f.name_norm = fn_meal_norm(ri.label))
       or exists (select 1 from food f where f.home_id is null and f.name_norm = fn_meal_norm(ri.label)));

-- El ingrediente que da nombre al plato no es opcional («Entraña con ensalada…» con la entraña opcional).
update recipe_ingredient ri set optional = false
from recipe r
where r.id = ri.recipe_id and ri.optional
  and exists (select 1 from (select coalesce((select f.name_norm from food f where f.id = ri.food_id), fn_meal_norm(ri.label)) as nn) x
              where char_length(x.nn) >= 4 and position(x.nn in fn_meal_norm(r.name)) > 0);

-- Raciones: la casilla que copiaba las de la receta (sin que nadie las eligiera) pasa a nulo y cuenta por comensales,
-- como antes; las que tienen otras raciones pasan a contar en la Compra.
update meal_plan_item i set servings = null
from recipe r, meal_plan p
where r.id = i.recipe_id and p.id = i.plan_id and p.status <> 'archived' and i.kind = 'recipe'
  and i.servings = r.servings;

-- Las recetas enlazan solas por nombre exacto (hogar primero, luego común) si no traen food_id. Cuerpo de 0045 más eso.
create or replace function fn_meal_recipe_set_ingredients(p_home bigint, p_recipe bigint, p_ing jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
    v_e jsonb;
    v_pos integer := 0;
    v_food bigint;
    v_fname text;
    v_label text;
    v_qty numeric;
    v_unit text;
    v_opt boolean;
begin
    if p_ing is null or jsonb_typeof(p_ing) <> 'array' or jsonb_array_length(p_ing) > 60 then
        raise exception 'Invalid recipe' using errcode = 'P0001';
    end if;
    delete from recipe_ingredient where recipe_id = p_recipe;
    for v_e in select e from jsonb_array_elements(p_ing) e loop
        if jsonb_typeof(v_e) <> 'object' then
            raise exception 'Invalid recipe' using errcode = 'P0001';
        end if;
        v_food := null;
        v_fname := null;
        if coalesce(jsonb_typeof(v_e->'food_id'), 'null') not in ('null', 'number') then
            raise exception 'Invalid recipe' using errcode = 'P0001';
        end if;
        if jsonb_typeof(v_e->'food_id') = 'number' then
            if (v_e->>'food_id') !~ '^[0-9]{1,18}$' then
                raise exception 'Invalid recipe' using errcode = 'P0001';
            end if;
            -- alimento del catálogo común o del propio hogar; cualquier otro, misma respuesta
            select f.id, f.name into v_food, v_fname from food f
            where f.id = (v_e->>'food_id')::bigint and (f.home_id is null or f.home_id = p_home);
            if v_food is null then
                raise exception 'Invalid recipe' using errcode = 'P0001';
            end if;
        end if;
        if coalesce(jsonb_typeof(v_e->'label'), 'null') not in ('null', 'string')
           or coalesce(jsonb_typeof(v_e->'unit'), 'null') not in ('null', 'string')
           or coalesce(jsonb_typeof(v_e->'quantity'), 'null') not in ('null', 'number')
           or coalesce(jsonb_typeof(v_e->'optional'), 'null') not in ('null', 'boolean') then
            raise exception 'Invalid recipe' using errcode = 'P0001';
        end if;
        v_label := coalesce(nullif(btrim(v_e->>'label'), ''), v_fname);
        -- 0061: sin food_id, se enlaza con el alimento de nombre exacto (del hogar o, si no, del común)
        if v_food is null and v_label is not null then
            select f.id into v_food from food f
            where f.name_norm = fn_meal_norm(v_label) and (f.home_id = p_home or f.home_id is null)
            order by (f.home_id is null), f.id limit 1;
        end if;
        v_qty := (v_e->>'quantity')::numeric;
        v_unit := coalesce(v_e->>'unit', 'ud');
        v_opt := coalesce((v_e->>'optional')::boolean, false);
        insert into recipe_ingredient (recipe_id, home_id, position, food_id, label, quantity, unit, optional)
        values (p_recipe, p_home, v_pos, v_food, v_label, v_qty, v_unit, v_opt);
        v_pos := v_pos + 1;
    end loop;
end $$;

-- ─────────────────── (d) Cálculo ───────────────────

-- Básicos de despensa (0061): salen como «despensa: comprobar» (pantry), no se excluyen. El agua no sale nunca.
create or replace function fn_meal_pantry_basic_names() returns text[]
language sql immutable as $$
    select array['sal', 'aceite', 'azucar', 'pimienta', 'vinagre']::text[]
$$;

-- Cantidad (en la unidad base de la familia) a la que equivale p_qty p_unit, o null si no se puede convertir.
-- Familias: g, ml, ud y 'compra' (la base es purchase_of del alimento: g, ml, ud o cdta).
create or replace function fn_meal_qty_to(p_qty numeric, p_unit text, p_fam text, p_gpu numeric,
    p_purchase_unit text default null, p_purchase_per numeric default null, p_purchase_of text default null)
returns numeric
language sql immutable as $$
    select case
        when p_qty is null then null
        when p_fam = 'compra' and p_unit = p_purchase_unit then p_qty * p_purchase_per
        when p_fam = 'compra' then fn_meal_qty_to(p_qty, p_unit, p_purchase_of, p_gpu)
        when p_fam = 'g' then case p_unit when 'g' then p_qty when 'kg' then p_qty * 1000
                                          when 'ud' then p_qty * p_gpu end
        when p_fam = 'ml' then case p_unit when 'ml' then p_qty when 'l' then p_qty * 1000 end
        when p_fam = 'ud' then case p_unit when 'ud' then p_qty when 'g' then p_qty / p_gpu
                                           when 'kg' then p_qty * 1000 / p_gpu end
        when p_fam = 'cdta' then case p_unit when 'cdta' then p_qty when 'cda' then p_qty * 3 when 'pizca' then p_qty / 8
                                             when 'g' then p_qty / 5 when 'ml' then p_qty / 5 end
    end
$$;

-- Cantidad comprable de una línea: g/ml a múltiplos de 10 (kg/l desde 1000, 2 decimales hacia arriba), ud entero hacia
-- arriba, unidad de compra entera y al menos 1; la despensa solo con cantidad si es g o ml; si no, sin cantidad.
create or replace function fn_meal_shopping_qty(p_total numeric, p_fam text, p_purchase_unit text, p_purchase_per numeric,
    out quantity numeric, out unit text)
language plpgsql immutable as $$
begin
    if p_fam = 'compra' then
        quantity := greatest(1, ceil(coalesce(p_total, 0) / p_purchase_per));
        unit := p_purchase_unit;
    elsif p_fam in ('g', 'ml', 'ud') and p_total is not null then
        select r.quantity, r.unit into quantity, unit from fn_meal_shopping_round(p_total, p_fam) r;
    else
        quantity := null;
        unit := case when p_fam in ('g', 'ml', 'ud') then p_fam else 'ud' end;
    end if;
end $$;

-- Fuentes de la Compra: una fila por (casilla cocinada, ingrediente) con su línea (agg_key = <alimento|n:nombre>|<familia>)
-- y la cantidad base. p_plan: solo ese plan (vista previa); nulo: todos los menús con compra del hogar.
create or replace function fn_meal_shopping_src(p_home bigint, p_plan bigint)
returns table (agg_key text, k0 text, fam text, round_fam text, plan_id bigint, plan_item_id bigint, recipe_id bigint,
    recipe_name text, food_id bigint, label text, section text, base numeric, base_unit text, optional boolean,
    pantry boolean, gpu numeric, purchase_unit text, purchase_per numeric, purchase_of text)
language sql stable security definer set search_path = public as $$
    with scope as (
        select p.id from meal_plan p
        where p.home_id = p_home and (case when p_plan is null then p.shopping_on else p.id = p_plan end)
    ), it as (
        select i.id, i.plan_id, i.day, i.position, i.kind, i.recipe_id, i.servings,
               coalesce(array_position(array['breakfast', 'midmorning', 'lunch', 'snack', 'dinner'], i.slot), 99) as si,
               (select count(*) from meal_plan_item_member m where m.item_id = i.id)::integer as nm
        from meal_plan_item i join scope s on s.id = i.plan_id
        where i.kind in ('recipe', 'leftovers')
    ), cooked as (
        select it.id, it.plan_id, it.day, it.si, it.position, it.recipe_id, r.name as rname, r.servings as rserv,
               coalesce(it.servings, nullif(it.nm, 0), r.servings) as rac
        from it join recipe r on r.id = it.recipe_id
        where it.kind = 'recipe'
    ), lo as (
        select coalesce(l.servings, nullif(l.nm, 0)) as rac0,
               (select c.id from cooked c where (c.day, c.si, c.position) < (l.day, l.si, l.position)
                order by c.day desc, c.si desc, c.position desc limit 1) as cooked_id
        from it l where l.kind = 'leftovers'
    ), tot as (
        select c.*, c.rac + coalesce((select sum(coalesce(lo.rac0, c.rac)) from lo where lo.cooked_id = c.id), 0) as rac_total
        from cooked c
    ), lines as (
        select t.plan_id, t.id as plan_item_id, t.recipe_id, t.rname, ri.food_id, ri.label, f.name as food_name,
               coalesce(f.section, 'otros') as section, f.grams_per_unit as gpu, ri.unit, ri.optional,
               coalesce(f.name_norm, fn_meal_norm(ri.label)) as nn,
               f.purchase_unit, f.purchase_per, f.purchase_of,
               case when ri.quantity > 0 and ri.unit <> 'al gusto' then ri.quantity * t.rac_total / t.rserv end as q
        from tot t
        join recipe_ingredient ri on ri.recipe_id = t.recipe_id
        left join food f on f.id = ri.food_id
        where ri.quantity is null or ri.quantity > 0 or ri.unit = 'al gusto'
    ), cls as (
        select l.*, coalesce(l.food_id::text, 'n:' || l.nn) as k0,
               (l.section in ('especias', 'aceites')
                or exists (select 1 from unnest(fn_meal_pantry_basic_names()) b where l.nn = b or l.nn like b || ' %')) as basic
        from lines l
        where not (l.nn = 'agua' or l.nn like 'agua %')
    ), f0 as (
        select c.*,
               case when c.basic then 'despensa'
                    when c.purchase_unit is not null then 'compra'
                    when c.q is null then 'gusto'
                    when c.unit in ('g', 'kg') then 'g'
                    when c.unit in ('ml', 'l') then 'ml'
                    when c.unit = 'ud' then 'ud'
                    else 'medida' end as fam0
        from cls c
    ), f1 as (
        -- «al gusto» y medidas pequeñas se juntan con la línea con cantidad del mismo alimento, si la hay
        select f0.*,
               min(case when f0.fam0 in ('g', 'ml', 'ud', 'compra', 'despensa') then f0.fam0 end) over (partition by f0.k0) as hard,
               bool_or(f0.fam0 = 'g') over (partition by f0.k0) as has_g
        from f0
    ), f2 as (
        select f1.*,
               case when f1.fam0 in ('gusto', 'medida') then coalesce(f1.hard, case f1.fam0 when 'medida' then 'despensa' else 'gusto' end)
                    when f1.fam0 = 'ud' and f1.gpu is not null and f1.has_g then 'g'
                    else f1.fam0 end as fam
        from f1
    )
    select f2.k0 || '|' || f2.fam, f2.k0, f2.fam,
           case when f2.fam = 'despensa' then case when f2.unit in ('g', 'kg') then 'g' when f2.unit in ('ml', 'l') then 'ml' end
                else f2.fam end,
           f2.plan_id, f2.plan_item_id, f2.recipe_id, f2.rname, f2.food_id, coalesce(f2.food_name, f2.label), f2.section,
           case when f2.fam = 'despensa' then
                    case when f2.unit in ('g', 'kg') then fn_meal_qty_to(f2.q, f2.unit, 'g', null)
                         when f2.unit in ('ml', 'l') then fn_meal_qty_to(f2.q, f2.unit, 'ml', null) end
                when f2.fam = 'compra' then fn_meal_qty_to(f2.q, f2.unit, f2.purchase_of, f2.gpu)
                when f2.fam in ('g', 'ml', 'ud') then fn_meal_qty_to(f2.q, f2.unit, f2.fam, f2.gpu)
           end,
           case when f2.fam = 'compra' then f2.purchase_of
                when f2.fam in ('g', 'ml', 'ud') then f2.fam
                when f2.fam = 'despensa' and f2.unit in ('g', 'kg') then 'g'
                when f2.fam = 'despensa' and f2.unit in ('ml', 'l') then 'ml' end,
           f2.optional, f2.fam = 'despensa', f2.gpu, f2.purchase_unit, f2.purchase_per, f2.purchase_of
    from f2
$$;

-- Líneas de la Compra. Con p_plan nulo (sincronización del hogar) resta lo cubierto por artículos de menú ya
-- comprados, «ya lo tengo» o quitados (cleared), casilla a casilla: misma línea → se resta la cantidad; mismo alimento
-- en otra familia → la casilla cuenta como cubierta. `total` va en la unidad base de `round_fam` (sin redondear).
create or replace function fn_meal_shopping_lines(p_home bigint, p_plan bigint)
returns table (agg_key text, label text, food_id bigint, section text, optional boolean, pantry boolean,
    round_fam text, total numeric, purchase_unit text, purchase_per numeric, quantity numeric, unit text,
    plan_id bigint, sources jsonb)
language sql stable security definer set search_path = public as $$
    with src as (
        select * from fn_meal_shopping_src(p_home, p_plan)
    ), per as (
        select s.agg_key, s.k0, s.plan_id, s.plan_item_id, s.recipe_id, s.recipe_name, min(s.base_unit) as base_unit,
               sum(s.base) as base
        from src s
        group by s.agg_key, s.k0, s.plan_id, s.plan_item_id, s.recipe_id, s.recipe_name
    ), cov as (
        select x.agg_key, regexp_replace(x.agg_key, '\|[^|]*$', '') as k0, (e->>'plan_item_id')::bigint as pi,
               sum((e->>'qty')::numeric) as q
        from shopping_item x, jsonb_array_elements(x.sources) e
        where p_plan is null and x.home_id = p_home and x.origin = 'menu' and (x.state <> 'pending' or x.cleared)
          and jsonb_typeof(e) = 'object' and e ? 'plan_item_id'
        group by x.agg_key, (e->>'plan_item_id')::bigint
    ), rem as (
        select p.*,
               case when exists (select 1 from cov c where c.agg_key = p.agg_key and c.pi = p.plan_item_id)
                        then p.base - coalesce((select sum(c.q) from cov c where c.agg_key = p.agg_key and c.pi = p.plan_item_id), p.base)
                    when exists (select 1 from cov c where c.k0 = p.k0 and c.pi = p.plan_item_id) then 0
                    else coalesce(p.base, -1) end as r
        from per p
    ), kept as (
        -- r = -1: sin cantidad («al gusto», despensa sin medida) y sin cubrir; r > 0: lo que falta
        select * from rem where r > 0.001 or r = -1
    ), agg as (
        select s.agg_key, coalesce(max(s.label) filter (where s.food_id is not null), min(s.label)) as label,
               max(s.food_id) as food_id, coalesce(max(s.section), 'otros') as section, bool_and(s.optional) as optional,
               bool_and(s.pantry) as pantry,
               case when count(distinct coalesce(s.round_fam, '-')) = 1 then min(s.round_fam) end as round_fam,
               min(s.purchase_unit) as purchase_unit, min(s.purchase_per) as purchase_per
        from src s
        where exists (select 1 from kept k where k.agg_key = s.agg_key)
        group by s.agg_key
    )
    select a.agg_key, a.label, a.food_id, a.section, a.optional, a.pantry, a.round_fam,
           (select sum(k.r) from kept k where k.agg_key = a.agg_key and k.r > 0),
           a.purchase_unit, a.purchase_per, q.quantity, q.unit,
           (select max(k.plan_id) from kept k where k.agg_key = a.agg_key),
           (select jsonb_agg(jsonb_build_object('plan_id', k.plan_id, 'plan_item_id', k.plan_item_id,
                                                'recipe_id', k.recipe_id, 'name', k.recipe_name,
                                                'qty', case when k.r > 0 then round(k.r, 2) end, 'unit', k.base_unit)
                             order by k.plan_item_id)
            from kept k where k.agg_key = a.agg_key)
    from agg a,
         lateral fn_meal_shopping_qty((select sum(k.r) from kept k where k.agg_key = a.agg_key and k.r > 0),
                                      coalesce(a.round_fam, case when a.pantry then 'despensa' else 'gusto' end),
                                      a.purchase_unit, a.purchase_per) q
$$;

-- Vista previa de un plan (misma forma que 0045 más optional y pantry): sin restar lo comprado.
drop function fn_meal_shopping_calc(bigint);
create function fn_meal_shopping_calc(p_plan_id bigint)
returns table (agg_key text, label text, food_id bigint, quantity numeric, unit text, section text, sources jsonb,
    optional boolean, pantry boolean)
language sql stable security definer set search_path = public as $$
    select l.agg_key, l.label, l.food_id, l.quantity, l.unit, l.section, l.sources, l.optional, l.pantry
    from meal_plan p, lateral fn_meal_shopping_lines(p.home_id, p.id) l
    where p.id = p_plan_id
    order by l.section, l.label, l.agg_key
$$;

create or replace function preview_meal_shopping(p_plan_id bigint) returns json
language plpgsql stable security definer set search_path = public as $$
declare
    v_home bigint;
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.view');
    if p_plan_id is null or not exists (select 1 from meal_plan p where p.id = p_plan_id and p.home_id = v_home) then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    return json_build_object('plan_id', p_plan_id, 'items', (
        select coalesce(json_agg(json_build_object('agg_key', c.agg_key, 'label', c.label, 'food_id', c.food_id,
                   'quantity', c.quantity, 'unit', c.unit, 'section', c.section, 'sources', c.sources,
                   'optional', c.optional, 'pantry', c.pantry)
               order by c.section, c.label, c.agg_key), '[]'::json)
        from fn_meal_shopping_calc(p_plan_id) c));
end $$;

-- ─────────────────── (e) Sincronización del hogar ───────────────────

drop index if exists shopping_item_plan_agg_uq;
-- Una línea pendiente y visible por alimento (y familia) en la Compra del hogar. Las cubiertas (compradas, «ya lo
-- tengo», quitadas) se quedan como huella de lo cubierto. Antes de crear el índice se deja una sola por clave.
update shopping_item s set cleared = true, updated_at = (now() at time zone 'UTC')
where s.origin = 'menu' and s.state = 'pending' and not s.cleared
  and exists (select 1 from shopping_item o where o.home_id = s.home_id and o.origin = 'menu' and o.state = 'pending'
              and not o.cleared and o.agg_key = s.agg_key and o.id < s.id)
  and s.qty_overridden;
delete from shopping_item s
where s.origin = 'menu' and s.state = 'pending' and not s.cleared and not s.qty_overridden;
update shopping_item s set cleared = true, updated_at = (now() at time zone 'UTC')
where s.origin = 'menu' and s.state = 'pending' and not s.cleared
  and exists (select 1 from shopping_item o where o.home_id = s.home_id and o.origin = 'menu' and o.state = 'pending'
              and not o.cleared and o.agg_key = s.agg_key and o.id < s.id);
create unique index shopping_item_home_agg_uq on shopping_item (home_id, agg_key)
    where origin = 'menu' and state = 'pending' and not cleared;

-- Familia base de un artículo para sumarle cantidades: la de su unidad (g, ml, ud) o 'compra'; la despensa no suma.
create or replace function fn_shopping_item_fam(p_unit text, p_pantry boolean) returns text
language sql immutable as $$
    select case when p_pantry then null
                when p_unit in ('g', 'kg') then 'g' when p_unit in ('ml', 'l') then 'ml' when p_unit = 'ud' then 'ud'
                when p_unit in ('bote', 'cabeza', 'manojo', 'paquete') then 'compra' end
$$;

-- Diff de la Compra del hogar contra los menús con compra (p_plan: el plan que la dispara, que queda con compra). Sin
-- comprobar permisos (lo llaman RPC que ya los comprueban, con el hogar bloqueado). Crea las líneas que faltan,
-- funde en ellas los manuales pendientes del mismo alimento (extra_qty) cuando la unidad se puede convertir, actualiza
-- las pendientes sin cantidad editada y borra las que ya no salen (si llevaban algo apuntado a mano, eso se queda como
-- artículo manual). Nunca toca comprados, «ya lo tengo», quitados ni cantidades editadas. Sube shopping_revision del
-- plan (o de cada plan con compra si no hay plan) solo si algo cambió. Devuelve {added, updated, removed}.
create or replace function fn_meal_shopping_sync(p_home bigint, p_plan bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
    v_add integer := 0;
    v_upd integer := 0;
    v_del integer := 0;
    v_n integer;
    v_new bigint[];
    r record;
    v_conv numeric;
begin
    if p_plan is not null then
        update meal_plan p set shopping_on = true where p.id = p_plan and p.home_id = p_home and not p.shopping_on;
    end if;
    -- lo que sobra: si llevaba algo apuntado a mano, pasa a manual con eso; si no, se borra
    update shopping_item s set origin = 'manual', plan_id = null, agg_key = null, sources = '[]'::jsonb,
        quantity = (fn_meal_shopping_qty(s.extra_qty, fn_shopping_item_fam(s.unit, s.pantry), null, null)).quantity,
        extra_qty = null, updated_at = (now() at time zone 'UTC')
    where s.home_id = p_home and s.origin = 'menu' and s.state = 'pending' and not s.cleared and s.extra_qty > 0
      and fn_shopping_item_fam(s.unit, s.pantry) in ('g', 'ml', 'ud')
      and not exists (select 1 from fn_meal_shopping_lines(p_home, null) c where c.agg_key = s.agg_key);
    delete from shopping_item s
    where s.home_id = p_home and s.origin = 'menu' and s.state = 'pending' and not s.cleared
      and not exists (select 1 from fn_meal_shopping_lines(p_home, null) c where c.agg_key = s.agg_key);
    get diagnostics v_del = row_count;
    -- las que faltan
    with ins as (
        insert into shopping_item (home_id, label, food_id, quantity, unit, section, origin, plan_id, agg_key,
                                   sources, optional, pantry, created_by)
        select p_home, c.label, c.food_id, c.quantity, c.unit, c.section, 'menu', c.plan_id, c.agg_key, c.sources,
               c.optional, c.pantry, fn_my_user_id()
        from fn_meal_shopping_lines(p_home, null) c
        where not exists (select 1 from shopping_item s where s.home_id = p_home and s.origin = 'menu'
                          and s.state = 'pending' and not s.cleared and s.agg_key = c.agg_key)
        returning id)
    select coalesce(array_agg(id), array[]::bigint[]) into v_new from ins;
    v_add := cardinality(v_new);
    -- manuales pendientes del mismo alimento: se suman a la línea del menú si la unidad se puede convertir
    for r in
        select m.id as mid, m.quantity as mq, m.unit as mu, s.id as sid, c.round_fam, f.grams_per_unit as gpu,
               c.purchase_unit, c.purchase_per, f.purchase_of
        from shopping_item m
        join shopping_item s on s.home_id = m.home_id and s.origin = 'menu' and s.state = 'pending' and not s.cleared
        join fn_meal_shopping_lines(p_home, null) c on c.agg_key = s.agg_key
        left join food f on f.id = s.food_id
        where m.home_id = p_home and m.origin = 'manual' and m.state = 'pending' and not m.cleared
          and ((m.food_id is not null and m.food_id = s.food_id)
               or (m.food_id is null and s.food_id is null and fn_meal_norm(m.label) = fn_meal_norm(s.label)))
        order by m.id
    loop
        v_conv := case when r.mq is null then 0
                       when r.round_fam in ('g', 'ml', 'ud', 'compra')
                           then fn_meal_qty_to(r.mq, r.mu, r.round_fam, r.gpu, r.purchase_unit, r.purchase_per, r.purchase_of) end;
        continue when v_conv is null;
        -- una sola fusión por manual (si hubiera dos líneas del mismo alimento, la primera)
        continue when not exists (select 1 from shopping_item m where m.id = r.mid);
        update shopping_item s set extra_qty = nullif(coalesce(s.extra_qty, 0) + v_conv, 0),
            updated_at = (now() at time zone 'UTC')
        where s.id = r.sid;
        delete from shopping_item m where m.id = r.mid;
        if not (r.sid = any (v_new)) then
            v_upd := v_upd + 1;
        end if;
    end loop;
    -- cantidades de las pendientes sin editar (con lo apuntado a mano)
    with t as (
        select s.id, q.quantity, q.unit, c.section, c.food_id, c.optional, c.pantry,
               (s.quantity is distinct from q.quantity or s.unit <> q.unit or s.optional <> c.optional
                or s.pantry <> c.pantry) as changed
        from shopping_item s
        join fn_meal_shopping_lines(p_home, null) c on c.agg_key = s.agg_key,
             lateral fn_meal_shopping_qty(case when c.total is null and s.extra_qty is null then null
                                               else coalesce(c.total, 0) + coalesce(s.extra_qty, 0) end,
                                          coalesce(c.round_fam, case when c.pantry then 'despensa' else 'gusto' end),
                                          c.purchase_unit, c.purchase_per) q
        where s.home_id = p_home and s.origin = 'menu' and s.state = 'pending' and not s.cleared and not s.qty_overridden
    ), u as (
        update shopping_item s set quantity = t.quantity, unit = t.unit, section = t.section, food_id = t.food_id,
            optional = t.optional, pantry = t.pantry,
            updated_at = case when t.changed then (now() at time zone 'UTC') else s.updated_at end
        from t
        where s.id = t.id and (t.changed or s.food_id is distinct from t.food_id or s.section <> t.section)
        returning s.id, t.changed)
    select count(*) filter (where u.changed and not (u.id = any (v_new))) into v_n from u;
    v_upd := v_upd + v_n;
    -- solo metadatos («para qué plato», plan más reciente): no cuenta como cambio ni sube la revisión
    update shopping_item s set sources = c.sources, plan_id = c.plan_id
    from fn_meal_shopping_lines(p_home, null) c
    where s.home_id = p_home and s.origin = 'menu' and s.state = 'pending' and not s.cleared
      and s.agg_key = c.agg_key and (s.sources is distinct from c.sources or s.plan_id is distinct from c.plan_id);
    if v_add + v_upd + v_del > 0 then
        update meal_plan p set shopping_revision = p.shopping_revision + 1
        where p.home_id = p_home and (p.id = p_plan or (p_plan is null and p.shopping_on));
        insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
        values (p_home, fn_my_user_id(), 'shopping.sync', 'meal_plan', p_plan,
                jsonb_build_object('added', v_add, 'updated', v_upd, 'removed', v_del));
    end if;
    return jsonb_build_object('added', v_add, 'updated', v_upd, 'removed', v_del);
end $$;

-- Sincroniza la compra con el plan (cuerpo de 0045; un plan en draft genera compra solo si ya la tenía: shopping_on).
create or replace function sync_meal_shopping(p_plan_id bigint, p_client_request_id uuid default null) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_home bigint;
    v_plan meal_plan%rowtype;
    v_kind text;
    v_rid bigint;
    v_res jsonb;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.shopping.edit');
    perform fn_home_write_lock(v_home);
    if p_client_request_id is not null then
        perform pg_advisory_xact_lock(hashtextextended('client_request:' || v_me || ':' || p_client_request_id::text, 0));
        select cr.kind, cr.resource_id, cr.result into v_kind, v_rid, v_res from client_request cr
        where cr.app_user_id = v_me and cr.client_request_id = p_client_request_id;
        if found then
            if v_kind <> 'meal_shopping_sync' or v_rid <> p_plan_id then
                raise exception 'Invalid client_request_id' using errcode = 'P0001';
            end if;
            return coalesce(v_res, jsonb_build_object('added', 0, 'updated', 0, 'removed', 0))::json;
        end if;
    end if;
    select * into v_plan from meal_plan p where p.id = p_plan_id and p.home_id = v_home for update;
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    if v_plan.status = 'archived' then
        raise exception 'Invalid meal plan' using errcode = 'P0001';
    end if;
    if v_plan.status = 'draft' and not v_plan.shopping_on then
        v_res := jsonb_build_object('added', 0, 'updated', 0, 'removed', 0);
    else
        v_res := fn_meal_shopping_sync(v_home, v_plan.id);
    end if;
    if p_client_request_id is not null then
        insert into client_request (app_user_id, client_request_id, kind, resource_id, result)
        values (v_me, p_client_request_id, 'meal_shopping_sync', p_plan_id, v_res);
    end if;
    return v_res::json;
end $$;

-- ─────────────────── (f) Menú: raciones explícitas y rellenar semanas aceptadas ───────────────────
-- Cuerpo de 0059 con: servings solo si viene (nulo = comensales), p_keep_accepted (rellenar casillas vacías de un plan
-- aceptado sin que vuelva a borrador) y la sincronización por meal_plan.shopping_on.

drop function upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean);

create or replace function upsert_meal_plan_items(p_week_start date, p_expected_revision integer,
    p_items jsonb default null, p_delete_ids bigint[] default null, p_client_request_id uuid default null,
    p_origin text default 'user', p_edit_accepted boolean default false, p_keep_accepted boolean default false)
returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_home bigint;
    v_crk text;
    v_crid bigint;
    v_state text;
    v_has_state boolean;
    v_keep boolean := false;
    v_plan meal_plan%rowtype;
    v_e jsonb;
    v_item bigint;
    v_old meal_plan_item%rowtype;
    v_day date;
    v_slot text;
    v_kind text;
    v_pos integer;
    v_recipe bigint;
    v_title text;
    v_serv integer;
    v_cook bigint;
    v_rname text;
    v_rserv integer;
    v_members bigint[];
    v_m jsonb;
    v_n integer := 0;
    v_del integer := 0;
    v_keys text[] := array['id', 'day', 'slot', 'position', 'kind', 'recipe_id', 'title', 'servings',
        'cook_member_id', 'members', 'state'];
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.plan.manage');
    if p_week_start is null or p_expected_revision is null or p_expected_revision < 0
       or (p_items is not null and (jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 200))
       or coalesce(cardinality(p_delete_ids), 0) > 200
       or p_origin is null or p_origin <> all (array['user', 'kito']) then
        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'bad_request';
    end if;
    perform fn_home_write_lock(v_home);
    perform fn_meal_profile_ensure(v_home);
    if extract(isodow from p_week_start)::integer <> (select p.week_start_day from meal_profile p where p.home_id = v_home) then
        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'week_start_day';
    end if;
    -- 0048: reintento idempotente (misma clave del mismo usuario): devuelve el plan tal como está, sin aplicar
    -- otra vez los cambios ni exigir la revisión de entonces.
    if p_client_request_id is not null then
        perform pg_advisory_xact_lock(hashtextextended('client_request:' || v_me || ':' || p_client_request_id::text, 0));
        select cr.kind, cr.resource_id into v_crk, v_crid from client_request cr
        where cr.app_user_id = v_me and cr.client_request_id = p_client_request_id;
        if found then
            if v_crk <> 'meal_plan' then
                raise exception 'Invalid client_request_id' using errcode = 'P0001';
            end if;
            if not exists (select 1 from meal_plan p where p.id = v_crid and p.home_id = v_home) then
                raise exception 'Not Found' using errcode = 'P0002';
            end if;
            return fn_meal_plan_json(v_crid);
        end if;
    end if;
    select * into v_plan from meal_plan p
    where p.home_id = v_home and p.week_start = p_week_start and p.status <> 'archived' for update;
    if not found then
        if p_expected_revision <> 0 then
            raise exception 'Stale meal plan revision' using errcode = 'P0001';
        end if;
        begin
            insert into meal_plan (home_id, week_start, revision, origin) values (v_home, p_week_start, 0, p_origin)
            returning * into v_plan;
        exception when unique_violation then
            raise exception 'Stale meal plan revision' using errcode = 'P0001';
        end;
    elsif v_plan.revision <> p_expected_revision then
        raise exception 'Stale meal plan revision' using errcode = 'P0001';
    end if;
    -- 0048: Kito no edita un menú aceptado (la persona lo cambia en la app, que lo devuelve a borrador).
    -- 0059: salvo con p_edit_accepted, que el MCP solo envía cuando la persona lo pide de forma expresa.
    -- 0061: o con p_keep_accepted, que solo rellena casillas vacías y deja el plan aceptado.
    v_keep := coalesce(p_keep_accepted, false) and v_plan.status = 'accepted';
    if p_origin = 'kito' and v_plan.status = 'accepted' and not coalesce(p_edit_accepted, false) and not v_keep then
        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'plan_accepted';
    end if;
    if v_keep and coalesce(cardinality(p_delete_ids), 0) > 0 then
        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'keep_only_new';
    end if;

    begin
        if p_delete_ids is not null then
            -- 0048: Kito no borra casillas bloqueadas.
            if p_origin = 'kito' and exists (select 1 from meal_plan_item i
                    where i.plan_id = v_plan.id and i.id = any (p_delete_ids) and i.state = 'locked') then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_locked';
            end if;
            delete from meal_plan_item where plan_id = v_plan.id and id = any (p_delete_ids);
            get diagnostics v_del = row_count;
        end if;
        for v_e in select e from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) e loop
            if jsonb_typeof(v_e) <> 'object' or exists (select 1 from jsonb_object_keys(v_e) k where k <> all (v_keys))
               or coalesce(jsonb_typeof(v_e->'day'), '') <> 'string'
               or coalesce(jsonb_typeof(v_e->'slot'), '') <> 'string'
               or coalesce(jsonb_typeof(v_e->'kind'), '') <> 'string'
               or coalesce(jsonb_typeof(v_e->'position'), 'number') <> 'number'
               or coalesce(jsonb_typeof(v_e->'recipe_id'), 'null') not in ('null', 'number')
               or coalesce(jsonb_typeof(v_e->'title'), 'null') not in ('null', 'string')
               or coalesce(jsonb_typeof(v_e->'servings'), 'null') not in ('null', 'number')
               or coalesce(jsonb_typeof(v_e->'cook_member_id'), 'null') not in ('null', 'number')
               or coalesce(jsonb_typeof(v_e->'id'), 'number') <> 'number'
               or coalesce(jsonb_typeof(v_e->'state'), 'null') not in ('null', 'string')
               or (v_e ? 'members' and jsonb_typeof(v_e->'members') <> 'array') then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_shape:' || (v_n + 1);
            end if;
            v_day := (v_e->>'day')::date;
            v_slot := v_e->>'slot';
            v_kind := v_e->>'kind';
            v_pos := coalesce((v_e->>'position')::integer, 0);
            v_recipe := (v_e->>'recipe_id')::bigint;
            v_title := btrim(coalesce(v_e->>'title', ''));
            v_serv := (v_e->>'servings')::integer;
            v_cook := (v_e->>'cook_member_id')::bigint;
            v_has_state := v_e ? 'state';
            -- 0061: rellenar un plan aceptado = solo casillas nuevas en franjas vacías
            if v_keep and v_e ? 'id' then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'keep_only_new:' || (v_n + 1);
            end if;
            if v_keep and exists (select 1 from meal_plan_item i where i.plan_id = v_plan.id and i.day = v_day and i.slot = v_slot) then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'slot_taken:' || (v_n + 1);
            end if;
            v_state := v_e->>'state';
            -- 0048: estado de casilla rejected | locked (null = normal); Kito no puede bloquear.
            if v_state is not null and (v_state <> all (array['rejected', 'locked'])
                    or (p_origin = 'kito' and v_state = 'locked')) then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_state:' || (v_n + 1);
            end if;
            if v_day < p_week_start or v_day > p_week_start + 6 then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_day:' || (v_n + 1);
            end if;
            if v_kind <> all (array['recipe', 'free_text', 'leftovers', 'eat_out']) then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_kind:' || (v_n + 1);
            end if;
            -- casilla existente del propio plan (otra o de otro hogar: misma respuesta)
            v_item := null;
            if v_e ? 'id' then
                select * into v_old from meal_plan_item i
                where i.id = (v_e->>'id')::bigint and i.plan_id = v_plan.id;
                if not found then
                    raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_not_found:' || (v_n + 1);
                end if;
                v_item := v_old.id;
                -- 0048: la reproposición de Kito no toca una casilla bloqueada.
                if p_origin = 'kito' and v_old.state = 'locked' then
                    raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'item_locked:' || (v_n + 1);
                end if;
            end if;
            if v_kind = 'recipe' then
                if v_recipe is not null then
                    -- 0059: una receta común (precargada) se copia al hogar y la casilla usa la copia
                    v_recipe := coalesce(fn_meal_recipe_for_home(v_home, v_recipe, v_me), v_recipe);
                    select r.name, r.servings into v_rname, v_rserv from recipe r
                    where r.id = v_recipe and r.home_id = v_home;
                    if not found then
                        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'recipe_not_found:' || (v_n + 1);
                    end if;
                    v_title := v_rname;
                    -- 0061: sin raciones explícitas la casilla queda en nulo (cuentan los comensales)
                elsif v_item is not null and v_old.kind = 'recipe' and v_old.recipe_id is null then
                    -- receta borrada: la casilla conserva su título
                    v_title := coalesce(nullif(v_title, ''), v_old.title);
                else
                    raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'recipe_required:' || (v_n + 1);
                end if;
            elsif v_recipe is not null then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'recipe_not_allowed:' || (v_n + 1);
            elsif v_kind = 'free_text' and v_title = '' then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'title_required:' || (v_n + 1);
            end if;
            if v_cook is not null and not exists (
                    select 1 from home_member hm where hm.id = v_cook and hm.home_id = v_home and hm.kind <> 'pet') then
                raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'cook_not_member:' || (v_n + 1);
            end if;
            -- comensales
            v_members := null;
            if v_e ? 'members' then
                v_members := array[]::bigint[];
                for v_m in select m from jsonb_array_elements(v_e->'members') m loop
                    if jsonb_typeof(v_m) <> 'number' or (v_m #>> '{}') !~ '^[0-9]{1,18}$' then
                        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'member_shape:' || (v_n + 1);
                    end if;
                    v_members := v_members || (v_m #>> '{}')::bigint;
                end loop;
                if exists (select 1 from unnest(v_members) x
                           where not exists (select 1 from home_member hm
                                             where hm.id = x and hm.home_id = v_home and hm.kind <> 'pet')) then
                    raise exception 'Invalid meal plan' using errcode = 'P0001', detail = 'member_not_in_home:' || (v_n + 1);
                end if;
            elsif v_item is null then
                select coalesce(array_agg(pm.home_member_id order by pm.home_member_id), array[]::bigint[])
                into v_members from meal_profile_member pm
                where pm.home_id = v_home
                  and not exists (select 1 from meal_schedule s
                                  where s.home_member_id = pm.home_member_id
                                    and s.weekday = extract(isodow from v_day)::integer
                                    and s.slot = v_slot and s.status <> 'home');
            end if;
            if v_item is null then
                insert into meal_plan_item (plan_id, home_id, day, slot, position, kind, recipe_id, title, servings, cook_member_id, state)
                values (v_plan.id, v_home, v_day, v_slot, v_pos, v_kind, v_recipe, v_title, v_serv, v_cook, v_state)
                returning id into v_item;
            else
                update meal_plan_item i set day = v_day, slot = v_slot, position = v_pos, kind = v_kind,
                    recipe_id = v_recipe, title = v_title, servings = v_serv, cook_member_id = v_cook,
                    state = case when v_has_state then v_state else i.state end
                where i.id = v_item;
            end if;
            if v_members is not null then
                delete from meal_plan_item_member where item_id = v_item;
                insert into meal_plan_item_member (item_id, home_id, member_id)
                select v_item, v_home, x from (select distinct unnest(v_members) as x) d;
            end if;
            v_n := v_n + 1;
        end loop;
        -- la unicidad (plan, día, franja, posición) se difiere para permitir intercambios dentro de la llamada
        set constraints meal_plan_item_pos_uq immediate;
        set constraints meal_plan_item_pos_uq deferred;
    exception when check_violation or not_null_violation or unique_violation or foreign_key_violation
        or invalid_text_representation or numeric_value_out_of_range or invalid_parameter_value
        or datatype_mismatch or invalid_datetime_format or datetime_field_overflow then
        -- 0059: el detalle dice qué falló (la unicidad diferida se comprueba al final, sin número de casilla)
        raise exception 'Invalid meal plan' using errcode = 'P0001', detail = case
            when sqlstate = '23505' then 'slot_taken'
            when sqlstate in ('22007', '22008') then 'item_day:' || (v_n + 1)
            else 'item_value:' || (v_n + 1) end;
    end;

    update meal_plan p set status = case when v_keep then 'accepted' else 'draft' end,
        accepted_at = case when v_keep then p.accepted_at end, accepted_by = case when v_keep then p.accepted_by end,
        revision = p.revision + 1, updated_at = (now() at time zone 'UTC')
    where p.id = v_plan.id;
    insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
    values (v_home, v_me, 'meal.plan.update', 'meal_plan', v_plan.id,
            jsonb_build_object('week_start', p_week_start, 'items', v_n, 'deleted', v_del, 'origin', p_origin,
                               'edit_accepted', v_plan.status = 'accepted' and not v_keep, 'keep_accepted', v_keep));
    -- 0045 (decisión 3): si el plan estaba aceptado antes de la edición, la compra refleja el último menú
    -- aunque el plan vuelva a draft; un plan que no estaba aceptado no genera compra.
    -- 0061: «ya tenía compra» es meal_plan.shopping_on (las líneas son del hogar, no de un plan).
    if v_plan.status = 'accepted' or v_plan.shopping_on then
        perform fn_meal_shopping_sync(v_home, v_plan.id);
    end if;
    if p_client_request_id is not null then
        insert into client_request (app_user_id, client_request_id, kind, resource_id)
        values (v_me, p_client_request_id, 'meal_plan', v_plan.id);
    end if;
    return fn_meal_plan_json(v_plan.id);
end $$;

-- ─────────────────── (g) Artículos ───────────────────

create or replace function fn_shopping_item_json(p_id bigint) returns json
language sql stable security definer set search_path = public as $$
    select json_build_object('id', s.id, 'label', s.label, 'food_id', s.food_id, 'quantity', s.quantity,
        'unit', s.unit, 'section', s.section, 'origin', s.origin, 'plan_id', s.plan_id, 'sources', s.sources,
        'qty_overridden', s.qty_overridden, 'state', s.state, 'checked_at', s.checked_at,
        'checked_by', s.checked_by, 'created_at', s.created_at, 'updated_at', s.updated_at,
        'optional', s.optional, 'pantry', s.pantry, 'extra_qty', s.extra_qty)
    from shopping_item s where s.id = p_id
$$;

-- Alta a mano (cuerpo de 0045). 0061: una línea por alimento. Si ya hay un artículo pendiente y visible del mismo
-- alimento (food_id, o el mismo nombre sin alimento; sin food_id se busca el alimento de nombre exacto), se suma a
-- él: a uno manual en su unidad (si se puede convertir) y a uno del menú como extra_qty (la sincronización recalcula
-- su cantidad). Sin cantidad, devuelve ese artículo sin cambiarlo. Si las unidades no se pueden convertir, artículo
-- nuevo. Con p_client_request_id un reintento devuelve el mismo artículo sin volver a sumar.
create or replace function create_shopping_item(p_label text, p_quantity numeric default null,
    p_unit text default null, p_section text default null, p_food_id bigint default null,
    p_client_request_id uuid default null) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_me bigint := fn_my_user_id();
    v_home bigint;
    v_id bigint;
    v_kind text;
    v_fname text;
    v_fsec text;
    v_food bigint := p_food_id;
    v_gpu numeric;
    v_label text;
    v_unit text := coalesce(p_unit, 'ud');
    v_section text;
    v_json json;
    v_t shopping_item%rowtype;
    v_fam text;
    v_conv numeric;
    v_pu text;
    v_pp numeric;
    v_po text;
begin
    if v_me is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.shopping.edit');
    perform fn_home_write_lock(v_home);
    if p_client_request_id is not null then
        perform pg_advisory_xact_lock(hashtextextended('client_request:' || v_me || ':' || p_client_request_id::text, 0));
        select cr.kind, cr.resource_id into v_kind, v_id from client_request cr
        where cr.app_user_id = v_me and cr.client_request_id = p_client_request_id;
        if found then
            if v_kind <> 'shopping_item' then
                raise exception 'Invalid client_request_id' using errcode = 'P0001';
            end if;
            if exists (select 1 from shopping_item s where s.id = v_id and s.home_id = v_home) then
                v_json := fn_shopping_item_json(v_id);
            end if;
            if v_json is null then
                raise exception 'Not Found' using errcode = 'P0002';
            end if;
            return v_json;
        end if;
    end if;
    if p_food_id is not null then
        select f.name, f.section into v_fname, v_fsec from food f
        where f.id = p_food_id and (f.home_id is null or f.home_id = v_home);
        if not found then
            raise exception 'Invalid shopping item' using errcode = 'P0001';
        end if;
    elsif nullif(btrim(p_label), '') is not null then
        select f.id, f.section into v_food, v_fsec from food f
        where f.name_norm = fn_meal_norm(p_label) and (f.home_id = v_home or f.home_id is null)
        order by (f.home_id is null), f.id limit 1;
    end if;
    v_label := coalesce(nullif(btrim(p_label), ''), v_fname);
    v_section := coalesce(p_section, v_fsec, 'otros');
    if v_label is null or char_length(v_label) > 120
       or v_unit <> all (array['g', 'kg', 'ml', 'l', 'ud', 'cda', 'cdta', 'pizca', 'bote', 'cabeza', 'manojo', 'paquete'])
       or v_section <> all (array['verdura', 'fruta', 'carne', 'embutido', 'pescado', 'marisco', 'lacteos', 'huevos',
           'legumbres', 'cereales', 'panaderia', 'despensa', 'aceites', 'especias', 'bebidas', 'congelados', 'otros'])
       or (p_quantity is not null and (p_quantity < 0 or p_quantity >= 10000000000)) then
        raise exception 'Invalid shopping item' using errcode = 'P0001';
    end if;
    select f.grams_per_unit, f.purchase_unit, f.purchase_per, f.purchase_of into v_gpu, v_pu, v_pp, v_po
    from food f where f.id = v_food;
    -- 0061: el mismo alimento ya pendiente en la lista → se suma ahí (primero la línea del menú)
    select s.* into v_t from shopping_item s
    where s.home_id = v_home and s.state = 'pending' and not s.cleared
      and ((v_food is not null and s.food_id = v_food)
           or (v_food is null and s.food_id is null and fn_meal_norm(s.label) = fn_meal_norm(v_label)))
    order by (s.origin = 'menu') desc, s.id limit 1;
    if found then
        v_fam := fn_shopping_item_fam(v_t.unit, v_t.pantry);
        if p_quantity is null then
            v_id := v_t.id;
        elsif v_t.origin = 'menu' and v_fam is not null and not v_t.qty_overridden then
            v_conv := fn_meal_qty_to(p_quantity, v_unit, v_fam, v_gpu, v_pu, v_pp, v_po);
            if v_conv is not null then
                update shopping_item s set extra_qty = coalesce(s.extra_qty, 0) + v_conv,
                    updated_at = (now() at time zone 'UTC')
                where s.id = v_t.id;
                perform fn_meal_shopping_sync(v_home, null);
                v_id := v_t.id;
            end if;
        elsif v_t.quantity is null then
            if v_t.origin = 'manual' then
                update shopping_item s set quantity = p_quantity, unit = v_unit, updated_at = (now() at time zone 'UTC')
                where s.id = v_t.id;
                v_id := v_t.id;
            end if;
        elsif v_fam is not null and v_fam <> 'compra' or v_t.unit = v_unit then
            -- a un manual (o a una cantidad editada): en la unidad del artículo
            v_conv := case when v_t.unit = v_unit then p_quantity
                           else fn_meal_qty_to(p_quantity, v_unit, v_fam, v_gpu)
                                / case v_t.unit when 'kg' then 1000 when 'l' then 1000 else 1 end end;
            if v_conv is not null then
                update shopping_item s set quantity = round(s.quantity + v_conv, 2),
                    qty_overridden = s.qty_overridden or s.origin = 'menu', updated_at = (now() at time zone 'UTC')
                where s.id = v_t.id;
                v_id := v_t.id;
            end if;
        end if;
    end if;
    if v_id is null then
        insert into shopping_item (home_id, label, food_id, quantity, unit, section, origin, created_by)
        values (v_home, v_label, v_food, p_quantity, v_unit, v_section, 'manual', v_me)
        returning id into v_id;
    end if;
    if p_client_request_id is not null then
        insert into client_request (app_user_id, client_request_id, kind, resource_id)
        values (v_me, p_client_request_id, 'shopping_item', v_id);
    end if;
    insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
    values (v_home, v_me, 'shopping.item.create', 'shopping_item', v_id,
            jsonb_build_object('label', v_label, 'merged', v_t.id is not null and v_t.id = v_id));
    return fn_shopping_item_json(v_id);
end $$;

-- Editar un artículo (0061: también la etiqueta; la cantidad pasa a opcional). Con cantidad, el artículo queda con la
-- cantidad editada (qty_overridden, sin lo apuntado aparte) y la sincronización ya no la toca. La unidad solo con
-- cantidad.
drop function update_shopping_item_qty(bigint, numeric, text);
create function update_shopping_item_qty(p_item_id bigint, p_quantity numeric default null, p_unit text default null,
    p_label text default null)
returns json
language plpgsql security definer set search_path = public as $$
declare
    v_home bigint;
    v_item shopping_item%rowtype;
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.shopping.edit');
    perform fn_home_write_lock(v_home);
    select * into v_item from shopping_item s where s.id = p_item_id and s.home_id = v_home for update;
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    if (p_quantity is null and p_label is null)
       or (p_quantity is null and p_unit is not null)
       or (p_quantity is not null and (p_quantity < 0 or p_quantity >= 10000000000))
       or (p_label is not null and (btrim(p_label) = '' or char_length(btrim(p_label)) > 120))
       or (p_unit is not null and p_unit <> all (array['g', 'kg', 'ml', 'l', 'ud', 'cda', 'cdta', 'pizca', 'bote',
                                                       'cabeza', 'manojo', 'paquete'])) then
        raise exception 'Invalid shopping item' using errcode = 'P0001';
    end if;
    update shopping_item s set
        quantity = case when p_quantity is not null then p_quantity else s.quantity end,
        unit = case when p_quantity is not null then coalesce(p_unit, s.unit) else s.unit end,
        qty_overridden = s.qty_overridden or p_quantity is not null,
        extra_qty = case when p_quantity is not null then null else s.extra_qty end,
        label = coalesce(btrim(p_label), s.label),
        updated_at = (now() at time zone 'UTC')
    where s.id = v_item.id;
    insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
    values (v_home, fn_my_user_id(), 'shopping.item.update', 'shopping_item', v_item.id,
            jsonb_strip_nulls(jsonb_build_object('quantity', p_quantity, 'unit', p_unit, 'label', p_label)));
    return fn_shopping_item_json(v_item.id);
end $$;

-- Quitar un artículo. Uno manual se borra; uno de origen menu se oculta (cleared) en su estado: 0061 ya no lo marca
-- «ya lo tengo» (quitado de la lista ≠ lo tengo). La sincronización no lo vuelve a crear.
create or replace function delete_shopping_item(p_item_id bigint) returns json
language plpgsql security definer set search_path = public as $$
declare
    v_home bigint;
    v_item shopping_item%rowtype;
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.shopping.edit');
    perform fn_home_write_lock(v_home);
    select * into v_item from shopping_item s where s.id = p_item_id and s.home_id = v_home for update;
    if not found then
        raise exception 'Not Found' using errcode = 'P0002';
    end if;
    if v_item.origin = 'menu' then
        update shopping_item s set cleared = true, updated_at = (now() at time zone 'UTC')
        where s.id = v_item.id;
    else
        delete from shopping_item s where s.id = v_item.id;
    end if;
    insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
    values (v_home, fn_my_user_id(), 'shopping.item.delete', 'shopping_item', v_item.id,
            jsonb_build_object('label', v_item.label, 'origin', v_item.origin));
    return json_build_object('id', v_item.id, 'deleted', true);
end $$;

-- Rehacer la Compra del menú. Vuelve a pendiente (borrándolas para recalcular) las líneas del menú marcadas «ya lo
-- tengo» y las de cantidad editada; con p_drop_manual quita además los manuales pendientes del mismo alimento que una
-- línea del menú (los que se apuntaron para corregir una cantidad). Lo comprado y lo quitado no se toca. Con
-- p_dry_run (por defecto) solo dice qué haría. Devuelve {dry_run, skipped, edited, manual_duplicates, sync?}.
create or replace function regenerate_meal_shopping(p_drop_manual boolean default false, p_dry_run boolean default true)
returns json
language plpgsql security definer set search_path = public as $$
declare
    v_home bigint;
    v_skip json;
    v_edit json;
    v_dup json;
    v_sync jsonb;
begin
    if fn_my_user_id() is null then
        raise exception 'Not Allowed' using errcode = '42501';
    end if;
    v_home := fn_home_for_root_create();
    perform fn_require_permission(v_home, 'menu.shopping.edit');
    perform fn_home_write_lock(v_home);
    select coalesce(json_agg(json_build_object('id', s.id, 'label', s.label, 'quantity', s.quantity, 'unit', s.unit)
                             order by s.label, s.id), '[]'::json) into v_skip
    from shopping_item s where s.home_id = v_home and s.origin = 'menu' and s.state = 'skipped' and not s.cleared;
    select coalesce(json_agg(json_build_object('id', s.id, 'label', s.label, 'quantity', s.quantity, 'unit', s.unit)
                             order by s.label, s.id), '[]'::json) into v_edit
    from shopping_item s where s.home_id = v_home and s.origin = 'menu' and s.state = 'pending' and not s.cleared
      and (s.qty_overridden or s.extra_qty is not null);
    select coalesce(json_agg(json_build_object('id', m.id, 'label', m.label, 'quantity', m.quantity, 'unit', m.unit)
                             order by m.label, m.id), '[]'::json) into v_dup
    from shopping_item m
    where m.home_id = v_home and m.origin = 'manual' and m.state = 'pending' and not m.cleared
      and exists (select 1 from shopping_item s
                  where s.home_id = v_home and s.origin = 'menu' and not s.cleared and s.state in ('pending', 'skipped')
                    and ((m.food_id is not null and s.food_id = m.food_id)
                         or (m.food_id is null and fn_meal_norm(s.label) = fn_meal_norm(m.label))));
    if coalesce(p_dry_run, true) then
        return json_build_object('dry_run', true, 'skipped', v_skip, 'edited', v_edit, 'manual_duplicates', v_dup);
    end if;
    delete from shopping_item s where s.home_id = v_home and s.origin = 'menu' and not s.cleared
      and (s.state = 'skipped' or (s.state = 'pending' and (s.qty_overridden or s.extra_qty is not null)));
    if coalesce(p_drop_manual, false) then
        delete from shopping_item m
        where m.home_id = v_home and m.id in (select (e->>'id')::bigint from json_array_elements(v_dup) e);
    end if;
    v_sync := fn_meal_shopping_sync(v_home, null);
    insert into audit_log (home_id, actor_app_user_id, action, target_type, target_id, payload)
    values (v_home, fn_my_user_id(), 'shopping.regenerate', 'home', v_home,
            jsonb_build_object('skipped', json_array_length(v_skip), 'edited', json_array_length(v_edit),
                               'manual_dropped', case when p_drop_manual then json_array_length(v_dup) else 0 end));
    return json_build_object('dry_run', false, 'skipped', v_skip, 'edited', v_edit,
                             'manual_duplicates', v_dup, 'manual_dropped', coalesce(p_drop_manual, false), 'sync', v_sync);
end $$;

-- ─────────────────── (h) Grants ───────────────────

revoke all on function fn_meal_qty_to(numeric, text, text, numeric, text, numeric, text),
    fn_meal_shopping_qty(numeric, text, text, numeric), fn_meal_shopping_src(bigint, bigint),
    fn_meal_shopping_lines(bigint, bigint), fn_meal_shopping_calc(bigint), fn_shopping_item_fam(text, boolean),
    fn_meal_pantry_basic_names(), fn_meal_shopping_sync(bigint, bigint), fn_shopping_item_json(bigint),
    fn_meal_recipe_set_ingredients(bigint, bigint, jsonb)
    from public, anon, authenticated;
revoke all on function upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean, boolean),
    update_shopping_item_qty(bigint, numeric, text, text), regenerate_meal_shopping(boolean, boolean),
    create_shopping_item(text, numeric, text, text, bigint, uuid), delete_shopping_item(bigint),
    preview_meal_shopping(bigint), sync_meal_shopping(bigint, uuid) from public, anon;
grant execute on function upsert_meal_plan_items(date, integer, jsonb, bigint[], uuid, text, boolean, boolean),
    update_shopping_item_qty(bigint, numeric, text, text), regenerate_meal_shopping(boolean, boolean),
    create_shopping_item(text, numeric, text, text, bigint, uuid), delete_shopping_item(bigint),
    preview_meal_shopping(bigint), sync_meal_shopping(bigint, uuid) to authenticated;

-- ─────────────────── (i) Compra actual rehecha con las reglas nuevas ───────────────────
-- Las pendientes sin editar se borraron arriba; cada hogar con menús con compra se sincroniza (una línea por
-- alimento, raciones, sobras, opcionales, despensa). Lo comprado, «ya lo tengo», quitado y editado no se toca.
do $$
declare
    v_h bigint;
begin
    for v_h in select distinct p.home_id from meal_plan p where p.shopping_on order by 1 loop
        perform fn_meal_shopping_sync(v_h, null);
    end loop;
end $$;

commit;

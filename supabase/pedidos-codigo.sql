-- Modificar un pedido ya hecho (solo admin) + aplicar / sacar un código de descuento (ej. INTENDENTA).
-- Reemplaza admin_edit_order: ahora acepta p_code.
--   p_code = null  -> no toca el descuento del pedido (como antes)
--   p_code = ''    -> saca el código (queda solo el mayorista, si el nombre lo tiene)
--   p_code = 'XYZ' -> aplica ese código (tiene que existir en discount_codes)
-- Recalcula subtotal, descuento y total reales del pedido (queda así en las estadísticas) y anota
-- " · cód. XYZ" en el nombre del pedido. No se acumula con el mayorista: rige el mayor.
-- Requiere haber corrido antes codigo-intendenta.sql. Correr completo en Supabase > SQL Editor.

alter table order_items add column if not exists half boolean not null default false;

drop function if exists admin_edit_order(bigint, jsonb);

create or replace function admin_edit_order(p_order bigint, p_items jsonb, p_code text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  it jsonb; p products%rowtype; o orders%rowtype; r record;
  pid bigint; q int; h boolean; oldq int; up int; nm text;
  problems jsonb := '[]'; seen text[] := '{}'; sub int; tot int;
  cd text; cpct int := 0; basepct int := 0; newpct int; newnote text; base text;
begin
  if not is_admin() then raise exception 'no autorizado'; end if;

  select * into o from orders where id = p_order for update;
  if not found then raise exception 'El pedido no existe'; end if;
  if o.status = 'cancelado' then
    raise exception 'El pedido está cancelado: volvelo a "nuevo" antes de modificarlo.';
  end if;

  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','vacio')));
  end if;

  -- 0) código de descuento (si lo mandan)
  if p_code is not null then
    cd := nullif(upper(btrim(p_code)), '');
    if cd is not null then
      cpct := check_discount_code(cd);
      if cpct = 0 then
        return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','codigo_invalido')));
      end if;
    end if;
    base := coalesce(nullif(btrim(regexp_replace(coalesce(o.note, ''), ' · cód\. .*$', '')), ''), 'Sin nombre');
    basepct := case when base ~* '^\s*mayorista(\W|$)' then 20 else 0 end;
    newpct := greatest(basepct, cpct);
    newnote := base || case when cd is not null and cpct >= newpct then ' · cód. ' || cd else '' end;
  else
    newpct := coalesce(o.discount_pct, 0);
    newnote := o.note;
  end if;

  -- 1) validar todo antes de tocar nada
  for it in select * from jsonb_array_elements(p_items) loop
    pid := (it->>'product_id')::bigint;
    q := (it->>'qty')::int;
    h := coalesce((it->>'half')::boolean, false);
    select * into p from products where id = pid for update;
    if not found or q is null or q < 1 then
      problems := problems || jsonb_build_object('product_id', pid, 'reason', 'no_disponible');
      continue;
    end if;
    if not h then
      select coalesce(sum(qty), 0) into oldq from order_items where order_id = p_order and product_id = pid and not half;
      if p.stock is not null and q - oldq > p.stock then
        problems := problems || jsonb_build_object('product_id', p.id, 'name', p.name, 'reason', 'sin_stock', 'available', p.stock + oldq);
      end if;
    end if;
  end loop;
  if jsonb_array_length(problems) > 0 then
    return jsonb_build_object('ok', false, 'problems', problems);
  end if;

  -- 2) aplicar: líneas que quedan (nuevas o con otra cantidad)
  for it in select * from jsonb_array_elements(p_items) loop
    pid := (it->>'product_id')::bigint;
    q := (it->>'qty')::int;
    h := coalesce((it->>'half')::boolean, false);
    select * into p from products where id = pid;
    select coalesce(sum(qty), 0), min(unit_price), min(name) into oldq, up, nm
      from order_items where order_id = p_order and product_id = pid and half = h;
    if oldq = 0 then
      if h then up := round(effective_price(pid) / 2.0)::int; nm := 'Media bandeja · ' || p.name;
      else up := effective_price(pid); nm := p.name; end if;
    end if;
    delete from order_items where order_id = p_order and product_id = pid and half = h;
    insert into order_items(order_id, product_id, name, qty, unit_price, half) values (p_order, pid, nm, q, up, h);
    if not h and p.stock is not null and q <> oldq then
      update products set stock = stock - (q - oldq) where id = pid;
    end if;
    seen := seen || (pid::text || ':' || h::text);
  end loop;

  -- 3) líneas que se sacaron: vuelve el stock (las medias no mueven stock)
  for r in select product_id, half, sum(qty) as q from order_items
           where order_id = p_order and product_id is not null
             and (product_id::text || ':' || half::text) <> all(seen)
           group by product_id, half loop
    if not r.half then
      update products set stock = stock + r.q where id = r.product_id and stock is not null;
    end if;
  end loop;
  delete from order_items where order_id = p_order and product_id is not null
    and (product_id::text || ':' || half::text) <> all(seen);

  -- 4) totales
  select coalesce(sum(qty * unit_price), 0) into sub from order_items where order_id = p_order;
  tot := round(sub * (100 - newpct) / 100.0);
  update orders set subtotal = sub, total = tot, discount_pct = newpct, note = newnote where id = p_order;

  return jsonb_build_object('ok', true, 'total', tot, 'subtotal', sub, 'discount_pct', newpct);
end $$;

grant execute on function admin_edit_order(bigint, jsonb, text) to authenticated;

notify pgrst, 'reload schema';

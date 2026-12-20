-- Modificar un pedido ya hecho (solo admin): agregar / sacar platos, cambiar cantidades
-- y agregar MEDIAS BANDEJAS (uso interno: el público no las ve ni las puede pedir).
-- Ajusta el stock por la diferencia y recalcula subtotal y total (conserva el descuento mayorista
-- del pedido). Los platos que ya estaban conservan el precio al que se vendieron; los agregados
-- toman el precio de hoy (con promo si corresponde). La media bandeja cuesta la mitad y NO
-- descuenta stock. Correr completo en Supabase > SQL Editor.
--
-- p_items: lista COMPLETA de cómo queda el pedido:
--   [{"product_id":1,"qty":2}, {"product_id":1,"qty":1,"half":true}, ...]
-- Devuelve {ok:true, total, subtotal} o {ok:false, problems:[{product_id,name,reason,available}]}

alter table order_items add column if not exists half boolean not null default false;

create or replace function admin_edit_order(p_order bigint, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  it jsonb; p products%rowtype; o orders%rowtype; r record;
  pid bigint; q int; h boolean; oldq int; up int; nm text;
  problems jsonb := '[]'; seen text[] := '{}'; sub int; tot int;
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
  tot := round(sub * (100 - coalesce(o.discount_pct, 0)) / 100.0);
  update orders set subtotal = sub, total = tot where id = p_order;

  return jsonb_build_object('ok', true, 'total', tot, 'subtotal', sub);
end $$;

grant execute on function admin_edit_order(bigint, jsonb) to authenticated;

notify pgrst, 'reload schema';

-- Pedidos de fiestas: día y modo (retiro / envío) obligatorios cuando el carrito
-- tiene algo de la categoría "navidad". Correr completo en Supabase > SQL Editor.
-- Conserva todo lo de place_order (stock, máximos, promos, descuento mayorista).

alter table orders add column if not exists deliver_on date;
alter table orders add column if not exists deliver_mode text;
alter table orders drop constraint if exists orders_deliver_mode_check;
alter table orders add constraint orders_deliver_mode_check check (deliver_mode is null or deliver_mode in ('retiro','envio'));

drop function if exists place_order(jsonb, text);

create or replace function place_order(
  p_items jsonb,
  p_note text default null,
  p_deliver_on date default null,
  p_deliver_mode text default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  it jsonb; p products%rowtype; q int; eff int;
  problems jsonb := '[]'; lines jsonb := '[]';
  sub int := 0; pct int := 0; tot int; oid bigint; nm text;
  xmas boolean := false; today date;
begin
  nm := nullif(left(btrim(coalesce(p_note, '')), 80), '');
  today := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
  if p_deliver_mode is not null and p_deliver_mode not in ('retiro','envio') then p_deliver_mode := null; end if;

  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','vacio')));
  end if;

  for it in select * from jsonb_array_elements(p_items) loop
    q := (it->>'qty')::int;
    select * into p from products where id = (it->>'product_id')::bigint and active for update;
    if not found or q is null or q < 1 then
      problems := problems || jsonb_build_object('product_id', it->>'product_id', 'reason', 'no_disponible');
    elsif p.max_per_order is not null and q > p.max_per_order then
      problems := problems || jsonb_build_object('product_id', p.id, 'name', p.name, 'reason', 'max_por_pedido', 'available', p.max_per_order);
    elsif p.stock is not null and q > p.stock then
      problems := problems || jsonb_build_object('product_id', p.id, 'name', p.name, 'reason', 'sin_stock', 'available', p.stock);
    else
      sub := sub + effective_price(p.id) * q;
      if p.category_id = 'navidad' then xmas := true; end if;
    end if;
  end loop;

  if jsonb_array_length(problems) > 0 then
    return jsonb_build_object('ok', false, 'problems', problems);
  end if;

  -- Fiestas: el día y el modo son obligatorios.
  if xmas and (p_deliver_on is null or p_deliver_mode is null) then
    return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','falta_fecha')));
  end if;
  if p_deliver_on is not null and p_deliver_on < today then
    return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','fecha_pasada')));
  end if;

  if nm ~* '^\s*mayorista(\W|$)' then pct := 20; end if;
  tot := round(sub * (100 - pct) / 100.0);

  insert into orders(subtotal, discount_pct, total, note, deliver_on, deliver_mode)
    values (sub, pct, tot, nm, p_deliver_on, p_deliver_mode) returning id into oid;
  for it in select * from jsonb_array_elements(p_items) loop
    q := (it->>'qty')::int;
    select * into p from products where id = (it->>'product_id')::bigint;
    eff := effective_price(p.id);
    insert into order_items(order_id, product_id, name, qty, unit_price) values (oid, p.id, p.name, q, eff);
    lines := lines || jsonb_build_object('product_id', p.id, 'unit_price', eff);
    if p.stock is not null then update products set stock = stock - q where id = p.id; end if;
  end loop;

  return jsonb_build_object('ok', true, 'order_id', oid, 'total', tot, 'subtotal', sub, 'discount_pct', pct, 'items', lines);
end $$;

grant execute on function place_order(jsonb, text, date, text) to anon, authenticated;

notify pgrst, 'reload schema';

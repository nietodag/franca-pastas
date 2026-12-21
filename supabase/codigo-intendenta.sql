-- Códigos de descuento (primero: INTENDENTA = 20%). Correr completo en Supabase > SQL Editor.
-- El cliente escribe el código en el carrito; la base lo valida y aplica el descuento sobre todo el pedido.
-- No se acumula con el mayorista: si corresponden los dos, rige el mayor.
-- Para sumar otro código:  insert into discount_codes(code, pct) values ('OTRO', 15);
-- Para apagar uno:         update discount_codes set active = false where code = 'INTENDENTA';

create table if not exists discount_codes (
  code   text primary key,
  pct    int  not null check (pct between 1 and 100),
  active boolean not null default true
);
alter table discount_codes enable row level security; -- sin políticas: nadie lo lee directo, solo vía funciones

insert into discount_codes(code, pct) values ('INTENDENTA', 20)
on conflict (code) do update set pct = excluded.pct, active = true;

-- Devuelve el % del código (0 si no existe o está apagado). Lo usa el carrito para mostrar el descuento.
create or replace function check_discount_code(p_code text)
returns int language sql stable security definer set search_path = public as $$
  select coalesce((select pct from discount_codes where code = upper(btrim(p_code)) and active), 0);
$$;
grant execute on function check_discount_code(text) to anon, authenticated;

drop function if exists place_order(jsonb, text, date, text);

create or replace function place_order(
  p_items jsonb,
  p_note text default null,
  p_deliver_on date default null,
  p_deliver_mode text default null,
  p_code text default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  it jsonb; p products%rowtype; q int; eff int;
  problems jsonb := '[]'; lines jsonb := '[]';
  sub int := 0; pct int := 0; cpct int := 0; tot int; oid bigint; nm text;
  xmas boolean := false; today date; cd text;
begin
  nm := nullif(left(btrim(coalesce(p_note, '')), 80), '');
  today := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
  if p_deliver_mode is not null and p_deliver_mode not in ('retiro','envio') then p_deliver_mode := null; end if;

  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','vacio')));
  end if;

  -- Código de descuento (opcional): si lo mandan y no vale, se rechaza el pedido para que no se lleve una sorpresa.
  cd := nullif(upper(btrim(coalesce(p_code, ''))), '');
  if cd is not null then
    cpct := check_discount_code(cd);
    if cpct = 0 then
      return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','codigo_invalido')));
    end if;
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
  pct := greatest(pct, cpct);
  tot := round(sub * (100 - pct) / 100.0);
  -- el código queda anotado en el nombre del pedido, así se ve en /pedidos y en el admin
  if cd is not null and cpct >= pct then nm := coalesce(nm, 'Sin nombre') || ' · cód. ' || cd; end if;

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

grant execute on function place_order(jsonb, text, date, text, text) to anon, authenticated;

notify pgrst, 'reload schema';

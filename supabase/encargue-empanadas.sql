-- Empanadas: cuando se termina el stock se siguen tomando, por encargue con 48 hs de anticipación.
-- Correr completo en Supabase > SQL Editor (después de codigo-intendenta.sql y pedidos-codigo.sql).
--  * categories.encargue_dias: días de anticipación. Vacío = sin encargue (sin stock no se puede pedir).
--    Para sumar otra categoría:  update categories set encargue_dias = 2 where id = 'xxx';
--  * Una línea que supera el stock queda marcada "encargue": no descuenta ni devuelve stock.
--  * Corrige que al cancelar un pedido con media bandeja se sumaba stock que nunca se había descontado.

alter table categories  add column if not exists encargue_dias int;
alter table order_items add column if not exists half boolean not null default false;
alter table order_items add column if not exists encargue boolean not null default false;

update categories set encargue_dias = 2 where id = 'empanadas';

-- Fiestas: deja en la base la fecha y el texto de Año Nuevo (la página ya los muestra así).
update categories set hide_after = '2026-12-31T00:00:00-03:00',
       note = 'Solo por encargue · para Año Nuevo · pedidos hasta el 30/12'
 where id = 'navidad';

-- Borra versiones viejas de las funciones, si hubiera quedado alguna.
drop function if exists place_order(jsonb, text);
drop function if exists place_order(jsonb, text, date, text);
drop function if exists admin_edit_order(bigint, jsonb);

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
  dias int; maxdias int := 0; enc boolean;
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
      continue;
    end if;
    select coalesce(encargue_dias, 0) into dias from categories where id = p.category_id;
    dias := coalesce(dias, 0);
    if p.max_per_order is not null and q > p.max_per_order then
      problems := problems || jsonb_build_object('product_id', p.id, 'name', p.name, 'reason', 'max_por_pedido', 'available', p.max_per_order);
    elsif p.stock is not null and q > p.stock and dias = 0 then
      problems := problems || jsonb_build_object('product_id', p.id, 'name', p.name, 'reason', 'sin_stock', 'available', p.stock);
    else
      sub := sub + effective_price(p.id) * q;
      if p.category_id = 'navidad' then xmas := true; end if;
      if p.stock is not null and q > p.stock then maxdias := greatest(maxdias, dias); end if;
    end if;
  end loop;

  if jsonb_array_length(problems) > 0 then
    return jsonb_build_object('ok', false, 'problems', problems);
  end if;

  -- Fiestas y encargues: el día y el modo son obligatorios.
  if (xmas or maxdias > 0) and (p_deliver_on is null or p_deliver_mode is null) then
    return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','falta_fecha')));
  end if;
  if p_deliver_on is not null and p_deliver_on < today then
    return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','fecha_pasada')));
  end if;
  if maxdias > 0 and p_deliver_on < today + maxdias then
    return jsonb_build_object('ok', false, 'problems', jsonb_build_array(jsonb_build_object('reason','falta_anticipacion')));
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
    enc := p.stock is not null and q > p.stock; -- solo puede pasar en categorías con encargue
    insert into order_items(order_id, product_id, name, qty, unit_price, encargue) values (oid, p.id, p.name, q, eff, enc);
    lines := lines || jsonb_build_object('product_id', p.id, 'unit_price', eff);
    if p.stock is not null and not enc then update products set stock = stock - q where id = p.id; end if;
  end loop;

  return jsonb_build_object('ok', true, 'order_id', oid, 'total', tot, 'subtotal', sub, 'discount_pct', pct, 'items', lines);
end $$;

grant execute on function place_order(jsonb, text, date, text, text) to anon, authenticated;

-- Cancelar / reactivar: las medias bandejas y los encargues no mueven stock.
create or replace function set_order_status(p_order bigint, p_status text)
returns void language plpgsql security definer set search_path = public as $$
declare old text; r record;
begin
  if not is_admin() then raise exception 'no autorizado'; end if;
  select status into old from orders where id = p_order for update;
  if p_status = 'cancelado' and old <> 'cancelado' then
    for r in select product_id, qty from order_items where order_id = p_order and not half and not encargue loop
      update products set stock = stock + r.qty where id = r.product_id and stock is not null;
    end loop;
  elsif old = 'cancelado' and p_status <> 'cancelado' then
    for r in select product_id, qty from order_items where order_id = p_order and not half and not encargue loop
      update products set stock = greatest(stock - r.qty, 0) where id = r.product_id and stock is not null;
    end loop;
  end if;
  update orders set status = p_status where id = p_order;
end $$;
grant execute on function set_order_status(bigint, text) to authenticated;

-- Modificar pedido (admin): igual que antes, teniendo en cuenta las líneas por encargue.
create or replace function admin_edit_order(p_order bigint, p_items jsonb, p_code text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  it jsonb; p products%rowtype; o orders%rowtype; r record;
  pid bigint; q int; h boolean; oldq int; up int; nm text;
  problems jsonb := '[]'; seen text[] := '{}'; sub int; tot int;
  cd text; cpct int := 0; basepct int := 0; newpct int; newnote text; base text;
  enc boolean; dias int;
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
      select coalesce(sum(qty), 0), coalesce(bool_or(encargue), false) into oldq, enc
        from order_items where order_id = p_order and product_id = pid and not half;
      select coalesce(encargue_dias, 0) into dias from categories where id = p.category_id;
      if not enc and coalesce(dias, 0) = 0 and p.stock is not null and q - oldq > p.stock then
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
    select coalesce(sum(qty), 0), min(unit_price), min(name), coalesce(bool_or(encargue), false) into oldq, up, nm, enc
      from order_items where order_id = p_order and product_id = pid and half = h;
    if oldq = 0 then
      if h then up := round(effective_price(pid) / 2.0)::int; nm := 'Media bandeja · ' || p.name;
      else up := effective_price(pid); nm := p.name; end if;
    end if;
    if not h and not enc and p.stock is not null and q <> oldq then
      select coalesce(encargue_dias, 0) into dias from categories where id = p.category_id;
      if q - oldq > p.stock and coalesce(dias, 0) > 0 then
        enc := true; -- pasa a encargue: vuelve lo que ya se había descontado
        update products set stock = stock + oldq where id = pid;
      else
        update products set stock = stock - (q - oldq) where id = pid;
      end if;
    end if;
    delete from order_items where order_id = p_order and product_id = pid and half = h;
    insert into order_items(order_id, product_id, name, qty, unit_price, half, encargue) values (p_order, pid, nm, q, up, h, enc);
    seen := seen || (pid::text || ':' || h::text);
  end loop;

  -- 3) líneas que se sacaron: vuelve el stock (las medias y los encargues no mueven stock)
  for r in select product_id, sum(qty) as q from order_items
           where order_id = p_order and product_id is not null and not half and not encargue
             and (product_id::text || ':' || half::text) <> all(seen)
           group by product_id loop
    update products set stock = stock + r.q where id = r.product_id and stock is not null;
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

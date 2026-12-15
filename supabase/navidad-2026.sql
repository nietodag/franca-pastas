-- Especiales de Navidad 2026. Se puede correr más de una vez sin duplicar.
-- Precios redondeados sobre el menú de diciembre 2025 (referencia: alimentos +27,2% INDEC Pampeana).
-- Fecha hasta la que se muestra la sección (editable desde el admin).
alter table categories add column if not exists hide_after timestamptz;

insert into categories (id, title, note, sort, shape, kind, hide_after)
values ('navidad', 'Navidad', 'Solo por encargue · para el 24/12 · pedidos hasta el 20/12', 99, 'dome', 'menu', '2026-12-21 00:00:00-03')
on conflict (id) do nothing;

insert into products (category_id, name, description, price, photo_url, sort)
select 'navidad', v.name, v.description, v.price, v.photo_url, v.sort
from (values
  ('Pollo arrollado clásico', 'Cebolla, zanahoria, huevo, queso danbo, ajíes y jamón cocido. Pollo grande: mínimo 9 rodajas. Se puede pedir cocinado.', 60000, 'images/navidad-pollo-arrollado.jpg', 0),
  ('Pollo arrollado agridulce', 'Cebolla, zanahoria, huevo, queso azul, ajíes, queso danbo, panceta, durazno y ciruelas. Pollo grande: mínimo 9 rodajas. Se puede pedir cocinado.', 65000, 'images/navidad-pollo-arrollado.jpg', 1),
  ('Vitel toné (para 5 personas)', 'Peceto, salsa vitel toné y shot de alcaparras. Rinde para 5 personas.', 60000, 'images/navidad-vitel-tone.jpg', 2),
  ('Torre de panqueques clásica', 'Lomito ahumado, jamón serrano, mortadela con pistachos, queso danbo, queso gorgonzola, huevo, queso con hierbas, hojas verdes, tomate y zanahoria. Decoración opcional: flores comestibles o rosa de tomate.', 60000, 'images/navidad-torre-panqueques.jpg', 3),
  ('Torre de panqueques veggie', 'Palta, zanahoria, champignones, choclo, tomate, huevo, rúcula, lechuga, morrones, aceituna y queso danbo. Decoración opcional: flores comestibles o rosa de tomate.', 45000, null, 4),
  ('Bondiola de cerdo braseada', '1,5 kg. Rinde para 6 personas.', 60000, 'images/navidad-carne-braseada.jpg', 6),
  ('Osobuco braseado', '1,5 kg. Rinde para 6 personas.', 60000, 'images/navidad-carne-braseada.jpg', 7),
  ('Pollo arrollado clásico cocinado', 'Cebolla, zanahoria, huevo, queso danbo, ajíes y jamón cocido. Pollo grande: mínimo 9 rodajas. Se entrega cocinado.', 70000, 'images/navidad-pollo-arrollado.jpg', 8),
  ('Pollo arrollado agridulce cocinado', 'Cebolla, zanahoria, huevo, queso azul, ajíes, queso danbo, panceta, durazno y ciruelas. Pollo grande: mínimo 9 rodajas. Se entrega cocinado.', 75000, 'images/navidad-pollo-arrollado.jpg', 9),
  ('Tarta de pollo', 'Tarta de pollo, huevo y mayonesa sobre masa de hojaldre.', 20000, 'images/navidad-tarta.jpg', 5)
) as v(name, description, price, photo_url, sort)
where not exists (select 1 from products p where p.category_id = 'navidad' and p.name = v.name);


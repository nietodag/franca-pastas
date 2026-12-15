-- Navidad: pollo cocinado (+10.000) y torre veggie a 45.000. Se puede correr más de una vez.
update products set price = 45000 where category_id = 'navidad' and name = 'Torre de panqueques veggie';

update products set description = replace(description, 'Opcional: cocinado.', 'Se puede pedir cocinado.')
where category_id = 'navidad' and name in ('Pollo arrollado clásico', 'Pollo arrollado agridulce');

insert into products (category_id, name, description, price, photo_url, sort)
select 'navidad', v.name, v.description, v.price, v.photo_url, v.sort
from (values
  ('Pollo arrollado clásico cocinado', 'Cebolla, zanahoria, huevo, queso danbo, ajíes y jamón cocido. Pollo grande: mínimo 9 rodajas. Se entrega cocinado.', 70000, 'images/navidad-pollo-arrollado.jpg', 8),
  ('Pollo arrollado agridulce cocinado', 'Cebolla, zanahoria, huevo, queso azul, ajíes, queso danbo, panceta, durazno y ciruelas. Pollo grande: mínimo 9 rodajas. Se entrega cocinado.', 75000, 'images/navidad-pollo-arrollado.jpg', 9)
) as v(name, description, price, photo_url, sort)
where not exists (select 1 from products p where p.category_id = 'navidad' and p.name = v.name);

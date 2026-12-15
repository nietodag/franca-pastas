-- Navidad: foto de las carnes braseadas, tarta antes de las carnes y pollo cocinado = precio del pollo + 10.000.
-- No toca nombres ni precios que ya cambiaste desde el admin (salvo los de "cocinado").
-- El nombre correcto es "Bondiola braseada".
update products set name = 'Bondiola braseada'
where category_id = 'navidad' and (name ilike 'bondiola%' or name ilike 'gondola%');

update products set photo_url = 'images/navidad-carne-braseada.jpg'
where category_id = 'navidad' and (name ilike 'bondiola%' or name ilike 'osobuco%');

update products set sort = 5 where category_id = 'navidad' and name = 'Tarta de pollo';
update products set sort = 6 where category_id = 'navidad' and name ilike 'bondiola%';
update products set sort = 7 where category_id = 'navidad' and name ilike 'osobuco%';

update products c set price = b.price + 10000
from products b
where c.category_id = 'navidad' and b.category_id = 'navidad'
  and c.name = b.name || ' cocinado';

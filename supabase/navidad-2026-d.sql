-- Navidad 2026: se estira la toma de pedidos hasta el 22/12
update categories
   set note = 'Solo por encargue · para el 24/12 · pedidos hasta el 22/12',
       hide_after = '2026-12-23 00:00:00-03'
 where id = 'navidad';

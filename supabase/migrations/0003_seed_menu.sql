-- Kapuka Food — opening menu: 8 categories, 26 items
-- Names, order and prices are transcribed from the printed menu. Descriptions and
-- photos are left NULL deliberately; an empty image_url falls back to a bundled
-- asset in customer/src/services/images.ts, so cards still render.
-- Safe to re-run: pasting it again updates prices in place instead of duplicating.

create unique index if not exists categories_name_key          on public.categories (name);
create unique index if not exists menu_items_category_name_key on public.menu_items (category_id, name);

with cat as (
  insert into public.categories (name, icon, sort_order)
  values
    ('Wings',                'flame-outline',      1),
    ('Burgers',              'fast-food-outline',  2),
    ('Sandwiches',           'restaurant-outline', 3),
    ('Wraps',                'leaf-outline',       4),
    ('From the Grill & Pot', 'restaurant-outline', 5),
    ('Kotas',                'basket-outline',     6),
    ('Meal Deals',           'pricetags-outline',  7),
    ('Sides',                'nutrition-outline',  8)
  on conflict (name) do update
    set icon = excluded.icon, sort_order = excluded.sort_order
  returning id, name
)
insert into public.menu_items (category_id, name, description, price, sort_order)
select cat.id, v.name, v.description, v.price, v.sort_order
from (values
  ('Wings',                '6 Piece Wings',            null::text,   45, 1),
  ('Wings',                '12 Piece Wings',           null,         80, 2),
  ('Wings',                '24 Piece Wings',           null,        160, 3),

  ('Burgers',              'Chicken Burger',           null,         55, 1),
  ('Burgers',              'Beef Burger',              null,         65, 2),

  ('Sandwiches',           'Sandwich',                 'From R45',   45, 1),

  ('Wraps',                'Chicken Wrap',             null,         50, 1),
  ('Wraps',                'Beef Wrap',                null,         55, 2),
  ('Wraps',                'Veggie Wrap',              null,         45, 3),

  ('From the Grill & Pot', 'Quarter Chicken',          null,         60, 1),
  ('From the Grill & Pot', 'Beef Stew',                null,         65, 2),
  ('From the Grill & Pot', 'Pan-Seared Beef Steak',    null,         70, 3),
  ('From the Grill & Pot', 'Classic Ox Mix',           null,         50, 4),
  ('From the Grill & Pot', 'Ox Meaty Bones',           null,         40, 5),
  ('From the Grill & Pot', 'Mohodu',                   null,         50, 6),

  ('Kotas',                'Hustler''s Kota',           null,         30, 1),
  ('Kotas',                'House of Ox Fully Loaded', null,         65, 2),

  ('Meal Deals',           'Beef Burger Meal',         null,         85, 1),
  ('Meal Deals',           'Chicken Burger Meal',      null,         70, 2),
  ('Meal Deals',           'Hustler''s Kota Meal',      null,         50, 3),
  ('Meal Deals',           'Sandwich Meal',            null,         70, 4),

  ('Sides',                'Creamy Butternut',         null,         25, 1),
  ('Sides',                'Coleslaw',                 null,         20, 2),
  ('Sides',                'Creamy Spinach',           null,         25, 3),
  ('Sides',                'Spicy Chakalaka',          null,         20, 4),
  ('Sides',                'Beetroot',                 null,         20, 5)
) as v(category_name, name, description, price, sort_order)
join cat on cat.name = v.category_name
on conflict (category_id, name) do update
  set price = excluded.price,
      description = excluded.description,
      sort_order = excluded.sort_order;

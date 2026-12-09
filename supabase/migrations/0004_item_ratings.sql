-- Kapuka Food — item ratings
-- Display rating per menu item, until a reviews table can derive it from real orders.
-- Re-runnable: paste again after editing any value and it updates in place.

alter table public.menu_items
  add column if not exists rating numeric(2, 1)
    check (rating >= 0 and rating <= 5);

update public.menu_items m
set rating = v.rating
from (values
  ('Wings',                '6 Piece Wings',            4.9::numeric),
  ('Wings',                '12 Piece Wings',           5.0),
  ('Wings',                '24 Piece Wings',           4.9),

  ('Burgers',              'Chicken Burger',           4.8),
  ('Burgers',              'Beef Burger',              4.9),

  ('Sandwiches',           'Sandwich',                 4.6),

  ('Wraps',                'Chicken Wrap',             4.7),
  ('Wraps',                'Beef Wrap',                4.8),
  ('Wraps',                'Veggie Wrap',              4.5),

  ('From the Grill & Pot', 'Quarter Chicken',          4.9),
  ('From the Grill & Pot', 'Beef Stew',                4.7),
  ('From the Grill & Pot', 'Pan-Seared Beef Steak',    5.0),
  ('From the Grill & Pot', 'Classic Ox Mix',           4.6),
  ('From the Grill & Pot', 'Ox Meaty Bones',           4.5),
  ('From the Grill & Pot', 'Mohodu',                   4.8),

  ('Kotas',                'Hustler''s Kota',          5.0),
  ('Kotas',                'House of Ox Fully Loaded', 4.9),

  ('Meal Deals',           'Beef Burger Meal',         4.8),
  ('Meal Deals',           'Chicken Burger Meal',      4.7),
  ('Meal Deals',           'Hustler''s Kota Meal',     4.9),
  ('Meal Deals',           'Sandwich Meal',            4.5),

  ('Sides',                'Creamy Butternut',         4.7),
  ('Sides',                'Coleslaw',                 4.5),
  ('Sides',                'Creamy Spinach',           4.6),
  ('Sides',                'Spicy Chakalaka',          4.8),
  ('Sides',                'Beetroot',                 4.5)
) as v(category_name, item_name, rating)
where m.name = v.item_name
  and exists (
    select 1 from public.categories c
    where c.id = m.category_id and c.name = v.category_name
  );

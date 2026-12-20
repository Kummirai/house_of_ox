-- Kapuka Food — the words under each dish
--
-- 0003 seeded 26 items with description left NULL on purpose, so the customer sheet has had
-- nothing to say under "About this item" except the Sandwich row, which carries the printed
-- menu's price note ("From R45") rather than a description. This fills all 26.
--
-- Keyed on category + name instead of id, because those are the columns the kitchen reads and
-- 0003 already treats as the identity of a row. Replaying this file only touches rows that are
-- still blank or still holding that placeholder, so a note typed in the admin app wins over the
-- copy below. If 0003 is re-run after this one it sets description back to null for the seeded
-- rows, so apply this file last.
--
-- Prices are deliberately absent from the sentences — menu_items.price is the number the app
-- renders, and a price written twice is a price that goes stale.

with v(category_name, item_name, description) as (
  values
  -- ---------------------------------------------------------------- wings
  ('Wings', '6 Piece Wings',
   'Six wings grilled over an open flame and tossed in our sticky glaze. Mild, salty, gone before the chips land.'),
  ('Wings', '12 Piece Wings',
   'Twelve wings, char-kissed on the grill and glazed in the same house sauce. Ask for mild, spicy, or half and half.'),
  ('Wings', '24 Piece Wings',
   'A full tray of grilled glazed wings for the table. The one that disappears first at a party.'),

  -- ---------------------------------------------------------------- burgers
  ('Burgers', 'Chicken Burger',
   'A crispy chicken fillet in a soft toasted bun with salad and house sauce.'),
  ('Burgers', 'Beef Burger',
   'A seasoned beef patty grilled on the flat-top, stacked with salad and sauce in a toasted bun.'),

  -- ---------------------------------------------------------------- sandwiches
  ('Sandwiches', 'Sandwich',
   'Toasted fillings in fresh bread, dressed with salad and sauce. Priced from R45 depending on what goes in, so check the basket.'),

  -- ---------------------------------------------------------------- wraps
  ('Wraps', 'Chicken Wrap',
   'Grilled chicken, salad and sauce rolled tight in a warm tortilla. Lunch you can eat with one hand.'),
  ('Wraps', 'Beef Wrap',
   'Seasoned beef with salad and sauce wrapped in a soft tortilla. Mild or spicy, your call.'),
  ('Wraps', 'Veggie Wrap',
   'Grilled peppers and onion with fresh salad and sauce in a tortilla. No meat, still filling.'),

  -- ---------------------------------------------------------------- grill and pot
  ('From the Grill & Pot', 'Quarter Chicken',
   'A quarter bird grilled till the skin crackles and the meat stays juicy, with rice and a scoop of chakalaka.'),
  ('From the Grill & Pot', 'Beef Stew',
   'Beef simmered low and slow in its own gravy until it falls apart, with rice to soak it up.'),
  ('From the Grill & Pot', 'Pan-Seared Beef Steak',
   'Bone-in beef seared hard, rested, and finished with rosemary — served with rice and the pot sides.'),
  ('From the Grill & Pot', 'Classic Ox Mix',
   'The plate that built this kitchen: braaied ox meat with rice, chakalaka and creamy butternut.'),
  ('From the Grill & Pot', 'Ox Meaty Bones',
   'Meaty beef bones braaied slow until the meat pulls away from the bone, with rice and relish alongside.'),
  ('From the Grill & Pot', 'Mohodu',
   'Mohodu simmered until tender in a rich tomato and onion pot, served with rice. The old-school plate, done properly.'),

  -- ---------------------------------------------------------------- kotas
  ('Kotas', 'Hustler''s Kota',
   'A fresh quarter loaf hollowed out and packed with polony, cheese, atspices and sauce. Big on taste, light on the wallet.'),
  ('Kotas', 'House of Ox Fully Loaded',
   'Our signature kota, loaded to the lid with braaied ox meat, chips, cheese and sauce in a quarter loaf. Bring an appetite.'),

  -- ---------------------------------------------------------------- meal deals
  ('Meal Deals', 'Beef Burger Meal',
   'The beef burger with a portion of chips and a cool drink — the full plate for one sitting.'),
  ('Meal Deals', 'Chicken Burger Meal',
   'The crispy chicken burger with chips and a cool drink.'),
  ('Meal Deals', 'Hustler''s Kota Meal',
   'The Hustler''s Kota with chips and a cool drink, for when one plate has to do the job.'),
  ('Meal Deals', 'Sandwich Meal',
   'A toasted sandwich with a portion of chips and a cool drink.'),

  -- ---------------------------------------------------------------- sides
  ('Sides', 'Creamy Butternut',
   'Butternut cooked soft and finished in a creamy sauce. The side people order twice.'),
  ('Sides', 'Coleslaw',
   'Shredded cabbage and carrot in a creamy dressing, cold enough to cut the grill.'),
  ('Sides', 'Creamy Spinach',
   'Spinach simmered down in a creamy gravy, the way it comes on the pot plates.'),
  ('Sides', 'Spicy Chakalaka',
   'Peppers, onion and tomato cooked down with chilli and spice. Hot enough to earn the name.'),
  ('Sides', 'Beetroot',
   'Sliced beetroot, chilled and dressed. Bright, tangy, and the right thing next to braaied meat.')
)
update public.menu_items m
  set description = v.description
from v, public.categories c
where c.id = m.category_id
  and c.name = v.category_name
  and m.name = v.item_name
  and (m.description is null or btrim(m.description) = '' or m.description = 'From R45');

-- Tags are left alone here. They belong to the kitchen in the admin form, and a description
-- migration has no business deciding which dishes are spicy.

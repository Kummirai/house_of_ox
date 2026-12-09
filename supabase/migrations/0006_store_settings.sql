-- 0006: real storefront numbers for the single Kapuka kitchen.
-- The customer app now reads this row, so what it shows is what place_order charges.

update public.store
set
  delivery_fee = 15.00,
  min_order    = 0.00,
  is_open      = true,
  updated_at   = now()
where id = 1;

-- The pickup point is still empty, so the tracking map has no kitchen pin until
-- this is filled in. Paste these two lines once you know the address and pin:
--
-- update public.store
-- set pickup_address = 'Street, suburb, city',
--     pickup_lat     = -26.123456,
--     pickup_lng     = 28.123456,
--     updated_at     = now()
-- where id = 1;
--
-- To get the exact pin: open Google Maps, long-press the shopfront, copy the
-- numbers shown at the top of the screen.

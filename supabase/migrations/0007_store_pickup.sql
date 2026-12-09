-- 0007: the kitchen's pickup address. Coordinates still to come, so the tracking
-- map has no kitchen pin until pickup_lat / pickup_lng are set.

update public.store
set
  pickup_address = '34 Prospect Rd, Berea, Johannesburg',
  updated_at     = now()
where id = 1;

-- When you have the pin from a long-press on the shopfront in Google Maps:
--
-- update public.store
-- set pickup_lat = -26.xxx, pickup_lng = 28.xxx, updated_at = now()
-- where id = 1;

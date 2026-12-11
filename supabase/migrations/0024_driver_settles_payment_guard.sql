-- Let the rider's Delivered tap settle the money it just collected
--
-- 0023 made update_order_status write payment_status 'pending' -> 'paid' when a rider
-- marks an order delivered, because the cash changes hands at the door. The rider guard
-- from 0001 still rejects any payment_status change, so every Delivered tap failed with
-- "drivers cannot change order pricing or delivery details" before the row was written.
--
-- This re-states the guard with one narrow exception: a driver may only move payment_status
-- from 'pending' to 'paid' on the same update that sets status to 'delivered'. Money and
-- delivery fields stay protected exactly as before.

create or replace function public.guard_driver_order_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.app_role() = 'driver' then
    if new.customer_id is distinct from old.customer_id
       or new.subtotal is distinct from old.subtotal
       or new.delivery_fee is distinct from old.delivery_fee
       or new.tip is distinct from old.tip
       or new.discount is distinct from old.discount
       or new.total is distinct from old.total
       or new.payment_method is distinct from old.payment_method
       or new.delivery_address is distinct from old.delivery_address then
      raise exception 'drivers cannot change order pricing or delivery details';
    end if;

    -- The single settlement 0023 performs. Any other payment change (a refund, a failed
    -- charge, re-opening a paid order) still belongs to the admin, not the rider.
    if new.payment_status is distinct from old.payment_status
       and not (old.payment_status = 'pending'
                and new.payment_status = 'paid'
                and new.status = 'delivered') then
      raise exception 'drivers cannot change an order''s payment state';
    end if;
  end if;
  return new;
end;
$$;

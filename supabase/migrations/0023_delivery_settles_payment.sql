-- Delivery closes the money, not just the trip
--
-- Two columns describe an order and they had two separate keepers: status walked the kitchen
-- ladder while payment_status waited on the admin's Payment buttons or the Stripe webhook. In
-- practice the operator was the only one who noticed, so a delivered cash order — money already
-- handed across the doorstep — still read "awaiting payment" in all three apps, and the
-- unpaid_collected KPI counted a leak that never happened.
--
-- These two functions are the only places a rider or an operator moves an order along the line,
-- so the settlement belongs here rather than in a client that can be offline mid-tap. The 0021
-- bodies are carried over unchanged apart from the payment_status branch.

-- ------------------------------------------------------------ 1. the rider's leg

-- 0021's body with the hand-over stamp also settling the money. Cash is the case this exists for:
-- the rider collects at the door and then taps Delivered, which is the strongest signal the
-- building has that the note changed hands. A card order that the webhook never reached lands the
-- same way, because the food went out and the kitchen is not chasing it later.
create or replace function public.update_order_status(
  p_order_id uuid,
  p_status public.order_status
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_order public.orders;
  v_next  timestamptz;
begin
  if public.app_role() = 'admin' then
    raise exception 'use the admin app to move an order backwards' using errcode = '42501';
  end if;

  if p_status not in ('pickup', 'enroute', 'arrived', 'delivered') then
    raise exception 'a driver can only set pickup, enroute, arrived or delivered' using errcode = '42501';
  end if;

  select * into v_order
    from public.orders
   where id = p_order_id
     and driver_id = auth.uid()
   for update;

  if not found then
    raise exception 'This order is not assigned to you' using errcode = '42501';
  end if;

  if (v_order.status = 'assigned'  and p_status = 'pickup')
     or (v_order.status = 'pickup'  and p_status = 'enroute')
     or (v_order.status = 'enroute' and p_status = 'arrived')
     or (v_order.status = 'enroute' and p_status = 'delivered')
     or (v_order.status = 'arrived' and p_status = 'delivered') then
    null;
  else
    raise exception 'cannot move an order from % to %', v_order.status, p_status;
  end if;

  if p_status = 'delivered' then
    v_next := now();
  end if;

  update public.orders
     set status = p_status,
         picked_up_at = case when p_status = 'pickup' then now() else picked_up_at end,
         arrived_at   = case when p_status = 'arrived' then now() else arrived_at end,
         delivered_at = v_next,
         -- 'pending' is the only state this overwrites. A recorded refund or a failed charge is
         -- a deliberate financial entry, and a rider tapping Done must not silently erase either.
         payment_status = case
           when p_status = 'delivered' and v_order.payment_status = 'pending' then 'paid'
           else payment_status end
   where id = p_order_id;

  insert into public.order_events (order_id, actor_id, from_status, to_status)
  values (p_order_id, auth.uid(), v_order.status, p_status);

  return jsonb_build_object('order_id', p_order_id, 'status', p_status);
end;
$$;

revoke all on function public.update_order_status(uuid, public.order_status) from public;
grant execute on function public.update_order_status(uuid, public.order_status) to authenticated;

-- ------------------------------------------------------- 2. the admin's authority

-- Two rungs settle: 'paid', which is the card ladder's rung between placed and confirmed and is
-- exactly what an operator means when they tap it, and 'delivered' (step 10), the admin's own
-- version of a job finished. Walking an order back down the line does not unsettle it — refunds
-- and reversals run through admin_set_payment_status, which writes order_events on its own.
--
-- The admin's ladder is not filtered by payment method here. order_step has no idea what the
-- money is, and a cash order parked on 'paid' by an older dashboard should settle rather than
-- throw; the admin app simply stops offering the rung.
create or replace function public.admin_set_order_status(
  p_order_id uuid,
  p_status public.order_status,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders;
  v_step  int := public.order_step(p_status);
begin
  perform public.require_admin();

  select * into v_order
    from public.orders
   where id = p_order_id
     for update;

  if not found then
    raise exception 'order not found';
  end if;

  if v_order.status = p_status then
    return jsonb_build_object('order_id', p_order_id, 'status', p_status, 'changed', false);
  end if;

  if v_step is not null and v_step >= 6 and v_order.driver_id is null then
    raise exception 'assign a rider before %', p_status;
  end if;

  update public.orders
     set status = p_status,
         driver_id = case when v_step is not null and v_step < 6 then null else driver_id end,
         assigned_at = case
           when v_step is not null and v_step < 6 then null
           else coalesce(assigned_at, case when v_step = 6 then now() end) end,
         picked_up_at = case
           when v_step is not null and v_step < 7 then null
           else coalesce(picked_up_at, case when v_step = 7 then now() end) end,
         arrived_at = case
           when v_step is not null and v_step < 9 then null
           else coalesce(arrived_at, case when v_step = 9 then now() end) end,
         delivered_at = case
           when v_step is not null and v_step < 10 then null
           else coalesce(delivered_at, case when v_step = 10 then now() end) end,
         cancelled_at = case
           when p_status = 'cancelled' then coalesce(cancelled_at, now()) else null end,
         payment_status = case
           when v_order.payment_status = 'pending'
            and (p_status = 'paid' or v_step = 10) then 'paid'
           else payment_status end
   where id = p_order_id;

  insert into public.order_events (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, auth.uid(), v_order.status, p_status,
          coalesce(nullif(btrim(p_note), ''), 'changed by admin'));

  return jsonb_build_object(
    'order_id', p_order_id,
    'status', p_status,
    'changed', true,
    'driver_id', case when v_step is not null and v_step < 6 then null else v_order.driver_id end
  );
end;
$$;

revoke all on function public.admin_set_order_status(uuid, public.order_status, text) from public;
grant execute on function public.admin_set_order_status(uuid, public.order_status, text) to authenticated;

-- ------------------------------------------------------------ 3. what still happens

-- Nothing else needs wiring, and it is worth naming why:
--
--   orders.paid_at is stamped by trg_orders_paid_at (0016), which fires on any UPDATE whose SET
--   list names payment_status — both statements above do, even when the value is unchanged.
--   outbound's payment_paid event is queued by trg_orders_outbox (0021), which already watches
--   payment_status, so the customer and the staff notice go out on the same row change.
--   All three apps read payment_status off the orders row, and orders is in the realtime
--   publication, so a settled order redraws everywhere without a second write.

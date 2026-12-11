-- Rider has arrived — the step between "on the road" and "delivered"
-- A customer watching the tracker sees a rider stop moving and then, some minutes later, the
-- order vanish into "delivered". Nothing in between tells them the food is at their door, which is
-- the moment they stop what they are doing and come downstairs. The rider needs it too: an order
-- marked delivered while the customer is still putting their shoes on is a dispute waiting to
-- happen, and the hand-over timestamp is the only proof of when the bag actually changed hands.
--
-- Pushed through the same outbox the other milestones use, so arrival reaches the customer as a
-- notification rather than only as a pixel moving on a map they may not have open.

-- ------------------------------------------------------------ 1. the status exists
--
-- IF NOT EXISTS makes a replay a notice instead of an abort. Position matters more than it looks:
-- placed after 'enroute' and before 'delivered', anything that sorts by the enum — admin_status_counts
-- through public.order_step, a progress bar reading enum range — walks the ladder in the order the
-- night actually happens.
--
-- One caveat from ALTER TYPE: inside a transaction block the new value cannot be *used* until the
-- commit. Nothing below uses it as a literal; the function bodies that mention 'arrived' are parsed
-- when they run, which is after this file has committed.
alter type public.order_status add value if not exists 'arrived' after 'enroute';

-- When the rider said they were outside. Kept beside picked_up_at and delivered_at rather than
-- folded into order_events so the receipt and a support query can read it without parsing a log.
alter table public.orders
  add column if not exists arrived_at timestamptz;

-- ------------------------------------------------------- 2. the rider may set it
--
-- 0008's body, with 'arrived' admitted between 'enroute' and 'delivered'. enroute → delivered
-- stays legal: an order already on the road when this migration lands has no way back to the
-- arrived step, and a rider should not be unable to close a job because the ladder grew under them.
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
         delivered_at = v_next
   where id = p_order_id;

  insert into public.order_events (order_id, actor_id, from_status, to_status)
  values (p_order_id, auth.uid(), v_order.status, p_status);

  return jsonb_build_object('order_id', p_order_id, 'status', p_status);
end;
$$;

revoke all on function public.update_order_status(uuid, public.order_status) from public;
grant execute on function public.update_order_status(uuid, public.order_status) to authenticated;

-- ---------------------------------------------------- 3. the admin's copy of the ladder
--
-- order_step is what the queue sorts by and what admin_set_order_status reads to decide which
-- timestamps exist. arrived takes 9 and delivered moves to 10; every existing comparison in 0009
-- is against 5 or 6, below the insertion point, so nothing else shifts.
--
-- The cast to text is load-bearing, not tidiness. This function is language sql, so Postgres
-- parses its body at CREATE FUNCTION time — inside this same transaction, where 'arrived' is added
-- but not yet committed, and that raises 55P04 "unsafe use of new value". Every other function here
-- is plpgsql, whose body is only parsed when it first runs, which is after the commit, so their
-- bare enum comparisons are safe. Comparing on the label instead means no enum literal to resolve.
create or replace function public.order_step(p_status public.order_status)
returns int
language sql
immutable
set search_path = public
as $$
  select case p_status::text
    when 'placed'     then 1
    when 'paid'       then 2
    when 'confirmed'  then 3
    when 'preparing'  then 4
    when 'ready'      then 5
    when 'assigned'   then 6
    when 'pickup'     then 7
    when 'enroute'    then 8
    when 'arrived'    then 9
    when 'delivered'  then 10
    else null
  end;
$$;

revoke all on function public.order_step(public.order_status) from public;

-- 0009's body with the arrival stamp threaded through. Both cases matter: pushing an order to
-- arrived has to record when, and walking it back below arrived has to erase the claim, or the
-- receipt shows an arrival that the kitchen just undid.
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
           when p_status = 'cancelled' then coalesce(cancelled_at, now()) else null end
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

-- An order sitting at someone's door is still on the road. Without this the admin header count
-- drops the moment a rider taps Arrived, which reads as the job disappearing.
create or replace function public.admin_kpis()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_today date := public.kapuka_today();
  v_out   jsonb;
begin
  perform public.require_admin();

  select jsonb_build_object(
    'today_orders',    count(*) filter (where public.kapuka_day(o.placed_at) = v_today),
    'today_gross',     coalesce(sum(o.total)    filter (where public.kapuka_day(o.placed_at) = v_today and o.status <> 'cancelled'), 0),
    'today_rider_pay', coalesce(sum(o.delivery_fee + o.tip) filter (where public.kapuka_day(o.placed_at) = v_today and o.status = 'delivered'), 0),
    'today_net',       coalesce(sum(o.subtotal - o.discount) filter (where public.kapuka_day(o.placed_at) = v_today and o.status <> 'cancelled'), 0),
    'week_orders',     count(*) filter (where public.kapuka_day(o.placed_at) >= v_today - 6),
    'week_gross',      coalesce(sum(o.total)    filter (where public.kapuka_day(o.placed_at) >= v_today - 6 and o.status <> 'cancelled'), 0),
    'week_rider_pay',  coalesce(sum(o.delivery_fee + o.tip) filter (where public.kapuka_day(o.placed_at) >= v_today - 6 and o.status = 'delivered'), 0),
    'week_net',        coalesce(sum(o.subtotal - o.discount) filter (where public.kapuka_day(o.placed_at) >= v_today - 6 and o.status <> 'cancelled'), 0),
    'month_orders',    count(*) filter (where public.kapuka_day(o.placed_at) >= v_today - 29),
    'month_gross',     coalesce(sum(o.total)    filter (where public.kapuka_day(o.placed_at) >= v_today - 29 and o.status <> 'cancelled'), 0),
    'month_rider_pay', coalesce(sum(o.delivery_fee + o.tip) filter (where public.kapuka_day(o.placed_at) >= v_today - 29 and o.status = 'delivered'), 0),
    'month_net',       coalesce(sum(o.subtotal - o.discount) filter (where public.kapuka_day(o.placed_at) >= v_today - 29 and o.status <> 'cancelled'), 0),
    'open_orders',     count(*) filter (where o.status not in ('delivered', 'cancelled')),
    'waiting_rider',   count(*) filter (where o.status = 'ready' and o.driver_id is null),
    'on_the_road',     count(*) filter (where o.status in ('assigned', 'pickup', 'enroute', 'arrived')),
    'cancelled_orders', count(*) filter (where o.status = 'cancelled'),
    'cash_orders',     count(*) filter (where o.payment_method = 'cash' and o.status <> 'cancelled'),
    'card_orders',     count(*) filter (where o.payment_method = 'card' and o.status <> 'cancelled'),
    'unpaid_collected', count(*) filter (where o.payment_status = 'pending' and o.status = 'delivered'),
    -- avg() over extract() is double precision before Postgres 14 and numeric after;
    -- cast first so round() has one argument type to work with either way.
    'avg_pickup_minutes', round((avg(extract(epoch from (o.picked_up_at - o.assigned_at)) / 60)
                          filter (where o.picked_up_at is not null and o.assigned_at is not null))::numeric),
    'avg_delivery_minutes', round((avg(extract(epoch from (o.delivered_at - o.assigned_at)) / 60)
                          filter (where o.delivered_at is not null and o.assigned_at is not null))::numeric)
  ) into v_out
  from public.orders o;

  return v_out || jsonb_build_object(
    'customers',      (select count(*) from public.profiles where role = 'customer'),
    'new_customers_7', (select count(*) from public.profiles where role = 'customer'
                         and public.kapuka_day(created_at) >= v_today - 6),
    'riders',         (select count(*) from public.profiles where role = 'driver'),
    'riders_online',  (select count(*) from public.drivers where is_online),
    'menu_items',     (select count(*) from public.menu_items),
    'menu_off',       (select count(*) from public.menu_items where is_available = false),
    'featured_items', (select count(*) from public.menu_items where is_featured),
    'categories',     (select count(*) from public.categories where is_active)
  );
end;
$$;

revoke all on function public.admin_kpis() from public;
grant execute on function public.admin_kpis() to authenticated;

-- ---------------------------------------------------- 4. the rider is still callable
--
-- 0017 hands out the rider's number only while they are on the job, and stopped at enroute. That
-- is the wrong cut now: the doorstep is when a buzzer, a gate or a customer who has not come
-- downstairs actually needs a phone call.
create or replace function public.order_contact(p_order_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_order   public.orders;
  v_name    text;
  v_phone   text;
  v_vehicle text;
  v_callable boolean;
begin
  if auth.uid() is null then
    raise exception 'sign in first' using errcode = '42501';
  end if;

  select * into v_order from public.orders where id = p_order_id;

  if not found then
    raise exception 'order not found' using errcode = 'P0002';
  end if;

  if v_order.customer_id is distinct from auth.uid() then
    raise exception 'that is not your order' using errcode = '42501';
  end if;

  if v_order.driver_id is null then
    return jsonb_build_object(
      'status', v_order.status, 'has_rider', false, 'callable', false
    );
  end if;

  select p.full_name, p.phone, d.vehicle
    into v_name, v_phone, v_vehicle
    from public.profiles p
    left join public.drivers d on d.id = p.id
   where p.id = v_order.driver_id;

  v_callable := v_order.status in ('assigned', 'pickup', 'enroute', 'arrived')
                and v_phone is not null and btrim(v_phone) <> '';

  return jsonb_build_object(
    'status', v_order.status,
    'has_rider', true,
    'callable', v_callable,
    'name', v_name,
    'vehicle', v_vehicle,
    'phone', case when v_callable then btrim(v_phone) else null end
  );
end;
$$;

revoke all on function public.order_contact(uuid) from public;
grant execute on function public.order_contact(uuid) to authenticated;

-- ------------------------------------------------------------- 5. the queue's word
-- Same rebuild idiom 0019 used: the constraint is dropped and re-added, never widened in place,
-- so replaying this file on a database that already has 'rider_arrived' is a no-op.
alter table public.outbound drop constraint if exists outbound_event_check;
alter table public.outbound add constraint outbound_event_check check (event in (
  'order_created',
  'payment_paid',
  'order_confirmed',
  'order_ready',
  'rider_assigned',
  'rider_enroute',
  'rider_arrived',     -- the rider is at the door, before the bag is handed over
  'trip_completed',
  'order_cancelled',
  'order_message'
));

-- -------------------------------------------------------- 6. enqueue the moment
--
-- 0019's branches are carried over unchanged and the arrival branch is added. One definition,
-- because this trigger is the only writer for these rows apart from a dashboard edit.
create or replace function public.trg_orders_outbox()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if TG_OP = 'INSERT' then
    perform public.outbound_enqueue('order_created', new.id, jsonb_build_object(
      'customer_id', new.customer_id,
      'total', new.total,
      'payment_ref', new.payment_ref,
      'payment_method', new.payment_method
    ));
    return new;
  end if;

  if new.payment_status = 'paid' and old.payment_status is distinct from 'paid' then
    perform public.outbound_enqueue('payment_paid', new.id, jsonb_build_object(
      'customer_id', new.customer_id,
      'driver_id', new.driver_id,
      'total', new.total,
      'payment_ref', new.payment_ref,
      'payment_method', new.payment_method
    ));
  end if;

  if new.status = 'confirmed' and old.status is distinct from 'confirmed' then
    perform public.outbound_enqueue('order_confirmed', new.id, jsonb_build_object(
      'customer_id', new.customer_id,
      'driver_id', new.driver_id,
      'total', new.total,
      'payment_ref', new.payment_ref
    ));
  end if;

  if new.status = 'ready' and old.status is distinct from 'ready' then
    perform public.outbound_enqueue('order_ready', new.id, jsonb_build_object(
      'customer_id', new.customer_id,
      'driver_id', new.driver_id,
      'total', new.total,
      'payment_ref', new.payment_ref
    ));
  end if;

  if new.driver_id is not null and old.driver_id is distinct from new.driver_id then
    perform public.outbound_enqueue('rider_assigned', new.id, jsonb_build_object(
      'customer_id', new.customer_id,
      'driver_id', new.driver_id,
      'total', new.total,
      'payment_ref', new.payment_ref
    ));
  end if;

  if new.status = 'enroute' and old.status is distinct from 'enroute' then
    perform public.outbound_enqueue('rider_enroute', new.id, jsonb_build_object(
      'customer_id', new.customer_id,
      'driver_id', new.driver_id,
      'total', new.total,
      'payment_ref', new.payment_ref
    ));
  end if;

  -- 'distinct' rather than a strict enroute → arrived read: the admin can push an order to
  -- arrived from the dashboard, and the customer at the door needs the same notice either way.
  if new.status = 'arrived' and old.status is distinct from 'arrived' then
    perform public.outbound_enqueue('rider_arrived', new.id, jsonb_build_object(
      'customer_id', new.customer_id,
      'driver_id', new.driver_id,
      'total', new.total,
      'payment_ref', new.payment_ref
    ));
  end if;

  if new.status = 'delivered' and old.status is distinct from 'delivered' then
    perform public.outbound_enqueue('trip_completed', new.id, jsonb_build_object(
      'customer_id', new.customer_id,
      'driver_id', new.driver_id,
      'total', new.total,
      'delivery_fee', new.delivery_fee,
      'tip', new.tip,
      'payment_ref', new.payment_ref
    ));
  end if;

  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    perform public.outbound_enqueue('order_cancelled', new.id, jsonb_build_object(
      'customer_id', new.customer_id,
      'driver_id', new.driver_id,
      'total', new.total,
      'payment_ref', new.payment_ref,
      'payment_status', new.payment_status
    ));
  end if;

  return new;
end;
$$;

revoke all on function public.trg_orders_outbox() from public;

-- arrived_at joins the list so an admin dashboard write that only stamps the column still queues
-- the moment rather than silently changing the row.
drop trigger if exists orders_outbox on public.orders;
create trigger orders_outbox
  after insert or update of status, payment_status, driver_id, arrived_at on public.orders
  for each row execute function public.trg_orders_outbox();

-- ------------------------------------------------------------- 7. what fires when
--
--   rider sets enroute   → rider_enroute   → customer
--   rider sets arrived   → rider_arrived   → customer
--   rider sets delivered → trip_completed  → rider + customer
--
-- Nothing here needs an email. The customer's milestones stay push-only, and the staff mail
-- rounds cover the dispatch side, where an arrival is a rider tapping a button rather than a
-- kitchen action.

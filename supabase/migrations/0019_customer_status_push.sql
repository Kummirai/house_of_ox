-- Kapuka Food — customer delivery milestones
-- 0015 queues five events and 0017 adds the chat ping, but only one of them ever reaches the
-- person who ordered: payment_paid. An order_ready push goes to the riders, and its email list
-- deliberately drops the customer, so a customer hears nothing when their food is finished, when
-- a rider takes it, when that rider leaves the kitchen, or when it arrives. They watch the status
-- change on a screen they are not looking at.
--
-- This adds the three lifecycle moments no event covered — confirmed, a rider attached, on the
-- road — so the customer app's five milestones (confirmed, ready, assigned, en route, delivered)
-- all have a queue row behind them. The two that already had one (ready, delivered) change only in
-- supabase/functions/notify, where the recipient list grows.
--
-- Push only, no new mail: five receipts on one order would be worse than the silence this fixes.

-- ------------------------------------------------------------------ 1. vocabulary

-- Same idiom 0017 used to add order_message: the check constraint is rebuilt, never widened in
-- place, so the migration replays cleanly on a database that already has it.
alter table public.outbound drop constraint if exists outbound_event_check;
alter table public.outbound add constraint outbound_event_check check (event in (
  'order_created',
  'payment_paid',
  'order_confirmed',   -- kitchen accepted it: the customer stops wondering if it landed
  'order_ready',
  'rider_assigned',    -- a rider is attached, for the first time or in place of another
  'rider_enroute',     -- the rider left the kitchen with it
  'trip_completed',
  'order_cancelled',
  'order_message'
));

-- ------------------------------------------------------------- 2. enqueue the gaps

-- Rewritten whole, because 0015's branches stay exactly as they were and three are added. Keeping
-- one definition matters: this trigger is the only writer for these rows apart from a dashboard
-- edit, and two partial copies would drift.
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

  -- The kitchen's own acceptance, separate from the money: a cash order sits at 'placed' until
  -- someone marks it, and 'paid' can arrive after 'confirmed' when the rider collects on the way.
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

  -- Distinct rather than "is null then not null" on purpose: admin_assign_driver can swap one rider
  -- for another without touching the status, and the customer needs to know the person at their
  -- door changed. Re-assigning to the same rider is not a change, so it stays quiet.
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

-- driver_id joins the column list. A trigger "of" a column fires when the statement names it in
-- SET, so admin_set_order_status and admin_assign_driver already reached the old trigger through
-- status — but a dashboard edit that only attaches a rider did not, and that is exactly the case
-- where a customer is told a rider is coming.
drop trigger if exists orders_outbox on public.orders;
create trigger orders_outbox
  after insert or update of status, payment_status, driver_id on public.orders
  for each row execute function public.trg_orders_outbox();

-- No grants to add: 0015 section 6 already gives service_role full access to outbound, and the
-- sender reads the rider's name out of profiles with the same service key it uses everywhere else.

-- --------------------------------------------------------------- 3. what fires when
--
--   admin marks confirmed      → order_confirmed   → customer
--   payment recorded           → payment_paid      → kitchen + admin + customer (0015)
--   kitchen marks ready        → order_ready       → riders + customer
--   rider claims / admin assigns → rider_assigned  → customer
--   rider sets enroute         → rider_enroute     → customer
--   rider sets delivered       → trip_completed    → rider + customer
--   anyone cancels             → order_cancelled   → rider + admin (0015)
--
-- Steps 6 and up need a rider (admin_set_order_status refuses without one), so a collection order
-- moves from 'ready' straight to 'delivered' and the customer hears about those two.

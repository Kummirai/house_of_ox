-- Kapuka Food — card payments through Stripe
-- Cash stays the default; this adds the columns a card payment needs so the money
-- is never taken on the device. The client only ever receives a Stripe client
-- secret from supabase/functions/stripe, and only the Stripe webhook (or an admin)
-- moves payment_status to 'paid'.
--
-- Amounts are read from the orders row by the function, so a tampered client cannot
-- change what is charged: the intent is built from the database, not the request.

-- ------------------------------------------------------------------ 1. columns

alter table public.orders
  add column if not exists stripe_payment_intent text;

alter table public.orders
  add column if not exists paid_at timestamptz;

comment on column public.orders.stripe_payment_intent is
  'pi_… returned by Stripe for this order. Null for cash orders.';
comment on column public.orders.paid_at is
  'When payment_status last became paid, whichever app or webhook did it.';

-- One intent per order, and one order per intent: the webhook finds the row by this
-- value, so it must not be reusable across orders.
create unique index if not exists orders_stripe_intent_idx
  on public.orders (stripe_payment_intent)
  where stripe_payment_intent is not null;

create index if not exists orders_paid_at_idx
  on public.orders (paid_at desc)
  where paid_at is not null;

-- ------------------------------------------------------------------ 2. stamp
-- paid_at is derived from payment_status, and three paths can set that status
-- (the admin app, the Stripe webhook through service_role, and a dashboard edit).
-- Stamping it in one place keeps the earnings and dispatch emails honest.

create or replace function public.trg_orders_paid_at()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.payment_status = 'paid' and old.payment_status is distinct from 'paid' then
    new.paid_at := coalesce(new.paid_at, now());
  elsif new.payment_status is distinct from 'paid' then
    new.paid_at := null;
  end if;

  return new;
end;
$$;

revoke all on function public.trg_orders_paid_at() from public;

drop trigger if exists orders_paid_at on public.orders;
create trigger orders_paid_at
  before update of payment_status on public.orders
  for each row execute function public.trg_orders_paid_at();

-- ------------------------------------------------------------------ 3. grants
-- The webhook runs as service_role. Column additions inherit the table privileges
-- granted in 0002, so only the sequence-free writes below need stating.

grant usage on schema public to service_role;
grant update, select on public.orders to service_role;

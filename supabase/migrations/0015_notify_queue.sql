-- Kapuka Food — transactional message queue (Supabase / Postgres)
-- Brevo (email) and Expo Push (devices) are both network calls that can fail, and
-- a customer's order must still be recorded when they do. So the database writes a
-- row describing what happened, and supabase/functions/notify turns those rows into
-- messages, retrying on its own clock. Nothing is sent from a trigger: a trigger
-- cannot make an HTTP call, and a slow mail provider must never slow down an order.
--
-- Rows carry the event and the order id, not addresses or message bodies. The
-- function reads the people and the money from the tables at send time, so a retry
-- hours later still reflects the order as it stands, and no customer email address
-- is duplicated into a queue table.

-- ------------------------------------------------------------------ 1. queue

create table if not exists public.outbound (
  id        bigint generated always as identity primary key,
  event     text not null check (event in (
              'order_created',    -- kitchen: a new ticket to work
              'payment_paid',     -- kitchen: money is in, dispatch can proceed
              'order_ready',      -- riders: collectable now
              'trip_completed',   -- rider: earnings summary for the delivery
              'order_cancelled'   -- rider (if assigned) and kitchen
            )),
  order_id  uuid references public.orders (id) on delete cascade,
  -- ids and amounts only: customer_id, driver_id, total, delivery_fee, tip,
  -- payment_ref. Content is assembled by the function.
  payload   jsonb not null default '{}'::jsonb,
  status    text not null default 'pending' check (status in ('pending', 'sent', 'failed', 'skipped')),
  attempts  int not null default 0,
  last_error text,
  -- A row is only picked up once this moment has passed, which is how a failed
  -- send waits out an increasing backoff without a scheduler.
  next_attempt_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  sent_at    timestamptz
);

-- The sender's working query is "what is due, oldest first", and it runs on every
-- drain. A partial index keeps it off the history.
create index if not exists outbound_due_idx
  on public.outbound (next_attempt_at)
  where status = 'pending';

create index if not exists outbound_order_idx
  on public.outbound (order_id, created_at desc);

alter table public.outbound enable row level security;

-- No policies: no app role may read or write the queue. Only service_role (the
-- Edge Function, which bypasses RLS) touches these rows. An operator can still
-- inspect it from the dashboard SQL editor, which runs as postgres.

-- ------------------------------------------------------------- 2. enqueue

create or replace function public.outbound_enqueue(
  p_event   text,
  p_order_id uuid,
  p_payload jsonb default '{}'::jsonb
)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.outbound (event, order_id, payload)
  values (p_event, p_order_id, coalesce(p_payload, '{}'::jsonb));
$$;

revoke all on function public.outbound_enqueue(text, uuid, jsonb) from public;

-- ------------------------------------------------------- 3. order triggers
-- Written against the columns the apps actually update, so every path is covered:
-- place_order (insert), admin_set_payment_status, admin_set_order_status,
-- claim_order, update_order_status, customer_cancel_order, and a direct dashboard
-- edit of the same columns.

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

  if new.status = 'ready' and old.status is distinct from 'ready' then
    perform public.outbound_enqueue('order_ready', new.id, jsonb_build_object(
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

drop trigger if exists orders_outbox on public.orders;
create trigger orders_outbox
  after insert or update of status, payment_status on public.orders
  for each row execute function public.trg_orders_outbox();

-- --------------------------------------------------------- 4. configuration
-- Not a secret: where the sender lives and who the mail appears to come from. The
-- Brevo API key never enters the database; it stays an Edge Function secret.

create table if not exists public.notify_config (
  id            int primary key default 1 check (id = 1),
  -- supabase functions deploy prints this. Empty means queue-only: rows accumulate
  -- and nothing is sent, which is the safe state for a project with no keys yet.
  function_url   text,
  send_enabled   boolean not null default false,
  -- Falls back to every profile with role 'admin' when unset.
  kitchen_email  text,
  sender_name    text not null default 'House Of Ox',
  -- Must be a sender verified in Brevo, otherwise every send is rejected.
  sender_email   text,
  updated_at     timestamptz not null default now()
);

insert into public.notify_config (id, function_url, send_enabled)
values (1, null, false)
on conflict (id) do nothing;

alter table public.notify_config enable row level security;

-- The admin app may read and edit its own settings; the storefront never sees them.
drop policy if exists "admin reads notify config" on public.notify_config;
create policy "admin reads notify config" on public.notify_config
  for select to authenticated
  using (public.app_role() = 'admin');

drop policy if exists "admin writes notify config" on public.notify_config;
create policy "admin writes notify config" on public.notify_config
  for update to authenticated
  using (public.app_role() = 'admin')
  with check (public.app_role() = 'admin' and id = 1);

-- --------------------------------------------------------------- 5. nudge
-- pg_net runs the request after commit, so the trigger only pays for handing a
-- message to a queue inside the database. Failures are swallowed on purpose: if the
-- sender is unreachable the rows stay pending and the next event (or a manual drain)
-- picks them up, and an order must never fail because a mail endpoint was down.

create or replace function public.outbound_nudge()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_url text;
begin
  select function_url into v_url from public.notify_config where id = 1;
  if v_url is null or btrim(v_url) = '' then
    return;
  end if;

  -- pg_net is installed on Supabase but not on a plain Postgres dump.
  if to_regnamespace('net') is null then
    return;
  end if;

  perform net.http_post(
    url := v_url,
    body := jsonb_build_object('limit', 10, 'queued_at', now()::text),
    headers := jsonb_build_object('content-type', 'application/json'),
    timeout_milliseconds := 3000
  );
exception
  when others then
    null;
end;
$$;

revoke all on function public.outbound_nudge() from public;

-- One nudge per statement is enough; the sender drains a batch, not one row.
create or replace function public.trg_outbound_nudge()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.outbound_nudge();
  return new;
end;
$$;

revoke all on function public.trg_outbound_nudge() from public;

drop trigger if exists outbound_nudge on public.outbound;
create trigger outbound_nudge
  after insert on public.outbound
  for each row execute function public.trg_outbound_nudge();

-- Drain what is already queued from the dashboard without waiting for an event:
--   select public.outbound_nudge();
-- and to see what is waiting:
--   select event, status, attempts, last_error, created_at
--     from public.outbound where status = 'pending' order by created_at;

-- ------------------------------------------------------------- 6. grants

grant usage on schema public to anon, authenticated, service_role;
grant all on public.outbound, public.notify_config to service_role;
grant usage, select on sequence public.outbound_id_seq to service_role;
grant select on public.notify_config to authenticated;

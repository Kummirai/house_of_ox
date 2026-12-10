-- Kapuka Food — order chat and rider contact (Supabase / Postgres)
-- A customer with a rider on the job currently has one way to reach anyone: the
-- kitchen's phone number on the tracking screen (0001 gives a customer token no read on
-- profiles beyond their own row). This adds the thread the app is missing — customer to
-- rider and back, scoped to one order — and the one narrow disclosure the call button
-- needs: the rider's number, only while that rider is on that order.
--
-- Everything is keyed on orders.id rather than on a conversation row. There is one
-- kitchen and one rider per order, so a separate threads table would only add a join and
-- a second place for membership to drift out of step with the order itself.

-- ------------------------------------------------------------------ 1. table

create table if not exists public.order_messages (
  -- Identity, not uuid: a thread is ordered by arrival, so a monotonic key makes that
  -- ordering index-only and gives the apps a stable list key.
  id          bigint generated always as identity primary key,
  order_id    uuid not null references public.orders (id) on delete cascade,
  -- Cascade, not restrict: an account that ever chatted must still be deletable, and the
  -- order itself survives (0001 restricts that removal), so only the lines go.
  author_id   uuid not null references public.profiles (id) on delete cascade,
  -- Stamped by the trigger in section 2, never taken from the client.
  author_kind text not null check (author_kind in ('customer', 'driver')),
  body        text not null check (btrim(body) <> '' and char_length(body) <= 500),
  created_at  timestamptz not null default now(),
  -- Set by whoever received it. Drives the unread dot on the entry points; an empty
  -- thread and a read one look identical until someone has something to say.
  read_at     timestamptz
);

-- The thread read is "this order, in order", and it runs every time a chat opens.
create index if not exists order_messages_thread_idx
  on public.order_messages (order_id, id);

-- The unread count is a partial-index scan: no rows once a thread has been read.
create index if not exists order_messages_unread_idx
  on public.order_messages (order_id, author_id)
  where read_at is null;

-- --------------------------------------------------- 2. who is writing, and to whom

-- The client sends order_id, author_id and body, and the two triggers decide the rest.
-- author_id is sent rather than defaulted in the trigger so the policy and the trigger see
-- the same row regardless of when RLS evaluates its WITH CHECK. What must not be spoofed in
-- a chat is who wrote it and whether they belong:
--
--   * author_kind comes out of the order row, so a customer token cannot post as the
--     rider it is talking to;
--   * matching against customer_id / driver_id at insert time is also what retires the
--     thread when the admin reassigns the job — the old rider is no longer on the order,
--     so their next message is rejected instead of landing in a stranger's thread.

create or replace function public.trg_order_messages_stamp()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders;
begin
  if new.author_id is null then
    raise exception 'write your own account id into author_id' using errcode = '42501';
  end if;

  if new.author_id is distinct from auth.uid() then
    raise exception 'you can only write messages as yourself' using errcode = '42501';
  end if;

  select * into v_order from public.orders where id = new.order_id;

  if not found then
    raise exception 'order not found' using errcode = 'P0002';
  end if;

  if v_order.status = 'cancelled' then
    raise exception 'this order was cancelled';
  end if;

  if v_order.customer_id = new.author_id then
    new.author_kind := 'customer';
  elsif v_order.driver_id = new.author_id then
    new.author_kind := 'driver';
  else
    raise exception 'no rider is on this order for you to message' using errcode = '42501';
  end if;

  return new;
end;
$$;

revoke all on function public.trg_order_messages_stamp() from public;

drop trigger if exists order_messages_stamp on public.order_messages;
create trigger order_messages_stamp
  before insert on public.order_messages
  for each row execute function public.trg_order_messages_stamp();

-- A sent message is a record of what was said, so the only column anyone may change is
-- the one that says they saw it. This trigger is what makes the read-receipt policy safe
-- on its own: RLS cannot name columns, so the shape of the row is guarded here.
create or replace function public.trg_order_messages_frozen()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.order_id    is distinct from old.order_id
     or new.author_id   is distinct from old.author_id
     or new.author_kind is distinct from old.author_kind
     or new.body        is distinct from old.body
     or new.created_at  is distinct from old.created_at then
    raise exception 'a sent message cannot be edited';
  end if;

  return new;
end;
$$;

revoke all on function public.trg_order_messages_frozen() from public;

drop trigger if exists order_messages_frozen on public.order_messages;
create trigger order_messages_frozen
  before update on public.order_messages
  for each row execute function public.trg_order_messages_frozen();

-- -------------------------------------------------------- 3. push the other side
-- Both parties keep the thread open in realtime only while their app is in the
-- foreground, so a message that arrives to a closed app would simply not be seen. The
-- row goes into the same queue 0015 built and supabase/functions/notify drains, which
-- means retries, backoff and dead-token pruning come free.

alter table public.outbound drop constraint if exists outbound_event_check;
alter table public.outbound add constraint outbound_event_check check (event in (
  'order_created',
  'payment_paid',
  'order_ready',
  'trip_completed',
  'order_cancelled',
  'order_message'     -- one party wrote to the thread; body comes from order_messages
));

create or replace function public.trg_order_messages_outbox()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders;
  v_from  text;
begin
  select * into v_order from public.orders where id = new.order_id;

  -- A reassignment between the insert and this trigger leaves the message addressed to
  -- nobody; the thread keeps it and no push is sent.
  if not found or v_order.driver_id is null then
    return new;
  end if;

  select full_name into v_from from public.profiles where id = new.author_id;

  if new.author_kind = 'customer' then
    perform public.outbound_enqueue('order_message', new.order_id, jsonb_build_object(
      'to', v_order.driver_id,
      'from_kind', 'customer',
      'from_name', v_from,
      'body', left(new.body, 140)
    ));
  else
    perform public.outbound_enqueue('order_message', new.order_id, jsonb_build_object(
      'to', v_order.customer_id,
      'from_kind', 'driver',
      'from_name', v_from,
      'body', left(new.body, 140)
    ));
  end if;

  return new;
end;
$$;

revoke all on function public.trg_order_messages_outbox() from public;

drop trigger if exists order_messages_outbox on public.order_messages;
create trigger order_messages_outbox
  after insert on public.order_messages
  for each row execute function public.trg_order_messages_outbox();

-- ------------------------------------------------------------------- 4. rls

alter table public.order_messages enable row level security;

-- The two people on the job, plus the admin token, which needs the transcript to settle
-- a dispute. Nobody else can see a line of it, and Realtime honours the same policies.
drop policy if exists "order chat readable by its parties" on public.order_messages;
create policy "order chat readable by its parties" on public.order_messages
  for select to authenticated
  using (
    exists (
      select 1 from public.orders o
      where o.id = order_messages.order_id
        and (o.customer_id = auth.uid() or o.driver_id = auth.uid() or public.app_role() = 'admin')
    )
  );

drop policy if exists "parties write their order chat" on public.order_messages;
create policy "parties write their order chat" on public.order_messages
  for insert to authenticated
  with check (
    author_id = auth.uid()
    and exists (
      select 1 from public.orders o
      where o.id = order_messages.order_id
        and (o.customer_id = auth.uid() or o.driver_id = auth.uid())
    )
  );

-- Only the receiving side marks a line read, and the frozen-row trigger in section 2 is
-- what keeps that update from being anything else.
drop policy if exists "recipient marks order chat read" on public.order_messages;
create policy "recipient marks order chat read" on public.order_messages
  for update to authenticated
  using (
    author_id is distinct from auth.uid()
    and exists (
      select 1 from public.orders o
      where o.id = order_messages.order_id
        and (o.customer_id = auth.uid() or o.driver_id = auth.uid())
    )
  )
  with check (author_id is distinct from auth.uid());

-- Writes go through the table directly: the two triggers above decide what a row may
-- look like, and a definer RPC in front of them would only move that logic out of reach
-- of the policies that keep strangers off it.

grant select, insert, update on public.order_messages to authenticated;
grant usage, select on sequence public.order_messages_id_seq to authenticated;

-- Realtime streams the row to whoever the policies above admit, so a thread only arrives on
-- the two phones that own it. Without this the table is invisible to a subscription.
--
-- Guarded because ALTER PUBLICATION has no IF NOT EXISTS form and a replay would fail with
-- 42710, which aborts the rest of the file. Membership means the table is already streaming.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
     where pubname = 'supabase_realtime'
       and schemaname = 'public'
       and tablename = 'order_messages'
  ) then
    execute 'alter publication supabase_realtime add table public.order_messages';
  end if;
end;
$$;

-- ------------------------------------------------------- 5. the rider's phone number

-- 0008 lets a rider read the customer's phone; nothing here yet lets a customer read the
-- rider's, which is why the tracking screen has always dialed the kitchen. Widening the
-- profiles policy would hand every customer every rider's number, so the disclosure goes
-- through a function that answers for one order at a time and only while a rider is
-- actually on the job.
--
-- The name and vehicle are safe to show once a rider exists; the number is returned only
-- inside the assigned/pickup/enroute window, which is the only time a call makes sense.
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

  -- This is the customer's own lookup. A rider already reads the customer's number
  -- through the profile policy in 0008 and does not need this path.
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

  v_callable := v_order.status in ('assigned', 'pickup', 'enroute')
                and v_phone is not null and btrim(v_phone) <> '';

  return jsonb_build_object(
    'status', v_order.status,
    'has_rider', true,
    'callable', v_callable,
    'name', v_name,
    'vehicle', v_vehicle,
    -- Null rather than the number: the app reads this as "no dial button", which is the
    -- truthful answer outside the window instead of a call that goes nowhere.
    'phone', case when v_callable then btrim(v_phone) else null end
  );
end;
$$;

revoke all on function public.order_contact(uuid) from public;
grant execute on function public.order_contact(uuid) to authenticated;

-- ------------------------------------------------------------ 6. retention
-- A delivered order's thread has little use once the receipt is settled, and nothing else
-- in the schema reads it. There is no scheduler in this project, so the operator prunes it
-- from the dashboard SQL editor when the table starts to grow:
--
--   delete from public.order_messages
--    where created_at < now() - interval '90 days';

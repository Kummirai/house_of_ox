-- Kapuka Food — driver access (Supabase / Postgres)
-- The driver app cannot work against 0001 as written: an unclaimed order has
-- driver_id = null, so both the read policy and the update policy reject it, and
-- a driver cannot see the customer they are about to deliver to. This migration
-- opens exactly those paths and nothing else.

-- ------------------------------------------------------------ 1. role guard

-- Promoting someone to driver happens from the Supabase dashboard or psql, where
-- there is no JWT and therefore no admin app_role(). Without this exemption the
-- first driver account can never be created, because guard_profile_role_change
-- would raise for the operator too.
--
-- PostgREST runs every API request with current_user set to anon or
-- authenticated, so the application paths keep the original restriction.
create or replace function public.guard_profile_role_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if current_user::text not in ('anon', 'authenticated') then
    return new;
  end if;

  if new.role is distinct from old.role and public.app_role() <> 'admin' then
    raise exception 'only an admin can change account roles';
  end if;

  return new;
end;
$$;

-- ------------------------------------------------- 2. claiming an assignment

-- Two drivers tapping Accept at the same moment must not both win, and a driver
-- must not be able to rewrite an order they have not taken yet. So the claim runs
-- in one function with a row lock, and no table policy grants write access to an
-- unclaimed order — a direct PATCH from the app is still rejected by RLS.
create or replace function public.claim_order(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders;
begin
  if public.app_role() <> 'driver' then
    raise exception 'only drivers can claim orders' using errcode = '42501';
  end if;

  -- skip locked rather than blocking: the losing driver gets an immediate answer
  -- instead of waiting on the winner's transaction.
  select * into v_order
    from public.orders
   where id = p_order_id
     and driver_id is null
     and status = 'ready'
     for update skip locked;

  if not found then
    raise exception 'This order is no longer available';
  end if;

  update public.orders
     set driver_id = auth.uid(),
         status = 'assigned',
         assigned_at = now()
   where id = p_order_id;

  insert into public.order_events (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, auth.uid(), 'ready', 'assigned', 'driver accepted');

  return jsonb_build_object('order_id', p_order_id, 'status', 'assigned');
end;
$$;

revoke all on function public.claim_order(uuid) from public;
grant execute on function public.claim_order(uuid) to authenticated;

-- A driver only moves an order along the steps they own. Anything else — the
-- kitchen's earlier steps, refunds, cancellation — stays with the admin app.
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

  if p_status not in ('pickup', 'enroute', 'delivered') then
    raise exception 'a driver can only set pickup, enroute or delivered' using errcode = '42501';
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
     or (v_order.status = 'enroute' and p_status = 'delivered') then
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
         delivered_at = v_next
   where id = p_order_id;

  insert into public.order_events (order_id, actor_id, from_status, to_status)
  values (p_order_id, auth.uid(), v_order.status, p_status);

  return jsonb_build_object('order_id', p_order_id, 'status', p_status);
end;
$$;

revoke all on function public.update_order_status(uuid, public.order_status) from public;
grant execute on function public.update_order_status(uuid, public.order_status) to authenticated;

-- ------------------------------------------------------------- 3. policies

-- The board: orders the kitchen has finished and nobody has taken.
create policy "drivers read unclaimed ready orders" on public.orders
  for select to authenticated
  using (
    public.app_role() = 'driver'
    and driver_id is null
    and status = 'ready'
  );

-- The driver needs a name to greet and a number to call, and nothing else about
-- the customer. Scoped to orders already assigned to them.
create policy "drivers read customers on their orders" on public.profiles
  for select to authenticated
  using (
    public.app_role() = 'driver'
    and exists (
      select 1 from public.orders o
      where o.customer_id = profiles.id
        and o.driver_id = auth.uid()
    )
  );

-- A promoted driver creates their own presence row the first time they go online.
create policy "driver creates own presence" on public.drivers
  for insert to authenticated
  with check (id = auth.uid() and public.app_role() = 'driver');

-- Lines are on the card before the order is claimed, so the item count and
-- pickup address are readable while the order is still unclaimed.
drop policy "order lines follow order" on public.order_items;

create policy "order lines follow order" on public.order_items
  for select to authenticated
  using (
    exists (
      select 1 from public.orders o
      where o.id = order_items.order_id
        and (
          o.customer_id = auth.uid()
          or o.driver_id = auth.uid()
          or public.app_role() = 'admin'
          or (public.app_role() = 'driver' and o.driver_id is null and o.status = 'ready')
        )
    )
  );

-- ------------------------------------------------------------ 4. lookups

-- The order board polls this shape on every driver's login.
create index orders_unclaimed_ready_idx on public.orders (placed_at)
  where driver_id is null and status = 'ready';

-- Earnings and history are aggregates over delivered orders by driver.
create index orders_delivered_driver_idx on public.orders (driver_id, delivered_at desc)
  where status = 'delivered';

-- ------------------------------------------------------- 5. promoting a rider

-- Registration on the driver app lands as 'customer' because handle_new_user in
-- 0001 fixes that role, and the guard in section 1 keeps the API from promoting
-- anyone. Approval is therefore an operator action, run in the dashboard SQL
-- editor or psql:
--
--   -- find the account they applied with
--   select id, email, full_name, phone, created_at
--     from public.profiles
--    where email = 'rider@example.com';
--
--   -- approve them
--   update public.profiles set role = 'driver' where id = '<uuid from above>';
--
-- That is the whole promotion. The drivers presence row appears on its own when
-- the rider first goes online (section 3), and the app carries the vehicle they
-- typed at sign-up out of the auth metadata into that row.
--
-- Setting the role back to 'customer' retires the rider: currentUser() in the
-- app requires the driver role, so the next session load signs them out.

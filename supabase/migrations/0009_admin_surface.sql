-- Kapuka Food — admin control and reporting (Supabase / Postgres)
-- The admin app used to read /api/admin/* on the old Next.js server, and every
-- figure it showed that the server did not supply was typed into the screen. This
-- migration gives the app a real source for the numbers (revenue, orders, rider
-- earnings, demand) and the three writes an operator actually needs: move an order,
-- put a rider on it, refund it.
--
-- Lists — orders, profiles, menu, store — are ordinary PostgREST reads. The admin's
-- own RLS policies in 0001 already allow them, so nothing extra is needed here.
-- Only the aggregates are functions, because they deliberately see every order.

-- --------------------------------------------------------- 1. local calendar

-- Revenue by day has to be bucketed on the kitchen's own clock. A 22:30 drop-off
-- belongs to that evening; if it lands on the next day because the database runs in
-- UTC, the dashboard will never match the till sheet.
create or replace function public.kapuka_tz()
returns text
language sql
stable
set search_path = public
as $$
  select coalesce(nullif(current_setting('kapuka.timezone', true), ''), 'Africa/Johannesburg');
$$;

create or replace function public.kapuka_day(p_at timestamptz)
returns date
language sql
stable
set search_path = public
as $$
  select (p_at at time zone public.kapuka_tz())::date;
$$;

create or replace function public.kapuka_today()
returns date
language sql
stable
set search_path = public
as $$
  select (now() at time zone public.kapuka_tz())::date;
$$;

-- The first local second of a day, for index-friendly range scans.
create or replace function public.kapuka_day_start(p_day date)
returns timestamptz
language sql
stable
set search_path = public
as $$
  select p_day::timestamp at time zone public.kapuka_tz();
$$;

-- ------------------------------------------------------------ 2. admin guard

-- Every admin_* function below is security definer, so it reads past RLS and this
-- check is the only thing gating it. Kept in one place so a future function cannot
-- forget it.
create or replace function public.require_admin()
returns void
language plpgsql
stable
set search_path = public
as $$
begin
  if public.app_role() is distinct from 'admin' then
    raise exception 'admin access only' using errcode = '42501';
  end if;
end;
$$;

-- Position along the kitchen's own lifecycle. cancelled sits outside the line, so it
-- intentionally has no step: cancelling preserves the stamps a rider already left.
create or replace function public.order_step(p_status public.order_status)
returns int
language sql
immutable
set search_path = public
as $$
  select case p_status
    when 'placed'     then 1
    when 'paid'       then 2
    when 'confirmed'  then 3
    when 'preparing'  then 4
    when 'ready'      then 5
    when 'assigned'   then 6
    when 'pickup'     then 7
    when 'enroute'    then 8
    when 'delivered'  then 9
    else null
  end;
$$;

-- ------------------------------------------------------- 3. order control

-- An admin moves an order anywhere on the line, including backwards when the kitchen
-- reworks an order. Riding backwards clears the stamps and the rider for the steps
-- that no longer apply, so the history on screen cannot claim a pickup that was
-- undone.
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
         delivered_at = case
           when v_step is not null and v_step < 9 then null
           else coalesce(delivered_at, case when v_step = 9 then now() end) end,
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

-- Assign, reassign (p_driver_id = another rider) or unassign (p_driver_id = null).
-- Taking a rider off an order puts it back on the driver board, so an order that was
-- already claimed is never stranded without somebody to deliver it.
create or replace function public.admin_assign_driver(
  p_order_id uuid,
  p_driver_id uuid,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders;
  v_next  public.order_status;
begin
  perform public.require_admin();

  select * into v_order
    from public.orders
   where id = p_order_id
     for update;

  if not found then
    raise exception 'order not found';
  end if;

  if p_driver_id is null then
    if v_order.driver_id is null then
      raise exception 'this order has no rider to remove';
    end if;
    v_next := case when public.order_step(v_order.status) > 5
                   then 'ready'::public.order_status
                   else v_order.status end;
  else
    if not exists (
      select 1 from public.profiles where id = p_driver_id and role = 'driver'
    ) then
      raise exception 'that account is not a rider';
    end if;
    if v_order.status = 'cancelled' then
      raise exception 'this order is cancelled — put it back on the line before assigning a rider';
    end if;
    -- Do not drag an order that is already on the road back to 'assigned'.
    v_next := case when public.order_step(v_order.status) < 6
                   then 'assigned'::public.order_status
                   else v_order.status end;
  end if;

  update public.orders
     set driver_id = p_driver_id,
         status = v_next,
         assigned_at = case
           when p_driver_id is null then null
           else coalesce(assigned_at, now()) end
   where id = p_order_id;

  insert into public.order_events (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, auth.uid(), v_order.status, v_next,
          coalesce(nullif(btrim(p_note), ''),
                   case when p_driver_id is null then 'rider removed'
                        else 'rider assigned by admin' end));

  return jsonb_build_object(
    'order_id', p_order_id,
    'driver_id', p_driver_id,
    'status', v_next,
    'changed', true
  );
end;
$$;

-- Refunding is a money action, not a lifecycle one: the order keeps its status so
-- the customer timeline still reads correctly, and only payment_status moves.
create or replace function public.admin_set_payment_status(
  p_order_id uuid,
  p_payment_status text,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders;
begin
  perform public.require_admin();

  if p_payment_status not in ('pending', 'paid', 'refunded', 'failed') then
    raise exception 'unknown payment status %', p_payment_status;
  end if;

  select * into v_order
    from public.orders
   where id = p_order_id
     for update;

  if not found then
    raise exception 'order not found';
  end if;

  if v_order.payment_status = p_payment_status then
    return jsonb_build_object('order_id', p_order_id, 'payment_status', p_payment_status, 'changed', false);
  end if;

  if p_payment_status = 'refunded' and v_order.payment_status <> 'paid' then
    raise exception 'only a paid order can be refunded';
  end if;

  update public.orders
     set payment_status = p_payment_status
   where id = p_order_id;

  insert into public.order_events (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, auth.uid(), v_order.status, v_order.status,
          coalesce(nullif(btrim(p_note), ''), 'payment marked ' || p_payment_status));

  return jsonb_build_object('order_id', p_order_id, 'payment_status', p_payment_status, 'changed', true);
end;
$$;

-- ---------------------------------------------------------- 4. aggregates

-- Money is split the way the business actually works: the customer pays the total,
-- the rider is owed the delivery fee plus the tip, and the kitchen keeps the food.
-- Showing one of those three as "revenue" would double-count the other two.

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
    'on_the_road',     count(*) filter (where o.status in ('assigned', 'pickup', 'enroute')),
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

-- One row per local day, zero-filled so a quiet Tuesday draws a short bar instead of
-- disappearing. The app derives day-over-day and week-over-week changes from these
-- rows and hides the comparison when the earlier window has no sales.
create or replace function public.admin_daily_sales(p_days int default 30)
returns table (
  day        date,
  orders     bigint,
  delivered  bigint,
  gross      numeric,
  rider_pay  numeric,
  net        numeric
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_window int := least(greatest(coalesce(p_days, 30), 1), 366);
begin
  perform public.require_admin();

  return query
    with days as (
      select generate_series(
        (public.kapuka_today() - (v_window - 1))::timestamp,
        public.kapuka_today()::timestamp,
        interval '1 day'
      )::date as day
    ),
    scoped as (
      select public.kapuka_day(o.placed_at) as day,
             o.status, o.total, o.subtotal, o.discount, o.delivery_fee, o.tip
        from public.orders o
       where o.placed_at >= public.kapuka_day_start(public.kapuka_today() - (v_window - 1))
    )
    select d.day,
           count(s.day),
           count(*) filter (where s.status = 'delivered'),
           coalesce(sum(s.total)             filter (where s.status <> 'cancelled'), 0),
           coalesce(sum(s.delivery_fee + s.tip) filter (where s.status = 'delivered'), 0),
           coalesce(sum(s.subtotal - s.discount) filter (where s.status <> 'cancelled'), 0)
      from days d
      left join scoped s on s.day = d.day
     group by d.day
     order by d.day;
end;
$$;

-- When the orders come in, on the kitchen's clock. 24 zero-filled rows.
create or replace function public.admin_hourly_demand(p_days int default 30)
returns table (hour_of_day int, orders bigint, gross numeric)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_window int := least(greatest(coalesce(p_days, 30), 1), 366);
begin
  perform public.require_admin();

  return query
    with hours as (
      select generate_series(0, 23) as hour_of_day
    ),
    scoped as (
      -- date_part with a quoted field: a bare HOUR here would collide with the
      -- plpgsql output column of the same name.
      select date_part('hour', o.placed_at at time zone public.kapuka_tz())::int as hour_of_day,
             o.total
        from public.orders o
       where o.status <> 'cancelled'
         and o.placed_at >= public.kapuka_day_start(public.kapuka_today() - (v_window - 1))
    )
    select h.hour_of_day,
           count(s.hour_of_day),
           coalesce(sum(s.total), 0)
      from hours h
      left join scoped s on s.hour_of_day = h.hour_of_day
     group by h.hour_of_day
     order by h.hour_of_day;
end;
$$;

-- Every status, including the empty ones, in lifecycle order. The orders tab uses
-- these for its filter chips so a chip can never advertise a count the list does not
-- have, and completion rate is derived from the delivered and cancelled rows here.
create or replace function public.admin_status_counts()
returns table (status public.order_status, orders bigint, gross numeric)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.require_admin();

  return query
    select s.status,
           count(o.id),
           coalesce(sum(o.total) filter (where o.status <> 'cancelled'), 0)
      from unnest(enum_range(null::public.order_status)) as s(status)
      left join public.orders o on o.status = s.status
     group by s.status
     order by public.order_step(s.status) nulls last;
end;
$$;

-- Lines are copied onto the order at checkout (order_items.name), so the ranking
-- survives a menu rename or deletion instead of falling apart on a null join.
create or replace function public.admin_top_items(
  p_days int default 30,
  p_limit int default 8
)
returns table (name text, quantity bigint, revenue numeric)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_window int := least(greatest(coalesce(p_days, 30), 1), 366);
  v_limit  int := least(greatest(coalesce(p_limit, 8), 1), 50);
begin
  perform public.require_admin();

  return query
    select oi.name,
           sum(oi.quantity)::bigint,
           sum(oi.unit_price * oi.quantity)
      from public.order_items oi
      join public.orders o on o.id = oi.order_id
     where o.status <> 'cancelled'
       and o.placed_at >= public.kapuka_day_start(public.kapuka_today() - (v_window - 1))
     group by oi.name
     order by sum(oi.quantity) desc, sum(oi.unit_price * oi.quantity) desc
     limit v_limit;
end;
$$;

-- Rider earnings are exactly what the driver app shows: delivery fee plus tip on
-- delivered jobs. Anything else on the two screens would not reconcile.
create or replace function public.admin_rider_board(p_days int default 30)
returns table (
  id           uuid,
  name         text,
  email        text,
  vehicle      text,
  is_online    boolean,
  deliveries   bigint,
  earnings     numeric,
  avg_minutes  numeric,
  last_job     timestamptz
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_window int := least(greatest(coalesce(p_days, 30), 1), 366);
begin
  perform public.require_admin();

  return query
    select p.id,
           coalesce(p.full_name, split_part(p.email, '@', 1), 'Rider') as name,
           p.email,
           d.vehicle,
           coalesce(d.is_online, false) as is_online,
           count(o.id) filter (where o.status = 'delivered') as deliveries,
           coalesce(sum(o.delivery_fee + o.tip) filter (where o.status = 'delivered'), 0) as earnings,
           round((avg(extract(epoch from (o.delivered_at - o.assigned_at)) / 60)
                 filter (where o.delivered_at is not null and o.assigned_at is not null))::numeric) as avg_minutes,
           max(o.delivered_at) filter (where o.status = 'delivered') as last_job
      from public.profiles p
      left join public.drivers d on d.id = p.id
      left join public.orders o
        on o.driver_id = p.id
       and o.placed_at >= public.kapuka_day_start(public.kapuka_today() - (v_window - 1))
     where p.role = 'driver'
     group by p.id, p.full_name, p.email, d.vehicle, d.is_online
     order by deliveries desc, name;
end;
$$;

-- --------------------------------------------------------------- 5. privileges

-- PostgREST turns any function an API role can execute into an endpoint, so the
-- default PUBLIC grant is removed from everything here and put back only on the nine
-- admin functions. The calendar and guard helpers stay owner-only: the admin
-- functions are security definer, so their bodies run as the owner and reach them
-- without the API ever seeing them as callable.
revoke all on function public.kapuka_tz(), public.kapuka_day(timestamptz),
             public.kapuka_today(), public.kapuka_day_start(date),
             public.require_admin(), public.order_step(public.order_status),
             public.admin_set_order_status(uuid, public.order_status, text),
             public.admin_assign_driver(uuid, uuid, text),
             public.admin_set_payment_status(uuid, text, text),
             public.admin_kpis(), public.admin_daily_sales(int),
             public.admin_hourly_demand(int), public.admin_status_counts(),
             public.admin_top_items(int, int), public.admin_rider_board(int) from public;

grant execute on function public.admin_set_order_status(uuid, public.order_status, text),
                 public.admin_assign_driver(uuid, uuid, text),
                 public.admin_set_payment_status(uuid, text, text),
                 public.admin_kpis(), public.admin_daily_sales(int),
                 public.admin_hourly_demand(int), public.admin_status_counts(),
                 public.admin_top_items(int, int), public.admin_rider_board(int) to authenticated;

-- Non-admins calling these get 'admin access only' from require_admin(); the grant
-- above is what lets an admin token through, not what authorises the read.

-- ------------------------------------------------------------- 6. one note

-- 0001 defines an "admin deletes orders" policy but 0002 never granted DELETE on
-- public.orders, and it stays that way on purpose. An operator cancels and refunds;
-- the row remains so the customer, the rider and the month-end numbers all still
-- agree. Deleting orders would rewrite the aggregates above.

-- Windowed aggregates scan placed_at; the status/customer/driver indexes in 0001 do
-- not cover it.
create index if not exists orders_placed_idx on public.orders (placed_at desc);

-- Kapuka Food — daily kitchen ticket
-- Every screen quoted an order with a slice of its uuid, so the pass counter said
-- "7F3A2B" and a cook had to read six letters off a screen to find the bag. A ticket is
-- what that counter actually needs: #001, #002, restarting each morning so the number
-- also tells the kitchen how deep into the run they are.
--
-- payment_ref (0013) keeps its job and stays as it was. It is unique for the life of the
-- account book, which is what the cash float, the Stripe metadata and a call-back about
-- last week's order require; a number that repeats every morning cannot carry those. So
-- this adds the ticket next to the reference rather than replacing it.

-- ------------------------------------------------------------ 1. service day

-- The run opens at 05:00 on the kitchen's own clock, which is why a 02:00 order belongs to
-- the previous day's rail. Built on the timezone hook 0009 introduced for the revenue
-- buckets, so setting kapuka.timezone moves both together.
create or replace function public.kapuka_service_day(p_at timestamptz)
returns date
language sql
stable
set search_path = public
as $$
  select ((p_at at time zone public.kapuka_tz()) - interval '5 hours')::date;
$$;

-- ------------------------------------------------------------ 2. the counter

-- One row per service day instead of a sequence: a sequence has no key to hang a date on
-- without creating one on the fly, and nextval is not transactional, so an order whose
-- insert was later rolled back would still have burned a number the kitchen never saw.
create table if not exists public.order_counters (
  service_day date primary key,
  seq         int  not null
);

-- No grants here, on purpose. 0002 does not auto-grant new tables, so this stays out of
-- reach of every API role; only the trigger below touches it, as its owner.

-- ------------------------------------------------------------ 3. the trigger

-- BEFORE INSERT so no path can forget it — the customer's place_order, the admin screens,
-- a future backend — which is the same reason 0013 put payment_ref in a column default.
-- Security definer because a customer may not write to the counter row, and the upsert
-- below is what makes two orders placed in the same millisecond take different numbers.
create or replace function public.set_order_ticket()
returns trigger
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_day date;
begin
  if new.ticket is null then
    v_day := public.kapuka_service_day(coalesce(new.placed_at, now()));

    insert into public.order_counters (service_day, seq)
    values (v_day, 1)
    on conflict (service_day) do update set seq = order_counters.seq + 1
    returning seq into new.ticket;

    new.ticket_day := v_day;
  end if;

  return new;
end;
$$;

-- ------------------------------------------------------------ 4. the columns

alter table public.orders
  add column if not exists ticket     int,
  add column if not exists ticket_day date;

-- Rows placed before this migration take their number from the order they were placed in,
-- so the board continues from where the last order sits instead of restarting under it.
-- Replaying this file finds those rows already filled and leaves them alone.
with ranked as (
  select id,
         public.kapuka_service_day(placed_at) as day,
         row_number() over (
           partition by public.kapuka_service_day(placed_at)
           order by placed_at, id
         ) as n
  from public.orders
)
update public.orders o
set ticket = ranked.n,
    ticket_day = ranked.day
from ranked
where o.id = ranked.id
  and o.ticket is null;

-- Pick each day's rail up from its highest ticket, so the next order continues the count.
insert into public.order_counters (service_day, seq)
select ticket_day, max(ticket)
from public.orders
where ticket is not null
group by ticket_day
on conflict (service_day) do update
set seq = greatest(order_counters.seq, excluded.seq);

alter table public.orders alter column ticket     set not null;
alter table public.orders alter column ticket_day set not null;

-- The number only means anything with its day, and this is what makes the pair unique:
-- today's #001 and tomorrow's #001 are different orders, never the same row.
create unique index if not exists orders_ticket_idx on public.orders (ticket_day, ticket);

-- After the columns, so the very first insert already has somewhere to put the result.
create or replace trigger orders_set_ticket
  before insert on public.orders
  for each row execute function public.set_order_ticket();

-- ------------------------------------------------------------ 5. the receipt

-- Supersedes the body in 0013_payment_reference.sql. The only change is that the insert
-- reads the ticket back and hands it over, so the confirmation screen shows the number the
-- kitchen will call without a second round trip.
create or replace function public.place_order(
  p_items             jsonb,
  p_delivery_address  text,
  p_payment_method    text            default 'cash',
  p_tip               numeric         default 0,
  p_notes             text            default null,
  p_delivery_lat      double precision default null,
  p_delivery_lng      double precision default null
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_uid        uuid := auth.uid();
  v_role       text;
  v_store      public.store%rowtype;
  v_subtotal   numeric(10, 2) := 0;
  v_total      numeric(10, 2);
  v_order_id   uuid;
  v_ref        text;
  v_ticket     int;
  v_item       jsonb;
  v_qty        int;
  v_name       text;
  v_price      numeric(10, 2);
begin
  if v_uid is null then
    raise exception 'sign in before placing an order';
  end if;

  select role into v_role from public.profiles where id = v_uid;
  if v_role is distinct from 'customer' then
    raise exception 'only customer accounts can place orders';
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0 then
    raise exception 'your cart is empty';
  end if;
  if jsonb_array_length(p_items) > 30 then
    raise exception 'an order can hold at most 30 lines';
  end if;
  if p_payment_method is null or p_payment_method not in ('cash', 'card') then
    raise exception 'choose cash or card';
  end if;
  if trim(coalesce(p_delivery_address, '')) = '' then
    raise exception 'enter a delivery address';
  end if;
  if coalesce(p_tip, 0) < 0 or coalesce(p_tip, 0) > 1000 then
    raise exception 'tip amount is not valid';
  end if;

  select * into v_store from public.store where id = 1;
  if not found then
    raise exception 'the store is not configured yet';
  end if;
  if not v_store.is_open then
    raise exception 'Kapuka is closed right now';
  end if;

  for v_item in
    select t.item from jsonb_array_elements(p_items) as t(item)
  loop
    v_qty := nullif(v_item ->> 'quantity', '')::int;
    if v_qty is null or v_qty < 1 or v_qty > 20 then
      raise exception 'each item needs a quantity between 1 and 20';
    end if;

    select name, price into v_name, v_price
    from public.menu_items
    where id = nullif(v_item ->> 'menu_item_id', '')::uuid;

    if not found then
      raise exception 'an item in your cart is no longer on the menu';
    end if;
    if not (select is_available from public.menu_items
            where id = nullif(v_item ->> 'menu_item_id', '')::uuid) then
      raise exception '%s is sold out', v_name;
    end if;

    v_subtotal := v_subtotal + v_price * v_qty;
  end loop;

  if v_subtotal < v_store.min_order then
    raise exception 'the minimum order is R%s', v_store.min_order;
  end if;

  v_total := v_subtotal + v_store.delivery_fee + coalesce(p_tip, 0);

  insert into public.orders (
      customer_id, status, payment_method, payment_status,
      subtotal, delivery_fee, tip, discount, total,
      notes, delivery_address, delivery_lat, delivery_lng
    )
    values (
      v_uid, 'placed', p_payment_method, 'pending',
      v_subtotal, v_store.delivery_fee, coalesce(p_tip, 0), 0, v_total,
      nullif(trim(coalesce(p_notes, '')), ''), trim(p_delivery_address),
      p_delivery_lat, p_delivery_lng
    )
    returning id, payment_ref, ticket into v_order_id, v_ref, v_ticket;

  -- Prices are re-read here rather than taken from the request.
  insert into public.order_items (order_id, menu_item_id, name, unit_price, quantity, image_url)
  select v_order_id, m.id, m.name, m.price, x.qty, m.image_url
  from (
    select (t.item ->> 'menu_item_id')::uuid as mid,
           nullif(t.item ->> 'quantity', '')::int as qty
    from jsonb_array_elements(p_items) as t(item)
  ) x
  join public.menu_items m on m.id = x.mid;

  insert into public.order_events (order_id, actor_id, to_status, note)
  values (v_order_id, v_uid, 'placed', 'order placed');

  return jsonb_build_object(
    'order_id', v_order_id,
    'payment_ref', v_ref,
    'ticket', v_ticket,
    'status', 'placed',
    'subtotal', v_subtotal,
    'delivery_fee', v_store.delivery_fee,
    'tip', coalesce(p_tip, 0),
    'discount', 0,
    'total', v_total
  );
end;
$$;

revoke all on function public.place_order(jsonb, text, text, numeric, text, double precision, double precision)
  from public;
grant execute on function public.place_order(jsonb, text, text, numeric, text, double precision, double precision)
  to authenticated;

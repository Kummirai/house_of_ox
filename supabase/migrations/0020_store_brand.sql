-- House of Ox — the storefront name is one string, not four
-- 0012 wrote the name into the row and the column default with odd casing, and place_order
-- still shouted a brand nobody chose. The row is what every app reads (customer, driver and
-- admin all take brandName() from it), so this corrects the row, the default a future re-seed
-- would use, and the one server-side message a customer can see while the kitchen is shut.
--
-- The closed message takes v_store.name, which is already loaded two lines above, so renaming
-- the kitchen in the admin app moves this sentence with it instead of leaving a stale brand on
-- a rejection the customer reads before they ever reach a screen.

update public.store
  set name = 'House of Ox',
      updated_at = now()
  where id = 1;

alter table public.store alter column name set default 'House of Ox';

-- ------------------------------------------------------------ place_order

-- Current body as of 0018_daily_ticket.sql (which superseded 0013, which superseded 0005),
-- changed only in the closed-kitchen raise. Security invoker, so the RLS policies in 0001 still
-- decide what the insert may do, and the grants below are the ones 0005 established.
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
    raise exception '%s is closed right now', v_store.name;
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

-- ------------------------------------------------------------ the name on outgoing mail
-- 0015 wrote this default and the config row inherited it, so a kitchen email signed itself with
-- the odd casing even though the storefront row says otherwise. Left alone if an operator has
-- since typed their own sender name.
update public.notify_config
  set sender_name = 'House of Ox'
  where id = 1 and sender_name = 'House Of Ox';

alter table public.notify_config alter column sender_name set default 'House of Ox';

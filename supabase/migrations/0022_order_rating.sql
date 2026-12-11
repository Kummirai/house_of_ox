-- Kapuka Food — post-delivery order rating (Supabase / Postgres)
-- 0004 put a display rating on each dish and said it should one day be derived from real
-- orders. Nothing could derive it, because no app ever asked for one: the customer's part
-- of a delivery ended at the door. This adds that missing answer — one score per finished
-- order — and keeps it on the order rather than in a separate table, because the shape is
-- one-to-one: an order is rated once, by the customer it was delivered to, about that
-- delivery. A reviews table would only add a join and a second place for ownership to
-- drift out of step with the order row that already carries customer_id and delivered_at.
--
-- Still not derived: menu_items.rating. A score for a delivery says nothing about which
-- dish earned it, so rolling these numbers into per-dish stars would attribute a late
-- rider to the wings. Item reviews need per-line ratings, which is a different question
-- for a later migration.
--
-- 0001 gives a customer token no UPDATE on public.orders, so the write runs as definer,
-- exactly as customer_cancel_order does (0011). That makes the ownership check below the
-- only thing between a caller and somebody else's order. Reads need nothing new: the
-- customer already selects their own rows and admin already selects all of them, so both
-- see the new columns as soon as they exist.

-- ------------------------------------------------------------------ 1. columns

-- Smallint because the range is fixed and small: five stars, no scale to drift.
alter table public.orders
  add column if not exists rating smallint
    check (rating >= 1 and rating <= 5);

-- Optional words. Checked for length rather than left open so one customer cannot store a
-- novel that the operator screens then have to truncate on their side.
alter table public.orders
  add column if not exists rating_note text
    check (rating_note is null or (btrim(rating_note) <> '' and char_length(rating_note) <= 500));

-- When the answer arrived. Distinct from delivered_at: the modal offers the rating while
-- the drop-off is recent, and this is the stamp that says whether it was taken up.
alter table public.orders
  add column if not exists rated_at timestamptz;

-- ------------------------------------------------------------- 2. the customer's write

create or replace function public.customer_rate_order(
  p_order_id uuid,
  p_rating   int,
  p_note     text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders;
  v_note  text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if auth.uid() is null then
    raise exception 'sign in first';
  end if;

  -- Locked so a double tap cannot stamp rated_at twice or interleave two notes.
  select * into v_order
    from public.orders
   where id = p_order_id
     for update;

  if not found then
    raise exception 'order not found';
  end if;

  if v_order.customer_id is distinct from auth.uid() then
    raise exception 'that is not your order';
  end if;

  -- The only moment a delivery can be judged is after it happened. A cancelled order has
  -- nothing to rate, and a live one is not finished.
  if v_order.status <> 'delivered' then
    raise exception 'this order is not delivered yet';
  end if;

  -- Raised here rather than left to the column check so the app gets this sentence rather
  -- than a constraint name.
  if p_rating is null or p_rating not between 1 and 5 then
    raise exception 'choose a rating between 1 and 5';
  end if;

  update public.orders
     set rating     = p_rating,
         rating_note = v_note,
         -- First answer wins the timestamp: editing stars later should not pretend the
         -- order was only rated now.
         rated_at   = coalesce(rated_at, now())
   where id = v_order.id;

  return jsonb_build_object(
    'order_id', v_order.id,
    'rating', p_rating,
    'changed', v_order.rating is distinct from p_rating
  );
end;
$$;

revoke all on function public.customer_rate_order(uuid, int, text) from public;
grant execute on function public.customer_rate_order(uuid, int, text) to authenticated;

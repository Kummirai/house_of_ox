-- Kapuka Food — customer cancellation
-- 0009 closes by saying cancellation belongs to an operator, and for anything the
-- customer has already paid for that stays true: admin_set_payment_status owns the
-- refund. What this adds is the narrower window where cancelling costs the kitchen
-- nothing — no money has landed and cooking has not started.
--
-- 0001 deliberately gives a customer token no UPDATE on public.orders, so the write
-- runs as definer. That makes the ownership check below the only thing standing
-- between a caller and somebody else's order, so it cannot be dropped with the
-- policy argument. Status and cancelled_at are the only columns touched: pricing,
-- payment_status and the rider stamps stay exactly as they were, which is what keeps
-- the 0009 aggregates and the customer's receipt agreeing.

create or replace function public.customer_cancel_order(
  p_order_id uuid,
  p_reason   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders;
begin
  if auth.uid() is null then
    raise exception 'sign in first';
  end if;

  -- Locked so a double tap cannot produce two cancellations or two events.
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

  if v_order.status = 'cancelled' then
    return jsonb_build_object('order_id', v_order.id, 'status', 'cancelled', 'changed', false);
  end if;

  if v_order.status = 'delivered' then
    raise exception 'this order is already delivered';
  end if;

  -- Paid in either sense: the status enum records the kitchen taking the money and
  -- payment_status records it on the payment row. Either way an operator refunds it.
  if v_order.payment_status = 'paid' or v_order.status = 'paid' then
    raise exception 'this order is already paid — ask the kitchen to cancel it';
  end if;

  if v_order.status not in ('placed', 'confirmed') then
    raise exception 'the kitchen is already working on this order — call them to stop it';
  end if;

  update public.orders
     set status = 'cancelled',
         cancelled_at = coalesce(cancelled_at, now())
   where id = v_order.id;

  insert into public.order_events (order_id, actor_id, from_status, to_status, note)
  values (v_order.id, auth.uid(), v_order.status, 'cancelled',
          coalesce(nullif(btrim(p_reason), ''), 'cancelled by customer'));

  return jsonb_build_object(
    'order_id', v_order.id,
    'status', 'cancelled',
    'changed', true
  );
end;
$$;

revoke all on function public.customer_cancel_order(uuid, text) from public;
grant execute on function public.customer_cancel_order(uuid, text) to authenticated;

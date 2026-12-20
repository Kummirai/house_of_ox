-- Kapuka Food — self-serve account deletion (Supabase / Postgres)
--
-- POPIA gives a customer a right to erasure, and an app that only offers sign-out has
-- no way to honour it. Nothing could delete an account before this file: orders held
-- `not null ... on delete restrict` against profiles, so removing the auth user cascaded
-- to the profile row and then aborted on that restriction.
--
-- The kitchen still needs the transaction. The amount, the ticket, the payment reference
-- and the timestamps are what tax and reconciliation read, so order rows survive and only
-- what identifies the person is stripped from them. Every other child of profiles — drivers,
-- order_messages, device_tokens — already declared `on delete cascade`, so those go on their own.

-- ---------------------------------------------------------------- 1. orders outlive the account

-- The `set null` action below requires a nullable column; customer_id was born `not null`.
alter table if exists public.orders alter column customer_id drop not null;

-- The constraint was written inline on the column, so its name is Postgres' default rather
-- than something this repo chose. Look it up instead of hard-coding it: a rename in the
-- dashboard would otherwise abort the script, and a plain `drop constraint if exists` with
-- the wrong name silently leaves the restricting key in place.
do $$
declare
  v_con text;
begin
  select con.conname
    into v_con
    from pg_constraint con
    join pg_attribute att
      on att.attrelid = con.conrelid and att.attnum = con.conkey[1]
   where con.conrelid = 'public.orders'::regclass
     and con.contype = 'f'
     and con.confrelid = 'public.profiles'::regclass
     and att.attname = 'customer_id'
   limit 1;

  if v_con is not null then
    execute format('alter table public.orders drop constraint %I', v_con);
  end if;
end
$$;

-- Safe to re-run: the block above removed whatever key existed, including the one just added.
alter table public.orders
  add constraint orders_customer_id_fkey
  foreign key (customer_id) references public.profiles (id)
  on delete set null;

-- ---------------------------------------------------------------------- 2. the deletion

-- Definer because a customer holds no delete privilege anywhere in this schema, and the
-- flow has to reach auth.users, which is outside RLS entirely.
create or replace function public.delete_account()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  uuid := auth.uid();
  v_role text;
begin
  if v_uid is null then
    raise exception 'sign in before deleting the account' using errcode = '42501';
  end if;

  -- Scoped to customers deliberately. A rider or admin account owns live jobs and staff
  -- records that this function knows nothing about; those get closed out by hand.
  select role into v_role from public.profiles where id = v_uid;
  if v_role is distinct from 'customer' then
    raise exception 'this app only deletes a customer account';
  end if;

  -- Redact in place, while the link still exists to find the rows by. `rating` is kept:
  -- a bare star score with no author and no note is not personal information, and
  -- dropping it would silently move the menu averages the kitchen shows its staff.
  update public.orders
     set delivery_address = '[removed on account deletion]',
         delivery_lat     = null,
         delivery_lng     = null,
         notes            = null,
         rating_note      = null
   where customer_id = v_uid;

  -- The avatar lives in Storage, outside this schema. Guarded on its own because a bucket
  -- that was never created, or a role that cannot touch the storage catalog, must not be
  -- the reason a person cannot delete their account.
  begin
    delete from storage.objects
     where bucket_id = 'avatars'
       and name like v_uid::text || '/%';
  exception when others then
    raise warning 'avatar objects for % left behind: %', v_uid, sqlerrm;
  end;

  -- Cascades to profiles, and through profiles to drivers, order_messages and device_tokens.
  -- The orders rows keep their money and lose their owner to the `set null` above.
  delete from auth.users where id = v_uid;
end
$$;

revoke all on function public.delete_account() from public;
grant execute on function public.delete_account() to authenticated;

comment on function public.delete_account() is
  'Erases the signed-in customer: strips identifying text from their orders, removes the avatar, then deletes the auth user. Order totals, tickets and payment references are kept as the kitchen records.';

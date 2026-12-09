-- Remove the throwaway accounts created while testing auth, RLS and checkout.
-- Safe to run repeatedly. Real customer accounts are untouched because the
-- filter only matches the probe address.
begin;

create temp table probe_ids on commit drop as
  select id
  from auth.users
  where email ilike 'rls-probe-%@kapukafood.test';

-- orders.customer_id is ON DELETE RESTRICT, so orders must go before the profile.
-- order_items and order_events cascade from orders.
delete from public.orders  where customer_id in (select id from probe_ids);
delete from public.drivers  where id in (select id from probe_ids);
delete from public.profiles where id in (select id from probe_ids);
delete from auth.users      where id in (select id from probe_ids);

select 'probe accounts removed' as step, count(*) as rows from probe_ids;

commit;

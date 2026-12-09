-- Kapuka Food — privileges for the API roles
-- This project does not auto-grant table privileges to anon/authenticated, so the
-- RLS policies in 0001 are never reached until the roles hold the base privileges.
-- RLS stays the authorisation layer: these grants only open the commands that the
-- matching policies in 0001 already describe.

grant usage on schema public to anon, authenticated, service_role;

-- Storefront: anyone browsing the app, signed in or not.
grant select on public.store, public.categories, public.menu_items to anon, authenticated;

-- "own orders visible", "read own or admin profile", "events follow order"
grant select on public.profiles, public.drivers, public.orders,
                public.order_items, public.order_events to authenticated;

-- "customer places order", "add lines to own order", "append order events"
grant insert on public.orders, public.order_items, public.order_events to authenticated;

-- "update own profile", "driver updates own presence", "driver updates assigned order"
grant update on public.orders, public.profiles, public.drivers to authenticated;

-- "admin manages menu" / "admin manages categories" / "admin manages profiles"
-- are FOR ALL policies, so an admin token needs the write commands too. RLS rejects
-- the same commands for every non-admin.
grant insert, update, delete on public.categories, public.menu_items to authenticated;
grant insert, delete on public.profiles, public.drivers to authenticated;
grant insert, delete on public.order_items, public.order_events to authenticated;
grant update on public.store to authenticated;

-- order_events.id is a GENERATED ALWAYS AS IDENTITY column.
grant usage, select on all sequences in schema public to authenticated, service_role;

-- Policies and row triggers run these as the querying role.
grant execute on function public.app_role() to anon, authenticated, service_role;
grant execute on function public.handle_new_user() to anon, authenticated, service_role;
grant execute on function public.guard_profile_role_change() to authenticated, service_role;
grant execute on function public.guard_driver_order_update() to authenticated, service_role;

-- Server-side code with the service key (Edge Functions, future Stripe webhook).
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;

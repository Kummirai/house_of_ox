-- Kapuka Food — single-kitchen schema (Supabase / Postgres)
-- Replaces: MongoDB collections categories, menu_items, orders, riders, user, restaurants
-- No restaurants table by design: Kapuka owns one kitchen and all three apps.

create type public.order_status as enum (
  'placed',
  'paid',
  'confirmed',
  'preparing',
  'ready',
  'assigned',
  'pickup',
  'enroute',
  'delivered',
  'cancelled'
);

-- ---------------------------------------------------------------- accounts

create table public.profiles (
  id         uuid primary key references auth.users (id) on delete cascade,
  role       text not null default 'customer' check (role in ('customer', 'driver', 'admin')),
  full_name  text,
  email      text,
  phone      text,
  avatar_url text,
  created_at timestamptz not null default now()
);

create table public.drivers (
  id                  uuid primary key references public.profiles (id) on delete cascade,
  vehicle             text,
  is_online           boolean not null default false,
  current_lat         double precision,
  current_lng         double precision,
  location_updated_at timestamptz
);

-- ------------------------------------------------------------ storefront

create table public.store (
  id            int primary key default 1 check (id = 1),
  name          text not null default 'Kapuka Food',
  phone         text,
  logo_url      text,
  pickup_address text not null default '',
  pickup_lat    double precision,
  pickup_lng    double precision,
  delivery_fee  numeric(10, 2) not null default 0,
  min_order     numeric(10, 2) not null default 0,
  is_open       boolean not null default true,
  opening_hours jsonb not null default '{}'::jsonb,
  updated_at    timestamptz not null default now()
);

insert into public.store (id, name) values (1, 'Kapuka Food');

create table public.categories (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  icon       text not null default 'restaurant-outline',
  sort_order int not null default 0,
  is_active  boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.menu_items (
  id           uuid primary key default gen_random_uuid(),
  category_id  uuid not null references public.categories (id) on delete restrict,
  name         text not null,
  description  text,
  price        numeric(10, 2) not null check (price >= 0),
  image_url    text,
  is_available boolean not null default true,
  is_featured  boolean not null default false,
  sort_order   int not null default 0,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

-- ---------------------------------------------------------------- orders

create table public.orders (
  id               uuid primary key default gen_random_uuid(),
  customer_id      uuid not null references public.profiles (id) on delete restrict,
  driver_id        uuid references public.profiles (id) on delete set null,
  status           public.order_status not null default 'placed',
  payment_method   text not null default 'cash' check (payment_method in ('card', 'cash')),
  payment_status   text not null default 'pending' check (payment_status in ('pending', 'paid', 'refunded', 'failed')),
  subtotal         numeric(10, 2) not null default 0 check (subtotal >= 0),
  delivery_fee     numeric(10, 2) not null default 0,
  tip              numeric(10, 2) not null default 0 check (tip >= 0),
  discount         numeric(10, 2) not null default 0 check (discount >= 0),
  total            numeric(10, 2) not null check (total >= 0),
  notes            text,
  delivery_address text not null,
  delivery_lat     double precision,
  delivery_lng     double precision,
  eta_minutes      int,
  assigned_at      timestamptz,
  picked_up_at     timestamptz,
  delivered_at     timestamptz,
  cancelled_at     timestamptz,
  placed_at        timestamptz not null default now()
);

create table public.order_items (
  id           uuid primary key default gen_random_uuid(),
  order_id     uuid not null references public.orders (id) on delete cascade,
  menu_item_id uuid references public.menu_items (id) on delete set null,
  name         text not null,
  unit_price   numeric(10, 2) not null,
  quantity     int not null check (quantity > 0),
  image_url    text
);

create table public.order_events (
  id          bigint generated always as identity primary key,
  order_id    uuid not null references public.orders (id) on delete cascade,
  actor_id    uuid references public.profiles (id) on delete set null,
  from_status public.order_status,
  to_status   public.order_status not null,
  note        text,
  created_at  timestamptz not null default now()
);

create index orders_customer_idx    on public.orders (customer_id, placed_at desc);
create index orders_driver_idx      on public.orders (driver_id);
create index orders_status_idx      on public.orders (status);
create index menu_items_category_idx on public.menu_items (category_id, sort_order);
create index order_items_order_idx  on public.order_items (order_id);
create index order_events_order_idx on public.order_events (order_id, created_at);

-- ------------------------------------------------------------- helpers

create or replace function public.app_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select role from public.profiles where id = auth.uid();
$$;

-- Self-registration is always a customer. Driver and admin roles are granted
-- by an existing admin, never chosen by the person signing up.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, role, full_name, email, phone)
  values (
    new.id,
    'customer',
    coalesce(new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'name'),
    new.email,
    new.raw_user_meta_data ->> 'phone'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.guard_profile_role_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.role is distinct from old.role and public.app_role() <> 'admin' then
    raise exception 'only an admin can change account roles';
  end if;
  return new;
end;
$$;

create trigger profiles_role_guard
  before update on public.profiles
  for each row execute function public.guard_profile_role_change();

-- A driver may move an order along, but never rewrite its money or ownership.
create or replace function public.guard_driver_order_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.app_role() = 'driver' then
    if new.customer_id is distinct from old.customer_id
       or new.subtotal is distinct from old.subtotal
       or new.delivery_fee is distinct from old.delivery_fee
       or new.tip is distinct from old.tip
       or new.discount is distinct from old.discount
       or new.total is distinct from old.total
       or new.payment_method is distinct from old.payment_method
       or new.payment_status is distinct from old.payment_status
       or new.delivery_address is distinct from old.delivery_address then
      raise exception 'drivers cannot change order pricing or delivery details';
    end if;
  end if;
  return new;
end;
$$;

create trigger orders_driver_guard
  before update on public.orders
  for each row execute function public.guard_driver_order_update();

-- ----------------------------------------------------------------- rls

alter table public.profiles     enable row level security;
alter table public.drivers      enable row level security;
alter table public.store        enable row level security;
alter table public.categories   enable row level security;
alter table public.menu_items   enable row level security;
alter table public.orders       enable row level security;
alter table public.order_items  enable row level security;
alter table public.order_events enable row level security;

create policy "read own or admin profile" on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.app_role() = 'admin');

create policy "update own profile" on public.profiles
  for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

create policy "admin manages profiles" on public.profiles
  for all to authenticated
  using (public.app_role() = 'admin') with check (public.app_role() = 'admin');

create policy "read own or admin driver" on public.drivers
  for select to authenticated
  using (
    id = auth.uid()
    or public.app_role() = 'admin'
    or exists (
      select 1 from public.orders o
      where o.driver_id = drivers.id and o.customer_id = auth.uid()
    )
  );

create policy "driver updates own presence" on public.drivers
  for update to authenticated
  using (id = auth.uid() or public.app_role() = 'admin')
  with check (id = auth.uid() or public.app_role() = 'admin');

create policy "admin manages drivers" on public.drivers
  for insert to authenticated
  with check (public.app_role() = 'admin');

create policy "store is public" on public.store
  for select to public
  using (true);

create policy "admin edits store" on public.store
  for update to authenticated
  using (public.app_role() = 'admin') with check (public.app_role() = 'admin');

create policy "menu is public" on public.categories
  for select to public
  using (true);

create policy "menu items are public" on public.menu_items
  for select to public
  using (true);

create policy "admin manages menu" on public.menu_items
  for all to authenticated
  using (public.app_role() = 'admin') with check (public.app_role() = 'admin');

create policy "admin manages categories" on public.categories
  for all to authenticated
  using (public.app_role() = 'admin') with check (public.app_role() = 'admin');

create policy "own orders visible" on public.orders
  for select to authenticated
  using (
    customer_id = auth.uid()
    or driver_id = auth.uid()
    or public.app_role() = 'admin'
  );

create policy "customer places order" on public.orders
  for insert to authenticated
  with check (customer_id = auth.uid() and public.app_role() = 'customer');

create policy "driver updates assigned order" on public.orders
  for update to authenticated
  using (driver_id = auth.uid() or public.app_role() = 'admin')
  with check (driver_id = auth.uid() or public.app_role() = 'admin');

create policy "admin deletes orders" on public.orders
  for delete to authenticated
  using (public.app_role() = 'admin');

create policy "order lines follow order" on public.order_items
  for select to authenticated
  using (
    exists (
      select 1 from public.orders o
      where o.id = order_items.order_id
        and (o.customer_id = auth.uid() or o.driver_id = auth.uid() or public.app_role() = 'admin')
    )
  );

create policy "add lines to own order" on public.order_items
  for insert to authenticated
  with check (
    exists (
      select 1 from public.orders o
      where o.id = order_items.order_id and o.customer_id = auth.uid()
    )
  );

create policy "events follow order" on public.order_events
  for select to authenticated
  using (
    exists (
      select 1 from public.orders o
      where o.id = order_events.order_id
        and (o.customer_id = auth.uid() or o.driver_id = auth.uid() or public.app_role() = 'admin')
    )
  );

create policy "append order events" on public.order_events
  for insert to authenticated
  with check (
    actor_id = auth.uid()
    and exists (
      select 1 from public.orders o
      where o.id = order_events.order_id
        and (o.customer_id = auth.uid() or o.driver_id = auth.uid() or public.app_role() = 'admin')
    )
  );

-- ------------------------------------------------------------- realtime

alter publication supabase_realtime add table public.orders, public.drivers, public.menu_items;

-- Kapuka Food — push notification devices (Supabase / Postgres)
-- The three apps have no way to receive an operating-system notification today:
-- expo-notifications is declared but never registered anywhere, and there is no
-- place to store a token. This migration adds that store plus the two RPCs the
-- clients call. Delivery itself happens in supabase/functions/notify.
--
-- A token is only useful together with the account that owns it, so the row is
-- keyed on the Expo push token and re-pointed at whoever is signed in on that
-- phone. Nothing here depends on Firebase or APNs credentials; those belong to
-- the EAS project, not the database.

-- ------------------------------------------------------------------ 1. table

create table if not exists public.device_tokens (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles (id) on delete cascade,
  token      text not null unique,
  platform   text not null check (platform in ('ios', 'android')),
  -- Which app the token came from. The rider app and the storefront must not
  -- receive each other's notifications even when one person has both installed.
  app        text not null check (app in ('customer', 'driver', 'admin')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- The notify function selects "every driver token for these accounts".
create index if not exists device_tokens_app_user_idx
  on public.device_tokens (app, user_id);

-- ----------------------------------------------------------------- 2. rls

alter table public.device_tokens enable row level security;

-- Owners may see and maintain their own devices; nobody else's. service_role
-- (the Edge Function) bypasses RLS and needs no policy to read recipients.
drop policy if exists "owner reads own devices" on public.device_tokens;
create policy "owner reads own devices" on public.device_tokens
  for select to authenticated
  using (user_id = auth.uid());

drop policy if exists "owner adds own device" on public.device_tokens;
create policy "owner adds own device" on public.device_tokens
  for insert to authenticated
  with check (user_id = auth.uid());

drop policy if exists "owner refreshes own device" on public.device_tokens;
create policy "owner refreshes own device" on public.device_tokens
  for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "owner removes own device" on public.device_tokens;
create policy "owner removes own device" on public.device_tokens
  for delete to authenticated
  using (user_id = auth.uid());

-- --------------------------------------------------------------- 3. rpcs

-- Registration is an RPC rather than a table insert because a token that a
-- different account registered first has to be moved, not merged: RLS blocks an
-- UPDATE across accounts, which would otherwise make a shared phone permanently
-- stuck on whoever signed in first. The function writes only auth.uid() as the
-- owner, so re-pointing can never reach another account's rows.
create or replace function public.register_device_token(
  p_token    text,
  p_platform text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_app text;
begin
  if v_uid is null then
    raise exception 'sign in before registering a device' using errcode = '42501';
  end if;

  -- The app label follows the account role, so a customer token can never be
  -- planted on the rider broadcast by passing a different string.
  select role into v_app from public.profiles where id = v_uid;
  if v_app is null or v_app not in ('customer', 'driver', 'admin') then
    raise exception 'this account has no app role';
  end if;

  if p_token is null or length(btrim(p_token)) < 20 then
    raise exception 'that is not a push token';
  end if;

  if p_platform not in ('ios', 'android') then
    raise exception 'unknown platform %', p_platform;
  end if;

  delete from public.device_tokens where token = btrim(p_token);

  insert into public.device_tokens (user_id, token, platform, app)
  values (v_uid, btrim(p_token), p_platform, v_app);

  -- A phone that gets wiped, restored or reinstalled issues a new token; without
  -- this the table grows one row per app launch forever. Anything a sender tries
  -- on a stale token is pruned by the notify function anyway.
  delete from public.device_tokens
   where user_id = v_uid
     and token <> btrim(p_token)
     and updated_at < now() - interval '30 days';

  return jsonb_build_object('registered', true, 'app', v_app);
end;
$$;

revoke all on function public.register_device_token(text, text) from public;
grant execute on function public.register_device_token(text, text) to authenticated;

-- Called on sign-out: the next person to use this device must not inherit the
-- notifications of the last one.
create or replace function public.unregister_device_token(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or p_token is null then
    return jsonb_build_object('removed', 0);
  end if;

  delete from public.device_tokens
   where token = btrim(p_token)
     and user_id = auth.uid();

  return jsonb_build_object('removed', found);
end;
$$;

revoke all on function public.unregister_device_token(text) from public;
grant execute on function public.unregister_device_token(text) to authenticated;

-- ------------------------------------------------------------- 4. grants
-- 0002 grants privileges on the objects that existed when it ran, so a table
-- added later needs its own.

grant usage on schema public to anon, authenticated, service_role;
grant select, insert, update, delete on public.device_tokens to authenticated;
grant all on public.device_tokens to service_role;
grant execute on function public.app_role() to authenticated, service_role;

-- Kapuka Food — several photos per dish, and the words the kitchen uses to sell them
--
-- menu_items carries one image_url, and the admin screen only had a URL box for it, so a dish
-- could not show a close-up beside the plate. This adds an ordered gallery and a short list of
-- tags, and opens a bucket for the photos themselves instead of asking the kitchen to host them.
--
-- Order is the whole contract: images[1] is the photo the cards already render, so image_url
-- stays the main image and the admin app keeps it equal to the head of the gallery. Existing
-- rows are untouched until a dish is edited again, and the backfill below means a URL pasted
-- before this migration becomes the first gallery entry rather than an orphan.

alter table public.menu_items
  add column if not exists images text[] not null default '{}',
  add column if not exists tags text[] not null default '{}';

-- The admin form stops adding at these counts, and the database says so too, so a hand-written row
-- cannot grow a gallery the customer app has no room to page through. Only the counts are checked:
-- Postgres refuses any subquery inside a check constraint (0A000), and a subquery is the only way to
-- look at what is inside an array. Word shape — trimmed, 24 characters, no duplicates — is held to in
-- normalizeTags in admin/src/services/menu.ts. Enforcing it in the database would mean the element
-- type being a domain over text rather than text[].
alter table public.menu_items
  drop constraint if exists menu_items_gallery_size;
alter table public.menu_items
  add constraint menu_items_gallery_size
  check (coalesce(array_length(images, 1), 0) <= 8);

alter table public.menu_items
  drop constraint if exists menu_items_tag_shape;
alter table public.menu_items
  drop constraint if exists menu_items_tag_count;
alter table public.menu_items
  add constraint menu_items_tag_count
  check (coalesce(array_length(tags, 1), 0) <= 6);

-- Only an address the customer app can load belongs in the gallery. The bundled category art
-- lives in the binary, and getMenuImage still supplies it when a row has no photos.
update public.menu_items
  set images = array[image_url]
where images = '{}'
  and image_url is not null
  and image_url ~* '^https?://';

-- A future "browse by tag" query filters inside the array rather than scanning the catalogue.
create index if not exists menu_items_tags_idx
  on public.menu_items using gin (tags);

-- ---------------------------------------------------------------- object storage
--
-- The bucket is public because the photos are: menu_items rows are readable without a session,
-- and a signed URL would have to be refreshed every time a dish is rendered. Writes belong to
-- the admin role only, so a customer token cannot plant an image on someone else's menu. Paths
-- are flat (menu-images/<dish id or random name>.jpg) because nothing walks the folder.

insert into storage.buckets (id, name, public)
values ('menu-images', 'menu-images', true)
on conflict (id) do nothing;

-- Same reason 0010 lists these: this project auto-grants nothing, so a policy without the
-- matching command is refused before the policy is ever consulted.
grant usage on schema storage to authenticated;
grant select on storage.objects to anon, authenticated;
grant insert, update, delete on storage.objects to authenticated;

-- Each policy is dropped before it is created, so re-running this file after a partial failure
-- lands on the same result instead of erroring on a name that already exists.
drop policy if exists "menu photos are public" on storage.objects;
create policy "menu photos are public" on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'menu-images');

drop policy if exists "admins add menu photos" on storage.objects;
create policy "admins add menu photos" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'menu-images'
    and public.app_role() = 'admin'
  );

drop policy if exists "admins replace menu photos" on storage.objects;
create policy "admins replace menu photos" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'menu-images'
    and public.app_role() = 'admin'
  )
  with check (
    bucket_id = 'menu-images'
    and public.app_role() = 'admin'
  );

drop policy if exists "admins remove menu photos" on storage.objects;
create policy "admins remove menu photos" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'menu-images'
    and public.app_role() = 'admin'
  );

-- menu_items already sits in the supabase_realtime publication (0001), so the two new columns
-- travel with the events the admin app may listen for. No policy changes: the admin "menu
-- manages menu_items" policy is table-wide and covers every column, new ones included.

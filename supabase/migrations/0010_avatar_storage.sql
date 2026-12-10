-- Kapuka Food — profile pictures
-- The customer app's profile card has always rendered a generic person glyph
-- because there was nowhere to put a photo. profiles.avatar_url (0001) has been
-- sitting unused since. This opens an avatars bucket so the app can store a
-- picture there and keep only the public URL on the profile row.
--
-- One object per account at a fixed path, so a replacement is an overwrite
-- instead of an orphan the app has no way to clean up:
--
--   avatars/<user id>.jpg
--
-- The folder is the owner, which is what the write policies below check.

insert into storage.buckets (id, name, public)
values ('avatars', 'avatars', true)
on conflict (id) do nothing;

-- Storage objects is an RLS-backed table like the rest of the schema, and this
-- project grants nothing automatically, so the commands have to be listed
-- alongside the policies that describe them.
grant usage on schema storage to authenticated;
grant select on storage.objects to anon, authenticated;
grant insert, update, delete on storage.objects to authenticated;

-- Public URLs are how the app renders the picture, so reads need no session.
create policy "avatars are public" on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'avatars');

-- An account writes inside its own folder only, and to nobody else's bucket.
create policy "upload own avatar" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "replace own avatar" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "delete own avatar" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- Applying this does not move any existing file: nobody has uploaded one yet,
-- because the app could not.

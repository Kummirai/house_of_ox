-- House Of Ox — the storefront name
-- Every app reads the single store row, so the rename lives here rather than in each client's
-- fallback text. 0001 is already applied, so its seed and column default are corrected instead
-- of edited: the default is what a future re-seed would insert.

update public.store
  set name = 'House Of Ox',
      updated_at = now()
  where id = 1;

alter table public.store alter column name set default 'House Of Ox';

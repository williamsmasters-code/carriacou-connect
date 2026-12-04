-- =====================================================================================================
-- Carriacou Connect v1.31 - L4: nobody can LIST the files in the public product-images bucket.
--   Migration name: security_l4_v1_31.   Apply order: security_v1_31, then security_lows_v1_31, then this file.
--
--   Why: the policy "product-images public read" (select, role public, bucket_id = 'product-images') let anyone ask the
--   Storage API for a LIST of every file (names include the uploader's account id). It is not needed to show a picture:
--   the bucket is public, so  .../storage/v1/object/public/product-images/<path>  is served by Storage without any
--   row-level-security check. Pictures, logos and product photos keep showing for everyone.
--
--   What this file does:
--   * drops "product-images public read" and any other SELECT / ALL policy that names product-images (except ours below)
--   * adds "product-images owner select" (signed-in only): a person can see (list / read the row of) objects
--       - in their own folder  <their uid>/...           (replace a photo, remove an old photo, applicant logo)
--       - in the folder of the shop owner whose shop they have products_edit on (owner + team: upload, replace, clean up)
--       - anyone who is a platform admin
--     Postgres needs row visibility for  update / delete / insert ... returning  (that is how Storage replaces and removes
--     files), so the SELECT rule covers exactly the people the write rules in security_v1_31 allow.
--   * other buckets are not touched.
--   Re-run this file after storage.sql, photos.sql or anything else that re-creates the public read policy
--   (storage.sql no longer does). Idempotent.
-- =====================================================================================================
do $$
declare r record;
begin
  if to_regclass('storage.objects') is null then
    raise notice 'storage.objects not found: skipping (run storage.sql first, then this file again)';
    return;
  end if;
  for r in select policyname from pg_policies
            where schemaname = 'storage' and tablename = 'objects' and cmd in ('SELECT', 'ALL')
              and policyname <> 'product-images owner select'
              and (coalesce(qual, '') like '%product-images%' or policyname = 'product-images public read')
  loop
    execute format('drop policy %I on storage.objects', r.policyname);
  end loop;
  execute 'drop policy if exists "product-images owner select" on storage.objects';
  execute $p$create policy "product-images owner select" on storage.objects for select to authenticated
    using (bucket_id = 'product-images' and (
      (storage.foldername(objects.name))[1] = auth.uid()::text
      or public.is_admin()
      or exists (select 1 from public.vendors v where v.owner_id::text = (storage.foldername(objects.name))[1] and public.vendor_perm(v.id, 'products_edit'))))$p$;
end $$;

notify pgrst, 'reload schema';

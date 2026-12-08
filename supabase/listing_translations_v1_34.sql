-- v1.34 Customer languages: translations of vendor-written listing text (product names and descriptions, shop descriptions,
-- storefront pickup notes, option group and option names) for the customer side. Additive and safe to re-run.
-- Run LAST, after order_throttle_split_v1_33.sql (uses public._api_role from that file).
-- Languages: es, fr, pt (Brazil), de, it. English is the source and the fallback; nothing is stored for English.
-- Each row keeps md5 of the English text it was made from. When the vendor edits the English, the row is "stale" and is not
-- served (the customer sees the English) until the nightly job refreshes it. No data is seeded by this file.

create table if not exists public.listing_translations (
  kind        text not null check (kind in ('product','vendor','storefront','option_group','option_item')),
  source_id   uuid not null,
  field       text not null check (field in ('name','description','pickup_note')),
  lang        text not null check (lang in ('es','fr','pt','de','it')),
  text        text not null check (char_length(text) between 1 and 4000),
  source_hash text not null check (source_hash ~ '^[0-9a-f]{32}$'),
  translated_by text not null default 'machine' check (translated_by in ('machine','human')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  primary key (kind, source_id, field, lang),
  constraint listing_translations_field_ck check (
    (kind = 'product' and field in ('name','description')) or
    (kind = 'vendor' and field = 'description') or
    (kind = 'storefront' and field = 'pickup_note') or
    (kind in ('option_group','option_item') and field = 'name'))
);
create index if not exists listing_translations_lang_idx on public.listing_translations(lang, kind);

-- English source text for one item/field, only when the item is publicly visible (else null).
create or replace function public._lt_source(p_kind text, p_id uuid, p_field text) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when p_kind = 'product' then (select case p_field when 'name' then p.name when 'description' then nullif(p.description,'') end
                                  from products p join vendors v on v.id = p.vendor_id
                                  where p.id = p_id and p.active and v.status = 'approved')
    when p_kind = 'vendor' and p_field = 'description' then (select nullif(v.description,'') from vendors v where v.id = p_id and v.status = 'approved')
    when p_kind = 'storefront' and p_field = 'pickup_note' then (select nullif(s.pickup_note,'') from storefronts s join vendors v on v.id = s.vendor_id
                                  where s.id = p_id and s.status = 'live' and v.status = 'approved')
    when p_kind = 'option_group' and p_field = 'name' then (select g.name from option_groups g join vendors v on v.id = g.vendor_id
                                  where g.id = p_id and g.active and v.status = 'approved')
    when p_kind = 'option_item' and p_field = 'name' then (select i.name from option_items i join vendors v on v.id = i.vendor_id
                                  where i.id = p_id and i.active and v.status = 'approved')
  end
$$;
revoke all on function public._lt_source(text, uuid, text) from public, anon, authenticated;

create or replace function public._lt_hash(p_text text) returns text
language sql immutable set search_path = public, pg_temp as $$ select md5(coalesce(p_text, '')) $$;

-- Admin, service role, or a database session with no API user (SQL editor / pg_cron). Never anon or a signed-in customer/vendor.
create or replace function public._lt_trusted() returns boolean
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r text := public._api_role();
begin
  if r = 'service_role' then return true; end if;
  if auth.uid() is not null and public.is_admin() then return true; end if;
  return auth.uid() is null and r is null;
end $$;
revoke all on function public._lt_trusted() from public, anon, authenticated;

alter table public.listing_translations enable row level security;
drop policy if exists listing_translations_public_read on public.listing_translations;
create policy listing_translations_public_read on public.listing_translations for select to anon, authenticated
  using (public._lt_source(kind, source_id, field) is not null);
revoke all on public.listing_translations from anon, authenticated;
grant select on public.listing_translations to anon, authenticated;
grant execute on function public._lt_source(text, uuid, text) to anon, authenticated; -- needed by the RLS policy; returns only public text

-- Customer pages: translations for the visible items. p_items = [{"kind":"product","id":"<uuid>"}, ...] (max 300).
-- Returns [{kind,id,field,text}] only for fresh rows (English unchanged). Missing or stale = not returned = English shown.
create or replace function public.listing_translations_get(p_lang text, p_items jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare res jsonb;
begin
  if p_lang is null or p_lang not in ('es','fr','pt','de','it') then return '[]'::jsonb; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then return '[]'::jsonb; end if;
  if jsonb_array_length(p_items) > 300 then raise exception 'Too many items (300 at most)'; end if;
  with req as (
    select distinct x->>'kind' as kind, (x->>'id')::uuid as id
    from jsonb_array_elements(p_items) x
    where x->>'kind' in ('product','vendor','storefront','option_group','option_item')
      and (x->>'id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  )
  select coalesce(jsonb_agg(jsonb_build_object('kind', t.kind, 'id', t.source_id, 'field', t.field, 'text', t.text) order by t.kind, t.source_id, t.field), '[]'::jsonb)
    into res
  from req join public.listing_translations t on t.kind = req.kind and t.source_id = req.id and t.lang = p_lang
  where t.source_hash = public._lt_hash(public._lt_source(t.kind, t.source_id, t.field));
  return res;
end $$;
revoke all on function public.listing_translations_get(text, jsonb) from public;
grant execute on function public.listing_translations_get(text, jsonb) to anon, authenticated;

-- Nightly job: public items whose translation is missing or stale, oldest-changed first. Admin / service role only.
create or replace function public.listing_translations_todo(p_lang text default null, p_limit int default 200) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare res jsonb;
begin
  if not public._lt_trusted() then raise exception 'Only an admin or the service role can list translation work'; end if;
  if p_lang is not null and p_lang not in ('es','fr','pt','de','it') then raise exception 'Unknown language %', p_lang; end if;
  p_limit := least(greatest(coalesce(p_limit, 200), 1), 1000);
  with src as (
    select 'product'::text kind, p.id, 'name'::text field, p.name txt, p.updated_at ts from products p join vendors v on v.id = p.vendor_id where p.active and v.status = 'approved'
    union all select 'product', p.id, 'description', p.description, p.updated_at from products p join vendors v on v.id = p.vendor_id where p.active and v.status = 'approved' and p.description <> ''
    union all select 'vendor', v.id, 'description', v.description, v.updated_at from vendors v where v.status = 'approved' and v.description <> ''
    union all select 'storefront', s.id, 'pickup_note', s.pickup_note, s.updated_at from storefronts s join vendors v on v.id = s.vendor_id where s.status = 'live' and v.status = 'approved' and coalesce(s.pickup_note,'') <> ''
    union all select 'option_group', g.id, 'name', g.name, g.updated_at from option_groups g join vendors v on v.id = g.vendor_id where g.active and v.status = 'approved'
    union all select 'option_item', i.id, 'name', i.name, i.updated_at from option_items i join vendors v on v.id = i.vendor_id where i.active and v.status = 'approved'
  ), langs as (select unnest(case when p_lang is null then array['es','fr','pt','de','it'] else array[p_lang] end) lang),
  todo as (
    select s.kind, s.id, s.field, l.lang, s.txt, public._lt_hash(s.txt) h, s.ts,
           case when t.source_id is null then 'missing' else 'stale' end status
    from src s cross join langs l
    left join public.listing_translations t on t.kind = s.kind and t.source_id = s.id and t.field = s.field and t.lang = l.lang
    where t.source_id is null or t.source_hash <> public._lt_hash(s.txt)
    order by s.ts, s.kind, s.id, s.field, l.lang
    limit p_limit
  )
  select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'id', id, 'field', field, 'lang', lang, 'english', txt, 'source_hash', h, 'status', status)), '[]'::jsonb)
    into res from todo;
  return res;
end $$;
revoke all on function public.listing_translations_todo(text, int) from public, anon, authenticated;
grant execute on function public.listing_translations_todo(text, int) to authenticated; -- refuses anyone but an admin

-- Nightly job / admin: save translations. p_rows = [{kind,id,field,lang,text,source_hash}] (max 500). A row whose
-- source_hash does not match the current English is skipped (the English changed while it was being translated).
create or replace function public.listing_translations_save(p_rows jsonb, p_by text default 'machine') returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare x jsonb; saved int := 0; skipped int := 0; src text;
begin
  if not public._lt_trusted() then raise exception 'Only an admin or the service role can save translations'; end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then raise exception 'Rows must be a list'; end if;
  if jsonb_array_length(p_rows) > 500 then raise exception 'Too many rows (500 at most)'; end if;
  if coalesce(p_by,'machine') not in ('machine','human') then raise exception 'translated_by must be machine or human'; end if;
  for x in select * from jsonb_array_elements(p_rows) loop
    src := public._lt_source(x->>'kind', (x->>'id')::uuid, x->>'field');
    if src is null or nullif(btrim(coalesce(x->>'text','')),'') is null or x->>'source_hash' is distinct from public._lt_hash(src) then
      skipped := skipped + 1; continue;
    end if;
    insert into public.listing_translations(kind, source_id, field, lang, text, source_hash, translated_by)
    values (x->>'kind', (x->>'id')::uuid, x->>'field', x->>'lang', btrim(x->>'text'), x->>'source_hash', coalesce(p_by,'machine'))
    on conflict (kind, source_id, field, lang) do update
      set text = excluded.text, source_hash = excluded.source_hash, translated_by = excluded.translated_by, updated_at = now();
    saved := saved + 1;
  end loop;
  return jsonb_build_object('saved', saved, 'skipped', skipped);
end $$;
revoke all on function public.listing_translations_save(jsonb, text) from public, anon, authenticated;
grant execute on function public.listing_translations_save(jsonb, text) to authenticated; -- refuses anyone but an admin

-- Rows for items that were deleted are removed by the nightly job (or here, on demand by an admin / service role).
create or replace function public.listing_translations_prune() returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare n int;
begin
  if not public._lt_trusted() then raise exception 'Only an admin or the service role can prune translations'; end if;
  delete from public.listing_translations t
   where (t.kind = 'product' and not exists (select 1 from products p where p.id = t.source_id))
      or (t.kind = 'vendor' and not exists (select 1 from vendors v where v.id = t.source_id))
      or (t.kind = 'storefront' and not exists (select 1 from storefronts s where s.id = t.source_id))
      or (t.kind = 'option_group' and not exists (select 1 from option_groups g where g.id = t.source_id))
      or (t.kind = 'option_item' and not exists (select 1 from option_items i where i.id = t.source_id));
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.listing_translations_prune() from public, anon, authenticated;
grant execute on function public.listing_translations_prune() to authenticated; -- refuses anyone but an admin

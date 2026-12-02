-- Carriacou Connect: vendor numbers (V-000123) and rename requests.
-- Run once on live after Daniel approves, AFTER storefront_foodstore.sql (which itself follows
-- storefront_template_check.sql). Safe to re-run.
-- Re-run dependencies: this file redefines storefront_update and storefront_public (last set by
-- storefronts.sql). If storefronts.sql is ever run again, run this file again after it.
-- It does not redefine any Food Store functions. Both files add their own columns on orders
-- (foodstore: pickup_slot_start, packing_due_xcd; this file: vendor_name, vendor_number).
-- Order snapshot of the business name and number is done by a BEFORE INSERT trigger, so it still
-- works after storefront_foodstore.sql redefines place_order.
--
-- Why this exists
--   Vendors could not change a shop's business name after approval (the dashboard profile form
--   has no name field; the application form says to use the dashboard). Platform admin could
--   change the business name from Admin > Vendors > Edit profile (admin_vend_update), but that
--   form is tucked in a closed accordion, and admin could not change a storefront name
--   (storefront_update is owner/sub-admin only). Daniel asked for both to be available to him,
--   and then decided: vendors may not rename themselves. The owner sends a request; it stays
--   pending until the site admin approves or rejects it. The admin can also rename directly.
--   Only one pending request per shop. Approvals and rejections are written to the audit log.
--
-- Vendor number
--   Every shop already has a stable UUID primary key (vendors.id). This adds a human-friendly,
--   immutable, sequential number on top: V-000001, V-000002, ... Existing shops are numbered
--   by created_at, then id. New shops get the next number from a sequence. The number is
--   stored in a private table (not on public.vendors), assigned on insert, and cannot be
--   changed. A client cannot supply or override it. It is the source of truth when names
--   clash or change, so shop names may be duplicated.
--   The number is not on shop pages, search, listings or any public API. There is no lookup
--   by number. The shop's own team and the platform admin can see it. A customer's own
--   order and receipt show the shop name and number as they were when the order was placed.
--
-- Orders and links
--   orders.vendor_name and orders.vendor_number are copied at order time (like storefront_name)
--   and then locked, so receipts keep both as they were. Changing a storefront web address
--   keeps the old slug as an alias so old links still open the shop.
--
-- All rules are enforced in this file (triggers, grants, RPCs), not only in the page.

-- =====================================================================================================
-- 1. Helpers
-- =====================================================================================================
create or replace function public._rename_op(p_on boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform set_config('cc.rename_op', case when p_on then 'on' else '' end, true);
end $$;
revoke all on function public._rename_op(boolean) from public, anon, authenticated;

create or replace function public._vendor_number_format(p_n bigint) returns text
language sql immutable as $$
  select 'V-' || lpad(p_n::text, 6, '0')
$$;
revoke all on function public._vendor_number_format(bigint) from public, anon, authenticated;

create or replace function public._rename_clean_name(p text) returns text
language plpgsql immutable as $$
declare t text := btrim(coalesce(p, ''));
begin
  if char_length(t) < 2 or char_length(t) > 80 or t ~ '[[:cntrl:]]' then
    raise exception 'A name must be 2 to 80 characters';
  end if;
  return t;
end $$;
revoke all on function public._rename_clean_name(text) from public, anon, authenticated;

-- true when the typed search matches a business number (V-000008, v000008, 8, V-8)
create or replace function public._vendor_number_matches(p_q text, p_num text) returns boolean
language sql immutable as $$
  select p_num is not null and p_q is not null and (
    lower(p_num) like ('%' || replace(replace(replace(lower(p_q), '\', '\\'), '%', '\%'), '_', '\_') || '%') escape '\'
    or regexp_replace(lower(p_num), '^v-?0*', '') = regexp_replace(lower(btrim(p_q)), '^v-?0*', '')
  )
$$;
revoke all on function public._vendor_number_matches(text, text) from public, anon, authenticated;

-- =====================================================================================================
-- 2. Vendor number (immutable, sequential, private table)
--     Not a column on public.vendors, so select * from vendors (shop pages, search, listings)
--     cannot read or enumerate numbers. No function looks a shop up by number.
-- =====================================================================================================
create sequence if not exists public.vendor_number_seq;

create table if not exists public.vendor_numbers (
  vendor_id      uuid primary key references public.vendors(id) on delete cascade,
  vendor_number  text not null unique check (vendor_number ~ '^V-[0-9]{6}$'),
  assigned_at    timestamptz not null default now()
);
alter table public.vendor_numbers enable row level security;
revoke all on public.vendor_numbers from public, anon, authenticated;

create or replace function public._vendor_number(p_vendor uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select n.vendor_number from public.vendor_numbers n where n.vendor_id = p_vendor
$$;
revoke all on function public._vendor_number(uuid) from public, anon, authenticated;

-- the shop's own team (and the platform admin) may read their number; nobody can look up a
-- shop by number, and this will not return a number for a shop you do not belong to
create or replace function public.vendor_my_number(p_vendor uuid) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then
    raise exception 'Business not found';
  end if;
  return public._vendor_number(p_vendor);
end $$;
revoke all on function public.vendor_my_number(uuid) from public, anon;
grant execute on function public.vendor_my_number(uuid) to authenticated;

-- other shops already using this business name (not rejected, names are not unique)
create or replace function public._rename_name_users(p_name text, p_except uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'vendor_number', public._vendor_number(v.id), 'name', v.name)
                            order by public._vendor_number(v.id)), '[]'::jsonb)
    from public.vendors v
   where v.id is distinct from p_except
     and v.status is distinct from 'rejected'
     and lower(v.name) = lower(btrim(coalesce(p_name, '')))
$$;
revoke all on function public._rename_name_users(text, uuid) from public, anon, authenticated;


-- backfill only shops that do not yet have a number, in a fixed order (created_at, then id)
insert into public.vendor_numbers(vendor_id, vendor_number)
select v.id, public._vendor_number_format(row_number() over (order by v.created_at, v.id)
         + coalesce((select max(substring(n.vendor_number from 3)::bigint) from public.vendor_numbers n), 0))
  from public.vendors v
 where not exists (select 1 from public.vendor_numbers n where n.vendor_id = v.id);

do $$
declare m bigint;
begin
  select max(substring(vendor_number from 3)::bigint) into m from public.vendor_numbers;
  if m is null then
    perform setval('public.vendor_number_seq', 1, false);
  else
    perform setval('public.vendor_number_seq', m, true);
  end if;
end $$;

-- after a new shop row is inserted, always assign the next number (a client cannot supply one)
create or replace function public.trg_vendors_number_ins() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.vendor_numbers(vendor_id, vendor_number)
    values (new.id, public._vendor_number_format(nextval('public.vendor_number_seq')));
  return new;
end $$;
revoke all on function public.trg_vendors_number_ins() from public, anon, authenticated;
drop trigger if exists trg_vendors_number_ins on public.vendors;
drop trigger if exists trg_vendors_number_ai on public.vendors;
create trigger trg_vendors_number_ai after insert on public.vendors
  for each row execute function public.trg_vendors_number_ins();

create or replace function public.trg_vendor_numbers_lock() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.vendor_number is distinct from old.vendor_number or new.vendor_id is distinct from old.vendor_id then
    raise exception 'A business number cannot be changed';
  end if;
  return new;
end $$;
revoke all on function public.trg_vendor_numbers_lock() from public, anon, authenticated;
drop trigger if exists trg_vendor_numbers_upd on public.vendor_numbers;
create trigger trg_vendor_numbers_upd before update on public.vendor_numbers
  for each row execute function public.trg_vendor_numbers_lock();

-- approved shops cannot change their business name except through a rename request or a
-- platform-admin action. Unapproved applications may still edit the name (the admin reviews it).
create or replace function public.trg_vendors_name_lock() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.name is not distinct from old.name then return new; end if;
  if public.is_admin() or coalesce(current_setting('cc.rename_op', true), '') = 'on' then return new; end if;
  if old.status in ('pending','changes_requested','rejected') and old.owner_id is not distinct from auth.uid() then
    return new;
  end if;
  raise exception 'Ask Carriacou Connect to change the business name. Send a rename request from your dashboard.';
end $$;
revoke all on function public.trg_vendors_name_lock() from public, anon, authenticated;
drop trigger if exists trg_vendors_name_lock on public.vendors;
create trigger trg_vendors_name_lock before update of name on public.vendors
  for each row execute function public.trg_vendors_name_lock();

-- column grants: the owner can still edit description, area and logo from the dashboard, but not the name
revoke update (name) on public.vendors from public, anon, authenticated;

-- the main storefront still follows the shop name when it has not been renamed on its own;
-- allow that path through the rename flag
create or replace function public.vendors_sf_rename_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._rename_op(true);
  update public.storefronts set name = left(new.name, 80), updated_at = now()
   where vendor_id = new.id and is_primary and name = left(old.name, 80)
     and char_length(btrim(coalesce(new.name, ''))) >= 2;
  perform public._rename_op(false);
  return null;
end $$;

-- =====================================================================================================
-- 3. Orders keep the shop name as it was at the time of the order
-- =====================================================================================================
alter table public.orders add column if not exists vendor_name text;
alter table public.orders add column if not exists vendor_number text;

update public.orders o set vendor_name = v.name
  from public.vendors v where v.id = o.vendor_id and (o.vendor_name is null or btrim(o.vendor_name) = '');
update public.orders o set vendor_number = public._vendor_number(o.vendor_id)
  where o.vendor_number is null or btrim(o.vendor_number) = '';

create or replace function public.orders_vendor_name_assign_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  select v.name into new.vendor_name from public.vendors v where v.id = new.vendor_id;
  new.vendor_number := public._vendor_number(new.vendor_id);
  return new;
end $$;
revoke all on function public.orders_vendor_name_assign_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_vendor_name on public.orders;
create trigger trg_orders_vendor_name before insert on public.orders
  for each row execute function public.orders_vendor_name_assign_trg();

create or replace function public.orders_vendor_name_lock_trg() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  new.vendor_name := old.vendor_name;
  new.vendor_number := old.vendor_number;
  return new;
end $$;
revoke all on function public.orders_vendor_name_lock_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_vendor_name_lock on public.orders;
create trigger trg_orders_vendor_name_lock before update of vendor_name, vendor_number on public.orders
  for each row execute function public.orders_vendor_name_lock_trg();

-- =====================================================================================================
-- 4. Storefront name lock + old web addresses stay working
-- =====================================================================================================
create table if not exists public.storefront_slug_aliases (
  slug          text primary key check (slug ~ '^[a-z0-9][a-z0-9-]{1,58}[a-z0-9]$'),
  storefront_id uuid not null references public.storefronts(id) on delete cascade,
  retired_at    timestamptz not null default now()
);
create index if not exists storefront_slug_aliases_sf_idx on public.storefront_slug_aliases(storefront_id);
alter table public.storefront_slug_aliases enable row level security;
revoke all on public.storefront_slug_aliases from public, anon, authenticated;
-- public read of a storefront page looks up aliases only through storefront_public

create or replace function public._sf_slug_taken(p_slug text, p_except uuid default null) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.storefronts s
     where s.slug = p_slug and s.id is distinct from p_except and s.status not in ('denied','cancelled')
  ) or exists (
    select 1 from public.storefront_slug_aliases a
     where a.slug = p_slug and a.storefront_id is distinct from p_except
  )
$$;
revoke all on function public._sf_slug_taken(text, uuid) from public, anon, authenticated;

create or replace function public._sf_free_slug(p_want text, p_except uuid default null) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare b text := btrim(left(public._sf_slugify(p_want), 50), '-'); s text; i int := 1;
begin
  if char_length(b) < 3 then b := rpad(b, 3, '0'); end if;
  s := b;
  while public._sf_slug_taken(s, p_except) loop
    i := i + 1; s := b || '-' || i;
  end loop;
  return s;
end $$;
revoke all on function public._sf_free_slug(text, uuid) from public, anon, authenticated;

create or replace function public.trg_storefronts_slug_alias() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'UPDATE' and new.slug is distinct from old.slug then
    insert into public.storefront_slug_aliases(slug, storefront_id)
      values (old.slug, old.id)
      on conflict (slug) do update set storefront_id = excluded.storefront_id, retired_at = now();
    delete from public.storefront_slug_aliases where storefront_id = new.id and slug = new.slug;
  end if;
  return new;
end $$;
revoke all on function public.trg_storefronts_slug_alias() from public, anon, authenticated;
drop trigger if exists trg_storefronts_slug_alias on public.storefronts;
create trigger trg_storefronts_slug_alias after update of slug on public.storefronts
  for each row execute function public.trg_storefronts_slug_alias();

create or replace function public.trg_storefronts_slug_chk() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if public._sf_slug_taken(new.slug, new.id) then
    raise exception 'That web address is taken. Try %', public._sf_free_slug(new.slug, new.id);
  end if;
  return new;
end $$;
revoke all on function public.trg_storefronts_slug_chk() from public, anon, authenticated;
drop trigger if exists trg_storefronts_slug_chk on public.storefronts;
create trigger trg_storefronts_slug_chk before insert or update of slug on public.storefronts
  for each row execute function public.trg_storefronts_slug_chk();

create or replace function public.trg_storefronts_name_lock() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.name is not distinct from old.name then return new; end if;
  if public.is_admin() or coalesce(current_setting('cc.rename_op', true), '') = 'on' then return new; end if;
  raise exception 'Ask Carriacou Connect to change the store name. The shop owner can send a rename request from the dashboard.';
end $$;
revoke all on function public.trg_storefronts_name_lock() from public, anon, authenticated;
drop trigger if exists trg_storefronts_name_lock on public.storefronts;
create trigger trg_storefronts_name_lock before update of name on public.storefronts
  for each row execute function public.trg_storefronts_name_lock();

revoke update (name) on public.storefronts from public, anon, authenticated;

create or replace function public.storefront_update(p_storefront uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts; nm text; sl text;
begin
  select * into s from public.storefronts where id = p_storefront for update;
  if not found then raise exception 'Storefront not found'; end if;
  if not (public.vendor_perm(s.vendor_id, 'products_edit') or public.is_admin()) then
    raise exception 'Only the shop owner or a sub-admin can change storefront details';
  end if;
  if s.status in ('denied','cancelled') then raise exception 'This storefront request is closed'; end if;
  p := coalesce(p, '{}'::jsonb);
  nm := public._sf_clean(p, 'name', 80);
  if nm is null or char_length(nm) < 2 then raise exception 'Give the storefront a name (2 to 80 characters)'; end if;
  if nm is distinct from s.name and not public.is_admin() then
    raise exception 'Ask Carriacou Connect to change the store name. The shop owner can send a rename request from the dashboard.';
  end if;
  sl := lower(btrim(coalesce(p->>'slug', s.slug)));
  if sl <> s.slug then
    if sl !~ '^[a-z0-9][a-z0-9-]{1,58}[a-z0-9]$' then
      raise exception 'The web address can use a to z, 0 to 9 and dashes (3 to 60 characters)';
    end if;
    if public._sf_slug_taken(sl, s.id) then
      raise exception 'That web address is taken. Try %', public._sf_free_slug(sl, s.id);
    end if;
  end if;
  if public.is_admin() and nm is distinct from s.name then perform public._rename_op(true); end if;
  update public.storefronts set name = case when public.is_admin() then nm else s.name end,
    slug = sl, location_name = public._sf_clean(p, 'location_name', 80), address = public._sf_clean(p, 'address', 200),
    phone = public._sf_clean(p, 'phone', 30), pickup_note = public._sf_clean(p, 'pickup_note', 200), updated_at = now()
   where id = s.id returning * into s;
  perform public._rename_op(false);
  perform public._audit(s.vendor_id, 'storefront_details_saved', null, jsonb_build_object('storefront', s.id, 'name', s.name, 'slug', sl, 'vendor_number', public._vendor_number(s.vendor_id)));
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_update(uuid, jsonb) from public, anon;
grant execute on function public.storefront_update(uuid, jsonb) to authenticated;

create or replace function public.storefront_public(p_slug text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.storefronts; v public.vendors; k text; want text := lower(btrim(coalesce(p_slug, ''))); alias boolean := false;
begin
  select * into s from public.storefronts where slug = want and status not in ('denied','cancelled');
  if not found then
    select sf.* into s
      from public.storefront_slug_aliases a
      join public.storefronts sf on sf.id = a.storefront_id
     where a.slug = want and sf.status not in ('denied','cancelled');
    if not found then return null; end if;
    alias := true;
  end if;
  select * into v from public.vendors where id = s.vendor_id;
  if v.status is distinct from 'approved' or not public._sf_active(s) then return null; end if;
  k := case when s.is_primary then public._template_live_primary(s.vendor_id) else s.template_key end;
  return public._sf_json(s, false) || jsonb_build_object('vendor_name', v.name, 'template', k,
    'slug_alias', alias,
    'info', case when k is not null then public._shop_storefront_body(s.vendor_id, k, false, true) end,
    'stock', case when s.own_stock and v.tier = 'enterprise' then coalesce((select jsonb_object_agg(ss.product_id, ss.qty) from public.storefront_stock ss where ss.storefront_id = s.id), '{}'::jsonb) end,
    'siblings', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'slug', x.slug, 'is_primary', x.is_primary, 'location_name', x.location_name)
                            order by x.is_primary desc, x.position, x.created_at)
                          from public.storefronts x where x.vendor_id = s.vendor_id and x.status not in ('denied','cancelled') and public._sf_active(x)), '[]'::jsonb));
end $$;
revoke all on function public.storefront_public(text) from public;
grant execute on function public.storefront_public(text) to anon, authenticated;

-- =====================================================================================================
-- 5. Rename requests
-- =====================================================================================================
create table if not exists public.vendor_rename_requests (
  id              uuid primary key default gen_random_uuid(),
  vendor_id       uuid not null references public.vendors(id) on delete cascade,
  vendor_number   text not null,
  requested_by    uuid not null,
  status          text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  vendor_name     text,
  vendor_name_was text not null,
  storefronts     jsonb not null default '[]'::jsonb,
  vendor_note     text,
  admin_reason    text,
  decided_by      uuid,
  decided_at      timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  constraint vendor_rename_has_change check (vendor_name is not null or jsonb_array_length(storefronts) > 0),
  constraint vendor_rename_note_len check (vendor_note is null or char_length(vendor_note) <= 300),
  constraint vendor_rename_reason_len check (admin_reason is null or char_length(admin_reason) <= 300)
);
create unique index if not exists vendor_rename_one_pending on public.vendor_rename_requests(vendor_id) where status = 'pending';
create index if not exists vendor_rename_vendor_idx on public.vendor_rename_requests(vendor_id, created_at desc);
alter table public.vendor_rename_requests enable row level security;
revoke all on public.vendor_rename_requests from public, anon, authenticated;

create or replace function public._rename_req_json(r public.vendor_rename_requests) returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'id', r.id, 'vendor_id', r.vendor_id, 'vendor_number', r.vendor_number, 'status', r.status,
    'vendor_name', r.vendor_name, 'vendor_name_was', r.vendor_name_was, 'storefronts', r.storefronts,
    'vendor_note', r.vendor_note, 'admin_reason', r.admin_reason,
    'requested_by', r.requested_by, 'decided_by', r.decided_by,
    'decided_at', r.decided_at, 'created_at', r.created_at, 'updated_at', r.updated_at)
$$;
revoke all on function public._rename_req_json(public.vendor_rename_requests) from public, anon, authenticated;

-- parse and validate the request body. returns {vendor_name, vendor_name_was, storefronts, note, clashes}
create or replace function public._rename_prepare(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; want_nm text; cur_nm text; note text; sfs jsonb := '[]'::jsonb; item jsonb; sid uuid; sf public.storefronts;
  new_nm text; out_nm text := null; clashes jsonb := '[]'::jsonb; seen uuid[] := '{}'; changed boolean := false;
begin
  select * into v from public.vendors where id = p_vendor;
  if not found then raise exception 'Business not found'; end if;
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Nothing to change'; end if;
  note := nullif(btrim(coalesce(p->>'note', p->>'vendor_note', '')), '');
  if note is not null and char_length(note) > 300 then raise exception 'The note is too long (max 300 characters)'; end if;
  if p ? 'vendor_name' then
    want_nm := public._rename_clean_name(p->>'vendor_name');
    if want_nm is distinct from v.name then
      out_nm := want_nm;
      changed := true;
      clashes := public._rename_name_users(want_nm, v.id);
    end if;
  end if;
  if p ? 'storefronts' then
    if jsonb_typeof(p->'storefronts') <> 'array' then raise exception 'Storefronts must be a list'; end if;
    if jsonb_array_length(p->'storefronts') > 20 then raise exception 'Too many storefronts'; end if;
    for item in select value from jsonb_array_elements(p->'storefronts') loop
      begin sid := (item->>'id')::uuid; exception when others then raise exception 'Unknown storefront'; end;
      if sid is null then raise exception 'Unknown storefront'; end if;
      if sid = any(seen) then raise exception 'The same storefront was listed twice'; end if;
      seen := seen || sid;
      select * into sf from public.storefronts where id = sid and vendor_id = v.id;
      if not found or sf.status in ('denied','cancelled') then raise exception 'Unknown storefront'; end if;
      new_nm := public._rename_clean_name(item->>'name');
      if new_nm is distinct from sf.name then
        changed := true;
        sfs := sfs || jsonb_build_array(jsonb_build_object(
          'id', sf.id, 'name', new_nm, 'name_was', sf.name, 'is_primary', sf.is_primary, 'slug', sf.slug));
      end if;
    end loop;
  end if;
  if not changed then raise exception 'Nothing was changed'; end if;
  return jsonb_build_object('vendor_name', out_nm, 'vendor_name_was', v.name, 'storefronts', sfs,
    'note', note, 'clashes', clashes, 'vendor_number', public._vendor_number(v.id));
end $$;
revoke all on function public._rename_prepare(uuid, jsonb) from public, anon, authenticated;

create or replace function public._rename_apply_prepared(p_vendor uuid, p jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare item jsonb;
begin
  perform public._rename_op(true);
  if p ? 'vendor_name' and p->>'vendor_name' is not null then
    update public.vendors set name = p->>'vendor_name' where id = p_vendor;
  end if;
  for item in select value from jsonb_array_elements(coalesce(p->'storefronts', '[]'::jsonb)) loop
    update public.storefronts set name = item->>'name', updated_at = now()
     where id = (item->>'id')::uuid and vendor_id = p_vendor and status not in ('denied','cancelled');
  end loop;
  perform public._rename_op(false);
end $$;
revoke all on function public._rename_apply_prepared(uuid, jsonb) from public, anon, authenticated;

create or replace function public._rename_notify(p_vendor uuid, p_title text, p_body text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._template_notify_team(p_vendor, p_title, p_body);
exception when undefined_function then
  begin
    perform public._notify('vend_rename', (select owner_id from public.vendors where id = p_vendor), p_vendor,
      jsonb_build_object('title', p_title, 'body', p_body));
  exception when undefined_function then null;
  end;
end $$;
revoke all on function public._rename_notify(uuid, text, text) from public, anon, authenticated;

create or replace function public.vendor_rename_submit(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; prep jsonb; r public.vendor_rename_requests;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select * into v from public.vendors where id = p_vendor for update;
  if not found then raise exception 'Business not found'; end if;
  if not public.vendor_perm(p_vendor, 'vendor_edit') then
    raise exception 'Only the shop owner can ask to change the name';
  end if;
  if v.status in ('pending','changes_requested','rejected') then
    raise exception 'This business is not approved yet. Change the name on the application form.';
  end if;
  if exists (select 1 from public.vendor_rename_requests x where x.vendor_id = p_vendor and x.status = 'pending') then
    raise exception 'You already have a rename request waiting. Cancel it first, or wait for Carriacou Connect to decide.';
  end if;
  prep := public._rename_prepare(p_vendor, p);
  insert into public.vendor_rename_requests(vendor_id, vendor_number, requested_by, status, vendor_name, vendor_name_was, storefronts, vendor_note)
    values (p_vendor, public._vendor_number(v.id), auth.uid(), 'pending', prep->>'vendor_name', prep->>'vendor_name_was',
            coalesce(prep->'storefronts', '[]'::jsonb), prep->>'note')
    returning * into r;
  perform public._audit(p_vendor, 'vend_rename_requested', auth.uid(), jsonb_build_object(
    'request', r.id, 'vendor_number', public._vendor_number(v.id),
    'vendor_name', r.vendor_name, 'vendor_name_was', r.vendor_name_was,
    'storefronts', r.storefronts, 'note', r.vendor_note, 'name_in_use', prep->'clashes'));
  return public._rename_req_json(r) || jsonb_build_object('ok', true, 'name_in_use', jsonb_array_length(coalesce(prep->'clashes','[]'::jsonb)) > 0);
end $$;

create or replace function public.vendor_rename_cancel(p_request uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.vendor_rename_requests;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select * into r from public.vendor_rename_requests where id = p_request for update;
  if not found then raise exception 'Request not found'; end if;
  if not public.vendor_perm(r.vendor_id, 'vendor_edit') then
    raise exception 'Only the shop owner can cancel this request';
  end if;
  if r.status is distinct from 'pending' then raise exception 'This request is no longer waiting'; end if;
  update public.vendor_rename_requests set status = 'cancelled', updated_at = now(), decided_at = now(), decided_by = auth.uid()
   where id = r.id returning * into r;
  perform public._audit(r.vendor_id, 'vend_rename_cancelled', auth.uid(), jsonb_build_object('request', r.id, 'vendor_number', r.vendor_number));
  return public._rename_req_json(r) || jsonb_build_object('ok', true);
end $$;

create or replace function public.vendor_rename_status(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v public.vendors; pending jsonb; last jsonb; sfs jsonb;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select * into v from public.vendors where id = p_vendor;
  if not found then raise exception 'Business not found'; end if;
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then
    raise exception 'Business not found';
  end if;
  select public._rename_req_json(r) into pending
    from public.vendor_rename_requests r where r.vendor_id = p_vendor and r.status = 'pending'
    order by r.created_at desc limit 1;
  select public._rename_req_json(r) into last
    from public.vendor_rename_requests r where r.vendor_id = p_vendor and r.status is distinct from 'pending'
    order by r.created_at desc limit 1;
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'is_primary', s.is_primary, 'slug', s.slug, 'status', s.status)
                            order by s.is_primary desc, s.position, s.created_at), '[]'::jsonb) into sfs
    from public.storefronts s where s.vendor_id = p_vendor and s.status not in ('denied','cancelled');
  return jsonb_build_object(
    'vendor_id', v.id, 'vendor_number', public._vendor_number(v.id), 'vendor_name', v.name, 'status', v.status,
    'storefronts', sfs, 'pending', pending, 'last', last,
    'can_request', public.vendor_perm(p_vendor, 'vendor_edit') and v.status in ('approved','suspended'));
end $$;

create or replace function public.admin_rename_list(p_status text default 'pending', p_limit int default 25, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare lim int := least(100, greatest(1, coalesce(p_limit, 25))); off int := greatest(0, coalesce(p_offset, 0));
  st text := coalesce(nullif(p_status, ''), 'pending'); total int; rows jsonb; counts jsonb;
begin
  perform public._require_platform_admin();
  if st not in ('pending','approved','rejected','cancelled','all') then raise exception 'Unknown status filter'; end if;
  select jsonb_build_object(
      'pending', count(*) filter (where status = 'pending'),
      'approved', count(*) filter (where status = 'approved'),
      'rejected', count(*) filter (where status = 'rejected'),
      'cancelled', count(*) filter (where status = 'cancelled'),
      'all', count(*)) into counts from public.vendor_rename_requests;
  with f as (
    select r.id, r.created_at, v.name as cur_name, v.status as vendor_status, u.email as owner_email
      from public.vendor_rename_requests r
      join public.vendors v on v.id = r.vendor_id
      left join auth.users u on u.id = v.owner_id
     where st = 'all' or r.status = st
  ), pg as (select * from f order by created_at desc, id limit lim offset off)
  select (select count(*) from f),
         coalesce((select jsonb_agg(public._rename_req_json(r) || jsonb_build_object(
                    'current_name', pg.cur_name, 'vendor_status', pg.vendor_status, 'owner_email', pg.owner_email)
                    order by pg.created_at desc, pg.id)
                     from pg join public.vendor_rename_requests r on r.id = pg.id), '[]'::jsonb)
    into total, rows;
  return jsonb_build_object('total', total, 'limit', lim, 'offset', off, 'rows', rows, 'counts', counts);
end $$;

create or replace function public.admin_rename_decide(p_request uuid, p_approve boolean, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.vendor_rename_requests; rs text; prep jsonb := '{}'::jsonb;
begin
  perform public._require_platform_admin();
  select * into r from public.vendor_rename_requests where id = p_request for update;
  if not found then raise exception 'Request not found'; end if;
  if r.status is distinct from 'pending' then raise exception 'This request is no longer waiting'; end if;
  if coalesce(p_approve, false) then
    rs := public._ob_reason(p_reason, false);
    prep := jsonb_build_object('vendor_name', r.vendor_name, 'storefronts', r.storefronts);
    perform public._rename_apply_prepared(r.vendor_id, prep);
    update public.vendor_rename_requests
       set status = 'approved', admin_reason = rs, decided_by = auth.uid(), decided_at = now(), updated_at = now()
     where id = r.id returning * into r;
    perform public._audit(r.vendor_id, 'vend_rename_approved', auth.uid(), jsonb_build_object(
      'request', r.id, 'vendor_number', r.vendor_number, 'reason', rs,
      'vendor_name', r.vendor_name, 'vendor_name_was', r.vendor_name_was, 'storefronts', r.storefronts));
    perform public._rename_notify(r.vendor_id, 'Your name change was approved',
      'Carriacou Connect approved the new name for ' || r.vendor_number || '.');
  else
    rs := public._ob_reason(p_reason, true);
    update public.vendor_rename_requests
       set status = 'rejected', admin_reason = rs, decided_by = auth.uid(), decided_at = now(), updated_at = now()
     where id = r.id returning * into r;
    perform public._audit(r.vendor_id, 'vend_rename_rejected', auth.uid(), jsonb_build_object(
      'request', r.id, 'vendor_number', r.vendor_number, 'reason', rs,
      'vendor_name', r.vendor_name, 'vendor_name_was', r.vendor_name_was, 'storefronts', r.storefronts));
    perform public._rename_notify(r.vendor_id, 'Your name change was not approved',
      'Carriacou Connect did not approve the name change for ' || r.vendor_number || '. Reason: ' || rs);
  end if;
  return public._rename_req_json(r) || jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_rename_apply(p_vendor uuid, p jsonb, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; rs text; prep jsonb;
begin
  v := public._ob_target(p_vendor);
  rs := public._ob_reason(p_reason, true);
  prep := public._rename_prepare(p_vendor, p);
  perform public._rename_apply_prepared(p_vendor, prep);
  perform public._audit(p_vendor, 'vend_rename_applied', v.owner_id, jsonb_build_object(
    'vendor_number', public._vendor_number(v.id), 'reason', rs,
    'vendor_name', prep->>'vendor_name', 'vendor_name_was', prep->>'vendor_name_was',
    'storefronts', prep->'storefronts', 'name_in_use', prep->'clashes', 'direct', true));
  perform public._rename_notify(p_vendor, 'Your shop name was updated',
    'Carriacou Connect updated the name for ' || public._vendor_number(v.id) || '.');
  return jsonb_build_object('ok', true, 'vendor_id', p_vendor, 'vendor_number', public._vendor_number(v.id),
    'vendor_name', coalesce(prep->>'vendor_name', v.name), 'storefronts', prep->'storefronts',
    'name_in_use', prep->'clashes');
end $$;

revoke all on function public.vendor_rename_submit(uuid, jsonb), public.vendor_rename_cancel(uuid),
  public.vendor_rename_status(uuid), public.admin_rename_list(text, int, int),
  public.admin_rename_decide(uuid, boolean, text), public.admin_rename_apply(uuid, jsonb, text)
  from public, anon;
grant execute on function public.vendor_rename_submit(uuid, jsonb), public.vendor_rename_cancel(uuid),
  public.vendor_rename_status(uuid), public.admin_rename_list(text, int, int),
  public.admin_rename_decide(uuid, boolean, text), public.admin_rename_apply(uuid, jsonb, text)
  to authenticated;

-- =====================================================================================================
-- 6. Admin lists include and can search by the business number
-- =====================================================================================================
create or replace function public.admin_vend_list(p_q text default null, p_status text default 'all', p_tier text default 'all', p_limit int default 25, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare lim int := least(100, greatest(1, coalesce(p_limit, 25))); off int := greatest(0, coalesce(p_offset, 0));
  q text := nullif(btrim(coalesce(p_q, '')), ''); pat text; total int; rows jsonb; counts jsonb; tr text := coalesce(nullif(p_tier, ''), 'all');
begin
  perform public._require_platform_admin();
  if coalesce(p_status, 'all') not in ('all','pending','changes_requested','approved','suspended','rejected','sample') then raise exception 'Unknown status filter'; end if;
  if tr <> 'all' and not exists (select 1 from public.tier_limits where tier = tr) then raise exception 'Unknown plan filter'; end if;
  if q is not null and char_length(q) > 100 then raise exception 'Search text is too long'; end if;
  if q is not null then pat := '%' || replace(replace(replace(lower(q), '\', '\\'), '%', '\%'), '_', '\_') || '%'; end if;
  select jsonb_build_object('all', count(*), 'pending', count(*) filter (where status = 'pending'), 'changes_requested', count(*) filter (where status = 'changes_requested'),
      'approved', count(*) filter (where status = 'approved'), 'suspended', count(*) filter (where status = 'suspended'),
      'rejected', count(*) filter (where status = 'rejected'), 'sample', count(*) filter (where is_sample)) into counts from public.vendors;
  with f as (
    select v.id, v.created_at,
      jsonb_build_object('id', v.id, 'vendor_number', public._vendor_number(v.id), 'name', v.name, 'status', v.status, 'tier', v.tier, 'is_sample', v.is_sample, 'created_at', v.created_at, 'location', v.location,
        'owner_id', v.owner_id, 'owner_email', u.email, 'owner_name', p.full_name, 'category', coalesce(a.category, ap.category),
        'products', (select count(*) from public.products x where x.vendor_id = v.id),
        'orders', (select count(*) from public.orders o where o.vendor_id = v.id),
        'revenue_xcd', (select coalesce(sum(o.total_xcd), 0) from public.orders o where o.vendor_id = v.id and o.status <> 'cancelled'),
        'rename_pending', exists (select 1 from public.vendor_rename_requests rr where rr.vendor_id = v.id and rr.status = 'pending')) x
    from public.vendors v left join public.vendor_applications a on a.vendor_id = v.id left join public.vendor_admin_profile ap on ap.vendor_id = v.id
      left join auth.users u on u.id = v.owner_id left join public.profiles p on p.id = v.owner_id
    where (coalesce(p_status,'all') = 'all' or (p_status = 'sample' and v.is_sample) or v.status = p_status)
      and (tr = 'all' or v.tier = tr)
      and (pat is null or lower(v.name) like pat escape '\' or lower(coalesce(u.email,'')) like pat escape '\' or lower(coalesce(p.full_name,'')) like pat escape '\'
           or lower(v.location) like pat escape '\' or lower(coalesce(a.category, ap.category, '')) like pat escape '\'
           or public._vendor_number_matches(q, public._vendor_number(v.id)))),
  pg as (select * from f order by created_at desc, id limit lim offset off)
  select (select count(*) from f), coalesce((select jsonb_agg(x order by created_at desc, id) from pg), '[]'::jsonb) into total, rows;
  return jsonb_build_object('total', total, 'limit', lim, 'offset', off, 'rows', rows, 'counts', counts, 'hide_samples', public._ob_hide_samples());
end $$;

create or replace function public.admin_vend_get(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare base jsonb; v record; ap record; ck record; staff jsonb; prods jsonb; ords jsonb; hist jsonb; ren jsonb;
begin
  perform public._require_platform_admin();
  select * into v from public.vendors where id = p_vendor;
  if not found then raise exception 'Business not found'; end if;
  base := public.admin_app_get(p_vendor);
  select * into ap from public.vendor_admin_profile where vendor_id = p_vendor;
  select * into ck from public.vendor_checkout_settings where vendor_id = p_vendor;
  select coalesce(jsonb_agg(jsonb_build_object('user_id', m.user_id, 'email', u.email, 'name', p.full_name, 'role', m.role, 'status', m.status, 'since', m.created_at) order by m.created_at), '[]'::jsonb) into staff
    from public.vendor_members m left join auth.users u on u.id = m.user_id left join public.profiles p on p.id = m.user_id where m.vendor_id = p_vendor;
  select jsonb_build_object('total', count(*), 'active', count(*) filter (where active),
      'recent', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'price_xcd', r.price_xcd, 'active', r.active) order by r.created_at desc)
                          from (select * from public.products where vendor_id = p_vendor order by created_at desc limit 5) r), '[]'::jsonb)) into prods
    from public.products where vendor_id = p_vendor;
  select jsonb_build_object('count', count(*), 'revenue_xcd', coalesce(sum(total_xcd) filter (where status <> 'cancelled'), 0), 'last_order_at', max(created_at),
      'by_status', coalesce((select jsonb_object_agg(s.status, s.n) from (select status, count(*) n from public.orders where vendor_id = p_vendor group by status) s), '{}'::jsonb)) into ords
    from public.orders where vendor_id = p_vendor;
  select coalesce(jsonb_agg(jsonb_build_object('at', g.at, 'action', g.action, 'by', ua.email, 'details', g.details) order by g.at desc, g.id desc), '[]'::jsonb) into hist
    from (select * from public.audit_log where vendor_id = p_vendor and (action like 'onb\_%' or action like 'vend\_%' or action = 'tier_change_reason') order by at desc, id desc limit 60) g
    left join auth.users ua on ua.id = g.actor_id;
  select public._rename_req_json(r) into ren
    from public.vendor_rename_requests r where r.vendor_id = p_vendor and r.status = 'pending'
    order by r.created_at desc limit 1;
  return base || jsonb_build_object('vendor_number', public._vendor_number(v.id), 'category', coalesce(base->'application'->>'category', ap.category), 'admin_phone', coalesce(base->'application'->>'phone', ap.contact_phone),
    'admin_whatsapp', coalesce(base->'application'->>'whatsapp', ap.whatsapp), 'admin_notes', ap.admin_notes,
    'staff', staff, 'product_summary', prods, 'order_summary', ords, 'history', hist, 'rename_pending', ren,
    'storefronts', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'is_primary', s.is_primary, 'slug', s.slug, 'status', s.status)
                                              order by s.is_primary desc, s.position, s.created_at)
                               from public.storefronts s where s.vendor_id = p_vendor and s.status not in ('denied','cancelled')), '[]'::jsonb),
    'checkout', case when ck.vendor_id is null then null else jsonb_build_object('pickup_enabled', ck.pickup_enabled, 'delivery_enabled', ck.delivery_enabled, 'delivery_model', ck.delivery_model,
       'delivery_flat_fee', ck.delivery_flat_fee, 'free_over_xcd', ck.free_over_xcd, 'delivery_zones', ck.delivery_zones, 'vat_registered', ck.vat_registered,
       'vat_rate_pct', ck.vat_rate_pct, 'prices_include_tax', ck.prices_include_tax, 'vat_number', ck.vat_number, 'updated_at', ck.updated_at) end);
end $$;

create or replace function public.admin_app_list(p_q text default null, p_status text default 'all', p_limit int default 25, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare lim int := least(100, greatest(1, coalesce(p_limit, 25))); off int := greatest(0, coalesce(p_offset, 0));
  q text := nullif(btrim(coalesce(p_q, '')), ''); pat text; total int; rows jsonb; counts jsonb;
begin
  perform public._require_platform_admin();
  if coalesce(p_status, 'all') not in ('all','pending','changes_requested','approved','suspended','rejected','sample') then raise exception 'Unknown status filter'; end if;
  if q is not null and char_length(q) > 100 then raise exception 'Search text is too long'; end if;
  if q is not null then pat := '%' || replace(replace(replace(lower(q), '\', '\\'), '%', '\%'), '_', '\_') || '%'; end if;
  select jsonb_build_object('all', count(*), 'pending', count(*) filter (where status = 'pending'), 'changes_requested', count(*) filter (where status = 'changes_requested'),
      'approved', count(*) filter (where status = 'approved'), 'suspended', count(*) filter (where status = 'suspended'),
      'rejected', count(*) filter (where status = 'rejected'), 'sample', count(*) filter (where is_sample)) into counts from public.vendors;
  with f as (
    select v.id, v.created_at, coalesce(a.submitted_at, v.created_at) sub,
      jsonb_build_object('id', v.id, 'vendor_number', public._vendor_number(v.id), 'name', v.name, 'status', v.status, 'tier', v.tier, 'is_sample', v.is_sample, 'created_at', v.created_at,
        'owner_email', u.email, 'owner_name', p.full_name, 'island', a.island, 'area', a.area, 'category', a.category, 'requested_tier', a.requested_tier,
        'has_application', a.vendor_id is not null, 'submitted_at', a.submitted_at, 'resubmitted_at', a.resubmitted_at,
        'products', (select count(*) from public.products x where x.vendor_id = v.id)) x
    from public.vendors v left join public.vendor_applications a on a.vendor_id = v.id left join auth.users u on u.id = v.owner_id left join public.profiles p on p.id = v.owner_id
    where (coalesce(p_status,'all') = 'all' or (p_status = 'sample' and v.is_sample) or v.status = p_status)
      and (pat is null or lower(v.name) like pat escape '\' or lower(coalesce(u.email,'')) like pat escape '\' or lower(coalesce(p.full_name,'')) like pat escape '\'
           or lower(coalesce(a.contact_phone,'')) like pat escape '\' or lower(coalesce(a.area,'')) like pat escape '\'
           or public._vendor_number_matches(q, public._vendor_number(v.id)))),
  pg as (select * from f order by (case when (x->>'status') in ('pending','changes_requested') then 0 else 1 end), sub desc, id limit lim offset off)
  select (select count(*) from f), coalesce((select jsonb_agg(x order by (case when (x->>'status') in ('pending','changes_requested') then 0 else 1 end), sub desc, id) from pg), '[]'::jsonb)
    into total, rows;
  return jsonb_build_object('total', total, 'limit', lim, 'offset', off, 'rows', rows, 'counts', counts, 'hide_samples', public._ob_hide_samples());
end $$;

create or replace function public.admin_app_get(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v record; a record; u record; pr record; hist jsonb; pay text; ord int;
begin
  perform public._require_platform_admin();
  select * into v from public.vendors where id = p_vendor;
  if not found then raise exception 'Business not found'; end if;
  select * into a from public.vendor_applications where vendor_id = p_vendor;
  select email into u from auth.users where id = v.owner_id;
  select full_name, phone into pr from public.profiles where id = v.owner_id;
  select payment_info into pay from public.vendor_private where vendor_id = p_vendor;
  select count(*) into ord from public.orders where vendor_id = p_vendor;
  select coalesce(jsonb_agg(jsonb_build_object('at', g.at, 'action', g.action, 'by', ua.email, 'details', g.details) order by g.at desc, g.id desc), '[]'::jsonb) into hist
    from (select * from public.audit_log where vendor_id = p_vendor and action like 'onb\_%' order by at desc, id desc limit 50) g left join auth.users ua on ua.id = g.actor_id;
  return jsonb_build_object('id', v.id, 'vendor_number', public._vendor_number(v.id), 'name', v.name, 'description', v.description, 'location', v.location, 'status', v.status, 'status_reason', v.status_reason,
    'status_changed_at', v.status_changed_at, 'tier', v.tier, 'is_sample', v.is_sample, 'created_at', v.created_at, 'owner_id', v.owner_id,
    'owner_email', u.email, 'owner_name', pr.full_name, 'owner_phone', pr.phone, 'orders', ord,
    'products', (select count(*) from public.products x where x.vendor_id = p_vendor), 'active_products', (select count(*) from public.products x where x.vendor_id = p_vendor and x.active),
    'payment_info', pay,
    'application', case when a.vendor_id is null then null else jsonb_build_object('business_type', a.business_type, 'island', a.island, 'area', a.area, 'category', a.category,
      'phone', a.contact_phone, 'whatsapp', a.whatsapp, 'vat_registered', a.vat_registered, 'vat_number', a.vat_number, 'registration_number', a.registration_number,
      'offers_pickup', a.offers_pickup, 'offers_delivery', a.offers_delivery, 'requested_tier', a.requested_tier, 'terms_version', a.terms_version,
      'terms_accepted_at', a.terms_accepted_at, 'submitted_at', a.submitted_at, 'resubmitted_at', a.resubmitted_at, 'review_note', a.review_note, 'reviewed_at', a.reviewed_at) end,
    'history', hist);
end $$;

notify pgrst, 'reload schema';

-- Carriacou Connect v1.31 SECURITY: MINOR (LOW) FIXES L1, L3, L5, L6. Safe to run again.
-- Migration name to apply: security_lows_v1_31       (apply AFTER security_v1_31)
--
--   L1  vendors.logo_url must be empty or an address in our own product-images bucket (existing bad values are logged, then cleared).
--   L3  order_payments and order_pay_requests are no longer published to Realtime (the client only listens to notifications).
--   L5  EXECUTE removed from signed-out visitors (anon) on trigger functions and helper functions that public pages do not need.
--   L6  Shut down / close a business instead of deleting it: owner "Shut down my store" (status 'shutdown'), platform admin
--       reactivate or close for good (status 'deleted' + permanent vendor_archive snapshot + audit), no hard delete for owners,
--       trading history can never be wiped, business numbers are reserved forever. The admin Alerts list gets a MEDIUM notice
--       and every platform admin gets a bell notification when a store is shut down.
--
-- RUN ORDER (whole chain):  ... storefront_automotive.sql  ->  security_v1_31.sql  ->  security_lows_v1_31.sql   (this file is last).
-- Re-run it after re-running any of: vendor_onboarding.sql, vendor_rename.sql (admin lists, status check), staff.sql or any file that creates new
-- functions (their default EXECUTE grants come back until this file runs again), offline_payments.sql / order_pay_requests.sql (they now remove
-- the Realtime entry themselves).
-- Needs: security_v1_31.sql (security_alerts), vendor_onboarding.sql (status, _ob_op, _ob_reason, _notify), vendor_rename.sql (vendor_numbers),
--        staff.sql (_audit), realtime.sql (notifications). Nothing here changes a price, a wallet, an order or a vendor number.

-- =====================================================================================================
-- L1. vendors.logo_url may only point at OUR public image bucket (or be empty)
--     Clean first (a bad value is written to the audit log, then cleared), then add the check, so no existing business is blocked.
--     The app's logo upload (onboarding.js: storage.from('product-images').getPublicUrl) produces exactly this kind of address.
-- =====================================================================================================
do $$
declare r record;
begin
  for r in select v.id, v.logo_url from public.vendors v
            where v.logo_url is not null and v.logo_url <> ''
              and not (v.logo_url ~ '^https://zokmoxnzmyfxcpsrggaz\.supabase\.co/storage/v1/object/public/product-images/[^[:space:]<>"''()\\]+$')
  loop
    perform public._audit(r.id, 'vend_logo_url_cleared', null, jsonb_build_object('old_value', left(r.logo_url, 500), 'why', 'not an address in our own product-images bucket (security_lows_v1_31)'));
    update public.vendors set logo_url = null where id = r.id;
  end loop;
end $$;
alter table public.vendors drop constraint if exists vendors_logo_url_chk;
alter table public.vendors add constraint vendors_logo_url_chk
  check (logo_url is null or logo_url = '' or logo_url ~ '^https://zokmoxnzmyfxcpsrggaz\.supabase\.co/storage/v1/object/public/product-images/[^[:space:]<>"''()\\]+$');

-- =====================================================================================================
-- L3. Realtime: only notifications is published. (order_payments and order_pay_requests were added by earlier files; the client never
--     subscribes to them. offline_payments.sql and order_pay_requests.sql now take them out themselves when re-run.)
-- =====================================================================================================
do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime' and not puballtables) then
    foreach t in array array['order_payments', 'order_pay_requests'] loop
      if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
        execute format('alter publication supabase_realtime drop table public.%I', t);
      end if;
    end loop;
  end if;
end $$;

-- =====================================================================================================
-- L5. Helper functions: no EXECUTE for anon (or PUBLIC) where nothing public needs it.
--     KEPT for anon on purpose (row-level-security policies on publicly readable tables call them as the signed-out visitor):
--       _ob_customer_seen, _ob_has_product, _ob_hide_samples, _ob_member, _ob_orderable   (vendors / products visibility policies)
--       is_admin, vendor_perm, vendor_role                                                (policies on public tables)
--       tier_limit, tier_photo_limit, role_perms, perm_feature, pay_limits                (constants, no data)
--       look_contrast and _lk_* (pure colour maths; the storefront editor's contrast check is designed as callable by anyone; look_contrast needs the _lk_* helpers)
--     and the public storefront RPCs (shop_*, auto_page, building_page, foodstore_page, restaurant_menu, ...), which are meant for visitors.
--     pgcrypto functions that show up in public on the LOCAL build live in the "extensions" schema on Supabase and are not touched.
-- =====================================================================================================
-- @L5-BEGIN
do $$
declare r record; has_sr boolean := exists (select 1 from pg_roles where rolname = 'service_role');
begin
  -- trigger functions are never called by a person (a trigger does not need EXECUTE when it fires)
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.prokind = 'f' and p.prorettype = 'trigger'::regtype
              and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
  -- plain helpers: signed-in code may keep using them (policies and triggers run as the signed-in user), signed-out visitors may not
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.prokind = 'f'
              and p.proname = any (array['_next_cycle','_rs_fmt','_rs_diet_ok',
                                         '_adv_tier_ok','_std_tier_ok','_prem_tier_ok','_an_check','_gd_today'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
    if has_sr then execute format('grant execute on function %s to service_role', r.sig); end if;
  end loop;
end $$;
-- @L5-END
-- =====================================================================================================
-- L6. Shut down / close a business instead of deleting it
--     * New statuses: 'shutdown' (the OWNER switched the shop off) and 'deleted' (a PLATFORM ADMIN closed it for good).
--       Both are hidden from shoppers and search and take no new orders (the existing rule: only 'approved' is orderable).
--       Nothing is erased: products, orders, wallet, reviews and every log stay. Existing open orders stay visible to the shop and the
--       customer and can still be fulfilled, cancelled or refunded.
--     * Owners can no longer hard-delete a business (the vendors_delete policy is dropped and a trigger refuses a signed-in delete).
--       A business with trading history (orders, wallet ledger, gift cards, charges) cannot be removed from the database by anyone.
--     * Business numbers are never reused: vendor_numbers no longer cascades with the business row, and vendor_archive keeps a copy.
-- =====================================================================================================
alter table public.vendors drop constraint if exists vendors_status_chk;
alter table public.vendors add constraint vendors_status_chk
  check (status in ('pending','changes_requested','approved','suspended','rejected','shutdown','deleted'));

-- business numbers live on after the business row (reserved forever; the sequence never goes backwards)
do $$
declare c text;
begin
  for c in select con.conname from pg_constraint con
            where con.conrelid = 'public.vendor_numbers'::regclass and con.contype = 'f' and con.confrelid = 'public.vendors'::regclass
  loop
    execute format('alter table public.vendor_numbers drop constraint %I', c);
  end loop;
end $$;

-- the alert list also carries store shutdown notices (medium severity)
alter table public.security_alerts drop constraint if exists security_alerts_kind_check;
alter table public.security_alerts add constraint security_alerts_kind_check check (kind in ('order_throttle', 'store_shutdown'));

-- ---------- the archive: one permanent snapshot per closed business (append-only, no client access) ----------
create table if not exists public.vendor_archive (
  id             bigint generated always as identity primary key,
  event          text not null check (event in ('deleted', 'row_removed')),
  vendor_id      uuid not null,                       -- deliberately not a foreign key: the archive outlives the business row
  vendor_number  text,
  name           text not null,
  owner_id       uuid,
  owner_email    text,
  owner_name     text,
  status_before  text,
  tier           text,
  business_created_at timestamptz,
  closed_at      timestamptz not null default now(),
  closed_by      uuid,
  reason         text check (reason is null or char_length(reason) <= 300),
  orders_total   integer not null default 0,
  orders_open    integer not null default 0,
  revenue_xcd    numeric not null default 0,
  products_total integer not null default 0,
  wallet_cents   bigint,
  snapshot       jsonb not null default '{}'::jsonb
);
create unique index if not exists vendor_archive_deleted_uq on public.vendor_archive(vendor_id) where event = 'deleted';
create index if not exists vendor_archive_vendor_idx on public.vendor_archive(vendor_id);
create index if not exists vendor_archive_number_idx on public.vendor_archive(vendor_number);
alter table public.vendor_archive enable row level security;
revoke all on public.vendor_archive from public, anon, authenticated;
create or replace function public.vendor_archive_immutable() returns trigger language plpgsql as $$
begin raise exception 'The business archive is append-only'; end $$;
revoke all on function public.vendor_archive_immutable() from public, anon, authenticated;
drop trigger if exists trg_vendor_archive_immutable on public.vendor_archive;
create trigger trg_vendor_archive_immutable before update or delete on public.vendor_archive for each row execute function public.vendor_archive_immutable();
drop trigger if exists trg_vendor_archive_no_truncate on public.vendor_archive;
create trigger trg_vendor_archive_no_truncate before truncate on public.vendor_archive for each statement execute function public.vendor_archive_immutable();

-- a full snapshot of a business, for the archive
create or replace function public._vendor_snapshot(p_vendor uuid, p_event text, p_reason text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; oe text; onm text; ot int; oo int; rev numeric; pt int; wal bigint;
begin
  select * into v from public.vendors where id = p_vendor;
  if not found then return; end if;
  select email into oe from auth.users where id = v.owner_id;
  select full_name into onm from public.profiles where id = v.owner_id;
  select count(*)::int, count(*) filter (where status not in ('completed', 'cancelled'))::int, coalesce(sum(total_xcd) filter (where status <> 'cancelled'), 0)
    into ot, oo, rev from public.orders where vendor_id = p_vendor;
  select count(*)::int into pt from public.products where vendor_id = p_vendor;
  if to_regprocedure('public._funds_bal(uuid)') is not null then wal := public._funds_bal(p_vendor); end if;
  insert into public.vendor_archive(event, vendor_id, vendor_number, name, owner_id, owner_email, owner_name, status_before, tier, business_created_at,
                                    closed_by, reason, orders_total, orders_open, revenue_xcd, products_total, wallet_cents, snapshot)
  values (p_event, p_vendor, (select n.vendor_number from public.vendor_numbers n where n.vendor_id = p_vendor), v.name, v.owner_id, oe, onm, v.status, v.tier, v.created_at,
          auth.uid(), p_reason, ot, oo, rev, pt, wal, to_jsonb(v));
end $$;
revoke all on function public._vendor_snapshot(uuid, text, text) from public, anon, authenticated;

-- ---------- nobody can wipe a business ----------
drop policy if exists vendors_delete on public.vendors;
revoke delete on public.vendors from anon, authenticated;
create or replace function public.trg_vendors_delete_guard() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare t text; n bigint;
begin
  if auth.uid() is not null then
    raise exception 'A business cannot be deleted from the app. The owner can shut it down; a platform admin can close it for good. The history is always kept.';
  end if;
  -- trading history (money and orders) is never wiped, whoever asks (SQL editor included)
  foreach t in array array['orders', 'pay_requests', 'vendor_funds_ledger', 'vendor_sub_credit_ledger', 'shop_gift_cards'] loop
    if to_regclass('public.' || t) is not null then
      execute format('select count(*) from public.%I where vendor_id = $1', t) into n using old.id;
      if n > 0 then
        raise exception 'This business has trading history (% in %) and cannot be deleted. Shut it down or close it instead; nothing is erased.', n, t;
      end if;
    end if;
  end loop;
  perform public._vendor_snapshot(old.id, 'row_removed', 'row removed from the database');
  return old;
end $$;
revoke all on function public.trg_vendors_delete_guard() from public, anon, authenticated;
drop trigger if exists trg_vendors_delete_guard on public.vendors;
create trigger trg_vendors_delete_guard before delete on public.vendors for each row execute function public.trg_vendors_delete_guard();

-- ---------- owner: shut down my store ----------
create or replace function public.vendor_shutdown_preview(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v public.vendors;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select * into v from public.vendors where id = p_vendor;
  if not found or v.owner_id is distinct from auth.uid() then raise exception 'Only the owner of the business can shut it down'; end if;
  return jsonb_build_object('name', v.name, 'status', v.status,
    'open_orders', (select count(*)::int from public.orders o where o.vendor_id = p_vendor and o.status not in ('completed', 'cancelled')));
end $$;

create or replace function public.vendor_shutdown(p_vendor uuid, p_confirm text, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; rs text := nullif(btrim(coalesce(p_reason, '')), ''); oo int; onm text; oe text; vnum text; aid uuid; body text;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select * into v from public.vendors where id = p_vendor for update;
  if not found or v.owner_id is distinct from auth.uid() then raise exception 'Only the owner of the business can shut it down'; end if;
  if v.status = 'shutdown' then raise exception 'This store is already shut down. Contact Carriacou Connect if you want it reopened.'; end if;
  if v.status <> 'approved' then raise exception 'Only an approved, open store can be shut down (this one is %)', v.status; end if;
  if lower(btrim(coalesce(p_confirm, ''))) <> lower(btrim(v.name)) then raise exception 'Type the exact business name to confirm the shutdown'; end if;
  if rs is not null and char_length(rs) > 300 then raise exception 'The reason is too long (max 300 characters)'; end if;
  select count(*)::int into oo from public.orders o where o.vendor_id = p_vendor and o.status not in ('completed', 'cancelled');
  select full_name into onm from public.profiles where id = v.owner_id;
  select email into oe from auth.users where id = v.owner_id;
  vnum := (select n.vendor_number from public.vendor_numbers n where n.vendor_id = p_vendor);
  perform public._ob_op(true);
  update public.vendors set status = 'shutdown', status_reason = rs, status_changed_at = now(), status_changed_by = auth.uid() where id = p_vendor;
  perform public._ob_op(false);
  perform public._audit(p_vendor, 'vend_shutdown', v.owner_id, jsonb_build_object('reason', rs, 'from', v.status, 'to', 'shutdown', 'open_orders', oo));
  perform public._notify('vendor_shutdown', v.owner_id, p_vendor, jsonb_build_object('name', v.name, 'reason', rs, 'open_orders', oo));
  -- one open MEDIUM notice per business in the admin Alerts list (a repeat only raises its counter) plus a bell for every platform admin
  insert into public.security_alerts(kind, severity, vendor_id, vendor_name, details)
  values ('store_shutdown', 'medium', p_vendor, v.name,
          jsonb_build_object('reason', rs, 'open_orders', oo, 'owner_name', onm, 'owner_email', oe, 'vendor_number', vnum, 'shutdown_at', now()))
  on conflict (kind, vendor_id) where status = 'open'
  do update set blocked_count = public.security_alerts.blocked_count + 1, last_seen = now(), vendor_name = excluded.vendor_name, details = excluded.details
  returning id into aid;
  body := left(v.name || ' (' || coalesce(vnum, 'no number') || ') was shut down by its owner' || case when rs is not null then ': ' || rs else '' end
               || '. Open orders: ' || oo || '. Open Alerts to review, reactivate or close it.', 300);
  insert into public.notifications(user_id, kind, title, body, link, ref_type, ref_id, vendor_id)
    select p.id, 'store_shutdown', left('Store shut down: ' || v.name, 160), body, 'admin.html#security', 'vendor', p_vendor, p_vendor
      from public.profiles p where p.role = 'admin';
  update public.security_alerts set notified_at = now() where id = aid;
  return jsonb_build_object('ok', true, 'status', 'shutdown', 'open_orders', oo);
end $$;

-- ---------- platform admin: reactivate / close for good / read the archive ----------
create or replace function public.admin_vendor_reactivate(p_vendor uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; rs text;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'Platform admin only'; end if;
  rs := public._ob_reason(p_reason, true);
  select * into v from public.vendors where id = p_vendor for update;
  if not found then raise exception 'Business not found'; end if;
  if v.status <> 'shutdown' then raise exception 'Only a shut-down store can be reactivated (this one is %)', v.status; end if;
  perform public._ob_op(true);
  update public.vendors set status = 'approved', status_reason = null, status_changed_at = now(), status_changed_by = auth.uid() where id = p_vendor;
  perform public._ob_op(false);
  perform public._audit(p_vendor, 'vend_reactivated', v.owner_id, jsonb_build_object('reason', rs, 'from', v.status, 'to', 'approved'));
  perform public._notify('vendor_reactivated', v.owner_id, p_vendor, jsonb_build_object('name', v.name, 'reason', rs));
  update public.security_alerts set status = 'acknowledged', ack_by = auth.uid(), ack_at = now(), ack_note = left('Reactivated: ' || rs, 300)
   where kind = 'store_shutdown' and vendor_id = p_vendor and status = 'open';
  insert into public.notifications(user_id, kind, title, body, link, ref_type, ref_id, vendor_id)
    values (v.owner_id, 'store_reactivated', left(v.name || ' is open again', 160), 'Carriacou Connect reopened your store.', 'dashboard-vendor.html', 'vendor', p_vendor, p_vendor);
  return jsonb_build_object('ok', true, 'status', 'approved');
end $$;

create or replace function public.admin_vendor_delete(p_vendor uuid, p_confirm text, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; rs text; oo int; vnum text;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'Platform admin only'; end if;
  rs := public._ob_reason(p_reason, true);
  select * into v from public.vendors where id = p_vendor for update;
  if not found then raise exception 'Business not found'; end if;
  if v.status = 'deleted' then raise exception 'This business is already closed'; end if;
  if v.status = 'approved' then raise exception 'An open store cannot be closed. It must be shut down by its owner or suspended first.'; end if;
  if lower(btrim(coalesce(p_confirm, ''))) <> lower(btrim(v.name)) then raise exception 'Type the exact business name to confirm'; end if;
  select count(*)::int into oo from public.orders o where o.vendor_id = p_vendor and o.status not in ('completed', 'cancelled');
  if oo > 0 then raise exception 'This business still has % open order(s). Ask the shop to finish or cancel them first.', oo; end if;
  vnum := (select n.vendor_number from public.vendor_numbers n where n.vendor_id = p_vendor);
  perform public._vendor_snapshot(p_vendor, 'deleted', rs);
  perform public._ob_op(true);
  update public.vendors set status = 'deleted', status_reason = rs, status_changed_at = now(), status_changed_by = auth.uid() where id = p_vendor;
  perform public._ob_op(false);
  perform public._audit(p_vendor, 'vend_deleted', v.owner_id, jsonb_build_object('reason', rs, 'from', v.status, 'to', 'deleted', 'vendor_number', vnum, 'name', v.name,
          'orders', (select count(*) from public.orders where vendor_id = p_vendor), 'created_at', v.created_at));
  perform public._notify('vendor_deleted', v.owner_id, p_vendor, jsonb_build_object('name', v.name, 'reason', rs));
  update public.security_alerts set status = 'acknowledged', ack_by = auth.uid(), ack_at = now(), ack_note = left('Closed: ' || rs, 300)
   where kind = 'store_shutdown' and vendor_id = p_vendor and status = 'open';
  insert into public.notifications(user_id, kind, title, body, link, ref_type, ref_id, vendor_id)
    values (v.owner_id, 'store_closed', left(v.name || ' was closed', 160), 'Carriacou Connect closed this business. Your order history is kept.', 'dashboard-vendor.html', 'vendor', p_vendor, p_vendor);
  return jsonb_build_object('ok', true, 'status', 'deleted', 'vendor_number', vnum);
end $$;

create or replace function public.admin_vendor_archive_list(p_limit int default 25, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'Platform admin only'; end if;
  return jsonb_build_object('total', (select count(*) from public.vendor_archive),
    'rows', coalesce((select jsonb_agg(x order by (x->>'id')::bigint desc) from (
       select jsonb_build_object('id', a.id, 'event', a.event, 'vendor_id', a.vendor_id, 'vendor_number', a.vendor_number, 'name', a.name, 'owner_email', a.owner_email,
         'owner_name', a.owner_name, 'status_before', a.status_before, 'tier', a.tier, 'business_created_at', a.business_created_at, 'closed_at', a.closed_at,
         'reason', a.reason, 'orders_total', a.orders_total, 'orders_open', a.orders_open, 'revenue_xcd', a.revenue_xcd, 'products_total', a.products_total, 'wallet_cents', a.wallet_cents) x
         from public.vendor_archive a order by a.id desc limit least(100, greatest(1, coalesce(p_limit, 25))) offset greatest(0, coalesce(p_offset, 0))) s), '[]'::jsonb));
end $$;

revoke all on function public.vendor_shutdown_preview(uuid), public.vendor_shutdown(uuid, text, text), public.admin_vendor_reactivate(uuid, text),
  public.admin_vendor_delete(uuid, text, text), public.admin_vendor_archive_list(int, int) from public, anon;
grant execute on function public.vendor_shutdown_preview(uuid), public.vendor_shutdown(uuid, text, text), public.admin_vendor_reactivate(uuid, text),
  public.admin_vendor_delete(uuid, text, text), public.admin_vendor_archive_list(int, int) to authenticated;

-- ---------- the admin Alerts list: now also shows store shutdown notices ----------
create or replace function public.admin_security_alerts(p_status text default 'open') returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'Admin only'; end if;
  if coalesce(p_status, 'open') not in ('open', 'acknowledged', 'all') then raise exception 'Unknown status'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', a.id, 'kind', a.kind, 'severity', a.severity, 'vendor_id', a.vendor_id, 'vendor_name', coalesce(v.name, a.vendor_name),
      'vendor_number', (select n.vendor_number from public.vendor_numbers n where n.vendor_id = a.vendor_id),
      'vendor_status', v.status,
      'status', a.status, 'blocked_count', a.blocked_count, 'first_seen', a.first_seen, 'last_seen', a.last_seen,
      'customers', (select count(distinct l.user_id) from public.order_throttle_log l where l.vendor_id = a.vendor_id and l.blocked_at >= a.first_seen),
      'open_orders_now', case when a.kind = 'store_shutdown' then (select count(*)::int from public.orders o where o.vendor_id = a.vendor_id and o.status not in ('completed', 'cancelled')) end,
      'details', a.details, 'ack_at', a.ack_at, 'ack_note', a.ack_note,
      'ack_by_name', (select p.full_name from public.profiles p where p.id = a.ack_by))
      order by (a.status = 'open') desc, (a.severity = 'high') desc, a.last_seen desc)
    from public.security_alerts a left join public.vendors v on v.id = a.vendor_id
    where coalesce(p_status, 'open') = 'all' or a.status = coalesce(p_status, 'open')), '[]'::jsonb);
end $$;
-- ---------- admin Vendors and Applications lists: understand the two new statuses (copies of the vendor_rename.sql versions + shutdown/deleted) ----------

create or replace function public.admin_vend_list(p_q text default null, p_status text default 'all', p_tier text default 'all', p_limit int default 25, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare lim int := least(100, greatest(1, coalesce(p_limit, 25))); off int := greatest(0, coalesce(p_offset, 0));
  q text := nullif(btrim(coalesce(p_q, '')), ''); pat text; total int; rows jsonb; counts jsonb; tr text := coalesce(nullif(p_tier, ''), 'all');
begin
  perform public._require_platform_admin();
  if coalesce(p_status, 'all') not in ('all','pending','changes_requested','approved','suspended','rejected','shutdown','deleted','sample') then raise exception 'Unknown status filter'; end if;
  if tr <> 'all' and not exists (select 1 from public.tier_limits where tier = tr) then raise exception 'Unknown plan filter'; end if;
  if q is not null and char_length(q) > 100 then raise exception 'Search text is too long'; end if;
  if q is not null then pat := '%' || replace(replace(replace(lower(q), '\', '\\'), '%', '\%'), '_', '\_') || '%'; end if;
  select jsonb_build_object('all', count(*), 'pending', count(*) filter (where status = 'pending'), 'changes_requested', count(*) filter (where status = 'changes_requested'),
      'approved', count(*) filter (where status = 'approved'), 'suspended', count(*) filter (where status = 'suspended'),
      'rejected', count(*) filter (where status = 'rejected'), 'shutdown', count(*) filter (where status = 'shutdown'), 'deleted', count(*) filter (where status = 'deleted'), 'sample', count(*) filter (where is_sample)) into counts from public.vendors;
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

create or replace function public.admin_app_list(p_q text default null, p_status text default 'all', p_limit int default 25, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare lim int := least(100, greatest(1, coalesce(p_limit, 25))); off int := greatest(0, coalesce(p_offset, 0));
  q text := nullif(btrim(coalesce(p_q, '')), ''); pat text; total int; rows jsonb; counts jsonb;
begin
  perform public._require_platform_admin();
  if coalesce(p_status, 'all') not in ('all','pending','changes_requested','approved','suspended','rejected','shutdown','deleted','sample') then raise exception 'Unknown status filter'; end if;
  if q is not null and char_length(q) > 100 then raise exception 'Search text is too long'; end if;
  if q is not null then pat := '%' || replace(replace(replace(lower(q), '\', '\\'), '%', '\%'), '_', '\_') || '%'; end if;
  select jsonb_build_object('all', count(*), 'pending', count(*) filter (where status = 'pending'), 'changes_requested', count(*) filter (where status = 'changes_requested'),
      'approved', count(*) filter (where status = 'approved'), 'suspended', count(*) filter (where status = 'suspended'),
      'rejected', count(*) filter (where status = 'rejected'), 'shutdown', count(*) filter (where status = 'shutdown'), 'deleted', count(*) filter (where status = 'deleted'), 'sample', count(*) filter (where is_sample)) into counts from public.vendors;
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

-- (grants of these two functions are unchanged: create or replace keeps them)

notify pgrst, 'reload schema';

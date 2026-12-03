-- Carriacou Connect v1.31 SECURITY FIXES (Security_Review M2 and M3). Safe to run again.
-- Migration name to apply: security_v1_31
--
--   M2  Order throttle: at most 10 orders per 10 minutes TOTAL per vendor (all customers combined). Checked inside place_order,
--       place_order_plan and place_order_with_code (and so place_order_v2 and everything built on them), with a BEFORE INSERT trigger
--       on orders as a last line of defence. A blocked order returns a friendly message (no stack trace), is LOGGED
--       (order_throttle_log) and raises ONE open HIGH alert per vendor (security_alerts) with a counter, plus a bell notification
--       to every platform admin. The admin sees and acknowledges alerts in Admin Panel > Security alerts.
--   M3  Storage: only a vendor owner / team member with products_edit (or an applicant uploading a logo) may write to the
--       product-images bucket. Plain customers are refused. Public read and existing objects are not touched.
--
-- RUN ORDER: this file goes LAST (after storefront_automotive.sql). It re-defines place_order, place_order_plan and
-- place_order_with_code from the current versions. If you ever re-run any of these files, run security_v1_31.sql again afterwards:
--   orders.sql, tax_delivery.sql, standard_analytics.sql, storefront_options.sql, storefront_foodstore.sql, storefront_building.sql,
--   storefront_automotive.sql  (place_order / place_order_plan / place_order_with_code)   and   storage.sql, photos.sql (storage policies).
-- It needs: realtime.sql (notifications), staff.sql (_audit, vendor_perm), vendor_rename.sql (vendor_numbers), vendor_onboarding.sql.
-- Nothing here changes a price, a wallet or an existing order. Existing objects in Storage are not touched.

-- =====================================================================================================
-- 1. Tables (RLS on, no client grants: reached only through the functions below)
-- =====================================================================================================
create table if not exists public.security_alerts (
  id            uuid primary key default gen_random_uuid(),
  kind          text not null check (kind in ('order_throttle')),
  severity      text not null default 'high' check (severity in ('low','medium','high','critical')),
  vendor_id     uuid not null,                        -- deliberately not a foreign key: the alert outlives a deleted shop
  vendor_name   text,
  status        text not null default 'open' check (status in ('open','acknowledged')),
  blocked_count integer not null default 1,
  first_seen    timestamptz not null default now(),
  last_seen     timestamptz not null default now(),
  notified_at   timestamptz,
  ack_by        uuid,
  ack_at        timestamptz,
  ack_note      text check (ack_note is null or char_length(ack_note) <= 300),
  details       jsonb not null default '{}'::jsonb
);
-- one OPEN alert per kind and vendor: later blocked orders raise its counter instead of creating another alert
create unique index if not exists security_alerts_open_uq on public.security_alerts(kind, vendor_id) where status = 'open';
create index if not exists security_alerts_seen_idx on public.security_alerts(last_seen desc);

create table if not exists public.order_throttle_log (
  id               bigint generated always as identity primary key,
  vendor_id        uuid not null,
  user_id          uuid,
  blocked_at       timestamptz not null default now(),
  orders_in_window integer not null
);
create index if not exists order_throttle_log_vendor_idx on public.order_throttle_log(vendor_id, blocked_at desc);
create index if not exists order_throttle_log_at_idx on public.order_throttle_log(blocked_at);
create index if not exists orders_vendor_created_idx on public.orders(vendor_id, created_at desc);

alter table public.security_alerts enable row level security;
alter table public.order_throttle_log enable row level security;
revoke all on public.security_alerts, public.order_throttle_log from public, anon, authenticated;

-- =====================================================================================================
-- 2. The throttle
-- =====================================================================================================
create or replace function public._order_throttle_limits(out max_orders integer, out window_min integer)
language sql immutable set search_path = public, pg_temp as $$ select 10, 10 $$;
revoke all on function public._order_throttle_limits() from public, anon, authenticated;

-- the shops a cart touches (array of {product_id, ...} or an object {product_id: qty}); malformed lines are ignored here
-- (place_order itself rejects them). Sorted, so every caller takes the vendor locks in the same order.
create or replace function public._order_throttle_vendors(p_cart jsonb) returns uuid[]
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(array_agg(distinct p.vendor_id order by p.vendor_id), '{}'::uuid[])
    from public.products p
   where p.id in (
     select case when k ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then k::uuid end
       from (
         select e->>'product_id' as k from jsonb_array_elements(case when jsonb_typeof(p_cart) = 'array' then p_cart else '[]'::jsonb end) e
         union all
         select o.key from jsonb_each(case when jsonb_typeof(p_cart) = 'object' then p_cart else '{}'::jsonb end) o
       ) s where k is not null) $$;
revoke all on function public._order_throttle_vendors(jsonb) from public, anon, authenticated;

-- records a blocked order: log row (capped so a flood cannot fill the table), ONE open HIGH alert per vendor with a counter,
-- and a bell notification to the platform admins when the alert is new (or has not been announced for an hour).
create or replace function public._order_throttle_record(p_vendor uuid, p_vendor_name text, p_user uuid, p_n integer) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare lim record; aid uuid; nat timestamptz; cnt integer; notify_now boolean := false; body text;
begin
  select * into lim from public._order_throttle_limits();
  if (select count(*) from public.order_throttle_log l where l.vendor_id = p_vendor and l.blocked_at > now() - interval '1 hour') < 200 then
    insert into public.order_throttle_log(vendor_id, user_id, orders_in_window) values (p_vendor, p_user, p_n);
  end if;
  delete from public.order_throttle_log where id in (select id from public.order_throttle_log where blocked_at < now() - interval '90 days' limit 100);
  update public.security_alerts a set blocked_count = a.blocked_count + 1, last_seen = now(), vendor_name = coalesce(p_vendor_name, a.vendor_name)
   where a.kind = 'order_throttle' and a.vendor_id = p_vendor and a.status = 'open'
   returning a.id, a.notified_at, a.blocked_count into aid, nat, cnt;
  if aid is null then
    insert into public.security_alerts(kind, severity, vendor_id, vendor_name, details)
    values ('order_throttle', 'high', p_vendor, p_vendor_name, jsonb_build_object('max_orders', lim.max_orders, 'window_minutes', lim.window_min))
    returning id, blocked_count into aid, cnt;
    notify_now := true;
  elsif nat is null or nat < now() - interval '1 hour' then
    notify_now := true;
  end if;
  if notify_now then
    body := left(coalesce(p_vendor_name, 'A shop') || ' reached ' || lim.max_orders || ' orders in ' || lim.window_min || ' minutes, so new orders were refused. '
            || cnt || ' blocked so far. Open Security alerts to review.', 300);
    insert into public.notifications(user_id, kind, title, body, link, ref_type, ref_id, vendor_id)
      select p.id, 'security_alert', 'HIGH: order flood blocked', body, 'admin.html#security', 'vendor', p_vendor, p_vendor
        from public.profiles p where p.role = 'admin';
    update public.security_alerts set notified_at = now() where id = aid;
  end if;
end $$;
revoke all on function public._order_throttle_record(uuid, text, uuid, integer) from public, anon, authenticated;

-- the check every order path calls BEFORE it creates anything. Returns NULL when the order may go ahead, or the error object
-- ({"error": friendly text, "throttled": true}) when a shop in the cart is over the limit. It RETURNS the error (instead of raising) so that
-- the log row and the alert are committed; a raise would roll them back. When called from inside a quote or catering acceptance
-- (cc.auto_quote / cc.building_quote / cc.catering set) it RAISES instead, so the caller can never mark a quote as ordered with no order.
-- The per-vendor advisory lock is held to the end of the transaction, so two simultaneous orders cannot both slip in under the limit.
create or replace function public._order_throttle_check(p_cart jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare lim record; vs uuid[]; v uuid; n integer; vname text; msg text; nested boolean;
begin
  select * into lim from public._order_throttle_limits();
  vs := public._order_throttle_vendors(p_cart);
  if vs is null or array_length(vs, 1) is null then return null; end if;
  foreach v in array vs loop
    perform pg_advisory_xact_lock(hashtextextended('cc_order_throttle:' || v::text, 0));
    select count(*) into n from public.orders o
     where o.vendor_id = v and o.created_at > clock_timestamp() - make_interval(mins => lim.window_min);
    if n >= lim.max_orders then
      select name into vname from public.vendors where id = v;
      msg := coalesce(vname, 'This shop') || ' is very busy right now and cannot take more orders for a few minutes. Please try again in a few minutes.';
      nested := coalesce(nullif(current_setting('cc.auto_quote', true), ''), nullif(current_setting('cc.building_quote', true), ''),
                         nullif(current_setting('cc.catering', true), '')) is not null;
      if nested then raise exception 'ORDER_THROTTLE: %', msg; end if;
      perform public._order_throttle_record(v, vname, auth.uid(), n);
      return jsonb_build_object('error', msg, 'throttled', true, 'retry_minutes', lim.window_min);
    end if;
  end loop;
  return null;
end $$;
revoke all on function public._order_throttle_check(jsonb) from public, anon, authenticated;

-- last line of defence: whatever path inserts an order for a signed-in customer, the 11th in 10 minutes is refused.
-- (Sessions with no signed-in user, i.e. the SQL editor, migrations and seed scripts, are not throttled.)
create or replace function public.orders_throttle_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare lim record; n integer;
begin
  if auth.uid() is null then return new; end if;
  select * into lim from public._order_throttle_limits();
  perform pg_advisory_xact_lock(hashtextextended('cc_order_throttle:' || new.vendor_id::text, 0));
  select count(*) into n from public.orders o
   where o.vendor_id = new.vendor_id and o.created_at > clock_timestamp() - make_interval(mins => lim.window_min);
  if n >= lim.max_orders then
    raise exception 'ORDER_THROTTLE: This shop is very busy right now and cannot take more orders for a few minutes. Please try again in a few minutes.';
  end if;
  return new;
end $$;
revoke all on function public.orders_throttle_trg() from public, anon, authenticated;
drop trigger if exists orders_throttle on public.orders;
create trigger orders_throttle before insert on public.orders for each row execute function public.orders_throttle_trg();

-- =====================================================================================================
-- 3. Admin: Security alerts (platform admin only)
-- =====================================================================================================
create or replace function public.admin_security_alerts(p_status text default 'open') returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'Admin only'; end if;
  if coalesce(p_status, 'open') not in ('open', 'acknowledged', 'all') then raise exception 'Unknown status'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', a.id, 'kind', a.kind, 'severity', a.severity, 'vendor_id', a.vendor_id, 'vendor_name', coalesce(v.name, a.vendor_name),
      'vendor_number', (select n.vendor_number from public.vendor_numbers n where n.vendor_id = a.vendor_id),
      'status', a.status, 'blocked_count', a.blocked_count, 'first_seen', a.first_seen, 'last_seen', a.last_seen,
      'customers', (select count(distinct l.user_id) from public.order_throttle_log l where l.vendor_id = a.vendor_id and l.blocked_at >= a.first_seen),
      'details', a.details, 'ack_at', a.ack_at, 'ack_note', a.ack_note,
      'ack_by_name', (select p.full_name from public.profiles p where p.id = a.ack_by))
      order by (a.status = 'open') desc, a.last_seen desc)
    from public.security_alerts a left join public.vendors v on v.id = a.vendor_id
    where coalesce(p_status, 'open') = 'all' or a.status = coalesce(p_status, 'open')), '[]'::jsonb);
end $$;

create or replace function public.admin_security_open_count() returns integer
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'Admin only'; end if;
  return (select count(*)::int from public.security_alerts where status = 'open');
end $$;

create or replace function public.admin_security_alert_ack(p_id uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.security_alerts;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'Admin only'; end if;
  if char_length(coalesce(p_note, '')) > 300 then raise exception 'Note is too long (300 characters)'; end if;
  select * into a from public.security_alerts where id = p_id for update;
  if not found then raise exception 'That alert was not found'; end if;
  if a.status = 'acknowledged' then return jsonb_build_object('id', a.id, 'status', a.status); end if;
  update public.security_alerts set status = 'acknowledged', ack_by = auth.uid(), ack_at = now(), ack_note = nullif(btrim(coalesce(p_note, '')), '')
   where id = p_id;
  perform public._audit(a.vendor_id, 'security_alert_ack', null, jsonb_build_object('alert_id', a.id, 'kind', a.kind, 'blocked_count', a.blocked_count));
  return jsonb_build_object('id', a.id, 'status', 'acknowledged');
end $$;
revoke all on function public.admin_security_alerts(text), public.admin_security_open_count(), public.admin_security_alert_ack(uuid, text) from public, anon;
grant execute on function public.admin_security_alerts(text), public.admin_security_open_count(), public.admin_security_alert_ack(uuid, text) to authenticated;

-- =====================================================================================================
-- 4. M3: Storage. Only people who run a shop may write to the product-images bucket.
--    * a vendor owner, or a team member with products_edit, of a shop that is not an open application, writing into the OWNER's folder  <owner uid>/...
--    * a vendor APPLICANT (their business is pending / changes requested / rejected: the states in which apply.html lets them edit)
--      writing their logo into their own folder, named  <uid>/logo-<number>.<jpg|png|webp>  (that is what onboarding.js uploads)
--    A plain customer account is refused. Public read is unchanged and no existing object is touched.
--    Skipped automatically if Storage is not set up (run storage.sql first, then this file again).
-- =====================================================================================================
do $$
begin
  if to_regclass('storage.objects') is null then
    raise notice 'storage.objects not found: skipping storage policies (run storage.sql first, then this file again)';
    return;
  end if;
  execute 'drop policy if exists "product-images owner insert" on storage.objects';
  execute $p$create policy "product-images owner insert" on storage.objects for insert to authenticated
    with check (bucket_id = 'product-images' and (
      exists (select 1 from public.vendors v where v.owner_id::text = (storage.foldername(objects.name))[1] and v.status not in ('pending','changes_requested','rejected') and public.vendor_perm(v.id, 'products_edit'))
      or (objects.name ~ ('^' || auth.uid()::text || '/logo-[0-9]+\.(jpg|png|webp)$')
          and exists (select 1 from public.vendors v where v.owner_id = auth.uid() and v.status in ('pending','changes_requested','rejected')))))$p$;
  execute 'drop policy if exists "product-images owner update" on storage.objects';
  execute $p$create policy "product-images owner update" on storage.objects for update to authenticated
    using (bucket_id = 'product-images' and (
      exists (select 1 from public.vendors v where v.owner_id::text = (storage.foldername(objects.name))[1] and v.status not in ('pending','changes_requested','rejected') and public.vendor_perm(v.id, 'products_edit'))
      or (objects.name ~ ('^' || auth.uid()::text || '/logo-[0-9]+\.(jpg|png|webp)$')
          and exists (select 1 from public.vendors v where v.owner_id = auth.uid() and v.status in ('pending','changes_requested','rejected')))))
    with check (bucket_id = 'product-images' and (
      exists (select 1 from public.vendors v where v.owner_id::text = (storage.foldername(objects.name))[1] and v.status not in ('pending','changes_requested','rejected') and public.vendor_perm(v.id, 'products_edit'))
      or (objects.name ~ ('^' || auth.uid()::text || '/logo-[0-9]+\.(jpg|png|webp)$')
          and exists (select 1 from public.vendors v where v.owner_id = auth.uid() and v.status in ('pending','changes_requested','rejected')))))$p$;
  execute 'drop policy if exists "product-images owner delete" on storage.objects';
  execute $p$create policy "product-images owner delete" on storage.objects for delete to authenticated
    using (bucket_id = 'product-images' and (
      exists (select 1 from public.vendors v where v.owner_id::text = (storage.foldername(objects.name))[1] and v.status not in ('pending','changes_requested','rejected') and public.vendor_perm(v.id, 'products_edit'))
      or (objects.name ~ ('^' || auth.uid()::text || '/logo-[0-9]+\.(jpg|png|webp)$')
          and exists (select 1 from public.vendors v where v.owner_id = auth.uid() and v.status in ('pending','changes_requested','rejected')))))$p$;
end $$;

-- =====================================================================================================
-- 5. M2: the three order entry points, re-created from their current versions with the throttle check added.
--    (place_order_v2 and the quote / catering acceptances call these, so they are covered too.)
-- =====================================================================================================
create or replace function public.place_order(
  p_cart jsonb, p_fulfilment text, p_contact_phone text,
  p_delivery_address text default null, p_notes text default null, p_contact_name text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  thr jsonb;
  ph text := btrim(coalesce(p_contact_phone,''));
  addr text := nullif(btrim(coalesce(p_delivery_address,'')),'');
  nts text := nullif(btrim(coalesce(p_notes,'')),'');
  cname text := nullif(btrim(coalesce(p_contact_name,'')),'');
  el jsonb; k text; v jsonb; pid uuid; q integer; sel jsonb; lnote text; raw jsonb := '[]'::jsonb; pr jsonb; nraw int; wt numeric; ln numeric; mx int; wneed boolean;
  br jsonb; hv_fee numeric := 0; has_heavy boolean;
  vrec record; oid uuid; onum text; sub numeric(10,2); vl jsonb; dj jsonb;
  result jsonb := '[]'::jsonb; missing text;
  plan jsonb := '{}'::jsonb; vful text; varea text; o record;
begin
  if uid is null then raise exception 'Please log in to place an order'; end if;
  if p_fulfilment is null or p_fulfilment not in ('pickup','delivery') then raise exception 'Choose pickup or delivery'; end if;
  if char_length(ph) < 7 or char_length(ph) > 30 then raise exception 'Enter a contact phone number'; end if;
  if char_length(coalesce(addr,'')) > 300 or char_length(coalesce(nts,'')) > 500 or char_length(coalesce(cname,'')) > 80 then
    raise exception 'Address, notes or name too long';
  end if;
  if p_cart is null then raise exception 'Your cart is empty'; end if;
  -- v1.31 (M2): per-shop order throttle (10 per 10 minutes, all customers together); returns the friendly error and logs it, creates nothing
  thr := public._order_throttle_check(p_cart);
  if thr is not null then return thr; end if;
  begin plan := coalesce(nullif(current_setting('cc.order_plan', true), '')::jsonb, '{}'::jsonb); exception when others then plan := '{}'::jsonb; end;
  if jsonb_typeof(plan) <> 'object' then plan := '{}'::jsonb; end if;

  -- read the cart (strict: a malformed line stops the order)
  if jsonb_typeof(p_cart) = 'array' then
    for el in select * from jsonb_array_elements(p_cart) loop
      begin
        pid := (el->>'product_id')::uuid; q := (el->>'quantity')::integer;
      exception when others then raise exception 'Invalid cart'; end;
      if pid is null then raise exception 'Invalid cart'; end if;
      if q is null or q < 1 or q > 99 then raise exception 'Invalid quantity'; end if;
      sel := null; lnote := null;
      if el ? 'selections' and jsonb_typeof(el->'selections') <> 'null' then
        if jsonb_typeof(el->'selections') <> 'array' then raise exception 'Invalid cart'; end if;
        sel := el->'selections';
      end if;
      if el ? 'note' and jsonb_typeof(el->'note') not in ('string','null') then raise exception 'Invalid cart'; end if;
      lnote := el->>'note';
      wt := null; ln := null;
      if el ? 'weight' or el ? 'amount' then
        begin wt := coalesce((el->>'weight')::numeric, (el->>'amount')::numeric); exception when others then raise exception 'Invalid amount'; end;
      end if;
      if el ? 'length' then
        begin ln := (el->>'length')::numeric; exception when others then raise exception 'Invalid length'; end;
      end if;
      raw := raw || jsonb_build_array(jsonb_build_object('p', pid, 'q', q, 's', sel, 'n', lnote, 'w', wt, 'L', ln));
    end loop;
  elsif jsonb_typeof(p_cart) = 'object' then
    for k, v in select * from jsonb_each(p_cart) loop
      begin pid := k::uuid; q := (v #>> '{}')::integer; exception when others then raise exception 'Invalid cart'; end;
      if q is null or q < 1 or q > 99 then raise exception 'Invalid quantity'; end if;
      raw := raw || jsonb_build_array(jsonb_build_object('p', pid, 'q', q, 's', null, 'n', null));
    end loop;
  else raise exception 'Invalid cart'; end if;

  nraw := jsonb_array_length(raw);
  if nraw = 0 then raise exception 'Your cart is empty'; end if;
  if (select count(distinct (x->>'p') || coalesce((x->'s')::text, '') || '|' || coalesce(x->>'n', '')) from jsonb_array_elements(raw) x) > 50 then
    raise exception 'Too many different items (max 50)'; end if;

  -- every product must exist and be active
  select string_agg(coalesce(p.name, c.pid::text), ', ') into missing
    from (select distinct (x->>'p')::uuid as pid from jsonb_array_elements(raw) x) c left join public.products p on p.id = c.pid
    where p.id is null or not p.active;
  if missing is not null then raise exception 'No longer available: %. Remove it from your cart and try again.', missing; end if;
  if (select count(distinct p.vendor_id) from (select distinct (x->>'p')::uuid as pid from jsonb_array_elements(raw) x) c join public.products p on p.id = c.pid) > 10 then
    raise exception 'Too many vendors in one cart (max 10)';
  end if;

  -- price every line on the server; identical lines merge, different choices stay separate
  drop table if exists _cart_lines_v2;
  create temp table _cart_lines_v2(
    product_id uuid not null, line_key text not null, qty integer not null, unit numeric(10,2) not null, base numeric(10,2), optp numeric(10,2),
    summary text, snap jsonb, note text, weight numeric, cut_length numeric, sell_unit text, break_min numeric, trade_applied boolean, is_heavy boolean,
    primary key (product_id, line_key)) on commit drop;
  wneed := false;
  for el in select * from jsonb_array_elements(raw) loop
    select max_per_order into mx from public.products where id = (el->>'p')::uuid;
    if mx is not null and (el->>'q')::int > mx and (select coalesce(sell_mode,'each') from public.products where id = (el->>'p')::uuid) = 'each' then
      raise exception '%: up to % per order', (select name from public.products where id = (el->>'p')::uuid), mx; end if;
    pr := public._opt_price((el->>'p')::uuid, case when jsonb_typeof(el->'s') = 'array' then el->'s' end, el->>'n',
                            case when el ? 'w' and jsonb_typeof(el->'w') <> 'null' then (el->>'w')::numeric end,
                            case when el ? 'L' and jsonb_typeof(el->'L') <> 'null' then (el->>'L')::numeric end);
    if not (pr->>'ok')::boolean then raise exception '%', pr->>'error'; end if;
    if pr ? 'weight' then
      wneed := true;
      if (el->>'q')::int <> 1 then raise exception 'By-weight items are added one amount at a time'; end if;
    end if;
    br := public._bld_apply_breaks((el->>'p')::uuid, (el->>'q')::int,
            coalesce((pr->>'length')::numeric, case when el ? 'L' and jsonb_typeof(el->'L') <> 'null' then (el->>'L')::numeric end),
            (pr->>'unit_price_xcd')::numeric);
    insert into _cart_lines_v2 values ((el->>'p')::uuid, pr->>'key', (el->>'q')::int,
        coalesce((br->>'unit_price_xcd')::numeric, (pr->>'unit_price_xcd')::numeric),
        (pr->>'base_price_xcd')::numeric, (pr->>'options_price_xcd')::numeric,
        case when br->>'break_label' is not null then trim(both ' ·' from (coalesce(pr->>'summary','') || ' · ' || (br->>'break_label'))) else pr->>'summary' end,
        case when jsonb_typeof(pr->'selections') = 'array' then pr->'selections' end, pr->>'note',
        case when pr ? 'weight' then (pr->>'weight')::numeric end,
        case when pr ? 'length' then (pr->>'length')::numeric end,
        pr->>'sell_unit',
        case when br ? 'break_min_qty' then (br->>'break_min_qty')::numeric end,
        coalesce((pr->>'trade_applied')::boolean, false),
        coalesce((pr->>'is_heavy')::boolean, false))
    on conflict (product_id, line_key) do update set qty = least(99, _cart_lines_v2.qty + excluded.qty);
  end loop;
  if exists (select 1 from _cart_lines_v2 c join public.products p on p.id = c.product_id
              where p.max_per_order is not null and coalesce(p.sell_mode,'each') = 'each' and c.qty > p.max_per_order) then
    raise exception '%: up to % per order',
      (select p.name from _cart_lines_v2 c join public.products p on p.id = c.product_id
        where p.max_per_order is not null and coalesce(p.sell_mode,'each') = 'each' and c.qty > p.max_per_order limit 1),
      (select p.max_per_order from _cart_lines_v2 c join public.products p on p.id = c.product_id
        where p.max_per_order is not null and coalesce(p.sell_mode,'each') = 'each' and c.qty > p.max_per_order limit 1);
  end if;
  -- Food Store: the customer must agree to the vendor's maximum by-weight increase
  if wneed and exists (select 1 from _cart_lines_v2 c join public.products p on p.id = c.product_id
                        where coalesce(public._shop_has_template(p.vendor_id, 'food_store'), false)
                          and coalesce(plan->(p.vendor_id::text)->>'weight_agree','') not in ('true','t','1')) then
    raise exception 'Please agree to the estimated-weight price (it can go up by up to the shop''s limit when the item is packed).'; end if;

  -- one order per vendor
  for vrec in
    select distinct v.id, v.name from _cart_lines_v2 c
      join public.products p on p.id = c.product_id join public.vendors v on v.id = p.vendor_id order by v.name
  loop
    vful := coalesce(nullif(plan->(vrec.id::text)->>'fulfilment', ''), p_fulfilment);
    if vful not in ('pickup','delivery') then raise exception 'Choose pickup or delivery'; end if;
    varea := nullif(btrim(coalesce(plan->(vrec.id::text)->>'area', '')), '');
    if char_length(coalesce(varea, '')) > 60 then raise exception 'Delivery area too long'; end if;
    if vful = 'delivery' and (addr is null or char_length(addr) < 5) then raise exception 'Enter a delivery address'; end if;

    select coalesce(sum(round(c.unit * c.qty, 2)),0),
           coalesce(jsonb_agg(jsonb_build_object('product_id', c.product_id, 'key', c.line_key, 'qty', c.qty, 'unit_price_xcd', c.unit,
             'line_total_xcd', round(c.unit * c.qty, 2), 'selections', c.snap)), '[]'::jsonb)
      into sub, vl
      from _cart_lines_v2 c join public.products p on p.id = c.product_id where p.vendor_id = vrec.id;
    dj := public._deal_discount(vrec.id, vl);

    has_heavy := exists (select 1 from _cart_lines_v2 c join public.products p on p.id = c.product_id
                          where p.vendor_id = vrec.id and coalesce(c.is_heavy, p.is_heavy, false));
    perform set_config('cc.building_heavy', case when has_heavy then '1' else '' end, true);
    hv_fee := 0;
    if vful = 'delivery' and has_heavy and (public._bld_shop(vrec.id) or public._auto_shop(vrec.id)) then
      select case when coalesce(s.heavy_delivery_enabled, false)
                  then coalesce(s.heavy_delivery_fee_xcd, 0) else 0 end
        into hv_fee from public.vendor_template_settings s where s.vendor_id = vrec.id;
      if hv_fee is null then hv_fee := 0; end if;
      if coalesce((select s.heavy_delivery_basis from public.vendor_template_settings s where s.vendor_id = vrec.id), 'flat') = 'vehicle' then
        begin
          hv_fee := coalesce(((select s.heavy_vehicle_fees from public.vendor_template_settings s where s.vendor_id = vrec.id)
                              ->> coalesce(nullif(plan->(vrec.id::text)->>'vehicle',''),'pickup'))::numeric, hv_fee);
        exception when others then null; end;
      end if;
    end if;
    perform set_config('cc.heavy_delivery_fee', case when hv_fee > 0 then hv_fee::text else '' end, true);

    perform set_config('cc.deal', case when coalesce((dj->>'amount')::numeric, 0) > 0
                                       then (dj || jsonb_build_object('vendor_id', vrec.id))::text else '' end, true);
    perform set_config('cc.order_money', '1', true);    -- trigger trg_orders_zz_tax_delivery works out delivery fee, tax and total
    insert into public.orders(consumer_id, vendor_id, status, fulfilment, payment_method, contact_name, contact_phone,
                              delivery_address, delivery_area, notes, subtotal_xcd, delivery_fee_xcd, total_xcd)
    values (uid, vrec.id, 'placed', vful,
            case vful when 'pickup' then 'pay_on_pickup' else 'pay_on_delivery' end,
            cname, ph, case when vful = 'delivery' then addr end, varea, nts, sub, 0, sub)
    returning id, order_number into oid, onum;
    perform set_config('cc.order_money', '', true);
    perform set_config('cc.deal', '', true);
    perform set_config('cc.heavy_delivery_fee', '', true);
    perform set_config('cc.building_heavy', '', true);

    insert into public.order_items(order_id, product_id, product_name, unit_price_xcd, quantity, line_total_xcd,
                                   base_price_xcd, options_price_xcd, selections, options_summary, line_note, config_key, ordered_weight,
                                   cut_length, sell_unit, break_min_qty, trade_applied, is_heavy)
    select oid, p.id, p.name, c.unit, c.qty, round(c.unit * c.qty, 2),
           c.base, c.optp, c.snap, c.summary, c.note, nullif(c.line_key, ''), c.weight,
           c.cut_length, c.sell_unit, c.break_min, coalesce(c.trade_applied, false), coalesce(c.is_heavy, false)
      from _cart_lines_v2 c join public.products p on p.id = c.product_id where p.vendor_id = vrec.id
     order by p.name, c.line_key;

    insert into public.order_status_history(order_id, from_status, to_status, changed_by) values (oid, null, 'placed', uid);

    select ord.subtotal_xcd, ord.discount_xcd, ord.delivery_fee_xcd, ord.tax_xcd, ord.total_xcd, ord.discount_source, ord.discount_label into o
      from public.orders ord where ord.id = oid;
    result := result || jsonb_build_array(jsonb_build_object('id', oid, 'order_number', onum,
              'vendor_id', vrec.id, 'vendor_name', vrec.name, 'fulfilment', vful,
              'subtotal_xcd', o.subtotal_xcd, 'discount_xcd', o.discount_xcd, 'delivery_fee_xcd', o.delivery_fee_xcd, 'tax_xcd', o.tax_xcd, 'total_xcd', o.total_xcd,
              'discount_source', o.discount_source, 'discount_label', o.discount_label));
  end loop;
  return result;
end $$;
revoke all on function public.place_order(jsonb, text, text, text, text, text) from public, anon;
grant execute on function public.place_order(jsonb, text, text, text, text, text) to authenticated;

create or replace function public.place_order_plan(
  p_cart jsonb, p_plan jsonb, p_contact_phone text, p_delivery_address text default null, p_notes text default null,
  p_contact_name text default null, p_campaign_code text default null)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare res jsonb; key text; val jsonb; any_delivery boolean := false; thr jsonb;
begin
  if auth.uid() is null then raise exception 'Please log in to place an order'; end if;
  if p_plan is null or jsonb_typeof(p_plan) <> 'object' then raise exception 'Choose pickup or delivery'; end if;
  if (select count(*) from jsonb_object_keys(p_plan)) > 10 then raise exception 'Too many vendors in one cart (max 10)'; end if;
  for key, val in select * from jsonb_each(p_plan) loop
    if key !~* '^[0-9a-f-]{36}$' or jsonb_typeof(val) <> 'object' or coalesce(val->>'fulfilment', '') not in ('pickup','delivery') then
      raise exception 'Choose pickup or delivery'; end if;
    if val->>'fulfilment' = 'delivery' then any_delivery := true; end if;
  end loop;
  -- v1.31 (M2): per-shop order throttle
  thr := public._order_throttle_check(p_cart);
  if thr is not null then return thr; end if;
  perform set_config('cc.order_plan', p_plan::text, true);
  begin
    -- the default fulfilment only matters for a vendor missing from the plan (use delivery if the person gave an address, else pickup)
    res := public.place_order_with_code(p_cart, case when any_delivery then 'delivery' else 'pickup' end, p_contact_phone,
             p_delivery_address, p_notes, p_contact_name, p_campaign_code);
  exception when others then
    perform set_config('cc.order_plan', '', true);
    raise;
  end;
  perform set_config('cc.order_plan', '', true);
  return res;
end $$;
revoke all on function public.place_order_plan(jsonb, jsonb, text, text, text, text, text) from public, anon;
grant execute on function public.place_order_plan(jsonb, jsonb, text, text, text, text, text) to authenticated;

create or replace function public.place_order_with_code(
  p_cart jsonb, p_fulfilment text, p_contact_phone text, p_delivery_address text default null, p_notes text default null,
  p_contact_name text default null, p_campaign_code text default null)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare uid uuid := auth.uid(); r jsonb; c public.campaigns; res jsonb; fixed jsonb := '[]'::jsonb; el jsonb; o record; thr jsonb;
begin
  if uid is null then raise exception 'Please log in to place an order'; end if;
  -- v1.31 (M2): per-shop order throttle, before any campaign code is looked at or locked
  thr := public._order_throttle_check(p_cart);
  if thr is not null then return thr; end if;
  if nullif(btrim(coalesce(p_campaign_code, '')), '') is null then
    return public.place_order(p_cart, p_fulfilment, p_contact_phone, p_delivery_address, p_notes, p_contact_name);
  end if;
  perform public._pay_throttle(uid, 'campaign', 10, 'Too many wrong codes. Please wait a few minutes and try again.');
  r := public._campaign_resolve(p_campaign_code, uid, true);       -- locks the campaign row until this order commits (max_uses is race-safe)
  if r ? 'err' then
    if r ? 'bad' then insert into public.pay_attempts(user_id, kind) values (uid, 'campaign'); end if;
    return jsonb_build_object('error', r->>'err');
  end if;
  select * into c from public.campaigns where id = (r->>'id')::uuid;
  if public._cart_vendor_subtotal(p_cart, c.vendor_id) <= 0 then
    return jsonb_build_object('error', 'This code does not apply to the items in your cart.'); end if;
  perform set_config('cc.campaign_id', c.id::text, true);
  begin
    res := public.place_order(p_cart, p_fulfilment, p_contact_phone, p_delivery_address, p_notes, p_contact_name);
  exception when others then
    perform set_config('cc.campaign_id', '', true);
    raise;
  end;
  perform set_config('cc.campaign_id', '', true);
  if jsonb_typeof(res) = 'object' then return res; end if;      -- v1.31: place_order refused (shop busy): pass its message on
  -- max_uses is enforced against the discounted orders themselves: with the row locked, a second buyer waits and then sees this order
  for el in select * from jsonb_array_elements(res) loop
    select ord.id, ord.order_number, ord.vendor_id, ord.total_xcd, ord.discount_xcd, ord.campaign_id into o from public.orders ord where ord.id = (el->>'id')::uuid;
    fixed := fixed || jsonb_build_array((el - 'total_xcd') || jsonb_build_object('total_xcd', o.total_xcd, 'discount_xcd', o.discount_xcd, 'campaign_id', o.campaign_id));
  end loop;
  return fixed;
end $$;
revoke all on function public.place_order_with_code(jsonb, text, text, text, text, text, text) from public, anon;
grant execute on function public.place_order_with_code(jsonb, text, text, text, text, text, text) to authenticated;

notify pgrst, 'reload schema';

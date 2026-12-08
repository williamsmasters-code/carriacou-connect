-- =====================================================================================================
-- v1.33 split order throttle (Pizzeria_Order_Board_Plan.txt section 7 + 11 defaults; Daniel t191u).
-- RUN ORDER: after tables_tabs_v1_33.sql (needs orders.channel and cc.dinein). Replaces the v1.31 throttle functions in place.
-- Safe to run more than once.
--  * Online orders (customers, channel 'online'): 10 per 10 minutes per shop, as before.
--  * Dine-in / staff-entered tickets (channel waiter | front_desk | table): 40 per 10 minutes per shop, counted separately.
--    Each round on a tab counts as one ticket.
--  * Over either limit the order is refused, logged, and ONE open HIGH security alert per shop per kind is raised for the
--    Platform Admin (details.channel = 'online' | 'dine_in'; the bell title says which).
--  * Gap closed: the insert trigger used to skip every order with no signed-in user. It now also counts orders made through the
--    API with the anon role (needed before Phase 3 guest QR ordering). Only sessions that are not API requests at all
--    (SQL editor, migrations, seed scripts, the service role) stay unthrottled.
-- =====================================================================================================

-- one open alert per shop per kind AND per channel (old alerts with no channel count as online)
create unique index if not exists security_alerts_open_ch_uq on public.security_alerts(kind, vendor_id, coalesce(details->>'channel', 'online')) where status = 'open';
-- vendor_shutdown (security_lows_v1_31.sql) upserts its store_shutdown alert on the old index; point it at the new one (same meaning)
do $$ begin
  if to_regprocedure('public.vendor_shutdown(uuid,text,text)') is not null then
    perform public._cc_patch_fn(to_regprocedure('public.vendor_shutdown(uuid,text,text)'),
      'on conflict (kind, vendor_id) where status = ''open''',
      'on conflict (kind, vendor_id, (coalesce(details->>''channel'', ''online''))) where status = ''open''');
  end if;
end $$;
drop index if exists public.security_alerts_open_uq;

-- 'online' | 'dine_in' for the order being placed right now (cc.dinein is set only by vendor_tab_add_round)
create or replace function public._order_throttle_kind() returns text
language sql stable set search_path = public, pg_temp as $$
  select case when nullif(current_setting('cc.dinein', true), '') is not null then 'dine_in' else 'online' end $$;
revoke all on function public._order_throttle_kind() from public, anon, authenticated;

create or replace function public._order_throttle_limits_for(p_kind text, out max_orders integer, out window_min integer)
language sql immutable set search_path = public, pg_temp as $$
  select case when p_kind = 'dine_in' then 40 else 10 end, 10 $$;
revoke all on function public._order_throttle_limits_for(text) from public, anon, authenticated;

-- the role of the API request (PostgREST sets request.jwt.claims and SET ROLE anon/authenticated/service_role); null outside the API
create or replace function public._api_role() returns text
language plpgsql stable set search_path = public, pg_temp as $$
declare r text;
begin
  begin r := nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'role'; exception when others then r := null; end;
  r := coalesce(r, nullif(current_setting('request.jwt.claim.role', true), ''));
  if r is null and current_setting('role', true) in ('anon', 'authenticated') then r := current_setting('role', true); end if;
  return r;
end $$;
revoke all on function public._api_role() from public, anon, authenticated;

create or replace function public._order_throttle_count(p_vendor uuid, p_kind text, p_window int) returns integer
language sql stable security definer set search_path = public, pg_temp as $$
  select count(*)::int from public.orders o
   where o.vendor_id = p_vendor and o.created_at > clock_timestamp() - make_interval(mins => p_window)
     and case when p_kind = 'dine_in' then o.channel <> 'online' else o.channel = 'online' end $$;
revoke all on function public._order_throttle_count(uuid, text, int) from public, anon, authenticated;

create or replace function public._order_throttle_lock(p_vendor uuid, p_kind text) returns void
language sql set search_path = public, pg_temp as $$
  select pg_advisory_xact_lock(hashtextextended('cc_order_throttle:' || p_vendor::text || case when p_kind = 'dine_in' then ':dine_in' else '' end, 0)) $$;
revoke all on function public._order_throttle_lock(uuid, text) from public, anon, authenticated;

-- log + ONE open HIGH alert per shop per kind + admin bell
create or replace function public._order_throttle_record(p_vendor uuid, p_vendor_name text, p_user uuid, p_n integer, p_kind text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare lim record; aid uuid; nat timestamptz; cnt integer; notify_now boolean := false; body text; k text := case when p_kind = 'dine_in' then 'dine_in' else 'online' end;
        what text := case when p_kind = 'dine_in' then 'dine-in tickets' else 'online orders' end;
begin
  select * into lim from public._order_throttle_limits_for(k);
  if (select count(*) from public.order_throttle_log l where l.vendor_id = p_vendor and l.blocked_at > now() - interval '1 hour') < 200 then
    insert into public.order_throttle_log(vendor_id, user_id, orders_in_window) values (p_vendor, p_user, p_n);
  end if;
  delete from public.order_throttle_log where id in (select id from public.order_throttle_log where blocked_at < now() - interval '90 days' limit 100);
  update public.security_alerts a set blocked_count = a.blocked_count + 1, last_seen = now(), vendor_name = coalesce(p_vendor_name, a.vendor_name)
   where a.kind = 'order_throttle' and a.vendor_id = p_vendor and a.status = 'open' and coalesce(a.details->>'channel', 'online') = k
   returning a.id, a.notified_at, a.blocked_count into aid, nat, cnt;
  if aid is null then
    insert into public.security_alerts(kind, severity, vendor_id, vendor_name, details)
    values ('order_throttle', 'high', p_vendor, p_vendor_name,
            jsonb_build_object('max_orders', lim.max_orders, 'window_minutes', lim.window_min, 'channel', k,
                               'label', case when k = 'dine_in' then 'Dine-in / staff tickets' else 'Online orders' end))
    returning id, blocked_count into aid, cnt;
    notify_now := true;
  elsif nat is null or nat < now() - interval '1 hour' then
    notify_now := true;
  end if;
  if notify_now then
    body := left(coalesce(p_vendor_name, 'A shop') || ' reached ' || lim.max_orders || ' ' || what || ' in ' || lim.window_min || ' minutes, so new '
            || what || ' were refused. ' || cnt || ' blocked so far. Open Security alerts to review.', 300);
    insert into public.notifications(user_id, kind, title, body, link, ref_type, ref_id, vendor_id)
      select p.id, 'security_alert', 'HIGH: order flood blocked (' || case when k = 'dine_in' then 'dine-in' else 'online' end || ')', body,
             'admin.html#security', 'vendor', p_vendor, p_vendor
        from public.profiles p where p.role = 'admin';
    update public.security_alerts set notified_at = now() where id = aid;
  end if;
end $$;
revoke all on function public._order_throttle_record(uuid, text, uuid, integer, text) from public, anon, authenticated;

-- the v1.31 four-argument form stays (online)
create or replace function public._order_throttle_record(p_vendor uuid, p_vendor_name text, p_user uuid, p_n integer) returns void
language sql security definer set search_path = public, pg_temp as $$ select public._order_throttle_record(p_vendor, p_vendor_name, p_user, p_n, 'online') $$;
revoke all on function public._order_throttle_record(uuid, text, uuid, integer) from public, anon, authenticated;

-- same contract as v1.31: NULL = go ahead; the error object = refused (logged + alert committed); raises when nested in a quote.
create or replace function public._order_throttle_check(p_cart jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare k text := public._order_throttle_kind(); lim record; vs uuid[]; v uuid; n integer; vname text; msg text; nested boolean;
begin
  select * into lim from public._order_throttle_limits_for(k);
  vs := public._order_throttle_vendors(p_cart);
  if vs is null or array_length(vs, 1) is null then return null; end if;
  foreach v in array vs loop
    perform public._order_throttle_lock(v, k);
    n := public._order_throttle_count(v, k, lim.window_min);
    if n >= lim.max_orders then
      select name into vname from public.vendors where id = v;
      msg := case when k = 'dine_in'
        then coalesce(vname, 'This shop') || ' has reached ' || lim.max_orders || ' dine-in tickets in ' || lim.window_min || ' minutes. Wait a few minutes before adding more, or contact Carriacou Connect if this is a mistake.'
        else coalesce(vname, 'This shop') || ' is very busy right now and cannot take more orders for a few minutes. Please try again in a few minutes.' end;
      nested := coalesce(nullif(current_setting('cc.auto_quote', true), ''), nullif(current_setting('cc.building_quote', true), ''),
                         nullif(current_setting('cc.catering', true), '')) is not null;
      if nested then raise exception 'ORDER_THROTTLE: %', msg; end if;
      perform public._order_throttle_record(v, vname, auth.uid(), n, k);
      return jsonb_build_object('error', msg, 'throttled', true, 'retry_minutes', lim.window_min, 'channel', k);
    end if;
  end loop;
  return null;
end $$;
revoke all on function public._order_throttle_check(jsonb) from public, anon, authenticated;

-- last line of defence on every insert. Kind comes from the row (orders_00_dinein has already set channel).
create or replace function public.orders_throttle_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare k text := case when coalesce(new.channel, 'online') = 'online' then 'online' else 'dine_in' end; lim record; n integer;
begin
  -- not an API request and nobody signed in (SQL editor, migrations, seeds, service role): not throttled
  if auth.uid() is null and coalesce(public._api_role(), '') not in ('anon', 'authenticated') then return new; end if;
  select * into lim from public._order_throttle_limits_for(k);
  perform public._order_throttle_lock(new.vendor_id, k);
  n := public._order_throttle_count(new.vendor_id, k, lim.window_min);
  if n >= lim.max_orders then
    raise exception 'ORDER_THROTTLE: %', case when k = 'dine_in'
      then 'This shop has reached ' || lim.max_orders || ' dine-in tickets in ' || lim.window_min || ' minutes. Wait a few minutes before adding more.'
      else 'This shop is very busy right now and cannot take more orders for a few minutes. Please try again in a few minutes.' end;
  end if;
  return new;
end $$;
revoke all on function public.orders_throttle_trg() from public, anon, authenticated;
drop trigger if exists orders_throttle on public.orders;
create trigger orders_throttle before insert on public.orders for each row execute function public.orders_throttle_trg();

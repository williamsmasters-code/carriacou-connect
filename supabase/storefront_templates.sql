-- v1.22 Storefront templates, Phase 1 (foundation). See Storefront_Templates_Plan v6.
-- Run AFTER review_edit_window.sql (needs shop_layouts.sql, financial_v2.sql, payments_mock.sql, staff.sql, realtime.sql, account_cart.sql).
-- Idempotent: safe to run more than once. Re-run it after shop_layouts.sql or financial_v2.sql if either is ever re-run.
-- What it adds:
--   * three kinds of shop page: default, template (new) or custom. Only the platform admin switches a template on (approval queue).
--   * template fees: a setup fee per template, a Pro discount and a change fee (all admin settings, empty until Daniel sets them).
--     Enterprise: included (no fee). Pro: setup fee less the Pro discount. Plus+: full setup fee. Lite / Standard: locked preview only.
--   * template_requests: vendor requests (new or change), admin approves (bills via the CC Cash service-charge flow, kind 'template')
--     or denies (reason required). Invoiced fees wait until paid; unpaid approvals are cancelled after 30 days.
--   * tier rules: drop below cover -> 30-day grace, then the default layout (worked out on read, no scheduled job).
--   * Phase 1 template building blocks: settings (banner, logo, tagline, accent), opening hours + exceptions, ready time,
--     accept-orders-while-closed, shop sections (menu sections / category tiles / aisles).

-- =====================================================================================================
-- 1. Settings and fees
-- =====================================================================================================
alter table public.platform_flags add column if not exists template_pro_discount_pct numeric(5,2);
alter table public.platform_flags add column if not exists template_change_fee_cents bigint;
alter table public.platform_flags drop constraint if exists platform_flags_template_pro_discount_ck;
alter table public.platform_flags add constraint platform_flags_template_pro_discount_ck check (template_pro_discount_pct is null or template_pro_discount_pct between 0 and 100);
alter table public.platform_flags drop constraint if exists platform_flags_template_change_fee_ck;
alter table public.platform_flags add constraint platform_flags_template_change_fee_ck check (template_change_fee_cents is null or template_change_fee_cents between 0 and 100000000);

create table if not exists public.template_fees (
  template_key    text primary key check (template_key in ('pizzeria','restaurant','auto_parts','building_supplies','food_store')),
  label           text not null,
  position        int not null default 0,
  setup_fee_cents bigint check (setup_fee_cents is null or setup_fee_cents between 0 and 100000000),  -- null = not set yet
  updated_at      timestamptz not null default now(),
  updated_by      uuid
);
insert into public.template_fees(template_key, label, position) values
  ('pizzeria','Pizzeria',1),('restaurant','Restaurant / Food Services',2),('auto_parts','Automotive Parts',3),
  ('building_supplies','Building Supplies',4),('food_store','Food Store',5)
on conflict (template_key) do update set label = excluded.label, position = excluded.position;
alter table public.template_fees enable row level security;
drop policy if exists template_fees_read on public.template_fees;
create policy template_fees_read on public.template_fees for select to anon, authenticated using (true);
revoke insert, update, delete, truncate on public.template_fees from public, anon, authenticated;
grant select on public.template_fees to anon, authenticated;

-- =====================================================================================================
-- 2. vendor_layouts: template mode and how the template is covered
-- =====================================================================================================
alter table public.vendor_layouts drop constraint if exists vendor_layouts_layout_mode_check;
alter table public.vendor_layouts add constraint vendor_layouts_layout_mode_check check (layout_mode in ('default','custom','template'));
alter table public.vendor_layouts drop constraint if exists vendor_layouts_custom_slug_ck;
alter table public.vendor_layouts add constraint vendor_layouts_custom_slug_ck check (layout_mode <> 'custom' or layout_slug is not null);
alter table public.vendor_layouts add column if not exists template_key text;
alter table public.vendor_layouts add column if not exists template_cover text;
alter table public.vendor_layouts add column if not exists template_fee_bill_id uuid;
alter table public.vendor_layouts add column if not exists template_grace_until timestamptz;
alter table public.vendor_layouts add column if not exists template_live_at timestamptz;
alter table public.vendor_layouts drop constraint if exists vendor_layouts_template_key_ck;
alter table public.vendor_layouts add constraint vendor_layouts_template_key_ck check (template_key is null or template_key in ('pizzeria','restaurant','auto_parts','building_supplies','food_store'));
alter table public.vendor_layouts drop constraint if exists vendor_layouts_template_cover_ck;
alter table public.vendor_layouts add constraint vendor_layouts_template_cover_ck check (template_cover is null or template_cover in ('enterprise','paid','waived'));
alter table public.vendor_layouts drop constraint if exists vendor_layouts_template_ck;
alter table public.vendor_layouts add constraint vendor_layouts_template_ck check (layout_mode <> 'template' or (template_key is not null and template_cover is not null));

-- CC Cash: a new service kind 'template', and bills that can be cancelled (unpaid approvals after 30 days)
alter table public.vendor_funds_ledger drop constraint if exists vendor_funds_ledger_kind_check;
alter table public.vendor_funds_ledger add constraint vendor_funds_ledger_kind_check check (kind in
  ('topup_card_test','topup_office','fees','fee_refund','subscription','featured','setup','layout','cc_goods','template','adjustment','exit_payout'));
alter table public.vendor_bills drop constraint if exists vendor_bills_kind_check;
alter table public.vendor_bills add constraint vendor_bills_kind_check check (kind in ('fees','subscription','featured','setup','layout','cc_goods','template'));
alter table public.vendor_bills drop constraint if exists vendor_bills_status_check;
alter table public.vendor_bills add constraint vendor_bills_status_check check (status in ('settled','invoiced','paid','cancelled'));

create or replace function public.vendor_funds_fin2() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not exists (select 1 from public.vendors where id = new.vendor_id) then raise exception 'CC_CASH: CC Cash belongs to a business only'; end if;
  if new.amount_cents > 0 and new.kind not in ('topup_card_test','topup_office','fee_refund','adjustment') then
    raise exception 'CC_CASH: CC Cash is added only by a top-up, a fee refund or a Carriacou Connect adjustment'; end if;
  if new.amount_cents < 0 and new.kind not in ('fees','subscription','featured','setup','layout','cc_goods','template','exit_payout','adjustment') then
    raise exception 'CC_CASH: CC Cash can only be spent on Carriacou Connect services and goods'; end if;
  return new;
end $$;
revoke all on function public.vendor_funds_fin2() from public, anon, authenticated;

create or replace function public.admin_charge_service(p_vendor uuid, p_kind text, p_amount_cents bigint, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare bid uuid;
begin
  if not public.is_admin() then raise exception 'Only the platform admin can charge services'; end if;
  if p_kind not in ('subscription','featured','setup','layout','cc_goods','template') then
    raise exception 'CC Cash pays only for Carriacou Connect services and goods: subscription, featured listings/ads, setup, custom layout, storefront template or Carriacou Connect goods'; end if;
  if not exists (select 1 from public.vendors where id = p_vendor) then raise exception 'Business not found'; end if;
  if coalesce(p_amount_cents, 0) <= 0 then raise exception 'Enter an amount'; end if;
  bid := public._settle(p_vendor, p_kind, p_amount_cents, nullif(btrim(coalesce(p_note, '')), ''));
  return (select to_jsonb(b) from public.vendor_bills b where id = bid);
end $$;
revoke all on function public.admin_charge_service(uuid,text,bigint,text) from public, anon;
grant execute on function public.admin_charge_service(uuid,text,bigint,text) to authenticated;

-- =====================================================================================================
-- 3. Helpers: cover, live template, fee quote
-- =====================================================================================================
create or replace function public._template_label(p_key text) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select label from public.template_fees where template_key = p_key), p_key);
$$;
revoke all on function public._template_label(text) from public, anon, authenticated;

-- is a template with this cover allowed at this tier without a grace period?
create or replace function public._template_covered(p_tier text, p_cover text) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select p_cover is not null and p_tier in ('plus','pro','enterprise') and (p_cover <> 'enterprise' or p_tier = 'enterprise');
$$;
revoke all on function public._template_covered(text, text) from public, anon, authenticated;

-- the template key the shop page should draw right now, or null (worked out on read: no scheduled job)
create or replace function public._template_live(p_vendor uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select case when l.layout_mode = 'template' and l.template_key is not null and l.template_cover is not null
               and (public._template_covered(v.tier, l.template_cover) or (l.template_grace_until is not null and l.template_grace_until > now()))
              then l.template_key end
    from public.vendor_layouts l join public.vendors v on v.id = l.vendor_id where l.vendor_id = p_vendor;
$$;
revoke all on function public._template_live(uuid) from public, anon, authenticated;

-- what this shop owes now for this template. kind: new | change | restore (same template, already covered: free)
create or replace function public._template_quote(p_vendor uuid, p_key text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v public.vendors; l public.vendor_layouts; f public.platform_flags := public._flags(); fee bigint; kind text; amt bigint; disc numeric;
begin
  select * into v from public.vendors where id = p_vendor;
  if not found then raise exception 'Shop not found'; end if;
  if not exists (select 1 from public.template_fees where template_key = p_key) then raise exception 'Unknown template'; end if;
  if v.tier not in ('plus','pro','enterprise') then
    return jsonb_build_object('template_key', p_key, 'label', public._template_label(p_key), 'eligible', false, 'tier', v.tier,
      'reason', 'Storefront templates are for Plus+, Pro and Enterprise. Upgrade to Plus+ to request one.');
  end if;
  select * into l from public.vendor_layouts where vendor_id = p_vendor;
  if l.template_key is not null and l.template_cover is not null then
    -- a change fee only applies when the current template is covered at this tier; otherwise (grace / lapsed) it is a new setup
    if not public._template_covered(v.tier, l.template_cover) then kind := 'new';
    elsif l.template_key = p_key then kind := 'restore';
    else kind := 'change'; end if;
  else kind := 'new'; end if;
  disc := coalesce(f.template_pro_discount_pct, 0);
  if v.tier = 'enterprise' or kind = 'restore' then
    fee := 0; amt := 0;
  else
    fee := case when kind = 'change' then f.template_change_fee_cents else (select setup_fee_cents from public.template_fees where template_key = p_key) end;
    amt := case when fee is null then null when v.tier = 'pro' then round(fee * (100 - disc) / 100.0)::bigint else fee end;
  end if;
  return jsonb_build_object('template_key', p_key, 'label', public._template_label(p_key), 'eligible', true, 'tier', v.tier, 'kind', kind,
    'fee_set', amt is not null, 'amount_cents', amt, 'full_cents', fee, 'pro_discount_pct', case when v.tier = 'pro' then disc else null end,
    'included', v.tier = 'enterprise');
end $$;
revoke all on function public._template_quote(uuid, text) from public, anon, authenticated;

create or replace function public.template_fee_quote(p_vendor uuid, p_key text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin()) then raise exception 'Only the shop owner, a sub-admin or the platform admin can see template prices'; end if;
  return public._template_quote(p_vendor, p_key);
end $$;
revoke all on function public.template_fee_quote(uuid, text) from public, anon;
grant execute on function public.template_fee_quote(uuid, text) to authenticated;

-- shop page: default / custom / template (template only while it is live)
create or replace function public.shop_layout(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare l public.vendor_layouts; k text;
begin
  select * into l from public.vendor_layouts where vendor_id = p_vendor;
  if not found then return jsonb_build_object('mode', 'default', 'slug', null); end if;
  if l.layout_mode = 'custom' then return jsonb_build_object('mode', 'custom', 'slug', l.layout_slug); end if;
  k := public._template_live(p_vendor);
  if k is not null then
    return jsonb_build_object('mode', 'template', 'slug', null, 'template', k,
      'grace_until', case when l.template_grace_until > now() then l.template_grace_until end);
  end if;
  return jsonb_build_object('mode', 'default', 'slug', l.layout_slug);
end $$;
revoke all on function public.shop_layout(uuid) from public;
grant execute on function public.shop_layout(uuid) to anon, authenticated;

-- =====================================================================================================
-- 4. Template requests (admin approval queue)
-- =====================================================================================================
create table if not exists public.template_requests (
  id               uuid primary key default gen_random_uuid(),
  vendor_id        uuid not null references public.vendors(id) on delete cascade,
  requested_by     uuid not null,
  template_key     text not null check (template_key in ('pizzeria','restaurant','auto_parts','building_supplies','food_store')),
  request_type     text not null check (request_type in ('new','change')),
  quote_kind       text not null default 'new' check (quote_kind in ('new','change','restore')),
  note             text check (note is null or char_length(note) <= 300),
  status           text not null default 'pending' check (status in ('pending','approved','denied','cancelled')),
  tier_at_request  text not null,
  fee_quoted_cents bigint,
  fee_billed_cents bigint,
  bill_id          uuid,
  fee_waived       boolean not null default false,
  waive_reason     text check (waive_reason is null or char_length(waive_reason) <= 300),
  admin_note       text check (admin_note is null or char_length(admin_note) <= 300),
  deny_reason      text check (deny_reason is null or char_length(deny_reason) <= 300),
  cancel_reason    text check (cancel_reason is null or char_length(cancel_reason) <= 300),
  decided_by       uuid,
  decided_at       timestamptz,
  live_at          timestamptz,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint template_requests_deny_reason_ck check (status <> 'denied' or deny_reason is not null),
  constraint template_requests_waive_ck check (not fee_waived or waive_reason is not null)
);
create index if not exists template_requests_vendor_idx on public.template_requests(vendor_id, created_at desc);
create index if not exists template_requests_status_idx on public.template_requests(status, created_at);
create unique index if not exists template_requests_one_pending on public.template_requests(vendor_id) where status = 'pending';
alter table public.template_requests enable row level security;
alter table public.template_requests force row level security;
drop policy if exists template_requests_read on public.template_requests;
create policy template_requests_read on public.template_requests for select to authenticated
  using (public.vendor_perm(vendor_id, 'products_edit') or public.is_admin());
revoke insert, update, delete, truncate on public.template_requests from public, anon, authenticated;
grant select on public.template_requests to authenticated;

create or replace function public._template_req_json(r public.template_requests) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select to_jsonb(r) || jsonb_build_object('label', public._template_label(r.template_key),
    'state', case when r.status = 'approved' and r.live_at is not null then 'live'
                  when r.status = 'approved' then 'waiting_payment' else r.status end,
    'bill', (select jsonb_build_object('id', b.id, 'status', b.status, 'total_cents', b.total_cents, 'invoice_cents', b.invoice_cents,
                                       'from_funds_cents', b.from_funds_cents, 'paid_at', b.paid_at) from public.vendor_bills b where b.id = r.bill_id));
$$;
revoke all on function public._template_req_json(public.template_requests) from public, anon, authenticated;

create or replace function public._template_notify_team(p_vendor uuid, p_title text, p_body text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._rt_add(u, 'template_request', p_title, p_body, 'dashboard-vendor.html#storefront', 'vendor', p_vendor, p_vendor, false)
    from public._rt_team(p_vendor, 'vendor_edit') u;
exception when undefined_function then null;
end $$;
revoke all on function public._template_notify_team(uuid, text, text) from public, anon, authenticated;

-- switch an approved request's template on (stored but paused if the shop has a custom layout; kept, not live, if no longer eligible)
create or replace function public._template_go_live(p_request uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.template_requests; v public.vendors; l public.vendor_layouts; cov text; mode text;
begin
  select * into r from public.template_requests where id = p_request for update;
  if not found or r.status <> 'approved' or r.live_at is not null then return; end if;
  select * into v from public.vendors where id = r.vendor_id;
  select * into l from public.vendor_layouts where vendor_id = r.vendor_id for update;
  cov := case when r.fee_waived then 'waived'
              when coalesce(r.fee_billed_cents, 0) > 0 then 'paid'
              when r.quote_kind = 'restore' and l.template_cover is not null then l.template_cover
              when v.tier = 'enterprise' then 'enterprise'
              else 'paid' end;
  mode := case when coalesce(l.layout_mode, 'default') = 'custom' then 'custom' else 'template' end;
  insert into public.vendor_layouts(vendor_id, layout_mode, layout_slug, template_key, template_cover, template_fee_bill_id, template_grace_until, template_live_at, updated_at, updated_by)
    values (r.vendor_id, mode, l.layout_slug, r.template_key, cov, coalesce(r.bill_id, l.template_fee_bill_id),
            -- paid but no longer on an eligible tier: kept, switches on free when the shop returns to Plus+ or higher
            case when public._template_covered(v.tier, cov) then null else now() end, now(), now(), auth.uid())
  on conflict (vendor_id) do update set layout_mode = excluded.layout_mode, template_key = excluded.template_key, template_cover = excluded.template_cover,
    template_fee_bill_id = excluded.template_fee_bill_id, template_grace_until = excluded.template_grace_until,
    template_live_at = excluded.template_live_at, updated_at = now(), updated_by = excluded.updated_by;
  update public.template_requests set live_at = now(), updated_at = now() where id = r.id;
  perform public._audit(r.vendor_id, 'template_live', null, jsonb_build_object('request', r.id, 'template', r.template_key, 'cover', cov, 'paused_by_custom_layout', mode = 'custom'));
  perform public._template_notify_team(r.vendor_id, 'Your ' || public._template_label(r.template_key) || ' template is on',
    case when mode = 'custom' then 'It is saved but paused while your custom layout is on.' else 'Set it up from the Storefront tab.' end);
end $$;
revoke all on function public._template_go_live(uuid) from public, anon, authenticated;

-- small detail 8 (decided): approved requests whose invoice is not paid within 30 days are cancelled ("Payment not received"),
-- the unpaid bill is cancelled and any CC Cash already taken for it is returned. Runs whenever the queue or the Studio is read.
create or replace function public._template_expire_unpaid() returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare r record; n int := 0;
begin
  for r in select q.id, q.vendor_id, q.template_key, b.id as bid, b.from_funds_cents
             from public.template_requests q join public.vendor_bills b on b.id = q.bill_id
            where q.status = 'approved' and q.live_at is null and b.status = 'invoiced' and q.decided_at < now() - interval '30 days'
            for update of q loop
    update public.template_requests set status = 'cancelled', cancel_reason = 'Payment not received', updated_at = now() where id = r.id;
    update public.vendor_bills set status = 'cancelled', note = left(coalesce(note, '') || ' (cancelled: payment not received)', 300) where id = r.bid;
    if r.from_funds_cents > 0 then
      insert into public.vendor_funds_ledger(vendor_id, amount_cents, kind, note, ref)
        values (r.vendor_id, r.from_funds_cents, 'adjustment', 'Template request cancelled: CC Cash returned', r.bid::text);
    end if;
    perform public._audit(r.vendor_id, 'template_request_expired', null, jsonb_build_object('request', r.id, 'bill', r.bid, 'returned_cents', r.from_funds_cents));
    perform public._template_notify_team(r.vendor_id, 'Template request cancelled', 'The ' || public._template_label(r.template_key) || ' fee was not paid within 30 days.');
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public._template_expire_unpaid() from public, anon, authenticated;

-- ---------- vendor side ----------
create or replace function public.template_request_submit(p_vendor uuid, p_key text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; l public.vendor_layouts; q jsonb; r public.template_requests; n text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'vendor_edit') then raise exception 'Only the shop owner can request a storefront template'; end if;
  select * into v from public.vendors where id = p_vendor;
  if coalesce(v.status, 'approved') <> 'approved' then raise exception 'Your shop must be approved and active to request a template'; end if;
  if v.tier not in ('plus','pro','enterprise') then raise exception 'Storefront templates are for Plus+, Pro and Enterprise. Upgrade to Plus+ to request one.'; end if;
  if char_length(coalesce(n, '')) > 300 then raise exception 'Keep the note under 300 characters'; end if;
  select * into l from public.vendor_layouts where vendor_id = p_vendor;
  if l.layout_mode = 'custom' then raise exception 'Your shop has a custom layout. Custom layouts cannot use templates: ask Carriacou Connect about switching it off first.'; end if;
  q := public._template_quote(p_vendor, p_key);
  -- already live and covered: nothing to ask for (a live template in its grace period can still be requested, to pay the add-on)
  if public._template_live(p_vendor) = p_key and q->>'kind' = 'restore' then raise exception 'This template is already on your shop'; end if;
  if exists (select 1 from public.template_requests where vendor_id = p_vendor and status = 'pending') then
    raise exception 'You already have a template request waiting. Cancel it first to ask for a different one.'; end if;
  insert into public.template_requests(vendor_id, requested_by, template_key, request_type, quote_kind, note, tier_at_request, fee_quoted_cents)
    values (p_vendor, auth.uid(), p_key, case when q->>'kind' = 'change' then 'change' else 'new' end, q->>'kind', n, v.tier, (q->>'amount_cents')::bigint)
    returning * into r;
  perform public._audit(p_vendor, 'template_requested', null, jsonb_build_object('request', r.id, 'template', p_key, 'type', r.request_type, 'quoted_cents', r.fee_quoted_cents));
  begin
    perform public._rt_add(a, 'admin_template_request', 'Template request: ' || v.name, public._template_label(p_key) || ' (' || r.request_type || ')', 'admin.html#templates', 'vendor', p_vendor, p_vendor, false)
      from public._rt_admins() a;
  exception when undefined_function then null; end;
  return public._template_req_json(r);
end $$;
revoke all on function public.template_request_submit(uuid, text, text) from public, anon;
grant execute on function public.template_request_submit(uuid, text, text) to authenticated;

create or replace function public.template_request_cancel(p_request uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.template_requests;
begin
  select * into r from public.template_requests where id = p_request for update;
  if not found or not public.vendor_perm(r.vendor_id, 'vendor_edit') then raise exception 'Only the shop owner can cancel this request'; end if;
  if r.status <> 'pending' then raise exception 'Only a request that is still waiting can be cancelled'; end if;
  update public.template_requests set status = 'cancelled', cancel_reason = 'Cancelled by the shop', updated_at = now() where id = p_request returning * into r;
  perform public._audit(r.vendor_id, 'template_request_cancelled', null, jsonb_build_object('request', r.id, 'template', r.template_key));
  return public._template_req_json(r);
end $$;
revoke all on function public.template_request_cancel(uuid) from public, anon;
grant execute on function public.template_request_cancel(uuid) to authenticated;

-- Studio: everything the Storefront tab needs (tier, layout state, prices for each template, requests)
create or replace function public.my_template_requests(p_vendor uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; l public.vendor_layouts; live text;
begin
  if not (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin()) then raise exception 'Only the shop owner or a sub-admin can see template requests'; end if;
  perform public._template_expire_unpaid();
  select * into v from public.vendors where id = p_vendor;
  select * into l from public.vendor_layouts where vendor_id = p_vendor;
  live := public._template_live(p_vendor);
  return jsonb_build_object(
    'tier', v.tier, 'can_request', public.vendor_perm(p_vendor, 'vendor_edit'), 'can_pay', public.vendor_perm(p_vendor, 'refunds'),
    'layout', jsonb_build_object('mode', coalesce(l.layout_mode, 'default'), 'template_key', l.template_key,
      'label', case when l.template_key is not null then public._template_label(l.template_key) end,
      'cover', l.template_cover, 'live', live, 'grace_until', l.template_grace_until,
      'in_grace', coalesce(l.template_grace_until > now() and live is not null and not public._template_covered(v.tier, l.template_cover), false),
      'custom', coalesce(l.layout_mode = 'custom', false)),
    'templates', (select jsonb_agg(public._template_quote(p_vendor, t.template_key) order by t.position) from public.template_fees t),
    'requests', coalesce((select jsonb_agg(public._template_req_json(r) order by r.created_at desc) from
                  (select * from public.template_requests where vendor_id = p_vendor order by created_at desc limit 20) r), '[]'::jsonb),
    'balance_cents', case when public.vendor_perm(p_vendor, 'refunds') then public._funds_bal(p_vendor) end);
end $$;
revoke all on function public.my_template_requests(uuid) from public, anon;
grant execute on function public.my_template_requests(uuid) to authenticated;

-- vendor pays an invoiced template fee from CC Cash (owner or sub-admin)
create or replace function public.template_invoice_pay(p_request uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.template_requests; b public.vendor_bills; bal bigint;
begin
  select * into r from public.template_requests where id = p_request;
  if not found or not public.vendor_perm(r.vendor_id, 'refunds') then raise exception 'Only the shop owner or a sub-admin can pay this'; end if;
  if r.status <> 'approved' or r.live_at is not null or r.bill_id is null then raise exception 'There is nothing to pay for this request'; end if;
  perform pg_advisory_xact_lock(hashtext('funds:' || r.vendor_id::text));
  select * into b from public.vendor_bills where id = r.bill_id for update;
  if b.status <> 'invoiced' or b.invoice_cents <= 0 then raise exception 'There is nothing to pay for this request'; end if;
  bal := public._funds_bal(r.vendor_id);
  if bal < b.invoice_cents then
    raise exception 'CC_CASH_LOW: Not enough CC Cash. % is still owed and your balance is %. Top up % or more and try again.',
      public._rt_money(b.invoice_cents / 100.0), public._rt_money(bal / 100.0), public._rt_money((b.invoice_cents - bal) / 100.0);
  end if;
  insert into public.vendor_funds_ledger(vendor_id, amount_cents, kind, note, ref, created_by)
    values (r.vendor_id, -b.invoice_cents, 'template', left('Storefront template: ' || public._template_label(r.template_key) || ' (invoice paid)', 200), b.id::text, auth.uid());
  update public.vendor_bills set from_funds_cents = from_funds_cents + invoice_cents, invoice_cents = 0, status = 'paid', paid_at = now() where id = b.id;
  perform public._audit(r.vendor_id, 'template_invoice_paid', null, jsonb_build_object('request', r.id, 'bill', b.id, 'cents', b.invoice_cents, 'by', 'cc_cash'));
  select * into r from public.template_requests where id = p_request;
  return public._template_req_json(r);
end $$;
revoke all on function public.template_invoice_pay(uuid) from public, anon;
grant execute on function public.template_invoice_pay(uuid) to authenticated;

-- a template bill becoming fully paid switches an approved request's template on (no second admin step)
create or replace function public.vendor_bills_template_paid_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare rid uuid;
begin
  if new.kind = 'template' and new.status = 'paid' and old.status is distinct from 'paid' then
    for rid in select id from public.template_requests where bill_id = new.id and status = 'approved' and live_at is null loop
      perform public._template_go_live(rid);
    end loop;
  end if;
  return new;
end $$;
revoke all on function public.vendor_bills_template_paid_trg() from public, anon, authenticated;
drop trigger if exists trg_vendor_bills_template_paid on public.vendor_bills;
create trigger trg_vendor_bills_template_paid after update on public.vendor_bills for each row execute function public.vendor_bills_template_paid_trg();

-- ---------- admin side (every function checks is_admin() and writes the audit log) ----------
create or replace function public.admin_template_requests(p_status text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare f public.platform_flags;
begin
  if not public.is_admin() then raise exception 'Only the platform admin can see template requests'; end if;
  perform public._template_expire_unpaid();
  f := public._flags();
  return jsonb_build_object(
    'requests', coalesce((select jsonb_agg(public._template_req_json(r) || jsonb_build_object('vendor_name', v.name, 'tier_now', v.tier,
        'owner_email', (select email from auth.users where id = v.owner_id),
        'quote_now', case when r.status = 'pending' then public._template_quote(r.vendor_id, r.template_key) end,
        'custom_layout', coalesce((select layout_mode = 'custom' from public.vendor_layouts where vendor_id = r.vendor_id), false))
        order by (r.status = 'pending') desc, (r.status = 'approved' and r.live_at is null) desc, r.created_at desc)
      from (select * from public.template_requests where p_status is null or status = p_status order by created_at desc limit 200) r
      join public.vendors v on v.id = r.vendor_id), '[]'::jsonb),
    'fees', jsonb_build_object('pro_discount_pct', f.template_pro_discount_pct, 'change_fee_cents', f.template_change_fee_cents,
      'templates', (select jsonb_agg(jsonb_build_object('template_key', template_key, 'label', label, 'setup_fee_cents', setup_fee_cents) order by position) from public.template_fees)),
    'shops', coalesce((select jsonb_agg(jsonb_build_object('vendor_id', v.id, 'vendor_name', v.name, 'tier', v.tier, 'mode', l.layout_mode,
        'template_key', l.template_key, 'label', public._template_label(l.template_key), 'cover', l.template_cover,
        'live', public._template_live(v.id), 'grace_until', l.template_grace_until) order by v.name)
      from public.vendor_layouts l join public.vendors v on v.id = l.vendor_id where l.template_key is not null), '[]'::jsonb));
end $$;
revoke all on function public.admin_template_requests(text) from public, anon;
grant execute on function public.admin_template_requests(text) to authenticated;

create or replace function public.admin_template_request_approve(p_request uuid, p_note text default null, p_waive boolean default false, p_waive_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.template_requests; v public.vendors; l public.vendor_layouts; q jsonb; amt bigint; bid uuid; b public.vendor_bills;
        n text := nullif(btrim(coalesce(p_note, '')), ''); wr text := nullif(btrim(coalesce(p_waive_reason, '')), '');
begin
  if not public.is_admin() then raise exception 'Only the platform admin can approve template requests'; end if;
  select * into r from public.template_requests where id = p_request for update;
  if not found then raise exception 'Request not found'; end if;
  if r.status <> 'pending' then raise exception 'This request has already been decided'; end if;
  if coalesce(p_waive, false) and (wr is null or char_length(wr) < 3) then raise exception 'Give a reason for waiving the fee'; end if;
  if char_length(coalesce(n, '')) > 300 or char_length(coalesce(wr, '')) > 300 then raise exception 'Keep notes under 300 characters'; end if;
  select * into v from public.vendors where id = r.vendor_id;
  if v.tier not in ('plus','pro','enterprise') then raise exception 'This shop is no longer on Plus+ or higher, so the request cannot be approved. Deny it, or wait for the shop to upgrade.'; end if;
  select * into l from public.vendor_layouts where vendor_id = r.vendor_id;
  if l.layout_mode = 'custom' then raise exception 'This shop has a custom layout. Custom layouts cannot use templates: switch the custom layout off first, or deny the request.'; end if;
  q := public._template_quote(r.vendor_id, r.template_key);   -- re-quoted at approval time
  if coalesce(p_waive, false) then amt := 0;
  else
    if (q->>'amount_cents') is null then
      raise exception 'The % for this template is not set yet. Set it under Template fees first, or tick Waive fee.',
        case when q->>'kind' = 'change' then 'change fee' else 'setup fee' end; end if;
    amt := (q->>'amount_cents')::bigint;
  end if;
  if amt > 0 then
    bid := public._settle(r.vendor_id, 'template', amt,
      left('Storefront template: ' || public._template_label(r.template_key) || case when q->>'kind' = 'change' then ' (change fee)' else ' (setup fee)' end, 200));
    select * into b from public.vendor_bills where id = bid;
  end if;
  update public.template_requests set status = 'approved', quote_kind = q->>'kind', request_type = case when q->>'kind' = 'change' then 'change' else 'new' end,
    fee_billed_cents = amt, bill_id = bid, fee_waived = coalesce(p_waive, false), waive_reason = case when coalesce(p_waive, false) then wr end,
    admin_note = n, decided_by = auth.uid(), decided_at = now(), updated_at = now() where id = r.id;
  perform public._audit(r.vendor_id, 'template_request_approved', r.requested_by, jsonb_build_object('request', r.id, 'template', r.template_key, 'kind', q->>'kind',
    'billed_cents', amt, 'bill', bid, 'waived', coalesce(p_waive, false), 'waive_reason', wr, 'invoiced_cents', coalesce(b.invoice_cents, 0)));
  if amt = 0 or b.status = 'settled' then
    perform public._template_go_live(r.id);
  else
    perform public._template_notify_team(r.vendor_id, 'Template approved: payment needed',
      public._template_label(r.template_key) || ': ' || public._rt_money(b.invoice_cents / 100.0) || ' is invoiced. Top up CC Cash and pay it from the Storefront tab.');
  end if;
  select * into r from public.template_requests where id = p_request;
  return public._template_req_json(r);
end $$;
revoke all on function public.admin_template_request_approve(uuid, text, boolean, text) from public, anon;
grant execute on function public.admin_template_request_approve(uuid, text, boolean, text) to authenticated;

create or replace function public.admin_template_request_deny(p_request uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.template_requests; rs text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not public.is_admin() then raise exception 'Only the platform admin can deny template requests'; end if;
  if rs is null or char_length(rs) < 3 then raise exception 'Give the shop a reason for denying the request'; end if;
  if char_length(rs) > 300 then raise exception 'Keep the reason under 300 characters'; end if;
  select * into r from public.template_requests where id = p_request for update;
  if not found then raise exception 'Request not found'; end if;
  if r.status <> 'pending' then raise exception 'This request has already been decided'; end if;
  update public.template_requests set status = 'denied', deny_reason = rs, decided_by = auth.uid(), decided_at = now(), updated_at = now() where id = r.id returning * into r;
  perform public._audit(r.vendor_id, 'template_request_denied', r.requested_by, jsonb_build_object('request', r.id, 'template', r.template_key, 'reason', rs));
  perform public._template_notify_team(r.vendor_id, 'Template request denied', public._template_label(r.template_key) || ': ' || rs);
  return public._template_req_json(r);
end $$;
revoke all on function public.admin_template_request_deny(uuid, text) from public, anon;
grant execute on function public.admin_template_request_deny(uuid, text) to authenticated;

-- office payment of an invoiced template fee (cash or transfer received by Carriacou Connect)
create or replace function public.admin_template_invoice_mark_paid(p_request uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.template_requests; b public.vendor_bills;
begin
  if not public.is_admin() then raise exception 'Only the platform admin can mark a template fee paid'; end if;
  select * into r from public.template_requests where id = p_request;
  if not found or r.status <> 'approved' or r.live_at is not null or r.bill_id is null then raise exception 'There is nothing to pay for this request'; end if;
  select * into b from public.vendor_bills where id = r.bill_id for update;
  if b.status <> 'invoiced' then raise exception 'There is nothing to pay for this request'; end if;
  update public.vendor_bills set status = 'paid', paid_at = now(),
    note = left(coalesce(note, '') || ' (invoice paid at the office' || coalesce(': ' || nullif(btrim(coalesce(p_note, '')), ''), '') || ')', 300) where id = b.id;
  perform public._audit(r.vendor_id, 'template_invoice_paid', null, jsonb_build_object('request', r.id, 'bill', b.id, 'cents', b.invoice_cents, 'by', 'office', 'note', p_note));
  select * into r from public.template_requests where id = p_request;
  return public._template_req_json(r);
end $$;
revoke all on function public.admin_template_invoice_mark_paid(uuid, text) from public, anon;
grant execute on function public.admin_template_invoice_mark_paid(uuid, text) to authenticated;

-- fee settings: p_fees {template_key: cents or null}. Null means "not set yet".
create or replace function public.admin_set_template_fees(p_fees jsonb, p_pro_discount_pct numeric, p_change_fee_cents bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare k text; val jsonb; c bigint;
begin
  if not public.is_admin() then raise exception 'Only the platform admin can set template fees'; end if;
  if p_pro_discount_pct is not null and (p_pro_discount_pct < 0 or p_pro_discount_pct > 100) then raise exception 'The Pro discount must be 0 to 100 percent'; end if;
  if p_change_fee_cents is not null and (p_change_fee_cents < 0 or p_change_fee_cents > 100000000) then raise exception 'The change fee must be EC$0 to EC$1,000,000'; end if;
  for k, val in select * from jsonb_each(coalesce(p_fees, '{}'::jsonb)) loop
    if not exists (select 1 from public.template_fees where template_key = k) then raise exception 'Unknown template %', k; end if;
    begin c := case when jsonb_typeof(val) = 'null' then null else (val #>> '{}')::bigint end;
    exception when others then raise exception 'Setup fees must be whole cents'; end;
    if c is not null and (c < 0 or c > 100000000) then raise exception 'Setup fees must be EC$0 to EC$1,000,000'; end if;
    update public.template_fees set setup_fee_cents = c, updated_at = now(), updated_by = auth.uid() where template_key = k;
  end loop;
  update public.platform_flags set template_pro_discount_pct = p_pro_discount_pct, template_change_fee_cents = p_change_fee_cents, updated_at = now(), updated_by = auth.uid() where id = 1;
  perform public._audit(null, 'template_fees_set', null, jsonb_build_object('fees', p_fees, 'pro_discount_pct', p_pro_discount_pct, 'change_fee_cents', p_change_fee_cents));
  return (public.admin_template_requests('none'))->'fees';
end $$;
revoke all on function public.admin_set_template_fees(jsonb, numeric, bigint) from public, anon;
grant execute on function public.admin_set_template_fees(jsonb, numeric, bigint) to authenticated;

-- direct admin fixes: switch a template off (kept, can be restored free) or restore the shop's existing template.
-- New templates and changes go through the request queue.
create or replace function public.admin_set_vendor_template(p_vendor uuid, p_key text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; l public.vendor_layouts;
begin
  if not public.is_admin() then raise exception 'Only the platform admin can switch a storefront template'; end if;
  select * into v from public.vendors where id = p_vendor;
  if not found then raise exception 'Shop not found'; end if;
  select * into l from public.vendor_layouts where vendor_id = p_vendor for update;
  if p_key is null then
    if l.layout_mode is distinct from 'template' then raise exception 'This shop does not have a template switched on'; end if;
    update public.vendor_layouts set layout_mode = 'default', note = left(nullif(btrim(coalesce(p_note, '')), ''), 300), updated_at = now(), updated_by = auth.uid() where vendor_id = p_vendor;
    perform public._audit(p_vendor, 'template_switched_off', null, jsonb_build_object('template', l.template_key, 'note', p_note));
  else
    if l.layout_mode = 'custom' then raise exception 'This shop has a custom layout. Custom layouts cannot use templates: switch the custom layout off first.'; end if;
    if l.template_key is distinct from p_key or l.template_cover is null then
      raise exception 'Restore only works for the template the shop already has. New templates and changes go through Template requests.'; end if;
    if not public._template_covered(v.tier, l.template_cover) and not coalesce(l.template_grace_until > now(), false) then
      raise exception 'This shop is not on a tier that covers this template and has no grace period left'; end if;
    update public.vendor_layouts set layout_mode = 'template', note = left(nullif(btrim(coalesce(p_note, '')), ''), 300), updated_at = now(), updated_by = auth.uid() where vendor_id = p_vendor;
    perform public._audit(p_vendor, 'template_restored', null, jsonb_build_object('template', p_key, 'note', p_note));
  end if;
  return public.shop_layout(p_vendor);
end $$;
revoke all on function public.admin_set_vendor_template(uuid, text, text) from public, anon;
grant execute on function public.admin_set_vendor_template(uuid, text, text) to authenticated;

-- =====================================================================================================
-- 5. Tier changes: 30-day grace period (worked out on read by _template_live; this only records the dates)
-- =====================================================================================================
create or replace function public.vendors_template_tier_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.vendor_layouts; g timestamptz;
begin
  if new.tier is not distinct from old.tier then return new; end if;
  select * into l from public.vendor_layouts where vendor_id = new.id for update;
  if not found or l.template_key is null or l.template_cover is null then return new; end if;
  if public._template_covered(new.tier, l.template_cover) then
    -- back on a covering tier (any time, even after the grace period): the template is live again, free
    if l.template_grace_until is not null then update public.vendor_layouts set template_grace_until = null where vendor_id = new.id; end if;
  elsif l.template_grace_until is null then
    g := now() + interval '30 days';
    update public.vendor_layouts set template_grace_until = g where vendor_id = new.id;
    perform public._audit(new.id, 'template_grace_started', null, jsonb_build_object('template', l.template_key, 'from', old.tier, 'to', new.tier, 'until', g));
    perform public._template_notify_team(new.id, 'Your template stays on until ' || to_char(g at time zone 'America/Grenada', 'DD Mon YYYY'),
      case when l.template_cover = 'enterprise' and new.tier in ('plus','pro') then 'Templates are included with Enterprise only. Request the template again to pay the add-on and keep it.'
           else 'Upgrade to Plus+ or higher to keep it. After that date your shop shows the default layout.' end);
  end if;
  return new;
end $$;
revoke all on function public.vendors_template_tier_trg() from public, anon, authenticated;
drop trigger if exists trg_vendors_template_tier on public.vendors;
create trigger trg_vendors_template_tier after update of tier on public.vendors for each row execute function public.vendors_template_tier_trg();

-- =====================================================================================================
-- 6. Template settings, opening hours, ready time, sections
-- =====================================================================================================
create table if not exists public.vendor_template_settings (
  vendor_id   uuid primary key references public.vendors(id) on delete cascade,
  tagline     text check (tagline is null or char_length(tagline) <= 120),
  banner_url  text check (banner_url is null or (char_length(banner_url) <= 500 and banner_url ~ '^https://')),
  logo_url    text check (logo_url is null or (char_length(logo_url) <= 500 and logo_url ~ '^https://')),
  accent      text check (accent is null or accent ~ '^#[0-9a-fA-F]{6}$'),
  ready_minutes int check (ready_minutes is null or ready_minutes between 1 and 600),
  busy_minutes  int check (busy_minutes is null or busy_minutes between 1 and 600),
  busy_until    timestamptz,
  accept_orders_when_closed boolean not null default false,
  updated_at  timestamptz not null default now(),
  updated_by  uuid
);
create table if not exists public.vendor_hours (
  id        bigint generated always as identity primary key,
  vendor_id uuid not null references public.vendors(id) on delete cascade,
  weekday   smallint not null check (weekday between 0 and 6),   -- 0 = Sunday (Carriacou time)
  opens     time not null,
  closes    time not null,
  constraint vendor_hours_range_ck check (closes > opens)
);
create index if not exists vendor_hours_vendor_idx on public.vendor_hours(vendor_id, weekday, opens);
create table if not exists public.vendor_hours_exceptions (
  vendor_id uuid not null references public.vendors(id) on delete cascade,
  day       date not null,
  closed    boolean not null default true,
  opens     time,
  closes    time,
  note      text check (note is null or char_length(note) <= 120),
  primary key (vendor_id, day),
  constraint vendor_hours_exc_ck check (closed or (opens is not null and closes is not null and closes > opens))
);
create table if not exists public.shop_sections (
  id         uuid primary key default gen_random_uuid(),
  vendor_id  uuid not null references public.vendors(id) on delete cascade,
  name       text not null check (char_length(btrim(name)) between 1 and 60),
  position   int not null default 0,
  created_at timestamptz not null default now()
);
create unique index if not exists shop_sections_name_uq on public.shop_sections(vendor_id, lower(name));
create index if not exists shop_sections_vendor_idx on public.shop_sections(vendor_id, position);
alter table public.products add column if not exists section_id uuid references public.shop_sections(id) on delete set null;
alter table public.orders add column if not exists ready_estimate_at timestamptz;

do $$ declare t text; begin
  foreach t in array array['vendor_template_settings','vendor_hours','vendor_hours_exceptions','shop_sections'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t || '_read', t);
    execute format('create policy %I on public.%I for select to anon, authenticated using (true)', t || '_read', t);   -- shop pages are public
    execute format('revoke insert, update, delete, truncate on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to anon, authenticated', t);
  end loop;
end $$;

-- a product's section must belong to the same shop
create or replace function public.products_section_guard() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.section_id is not null and not exists (select 1 from public.shop_sections s where s.id = new.section_id and s.vendor_id = new.vendor_id) then
    raise exception 'That section belongs to another shop'; end if;
  return new;
end $$;
revoke all on function public.products_section_guard() from public, anon, authenticated;
drop trigger if exists trg_products_section_guard on public.products;
create trigger trg_products_section_guard before insert or update of section_id, vendor_id on public.products for each row execute function public.products_section_guard();

-- opening hours, all in Carriacou time (America/Grenada, no daylight saving)
create or replace function public._shop_ranges(p_vendor uuid, p_day date) returns table(opens time, closes time)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare e public.vendor_hours_exceptions;
begin
  select * into e from public.vendor_hours_exceptions x where x.vendor_id = p_vendor and x.day = p_day;
  if found then
    if not e.closed then opens := e.opens; closes := e.closes; return next; end if;
    return;
  end if;
  return query select h.opens, h.closes from public.vendor_hours h where h.vendor_id = p_vendor and h.weekday = extract(dow from p_day)::int order by h.opens;
end $$;
revoke all on function public._shop_ranges(uuid, date) from public, anon, authenticated;

create or replace function public._shop_hours_set(p_vendor uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.vendor_hours where vendor_id = p_vendor);
$$;
revoke all on function public._shop_hours_set(uuid) from public, anon, authenticated;

-- no weekly hours set = no hours shown and orders are not limited
create or replace function public._shop_open_at(p_vendor uuid, p_at timestamptz) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select not public._shop_hours_set(p_vendor) or exists (select 1 from public._shop_ranges(p_vendor, (p_at at time zone 'America/Grenada')::date) r
     where (p_at at time zone 'America/Grenada')::time >= r.opens and (p_at at time zone 'America/Grenada')::time < r.closes);
$$;
revoke all on function public._shop_open_at(uuid, timestamptz) from public, anon, authenticated;

-- next opening at or after p_at (p_at itself when open), searching 14 days ahead; null = no opening ahead
create or replace function public._shop_next_open(p_vendor uuid, p_at timestamptz) returns timestamptz
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare d date := (p_at at time zone 'America/Grenada')::date; i int; r record; st timestamptz; en timestamptz;
begin
  if not public._shop_hours_set(p_vendor) then return p_at; end if;
  for i in 0..14 loop
    for r in select * from public._shop_ranges(p_vendor, d + i) loop
      st := ((d + i) + r.opens) at time zone 'America/Grenada'; en := ((d + i) + r.closes) at time zone 'America/Grenada';
      if p_at < en then return greatest(st, p_at); end if;
    end loop;
  end loop;
  return null;
end $$;
revoke all on function public._shop_next_open(uuid, timestamptz) from public, anon, authenticated;

-- when the current opening range ends (null when closed)
create or replace function public._shop_closes_at(p_vendor uuid, p_at timestamptz) returns timestamptz
language sql stable security definer set search_path = public, pg_temp as $$
  select ((p_at at time zone 'America/Grenada')::date + r.closes) at time zone 'America/Grenada'
    from public._shop_ranges(p_vendor, (p_at at time zone 'America/Grenada')::date) r
   where public._shop_hours_set(p_vendor) and (p_at at time zone 'America/Grenada')::time >= r.opens and (p_at at time zone 'America/Grenada')::time < r.closes limit 1;
$$;
revoke all on function public._shop_closes_at(uuid, timestamptz) from public, anon, authenticated;

create or replace function public._shop_ready_minutes(s public.vendor_template_settings) returns int
language sql stable set search_path = public, pg_temp as $$
  select case when s.busy_until > now() and s.busy_minutes is not null then s.busy_minutes else s.ready_minutes end;
$$;
revoke all on function public._shop_ready_minutes(public.vendor_template_settings) from public, anon, authenticated;

create or replace function public.shop_hours(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare isset boolean := public._shop_hours_set(p_vendor); op boolean;
begin
  op := public._shop_open_at(p_vendor, now());
  return jsonb_build_object('set', isset, 'tz', 'America/Grenada', 'open_now', case when isset then op end,
    'closes_at', case when isset and op then public._shop_closes_at(p_vendor, now()) end,
    'next_open', case when isset and not op then public._shop_next_open(p_vendor, now()) end,
    'hours', coalesce((select jsonb_agg(jsonb_build_object('weekday', weekday, 'opens', to_char(opens, 'HH24:MI'), 'closes', to_char(closes, 'HH24:MI')) order by weekday, opens)
                        from public.vendor_hours where vendor_id = p_vendor), '[]'::jsonb),
    'exceptions', coalesce((select jsonb_agg(jsonb_build_object('day', day, 'closed', closed, 'opens', to_char(opens, 'HH24:MI'), 'closes', to_char(closes, 'HH24:MI'), 'note', note) order by day)
                        from public.vendor_hours_exceptions where vendor_id = p_vendor and day >= (now() at time zone 'America/Grenada')::date), '[]'::jsonb));
end $$;
revoke all on function public.shop_hours(uuid) from public;
grant execute on function public.shop_hours(uuid) to anon, authenticated;

-- everything a template shop page needs. Public only while the template is live; the shop team (and admin) can preview any time.
create or replace function public.shop_storefront(p_vendor uuid, p_preview boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare k text := public._template_live(p_vendor); s public.vendor_template_settings; l public.vendor_layouts; pv boolean;
begin
  pv := coalesce(p_preview, false) and (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin());
  if k is null then
    if not pv then return jsonb_build_object('template', null); end if;
    select * into l from public.vendor_layouts where vendor_id = p_vendor;
    k := l.template_key;
  end if;
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  return jsonb_build_object('template', k, 'label', case when k is not null then public._template_label(k) end, 'live', public._template_live(p_vendor) is not null, 'preview', pv,
    'settings', jsonb_build_object('tagline', s.tagline, 'banner_url', s.banner_url, 'logo_url', s.logo_url, 'accent', s.accent,
       'ready_minutes', public._shop_ready_minutes(s), 'normal_ready_minutes', s.ready_minutes, 'busy', coalesce(s.busy_until > now() and s.busy_minutes is not null, false),
       'busy_minutes', s.busy_minutes, 'busy_until', s.busy_until, 'accept_orders_when_closed', coalesce(s.accept_orders_when_closed, false)),
    'sections', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'position', position) order by position, name) from public.shop_sections where vendor_id = p_vendor), '[]'::jsonb),
    'product_sections', coalesce((select jsonb_object_agg(p.id, p.section_id) from public.products p where p.vendor_id = p_vendor and p.section_id is not null and (p.active or pv)), '{}'::jsonb),
    'hours', public.shop_hours(p_vendor));
end $$;
revoke all on function public.shop_storefront(uuid, boolean) from public;
grant execute on function public.shop_storefront(uuid, boolean) to anon, authenticated;

create or replace function public.vendor_template_settings_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.vendor_layouts; tg text; bn text; lg text; ac text; rm int; bm int; bh numeric; bu timestamptz; acc boolean;
begin
  if not public.vendor_perm(p_vendor, 'vendor_edit') then raise exception 'Only the shop owner can change the storefront settings'; end if;
  select * into l from public.vendor_layouts where vendor_id = p_vendor;
  if l.template_key is null or l.template_cover is null then raise exception 'Your shop does not have a storefront template yet'; end if;
  tg := nullif(btrim(coalesce(p->>'tagline', '')), ''); bn := nullif(btrim(coalesce(p->>'banner_url', '')), ''); lg := nullif(btrim(coalesce(p->>'logo_url', '')), '');
  ac := nullif(btrim(coalesce(p->>'accent', '')), '');
  if char_length(coalesce(tg, '')) > 120 then raise exception 'Keep the tagline under 120 characters'; end if;
  if bn is not null and (bn !~ '^https://[^\s<>"'']+$' or char_length(bn) > 500) then raise exception 'The banner photo must be an https:// link'; end if;
  if lg is not null and (lg !~ '^https://[^\s<>"'']+$' or char_length(lg) > 500) then raise exception 'The logo must be an https:// link'; end if;
  if ac is not null and ac !~ '^#[0-9a-fA-F]{6}$' then raise exception 'The accent colour must look like #1a7f8e'; end if;
  begin
    rm := nullif(p->>'ready_minutes', '')::int; bm := nullif(p->>'busy_minutes', '')::int; bh := nullif(p->>'busy_hours', '')::numeric;
    acc := coalesce((p->>'accept_orders_when_closed')::boolean, false);
  exception when others then raise exception 'Ready times must be whole minutes'; end;
  if rm is not null and (rm < 1 or rm > 600) then raise exception 'The ready time must be 1 to 600 minutes'; end if;
  if bm is not null and (bm < 1 or bm > 600) then raise exception 'The busy ready time must be 1 to 600 minutes'; end if;
  if bh is not null and (bh <= 0 or bh > 12) then raise exception 'Busy mode can last up to 12 hours'; end if;
  bu := case when bm is not null and bh is not null then now() + make_interval(mins => round(bh * 60)::int) end;
  insert into public.vendor_template_settings(vendor_id, tagline, banner_url, logo_url, accent, ready_minutes, busy_minutes, busy_until, accept_orders_when_closed, updated_at, updated_by)
    values (p_vendor, tg, bn, lg, ac, rm, bm, bu, acc, now(), auth.uid())
  on conflict (vendor_id) do update set tagline = excluded.tagline, banner_url = excluded.banner_url, logo_url = excluded.logo_url, accent = excluded.accent,
    ready_minutes = excluded.ready_minutes, busy_minutes = excluded.busy_minutes, busy_until = excluded.busy_until,
    accept_orders_when_closed = excluded.accept_orders_when_closed, updated_at = now(), updated_by = auth.uid();
  perform public._audit(p_vendor, 'storefront_settings_saved', null, jsonb_build_object('ready_minutes', rm, 'busy_minutes', bm, 'busy_until', bu, 'accept_orders_when_closed', acc));
  return public.shop_storefront(p_vendor, true);
end $$;
revoke all on function public.vendor_template_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_template_settings_save(uuid, jsonb) to authenticated;

-- replace the weekly hours and the special dates. p_hours: [{weekday, opens 'HH:MI', closes}], p_exceptions: [{day, closed, opens, closes, note}]
create or replace function public.vendor_hours_save(p_vendor uuid, p_hours jsonb, p_exceptions jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare h jsonb; wd int; o time; c time; d date; cl boolean; today date := (now() at time zone 'America/Grenada')::date;
begin
  if not public.vendor_perm(p_vendor, 'vendor_edit') then raise exception 'Only the shop owner can change opening hours'; end if;
  if jsonb_typeof(coalesce(p_hours, '[]'::jsonb)) <> 'array' or jsonb_typeof(coalesce(p_exceptions, '[]'::jsonb)) <> 'array' then raise exception 'Hours must be a list'; end if;
  if jsonb_array_length(coalesce(p_hours, '[]'::jsonb)) > 21 then raise exception 'Up to 3 opening times per day'; end if;
  if jsonb_array_length(coalesce(p_exceptions, '[]'::jsonb)) > 60 then raise exception 'Up to 60 special dates'; end if;
  delete from public.vendor_hours where vendor_id = p_vendor;
  for h in select * from jsonb_array_elements(coalesce(p_hours, '[]'::jsonb)) loop
    begin wd := (h->>'weekday')::int; o := (h->>'opens')::time; c := (h->>'closes')::time;
    exception when others then raise exception 'Check the opening times (use HH:MM)'; end;
    if wd is null or wd < 0 or wd > 6 or o is null or c is null then raise exception 'Check the opening times (use HH:MM)'; end if;
    if c <= o then raise exception 'Closing time must be after opening time (% to %). Overnight hours are not supported yet.', to_char(o, 'HH24:MI'), to_char(c, 'HH24:MI'); end if;
    if exists (select 1 from public.vendor_hours x where x.vendor_id = p_vendor and x.weekday = wd and x.opens < c and o < x.closes) then raise exception 'Opening times on the same day overlap'; end if;
    if (select count(*) from public.vendor_hours x where x.vendor_id = p_vendor and x.weekday = wd) >= 3 then raise exception 'Up to 3 opening times per day'; end if;
    insert into public.vendor_hours(vendor_id, weekday, opens, closes) values (p_vendor, wd, o, c);
  end loop;
  delete from public.vendor_hours_exceptions where vendor_id = p_vendor;
  for h in select * from jsonb_array_elements(coalesce(p_exceptions, '[]'::jsonb)) loop
    begin d := (h->>'day')::date; o := nullif(h->>'opens', '')::time; c := nullif(h->>'closes', '')::time; cl := coalesce((h->>'closed')::boolean, true);
    exception when others then raise exception 'Check the special dates'; end;
    if d is null or d < today then continue; end if;   -- past dates are dropped
    if cl then
      insert into public.vendor_hours_exceptions(vendor_id, day, closed, note) values (p_vendor, d, true, left(nullif(btrim(coalesce(h->>'note', '')), ''), 120))
      on conflict (vendor_id, day) do update set closed = true, opens = null, closes = null, note = excluded.note;
    else
      if o is null or c is null or c <= o then raise exception 'Special hours on % need an opening and a later closing time', d; end if;
      insert into public.vendor_hours_exceptions(vendor_id, day, closed, opens, closes, note) values (p_vendor, d, false, o, c, left(nullif(btrim(coalesce(h->>'note', '')), ''), 120))
      on conflict (vendor_id, day) do update set closed = false, opens = excluded.opens, closes = excluded.closes, note = excluded.note;
    end if;
  end loop;
  perform public._audit(p_vendor, 'opening_hours_saved', null, jsonb_build_object('ranges', jsonb_array_length(coalesce(p_hours, '[]'::jsonb)), 'special_dates', jsonb_array_length(coalesce(p_exceptions, '[]'::jsonb))));
  return public.shop_hours(p_vendor);
end $$;
revoke all on function public.vendor_hours_save(uuid, jsonb, jsonb) from public, anon;
grant execute on function public.vendor_hours_save(uuid, jsonb, jsonb) to authenticated;

-- sections: p_sections is the full ordered list [{id (optional, keeps product links), name}]; sections left out are deleted
create or replace function public.vendor_sections_save(p_vendor uuid, p_sections jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare e jsonb; i int := 0; keep uuid[] := '{}'; sid uuid; nm text; names text[] := '{}';
begin
  if not public.vendor_perm(p_vendor, 'products_edit') then raise exception 'Only the shop owner or a sub-admin can change sections'; end if;
  if jsonb_typeof(coalesce(p_sections, '[]'::jsonb)) <> 'array' then raise exception 'Sections must be a list'; end if;
  if jsonb_array_length(coalesce(p_sections, '[]'::jsonb)) > 30 then raise exception 'Up to 30 sections'; end if;
  for e in select * from jsonb_array_elements(coalesce(p_sections, '[]'::jsonb)) loop
    nm := btrim(coalesce(e->>'name', ''));
    if char_length(nm) < 1 or char_length(nm) > 60 then raise exception 'Section names must be 1 to 60 characters'; end if;
    if lower(nm) = any(names) then raise exception 'Two sections are called "%"', nm; end if;
    names := names || lower(nm);
    begin sid := nullif(e->>'id', '')::uuid; exception when others then sid := null; end;
    if sid is not null and exists (select 1 from public.shop_sections where id = sid and vendor_id = p_vendor) then keep := keep || sid; end if;
  end loop;
  delete from public.shop_sections where vendor_id = p_vendor and not (id = any(keep));
  update public.shop_sections set name = 'tmp-' || id::text where vendor_id = p_vendor;   -- avoid name clashes while renaming
  for e in select * from jsonb_array_elements(coalesce(p_sections, '[]'::jsonb)) loop
    i := i + 1; nm := btrim(e->>'name');
    begin sid := nullif(e->>'id', '')::uuid; exception when others then sid := null; end;
    if sid is not null and sid = any(keep) then update public.shop_sections set name = nm, position = i where id = sid;
    else insert into public.shop_sections(vendor_id, name, position) values (p_vendor, nm, i); end if;
  end loop;
  perform public._audit(p_vendor, 'shop_sections_saved', null, jsonb_build_object('count', i));
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'position', position) order by position) from public.shop_sections where vendor_id = p_vendor), '[]'::jsonb);
end $$;
revoke all on function public.vendor_sections_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_sections_save(uuid, jsonb) to authenticated;

-- put products into sections: p_map {product_id: section_id or null}
create or replace function public.vendor_product_sections(p_vendor uuid, p_map jsonb) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare k text; val jsonb; n int := 0; sid uuid; pid uuid;
begin
  if not public.vendor_perm(p_vendor, 'products_edit') then raise exception 'Only the shop owner or a sub-admin can change sections'; end if;
  if jsonb_typeof(coalesce(p_map, '{}'::jsonb)) <> 'object' then raise exception 'Sections must be a map of products'; end if;
  for k, val in select * from jsonb_each(coalesce(p_map, '{}'::jsonb)) loop
    begin pid := k::uuid; sid := case when jsonb_typeof(val) = 'null' or val #>> '{}' = '' then null else (val #>> '{}')::uuid end;
    exception when others then raise exception 'Check the product sections'; end;
    if not exists (select 1 from public.products where id = pid and vendor_id = p_vendor) then raise exception 'That product belongs to another shop'; end if;
    update public.products set section_id = sid where id = pid and vendor_id = p_vendor;   -- products_section_guard checks the section's shop
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.vendor_product_sections(uuid, jsonb) from public, anon;
grant execute on function public.vendor_product_sections(uuid, jsonb) to authenticated;

-- =====================================================================================================
-- 7. Orders on live template shops: closed shops (vendor setting) and the ready time
-- =====================================================================================================
create or replace function public.orders_template_hours_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.vendor_template_settings; mins int; base timestamptz; nx timestamptz; nm text;
begin
  if public._template_live(new.vendor_id) is null then return new; end if;
  select * into s from public.vendor_template_settings where vendor_id = new.vendor_id;
  mins := public._shop_ready_minutes(s);
  if public._shop_open_at(new.vendor_id, now()) then
    base := now();
  else
    nx := public._shop_next_open(new.vendor_id, now());
    if not coalesce(s.accept_orders_when_closed, false) then
      select name into nm from public.vendors where id = new.vendor_id;
      raise exception 'SHOP_CLOSED: % is closed right now and is not taking orders until it opens%. Please try again then.', nm,
        coalesce(' (' || to_char(nx at time zone 'America/Grenada', 'FMDay FMHH12:MI AM') || ')', '');
    end if;
    base := nx;   -- pickup once the shop opens
  end if;
  if base is not null and (mins is not null or base > now()) then new.ready_estimate_at := base + make_interval(mins => coalesce(mins, 0)); end if;
  return new;
end $$;
revoke all on function public.orders_template_hours_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_template_hours on public.orders;
create trigger trg_orders_template_hours before insert on public.orders for each row execute function public.orders_template_hours_trg();

notify pgrst, 'reload schema';

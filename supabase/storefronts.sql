-- v1.25 Multiple storefronts (Multi_Storefront_Plan v2, Phases B and C).
-- Run AFTER storefront_options.sql and storefront_pizzeria.sql. Idempotent: safe to run more than once.
-- Re-run this file after storefront_templates.sql, storefront_options.sql, storefront_pizzeria.sql or analytics.sql if any of those is ever re-run
-- (it replaces _template_live, shop_layout, shop_storefront, the template request reads, vendor_pizza_starter, pizza_builder and order_items_take_stock).
-- What it adds:
--   * storefronts: every shop has a main storefront (#1, made from the shop as it is today, nothing changes for shoppers).
--     Pro shops can have up to 3 storefronts and Enterprise up to 20 (tier_limits.max_storefronts). Lite, Standard and Plus+ have 1.
--     The limit is checked in the database (request RPC + a trigger on the table), not only on screen.
--   * each extra storefront: own name, web address (vendor.html?s=<slug>), location, address, phone, pickup note and page type
--     (the standard shop page or any template, the same template more than once is fine).
--   * extra storefronts are requested by the shop owner and approved by the platform admin. One-off setup fee per extra storefront
--     (admin setting), plus the template fee for a template the shop does not have yet, or the cheaper template copy fee (admin setting)
--     for one it already has. Pro discount applies to the template part. Enterprise: no fees. Billed as kind 'setup' (CC Cash / invoice).
--   * one shared product list per shop; each storefront shows all products or a chosen list.
--   * Enterprise only: stock per location (a storefront can keep its own stock count for chosen products).
--   * orders remember their storefront (name and address copied at order time). The customer picks the pickup location at checkout.
--   * dropping below the tier limit: extra storefronts over the limit get 30 days, then pause until the shop upgrades again.
-- Payments stay as they are (mock mode is a platform setting, not changed here).

-- =====================================================================================================
-- 1. Limits and fees (admin settings)
-- =====================================================================================================
alter table public.tier_limits add column if not exists max_storefronts integer;
alter table public.tier_limits drop constraint if exists tier_limits_max_storefronts_ck;
alter table public.tier_limits add constraint tier_limits_max_storefronts_ck check (max_storefronts is null or max_storefronts between 1 and 100);
update public.tier_limits set max_storefronts = case tier when 'pro' then 3 when 'enterprise' then 20 else 1 end where max_storefronts is null;

alter table public.platform_flags add column if not exists storefront_setup_fee_cents bigint;   -- null = not set yet
alter table public.platform_flags add column if not exists template_copy_fee_cents bigint;      -- null = not set yet
alter table public.platform_flags drop constraint if exists platform_flags_storefront_setup_fee_ck;
alter table public.platform_flags add constraint platform_flags_storefront_setup_fee_ck check (storefront_setup_fee_cents is null or storefront_setup_fee_cents between 0 and 100000000);
alter table public.platform_flags drop constraint if exists platform_flags_template_copy_fee_ck;
alter table public.platform_flags add constraint platform_flags_template_copy_fee_ck check (template_copy_fee_cents is null or template_copy_fee_cents between 0 and 100000000);

-- =====================================================================================================
-- 2. Tables
-- =====================================================================================================
create table if not exists public.storefronts (
  id              uuid primary key default gen_random_uuid(),
  vendor_id       uuid not null references public.vendors(id) on delete cascade,
  name            text not null check (char_length(name) between 2 and 80),
  slug            text not null check (slug ~ '^[a-z0-9][a-z0-9-]{1,58}[a-z0-9]$'),
  template_key    text check (template_key is null or template_key in ('pizzeria','restaurant','auto_parts','building_supplies','food_store')),
  location_name   text check (location_name is null or char_length(location_name) <= 80),
  address         text check (address is null or char_length(address) <= 200),
  phone           text check (phone is null or char_length(phone) <= 30),
  pickup_note     text check (pickup_note is null or char_length(pickup_note) <= 200),
  is_primary      boolean not null default false,
  status          text not null default 'pending' check (status in ('pending','awaiting_payment','live','paused','denied','cancelled')),
  all_products    boolean not null default true,
  own_stock       boolean not null default false,
  position        integer not null default 0,
  request_note    text check (request_note is null or char_length(request_note) <= 300),
  quote           jsonb,
  fee_billed_cents bigint,
  fee_bill_id     uuid,
  fee_waived      boolean not null default false,
  waive_reason    text,
  admin_note      text,
  deny_reason     text,
  cancel_reason   text,
  grace_until     timestamptz,
  requested_by    uuid,
  decided_by      uuid,
  decided_at      timestamptz,
  live_at         timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create unique index if not exists storefronts_one_primary on public.storefronts(vendor_id) where is_primary;
create unique index if not exists storefronts_slug_uq on public.storefronts(slug) where status not in ('denied','cancelled');
create index if not exists storefronts_vendor_idx on public.storefronts(vendor_id, position);
create index if not exists storefronts_bill_idx on public.storefronts(fee_bill_id) where fee_bill_id is not null;

-- products a storefront shows when all_products is off
create table if not exists public.storefront_products (
  storefront_id uuid not null references public.storefronts(id) on delete cascade,
  product_id    uuid not null references public.products(id) on delete cascade,
  primary key (storefront_id, product_id)
);
create index if not exists storefront_products_product_idx on public.storefront_products(product_id);

-- Enterprise: stock kept at one location (only used while the storefront has own_stock on and the shop is on Enterprise)
create table if not exists public.storefront_stock (
  storefront_id uuid not null references public.storefronts(id) on delete cascade,
  product_id    uuid not null references public.products(id) on delete cascade,
  qty           integer not null default 0 check (qty between 0 and 1000000),
  updated_at    timestamptz not null default now(),
  primary key (storefront_id, product_id)
);
create index if not exists storefront_stock_product_idx on public.storefront_stock(product_id);

alter table public.orders add column if not exists storefront_id uuid references public.storefronts(id) on delete set null;
alter table public.orders add column if not exists storefront_name text;
alter table public.orders add column if not exists storefront_address text;
create index if not exists orders_storefront_idx on public.orders(storefront_id) where storefront_id is not null;
alter table public.order_items add column if not exists sf_stock_deducted integer not null default 0;

alter table public.storefronts enable row level security;
alter table public.storefront_products enable row level security;
alter table public.storefront_stock enable row level security;
revoke all on public.storefronts, public.storefront_products, public.storefront_stock from anon, authenticated;
grant select on public.storefronts, public.storefront_products, public.storefront_stock to authenticated;
drop policy if exists storefronts_team_read on public.storefronts;
create policy storefronts_team_read on public.storefronts for select to authenticated
  using (public.vendor_perm(vendor_id, 'orders_view') or public.is_admin());
drop policy if exists storefront_products_team_read on public.storefront_products;
create policy storefront_products_team_read on public.storefront_products for select to authenticated
  using (exists (select 1 from public.storefronts s where s.id = storefront_id and (public.vendor_perm(s.vendor_id, 'orders_view') or public.is_admin())));
drop policy if exists storefront_stock_team_read on public.storefront_stock;
create policy storefront_stock_team_read on public.storefront_stock for select to authenticated
  using (exists (select 1 from public.storefronts s where s.id = storefront_id and (public.vendor_perm(s.vendor_id, 'orders_view') or public.is_admin())));

-- =====================================================================================================
-- 3. Helpers
-- =====================================================================================================
create or replace function public._sf_slugify(p text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select coalesce(nullif(left(btrim(regexp_replace(lower(coalesce(p, '')), '[^a-z0-9]+', '-', 'g'), '-'), 50), ''), 'shop');
$$;
revoke all on function public._sf_slugify(text) from public, anon, authenticated;

-- a free web address: the wanted one, else wanted-2, wanted-3 ...
create or replace function public._sf_free_slug(p_want text, p_except uuid default null) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare b text := btrim(left(public._sf_slugify(p_want), 50), '-'); s text; i int := 1;
begin
  if char_length(b) < 3 then b := rpad(b, 3, '0'); end if;
  s := b;
  while exists (select 1 from public.storefronts where slug = s and status not in ('denied','cancelled') and id is distinct from p_except) loop
    i := i + 1; s := b || '-' || i;
  end loop;
  return s;
end $$;
revoke all on function public._sf_free_slug(text, uuid) from public, anon, authenticated;

create or replace function public._sf_max(p_vendor uuid) returns integer
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select t.max_storefronts from public.vendors v join public.tier_limits t on t.tier = v.tier where v.id = p_vendor), 1);
$$;
revoke all on function public._sf_max(uuid) from public, anon, authenticated;

-- is this storefront taking orders and shown to shoppers right now? (the main storefront follows the shop itself)
create or replace function public._sf_active(s public.storefronts) returns boolean
language sql stable set search_path = public, pg_temp as $$
  select s.is_primary or (s.status = 'live' and (s.grace_until is null or s.grace_until > now()));
$$;
revoke all on function public._sf_active(public.storefronts) from public, anon, authenticated;

create or replace function public._sf_primary(p_vendor uuid) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare sid uuid; v public.vendors;
begin
  select id into sid from public.storefronts where vendor_id = p_vendor and is_primary;
  if sid is not null then return sid; end if;
  select * into v from public.vendors where id = p_vendor;
  if not found then return null; end if;
  insert into public.storefronts(vendor_id, name, slug, is_primary, status, position, live_at)
    values (v.id, left(coalesce(nullif(btrim(v.name), ''), 'Main shop'), 80), public._sf_free_slug(v.name), true, 'live', 0, now())
  on conflict do nothing returning id into sid;
  if sid is null then select id into sid from public.storefronts where vendor_id = p_vendor and is_primary; end if;
  return sid;
end $$;
revoke all on function public._sf_primary(uuid) from public, anon, authenticated;

-- give extra storefronts over the tier limit 30 days, and clear the countdown when they fit again (oldest kept first)
create or replace function public._sf_recompute(p_vendor uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare mx int := public._sf_max(p_vendor); i int := 1; s record;
begin
  for s in select id, grace_until from public.storefronts where vendor_id = p_vendor and not is_primary and status in ('live','paused','awaiting_payment')
            order by (status = 'awaiting_payment'), position, created_at loop
    i := i + 1;
    if i <= mx then
      if s.grace_until is not null then update public.storefronts set grace_until = null, updated_at = now() where id = s.id; end if;
    elsif s.grace_until is null then
      update public.storefronts set grace_until = now() + interval '30 days', updated_at = now() where id = s.id;
    end if;
  end loop;
end $$;
revoke all on function public._sf_recompute(uuid) from public, anon, authenticated;

-- the main storefront's template (this is the v1.22 _template_live, unchanged)
create or replace function public._template_live_primary(p_vendor uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select case when l.layout_mode = 'template' and l.template_key is not null and l.template_cover is not null
               and (public._template_covered(v.tier, l.template_cover) or (l.template_grace_until is not null and l.template_grace_until > now()))
              then l.template_key end
    from public.vendor_layouts l join public.vendors v on v.id = l.vendor_id where l.vendor_id = p_vendor;
$$;
revoke all on function public._template_live_primary(uuid) from public, anon, authenticated;

-- v1.25: "does this shop run a template?" for the shop-wide template tools (item options, deals, opening hours, sections).
-- The main storefront's template first; if it has none, the first live extra storefront's template.
create or replace function public._template_live(p_vendor uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(public._template_live_primary(p_vendor),
    (select s.template_key from public.storefronts s
      where s.vendor_id = p_vendor and not s.is_primary and s.template_key is not null and public._sf_active(s)
      order by s.position, s.created_at limit 1));
$$;
revoke all on function public._template_live(uuid) from public, anon, authenticated;

-- does any active storefront of this shop use this template?
-- always true or false, never unknown: a shop with no template (no layout row, or none live) is not on this template.
-- (plain "=" to a missing primary template is NULL in SQL, and "NULL or false" is NULL, which "if not ..." would treat as a pass.)
create or replace function public._shop_has_template(p_vendor uuid, p_key text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(public._template_live_primary(p_vendor) = p_key, false)
      or exists (select 1 from public.storefronts s where s.vendor_id = p_vendor and not s.is_primary and s.template_key = p_key and public._sf_active(s));
$$;
revoke all on function public._shop_has_template(uuid, text) from public, anon, authenticated;
-- =====================================================================================================
-- 4. The main storefront keeps its own template: these v1.22 / v1.24 functions are the same as before, except that they read
--    _template_live_primary (the main storefront) or _shop_has_template, because _template_live now also counts extra storefronts.
-- =====================================================================================================
create or replace function public.shop_layout(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare l public.vendor_layouts; k text;
begin
  select * into l from public.vendor_layouts where vendor_id = p_vendor;
  if not found then return jsonb_build_object('mode', 'default', 'slug', null); end if;
  if l.layout_mode = 'custom' then return jsonb_build_object('mode', 'custom', 'slug', l.layout_slug); end if;
  k := public._template_live_primary(p_vendor);
  if k is not null then
    return jsonb_build_object('mode', 'template', 'slug', null, 'template', k,
      'grace_until', case when l.template_grace_until > now() then l.template_grace_until end);
  end if;
  return jsonb_build_object('mode', 'default', 'slug', l.layout_slug);
end $$;
revoke all on function public.shop_layout(uuid) from public;
grant execute on function public.shop_layout(uuid) to anon, authenticated;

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
  if public._template_live_primary(p_vendor) = p_key and q->>'kind' = 'restore' then raise exception 'This template is already on your shop'; end if;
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

create or replace function public.my_template_requests(p_vendor uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; l public.vendor_layouts; live text;
begin
  if not (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin()) then raise exception 'Only the shop owner or a sub-admin can see template requests'; end if;
  perform public._template_expire_unpaid();
  select * into v from public.vendors where id = p_vendor;
  select * into l from public.vendor_layouts where vendor_id = p_vendor;
  live := public._template_live_primary(p_vendor);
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
        'live', public._template_live_primary(v.id), 'grace_until', l.template_grace_until) order by v.name)
      from public.vendor_layouts l join public.vendors v on v.id = l.vendor_id where l.template_key is not null), '[]'::jsonb));
end $$;
revoke all on function public.admin_template_requests(text) from public, anon;
grant execute on function public.admin_template_requests(text) to authenticated;

create or replace function public.vendor_pizza_starter(p_vendor uuid, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare g jsonb; gid uuid; ids jsonb := '[]'::jsonb; made jsonb := '[]'::jsonb; sz jsonb; s_small uuid; s_med uuid; s_large uuid;
  spec jsonb; mk boolean; pname text; base numeric; pid uuid; pnew boolean := false; sec uuid; tops jsonb := '[]'::jsonb; t record;
begin
  perform public._opt_editor(p_vendor, true);
  if not public._shop_has_template(p_vendor, 'pizzeria') then raise exception 'The Pizza Builder setup is part of the Pizzeria template'; end if;
  p := coalesce(p, '{}'::jsonb);
  begin mk := coalesce((p->>'create_product')::boolean, true); base := coalesce(nullif(p->>'base_price_xcd', '')::numeric, 20);
  exception when others then raise exception 'Check the base price'; end;
  pname := coalesce(nullif(btrim(coalesce(p->>'product_name', '')), ''), 'Build your own pizza');
  if mk and (base < 0 or base > 10000 or round(base, 2) <> base) then raise exception 'The base price must be EC$0 to EC$10,000 with at most two decimals'; end if;
  if mk and (char_length(pname) < 2 or char_length(pname) > 120) then raise exception 'Item names must be 2 to 120 characters'; end if;

  -- 1. Size (the size group sets the price of per-size toppings)
  select og.id into gid from public.option_groups og where og.vendor_id = p_vendor and og.active and lower(og.name) = 'size';
  if gid is null then
    sz := public.vendor_option_group_save(p_vendor, jsonb_build_object('name', 'Size', 'is_size', true, 'required', true, 'max_picks', 1,
            'options', jsonb_build_array(jsonb_build_object('name', 'Small (10 in)', 'price_xcd', 0), jsonb_build_object('name', 'Medium (12 in)', 'price_xcd', 8),
                                         jsonb_build_object('name', 'Large (14 in)', 'price_xcd', 15))));
    gid := (sz->>'id')::uuid; made := made || to_jsonb('Size'::text);
  end if;
  ids := ids || jsonb_build_array(jsonb_build_object('group_id', gid));
  select it.id into s_small from public.option_items it where it.group_id = gid and it.active order by it.position, it.name limit 1;
  select it.id into s_med from public.option_items it where it.group_id = gid and it.active order by it.position, it.name offset 1 limit 1;
  select it.id into s_large from public.option_items it where it.group_id = gid and it.active order by it.position, it.name offset 2 limit 1;

  -- 2. Crust, Sauce, Cheese (single or few choices, the classic ones included)
  for spec in select * from jsonb_array_elements(jsonb_build_array(
      jsonb_build_object('name', 'Crust', 'required', true, 'max_picks', 1, 'free_rule', 'included', 'options', jsonb_build_array(
        jsonb_build_object('name', 'Classic', 'price_xcd', 0, 'included', true), jsonb_build_object('name', 'Thin', 'price_xcd', 0, 'included', true),
        jsonb_build_object('name', 'Thick', 'price_xcd', 2), jsonb_build_object('name', 'Stuffed crust', 'price_xcd', 5))),
      jsonb_build_object('name', 'Sauce', 'required', true, 'max_picks', 1, 'free_rule', 'included', 'options', jsonb_build_array(
        jsonb_build_object('name', 'Tomato', 'price_xcd', 0, 'included', true), jsonb_build_object('name', 'BBQ', 'price_xcd', 1.5),
        jsonb_build_object('name', 'Garlic white sauce', 'price_xcd', 1.5))),
      jsonb_build_object('name', 'Cheese', 'required', false, 'max_picks', 3, 'free_rule', 'included', 'options', jsonb_build_array(
        jsonb_build_object('name', 'Mozzarella', 'price_xcd', 0, 'included', true), jsonb_build_object('name', 'Extra mozzarella', 'price_xcd', 3),
        jsonb_build_object('name', 'Cheddar', 'price_xcd', 3), jsonb_build_object('name', 'Feta', 'price_xcd', 4)))))
  loop
    select og.id into gid from public.option_groups og where og.vendor_id = p_vendor and og.active and lower(og.name) = lower(spec->>'name');
    if gid is null then gid := (public.vendor_option_group_save(p_vendor, spec)->>'id')::uuid; made := made || to_jsonb(spec->>'name'); end if;
    ids := ids || jsonb_build_array(jsonb_build_object('group_id', gid));
  end loop;

  -- 3. Toppings: whole, left or right half (a half costs the full price), a price for each size
  select og.id into gid from public.option_groups og where og.vendor_id = p_vendor and og.active and lower(og.name) = 'toppings';
  if gid is null then
    for t in select * from (values ('Pepperoni', 3::numeric, 4::numeric, 5::numeric, 1), ('Ham', 3, 4, 5, 2), ('Bacon', 3, 4, 5, 3), ('Italian sausage', 3, 4, 5, 4),
                                   ('Jerk chicken', 3.5, 4.5, 6, 5), ('Ground beef', 3, 4, 5, 6), ('Mushrooms', 2, 3, 4, 7), ('Onion', 2, 3, 4, 8),
                                   ('Green peppers', 2, 3, 4, 9), ('Black olives', 2, 3, 4, 10), ('Pineapple', 2, 3, 4, 11), ('Jalapeños', 2, 3, 4, 12),
                                   ('Tomato', 2, 3, 4, 13), ('Spinach', 2, 3, 4, 14), ('Sweet corn', 2, 3, 4, 15)) as v(nm, ps, pm, pl, pos) order by pos
    loop
      tops := tops || jsonb_build_array(jsonb_build_object('name', t.nm, 'price_xcd', t.ps,
                'size_prices', jsonb_strip_nulls(jsonb_build_object(coalesce(s_small::text, 'x1'), case when s_small is not null then t.ps end,
                                                                     coalesce(s_med::text, 'x2'), case when s_med is not null then t.pm end,
                                                                     coalesce(s_large::text, 'x3'), case when s_large is not null then t.pl end))));
    end loop;
    gid := (public.vendor_option_group_save(p_vendor, jsonb_build_object('name', 'Toppings', 'required', false, 'min_picks', 0, 'max_picks', 10,
             'free_picks', 0, 'free_rule', 'cheapest', 'allow_half', true, 'price_mode', case when s_small is not null then 'per_size' else 'flat' end,
             'options', tops))->>'id')::uuid;
    made := made || to_jsonb('Toppings'::text);
  end if;
  ids := ids || jsonb_build_array(jsonb_build_object('group_id', gid));

  -- 4. Optionally the "Build your own pizza" item in a Pizzas section (one product for the plan limit; the groups never count)
  if mk then
    select id into pid from public.products where vendor_id = p_vendor and lower(name) = lower(pname) order by created_at limit 1;
    if pid is null then
      select id into sec from public.shop_sections where vendor_id = p_vendor and lower(name) = 'pizzas';
      if sec is null and (select count(*) from public.shop_sections where vendor_id = p_vendor) < 30 then
        insert into public.shop_sections(vendor_id, name, position)
        values (p_vendor, 'Pizzas', coalesce((select min(position) from public.shop_sections where vendor_id = p_vendor), 1) - 1) returning id into sec;
      end if;
      insert into public.products(vendor_id, name, description, price_xcd, category, active, section_id)
      values (p_vendor, pname, 'Choose your size, crust, sauce, cheese and toppings. Toppings can go on the whole pizza or on one half.', base, 'food', true, sec)
      returning id into pid;
      pnew := true;
    end if;
    if pnew or not exists (select 1 from public.product_option_groups where product_id = pid) then
      perform public.vendor_product_options_save(p_vendor, pid, jsonb_build_object('groups', ids, 'preset_mode', 'none', 'line_note_enabled', true));
    end if;
  end if;
  perform public._audit(p_vendor, 'pizza_starter', null, jsonb_build_object('groups_made', made, 'product_id', pid, 'product_created', pnew));
  return jsonb_build_object('groups_made', made, 'groups', ids, 'product_id', pid, 'product_created', pnew);
end $$;
revoke all on function public.vendor_pizza_starter(uuid, jsonb) from public, anon;
grant execute on function public.vendor_pizza_starter(uuid, jsonb) to authenticated;

create or replace function public.pizza_builder(p_product uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r jsonb; v uuid; so boolean;
begin
  r := public.product_options(p_product);
  v := (r->>'vendor_id')::uuid;
  select coalesce(sold_out_until > now(), false) into so from public.products where id = p_product;
  return r || jsonb_build_object('template', case when public._shop_has_template(v, 'pizzeria') then 'pizzeria' else public._template_live(v) end, 'sold_out', so,
    'orderable', coalesce((r->>'orderable')::boolean, false) and not so,
    'reason', case when so then to_jsonb('Sold out today. Please check back tomorrow.'::text) else r->'reason' end);
end $$;
revoke all on function public.pizza_builder(uuid) from public;
grant execute on function public.pizza_builder(uuid) to anon, authenticated;

-- the template page data (settings, sections, hours) for template key k. Shared by the main page and extra storefronts.
create or replace function public._shop_storefront_body(p_vendor uuid, k text, pv boolean, p_live boolean) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.vendor_template_settings;
begin
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  return jsonb_build_object('template', k, 'label', case when k is not null then public._template_label(k) end, 'live', p_live, 'preview', pv,
    'settings', jsonb_build_object('tagline', s.tagline, 'banner_url', s.banner_url, 'logo_url', s.logo_url, 'accent', s.accent,
       'ready_minutes', public._shop_ready_minutes(s), 'normal_ready_minutes', s.ready_minutes, 'busy', coalesce(s.busy_until > now() and s.busy_minutes is not null, false),
       'busy_minutes', s.busy_minutes, 'busy_until', s.busy_until, 'accept_orders_when_closed', coalesce(s.accept_orders_when_closed, false)),
    'sections', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'position', position) order by position, name) from public.shop_sections where vendor_id = p_vendor), '[]'::jsonb),
    'product_sections', coalesce((select jsonb_object_agg(p.id, p.section_id) from public.products p where p.vendor_id = p_vendor and p.section_id is not null and (p.active or pv)), '{}'::jsonb),
    'hours', public.shop_hours(p_vendor));
end $$;
revoke all on function public._shop_storefront_body(uuid, text, boolean, boolean) from public, anon, authenticated;

-- the main storefront's template page (v1.22 shop_storefront, same output)
create or replace function public.shop_storefront(p_vendor uuid, p_preview boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare k text := public._template_live_primary(p_vendor); l public.vendor_layouts; pv boolean;
begin
  pv := coalesce(p_preview, false) and (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin());
  if k is null then
    if not pv then return jsonb_build_object('template', null); end if;
    select * into l from public.vendor_layouts where vendor_id = p_vendor;
    k := l.template_key;
  end if;
  return public._shop_storefront_body(p_vendor, k, pv, public._template_live_primary(p_vendor) is not null);
end $$;
revoke all on function public.shop_storefront(uuid, boolean) from public;
grant execute on function public.shop_storefront(uuid, boolean) to anon, authenticated;

-- =====================================================================================================
-- 5. Every shop gets its main storefront (#1). Existing shops are moved in unchanged; new shops get one when they are made.
-- =====================================================================================================
do $$ declare r record; begin
  for r in select v.id from public.vendors v where not exists (select 1 from public.storefronts s where s.vendor_id = v.id and s.is_primary) order by v.created_at nulls last, v.id loop
    perform public._sf_primary(r.id);
  end loop;
end $$;

create or replace function public.vendors_sf_primary_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._sf_primary(new.id);
  return null;
end $$;
revoke all on function public.vendors_sf_primary_trg() from public, anon, authenticated;
drop trigger if exists trg_vendors_sf_primary on public.vendors;
create trigger trg_vendors_sf_primary after insert on public.vendors for each row execute function public.vendors_sf_primary_trg();

-- the main storefront's name follows the shop name while the owner has not renamed it
create or replace function public.vendors_sf_rename_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.storefronts set name = left(new.name, 80), updated_at = now()
   where vendor_id = new.id and is_primary and name = left(old.name, 80) and char_length(btrim(coalesce(new.name, ''))) >= 2;
  return null;
end $$;
revoke all on function public.vendors_sf_rename_trg() from public, anon, authenticated;
drop trigger if exists trg_vendors_sf_rename on public.vendors;
create trigger trg_vendors_sf_rename after update of name on public.vendors for each row when (new.name is distinct from old.name)
  execute function public.vendors_sf_rename_trg();

-- plan changes: over the limit -> 30 days; back within the limit -> the countdown is cleared
create or replace function public.vendors_sf_tier_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._sf_recompute(new.id);
  return null;
end $$;
revoke all on function public.vendors_sf_tier_trg() from public, anon, authenticated;
drop trigger if exists trg_vendors_sf_tier on public.vendors;
create trigger trg_vendors_sf_tier after update of tier on public.vendors for each row when (new.tier is distinct from old.tier)
  execute function public.vendors_sf_tier_trg();

-- the tier limit, enforced on the table itself (whatever path adds or brings back a storefront)
create or replace function public.storefronts_limit_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare n int; mx int;
begin
  if new.is_primary then
    if tg_op = 'UPDATE' and (new.status <> 'live') then raise exception 'The main storefront cannot be paused or removed'; end if;
    return new;
  end if;
  if tg_op = 'UPDATE' and old.is_primary then raise exception 'The main storefront cannot be changed into an extra one'; end if;
  if new.status not in ('pending','awaiting_payment','live','paused') then return new; end if;
  if tg_op = 'UPDATE' and old.status in ('pending','awaiting_payment','live','paused') then return new; end if;
  perform pg_advisory_xact_lock(hashtext('storefronts:' || new.vendor_id::text));
  mx := public._sf_max(new.vendor_id);
  select count(*) into n from public.storefronts
   where vendor_id = new.vendor_id and id <> new.id and status in ('pending','awaiting_payment','live','paused');
  if n + 1 > mx then
    raise exception 'STOREFRONT_LIMIT: Your plan allows % storefront%. Pro shops can have up to 3 and Enterprise shops up to 20.',
      mx, case when mx = 1 then '' else 's' end;
  end if;
  return new;
end $$;
revoke all on function public.storefronts_limit_trg() from public, anon, authenticated;
drop trigger if exists trg_storefronts_limit on public.storefronts;
create trigger trg_storefronts_limit before insert or update of status, is_primary on public.storefronts for each row execute function public.storefronts_limit_trg();

-- =====================================================================================================
-- 6. Fees: what an extra storefront costs (worked out by the server; the screen only shows it)
-- =====================================================================================================
create or replace function public._sf_quote(p_vendor uuid, p_template text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v public.vendors; f public.platform_flags := public._flags(); mx int; used int; setup bigint; tpl bigint; full_tpl bigint; kind text := 'none';
  disc numeric; owned boolean := false; fee_set boolean := true; ent boolean;
begin
  select * into v from public.vendors where id = p_vendor;
  if not found then raise exception 'Shop not found'; end if;
  if p_template is not null and not exists (select 1 from public.template_fees where template_key = p_template) then raise exception 'Unknown template'; end if;
  mx := public._sf_max(p_vendor);
  select count(*) into used from public.storefronts where vendor_id = p_vendor and status in ('pending','awaiting_payment','live','paused');
  ent := v.tier = 'enterprise';
  disc := case when v.tier = 'pro' then coalesce(f.template_pro_discount_pct, 0) else 0 end;
  setup := case when ent then 0 else f.storefront_setup_fee_cents end;
  if setup is null then fee_set := false; end if;
  if p_template is null then tpl := 0;
  else
    owned := public._template_live_primary(p_vendor) = p_template
      or exists (select 1 from public.vendor_layouts l where l.vendor_id = p_vendor and l.template_key = p_template and l.template_cover is not null)
      or exists (select 1 from public.storefronts s where s.vendor_id = p_vendor and not s.is_primary and s.template_key = p_template and s.status in ('live','paused','awaiting_payment'));
    kind := case when owned then 'copy' else 'template' end;
    full_tpl := case when owned then f.template_copy_fee_cents else (select setup_fee_cents from public.template_fees where template_key = p_template) end;
    if ent then tpl := 0;
    elsif full_tpl is null then tpl := null; fee_set := false;
    else tpl := round(full_tpl * (100 - disc) / 100.0)::bigint; end if;
  end if;
  return jsonb_build_object('tier', v.tier, 'max', mx, 'used', used, 'eligible', used < mx,
    'reason', case when used < mx then null when mx = 1 then 'Your plan has 1 storefront. Pro shops can have up to 3 storefronts and Enterprise shops up to 20.'
                   else 'You have used all ' || mx || ' storefronts on your plan.' || case when v.tier <> 'enterprise' then ' Enterprise shops can have up to 20.' else '' end end,
    'template_key', p_template, 'template_label', case when p_template is null then 'Standard shop page' else public._template_label(p_template) end,
    'template_kind', kind, 'included', ent,
    'setup_fee_cents', setup, 'template_fee_cents', tpl, 'template_full_cents', full_tpl, 'pro_discount_pct', case when v.tier = 'pro' and p_template is not null then disc end,
    'fee_set', fee_set, 'total_cents', case when fee_set then coalesce(setup, 0) + coalesce(tpl, 0) end);
end $$;
revoke all on function public._sf_quote(uuid, text) from public, anon, authenticated;

create or replace function public.storefront_fee_quote(p_vendor uuid, p_template text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.vendor_perm(p_vendor, 'orders_view') and not public.is_admin() then raise exception 'Only the shop team can see this'; end if;
  return public._sf_quote(p_vendor, nullif(p_template, ''));
end $$;
revoke all on function public.storefront_fee_quote(uuid, text) from public, anon;
grant execute on function public.storefront_fee_quote(uuid, text) to authenticated;

-- =====================================================================================================
-- 7. Reading storefronts (shop team)
-- =====================================================================================================
create or replace function public._sf_json(s public.storefronts, p_full boolean) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', s.id, 'vendor_id', s.vendor_id, 'name', s.name, 'slug', s.slug, 'is_primary', s.is_primary,
    'template_key', case when s.is_primary then public._template_live_primary(s.vendor_id) else s.template_key end,
    'template_label', case when (case when s.is_primary then public._template_live_primary(s.vendor_id) else s.template_key end) is null then 'Standard shop page'
                           else public._template_label(case when s.is_primary then public._template_live_primary(s.vendor_id) else s.template_key end) end,
    'location_name', s.location_name, 'address', s.address, 'phone', s.phone, 'pickup_note', s.pickup_note,
    'status', s.status, 'active', public._sf_active(s), 'grace_until', s.grace_until, 'position', s.position,
    'all_products', s.all_products, 'own_stock', s.own_stock,
    'product_ids', case when s.all_products then null else coalesce((select jsonb_agg(sp.product_id) from public.storefront_products sp where sp.storefront_id = s.id), '[]'::jsonb) end)
  || case when p_full then jsonb_build_object('request_note', s.request_note, 'quote', s.quote, 'fee_billed_cents', s.fee_billed_cents, 'fee_waived', s.fee_waived,
    'admin_note', s.admin_note, 'deny_reason', s.deny_reason, 'cancel_reason', s.cancel_reason, 'created_at', s.created_at, 'decided_at', s.decided_at, 'live_at', s.live_at,
    'stock', case when s.own_stock then coalesce((select jsonb_object_agg(ss.product_id, ss.qty) from public.storefront_stock ss where ss.storefront_id = s.id), '{}'::jsonb) end,
    'bill', (select jsonb_build_object('id', b.id, 'status', b.status, 'total_cents', b.total_cents, 'invoice_cents', b.invoice_cents,
                                       'from_funds_cents', b.from_funds_cents, 'paid_at', b.paid_at) from public.vendor_bills b where b.id = s.fee_bill_id))
  else '{}'::jsonb end;
$$;
revoke all on function public._sf_json(public.storefronts, boolean) from public, anon, authenticated;

-- approved but unpaid for 30 days: cancelled, bill cancelled, CC Cash already taken is returned (same rule as templates)
create or replace function public._sf_expire_unpaid() returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare r record; n int := 0;
begin
  for r in select s.id, s.vendor_id, s.name, b.id as bid, b.from_funds_cents
             from public.storefronts s join public.vendor_bills b on b.id = s.fee_bill_id
            where s.status = 'awaiting_payment' and b.status = 'invoiced' and s.decided_at < now() - interval '30 days'
            for update of s loop
    update public.storefronts set status = 'cancelled', cancel_reason = 'Payment not received', updated_at = now() where id = r.id;
    update public.vendor_bills set status = 'cancelled', note = left(coalesce(note, '') || ' (cancelled: payment not received)', 300) where id = r.bid;
    if r.from_funds_cents > 0 then
      insert into public.vendor_funds_ledger(vendor_id, amount_cents, kind, note, ref)
        values (r.vendor_id, r.from_funds_cents, 'adjustment', 'Storefront request cancelled: CC Cash returned', r.bid::text);
    end if;
    perform public._audit(r.vendor_id, 'storefront_request_expired', null, jsonb_build_object('storefront', r.id, 'bill', r.bid, 'returned_cents', r.from_funds_cents));
    perform public._template_notify_team(r.vendor_id, 'Storefront request cancelled', r.name || ': the fee was not paid within 30 days.');
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public._sf_expire_unpaid() from public, anon, authenticated;

create or replace function public.vendor_storefronts(p_vendor uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; f public.platform_flags := public._flags();
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'orders_view') and not public.is_admin() then raise exception 'Only the shop team can see storefronts'; end if;
  perform public._sf_expire_unpaid();
  perform public._sf_primary(p_vendor);
  select * into v from public.vendors where id = p_vendor;
  return jsonb_build_object('vendor_id', v.id, 'vendor_name', v.name, 'tier', v.tier, 'max', public._sf_max(p_vendor),
    'used', (select count(*) from public.storefronts where vendor_id = p_vendor and status in ('pending','awaiting_payment','live','paused')),
    'can_request', public.vendor_perm(p_vendor, 'vendor_edit'), 'can_edit', public.vendor_perm(p_vendor, 'products_edit'),
    'can_pay', public.vendor_perm(p_vendor, 'refunds'), 'stock_per_location', v.tier = 'enterprise',
    'fees', jsonb_build_object('setup_fee_cents', f.storefront_setup_fee_cents, 'copy_fee_cents', f.template_copy_fee_cents, 'pro_discount_pct', f.template_pro_discount_pct),
    'storefronts', coalesce((select jsonb_agg(public._sf_json(s, true) order by s.is_primary desc, s.position, s.created_at) from public.storefronts s
                              where s.vendor_id = p_vendor and s.status <> 'cancelled' and not (s.status = 'denied' and s.decided_at < now() - interval '60 days')), '[]'::jsonb),
    'sales', coalesce((select jsonb_agg(jsonb_build_object('storefront_id', x.sid, 'orders', x.n, 'sales_xcd', x.t)) from (
        select coalesce(o.storefront_id, (select id from public.storefronts where vendor_id = p_vendor and is_primary)) sid, count(*) n, coalesce(sum(o.total_xcd), 0) t
          from public.orders o where o.vendor_id = p_vendor and o.status <> 'cancelled' and o.created_at > now() - interval '30 days' group by 1) x), '[]'::jsonb));
end $$;
revoke all on function public.vendor_storefronts(uuid) from public, anon;
grant execute on function public.vendor_storefronts(uuid) to authenticated;

-- =====================================================================================================
-- 8. Shop owner: ask for an extra storefront, cancel the request, pay its invoice, pause or reopen it
-- =====================================================================================================
create or replace function public._sf_clean(p jsonb, k text, mx int) returns text
language plpgsql immutable set search_path = public, pg_temp as $$
declare t text := nullif(btrim(coalesce(p->>k, '')), '');
begin
  if t is not null and char_length(t) > mx then raise exception 'Keep the % under % characters', replace(k, '_', ' '), mx; end if;
  return t;
end $$;
revoke all on function public._sf_clean(jsonb, text, int) from public, anon, authenticated;

create or replace function public.storefront_request_submit(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vendors; q jsonb; nm text; sl text; tk text; s public.storefronts; nt text;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'vendor_edit') then raise exception 'Only the shop owner can ask for another storefront'; end if;
  select * into v from public.vendors where id = p_vendor;
  if v.status is distinct from 'approved' then raise exception 'Your shop must be approved before it can add storefronts'; end if;
  p := coalesce(p, '{}'::jsonb);
  nm := public._sf_clean(p, 'name', 80);
  if nm is null or char_length(nm) < 2 then raise exception 'Give the storefront a name (2 to 80 characters)'; end if;
  tk := nullif(btrim(coalesce(p->>'template_key', '')), '');
  if tk = 'default' then tk := null; end if;
  if tk is not null and not exists (select 1 from public.template_fees where template_key = tk) then raise exception 'Unknown template'; end if;
  if tk is not null and v.tier not in ('plus','pro','enterprise') then raise exception 'Storefront templates are for Plus+, Pro and Enterprise'; end if;
  sl := lower(btrim(coalesce(p->>'slug', '')));
  if sl = '' then sl := public._sf_free_slug(nm);
  elsif sl !~ '^[a-z0-9][a-z0-9-]{1,58}[a-z0-9]$' then raise exception 'The web address can use a to z, 0 to 9 and dashes (3 to 60 characters)';
  elsif exists (select 1 from public.storefronts where slug = sl and status not in ('denied','cancelled')) then raise exception 'That web address is taken. Try %', public._sf_free_slug(sl);
  end if;
  nt := public._sf_clean(p, 'note', 300);
  q := public._sf_quote(p_vendor, tk);
  if not (q->>'eligible')::boolean then raise exception 'STOREFRONT_LIMIT: %', q->>'reason'; end if;
  insert into public.storefronts(vendor_id, name, slug, template_key, location_name, address, phone, pickup_note, is_primary, status, position, request_note, quote, requested_by)
    values (p_vendor, nm, sl, tk, public._sf_clean(p, 'location_name', 80), public._sf_clean(p, 'address', 200), public._sf_clean(p, 'phone', 30),
            public._sf_clean(p, 'pickup_note', 200), false, 'pending',
            coalesce((select max(position) from public.storefronts where vendor_id = p_vendor), 0) + 1, nt, q, auth.uid())
    returning * into s;
  perform public._audit(p_vendor, 'storefront_requested', null, jsonb_build_object('storefront', s.id, 'name', nm, 'slug', sl, 'template', tk, 'quote', q));
  begin
    perform public._rt_add(a, 'admin_template_request', 'Storefront request: ' || v.name, nm || case when tk is null then '' else ' (' || public._template_label(tk) || ')' end,
      'admin.html#templates', 'vendor', p_vendor, p_vendor, false) from public._rt_admins() a;
  exception when undefined_function then null; end;
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_request_submit(uuid, jsonb) from public, anon;
grant execute on function public.storefront_request_submit(uuid, jsonb) to authenticated;

create or replace function public.storefront_request_cancel(p_storefront uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts;
begin
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or not public.vendor_perm(s.vendor_id, 'vendor_edit') then raise exception 'Only the shop owner can cancel this request'; end if;
  if s.status <> 'pending' then raise exception 'Only a request that is still waiting can be cancelled'; end if;
  update public.storefronts set status = 'cancelled', cancel_reason = 'Cancelled by the shop', updated_at = now() where id = s.id returning * into s;
  perform public._audit(s.vendor_id, 'storefront_request_cancelled', null, jsonb_build_object('storefront', s.id));
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_request_cancel(uuid) from public, anon;
grant execute on function public.storefront_request_cancel(uuid) to authenticated;

create or replace function public.storefront_invoice_pay(p_storefront uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts; b public.vendor_bills; bal bigint;
begin
  select * into s from public.storefronts where id = p_storefront;
  if not found or not public.vendor_perm(s.vendor_id, 'refunds') then raise exception 'Only the shop owner or a sub-admin can pay this'; end if;
  if s.status <> 'awaiting_payment' or s.fee_bill_id is null then raise exception 'There is nothing to pay for this storefront'; end if;
  perform pg_advisory_xact_lock(hashtext('funds:' || s.vendor_id::text));
  select * into b from public.vendor_bills where id = s.fee_bill_id for update;
  if b.status <> 'invoiced' or b.invoice_cents <= 0 then raise exception 'There is nothing to pay for this storefront'; end if;
  bal := public._funds_bal(s.vendor_id);
  if bal < b.invoice_cents then
    raise exception 'CC_CASH_LOW: Not enough CC Cash. % is still owed and your balance is %. Top up % or more and try again.',
      public._rt_money(b.invoice_cents / 100.0), public._rt_money(bal / 100.0), public._rt_money((b.invoice_cents - bal) / 100.0);
  end if;
  insert into public.vendor_funds_ledger(vendor_id, amount_cents, kind, note, ref, created_by)
    values (s.vendor_id, -b.invoice_cents, 'setup', left('Extra storefront: ' || s.name || ' (invoice paid)', 200), b.id::text, auth.uid());
  update public.vendor_bills set from_funds_cents = from_funds_cents + invoice_cents, invoice_cents = 0, status = 'paid', paid_at = now() where id = b.id;
  perform public._audit(s.vendor_id, 'storefront_invoice_paid', null, jsonb_build_object('storefront', s.id, 'bill', b.id, 'cents', b.invoice_cents, 'by', 'cc_cash'));
  select * into s from public.storefronts where id = p_storefront;
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_invoice_pay(uuid) from public, anon;
grant execute on function public.storefront_invoice_pay(uuid) to authenticated;

create or replace function public.storefront_set_paused(p_storefront uuid, p_paused boolean) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts;
begin
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or not public.vendor_perm(s.vendor_id, 'vendor_edit') then raise exception 'Only the shop owner can pause or reopen a storefront'; end if;
  if s.is_primary then raise exception 'The main storefront cannot be paused. Use Open or closed in your shop settings instead.'; end if;
  if s.status not in ('live','paused') then raise exception 'This storefront is not open yet'; end if;
  update public.storefronts set status = case when coalesce(p_paused, false) then 'paused' else 'live' end, updated_at = now() where id = s.id returning * into s;
  perform public._audit(s.vendor_id, case when s.status = 'paused' then 'storefront_paused' else 'storefront_reopened' end, null, jsonb_build_object('storefront', s.id));
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_set_paused(uuid, boolean) from public, anon;
grant execute on function public.storefront_set_paused(uuid, boolean) to authenticated;

-- owner or sub-admin: name, web address (extra storefronts), location, address, phone, pickup note
create or replace function public.storefront_update(p_storefront uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts; nm text; sl text;
begin
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or not public.vendor_perm(s.vendor_id, 'products_edit') then raise exception 'Only the shop owner or a sub-admin can change storefront details'; end if;
  if s.status in ('denied','cancelled') then raise exception 'This storefront request is closed'; end if;
  p := coalesce(p, '{}'::jsonb);
  nm := public._sf_clean(p, 'name', 80);
  if nm is null or char_length(nm) < 2 then raise exception 'Give the storefront a name (2 to 80 characters)'; end if;
  sl := lower(btrim(coalesce(p->>'slug', s.slug)));
  if sl <> s.slug then
    if sl !~ '^[a-z0-9][a-z0-9-]{1,58}[a-z0-9]$' then raise exception 'The web address can use a to z, 0 to 9 and dashes (3 to 60 characters)'; end if;
    if exists (select 1 from public.storefronts where slug = sl and id <> s.id and status not in ('denied','cancelled')) then raise exception 'That web address is taken. Try %', public._sf_free_slug(sl, s.id); end if;
  end if;
  update public.storefronts set name = nm, slug = sl, location_name = public._sf_clean(p, 'location_name', 80), address = public._sf_clean(p, 'address', 200),
    phone = public._sf_clean(p, 'phone', 30), pickup_note = public._sf_clean(p, 'pickup_note', 200), updated_at = now() where id = s.id returning * into s;
  perform public._audit(s.vendor_id, 'storefront_details_saved', null, jsonb_build_object('storefront', s.id, 'name', nm, 'slug', sl));
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_update(uuid, jsonb) from public, anon;
grant execute on function public.storefront_update(uuid, jsonb) to authenticated;

-- which products a storefront shows: all of the shop's products, or a chosen list (from the shop's one product list)
create or replace function public.storefront_products_set(p_storefront uuid, p_all boolean, p_products uuid[] default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts; bad int;
begin
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or not public.vendor_perm(s.vendor_id, 'products_edit') then raise exception 'Only the shop owner or a sub-admin can choose storefront products'; end if;
  if s.status in ('denied','cancelled') then raise exception 'This storefront request is closed'; end if;
  if not coalesce(p_all, true) then
    if coalesce(cardinality(p_products), 0) = 0 then raise exception 'Choose at least one product, or show all products'; end if;
    if cardinality(p_products) > 2000 then raise exception 'Too many products'; end if;
    select count(*) into bad from unnest(p_products) x(pid) where not exists (select 1 from public.products p where p.id = x.pid and p.vendor_id = s.vendor_id);
    if bad > 0 then raise exception 'That product belongs to another shop'; end if;
  end if;
  delete from public.storefront_products where storefront_id = s.id;
  if not coalesce(p_all, true) then
    insert into public.storefront_products(storefront_id, product_id) select distinct s.id, x from unnest(p_products) x;
  end if;
  update public.storefronts set all_products = coalesce(p_all, true), updated_at = now() where id = s.id returning * into s;
  perform public._audit(s.vendor_id, 'storefront_products_set', null, jsonb_build_object('storefront', s.id, 'all', coalesce(p_all, true), 'count', coalesce(cardinality(p_products), 0)));
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_products_set(uuid, boolean, uuid[]) from public, anon;
grant execute on function public.storefront_products_set(uuid, boolean, uuid[]) to authenticated;

-- Enterprise only: keep a stock count at this location. p_stock: {product_id: qty}. Products left out use the shop's shared stock.
create or replace function public.storefront_stock_set(p_storefront uuid, p_own boolean, p_stock jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts; k text; val jsonb; q int; n int := 0;
begin
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or not public.vendor_perm(s.vendor_id, 'products_edit') then raise exception 'Only the shop owner or a sub-admin can change location stock'; end if;
  if coalesce(p_own, false) and (select tier from public.vendors where id = s.vendor_id) <> 'enterprise' then
    raise exception 'Stock per location is part of Enterprise'; end if;
  if jsonb_typeof(coalesce(p_stock, '{}'::jsonb)) <> 'object' then raise exception 'Stock must be a list of products and counts'; end if;
  if coalesce(p_own, false) then
    for k, val in select * from jsonb_each(coalesce(p_stock, '{}'::jsonb)) loop
      n := n + 1; if n > 2000 then raise exception 'Too many products'; end if;
      if not exists (select 1 from public.products p where p.id::text = k and p.vendor_id = s.vendor_id) then raise exception 'That product belongs to another shop'; end if;
      if jsonb_typeof(val) = 'null' or (val #>> '{}') = '' then
        delete from public.storefront_stock where storefront_id = s.id and product_id = k::uuid;
        continue;
      end if;
      begin q := (val #>> '{}')::int; exception when others then raise exception 'Stock counts must be whole numbers'; end;
      if q < 0 or q > 1000000 then raise exception 'Stock counts must be 0 to 1,000,000'; end if;
      insert into public.storefront_stock(storefront_id, product_id, qty, updated_at) values (s.id, k::uuid, q, now())
        on conflict (storefront_id, product_id) do update set qty = excluded.qty, updated_at = now();
    end loop;
  end if;
  update public.storefronts set own_stock = coalesce(p_own, false), updated_at = now() where id = s.id returning * into s;
  perform public._audit(s.vendor_id, 'storefront_stock_set', null, jsonb_build_object('storefront', s.id, 'own_stock', s.own_stock, 'items', n));
  return public._sf_json(s, true);
end $$;
revoke all on function public.storefront_stock_set(uuid, boolean, jsonb) from public, anon;
grant execute on function public.storefront_stock_set(uuid, boolean, jsonb) to authenticated;

-- =====================================================================================================
-- 9. Platform admin: queue, approve (with fee), deny, office payment, fee settings
-- =====================================================================================================
create or replace function public._sf_go_live(p_storefront uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts;
begin
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or s.status <> 'awaiting_payment' then return; end if;
  update public.storefronts set status = 'live', live_at = now(), updated_at = now() where id = s.id;
  perform public._sf_recompute(s.vendor_id);
  perform public._audit(s.vendor_id, 'storefront_live', null, jsonb_build_object('storefront', s.id, 'name', s.name));
  perform public._template_notify_team(s.vendor_id, 'Your storefront ' || s.name || ' is open', 'Shoppers can find it at vendor.html?s=' || s.slug || '. Set it up from the Storefront tab.');
end $$;
revoke all on function public._sf_go_live(uuid) from public, anon, authenticated;

create or replace function public.admin_storefront_requests(p_status text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare f public.platform_flags;
begin
  if not public.is_admin() then raise exception 'Only the platform admin can see storefront requests'; end if;
  perform public._sf_expire_unpaid();
  f := public._flags();
  return jsonb_build_object(
    'requests', coalesce((select jsonb_agg(public._sf_json(s, true) || jsonb_build_object('vendor_name', v.name, 'tier', v.tier, 'max', public._sf_max(v.id),
        'used', (select count(*) from public.storefronts x where x.vendor_id = v.id and x.status in ('pending','awaiting_payment','live','paused')),
        -- would it fit if approved now? (open, paused and unpaid storefronts count; other waiting requests do not)
        'quote_now', case when s.status = 'pending' then public._sf_quote(v.id, s.template_key) || jsonb_build_object('eligible',
           (select count(*) from public.storefronts x where x.vendor_id = v.id and x.id <> s.id and x.status in ('awaiting_payment','live','paused')) + 1 <= public._sf_max(v.id)) end)
        order by (s.status = 'pending') desc, s.created_at desc)
      from public.storefronts s join public.vendors v on v.id = s.vendor_id
      where not s.is_primary and (case when p_status is null then s.status in ('pending','awaiting_payment') or s.updated_at > now() - interval '30 days'
                                       when p_status = 'none' then false else s.status = p_status end)), '[]'::jsonb),
    'fees', jsonb_build_object('setup_fee_cents', f.storefront_setup_fee_cents, 'copy_fee_cents', f.template_copy_fee_cents, 'pro_discount_pct', f.template_pro_discount_pct),
    'limits', coalesce((select jsonb_object_agg(tier, max_storefronts) from public.tier_limits), '{}'::jsonb));
end $$;
revoke all on function public.admin_storefront_requests(text) from public, anon;
grant execute on function public.admin_storefront_requests(text) to authenticated;

create or replace function public.admin_storefront_approve(p_storefront uuid, p_note text default null, p_waive boolean default false, p_waive_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts; q jsonb; amt bigint; bid uuid; b public.vendor_bills; n text := nullif(btrim(coalesce(p_note, '')), ''); wr text := nullif(btrim(coalesce(p_waive_reason, '')), '');
  used int; mx int;
begin
  if not public.is_admin() then raise exception 'Only the platform admin can approve storefront requests'; end if;
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or s.is_primary then raise exception 'Request not found'; end if;
  if s.status <> 'pending' then raise exception 'This request has already been decided'; end if;
  if coalesce(p_waive, false) and (wr is null or char_length(wr) < 3) then raise exception 'Give a reason for waiving the fee'; end if;
  if char_length(coalesce(n, '')) > 300 or char_length(coalesce(wr, '')) > 300 then raise exception 'Keep notes under 300 characters'; end if;
  mx := public._sf_max(s.vendor_id);
  select count(*) into used from public.storefronts where vendor_id = s.vendor_id and id <> s.id and status in ('awaiting_payment','live','paused');
  if used + 1 > mx then raise exception 'STOREFRONT_LIMIT: This shop''s plan allows % storefront%. Deny the request, or wait for the shop to upgrade.', mx, case when mx = 1 then '' else 's' end; end if;
  if s.template_key is not null and (select tier from public.vendors where id = s.vendor_id) not in ('plus','pro','enterprise') then
    raise exception 'This shop is no longer on Plus+ or higher, so it cannot have a template storefront'; end if;
  q := public._sf_quote(s.vendor_id, s.template_key);   -- re-quoted at approval time
  if coalesce(p_waive, false) then amt := 0;
  else
    if not (q->>'fee_set')::boolean then
      raise exception 'The % is not set yet. Set it under Storefront fees (or Template fees) first, or tick Waive fee.',
        case when (q->>'setup_fee_cents') is null then 'storefront setup fee' when q->>'template_kind' = 'copy' then 'template copy fee' else 'template setup fee' end; end if;
    amt := (q->>'total_cents')::bigint;
  end if;
  if amt > 0 then
    bid := public._settle(s.vendor_id, 'setup', amt, left('Extra storefront: ' || s.name || case when q->>'template_kind' = 'copy' then ' (setup fee + template copy fee)'
                                                                                          when q->>'template_kind' = 'template' then ' (setup fee + template fee)' else ' (setup fee)' end, 200));
    select * into b from public.vendor_bills where id = bid;
  end if;
  update public.storefronts set status = 'awaiting_payment', quote = q, fee_billed_cents = amt, fee_bill_id = bid, fee_waived = coalesce(p_waive, false),
    waive_reason = case when coalesce(p_waive, false) then wr end, admin_note = n, decided_by = auth.uid(), decided_at = now(), updated_at = now() where id = s.id;
  perform public._audit(s.vendor_id, 'storefront_request_approved', s.requested_by, jsonb_build_object('storefront', s.id, 'billed_cents', amt, 'bill', bid,
    'waived', coalesce(p_waive, false), 'waive_reason', wr, 'invoiced_cents', coalesce(b.invoice_cents, 0), 'quote', q));
  if amt = 0 or b.status = 'settled' then
    perform public._sf_go_live(s.id);
  else
    perform public._template_notify_team(s.vendor_id, 'Storefront approved: payment needed',
      s.name || ': ' || public._rt_money(b.invoice_cents / 100.0) || ' is invoiced. Top up CC Cash and pay it from the Storefront tab.');
  end if;
  select * into s from public.storefronts where id = p_storefront;
  return public._sf_json(s, true);
end $$;
revoke all on function public.admin_storefront_approve(uuid, text, boolean, text) from public, anon;
grant execute on function public.admin_storefront_approve(uuid, text, boolean, text) to authenticated;

create or replace function public.admin_storefront_deny(p_storefront uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts; rs text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not public.is_admin() then raise exception 'Only the platform admin can deny storefront requests'; end if;
  if rs is null or char_length(rs) < 3 then raise exception 'Give the shop a reason for denying the request'; end if;
  if char_length(rs) > 300 then raise exception 'Keep the reason under 300 characters'; end if;
  select * into s from public.storefronts where id = p_storefront for update;
  if not found or s.is_primary then raise exception 'Request not found'; end if;
  if s.status <> 'pending' then raise exception 'This request has already been decided'; end if;
  update public.storefronts set status = 'denied', deny_reason = rs, decided_by = auth.uid(), decided_at = now(), updated_at = now() where id = s.id returning * into s;
  perform public._audit(s.vendor_id, 'storefront_request_denied', s.requested_by, jsonb_build_object('storefront', s.id, 'reason', rs));
  perform public._template_notify_team(s.vendor_id, 'Storefront request denied', s.name || ': ' || rs);
  return public._sf_json(s, true);
end $$;
revoke all on function public.admin_storefront_deny(uuid, text) from public, anon;
grant execute on function public.admin_storefront_deny(uuid, text) to authenticated;

create or replace function public.admin_storefront_mark_paid(p_storefront uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts; b public.vendor_bills;
begin
  if not public.is_admin() then raise exception 'Only the platform admin can mark a storefront fee paid'; end if;
  select * into s from public.storefronts where id = p_storefront;
  if not found or s.status <> 'awaiting_payment' or s.fee_bill_id is null then raise exception 'There is nothing to pay for this storefront'; end if;
  select * into b from public.vendor_bills where id = s.fee_bill_id for update;
  if b.status <> 'invoiced' then raise exception 'There is nothing to pay for this storefront'; end if;
  update public.vendor_bills set status = 'paid', paid_at = now(),
    note = left(coalesce(note, '') || ' (invoice paid at the office' || coalesce(': ' || nullif(btrim(coalesce(p_note, '')), ''), '') || ')', 300) where id = b.id;
  perform public._audit(s.vendor_id, 'storefront_invoice_paid', null, jsonb_build_object('storefront', s.id, 'bill', b.id, 'cents', b.invoice_cents, 'by', 'office', 'note', p_note));
  select * into s from public.storefronts where id = p_storefront;
  return public._sf_json(s, true);
end $$;
revoke all on function public.admin_storefront_mark_paid(uuid, text) from public, anon;
grant execute on function public.admin_storefront_mark_paid(uuid, text) to authenticated;

create or replace function public.admin_set_storefront_fees(p_setup_fee_cents bigint, p_copy_fee_cents bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.is_admin() then raise exception 'Only the platform admin can set storefront fees'; end if;
  if p_setup_fee_cents is not null and (p_setup_fee_cents < 0 or p_setup_fee_cents > 100000000) then raise exception 'The storefront setup fee must be EC$0 to EC$1,000,000'; end if;
  if p_copy_fee_cents is not null and (p_copy_fee_cents < 0 or p_copy_fee_cents > 100000000) then raise exception 'The template copy fee must be EC$0 to EC$1,000,000'; end if;
  update public.platform_flags set storefront_setup_fee_cents = p_setup_fee_cents, template_copy_fee_cents = p_copy_fee_cents, updated_at = now(), updated_by = auth.uid() where id = 1;
  perform public._audit(null, 'storefront_fees_set', null, jsonb_build_object('setup_fee_cents', p_setup_fee_cents, 'copy_fee_cents', p_copy_fee_cents));
  return (public.admin_storefront_requests('none'))->'fees';
end $$;
revoke all on function public.admin_set_storefront_fees(bigint, bigint) from public, anon;
grant execute on function public.admin_set_storefront_fees(bigint, bigint) to authenticated;

-- a storefront bill becoming fully paid opens the storefront (no second admin step)
create or replace function public.vendor_bills_sf_paid_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare sid uuid;
begin
  if new.kind = 'setup' and new.status = 'paid' and old.status is distinct from 'paid' then
    for sid in select id from public.storefronts where fee_bill_id = new.id and status = 'awaiting_payment' loop
      perform public._sf_go_live(sid);
    end loop;
  end if;
  return new;
end $$;
revoke all on function public.vendor_bills_sf_paid_trg() from public, anon, authenticated;
drop trigger if exists trg_vendor_bills_sf_paid on public.vendor_bills;
create trigger trg_vendor_bills_sf_paid after update on public.vendor_bills for each row execute function public.vendor_bills_sf_paid_trg();

-- =====================================================================================================
-- 10. Shoppers: a storefront page (vendor.html?s=<slug>) and the pickup locations at checkout
-- =====================================================================================================
create or replace function public.storefront_public(p_slug text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.storefronts; v public.vendors; k text;
begin
  select * into s from public.storefronts where slug = lower(btrim(coalesce(p_slug, ''))) and status not in ('denied','cancelled');
  if not found then return null; end if;
  select * into v from public.vendors where id = s.vendor_id;
  if v.status is distinct from 'approved' or not public._sf_active(s) then return null; end if;
  k := case when s.is_primary then public._template_live_primary(s.vendor_id) else s.template_key end;
  return public._sf_json(s, false) || jsonb_build_object('vendor_name', v.name, 'template', k,
    'info', case when k is not null then public._shop_storefront_body(s.vendor_id, k, false, true) end,
    'stock', case when s.own_stock and v.tier = 'enterprise' then coalesce((select jsonb_object_agg(ss.product_id, ss.qty) from public.storefront_stock ss where ss.storefront_id = s.id), '{}'::jsonb) end,
    'siblings', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'slug', x.slug, 'is_primary', x.is_primary, 'location_name', x.location_name)
                            order by x.is_primary desc, x.position, x.created_at)
                          from public.storefronts x where x.vendor_id = s.vendor_id and x.status not in ('denied','cancelled') and public._sf_active(x)), '[]'::jsonb));
end $$;
revoke all on function public.storefront_public(text) from public;
grant execute on function public.storefront_public(text) to anon, authenticated;

-- the open storefronts of these shops (vendor page links and the pickup location choice at checkout)
create or replace function public.shop_storefronts(p_vendor_ids uuid[]) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('vendor_id', v.id, 'storefronts',
      coalesce((select jsonb_agg(public._sf_json(s, false) order by s.is_primary desc, s.position, s.created_at)
                  from public.storefronts s where s.vendor_id = v.id and s.status not in ('denied','cancelled') and public._sf_active(s)), '[]'::jsonb))), '[]'::jsonb)
    from public.vendors v where v.id = any((coalesce(p_vendor_ids, '{}'::uuid[]))[1:20]) and v.status = 'approved';
$$;
revoke all on function public.shop_storefronts(uuid[]) from public;
grant execute on function public.shop_storefronts(uuid[]) to anon, authenticated;

-- =====================================================================================================
-- 11. Orders remember their storefront. The checkout plan may say {"<vendor>": {"storefront_id": "..."}}; no choice = the main storefront.
--     Runs first among the insert triggers (trg_orders_0_...), so the later checks see the storefront.
-- =====================================================================================================
create or replace function public.orders_sf_assign_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare pl jsonb; raw text; sid uuid := new.storefront_id; s public.storefronts;
begin
  if sid is null then
    begin pl := nullif(current_setting('cc.order_plan', true), '')::jsonb; exception when others then pl := null; end;
    raw := nullif(btrim(coalesce(pl->(new.vendor_id::text)->>'storefront_id', '')), '');
    if raw is not null then
      begin sid := raw::uuid; exception when others then raise exception 'STOREFRONT: That pickup location was not found. Choose another location.'; end;
    end if;
  end if;
  if sid is null then sid := public._sf_primary(new.vendor_id); end if;
  if sid is null then return new; end if;
  select * into s from public.storefronts where id = sid and vendor_id = new.vendor_id;
  if not found then raise exception 'STOREFRONT: That pickup location was not found. Choose another location.'; end if;
  if not public._sf_active(s) then raise exception 'STOREFRONT: % is not taking orders right now. Choose another pickup location.', s.name; end if;
  new.storefront_id := s.id;
  new.storefront_name := s.name;
  new.storefront_address := nullif(concat_ws(', ', s.location_name, s.address), '');
  return new;
end $$;
revoke all on function public.orders_sf_assign_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_0_storefront on public.orders;
create trigger trg_orders_0_storefront before insert on public.orders for each row execute function public.orders_sf_assign_trg();

-- the storefront of an order is fixed once placed
create or replace function public.orders_sf_lock_trg() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if new.storefront_id is not null then
    new.storefront_id := old.storefront_id; new.storefront_name := old.storefront_name; new.storefront_address := old.storefront_address;
  end if;
  return new;
end $$;
revoke all on function public.orders_sf_lock_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_sf_lock on public.orders;
create trigger trg_orders_sf_lock before update of storefront_id, storefront_name, storefront_address on public.orders for each row execute function public.orders_sf_lock_trg();

-- a storefront with a chosen product list only sells those products
create or replace function public.order_items_sf_check_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.storefronts;
begin
  if new.product_id is null then return new; end if;
  select sf.* into s from public.orders o join public.storefronts sf on sf.id = o.storefront_id where o.id = new.order_id;
  if not found or s.all_products then return new; end if;
  if not exists (select 1 from public.storefront_products sp where sp.storefront_id = s.id and sp.product_id = new.product_id) then
    raise exception 'STOREFRONT: "%" is not sold at %. Remove it from your cart or choose another pickup location.', new.product_name, s.name;
  end if;
  return new;
end $$;
revoke all on function public.order_items_sf_check_trg() from public, anon, authenticated;
drop trigger if exists trg_order_items_sf_check on public.order_items;
create trigger trg_order_items_sf_check before insert on public.order_items for each row execute function public.order_items_sf_check_trg();

-- =====================================================================================================
-- 12. Stock. Same as analytics.sql, plus: Enterprise storefronts that keep their own count take it from the location
--     (storefront_stock) instead of the shop's shared count, and give it back there on cancel.
-- =====================================================================================================
create or replace function public.order_items_take_stock() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare r record;
begin
  -- location stock (lock in key order: no deadlocks between two carts)
  perform 1 from public.storefront_stock ss
    where (ss.storefront_id, ss.product_id) in (
      select sf.id, n.product_id from new_items n join public.orders o on o.id = n.order_id
        join public.storefronts sf on sf.id = o.storefront_id and sf.own_stock join public.vendors v on v.id = sf.vendor_id and v.tier = 'enterprise')
    order by ss.storefront_id, ss.product_id for no key update;
  for r in
    select ss.storefront_id, ss.product_id, p.name, sf.name as sfn, ss.qty, sum(n.quantity)::integer as q
      from new_items n join public.orders o on o.id = n.order_id
      join public.storefronts sf on sf.id = o.storefront_id and sf.own_stock join public.vendors v on v.id = sf.vendor_id and v.tier = 'enterprise'
      join public.storefront_stock ss on ss.storefront_id = sf.id and ss.product_id = n.product_id
      join public.products p on p.id = n.product_id
     group by ss.storefront_id, ss.product_id, p.name, sf.name, ss.qty
     order by ss.storefront_id, ss.product_id
  loop
    if r.qty < r.q then
      raise exception 'Not enough stock for "%" at %: % left, you asked for %. Lower the quantity or choose another pickup location.', r.name, r.sfn, r.qty, r.q;
    end if;
    update public.storefront_stock set qty = qty - r.q, updated_at = now() where storefront_id = r.storefront_id and product_id = r.product_id;
  end loop;
  update public.order_items oi set sf_stock_deducted = oi.quantity
    from new_items n join public.orders o on o.id = n.order_id
      join public.storefronts sf on sf.id = o.storefront_id and sf.own_stock join public.vendors v on v.id = sf.vendor_id and v.tier = 'enterprise'
      join public.storefront_stock ss on ss.storefront_id = sf.id and ss.product_id = n.product_id
   where oi.id = n.id;

  -- the shop's shared stock for everything else (unchanged rule)
  perform 1 from public.products p
    where p.id in (select n.product_id from new_items n join public.order_items oi on oi.id = n.id where n.product_id is not null and oi.sf_stock_deducted = 0)
    order by p.id for no key update;
  for r in
    select p.id, p.name, p.stock_qty, sum(n.quantity)::integer as q
      from new_items n join public.order_items oi on oi.id = n.id join public.products p on p.id = n.product_id
     where p.stock_qty is not null and oi.sf_stock_deducted = 0
     group by p.id, p.name, p.stock_qty
     order by p.id
  loop
    if r.stock_qty < r.q then
      raise exception 'Not enough stock for "%": % left, you asked for %. Lower the quantity and try again.', r.name, r.stock_qty, r.q;
    end if;
    update public.products set stock_qty = stock_qty - r.q where id = r.id;
  end loop;
  update public.order_items oi set stock_deducted = oi.quantity
    from new_items n join public.products p on p.id = n.product_id
   where oi.id = n.id and p.stock_qty is not null and oi.sf_stock_deducted = 0;
  return null;
end $$;
revoke all on function public.order_items_take_stock() from public, anon, authenticated;
drop trigger if exists trg_order_items_take_stock on public.order_items;
create trigger trg_order_items_take_stock after insert on public.order_items
  referencing new table as new_items for each statement execute function public.order_items_take_stock();

create or replace function public.orders_sf_give_back_stock() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.storefront_id is null then return null; end if;
  perform 1 from public.storefront_stock ss where ss.storefront_id = new.storefront_id
    and ss.product_id in (select oi.product_id from public.order_items oi where oi.order_id = new.id and oi.sf_stock_deducted > 0)
    order by ss.product_id for no key update;
  update public.storefront_stock ss set qty = least(1000000, ss.qty + x.q), updated_at = now()
    from (select oi.product_id, sum(oi.sf_stock_deducted)::integer as q from public.order_items oi
           where oi.order_id = new.id and oi.sf_stock_deducted > 0 and oi.product_id is not null group by oi.product_id) x
   where ss.storefront_id = new.storefront_id and ss.product_id = x.product_id;
  update public.order_items set sf_stock_deducted = 0 where order_id = new.id and sf_stock_deducted > 0;
  return null;
end $$;
revoke all on function public.orders_sf_give_back_stock() from public, anon, authenticated;
drop trigger if exists trg_orders_sf_give_back_stock on public.orders;
create trigger trg_orders_sf_give_back_stock after update of status on public.orders
  for each row when (new.status = 'cancelled' and old.status is distinct from 'cancelled')
  execute function public.orders_sf_give_back_stock();

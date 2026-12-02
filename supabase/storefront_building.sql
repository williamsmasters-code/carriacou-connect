-- storefront_building.sql
-- Carriacou Connect v1.29 — Building Supplies template (Storefront templates plan, Phase 6, section 5.4).
--
-- Run AFTER storefront_foodstore.sql and vendor_rename.sql. Do NOT redefine _shop_has_template
-- (keep the strict true/false helper from storefront_template_check.sql).
--
-- This file adds sell units, cut-to-length, bulk price breaks, contractor/trade prices (per product, no
-- credit), yard pickup (reuses vendor_pickup_rules), materials calculators, quotes from a materials list,
-- product specs, and an optional heavy-item delivery fee. Tools only work when the shop's live template
-- is Building Supplies. Existing products stay sold each at the same price until a shop turns a tool on.
--
-- Re-run dependencies: this file redefines _opt_price, _cart_priced, place_order and _order_money
-- (last set by storefront_foodstore.sql / financial_v2.sql). If storefront_foodstore.sql, storefront_restaurant.sql,
-- storefront_options.sql, storefront_pizzeria.sql or financial_v2.sql is run again, run this file after it
-- (and after vendor_rename.sql if storefronts.sql was also re-run).
-- Idempotent: safe to run twice.



-- =====================================================================================================
-- 0. Columns and tables (defaults change no live prices)
-- =====================================================================================================
alter table public.products add column if not exists sell_unit text not null default 'each';
alter table public.products add column if not exists cut_to_length boolean not null default false;
alter table public.products add column if not exists length_min numeric(10,3);
alter table public.products add column if not exists length_step numeric(10,3);
alter table public.products add column if not exists length_max numeric(10,3);
alter table public.products add column if not exists price_per_foot numeric(10,2);
alter table public.products add column if not exists is_heavy boolean not null default false;
alter table public.products add column if not exists spec_grade text;
alter table public.products add column if not exists spec_gauge text;
alter table public.products add column if not exists spec_length numeric(10,3);
alter table public.products add column if not exists spec_width numeric(10,3);
alter table public.products add column if not exists spec_thickness numeric(10,3);
alter table public.products drop constraint if exists products_sell_unit_ck;
alter table public.products add constraint products_sell_unit_ck
  check (sell_unit in ('each','bag','sheet','length','ft','m','cu_yd','ton'));
alter table public.products drop constraint if exists products_cut_length_ck;
alter table public.products add constraint products_cut_length_ck
  check (price_per_foot is null or (price_per_foot >= 0 and price_per_foot <= 100000));
alter table public.products drop constraint if exists products_length_bounds_ck;
alter table public.products add constraint products_length_bounds_ck
  check ((length_min is null or length_min > 0) and (length_max is null or length_max >= coalesce(length_min, length_max))
     and (length_step is null or length_step > 0));
alter table public.products drop constraint if exists products_spec_len_ck;
alter table public.products add constraint products_spec_len_ck
  check (spec_grade is null or char_length(btrim(spec_grade)) between 1 and 40);
alter table public.products drop constraint if exists products_spec_gauge_ck;
alter table public.products add constraint products_spec_gauge_ck
  check (spec_gauge is null or char_length(btrim(spec_gauge)) between 1 and 40);

comment on column public.products.sell_unit is 'Building Supplies sell unit; default each. Does not change existing prices.';
comment on column public.products.cut_to_length is 'When true, customers enter a length; price is price_per_foot (or price_xcd) times length. Off by default.';
comment on column public.products.price_per_foot is 'Optional cut-to-length price per foot or per metre; if empty, price_xcd is used.';
comment on column public.products.is_heavy is 'Heavy item: yard pickup slot is required once the shop has turned pickup slots on.';
comment on column public.products.spec_grade is 'Optional product spec (grade).';
comment on column public.products.spec_gauge is 'Optional product spec (gauge).';

alter table public.vendor_template_settings add column if not exists heavy_delivery_enabled boolean not null default false;
alter table public.vendor_template_settings add column if not exists heavy_delivery_fee_xcd numeric(10,2) not null default 0;
alter table public.vendor_template_settings add column if not exists heavy_delivery_basis text not null default 'flat';
alter table public.vendor_template_settings add column if not exists heavy_vehicle_fees jsonb not null default '{}'::jsonb;
alter table public.vendor_template_settings add column if not exists calc_blocks jsonb not null default '{}'::jsonb;
alter table public.vendor_template_settings add column if not exists calc_cement jsonb not null default '{}'::jsonb;
alter table public.vendor_template_settings add column if not exists calc_paint jsonb not null default '{}'::jsonb;
alter table public.vendor_template_settings drop constraint if exists vendor_tmpl_heavy_fee_ck;
alter table public.vendor_template_settings add constraint vendor_tmpl_heavy_fee_ck
  check (heavy_delivery_fee_xcd >= 0 and heavy_delivery_fee_xcd <= 10000);
alter table public.vendor_template_settings drop constraint if exists vendor_tmpl_heavy_basis_ck;
alter table public.vendor_template_settings add constraint vendor_tmpl_heavy_basis_ck
  check (heavy_delivery_basis in ('flat','vehicle','weight'));

alter table public.order_items add column if not exists cut_length numeric(10,3);
alter table public.order_items add column if not exists sell_unit text;
alter table public.order_items add column if not exists break_min_qty numeric(10,3);
alter table public.order_items add column if not exists trade_applied boolean not null default false;
alter table public.order_items add column if not exists is_heavy boolean not null default false;

alter table public.account_carts add column if not exists length_amount numeric(10,3);
alter table public.account_carts drop constraint if exists account_carts_length_ck;
alter table public.account_carts add constraint account_carts_length_ck
  check (length_amount is null or (length_amount > 0 and length_amount <= 10000));

alter table public.customer_list_items add column if not exists length_amount numeric(10,3);
alter table public.customer_list_items drop constraint if exists customer_list_items_length_ck;
alter table public.customer_list_items add constraint customer_list_items_length_ck
  check (length_amount is null or (length_amount > 0 and length_amount <= 10000));

create table if not exists public.product_price_breaks (
  product_id     uuid not null references public.products(id) on delete cascade,
  min_qty        numeric(10,3) not null check (min_qty > 0 and min_qty <= 100000),
  unit_price_xcd numeric(10,2) not null check (unit_price_xcd >= 0 and unit_price_xcd <= 100000),
  primary key (product_id, min_qty)
);
create index if not exists product_price_breaks_prod_idx on public.product_price_breaks(product_id, min_qty desc);

create table if not exists public.vendor_trade_accounts (
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  status      text not null default 'pending' check (status in ('pending','approved','removed')),
  approved_by uuid,
  notes       text check (notes is null or char_length(notes) <= 300),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  primary key (vendor_id, customer_id)
);
create index if not exists vendor_trade_accounts_cust_idx on public.vendor_trade_accounts(customer_id, status);

create table if not exists public.product_trade_prices (
  product_id      uuid not null references public.products(id) on delete cascade,
  vendor_id       uuid not null references public.vendors(id) on delete cascade,
  trade_price_xcd numeric(10,2) not null check (trade_price_xcd >= 0 and trade_price_xcd <= 100000),
  primary key (product_id)
);
create index if not exists product_trade_prices_vendor_idx on public.product_trade_prices(vendor_id);

create table if not exists public.building_quotes (
  id          uuid primary key default gen_random_uuid(),
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  list_id     uuid references public.customer_lists(id) on delete set null,
  status      text not null default 'requested' check (status in ('requested','open','accepted','declined','withdrawn','expired','cancelled')),
  total_xcd   numeric(10,2) check (total_xcd is null or (total_xcd >= 0 and total_xcd <= 1000000)),
  note        text check (note is null or char_length(note) <= 500),
  details     text check (details is null or char_length(details) <= 1000),
  expires_at  timestamptz,
  created_by  uuid,
  created_at  timestamptz not null default now(),
  decided_at  timestamptz
);
create index if not exists building_quotes_vendor_idx on public.building_quotes(vendor_id, created_at desc);
create index if not exists building_quotes_customer_idx on public.building_quotes(customer_id, created_at desc);

create table if not exists public.building_quote_lines (
  id             uuid primary key default gen_random_uuid(),
  quote_id       uuid not null references public.building_quotes(id) on delete cascade,
  product_id     uuid not null references public.products(id) on delete restrict,
  qty            int not null check (qty between 1 and 999),
  length_amount  numeric(10,3) check (length_amount is null or (length_amount > 0 and length_amount <= 10000)),
  unit_price_xcd numeric(10,2) not null check (unit_price_xcd >= 0 and unit_price_xcd <= 100000),
  note           text check (note is null or char_length(note) <= 120),
  position       int not null default 0,
  unique (quote_id, product_id)
);

do $$ declare t text;
begin
  foreach t in array array['product_price_breaks','vendor_trade_accounts','product_trade_prices','building_quotes','building_quote_lines'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
  end loop;
end $$;


-- =====================================================================================================
-- 1. Helpers
-- =====================================================================================================
create or replace function public._bld_shop(p_vendor uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(public._shop_has_template(p_vendor, 'building_supplies'), false);
$$;
revoke all on function public._bld_shop(uuid) from public, anon, authenticated;

create or replace function public._bld_editor(p_vendor uuid) returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if p_vendor is null or not (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin()) then
    raise exception 'Only the shop owner or a sub-admin can change Building Supplies settings'; end if;
  if not public._bld_shop(p_vendor) then
    raise exception 'These tools are part of the Building Supplies template'; end if;
end $$;
revoke all on function public._bld_editor(uuid) from public, anon, authenticated;

-- Best bulk break for a quantity (or total length, for cut-to-length). No-op when the shop is not Building Supplies
-- or the product has no breaks. unit_price_xcd in is the already-computed price of one unit/piece.
create or replace function public._bld_apply_breaks(p_product uuid, p_qty int, p_length numeric, p_unit numeric) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare prd record; measure numeric; br record; unit numeric := p_unit;
begin
  if p_product is null or p_unit is null then return jsonb_build_object('unit_price_xcd', p_unit); end if;
  select pr.id, pr.vendor_id, coalesce(pr.cut_to_length, false) as cut_to_length
    into prd from public.products pr where pr.id = p_product;
  if not found or not public._bld_shop(prd.vendor_id) then
    return jsonb_build_object('unit_price_xcd', p_unit); end if;
  if coalesce(prd.cut_to_length, false) then
    measure := coalesce(p_qty, 1) * coalesce(p_length, 0);
  else
    measure := coalesce(p_qty, 1);
  end if;
  select b.min_qty, b.unit_price_xcd into br
    from public.product_price_breaks b
   where b.product_id = p_product and b.min_qty <= measure
   order by b.min_qty desc limit 1;
  if not found then return jsonb_build_object('unit_price_xcd', p_unit); end if;
  if coalesce(prd.cut_to_length, false) then
    unit := round(br.unit_price_xcd * coalesce(p_length, 0), 2);
  else
    unit := br.unit_price_xcd;
  end if;
  return jsonb_build_object('unit_price_xcd', unit, 'break_min_qty', br.min_qty,
    'break_label', 'Buy ' || trim(to_char(br.min_qty, 'FM999990.###')) || ' or more');
end $$;
revoke all on function public._bld_apply_breaks(uuid, int, numeric, numeric) from public, anon, authenticated;


-- =====================================================================================================
-- 2. Pricing hooks (keep Food Store / Restaurant / Pizzeria behaviour, then add Building Supplies)
-- =====================================================================================================

drop function if exists public._opt_price(uuid, jsonb, text, numeric);

create or replace function public._opt_price(p_product uuid, p_sel jsonb, p_note text default null, p_weight numeric default null, p_length numeric default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  prd record; ng int; sel jsonb; e jsonb; oid uuid; plc text; picks jsonb := '[]'::jsonb; idx int := 0;
  nt text := nullif(btrim(coalesce(p_note, '')), ''); bad record; g record; cnt int; size_opt uuid;
  snap jsonb; optsum numeric := 0; summ text; keytxt text; inp jsonb; given text; dflt text;
  nm text; qid text := nullif(current_setting('cc.catering', true), ''); qln record; mt text;
  bqid text := nullif(current_setting('cc.building_quote', true), '');
  trade numeric; per_ft numeric; ln numeric; su text; bqln record;
begin
  select pr.id, pr.vendor_id, pr.name, pr.price_xcd, pr.active, pr.preset_mode, pr.preset_defaults, pr.line_note_enabled, pr.sold_out_until,
         pr.catering_only, coalesce(pr.sell_mode, 'each') as sell_mode, pr.weight_unit, pr.weight_step, pr.weight_min, pr.weight_max,
         pr.max_per_order, pr.pack_label,
         coalesce(pr.sell_unit, 'each') as sell_unit, coalesce(pr.cut_to_length, false) as cut_to_length,
         pr.length_min, pr.length_step, pr.length_max, pr.price_per_foot, coalesce(pr.is_heavy, false) as is_heavy
    into prd from public.products pr where pr.id = p_product;
  if not found or not prd.active then return jsonb_build_object('ok', false, 'error', 'This item is no longer available'); end if;
  nm := prd.name;
  -- v1.27 Restaurant: an accepted catering quote is ordered at the prices the shop quoted (catering_quote_accept sets cc.catering)
  if qid is not null then
    select ql.id, ql.unit_price_xcd, ql.note into qln from public.shop_quote_lines ql join public.shop_quotes q on q.id = ql.quote_id
     where q.id::text = qid and q.vendor_id = prd.vendor_id and ql.product_id = prd.id;
    if not found then return jsonb_build_object('ok', false, 'error', nm || ' is not part of this catering quote'); end if;
    return jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', qln.unit_price_xcd,
      'options_price_xcd', 0, 'unit_price_xcd', qln.unit_price_xcd, 'summary', nullif(qln.note, ''), 'selections', null, 'input', null,
      'note', null, 'configured', false, 'key', 'q' || replace(qln.id::text, '-', ''));
  end if;
  if bqid is not null then
    select ql.id, ql.unit_price_xcd, ql.note, ql.length_amount into bqln
      from public.building_quote_lines ql join public.building_quotes q on q.id = ql.quote_id
     where q.id::text = bqid and q.vendor_id = prd.vendor_id and ql.product_id = prd.id;
    if not found then return jsonb_build_object('ok', false, 'error', nm || ' is not part of this quote'); end if;
    return jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', bqln.unit_price_xcd,
      'options_price_xcd', 0, 'unit_price_xcd', bqln.unit_price_xcd, 'summary', nullif(bqln.note, ''), 'selections', null, 'input', null,
      'note', null, 'configured', false, 'length', bqln.length_amount, 'sell_unit', prd.sell_unit, 'is_heavy', prd.is_heavy,
      'key', 'bq' || replace(bqln.id::text, '-', ''));
  end if;
  if prd.catering_only then
    return jsonb_build_object('ok', false, 'error', nm || ' is a catering item. Ask for it with "Plan a catering order".'); end if;
  mt := public._rs_menu_block(prd.id, prd.vendor_id);
  if mt is not null then return jsonb_build_object('ok', false, 'error', mt); end if;
  if prd.sold_out_until is not null and prd.sold_out_until > now() then
    return jsonb_build_object('ok', false, 'error', nm || ' is sold out today'); end if;

  -- v1.28 Food Store: by-weight items (estimated price; packed weight is set later)
  if prd.sell_mode = 'weight' then
    if not coalesce(public._shop_has_template(prd.vendor_id, 'food_store'), false) then
      return jsonb_build_object('ok', false, 'error', nm || ' is not for sale by weight right now'); end if;
    if p_sel is not null and jsonb_typeof(p_sel) = 'array' and jsonb_array_length(p_sel) > 0 then
      return jsonb_build_object('ok', false, 'error', nm || ' is sold by weight and does not take extra choices'); end if;
    if p_weight is null then
      return jsonb_build_object('ok', false, 'error', 'Choose how much ' || nm || ' you want'); end if;
    if p_weight <= 0 or p_weight > 1000 then
      return jsonb_build_object('ok', false, 'error', 'Enter an amount between the minimum and 1000 ' || coalesce(prd.weight_unit, 'lb')); end if;
    if round(p_weight, 3) <> p_weight then
      return jsonb_build_object('ok', false, 'error', 'Amounts can have at most three decimals'); end if;
    if prd.weight_min is not null and p_weight < prd.weight_min then
      return jsonb_build_object('ok', false, 'error', nm || ' has a minimum of ' || trim(to_char(prd.weight_min, 'FM999990.999')) || ' ' || coalesce(prd.weight_unit, 'lb')); end if;
    if prd.weight_max is not null and p_weight > prd.weight_max then
      return jsonb_build_object('ok', false, 'error', nm || ' has a maximum of ' || trim(to_char(prd.weight_max, 'FM999990.999')) || ' ' || coalesce(prd.weight_unit, 'lb')); end if;
    if prd.weight_step is not null and prd.weight_step > 0
       and mod(round((p_weight / prd.weight_step)::numeric, 6), 1) <> 0 then
      return jsonb_build_object('ok', false, 'error', nm || ' is sold in steps of ' || trim(to_char(prd.weight_step, 'FM999990.999')) || ' ' || coalesce(prd.weight_unit, 'lb')); end if;
    if prd.max_per_order is not null and p_weight > prd.max_per_order then
      return jsonb_build_object('ok', false, 'error', 'You can order up to ' || prd.max_per_order || ' ' || coalesce(prd.weight_unit, 'lb') || ' of ' || nm || ' per order'); end if;
    return jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm,
      'base_price_xcd', prd.price_xcd, 'options_price_xcd', 0,
      'unit_price_xcd', round(prd.price_xcd * p_weight, 2),
      'summary', trim(to_char(p_weight, 'FM999990.999')) || ' ' || coalesce(prd.weight_unit, 'lb') || ' (estimated)'
        || case when prd.pack_label is not null then ' · ' || prd.pack_label else '' end,
      'selections', null, 'input', null, 'note', nt, 'configured', false,
      'weight', p_weight, 'weight_unit', coalesce(prd.weight_unit, 'lb'), 'estimated', true,
      'key', 'w' || trim(to_char(p_weight, 'FM999990.000')) || case when nt is null then '' else 'n' || md5(nt) end);
  end if;
  if p_weight is not null then
    return jsonb_build_object('ok', false, 'error', nm || ' is sold by the item, not by weight'); end if;

  -- v1.29 Building Supplies: trade price (approved trade customers only) and cut-to-length
  if public._bld_shop(prd.vendor_id) then
    select tp.trade_price_xcd into trade
      from public.product_trade_prices tp
      join public.vendor_trade_accounts ta on ta.vendor_id = prd.vendor_id and ta.customer_id = auth.uid() and ta.status = 'approved'
     where tp.product_id = prd.id;
    if trade is not null then
      prd.price_xcd := trade;
    end if;
  end if;
  if coalesce(prd.cut_to_length, false) then
    if not coalesce(public._shop_has_template(prd.vendor_id, 'building_supplies'), false) then
      return jsonb_build_object('ok', false, 'error', nm || ' is not for sale cut to length right now'); end if;
    if p_sel is not null and jsonb_typeof(p_sel) = 'array' and jsonb_array_length(p_sel) > 0 then
      return jsonb_build_object('ok', false, 'error', nm || ' is cut to length and does not take extra choices'); end if;
    ln := p_length;
    if ln is null then
      return jsonb_build_object('ok', false, 'error', 'Enter a length for ' || nm); end if;
    if ln <= 0 or ln > 10000 then
      return jsonb_build_object('ok', false, 'error', 'Enter a length between the minimum and 10000'); end if;
    if round(ln, 3) <> ln then
      return jsonb_build_object('ok', false, 'error', 'Lengths can have at most three decimals'); end if;
    if prd.length_min is not null and ln < prd.length_min then
      return jsonb_build_object('ok', false, 'error', nm || ' has a minimum length of ' || trim(to_char(prd.length_min, 'FM999990.999')) || ' ' || case when prd.sell_unit = 'm' then 'm' else 'ft' end); end if;
    if prd.length_max is not null and ln > prd.length_max then
      return jsonb_build_object('ok', false, 'error', nm || ' has a maximum length of ' || trim(to_char(prd.length_max, 'FM999990.999')) || ' ' || case when prd.sell_unit = 'm' then 'm' else 'ft' end); end if;
    if prd.length_step is not null and prd.length_step > 0
       and mod(round((ln / prd.length_step)::numeric, 6), 1) <> 0 then
      return jsonb_build_object('ok', false, 'error', nm || ' is cut in steps of ' || trim(to_char(prd.length_step, 'FM999990.999'))); end if;
    per_ft := coalesce(prd.price_per_foot, prd.price_xcd);
    su := case when prd.sell_unit = 'm' then 'm' else 'ft' end;
    return jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm,
      'base_price_xcd', per_ft, 'options_price_xcd', 0,
      'unit_price_xcd', round(per_ft * ln, 2),
      'summary', trim(to_char(ln, 'FM999990.999')) || ' ' || su
        || case when trade is not null then ' (trade)' else '' end,
      'selections', null, 'input', null, 'note', nt, 'configured', false,
      'length', ln, 'sell_unit', su, 'is_heavy', prd.is_heavy, 'trade_applied', trade is not null,
      'key', 'L' || trim(to_char(ln, 'FM999990.000')) || case when nt is null then '' else 'n' || md5(nt) end);
  end if;
  if p_length is not null then
    return jsonb_build_object('ok', false, 'error', nm || ' is not sold cut to length'); end if;

  if prd.max_per_order is not null then
    null; -- quantity cap is applied in the cart (this function prices one unit)
  end if;

  if nt is not null then
    if not prd.line_note_enabled or public._template_live(prd.vendor_id) is null then
      return jsonb_build_object('ok', false, 'error', nm || ' does not take special instructions'); end if;
    if char_length(nt) > 200 then return jsonb_build_object('ok', false, 'error', 'Special instructions can be up to 200 characters'); end if;
  end if;
  select count(*) into ng from public.product_option_groups l join public.option_groups og on og.id = l.group_id
   where l.product_id = prd.id and og.active and og.vendor_id = prd.vendor_id;
  if p_sel is not null and jsonb_typeof(p_sel) not in ('array','null') then
    return jsonb_build_object('ok', false, 'error', 'Invalid options for ' || nm); end if;
  if ng = 0 then
    if p_sel is not null and jsonb_typeof(p_sel) = 'array' and jsonb_array_length(p_sel) > 0 then
      return jsonb_build_object('ok', false, 'error', nm || ' has no options to choose'); end if;
    return jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', prd.price_xcd,
      'options_price_xcd', 0, 'unit_price_xcd', prd.price_xcd, 'summary', null, 'selections', null, 'input', null, 'note', nt,
      'configured', false, 'key', case when nt is null then '' else 'n' || md5(nt) end);
  end if;
  if public._template_live(prd.vendor_id) is null then
    return jsonb_build_object('ok', false, 'error', nm || ' cannot be ordered right now (its options are switched off)'); end if;

  -- which choices count
  if prd.preset_mode = 'locked' then
    sel := coalesce(prd.preset_defaults, '[]'::jsonb);
  elsif p_sel is null or jsonb_typeof(p_sel) = 'null' then
    sel := case when prd.preset_mode = 'editable' then coalesce(prd.preset_defaults, '[]'::jsonb) else '[]'::jsonb end;
  else sel := p_sel; end if;
  if jsonb_typeof(sel) <> 'array' then return jsonb_build_object('ok', false, 'error', 'Invalid options for ' || nm); end if;
  if jsonb_array_length(sel) > 60 then return jsonb_build_object('ok', false, 'error', 'Too many choices for ' || nm); end if;
  for e in select * from jsonb_array_elements(sel) loop
    idx := idx + 1;
    begin
      if jsonb_typeof(e) = 'string' then oid := (e #>> '{}')::uuid; plc := 'whole';
      elsif jsonb_typeof(e) = 'object' then oid := (e->>'option_id')::uuid; plc := coalesce(nullif(e->>'placement', ''), 'whole');
      else raise exception 'bad'; end if;
    exception when others then return jsonb_build_object('ok', false, 'error', 'Invalid options for ' || nm); end;
    if oid is null then return jsonb_build_object('ok', false, 'error', 'Invalid options for ' || nm); end if;
    if plc not in ('whole','left','right') then return jsonb_build_object('ok', false, 'error', 'Choose whole, left half or right half'); end if;
    picks := picks || jsonb_build_array(jsonb_build_object('o', oid, 'p', plc, 'i', idx));
  end loop;
  -- a locked preset may be sent with its own choices, but never with different ones
  if prd.preset_mode = 'locked' and p_sel is not null and jsonb_typeof(p_sel) = 'array' then
    select string_agg(x, ',' order by x) into given from (
      select lower(coalesce(case when jsonb_typeof(v) = 'string' then v #>> '{}' else v->>'option_id' end, '')) || ':' ||
             coalesce(case when jsonb_typeof(v) = 'object' then nullif(v->>'placement', '') end, 'whole') x
        from jsonb_array_elements(p_sel) v) s;
    select string_agg(x->>'o' || ':' || (x->>'p'), ',' order by x->>'o' || ':' || (x->>'p')) into dflt from jsonb_array_elements(picks) x;
    if coalesce(given, '') <> coalesce(dflt, '') then
      return jsonb_build_object('ok', false, 'error', nm || ' is a set menu item and its choices cannot be changed'); end if;
  end if;

  -- every pick must be an option of a group linked to THIS product, active, not sold out, once, halves only where allowed
  for bad in
    select x.o, x.p, it.id as item_id, it.name as iname, it.active as iactive, it.sold_out, og.active as gactive, og.allow_half, og.name as gname,
           l.product_id as linked, count(*) over (partition by x.o) as dup
      from jsonb_to_recordset(picks) as x(o uuid, p text, i int)
      left join public.option_items it on it.id = x.o
      left join public.option_groups og on og.id = it.group_id and og.vendor_id = prd.vendor_id
      left join public.product_option_groups l on l.group_id = og.id and l.product_id = prd.id
     order by x.i
  loop
    if bad.item_id is null or bad.linked is null or bad.gactive is not true then
      return jsonb_build_object('ok', false, 'error', 'One of the choices does not belong to ' || nm); end if;
    if not bad.iactive then return jsonb_build_object('ok', false, 'error', '"' || bad.iname || '" is no longer available for ' || nm); end if;
    if bad.sold_out then return jsonb_build_object('ok', false, 'error', '"' || bad.iname || '" is sold out'); end if;
    if bad.dup > 1 then return jsonb_build_object('ok', false, 'error', 'You picked "' || bad.iname || '" more than once'); end if;
    if bad.p <> 'whole' and not bad.allow_half then
      return jsonb_build_object('ok', false, 'error', '"' || bad.gname || '" cannot be split into halves'); end if;
  end loop;

  -- picks per group: required, min and max
  for g in
    select og.id, og.name, og.required, og.min_picks, og.max_picks,
           (select count(*) from jsonb_to_recordset(picks) as x(o uuid, p text, i int) join public.option_items it on it.id = x.o where it.group_id = og.id) as n
      from public.product_option_groups l join public.option_groups og on og.id = l.group_id
     where l.product_id = prd.id and og.active and og.vendor_id = prd.vendor_id
     order by l.position, og.position, og.name
  loop
    if g.required and g.n < greatest(g.min_picks, 1) then
      return jsonb_build_object('ok', false, 'error', case when greatest(g.min_picks, 1) = 1 then nm || ': choose ' || g.name
        else nm || ': choose at least ' || greatest(g.min_picks, 1) || ' from ' || g.name end); end if;
    if g.n > 0 and g.n < g.min_picks then
      return jsonb_build_object('ok', false, 'error', nm || ': choose at least ' || g.min_picks || ' from ' || g.name); end if;
    if g.n > g.max_picks then
      return jsonb_build_object('ok', false, 'error', nm || ': choose up to ' || g.max_picks || ' from ' || g.name); end if;
  end loop;

  -- the size chosen (one size group per product)
  select x.o into size_opt from jsonb_to_recordset(picks) as x(o uuid, p text, i int)
    join public.option_items it on it.id = x.o join public.option_groups og on og.id = it.group_id
    join public.product_option_groups l on l.group_id = og.id and l.product_id = prd.id
   where og.is_size order by l.position, og.position limit 1;

  -- price every pick (per-size price when the group uses one and a size is chosen), then mark the free ones.
  -- v1.27: a topping on one half follows the group's half_mode (see section 1 of storefront_restaurant.sql).
  with px as (
    select x.o, x.p, x.i, it.name as iname, it.position as ipos, it.included, og.id as gid, og.name as gname, og.position as gpos, og.free_rule,
           l.position as lpos, coalesce(l.free_picks_override, og.free_picks) as nfree,
           og.half_mode, og.half_pair_rule, og.half_unpaired, it.half_price_xcd as hp,
           case when og.price_mode = 'per_size' and size_opt is not null
                then coalesce((select sp.price_xcd from public.option_item_size_prices sp where sp.option_id = it.id and sp.size_option_id = size_opt), it.price_xcd)
                else it.price_xcd end as list_price
      from jsonb_to_recordset(picks) as x(o uuid, p text, i int)
      join public.option_items it on it.id = x.o join public.option_groups og on og.id = it.group_id
      join public.product_option_groups l on l.group_id = og.id and l.product_id = prd.id),
  rk as (
    select px.*, case px.free_rule
             when 'included' then px.included
             when 'first' then row_number() over (partition by px.gid order by px.i) <= px.nfree
             else row_number() over (partition by px.gid order by px.list_price, px.i) <= px.nfree end as free
      from px),
  -- paired halves: the dearest left half goes with the dearest right half, the next with the next, and so on
  hr as (
    select rk.*, case when not rk.free and rk.p in ('left','right')
             then row_number() over (partition by rk.gid, rk.p, (rk.free or rk.p = 'whole') order by rk.list_price desc, rk.i) end as hn
      from rk),
  pr as (
    select hr.*, pt.o as po, pt.iname as piname, pt.list_price as plist
      from hr left join hr pt on hr.half_mode = 'paired' and hr.hn is not null and pt.hn = hr.hn and pt.gid = hr.gid
                              and pt.p in ('left','right') and pt.p <> hr.p),
  ch as (
    select pr.*, case
             when pr.free then 0
             when pr.p = 'whole' or pr.half_mode = 'full' then pr.list_price
             when pr.half_mode = 'half' then round(pr.list_price / 2, 2)
             when pr.half_mode = 'custom' then coalesce(pr.hp, round(pr.list_price / 2, 2))
             when pr.po is null then case when pr.half_unpaired = 'full' then pr.list_price else round(pr.list_price / 2, 2) end
             when pr.half_pair_rule = 'lesser' then case when pr.list_price < pr.plist or (pr.list_price = pr.plist and pr.p = 'left') then pr.list_price else 0 end
             else case when pr.list_price > pr.plist or (pr.list_price = pr.plist and pr.p = 'left') then pr.list_price else 0 end
           end as charge
      from pr)
  select coalesce(jsonb_agg(jsonb_build_object('group_id', gid, 'group', gname, 'option_id', o, 'option', iname, 'placement', p,
           'list_price_xcd', list_price, 'price_xcd', charge, 'free', free,
           'half_rule', case when p <> 'whole' and not free then half_mode end,
           'paired_with', piname) order by lpos, gpos, gname, i), '[]'::jsonb),
         coalesce(sum(charge), 0),
         coalesce(jsonb_agg(jsonb_build_object('option_id', o, 'placement', p) order by lpos, gpos, gname, i), '[]'::jsonb),
         string_agg(o::text || ':' || p, ',' order by lpos, gpos, gname, case when free_rule = 'first' then i else 0 end, o::text, p)
    into snap, optsum, inp, keytxt
    from ch;

  -- readable summary: "Size: Large · Toppings: Pepperoni; Left: Mushrooms; Right: Olives"
  select string_agg(gtxt, ' · ' order by lpos, gpos, gname) into summ from (
    select gid, lpos, gpos, gname, gname || ': ' || concat_ws('; ',
             nullif(string_agg(case when p = 'whole' then iname end, ', ' order by i), ''),
             'Left: ' || nullif(string_agg(case when p = 'left' then iname end, ', ' order by i), ''),
             'Right: ' || nullif(string_agg(case when p = 'right' then iname end, ', ' order by i), '')) as gtxt
      from (select it.group_id as gid, l.position as lpos, og.position as gpos, og.name as gname, it.name as iname, x.p, x.i
              from jsonb_to_recordset(picks) as x(o uuid, p text, i int)
              join public.option_items it on it.id = x.o join public.option_groups og on og.id = it.group_id
              join public.product_option_groups l on l.group_id = og.id and l.product_id = prd.id) q
     group by gid, lpos, gpos, gname) s;

  return jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', prd.price_xcd,
    'options_price_xcd', round(optsum, 2), 'unit_price_xcd', round(prd.price_xcd + optsum, 2), 'summary', summ, 'selections', snap,
    'input', inp, 'note', nt, 'configured', true, 'preset_mode', prd.preset_mode,
    'key', 'k' || md5(coalesce(keytxt, '') || '|' || coalesce(nt, '')));
end $$;
revoke all on function public._opt_price(uuid, jsonb, text, numeric, numeric) from public, anon, authenticated;

create or replace function public._cart_priced(p_cart jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare el jsonb; k text; v jsonb; pid uuid; q int; sel jsonb; nt text; pr jsonb; raw jsonb := '[]'::jsonb; outm jsonb := '{}'::jsonb;
  mk text; key text; vid uuid; cur jsonb; wt numeric; ln numeric; mx int; br jsonb;
begin
  if p_cart is null then return '[]'::jsonb; end if;
  if jsonb_typeof(p_cart) = 'array' then
    for el in select * from jsonb_array_elements(p_cart) loop
      if jsonb_typeof(el) <> 'object' then continue; end if;
      begin pid := (el->>'product_id')::uuid; q := coalesce(el->>'quantity', el->>'qty')::int; exception when others then continue; end;
      if pid is null or q is null or q < 1 or q > 999 then continue; end if;
      sel := case when el ? 'selections' and jsonb_typeof(el->'selections') <> 'null' then el->'selections' end;
      nt := case when jsonb_typeof(el->'note') = 'string' then el->>'note' end;
      wt := null; begin if el ? 'weight' then wt := (el->>'weight')::numeric; elsif el ? 'amount' then wt := (el->>'amount')::numeric; end if; exception when others then wt := null; end;
      ln := case when el ? 'length' and jsonb_typeof(el->'length') <> 'null' then (el->>'length')::numeric end;
      raw := raw || jsonb_build_array(jsonb_build_object('product_id', pid, 'qty', least(q, 99), 'sel', sel, 'note', nt, 'weight', wt, 'length', ln));
    end loop;
  elsif jsonb_typeof(p_cart) = 'object' then
    for k, v in select * from jsonb_each(p_cart) loop
      if k !~* '^[0-9a-f-]{36}$' or (v #>> '{}') !~ '^[0-9]{1,3}$' then continue; end if;
      if (v #>> '{}')::int < 1 then continue; end if;
      raw := raw || jsonb_build_array(jsonb_build_object('product_id', k, 'qty', least((v #>> '{}')::int, 99), 'sel', null, 'note', null));
    end loop;
  end if;
  for el in select * from jsonb_array_elements(raw) loop
    pid := (el->>'product_id')::uuid;
    select vendor_id into vid from public.products where id = pid and active;
    if not found then continue; end if;
    wt := case when el ? 'weight' and jsonb_typeof(el->'weight') <> 'null' then (el->>'weight')::numeric end;
    -- max per order (each items): refuse over the cap
    select max_per_order into mx from public.products where id = pid;
    if mx is not null and coalesce((el->>'qty')::int, 0) > mx then
      pr := jsonb_build_object('ok', false, 'error', (select name from public.products where id = pid) || ': up to ' || mx || ' per order', 'name', (select name from public.products where id = pid), 'key', 'x');
    else
      ln := case when el ? 'length' and jsonb_typeof(el->'length') <> 'null' then (el->>'length')::numeric end;
      pr := public._opt_price(pid, case when jsonb_typeof(el->'sel') = 'null' then null else el->'sel' end, el->>'note', wt, ln);
      if (pr->>'ok')::boolean then
        br := public._bld_apply_breaks(pid, (el->>'qty')::int, coalesce((pr->>'length')::numeric, ln), (pr->>'unit_price_xcd')::numeric);
        if br ? 'unit_price_xcd' then
          pr := pr || jsonb_build_object('unit_price_xcd', br->'unit_price_xcd', 'break_min_qty', br->'break_min_qty',
            'summary', to_jsonb(case when br->>'break_label' is not null then coalesce(pr->>'summary','') || case when coalesce(pr->>'summary','') = '' then '' else ' · ' end || (br->>'break_label') else pr->>'summary' end));
        end if;
      end if;
    end if;
    key := case when (pr->>'ok')::boolean then pr->>'key' else 'x' || md5(coalesce((el->'sel')::text, '') || '|' || coalesce(el->>'note', '')) end;
    mk := pid::text || '/' || key;
    if outm ? mk then
      cur := outm->mk;
      outm := jsonb_set(outm, array[mk, 'qty'], to_jsonb(least(99, (cur->>'qty')::int + (el->>'qty')::int)));
    else
      outm := outm || jsonb_build_object(mk, jsonb_build_object('product_id', pid, 'vendor_id', vid, 'key', key, 'qty', (el->>'qty')::int,
        'ok', (pr->>'ok')::boolean, 'error', pr->>'error', 'name', coalesce(pr->>'name', (select name from public.products where id = pid)),
        'unit_price_xcd', pr->'unit_price_xcd', 'base_price_xcd', pr->'base_price_xcd', 'options_price_xcd', pr->'options_price_xcd',
        'summary', pr->'summary', 'selections', pr->'selections', 'input', coalesce(pr->'input', el->'sel'), 'note', coalesce(pr->'note', el->'note'),
        'configured', coalesce((pr->>'configured')::boolean, el->'sel' is not null and jsonb_typeof(el->'sel') <> 'null'),
        'weight', pr->'weight', 'weight_unit', pr->'weight_unit', 'estimated', pr->'estimated', 'length', pr->'length', 'sell_unit', pr->'sell_unit', 'is_heavy', pr->'is_heavy', 'trade_applied', pr->'trade_applied', 'break_min_qty', pr->'break_min_qty'));
    end if;
  end loop;
  return coalesce((select jsonb_agg(value || jsonb_build_object('line_total_xcd',
           case when (value->>'ok')::boolean then round((value->>'unit_price_xcd')::numeric * (value->>'qty')::int, 2) end)) from jsonb_each(outm)), '[]'::jsonb);
end $$;
revoke all on function public._cart_priced(jsonb) from public, anon, authenticated;

create or replace function public.place_order(
  p_cart jsonb, p_fulfilment text, p_contact_phone text,
  p_delivery_address text default null, p_notes text default null, p_contact_name text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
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
    if vful = 'delivery' and has_heavy and public._bld_shop(vrec.id) then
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

create or replace function public._order_money(p_vendor uuid, p_sub numeric, p_disc numeric, p_ful text, p_area text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.vendor_checkout_settings; found_s boolean; vname text; net numeric; fee numeric := 0; area text; z jsonb; zones jsonb;
  reg boolean := false; rate numeric := 0; incl boolean := true; vat text; base numeric; tax numeric := 0; total numeric; del_on boolean := (public._flags()).delivery_enabled;
  hv numeric := 0;
begin
  select * into s from public.vendor_checkout_settings where vendor_id = p_vendor; found_s := found;
  select name into vname from public.vendors where id = p_vendor;
  net := greatest(coalesce(p_sub, 0) - coalesce(p_disc, 0), 0);
  if p_ful = 'pickup' then
    if del_on and found_s and not s.pickup_enabled then raise exception '% does not offer pickup. Choose delivery.', vname; end if;
  elsif p_ful = 'delivery' then
    if not del_on then raise exception 'Delivery is not available yet (coming soon). Choose pickup.'; end if;
    if found_s and not s.delivery_enabled then raise exception '% does not offer delivery. Choose pickup.', vname; end if;
    zones := case when found_s then s.delivery_zones else '[]'::jsonb end;
    if found_s and s.delivery_model = 'zones' and jsonb_array_length(zones) > 0 then
      select e into z from jsonb_array_elements(zones) e where lower(e->>'name') = lower(btrim(coalesce(p_area, ''))) limit 1;
      if z is null then raise exception 'Choose a delivery area for %.', vname; end if;
      fee := (z->>'fee')::numeric; area := z->>'name';
    else
      fee := case when found_s then s.delivery_flat_fee else 0 end;
    end if;
    if found_s and s.free_over_xcd is not null and net >= s.free_over_xcd then fee := 0; end if;
  else
    raise exception 'Choose pickup';
  end if;
  begin hv := nullif(current_setting('cc.heavy_delivery_fee', true), '')::numeric; exception when others then hv := 0; end;
  if p_ful = 'delivery' and coalesce(hv, 0) > 0 then fee := fee + hv; end if;
  fee := round(fee, 2);
  if found_s and s.vat_registered then
    reg := true; rate := coalesce(s.vat_rate_pct, public._vat_default()); incl := s.prices_include_tax; vat := s.vat_number;
  end if;
  base := net + fee;
  if rate > 0 then tax := case when incl then round(base * rate / (100 + rate), 2) else round(base * rate / 100, 2) end; end if;
  total := base + case when incl then 0 else tax end;
  return jsonb_build_object('delivery_fee_xcd', fee, 'delivery_area', area, 'tax_rate_pct', rate, 'tax_inclusive', incl, 'tax_xcd', tax,
                            'total_xcd', total, 'net_xcd', net, 'vat_number', vat, 'vat_registered', reg);
end $$;
revoke all on function public._order_money(uuid, numeric, numeric, text, text) from public, anon, authenticated;


-- Pickup rules: Food Store or Building Supplies editors
create or replace function public.vendor_pickup_rules_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare d int[]; opens time; closes time; mins int; cap int; ahead int; cut int; en boolean;
begin
  if public._fs_shop(p_vendor) then perform public._fs_editor(p_vendor);
  elsif public._bld_shop(p_vendor) then perform public._bld_editor(p_vendor);
  else raise exception 'Pickup slots are part of the Food Store or Building Supplies template'; end if;
  p := coalesce(p, '{}'::jsonb);
  begin
    en := coalesce((p->>'enabled')::boolean, false);
    opens := coalesce(nullif(p->>'opens','')::time, '08:00');
    closes := coalesce(nullif(p->>'closes','')::time, '16:00');
    mins := coalesce(nullif(p->>'slot_minutes','')::int, 30);
    cap := coalesce(nullif(p->>'capacity','')::int, 5);
    ahead := coalesce(nullif(p->>'book_ahead_days','')::int, 7);
    cut := coalesce(nullif(p->>'cutoff_minutes','')::int, 60);
  exception when others then raise exception 'Check the pickup hours and slot settings'; end;
  if jsonb_typeof(p->'days') = 'array' then
    select coalesce(array_agg(distinct (x #>> '{}')::int order by (x #>> '{}')::int), '{}') into d
      from jsonb_array_elements(p->'days') x;
  else d := '{1,2,3,4,5,6}'::int[]; end if;
  if d is null or cardinality(d) = 0 or not (d <@ '{0,1,2,3,4,5,6}'::int[]) then
    raise exception 'Choose the days of the week (Sunday is 0)'; end if;
  if closes <= opens then raise exception 'Pickup must end after it starts'; end if;
  if mins not in (15,30,60) then raise exception 'Slots are 15, 30 or 60 minutes'; end if;
  if cap < 1 or cap > 50 then raise exception 'Each slot can take 1 to 50 orders'; end if;
  if ahead < 1 or ahead > 30 then raise exception 'Customers can book 1 to 30 days ahead'; end if;
  if cut < 0 or cut > 1440 then raise exception 'The cut-off is 0 to 24 hours before the slot'; end if;
  insert into public.vendor_pickup_rules(vendor_id, enabled, days, opens, closes, slot_minutes, capacity, book_ahead_days, cutoff_minutes, updated_at, updated_by)
  values (p_vendor, en, d, opens, closes, mins, cap, ahead, cut, now(), auth.uid())
  on conflict (vendor_id) do update set enabled = excluded.enabled, days = excluded.days, opens = excluded.opens, closes = excluded.closes,
    slot_minutes = excluded.slot_minutes, capacity = excluded.capacity, book_ahead_days = excluded.book_ahead_days,
    cutoff_minutes = excluded.cutoff_minutes, updated_at = now(), updated_by = auth.uid();
  perform public._audit(p_vendor, 'pickup_rules', null, jsonb_build_object('enabled', en));
  return (select to_jsonb(r) from public.vendor_pickup_rules r where r.vendor_id = p_vendor);
end $$;
revoke all on function public.vendor_pickup_rules_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_pickup_rules_save(uuid, jsonb) to authenticated;

create or replace function public.orders_foodstore_slot() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.vendor_pickup_rules; plan jsonb := '{}'::jsonb; slot timestamptz; local_ts timestamp; d date; t time; dow int;
  used int; mins numeric; is_fs boolean; is_b boolean;
begin
  is_fs := public._fs_shop(new.vendor_id);
  is_b := public._bld_shop(new.vendor_id);
  if not (is_fs or is_b) then return new; end if;
  begin plan := coalesce(nullif(current_setting('cc.order_plan', true), '')::jsonb, '{}'::jsonb); exception when others then plan := '{}'::jsonb; end;
  if jsonb_typeof(plan) <> 'object' then plan := '{}'::jsonb; end if;
  select * into r from public.vendor_pickup_rules where vendor_id = new.vendor_id;
  if not found or not r.enabled then
    new.pickup_slot_start := null;
    return new;
  end if;
  if new.fulfilment is distinct from 'pickup' then
    new.pickup_slot_start := null;
    return new;
  end if;
  begin
    slot := coalesce(new.pickup_slot_start, nullif(plan->(new.vendor_id::text)->>'pickup_slot_start','')::timestamptz);
  exception when others then raise exception 'Choose a pickup time'; end;
  if slot is null then raise exception 'Choose a pickup time'; end if;
  local_ts := slot at time zone 'America/Grenada';
  d := local_ts::date; t := local_ts::time; dow := extract(dow from d)::int;
  if not dow = any(r.days) then raise exception 'That day is not available for pickup'; end if;
  if t < r.opens or (t + (r.slot_minutes || ' minutes')::interval) > r.closes then
    raise exception 'Choose a pickup time between % and %', to_char(r.opens, 'FMHH:MI AM'), to_char(r.closes, 'FMHH:MI AM'); end if;
  mins := extract(epoch from (t - r.opens)) / 60.0;
  if mins < 0 or mod(round(mins::numeric, 6), r.slot_minutes) <> 0 then
    raise exception 'Choose one of the listed pickup times'; end if;
  if slot < now() + (r.cutoff_minutes || ' minutes')::interval then
    raise exception 'That pickup time is too soon (at least % minutes'' notice)', r.cutoff_minutes; end if;
  if d > ((now() at time zone 'America/Grenada')::date + r.book_ahead_days) then
    raise exception 'Pickup can be booked up to % days ahead', r.book_ahead_days; end if;
  perform pg_advisory_xact_lock(hashtextextended(new.vendor_id::text || '|slot|' || slot::text, 0));
  select count(*)::int into used from public.orders o
   where o.vendor_id = new.vendor_id and o.pickup_slot_start = slot and o.status <> 'cancelled'
     and (tg_op = 'INSERT' or o.id is distinct from new.id);
  if used >= r.capacity then raise exception 'That pickup time is full. Please choose another.'; end if;
  new.pickup_slot_start := slot;
  return new;
end $$;
revoke all on function public.orders_foodstore_slot() from public, anon, authenticated;
drop trigger if exists trg_orders_foodstore_slot on public.orders;
create trigger trg_orders_foodstore_slot before insert on public.orders
  for each row execute function public.orders_foodstore_slot();

create or replace function public.building_slots(p_vendor uuid, p_from date default null, p_days int default 7) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public._bld_shop(p_vendor) then return jsonb_build_object('enabled', false, 'slots', '[]'::jsonb); end if;
  return public.foodstore_slots(p_vendor, p_from, p_days);
end $$;
revoke all on function public.building_slots(uuid, date, int) from public;
grant execute on function public.building_slots(uuid, date, int) to anon, authenticated;

create or replace function public._cart_lines_json(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._cart_prune(p_user);
  return coalesce((select jsonb_agg(jsonb_build_object('line_id', a.line_id, 'product_id', a.product_id, 'qty', a.qty, 'configured', a.config_key <> '',
      'selections', a.selections, 'note', a.line_note, 'ok', (r->>'ok')::boolean, 'problem', r->>'error',
      'unit_price_xcd', case when (r->>'ok')::boolean then (public._bld_apply_breaks(a.product_id, a.qty, coalesce((r->>'length')::numeric, a.length_amount), (r->>'unit_price_xcd')::numeric)->>'unit_price_xcd')::numeric else null end,
      'summary', r->'summary', 'name', p.name,
      'weight', r->'weight', 'weight_unit', r->'weight_unit', 'estimated', r->'estimated',
      'length', r->'length', 'sell_unit', r->'sell_unit', 'is_heavy', r->'is_heavy', 'trade_applied', r->'trade_applied') order by a.created_at, a.line_id)
    from public.account_carts a join public.products p on p.id = a.product_id
    cross join lateral (select public._opt_price(a.product_id, case when a.config_key = '' then null else coalesce(a.selections, '[]'::jsonb) end, a.line_note, a.weight_amount, a.length_amount) r) z
   where a.user_id = p_user), '[]'::jsonb);
end $$;
revoke all on function public._cart_lines_json(uuid) from public, anon, authenticated;

create or replace function public.price_building_item(p_product uuid, p_qty int, p_length numeric default null, p_note text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare pr jsonb; br jsonb; q int := greatest(coalesce(p_qty, 1), 1);
begin
  pr := public._opt_price(p_product, null, p_note, null, p_length);
  if not coalesce((pr->>'ok')::boolean, false) then return pr; end if;
  br := public._bld_apply_breaks(p_product, q, coalesce((pr->>'length')::numeric, p_length), (pr->>'unit_price_xcd')::numeric);
  return pr || jsonb_build_object('unit_price_xcd', br->'unit_price_xcd', 'break_min_qty', br->'break_min_qty',
    'line_total_xcd', round((br->>'unit_price_xcd')::numeric * q, 2), 'qty', q,
    'summary', to_jsonb(case when br->>'break_label' is not null then trim(both ' ·' from (coalesce(pr->>'summary','') || ' · ' || (br->>'break_label'))) else pr->>'summary' end));
end $$;
revoke all on function public.price_building_item(uuid, int, numeric, text) from public;
grant execute on function public.price_building_item(uuid, int, numeric, text) to anon, authenticated;

create or replace function public.cart_add_building_line(p_product uuid, p_qty int, p_length numeric default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); pr jsonb; key text; nt text; lid uuid; q int := least(greatest(coalesce(p_qty, 1), 1), 99);
begin
  if u is null then raise exception 'Please log in'; end if;
  pr := public._opt_price(p_product, null, p_note, null, p_length);
  if not (pr->>'ok')::boolean then raise exception '%', pr->>'error'; end if;
  key := pr->>'key'; nt := pr->>'note';
  select line_id into lid from public.account_carts where user_id = u and product_id = p_product and config_key = key;
  if found then
    update public.account_carts set qty = least(99, qty + q), length_amount = p_length, updated_at = now() where line_id = lid;
  else
    if (select count(*) from public.account_carts where user_id = u) >= 50 then
      raise exception 'Your cart is full (50 lines). Check out or remove something first.'; end if;
    insert into public.account_carts(user_id, product_id, qty, config_key, selections, line_note, length_amount, updated_at)
    values (u, p_product, q, key, null, nt, p_length, now()) returning line_id into lid;
  end if;
  return public._cart_lines_json(u);
end $$;
revoke all on function public.cart_add_building_line(uuid, int, numeric, text) from public, anon;
grant execute on function public.cart_add_building_line(uuid, int, numeric, text) to authenticated;


-- =====================================================================================================
-- 3. Vendor setup, product save, breaks, trade, calculators
-- =====================================================================================================
create or replace function public.vendor_building_setup(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.vendor_template_settings;
begin
  if not public._bld_shop(p_vendor) then return jsonb_build_object('is_building_supplies', false); end if;
  if auth.uid() is null or not (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin()) then
    raise exception 'Only the shop owner or a sub-admin can view Building Supplies settings'; end if;
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  return jsonb_build_object('is_building_supplies', true,
    'can_edit', public.vendor_perm(p_vendor, 'products_edit') or public.is_admin(),
    'pickup', (select to_jsonb(r) from public.vendor_pickup_rules r where r.vendor_id = p_vendor),
    'sections', coalesce((select jsonb_agg(jsonb_build_object('id', sec.id, 'name', sec.name) order by sec.position, sec.name)
      from public.shop_sections sec where sec.vendor_id = p_vendor), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(jsonb_build_object(
        'id', pr.id, 'name', pr.name, 'price_xcd', pr.price_xcd, 'sell_unit', coalesce(pr.sell_unit,'each'),
        'cut_to_length', coalesce(pr.cut_to_length,false), 'length_min', pr.length_min, 'length_step', pr.length_step,
        'length_max', pr.length_max, 'price_per_foot', pr.price_per_foot, 'is_heavy', coalesce(pr.is_heavy,false),
        'spec_grade', pr.spec_grade, 'spec_gauge', pr.spec_gauge, 'spec_length', pr.spec_length,
        'spec_width', pr.spec_width, 'spec_thickness', pr.spec_thickness, 'stock_display', pr.stock_display,
        'trade_price_xcd', tp.trade_price_xcd,
        'breaks', coalesce((select jsonb_agg(jsonb_build_object('min_qty', b.min_qty, 'unit_price_xcd', b.unit_price_xcd) order by b.min_qty)
                             from public.product_price_breaks b where b.product_id = pr.id), '[]'::jsonb)
      ) order by pr.name)
      from public.products pr
      left join public.product_trade_prices tp on tp.product_id = pr.id
     where pr.vendor_id = p_vendor), '[]'::jsonb),
    'heavy_delivery_enabled', coalesce(s.heavy_delivery_enabled, false),
    'heavy_delivery_fee_xcd', coalesce(s.heavy_delivery_fee_xcd, 0),
    'heavy_delivery_basis', coalesce(s.heavy_delivery_basis, 'flat'),
    'heavy_vehicle_fees', coalesce(s.heavy_vehicle_fees, '{}'::jsonb),
    'calc_blocks', coalesce(s.calc_blocks, '{}'::jsonb),
    'calc_cement', coalesce(s.calc_cement, '{}'::jsonb),
    'calc_paint', coalesce(s.calc_paint, '{}'::jsonb),
    'trade_accounts', coalesce((select jsonb_agg(jsonb_build_object('customer_id', t.customer_id, 'name', p.full_name,
        'status', t.status, 'notes', t.notes, 'updated_at', t.updated_at) order by t.updated_at desc)
      from public.vendor_trade_accounts t join public.profiles p on p.id = t.customer_id
     where t.vendor_id = p_vendor), '[]'::jsonb));
end $$;
revoke all on function public.vendor_building_setup(uuid) from public, anon;
grant execute on function public.vendor_building_setup(uuid) to authenticated;

create or replace function public.vendor_building_starter(p_vendor uuid, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare names text[] := array['Cement and Blocks','Lumber','Steel','Roofing','Plumbing','Electrical','Paint','Tools','Hardware'];
  i int; existing int;
begin
  perform public._bld_editor(p_vendor);
  select count(*) into existing from public.shop_sections where vendor_id = p_vendor;
  if existing = 0 then
    for i in 1..array_length(names,1) loop
      insert into public.shop_sections(vendor_id, name, position) values (p_vendor, names[i], i);
    end loop;
  end if;
  insert into public.vendor_template_settings(vendor_id, updated_at, updated_by)
  values (p_vendor, now(), auth.uid())
  on conflict (vendor_id) do update set updated_at = now(), updated_by = auth.uid();
  perform public._audit(p_vendor, 'building_starter', null, jsonb_build_object('tiles', names));
  return public.vendor_building_setup(p_vendor) || jsonb_build_object('sections_added', case when existing = 0 then 9 else 0 end);
end $$;
revoke all on function public.vendor_building_starter(uuid, jsonb) from public, anon;
grant execute on function public.vendor_building_starter(uuid, jsonb) to authenticated;

create or replace function public.vendor_building_settings_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare en boolean; fee numeric; basis text; fees jsonb; cb jsonb; cc jsonb; cp jsonb;
begin
  perform public._bld_editor(p_vendor);
  p := coalesce(p, '{}'::jsonb);
  begin
    en := coalesce((p->>'heavy_delivery_enabled')::boolean, false);
    fee := coalesce(nullif(p->>'heavy_delivery_fee_xcd','')::numeric, 0);
    basis := coalesce(nullif(p->>'heavy_delivery_basis',''), 'flat');
    fees := case when jsonb_typeof(p->'heavy_vehicle_fees') = 'object' then p->'heavy_vehicle_fees' else '{}'::jsonb end;
    cb := case when jsonb_typeof(p->'calc_blocks') = 'object' then p->'calc_blocks' else null end;
    cc := case when jsonb_typeof(p->'calc_cement') = 'object' then p->'calc_cement' else null end;
    cp := case when jsonb_typeof(p->'calc_paint') = 'object' then p->'calc_paint' else null end;
  exception when others then raise exception 'Check the delivery fee and calculator settings'; end;
  if basis not in ('flat','vehicle','weight') then raise exception 'Delivery fee is flat, by vehicle size, or by weight'; end if;
  if fee < 0 or fee > 10000 then raise exception 'The heavy-item delivery fee is 0 to EC$10,000'; end if;
  insert into public.vendor_template_settings(vendor_id, heavy_delivery_enabled, heavy_delivery_fee_xcd, heavy_delivery_basis, heavy_vehicle_fees,
    calc_blocks, calc_cement, calc_paint, updated_at, updated_by)
  values (p_vendor, en, fee, basis, fees, coalesce(cb, '{}'::jsonb), coalesce(cc, '{}'::jsonb), coalesce(cp, '{}'::jsonb), now(), auth.uid())
  on conflict (vendor_id) do update set
    heavy_delivery_enabled = excluded.heavy_delivery_enabled,
    heavy_delivery_fee_xcd = excluded.heavy_delivery_fee_xcd,
    heavy_delivery_basis = excluded.heavy_delivery_basis,
    heavy_vehicle_fees = excluded.heavy_vehicle_fees,
    calc_blocks = case when cb is null then vendor_template_settings.calc_blocks else excluded.calc_blocks end,
    calc_cement = case when cc is null then vendor_template_settings.calc_cement else excluded.calc_cement end,
    calc_paint = case when cp is null then vendor_template_settings.calc_paint else excluded.calc_paint end,
    updated_at = now(), updated_by = auth.uid();
  return public.vendor_building_setup(p_vendor);
end $$;
revoke all on function public.vendor_building_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_building_settings_save(uuid, jsonb) to authenticated;

create or replace function public.vendor_building_product_save(p_vendor uuid, p_product uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare su text; cut boolean; lmin numeric; lstep numeric; lmax numeric; ppf numeric; heavy boolean;
  sg text; sga text; sl numeric; sw numeric; sth numeric; stock text;
begin
  perform public._bld_editor(p_vendor);
  if not exists (select 1 from public.products where id = p_product and vendor_id = p_vendor) then
    raise exception 'That product is not in this shop'; end if;
  p := coalesce(p, '{}'::jsonb);
  begin
    su := coalesce(nullif(btrim(p->>'sell_unit'),''), 'each');
    cut := coalesce((p->>'cut_to_length')::boolean, false);
    lmin := nullif(p->>'length_min','')::numeric;
    lstep := nullif(p->>'length_step','')::numeric;
    lmax := nullif(p->>'length_max','')::numeric;
    ppf := nullif(p->>'price_per_foot','')::numeric;
    heavy := coalesce((p->>'is_heavy')::boolean, false);
    sg := nullif(btrim(p->>'spec_grade'),'');
    sga := nullif(btrim(p->>'spec_gauge'),'');
    sl := nullif(p->>'spec_length','')::numeric;
    sw := nullif(p->>'spec_width','')::numeric;
    sth := nullif(p->>'spec_thickness','')::numeric;
    stock := coalesce(nullif(p->>'stock_display',''), 'hidden');
  exception when others then raise exception 'Check the unit, length and spec fields'; end;
  if su not in ('each','bag','sheet','length','ft','m','cu_yd','ton') then raise exception 'Choose a sell unit'; end if;
  if stock not in ('hidden','exact','level') then stock := 'hidden'; end if;
  if cut and su not in ('ft','m','length') then su := case when su = 'm' then 'm' else 'ft' end; end if;
  update public.products set
    sell_unit = su, cut_to_length = cut, length_min = lmin, length_step = lstep, length_max = lmax,
    price_per_foot = ppf, is_heavy = heavy,
    spec_grade = sg, spec_gauge = sga, spec_length = sl, spec_width = sw, spec_thickness = sth,
    stock_display = stock
   where id = p_product and vendor_id = p_vendor;
  return jsonb_build_object('ok', true, 'product_id', p_product);
end $$;
revoke all on function public.vendor_building_product_save(uuid, uuid, jsonb) from public, anon;
grant execute on function public.vendor_building_product_save(uuid, uuid, jsonb) to authenticated;

create or replace function public.vendor_price_breaks_save(p_vendor uuid, p_product uuid, p_breaks jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare el jsonb; q numeric; px numeric; n int := 0;
begin
  perform public._bld_editor(p_vendor);
  if not exists (select 1 from public.products where id = p_product and vendor_id = p_vendor) then
    raise exception 'That product is not in this shop'; end if;
  delete from public.product_price_breaks where product_id = p_product;
  if p_breaks is null or jsonb_typeof(p_breaks) <> 'array' then
    return jsonb_build_object('ok', true, 'count', 0); end if;
  for el in select * from jsonb_array_elements(p_breaks) loop
    begin q := (el->>'min_qty')::numeric; px := (el->>'unit_price_xcd')::numeric;
    exception when others then raise exception 'Each price break needs a quantity and a unit price'; end;
    if q is null or q <= 0 or px is null or px < 0 then raise exception 'Each price break needs a quantity and a unit price'; end if;
    insert into public.product_price_breaks(product_id, min_qty, unit_price_xcd) values (p_product, q, px)
    on conflict (product_id, min_qty) do update set unit_price_xcd = excluded.unit_price_xcd;
    n := n + 1;
  end loop;
  if n > 12 then raise exception 'Up to 12 price breaks per product'; end if;
  return jsonb_build_object('ok', true, 'count', n);
end $$;
revoke all on function public.vendor_price_breaks_save(uuid, uuid, jsonb) from public, anon;
grant execute on function public.vendor_price_breaks_save(uuid, uuid, jsonb) to authenticated;

create or replace function public.vendor_trade_account_set(p_vendor uuid, p_customer uuid, p_status text, p_notes text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare st text := lower(btrim(coalesce(p_status, '')));
begin
  perform public._bld_editor(p_vendor);
  if st not in ('pending','approved','removed') then raise exception 'Choose approved or removed'; end if;
  if not exists (select 1 from public.profiles where id = p_customer) then raise exception 'Unknown customer'; end if;
  insert into public.vendor_trade_accounts(vendor_id, customer_id, status, approved_by, notes, updated_at)
  values (p_vendor, p_customer, st, case when st = 'approved' then auth.uid() end, nullif(btrim(coalesce(p_notes,'')),''), now())
  on conflict (vendor_id, customer_id) do update set status = excluded.status,
    approved_by = case when excluded.status = 'approved' then auth.uid() else vendor_trade_accounts.approved_by end,
    notes = excluded.notes, updated_at = now();
  perform public._audit(p_vendor, 'trade_account', p_customer, jsonb_build_object('status', st));
  return public.vendor_building_setup(p_vendor);
end $$;
revoke all on function public.vendor_trade_account_set(uuid, uuid, text, text) from public, anon;
grant execute on function public.vendor_trade_account_set(uuid, uuid, text, text) to authenticated;

create or replace function public.building_trade_request(p_vendor uuid, p_notes text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please log in'; end if;
  if not public._bld_shop(p_vendor) then raise exception 'This shop does not offer trade accounts'; end if;
  insert into public.vendor_trade_accounts(vendor_id, customer_id, status, notes, updated_at)
  values (p_vendor, u, 'pending', nullif(btrim(coalesce(p_notes,'')),''), now())
  on conflict (vendor_id, customer_id) do update set
    status = case when vendor_trade_accounts.status = 'removed' then 'pending' else vendor_trade_accounts.status end,
    notes = coalesce(excluded.notes, vendor_trade_accounts.notes), updated_at = now();
  return jsonb_build_object('ok', true, 'status', (select status from public.vendor_trade_accounts where vendor_id = p_vendor and customer_id = u));
end $$;
revoke all on function public.building_trade_request(uuid, text) from public, anon;
grant execute on function public.building_trade_request(uuid, text) to authenticated;

create or replace function public.vendor_trade_price_save(p_vendor uuid, p_product uuid, p_price numeric) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._bld_editor(p_vendor);
  if not exists (select 1 from public.products where id = p_product and vendor_id = p_vendor) then
    raise exception 'That product is not in this shop'; end if;
  if p_price is null then
    delete from public.product_trade_prices where product_id = p_product;
    return jsonb_build_object('ok', true, 'cleared', true);
  end if;
  if p_price < 0 or p_price > 100000 then raise exception 'Trade price is 0 to EC$100,000'; end if;
  insert into public.product_trade_prices(product_id, vendor_id, trade_price_xcd) values (p_product, p_vendor, p_price)
  on conflict (product_id) do update set trade_price_xcd = excluded.trade_price_xcd, vendor_id = excluded.vendor_id;
  return jsonb_build_object('ok', true, 'trade_price_xcd', p_price);
end $$;
revoke all on function public.vendor_trade_price_save(uuid, uuid, numeric) from public, anon;
grant execute on function public.vendor_trade_price_save(uuid, uuid, numeric) to authenticated;


create or replace function public.building_calc_suggest(p_vendor uuid, p_kind text, p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare k text := lower(btrim(coalesce(p_kind,''))); s public.vendor_template_settings;
  L numeric; H numeric; W numeric; T numeric; coats numeric; waste numeric; bpsf numeric; bags numeric; cover numeric;
  area numeric; cu_yd numeric; qty numeric; note text; pid uuid; assume jsonb;
begin
  if not public._bld_shop(p_vendor) then raise exception 'Calculators are part of the Building Supplies template'; end if;
  p := coalesce(p, '{}'::jsonb);
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  if k = 'blocks' then
    assume := coalesce(s.calc_blocks, '{}'::jsonb);
    begin L := (p->>'length_ft')::numeric; H := (p->>'height_ft')::numeric;
    exception when others then raise exception 'Enter the wall length and height in feet'; end;
    if L is null or H is null or L <= 0 or H <= 0 or L > 10000 or H > 200 then
      raise exception 'Enter the wall length and height in feet'; end if;
    bpsf := coalesce(nullif(assume->>'blocks_per_sqft','')::numeric, 1.125);
    waste := coalesce(nullif(assume->>'wastage_pct','')::numeric, 5);
    area := L * H;
    qty := ceil(area * bpsf * (1 + waste/100.0));
    pid := nullif(assume->>'product_id','')::uuid;
    note := 'Estimate for a '||trim(to_char(L,'FM999990.##'))||' × '||trim(to_char(H,'FM999990.##'))||' ft wall, '
         || trim(to_char(bpsf,'FM990.000')) || ' blocks per sq ft, '||trim(to_char(waste,'FM990.##'))||'% wastage.';
    return jsonb_build_object('ok', true, 'kind', 'blocks', 'estimate', true, 'qty', qty, 'unit', 'each',
      'product_id', pid, 'area_sqft', round(area,2), 'note', note);
  elsif k = 'cement' then
    assume := coalesce(s.calc_cement, '{}'::jsonb);
    begin L := (p->>'length_ft')::numeric; W := (p->>'width_ft')::numeric; T := (p->>'thickness_in')::numeric;
    exception when others then raise exception 'Enter the slab length, width and thickness'; end;
    if L is null or W is null or T is null or L <= 0 or W <= 0 or T <= 0 or L > 10000 or W > 10000 or T > 36 then
      raise exception 'Enter the slab length, width (feet) and thickness (inches)'; end if;
    bags := coalesce(nullif(assume->>'bags_per_cu_yd','')::numeric, 6);
    waste := coalesce(nullif(assume->>'wastage_pct','')::numeric, 5);
    cu_yd := (L * W * (T/12.0)) / 27.0;
    qty := ceil(cu_yd * bags * (1 + waste/100.0));
    pid := nullif(assume->>'product_id','')::uuid;
    note := 'Estimate for a '||trim(to_char(L,'FM999990.##'))||' × '||trim(to_char(W,'FM999990.##'))||' ft slab, '
         || trim(to_char(T,'FM990.##')) || ' in thick ('||trim(to_char(cu_yd,'FM999990.00'))||' cu yd), '
         || trim(to_char(bags,'FM990.##')) || ' bags per cu yd, '||trim(to_char(waste,'FM990.##'))||'% wastage.';
    return jsonb_build_object('ok', true, 'kind', 'cement', 'estimate', true, 'qty', qty, 'unit', 'bag',
      'product_id', pid, 'cu_yd', round(cu_yd,3), 'note', note);
  elsif k = 'paint' then
    assume := coalesce(s.calc_paint, '{}'::jsonb);
    begin area := coalesce((p->>'area_sqft')::numeric, (p->>'length_ft')::numeric * (p->>'height_ft')::numeric);
           coats := coalesce((p->>'coats')::numeric, 2);
    exception when others then raise exception 'Enter the wall area or length and height, and the number of coats'; end;
    if area is null or area <= 0 or area > 100000 or coats is null or coats < 1 or coats > 6 then
      raise exception 'Enter the wall area (sq ft) and 1 to 6 coats'; end if;
    cover := coalesce(nullif(assume->>'sqft_per_gallon','')::numeric, 350);
    waste := coalesce(nullif(assume->>'wastage_pct','')::numeric, 10);
    qty := ceil((area * coats / cover) * (1 + waste/100.0));
    pid := nullif(assume->>'product_id','')::uuid;
    note := 'Estimate for '||trim(to_char(area,'FM999990.##'))||' sq ft, '||trim(to_char(coats,'FM990.##'))
         || ' coat(s), '||trim(to_char(cover,'FM999990'))||' sq ft per gallon, '||trim(to_char(waste,'FM990.##'))||'% wastage.';
    return jsonb_build_object('ok', true, 'kind', 'paint', 'estimate', true, 'qty', qty, 'unit', 'each',
      'product_id', pid, 'area_sqft', round(area,2), 'note', note);
  else
    raise exception 'Choose the blocks, cement or paint calculator';
  end if;
end $$;
revoke all on function public.building_calc_suggest(uuid, text, jsonb) from public;
grant execute on function public.building_calc_suggest(uuid, text, jsonb) to anon, authenticated;

create or replace function public.building_quote_request_from_list(p_vendor uuid, p_list uuid, p_details text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); qid uuid; n int;
begin
  if u is null then raise exception 'Please log in'; end if;
  if not public._bld_shop(p_vendor) then raise exception 'Quotes are part of the Building Supplies template'; end if;
  if not exists (select 1 from public.customer_lists where id = p_list and user_id = u) then
    raise exception 'That list was not found'; end if;
  select count(*) into n from public.customer_list_items i join public.products p on p.id = i.product_id
   where i.list_id = p_list and p.vendor_id = p_vendor and p.active;
  if n is null or n = 0 then raise exception 'Add items from this shop to the list first'; end if;
  if char_length(btrim(coalesce(p_details,''))) > 1000 then raise exception 'Details can be up to 1000 characters'; end if;
  insert into public.building_quotes(vendor_id, customer_id, list_id, status, details, created_by)
  values (p_vendor, u, p_list, 'requested', nullif(btrim(coalesce(p_details,'')),''), u) returning id into qid;
  return jsonb_build_object('ok', true, 'quote_id', qid, 'status', 'requested', 'items', n);
end $$;
revoke all on function public.building_quote_request_from_list(uuid, uuid, text) from public, anon;
grant execute on function public.building_quote_request_from_list(uuid, uuid, text) to authenticated;

create or replace function public.vendor_building_quote_send(p_quote uuid, p_lines jsonb, p_note text default null, p_days int default 14) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.building_quotes; el jsonb; pid uuid; qy int; ln numeric; px numeric; tot numeric := 0; i int := 0; days int;
begin
  select * into q from public.building_quotes where id = p_quote;
  if not found then raise exception 'That quote was not found'; end if;
  perform public._bld_editor(q.vendor_id);
  if q.status not in ('requested','open') then raise exception 'This quote cannot be sent again'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then
    raise exception 'Add at least one line to the quote'; end if;
  days := least(greatest(coalesce(p_days, 14), 1), 60);
  delete from public.building_quote_lines where quote_id = q.id;
  for el in select * from jsonb_array_elements(p_lines) loop
    begin
      pid := (el->>'product_id')::uuid; qy := (el->>'qty')::int; px := (el->>'unit_price_xcd')::numeric;
      ln := case when el ? 'length' then (el->>'length')::numeric end;
    exception when others then raise exception 'Each quote line needs a product, quantity and unit price'; end;
    if not exists (select 1 from public.products where id = pid and vendor_id = q.vendor_id and active) then
      raise exception 'Every line must be a product from this shop'; end if;
    if qy is null or qy < 1 or px is null or px < 0 then raise exception 'Each quote line needs a product, quantity and unit price'; end if;
    i := i + 1;
    insert into public.building_quote_lines(quote_id, product_id, qty, length_amount, unit_price_xcd, note, position)
    values (q.id, pid, qy, ln, px, nullif(btrim(coalesce(el->>'note','')),''), i);
    tot := tot + round(px * qy, 2);
  end loop;
  update public.building_quotes set status = 'open', total_xcd = tot, note = nullif(btrim(coalesce(p_note,'')),''),
    expires_at = now() + (days || ' days')::interval, decided_at = null where id = q.id;
  return jsonb_build_object('ok', true, 'quote_id', q.id, 'status', 'open', 'total_xcd', tot, 'expires_at', now() + (days || ' days')::interval);
end $$;
revoke all on function public.vendor_building_quote_send(uuid, jsonb, text, int) from public, anon;
grant execute on function public.vendor_building_quote_send(uuid, jsonb, text, int) to authenticated;

create or replace function public.building_quote_accept(p_quote uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.building_quotes; u uuid := auth.uid();
begin
  if u is null then raise exception 'Please log in'; end if;
  select * into q from public.building_quotes where id = p_quote;
  if not found or q.customer_id is distinct from u then raise exception 'That quote was not found'; end if;
  if q.status is distinct from 'open' then raise exception 'This quote is not open'; end if;
  if q.expires_at is not null and q.expires_at < now() then
    update public.building_quotes set status = 'expired', decided_at = now() where id = q.id;
    raise exception 'This quote has expired'; end if;
  update public.building_quotes set status = 'accepted', decided_at = now() where id = q.id;
  return jsonb_build_object('ok', true, 'quote_id', q.id, 'status', 'accepted', 'total_xcd', q.total_xcd);
end $$;
revoke all on function public.building_quote_accept(uuid) from public, anon;
grant execute on function public.building_quote_accept(uuid) to authenticated;

create or replace function public.building_quote_place(p_quote uuid, p_contact_phone text, p_plan jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.building_quotes; u uuid := auth.uid(); cart jsonb; res jsonb; plan jsonb;
begin
  if u is null then raise exception 'Please log in'; end if;
  select * into q from public.building_quotes where id = p_quote;
  if not found or q.customer_id is distinct from u then raise exception 'That quote was not found'; end if;
  if q.status is distinct from 'accepted' then raise exception 'Accept the quote before placing the order'; end if;
  if q.expires_at is not null and q.expires_at < now() then raise exception 'This quote has expired'; end if;
  select jsonb_agg(jsonb_build_object('product_id', l.product_id, 'quantity', l.qty, 'length', l.length_amount) order by l.position)
    into cart from public.building_quote_lines l where l.quote_id = q.id;
  if cart is null then raise exception 'This quote has no lines'; end if;
  plan := coalesce(p_plan, '{}'::jsonb);
  perform set_config('cc.building_quote', q.id::text, true);
  begin
    res := public.place_order_v2(cart, plan, p_contact_phone, null, null, null, 'pickup', null);
  exception when others then perform set_config('cc.building_quote', '', true); raise; end;
  perform set_config('cc.building_quote', '', true);
  return res;
end $$;
revoke all on function public.building_quote_place(uuid, text, jsonb) from public, anon;
grant execute on function public.building_quote_place(uuid, text, jsonb) to authenticated;


create or replace function public.my_building_quotes() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please log in'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'vendor_id', q.vendor_id, 'vendor_name', v.name,
      'status', q.status, 'total_xcd', q.total_xcd, 'note', q.note, 'details', q.details, 'expires_at', q.expires_at,
      'created_at', q.created_at,
      'lines', coalesce((select jsonb_agg(jsonb_build_object('product_id', l.product_id, 'name', p.name, 'qty', l.qty,
          'length', l.length_amount, 'unit_price_xcd', l.unit_price_xcd, 'note', l.note) order by l.position)
        from public.building_quote_lines l join public.products p on p.id = l.product_id where l.quote_id = q.id), '[]'::jsonb))
      order by q.created_at desc)
    from public.building_quotes q join public.vendors v on v.id = q.vendor_id where q.customer_id = u), '[]'::jsonb);
end $$;
revoke all on function public.my_building_quotes() from public, anon;
grant execute on function public.my_building_quotes() to authenticated;

create or replace function public.vendor_building_quotes(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then
    raise exception 'Only the shop team can see quotes'; end if;
  if not public._bld_shop(p_vendor) then return jsonb_build_object('is_building_supplies', false, 'quotes', '[]'::jsonb); end if;
  return jsonb_build_object('is_building_supplies', true, 'quotes', coalesce((select jsonb_agg(jsonb_build_object(
      'id', q.id, 'customer_id', q.customer_id, 'customer_name', p.full_name, 'status', q.status, 'total_xcd', q.total_xcd,
      'note', q.note, 'details', q.details, 'expires_at', q.expires_at, 'created_at', q.created_at, 'list_id', q.list_id,
      'lines', coalesce((select jsonb_agg(jsonb_build_object('product_id', l.product_id, 'name', pr.name, 'qty', l.qty,
          'length', l.length_amount, 'unit_price_xcd', l.unit_price_xcd, 'note', l.note) order by l.position)
        from public.building_quote_lines l join public.products pr on pr.id = l.product_id where l.quote_id = q.id), '[]'::jsonb))
      order by q.created_at desc)
    from public.building_quotes q join public.profiles p on p.id = q.customer_id where q.vendor_id = p_vendor), '[]'::jsonb));
end $$;
revoke all on function public.vendor_building_quotes(uuid) from public, anon;
grant execute on function public.vendor_building_quotes(uuid) to authenticated;

create or replace function public.building_page(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.vendor_template_settings; trade boolean := false; uid uuid := auth.uid();
begin
  if not public._bld_shop(p_vendor) then return jsonb_build_object('is_building_supplies', false); end if;
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  if uid is not null then
    trade := exists (select 1 from public.vendor_trade_accounts t
                      where t.vendor_id = p_vendor and t.customer_id = uid and t.status = 'approved');
  end if;
  return jsonb_build_object('is_building_supplies', true,
    'trade', trade,
    'trade_status', case when uid is null then null else
      (select t.status from public.vendor_trade_accounts t where t.vendor_id = p_vendor and t.customer_id = uid) end,
    'pickup', (select to_jsonb(r) from public.vendor_pickup_rules r where r.vendor_id = p_vendor),
    'heavy_delivery_enabled', coalesce(s.heavy_delivery_enabled, false),
    'heavy_delivery_fee_xcd', coalesce(s.heavy_delivery_fee_xcd, 0),
    'heavy_delivery_basis', coalesce(s.heavy_delivery_basis, 'flat'),
    'calcs', jsonb_build_object('blocks', coalesce(s.calc_blocks, '{}'::jsonb),
                               'cement', coalesce(s.calc_cement, '{}'::jsonb),
                               'paint', coalesce(s.calc_paint, '{}'::jsonb)),
    'products', coalesce((select jsonb_object_agg(pr.id::text, jsonb_build_object(
        'name', pr.name, 'price_xcd', pr.price_xcd,
        'sell_unit', coalesce(pr.sell_unit, 'each'), 'cut_to_length', coalesce(pr.cut_to_length, false),
        'length_min', pr.length_min, 'length_step', pr.length_step, 'length_max', pr.length_max,
        'price_per_foot', pr.price_per_foot, 'is_heavy', coalesce(pr.is_heavy, false),
        'spec_grade', pr.spec_grade, 'spec_gauge', pr.spec_gauge,
        'spec_length', pr.spec_length, 'spec_width', pr.spec_width, 'spec_thickness', pr.spec_thickness,
        'stock_display', pr.stock_display, 'stock_qty', pr.stock_qty,
        'stock_level', case when pr.stock_display = 'exact' and pr.stock_qty is not null and pr.stock_qty <= 0 then 'sold_out'
                            when pr.stock_display = 'exact' and pr.stock_qty is not null and pr.stock_qty <= 5 then 'low'
                            when pr.stock_display = 'exact' then 'in_stock'
                            when pr.stock_display = 'level' and pr.stock_qty is not null and pr.stock_qty <= 0 then 'sold_out'
                            when pr.stock_display = 'level' and pr.stock_qty is not null and pr.stock_qty <= 5 then 'low'
                            when pr.stock_display = 'level' then 'in_stock' else null end,
        'trade_price_xcd', case when trade then tp.trade_price_xcd end,
        'breaks', coalesce((select jsonb_agg(jsonb_build_object('min_qty', b.min_qty, 'unit_price_xcd', b.unit_price_xcd) order by b.min_qty)
                             from public.product_price_breaks b where b.product_id = pr.id), '[]'::jsonb)
      ))
      from public.products pr
      left join public.product_trade_prices tp on tp.product_id = pr.id
     where pr.vendor_id = p_vendor and pr.active), '{}'::jsonb));
end $$;
revoke all on function public.building_page(uuid) from public;
grant execute on function public.building_page(uuid) to anon, authenticated;

create or replace function public.vendor_building_insights(p_vendor uuid, p_days int default 30) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare d int := least(greatest(coalesce(p_days, 30), 1), 365); since timestamptz;
begin
  since := now() - make_interval(days => d);
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then
    raise exception 'Only the shop team can see insights'; end if;
  if not public._bld_shop(p_vendor) then return jsonb_build_object('is_building_supplies', false); end if;
  return jsonb_build_object('is_building_supplies', true, 'days', d,
    'orders', (select count(*) from public.orders o where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'),
    'sales_xcd', (select coalesce(sum(o.total_xcd),0) from public.orders o where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'),
    'avg_order_xcd', (select coalesce(round(avg(o.total_xcd),2),0) from public.orders o where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'),
    'trade_orders', (select count(*) from public.orders o where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'
                      and exists (select 1 from public.order_items i where i.order_id = o.id and i.trade_applied)),
    'retail_orders', (select count(*) from public.orders o where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'
                      and not exists (select 1 from public.order_items i where i.order_id = o.id and i.trade_applied)),
    'quotes_requested', (select count(*) from public.building_quotes q where q.vendor_id = p_vendor and q.created_at >= since),
    'quotes_accepted', (select count(*) from public.building_quotes q where q.vendor_id = p_vendor and q.status = 'accepted' and coalesce(q.decided_at, q.created_at) >= since),
    'by_section', coalesce((select jsonb_agg(jsonb_build_object('section', coalesce(sec.name, 'Uncategorised'), 'sales_xcd', s.amt) order by s.amt desc)
      from (select p.section_id, sum(i.line_total_xcd) amt
              from public.order_items i join public.orders o on o.id = i.order_id join public.products p on p.id = i.product_id
             where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'
             group by p.section_id) s
      left join public.shop_sections sec on sec.id = s.section_id), '[]'::jsonb));
end $$;
revoke all on function public.vendor_building_insights(uuid, int) from public, anon;
grant execute on function public.vendor_building_insights(uuid, int) to authenticated;

-- foodstore_slots also serves Building Supplies yard pickup (same rules table)
create or replace function public.foodstore_slots(p_vendor uuid, p_from date default null, p_days int default 7) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r public.vendor_pickup_rules; start_d date; n int; d date; dow int; t time; st timestamptz; en timestamptz;
  out jsonb := '[]'::jsonb; used int; nowg timestamptz := now(); today date;
begin
  if not (public._fs_shop(p_vendor) or public._bld_shop(p_vendor)) then return jsonb_build_object('enabled', false, 'slots', '[]'::jsonb); end if;
  select * into r from public.vendor_pickup_rules where vendor_id = p_vendor;
  if not found or not r.enabled then return jsonb_build_object('enabled', false, 'slots', '[]'::jsonb); end if;
  today := (nowg at time zone 'America/Grenada')::date;
  start_d := coalesce(p_from, today);
  n := least(greatest(coalesce(p_days, r.book_ahead_days), 1), r.book_ahead_days);
  if start_d < today then start_d := today; end if;
  if start_d > today + r.book_ahead_days then
    return jsonb_build_object('enabled', true, 'slots', '[]'::jsonb, 'opens', r.opens, 'closes', r.closes,
      'slot_minutes', r.slot_minutes, 'capacity', r.capacity, 'cutoff_minutes', r.cutoff_minutes, 'days', to_jsonb(r.days));
  end if;
  for d in select gs::date from generate_series(start_d, least(start_d + (n - 1), today + r.book_ahead_days), interval '1 day') gs loop
    dow := extract(dow from d)::int;
    if not dow = any(r.days) then continue; end if;
    t := r.opens;
    while t + (r.slot_minutes || ' minutes')::interval <= r.closes loop
      st := (d::text || ' ' || t::text)::timestamp at time zone 'America/Grenada';
      en := st + (r.slot_minutes || ' minutes')::interval;
      if st >= nowg + (r.cutoff_minutes || ' minutes')::interval then
        select count(*)::int into used from public.orders o
         where o.vendor_id = p_vendor and o.pickup_slot_start = st and o.status <> 'cancelled';
        out := out || jsonb_build_array(jsonb_build_object('start', st, 'end', en, 'capacity', r.capacity,
          'used', used, 'remaining', greatest(r.capacity - used, 0), 'full', used >= r.capacity));
      end if;
      t := t + (r.slot_minutes || ' minutes')::interval;
    end loop;
  end loop;
  return jsonb_build_object('enabled', true, 'slots', out, 'opens', r.opens, 'closes', r.closes,
    'slot_minutes', r.slot_minutes, 'capacity', r.capacity, 'cutoff_minutes', r.cutoff_minutes, 'days', to_jsonb(r.days),
    'book_ahead_days', r.book_ahead_days);
end $$;
revoke all on function public.foodstore_slots(uuid, date, int) from public;
grant execute on function public.foodstore_slots(uuid, date, int) to anon, authenticated;

-- =====================================================================================================
-- Carriacou Connect v1.28: Food Store template (Phase 5) — grocery / mini-mart storefront.
-- Run AFTER storefront_template_check.sql (order: ... storefront_restaurant.sql, storefront_template_check.sql,
--   storefront_foodstore.sql, then vendor_rename.sql). Safe to run more than once.
-- vendor_rename.sql does not redefine any function in this file; it can run after this one.
-- Re-run dependencies: this file redefines _opt_price (last set by storefront_restaurant.sql), _cart_priced and
--   place_order (storefront_options.sql), _deal_discount, vendor_promos and shop_promos (storefront_pizzeria.sql)
--   and _cart_lines_json (storefront_options.sql). If any of those files is ever run again, run this file again after it.
--   vendor_promos / shop_promos stay combo-only so multi-buy deals (managed in Food Store tools) do not show as combo cards.
-- Do NOT redefine _shop_has_template here; keep the strict true/false helper from storefront_template_check.sql.
-- Payments stay in mock mode: nothing here charges a card. By-weight increases on a card order are due on pickup
--   (packing_due_xcd). Decreases and removals use the existing mock card refund.
-- Defaults change no existing live prices or behaviour: products stay sold "each"; stock display stays hidden;
--   pickup slots are off until the shop turns them on; best-by dates are optional; there is no automatic substitution.
-- =====================================================================================================
-- =====================================================================================================
-- 0. Columns and tables (safe defaults)
-- =====================================================================================================
alter table public.products add column if not exists sell_mode text not null default 'each';
alter table public.products add column if not exists weight_unit text;
alter table public.products add column if not exists weight_step numeric(10,3);
alter table public.products add column if not exists weight_min numeric(10,3);
alter table public.products add column if not exists weight_max numeric(10,3);
alter table public.products add column if not exists max_weight_increase_pct numeric(5,2);
alter table public.products add column if not exists best_by_date date;  -- optional, no default, not required
alter table public.products add column if not exists is_local boolean not null default false;
alter table public.products add column if not exists stock_display text not null default 'hidden';
alter table public.products add column if not exists is_chilled boolean not null default false;
alter table public.products add column if not exists is_frozen boolean not null default false;
alter table public.products add column if not exists pack_label text;
alter table public.products add column if not exists max_per_order numeric(10,3);

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'products_sell_mode_ck') then
    alter table public.products add constraint products_sell_mode_ck check (sell_mode in ('each','weight')); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_weight_unit_ck') then
    alter table public.products add constraint products_weight_unit_ck check (weight_unit is null or weight_unit in ('lb','kg')); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_weight_step_ck') then
    alter table public.products add constraint products_weight_step_ck check (weight_step is null or (weight_step > 0 and weight_step <= 100)); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_weight_min_ck') then
    alter table public.products add constraint products_weight_min_ck check (weight_min is null or (weight_min > 0 and weight_min <= 1000)); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_weight_max_ck') then
    alter table public.products add constraint products_weight_max_ck check (weight_max is null or (weight_max > 0 and weight_max <= 1000)); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_weight_range_ck') then
    alter table public.products add constraint products_weight_range_ck check (weight_min is null or weight_max is null or weight_min <= weight_max); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_weight_mode_ck') then
    alter table public.products add constraint products_weight_mode_ck check (sell_mode <> 'weight' or weight_unit is not null); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_max_weight_inc_ck') then
    alter table public.products add constraint products_max_weight_inc_ck check (max_weight_increase_pct is null or (max_weight_increase_pct >= 0 and max_weight_increase_pct <= 100)); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_stock_display_ck') then
    alter table public.products add constraint products_stock_display_ck check (stock_display in ('hidden','exact','level')); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_chilled_frozen_ck') then
    alter table public.products add constraint products_chilled_frozen_ck check (not (is_chilled and is_frozen)); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_pack_label_ck') then
    alter table public.products add constraint products_pack_label_ck check (pack_label is null or char_length(btrim(pack_label)) between 1 and 40); end if;
  if not exists (select 1 from pg_constraint where conname = 'products_max_per_order_ck') then
    alter table public.products add constraint products_max_per_order_ck check (max_per_order is null or (max_per_order > 0 and max_per_order <= 1000)); end if;
end $$;

alter table public.vendor_template_settings add column if not exists max_weight_increase_pct numeric(5,2) not null default 10;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'vendor_tmpl_max_weight_inc_ck') then
    alter table public.vendor_template_settings add constraint vendor_tmpl_max_weight_inc_ck
      check (max_weight_increase_pct >= 0 and max_weight_increase_pct <= 100); end if;
end $$;

alter table public.orders add column if not exists pickup_slot_start timestamptz;
alter table public.orders add column if not exists packing_due_xcd numeric(10,2) not null default 0;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'orders_packing_due_ck') then
    alter table public.orders add constraint orders_packing_due_ck check (packing_due_xcd >= 0 and packing_due_xcd <= 100000); end if;
end $$;
create index if not exists orders_pickup_slot_idx on public.orders(vendor_id, pickup_slot_start) where pickup_slot_start is not null and status <> 'cancelled';

alter table public.order_items add column if not exists ordered_weight numeric(10,3);
alter table public.order_items add column if not exists packed_weight numeric(10,3);
alter table public.order_items add column if not exists packing_status text;
alter table public.order_items add column if not exists packing_note text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'order_items_ordered_weight_ck') then
    alter table public.order_items add constraint order_items_ordered_weight_ck check (ordered_weight is null or (ordered_weight > 0 and ordered_weight <= 1000)); end if;
  if not exists (select 1 from pg_constraint where conname = 'order_items_packed_weight_ck') then
    alter table public.order_items add constraint order_items_packed_weight_ck check (packed_weight is null or (packed_weight > 0 and packed_weight <= 1000)); end if;
  if not exists (select 1 from pg_constraint where conname = 'order_items_packing_status_ck') then
    alter table public.order_items add constraint order_items_packing_status_ck check (packing_status is null or packing_status in ('packed','out')); end if;
  if not exists (select 1 from pg_constraint where conname = 'order_items_packing_note_ck') then
    alter table public.order_items add constraint order_items_packing_note_ck check (packing_note is null or char_length(packing_note) <= 200); end if;
end $$;

alter table public.account_carts add column if not exists weight_amount numeric(10,3);
alter table public.account_carts drop constraint if exists account_carts_weight_ck;
alter table public.account_carts add constraint account_carts_weight_ck
  check (weight_amount is null or (weight_amount > 0 and weight_amount <= 1000));

-- multi-buy deals (X for a price, or buy X get Y free). Combo deals are unchanged.
do $$ declare n text;
begin
  if to_regclass('public.shop_deals') is null then return; end if;
  for n in
    select conname from pg_constraint
     where conrelid = 'public.shop_deals'::regclass and contype = 'c'
       and (pg_get_constraintdef(oid) ilike '%kind%' or (pg_get_constraintdef(oid) ilike '%price_xcd%' and conname is distinct from 'shop_deals_dates_ck'))
  loop
    execute format('alter table public.shop_deals drop constraint %I', n);
  end loop;
  alter table public.shop_deals add constraint shop_deals_kind_ck check (kind in ('combo','multibuy'));
  alter table public.shop_deals add constraint shop_deals_price_ck check (
    price_xcd <= 10000 and ((kind = 'combo' and price_xcd > 0) or (kind = 'multibuy' and price_xcd >= 0)));
end $$;
create table if not exists public.vendor_pickup_rules (
  vendor_id         uuid primary key references public.vendors(id) on delete cascade,
  enabled           boolean not null default false,
  days              int[] not null default '{1,2,3,4,5,6}' check (cardinality(days) between 1 and 7 and days <@ '{0,1,2,3,4,5,6}'::int[]),
  opens             time not null default '08:00',
  closes            time not null default '16:00',
  slot_minutes      int not null default 30 check (slot_minutes in (15,30,60)),
  capacity          int not null default 5 check (capacity between 1 and 50),
  book_ahead_days   int not null default 7 check (book_ahead_days between 1 and 30),
  cutoff_minutes    int not null default 60 check (cutoff_minutes between 0 and 1440),
  updated_at        timestamptz not null default now(),
  updated_by        uuid,
  constraint vendor_pickup_rules_hours_ck check (closes > opens)
);

create table if not exists public.customer_lists (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles(id) on delete cascade,
  name       text not null check (char_length(btrim(name)) between 1 and 60),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists customer_lists_name_uq on public.customer_lists(user_id, lower(name));
create index if not exists customer_lists_user_idx on public.customer_lists(user_id, updated_at desc);

create table if not exists public.customer_list_items (
  list_id     uuid not null references public.customer_lists(id) on delete cascade,
  product_id  uuid not null references public.products(id) on delete cascade,
  qty         int not null default 1 check (qty between 1 and 99),
  weight      numeric(10,3) check (weight is null or (weight > 0 and weight <= 1000)),
  position    int not null default 0,
  primary key (list_id, product_id)
);

create table if not exists public.order_packing_events (
  id             bigint generated always as identity primary key,
  order_id       uuid not null references public.orders(id) on delete cascade,
  item_id        uuid,
  packed_weight  numeric(10,3),
  status         text not null check (status in ('packed','out')),
  note           text check (note is null or char_length(note) <= 200),
  amount_delta   numeric(10,2),
  created_at     timestamptz not null default now(),
  created_by     uuid
);
create index if not exists order_packing_events_order_idx on public.order_packing_events(order_id, created_at);

do $$ declare t text;
begin
  foreach t in array array['vendor_pickup_rules','customer_lists','customer_list_items','order_packing_events'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
  end loop;
end $$;
drop policy if exists vendor_pickup_rules_read on public.vendor_pickup_rules;
create policy vendor_pickup_rules_read on public.vendor_pickup_rules for select to anon, authenticated using (true);
grant select on public.vendor_pickup_rules to anon, authenticated;

-- =====================================================================================================
-- 1. Helpers
-- =====================================================================================================
create or replace function public._fs_shop(p_vendor uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(public._shop_has_template(p_vendor, 'food_store'), false);
$$;
revoke all on function public._fs_shop(uuid) from public, anon, authenticated;

create or replace function public._fs_editor(p_vendor uuid) returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if p_vendor is null or not (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin()) then
    raise exception 'Only the shop owner or a sub-admin can change Food Store settings'; end if;
  if not public._fs_shop(p_vendor) then
    raise exception 'These tools are part of the Food Store template'; end if;
end $$;
revoke all on function public._fs_editor(uuid) from public, anon, authenticated;

create or replace function public._fs_inc_pct(p_vendor uuid, p_product uuid) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select pr.max_weight_increase_pct from public.products pr where pr.id = p_product),
                  (select s.max_weight_increase_pct from public.vendor_template_settings s where s.vendor_id = p_vendor),
                  10);
$$;
revoke all on function public._fs_inc_pct(uuid, uuid) from public, anon, authenticated;

-- =====================================================================================================
-- 2. Pricing hooks (redefined; keep catering, menu block, half-and-half, and combo deals)
-- =====================================================================================================

drop function if exists public._opt_price(uuid, jsonb, text);
drop function if exists public._opt_price(uuid, jsonb, text, numeric);
drop function if exists public._opt_price(uuid, jsonb, text, numeric, numeric);
create or replace function public._opt_price(p_product uuid, p_sel jsonb, p_note text default null, p_weight numeric default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  prd record; ng int; sel jsonb; e jsonb; oid uuid; plc text; picks jsonb := '[]'::jsonb; idx int := 0;
  nt text := nullif(btrim(coalesce(p_note, '')), ''); bad record; g record; cnt int; size_opt uuid;
  snap jsonb; optsum numeric := 0; summ text; keytxt text; inp jsonb; given text; dflt text;
  nm text; qid text := nullif(current_setting('cc.catering', true), ''); qln record; mt text;
begin
  select pr.id, pr.vendor_id, pr.name, pr.price_xcd, pr.active, pr.preset_mode, pr.preset_defaults, pr.line_note_enabled, pr.sold_out_until,
         pr.catering_only, coalesce(pr.sell_mode, 'each') as sell_mode, pr.weight_unit, pr.weight_step, pr.weight_min, pr.weight_max,
         pr.max_per_order, pr.pack_label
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
revoke all on function public._opt_price(uuid, jsonb, text, numeric) from public, anon, authenticated;

create or replace function public._cart_priced(p_cart jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare el jsonb; k text; v jsonb; pid uuid; q int; sel jsonb; nt text; pr jsonb; raw jsonb := '[]'::jsonb; outm jsonb := '{}'::jsonb;
  mk text; key text; vid uuid; cur jsonb; wt numeric; mx int;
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
      raw := raw || jsonb_build_array(jsonb_build_object('product_id', pid, 'qty', least(q, 99), 'sel', sel, 'note', nt, 'weight', wt));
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
      pr := public._opt_price(pid, case when jsonb_typeof(el->'sel') = 'null' then null else el->'sel' end, el->>'note', wt);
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
        'weight', pr->'weight', 'weight_unit', pr->'weight_unit', 'estimated', pr->'estimated'));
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
  el jsonb; k text; v jsonb; pid uuid; q integer; sel jsonb; lnote text; raw jsonb := '[]'::jsonb; pr jsonb; nraw int; wt numeric; mx int; wneed boolean;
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
      wt := null;
      if el ? 'weight' or el ? 'amount' then
        begin wt := coalesce((el->>'weight')::numeric, (el->>'amount')::numeric); exception when others then raise exception 'Invalid amount'; end;
      end if;
      raw := raw || jsonb_build_array(jsonb_build_object('p', pid, 'q', q, 's', sel, 'n', lnote, 'w', wt));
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
  create temp table if not exists _cart_lines_v2(
    product_id uuid not null, line_key text not null, qty integer not null, unit numeric(10,2) not null, base numeric(10,2), optp numeric(10,2),
    summary text, snap jsonb, note text, weight numeric, primary key (product_id, line_key)) on commit drop;
  delete from _cart_lines_v2 where true;
  wneed := false;
  for el in select * from jsonb_array_elements(raw) loop
    select max_per_order into mx from public.products where id = (el->>'p')::uuid;
    if mx is not null and (el->>'q')::int > mx and (select coalesce(sell_mode,'each') from public.products where id = (el->>'p')::uuid) = 'each' then
      raise exception '%: up to % per order', (select name from public.products where id = (el->>'p')::uuid), mx; end if;
    pr := public._opt_price((el->>'p')::uuid, case when jsonb_typeof(el->'s') = 'array' then el->'s' end, el->>'n',
                            case when el ? 'w' and jsonb_typeof(el->'w') <> 'null' then (el->>'w')::numeric end);
    if not (pr->>'ok')::boolean then raise exception '%', pr->>'error'; end if;
    if pr ? 'weight' then
      wneed := true;
      if (el->>'q')::int <> 1 then raise exception 'By-weight items are added one amount at a time'; end if;
    end if;
    insert into _cart_lines_v2 values ((el->>'p')::uuid, pr->>'key', (el->>'q')::int, (pr->>'unit_price_xcd')::numeric,
        (pr->>'base_price_xcd')::numeric, (pr->>'options_price_xcd')::numeric, pr->>'summary',
        case when jsonb_typeof(pr->'selections') = 'array' then pr->'selections' end, pr->>'note',
        case when pr ? 'weight' then (pr->>'weight')::numeric end)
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

    insert into public.order_items(order_id, product_id, product_name, unit_price_xcd, quantity, line_total_xcd,
                                   base_price_xcd, options_price_xcd, selections, options_summary, line_note, config_key, ordered_weight)
    select oid, p.id, p.name, c.unit, c.qty, round(c.unit * c.qty, 2),
           c.base, c.optp, c.snap, c.summary, c.note, nullif(c.line_key, ''), c.weight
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

create or replace function public._deal_discount(p_vendor uuid, p_lines jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  zero jsonb := jsonb_build_object('amount', 0, 'label', null, 'deals', '[]'::jsonb);
  b_p uuid[] := '{}'; b_sz uuid[] := '{}'; b_full numeric[] := '{}'; b_core numeric[] := '{}'; b_left int[] := '{}';
  nb int := 0; el jsonb; pid uuid; q int; unitp numeric; sz uuid; extra numeric; k int; i int;
  d record; s jsonb; sq int; spids uuid[]; ssz uuid[]; tmp int[]; take int[]; save numeric; okd boolean; cand int; cval numeric; v numeric;
  best_id uuid; best_save numeric; best_take int[]; best_name text;
  uses jsonb := '{}'::jsonb; amt jsonb := '{}'::jsonb; names jsonb := '{}'::jsonb; ord text[] := '{}';
  total numeric := 0; rounds int := 0; lbl text; deals jsonb;
  mq int; gq int; need int; got int; sm numeric; idxs int[]; i2 int;
begin
  if p_vendor is null or p_lines is null or jsonb_typeof(p_lines) <> 'array' then return zero; end if;
  if public._template_live(p_vendor) is null then return zero; end if;
  if not exists (select 1 from public.shop_deals x where x.vendor_id = p_vendor and x.active
                   and (x.starts_at is null or x.starts_at <= now()) and (x.ends_at is null or x.ends_at > now())) then return zero; end if;
  for el in select * from jsonb_array_elements(p_lines) loop
    if jsonb_typeof(el) <> 'object' then continue; end if;
    if el ? 'ok' and not coalesce((el->>'ok')::boolean, false) then continue; end if;
    begin
      pid := (el->>'product_id')::uuid; q := coalesce(el->>'qty', el->>'quantity')::int; unitp := (el->>'unit_price_xcd')::numeric;
    exception when others then continue; end;
    if pid is null or q is null or q < 1 or unitp is null or unitp < 0 then continue; end if;
    if not exists (select 1 from public.products pr where pr.id = pid and pr.vendor_id = p_vendor and coalesce(pr.sell_mode,'each') <> 'weight') then continue; end if;
    sz := null; extra := 0;
    if jsonb_typeof(el->'selections') = 'array' then
      begin
        select it.id into sz from jsonb_array_elements(el->'selections') x
          join public.option_items it on it.id = (x->>'option_id')::uuid join public.option_groups og on og.id = it.group_id
         where og.is_size limit 1;
        select coalesce(sum(coalesce((x->>'price_xcd')::numeric, 0)), 0) into extra from jsonb_array_elements(el->'selections') x
          join public.option_items it on it.id = (x->>'option_id')::uuid join public.option_groups og on og.id = it.group_id
         where not og.is_size;
      exception when others then sz := null; extra := 0; end;
    end if;
    nb := nb + 1; b_p := b_p || pid; b_sz := b_sz || sz; b_full := b_full || unitp; b_core := b_core || greatest(unitp - extra, 0);
    b_left := b_left || least(q, 99);
    exit when nb >= 60;
  end loop;
  if nb = 0 then return zero; end if;

  loop
    rounds := rounds + 1;
    exit when rounds > 20;
    best_id := null; best_save := 0;
    for d in select x.* from public.shop_deals x where x.vendor_id = p_vendor and x.active
               and (x.starts_at is null or x.starts_at <= now()) and (x.ends_at is null or x.ends_at > now())
             order by x.position, x.created_at limit 30
    loop
      if coalesce((uses->>(d.id::text))::int, 0) >= d.max_per_order then continue; end if;
      tmp := b_left; take := '{}'; save := 0; okd := true;
      if d.kind = 'multibuy' then
        s := d.slots->0;
        mq := coalesce((s->>'qty')::int, 0); gq := coalesce((s->>'get_qty')::int, 0);
        spids := array(select (jsonb_array_elements_text(coalesce(s->'product_ids', '[]'::jsonb)))::uuid);
        need := mq + gq;
        idxs := '{}';
        if mq < 1 or need < 1 or cardinality(spids) = 0 then okd := false;
        else
          for i2 in 1..nb loop
            if tmp[i2] > 0 and b_p[i2] = any(spids) then
              for k in 1..tmp[i2] loop idxs := idxs || i2; end loop;
            end if;
          end loop;
          if cardinality(idxs) < need then okd := false;
          else
            select coalesce(array_agg(x order by b_full[x], x), '{}') into idxs from unnest(idxs) x;
            got := 0; sm := 0; take := '{}';
            foreach i2 in array idxs loop
              exit when got >= need;
              take := take || i2; sm := sm + b_full[i2]; got := got + 1;
            end loop;
            if gq > 0 then
              save := 0; got := 0;
              foreach i2 in array idxs loop
                exit when got >= gq;
                save := save + b_full[i2]; got := got + 1;
              end loop;
            else
              save := sm - d.price_xcd;
            end if;
            if save <= 0 then okd := false; end if;
          end if;
        end if;
      else
        for s in select * from jsonb_array_elements(d.slots) loop
          sq := coalesce((s->>'qty')::int, 1);
          spids := array(select (jsonb_array_elements_text(coalesce(s->'product_ids', '[]'::jsonb)))::uuid);
          ssz := array(select (jsonb_array_elements_text(coalesce(s->'size_option_ids', '[]'::jsonb)))::uuid);
          for k in 1..sq loop
            cand := null; cval := -1;
            for i in 1..nb loop
              if tmp[i] > 0 and b_p[i] = any(spids) and (cardinality(ssz) = 0 or (b_sz[i] is not null and b_sz[i] = any(ssz))) then
                v := case when d.extras_included then b_full[i] else b_core[i] end;
                if v > cval then cand := i; cval := v; end if;
              end if;
            end loop;
            if cand is null then okd := false; exit; end if;
            tmp[cand] := tmp[cand] - 1; take := take || cand; save := save + cval;
          end loop;
          exit when not okd;
        end loop;
        if okd then save := save - d.price_xcd; end if;
      end if;
      if okd and save > best_save + 0.004 then
        best_save := save; best_id := d.id; best_take := take; best_name := d.name;
      end if;
    end loop;
    exit when best_id is null;
    foreach i in array best_take loop b_left[i] := b_left[i] - 1; end loop;
    total := total + best_save;
    if not (uses ? best_id::text) then ord := ord || best_id::text; names := names || jsonb_build_object(best_id::text, best_name); end if;
    uses := uses || jsonb_build_object(best_id::text, coalesce((uses->>(best_id::text))::int, 0) + 1);
    amt := amt || jsonb_build_object(best_id::text, coalesce((amt->>(best_id::text))::numeric, 0) + best_save);
  end loop;
  if total <= 0 then return zero; end if;
  select jsonb_agg(jsonb_build_object('deal_id', u.x, 'name', names->>u.x, 'times', (uses->>u.x)::int, 'amount', round((amt->>u.x)::numeric, 2)) order by u.n),
         string_agg((names->>u.x) || case when (uses->>u.x)::int > 1 then ' ×' || (uses->>u.x) else '' end, ' + ' order by u.n)
    into deals, lbl from unnest(ord) with ordinality as u(x, n);
  return jsonb_build_object('amount', round(total, 2), 'label', left(lbl, 120), 'deals', coalesce(deals, '[]'::jsonb));
end $$;
revoke all on function public._deal_discount(uuid, jsonb) from public, anon, authenticated;

create or replace function public._cart_lines_json(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._cart_prune(p_user);
  return coalesce((select jsonb_agg(jsonb_build_object('line_id', a.line_id, 'product_id', a.product_id, 'qty', a.qty, 'configured', a.config_key <> '',
      'selections', a.selections, 'note', a.line_note, 'ok', (r->>'ok')::boolean, 'problem', r->>'error',
      'unit_price_xcd', r->'unit_price_xcd', 'summary', r->'summary', 'name', p.name,
      'weight', r->'weight', 'weight_unit', r->'weight_unit', 'estimated', r->'estimated') order by a.created_at, a.line_id)
    from public.account_carts a join public.products p on p.id = a.product_id
    cross join lateral (select public._opt_price(a.product_id, case when a.config_key = '' then null else coalesce(a.selections, '[]'::jsonb) end, a.line_note, a.weight_amount) r) z
   where a.user_id = p_user), '[]'::jsonb);
end $$;
revoke all on function public._cart_lines_json(uuid) from public, anon, authenticated;

create or replace function public.price_foodstore_item(p_product uuid, p_weight numeric, p_note text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  return public._opt_price(p_product, null, p_note, p_weight);
end $$;
revoke all on function public.price_foodstore_item(uuid, numeric, text) from public;
grant execute on function public.price_foodstore_item(uuid, numeric, text) to anon, authenticated;

create or replace function public.cart_add_weight_line(p_product uuid, p_weight numeric, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); pr jsonb; key text; nt text; lid uuid;
begin
  if u is null then raise exception 'Please log in'; end if;
  pr := public._opt_price(p_product, null, p_note, p_weight);
  if not (pr->>'ok')::boolean then raise exception '%', pr->>'error'; end if;
  key := pr->>'key'; nt := pr->>'note';
  select line_id into lid from public.account_carts where user_id = u and product_id = p_product and config_key = key;
  if found then
    update public.account_carts set qty = 1, weight_amount = p_weight, updated_at = now() where line_id = lid;
  else
    if (select count(*) from public.account_carts where user_id = u) >= 50 then
      raise exception 'Your cart is full (50 lines). Check out or remove something first.'; end if;
    insert into public.account_carts(user_id, product_id, qty, config_key, selections, line_note, weight_amount, updated_at)
    values (u, p_product, 1, key, null, nt, p_weight, now()) returning line_id into lid;
  end if;
  return public._cart_lines_json(u);
end $$;
revoke all on function public.cart_add_weight_line(uuid, numeric, text) from public, anon;
grant execute on function public.cart_add_weight_line(uuid, numeric, text) to authenticated;
-- =====================================================================================================
-- 3. Pickup slots
-- =====================================================================================================
create or replace function public.vendor_pickup_rules_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare d int[]; opens time; closes time; mins int; cap int; ahead int; cut int; en boolean;
begin
  perform public._fs_editor(p_vendor);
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

create or replace function public.foodstore_slots(p_vendor uuid, p_from date default null, p_days int default 7) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r public.vendor_pickup_rules; start_d date; n int; d date; dow int; t time; st timestamptz; en timestamptz;
  out jsonb := '[]'::jsonb; used int; nowg timestamptz := now(); today date;
begin
  if not public._fs_shop(p_vendor) then return jsonb_build_object('enabled', false, 'slots', '[]'::jsonb); end if;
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

create or replace function public.orders_foodstore_slot() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.vendor_pickup_rules; plan jsonb := '{}'::jsonb; slot timestamptz; local_ts timestamp; d date; t time; dow int;
  used int; mins numeric;
begin
  if not public._fs_shop(new.vendor_id) then return new; end if;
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
-- =====================================================================================================
-- 4. Studio: setup, starter aisles, product settings, multi-buy, insights
-- =====================================================================================================
create or replace function public._fs_product_json(p public.products) returns jsonb
language sql stable set search_path = public, pg_temp as $$
  select jsonb_build_object('id', p.id, 'name', p.name, 'price_xcd', p.price_xcd, 'sell_mode', coalesce(p.sell_mode,'each'),
    'weight_unit', p.weight_unit, 'weight_step', p.weight_step, 'weight_min', p.weight_min, 'weight_max', p.weight_max,
    'max_weight_increase_pct', p.max_weight_increase_pct, 'best_by_date', p.best_by_date, 'is_local', coalesce(p.is_local,false),
    'stock_display', coalesce(p.stock_display,'hidden'), 'stock_qty', p.stock_qty, 'is_chilled', coalesce(p.is_chilled,false),
    'is_frozen', coalesce(p.is_frozen,false), 'pack_label', p.pack_label, 'max_per_order', p.max_per_order,
    'section_id', p.section_id, 'active', p.active, 'sold_out_until', p.sold_out_until);
$$;
revoke all on function public._fs_product_json(public.products) from public, anon, authenticated;

create or replace function public.vendor_foodstore_setup(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare fs boolean := public._fs_shop(p_vendor); can boolean;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not (public.vendor_perm(p_vendor, 'products_view') or public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then
    raise exception 'Only the shop team can open Food Store tools'; end if;
  can := public.vendor_perm(p_vendor, 'products_edit') or public.is_admin();
  return jsonb_build_object(
    'is_food_store', fs,
    'can_edit', can and fs,
    'can_pack', (public.vendor_perm(p_vendor, 'orders_update') or public.is_admin()) and fs,
    'max_weight_increase_pct', coalesce((select s.max_weight_increase_pct from public.vendor_template_settings s where s.vendor_id = p_vendor), 10),
    'pickup', (select to_jsonb(r) from public.vendor_pickup_rules r where r.vendor_id = p_vendor),
    'aisles', case when fs then coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'position', s.position) order by s.position, s.name)
                 from public.shop_sections s where s.vendor_id = p_vendor), '[]'::jsonb) end,
    'products', case when fs then coalesce((select jsonb_agg(public._fs_product_json(p) order by p.name) from public.products p where p.vendor_id = p_vendor), '[]'::jsonb) end,
    'multibuys', case when fs then coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'description', d.description,
                 'price_xcd', d.price_xcd, 'slots', d.slots, 'max_per_order', d.max_per_order, 'starts_at', d.starts_at, 'ends_at', d.ends_at,
                 'active', d.active, 'position', d.position) order by d.position, d.created_at)
                 from public.shop_deals d where d.vendor_id = p_vendor and d.kind = 'multibuy'), '[]'::jsonb) end
  );
end $$;
revoke all on function public.vendor_foodstore_setup(uuid) from public, anon;
grant execute on function public.vendor_foodstore_setup(uuid) to authenticated;

create or replace function public.vendor_foodstore_starter(p_vendor uuid, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare names text[] := array['Produce','Meat and Fish','Dairy','Bakery','Dry Goods','Drinks','Household'];
  nm text; n int := 0; pos int;
begin
  perform public._fs_editor(p_vendor);
  select coalesce(max(position), 0) into pos from public.shop_sections where vendor_id = p_vendor;
  foreach nm in array names loop
    if exists (select 1 from public.shop_sections where vendor_id = p_vendor and lower(name) = lower(nm)) then continue; end if;
    pos := pos + 1;
    insert into public.shop_sections(vendor_id, name, position) values (p_vendor, nm, pos);
    n := n + 1;
  end loop;
  if p ? 'max_weight_increase_pct' then
    begin
      insert into public.vendor_template_settings(vendor_id, max_weight_increase_pct, updated_at, updated_by)
      values (p_vendor, least(greatest(coalesce((p->>'max_weight_increase_pct')::numeric, 10), 0), 100), now(), auth.uid())
      on conflict (vendor_id) do update set max_weight_increase_pct = least(greatest(coalesce((p->>'max_weight_increase_pct')::numeric, vendor_template_settings.max_weight_increase_pct), 0), 100),
        updated_at = now(), updated_by = auth.uid();
    exception when others then raise exception 'The maximum weight increase is 0 to 100 percent'; end;
  end if;
  perform public._audit(p_vendor, 'foodstore_starter', null, jsonb_build_object('aisles_added', n));
  return jsonb_build_object('aisles_added', n, 'aisles', (select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'position', s.position) order by s.position, s.name)
    from public.shop_sections s where s.vendor_id = p_vendor));
end $$;
revoke all on function public.vendor_foodstore_starter(uuid, jsonb) from public, anon;
grant execute on function public.vendor_foodstore_starter(uuid, jsonb) to authenticated;

create or replace function public.vendor_foodstore_settings_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare pct numeric;
begin
  perform public._fs_editor(p_vendor);
  begin pct := coalesce(nullif(p->>'max_weight_increase_pct','')::numeric, 10); exception when others then raise exception 'The maximum weight increase is 0 to 100 percent'; end;
  if pct < 0 or pct > 100 or pct <> round(pct, 2) then raise exception 'The maximum weight increase is 0 to 100 percent'; end if;
  insert into public.vendor_template_settings(vendor_id, max_weight_increase_pct, updated_at, updated_by)
  values (p_vendor, pct, now(), auth.uid())
  on conflict (vendor_id) do update set max_weight_increase_pct = excluded.max_weight_increase_pct, updated_at = now(), updated_by = auth.uid();
  return public.vendor_foodstore_setup(p_vendor);
end $$;
revoke all on function public.vendor_foodstore_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_foodstore_settings_save(uuid, jsonb) to authenticated;

create or replace function public.vendor_foodstore_product_save(p_vendor uuid, p_product uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare pr public.products; mode text; unit text; step numeric; wmin numeric; wmax numeric; inc numeric; best date;
  disp text; pack text; mx numeric; loc boolean; ch boolean; fr boolean;
begin
  perform public._fs_editor(p_vendor);
  select * into pr from public.products where id = p_product and vendor_id = p_vendor;
  if not found then raise exception 'That item belongs to another shop'; end if;
  p := coalesce(p, '{}'::jsonb);
  begin
    mode := coalesce(nullif(p->>'sell_mode',''), pr.sell_mode, 'each');
    unit := nullif(p->>'weight_unit','');
    step := nullif(p->>'weight_step','')::numeric;
    wmin := nullif(p->>'weight_min','')::numeric;
    wmax := nullif(p->>'weight_max','')::numeric;
    inc := nullif(p->>'max_weight_increase_pct','')::numeric;
    best := nullif(p->>'best_by_date','')::date;  -- blank or omitted stays empty (optional)
    disp := coalesce(nullif(p->>'stock_display',''), pr.stock_display, 'hidden');
    pack := nullif(btrim(coalesce(p->>'pack_label','')), '');
    mx := nullif(p->>'max_per_order','')::numeric;
    loc := coalesce((p->>'is_local')::boolean, pr.is_local, false);
    ch := coalesce((p->>'is_chilled')::boolean, pr.is_chilled, false);
    fr := coalesce((p->>'is_frozen')::boolean, pr.is_frozen, false);
  exception when others then raise exception 'Check the product settings'; end;
  if mode not in ('each','weight') then raise exception 'Sell by the item or by weight'; end if;
  if mode = 'weight' then
    unit := coalesce(unit, pr.weight_unit, 'lb');
    if unit not in ('lb','kg') then raise exception 'Weight is in lb or kg'; end if;
  else
    unit := null; step := null; wmin := null; wmax := null; inc := null;
  end if;
  if disp not in ('hidden','exact','level') then raise exception 'Stock on the shop page can be hidden, the exact amount, or a level (In stock / Low / Sold out)'; end if;
  if ch and fr then raise exception 'An item cannot be both chilled and frozen'; end if;
  if pack is not null and char_length(pack) > 40 then raise exception 'The pack label can be up to 40 characters'; end if;
  update public.products set sell_mode = mode, weight_unit = unit, weight_step = step, weight_min = wmin, weight_max = wmax,
    max_weight_increase_pct = inc, best_by_date = best, is_local = loc, stock_display = disp, is_chilled = ch, is_frozen = fr,
    pack_label = pack, max_per_order = mx
   where id = p_product and vendor_id = p_vendor;
  select * into pr from public.products where id = p_product;
  return public._fs_product_json(pr);
end $$;
revoke all on function public.vendor_foodstore_product_save(uuid, uuid, jsonb) from public, anon;
grant execute on function public.vendor_foodstore_product_save(uuid, uuid, jsonb) to authenticated;
create or replace function public.vendor_multibuy_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare did uuid; nm text; des text; price numeric; mq int; gq int; pids uuid[]; mx int; st timestamptz; en timestamptz; act boolean; pos int; slots jsonb;
begin
  perform public._fs_editor(p_vendor);
  p := coalesce(p, '{}'::jsonb);
  begin did := nullif(p->>'id','')::uuid; exception when others then raise exception 'Check the deal'; end;
  nm := nullif(btrim(coalesce(p->>'name','')), '');
  if nm is null or char_length(nm) > 60 then raise exception 'Give the deal a name (up to 60 characters)'; end if;
  des := nullif(btrim(coalesce(p->>'description','')), '');
  if des is not null and char_length(des) > 200 then raise exception 'The description can be up to 200 characters'; end if;
  begin
    mq := coalesce(nullif(p->>'qty','')::int, 0);
    gq := coalesce(nullif(p->>'get_qty','')::int, 0);
    price := coalesce(nullif(p->>'price_xcd','')::numeric, 0);
    mx := coalesce(nullif(p->>'max_per_order','')::int, 5);
    st := nullif(p->>'starts_at','')::timestamptz;
    en := nullif(p->>'ends_at','')::timestamptz;
    act := coalesce((p->>'active')::boolean, true);
    pos := coalesce(nullif(p->>'position','')::int, 0);
  exception when others then raise exception 'Check the deal'; end;
  if mq < 1 or mq > 20 then raise exception 'Buy quantity is 1 to 20'; end if;
  if gq < 0 or gq > 20 then raise exception 'Free quantity is 0 to 20'; end if;
  if gq = 0 and (price <= 0 or price > 10000 or price <> round(price, 2)) then
    raise exception 'Enter the pack price (EC$0.01 to EC$10,000)'; end if;
  if gq > 0 then price := 0; end if;
  if mx < 1 or mx > 20 then raise exception 'A deal can apply 1 to 20 times per order'; end if;
  if st is not null and en is not null and en <= st then raise exception 'The end date must be after the start date'; end if;
  if jsonb_typeof(p->'product_ids') = 'array' then
    select coalesce(array_agg(distinct (x #>> '{}')::uuid), '{}') into pids from jsonb_array_elements(p->'product_ids') x;
  else pids := '{}'; end if;
  if pids is null or cardinality(pids) = 0 then raise exception 'Choose at least one item for the deal'; end if;
  if cardinality(pids) > 40 then raise exception 'Up to 40 items in one multi-buy'; end if;
  if exists (select 1 from unnest(pids) x(id) left join public.products pr on pr.id = x.id and pr.vendor_id = p_vendor
              where pr.id is null) then raise exception 'That item belongs to another shop'; end if;
  if exists (select 1 from public.products pr where pr.id = any(pids) and coalesce(pr.sell_mode,'each') = 'weight') then
    raise exception 'Multi-buy deals are for items sold by the unit, not by weight'; end if;
  slots := jsonb_build_array(jsonb_build_object('qty', mq, 'get_qty', gq, 'product_ids', to_jsonb(pids)));
  if did is null then
    if (select count(*) from public.shop_deals where vendor_id = p_vendor and active) >= 30 and act then
      raise exception 'Up to 30 deals can be on at once. Switch one off first.'; end if;
    insert into public.shop_deals(vendor_id, name, description, kind, price_xcd, slots, max_per_order, starts_at, ends_at, active, position, updated_by)
    values (p_vendor, nm, des, 'multibuy', price, slots, mx, st, en, act, pos, auth.uid()) returning id into did;
  else
    if not exists (select 1 from public.shop_deals where id = did and vendor_id = p_vendor and kind = 'multibuy') then
      raise exception 'That deal belongs to another shop'; end if;
    update public.shop_deals set name = nm, description = des, price_xcd = price, slots = slots, max_per_order = mx,
      starts_at = st, ends_at = en, active = act, position = pos, updated_at = now(), updated_by = auth.uid()
     where id = did and vendor_id = p_vendor;
  end if;
  perform public._audit(p_vendor, 'multibuy_save', null, jsonb_build_object('deal_id', did));
  return (select jsonb_build_object('id', d.id, 'name', d.name, 'description', d.description, 'price_xcd', d.price_xcd, 'slots', d.slots,
            'max_per_order', d.max_per_order, 'starts_at', d.starts_at, 'ends_at', d.ends_at, 'active', d.active, 'position', d.position)
          from public.shop_deals d where d.id = did);
end $$;
revoke all on function public.vendor_multibuy_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_multibuy_save(uuid, jsonb) to authenticated;

create or replace function public.vendor_foodstore_insights(p_vendor uuid, p_days int default 30) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare d int := least(greatest(coalesce(p_days, 30), 1), 90); since timestamptz;
begin
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then raise exception 'Only the shop team can see insights'; end if;
  if not public._fs_shop(p_vendor) then return jsonb_build_object('is_food_store', false); end if;
  since := now() - (d || ' days')::interval;
  return jsonb_build_object('is_food_store', true, 'days', d,
    'orders', (select count(*) from public.orders o where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'),
    'weight_lines', (select count(*) from public.order_items i join public.orders o on o.id = i.order_id
                      where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled' and i.ordered_weight is not null),
    'packed_out', (select count(*) from public.order_items i join public.orders o on o.id = i.order_id
                    where o.vendor_id = p_vendor and o.created_at >= since and i.packing_status = 'out'),
    'packing_due_xcd', (select coalesce(sum(o.packing_due_xcd),0) from public.orders o where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'),
    'top_products', coalesce((select jsonb_agg(jsonb_build_object('product_id', q.product_id, 'name', q.product_name, 'qty', q.qty, 'total_xcd', q.total) order by q.qty desc)
       from (select i.product_id, i.product_name, sum(i.quantity)::int as qty, round(sum(i.line_total_xcd),2) as total
               from public.order_items i join public.orders o on o.id = i.order_id
              where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'
              group by i.product_id, i.product_name order by sum(i.quantity) desc, i.product_name limit 8) q), '[]'::jsonb));
end $$;
revoke all on function public.vendor_foodstore_insights(uuid, int) from public, anon;
grant execute on function public.vendor_foodstore_insights(uuid, int) to authenticated;

-- =====================================================================================================
-- 5. Public shop page extras, saved lists, buy again
-- =====================================================================================================
create or replace function public.foodstore_page(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare fs boolean := public._fs_shop(p_vendor);
begin
  if not fs then return jsonb_build_object('is_food_store', false); end if;
  return jsonb_build_object('is_food_store', true,
    'max_weight_increase_pct', coalesce((select s.max_weight_increase_pct from public.vendor_template_settings s where s.vendor_id = p_vendor), 10),
    'pickup', (select jsonb_build_object('enabled', r.enabled, 'days', to_jsonb(r.days), 'opens', r.opens, 'closes', r.closes,
                'slot_minutes', r.slot_minutes, 'capacity', r.capacity, 'book_ahead_days', r.book_ahead_days, 'cutoff_minutes', r.cutoff_minutes)
               from public.vendor_pickup_rules r where r.vendor_id = p_vendor),
    'products', coalesce((select jsonb_object_agg(p.id, public._fs_product_json(p) - 'stock_qty'
        || jsonb_build_object('stock_qty', case when coalesce(p.stock_display,'hidden') = 'exact' then p.stock_qty end,
                              'stock_level', case when coalesce(p.stock_display,'hidden') = 'level' then
                                case when coalesce(p.sold_out_until, now()) > now() or coalesce(p.stock_qty, 1) <= 0 then 'sold_out'
                                     when p.stock_qty is not null and p.stock_qty <= 3 then 'low' else 'in_stock' end end))
         from public.products p where p.vendor_id = p_vendor and p.active), '{}'::jsonb));
end $$;
revoke all on function public.foodstore_page(uuid) from public;
grant execute on function public.foodstore_page(uuid) to anon, authenticated;

create or replace function public.foodstore_buy_again(p_vendor uuid, p_limit int default 12) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); n int := least(greatest(coalesce(p_limit, 12), 1), 24);
begin
  if u is null then return '[]'::jsonb; end if;
  if not public._fs_shop(p_vendor) then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('product_id', q.product_id, 'name', q.product_name, 'last_ordered_at', q.last_at,
              'weight', q.weight, 'qty', q.qty) order by q.last_at desc)
     from (select distinct on (i.product_id) i.product_id, i.product_name, o.created_at as last_at, i.ordered_weight as weight, i.quantity as qty
             from public.order_items i join public.orders o on o.id = i.order_id
            where o.vendor_id = p_vendor and o.consumer_id = u and o.status <> 'cancelled' and i.packing_status is distinct from 'out'
            order by i.product_id, o.created_at desc) q
    limit n), '[]'::jsonb);
end $$;
revoke all on function public.foodstore_buy_again(uuid, int) from public, anon;
grant execute on function public.foodstore_buy_again(uuid, int) to authenticated;
create or replace function public.my_shopping_lists() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please log in'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'updated_at', l.updated_at,
      'items', coalesce((select jsonb_agg(jsonb_build_object('product_id', i.product_id, 'name', p.name, 'qty', i.qty, 'weight', i.weight,
                          'vendor_id', p.vendor_id) order by i.position, p.name)
                         from public.customer_list_items i join public.products p on p.id = i.product_id where i.list_id = l.id), '[]'::jsonb))
      order by l.updated_at desc)
    from public.customer_lists l where l.user_id = u), '[]'::jsonb);
end $$;
revoke all on function public.my_shopping_lists() from public, anon;
grant execute on function public.my_shopping_lists() to authenticated;

create or replace function public.shopping_list_save(p_id uuid, p_name text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); lid uuid; nm text; e jsonb; pid uuid; q int; wt numeric; n int := 0;
begin
  if u is null then raise exception 'Please log in'; end if;
  nm := nullif(btrim(coalesce(p_name,'')), '');
  if nm is null or char_length(nm) > 60 then raise exception 'Give the list a name (up to 60 characters)'; end if;
  if p_id is not null then
    select id into lid from public.customer_lists where id = p_id and user_id = u;
    if not found then raise exception 'List not found'; end if;
    if exists (select 1 from public.customer_lists where user_id = u and lower(name) = lower(nm) and id <> lid) then
      raise exception 'You already have a list called %', nm; end if;
    update public.customer_lists set name = nm, updated_at = now() where id = lid;
    delete from public.customer_list_items where list_id = lid;
  else
    if (select count(*) from public.customer_lists where user_id = u) >= 20 then raise exception 'You can keep up to 20 lists'; end if;
    if exists (select 1 from public.customer_lists where user_id = u and lower(name) = lower(nm)) then
      raise exception 'You already have a list called %', nm; end if;
    insert into public.customer_lists(user_id, name) values (u, nm) returning id into lid;
  end if;
  if p_items is not null and jsonb_typeof(p_items) = 'array' then
    for e in select * from jsonb_array_elements(p_items) loop
      n := n + 1; if n > 80 then raise exception 'Up to 80 items on a list'; end if;
      begin pid := (e->>'product_id')::uuid; q := coalesce(nullif(e->>'qty','')::int, 1); wt := nullif(e->>'weight','')::numeric;
      exception when others then raise exception 'Check the list items'; end;
      if pid is null or not exists (select 1 from public.products where id = pid) then continue; end if;
      insert into public.customer_list_items(list_id, product_id, qty, weight, position)
      values (lid, pid, least(greatest(q,1),99), wt, n)
      on conflict (list_id, product_id) do update set qty = excluded.qty, weight = excluded.weight, position = excluded.position;
    end loop;
  end if;
  return public.my_shopping_lists();
end $$;
revoke all on function public.shopping_list_save(uuid, text, jsonb) from public, anon;
grant execute on function public.shopping_list_save(uuid, text, jsonb) to authenticated;

create or replace function public.shopping_list_delete(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please log in'; end if;
  delete from public.customer_lists where id = p_id and user_id = u;
  if not found then raise exception 'List not found'; end if;
  return public.my_shopping_lists();
end $$;
revoke all on function public.shopping_list_delete(uuid) from public, anon;
grant execute on function public.shopping_list_delete(uuid) to authenticated;

create or replace function public.shopping_list_to_cart(p_id uuid, p_vendor uuid default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); it record; skipped int := 0;
begin
  if u is null then raise exception 'Please log in'; end if;
  if not exists (select 1 from public.customer_lists where id = p_id and user_id = u) then raise exception 'List not found'; end if;
  for it in
    select i.*, p.vendor_id, coalesce(p.sell_mode,'each') as sell_mode, p.active
      from public.customer_list_items i join public.products p on p.id = i.product_id
     where i.list_id = p_id and (p_vendor is null or p.vendor_id = p_vendor)
     order by i.position
  loop
    if not it.active then skipped := skipped + 1; continue; end if;
    begin
      if it.sell_mode = 'weight' then
        perform public.cart_add_weight_line(it.product_id, it.weight, null);
      else
        perform public._cart_put_line(u, it.product_id, it.qty, null, null, true, false);
      end if;
    exception when others then skipped := skipped + 1; end;
  end loop;
  return jsonb_build_object('lines', public._cart_lines_json(u), 'skipped', skipped);
end $$;
revoke all on function public.shopping_list_to_cart(uuid, uuid) from public, anon;
grant execute on function public.shopping_list_to_cart(uuid, uuid) to authenticated;
-- =====================================================================================================
-- 6. Packing board (no substitutes: out of stock is removed and the customer is notified in-app)
-- =====================================================================================================
create or replace function public._fs_refund_card(p_order uuid, p_amount_xcd numeric, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orders; cp public.card_payments; amt bigint; r jsonb; full_ref boolean; earn int; rev int; target int; bal int;
begin
  if p_amount_xcd is null or p_amount_xcd <= 0 then return jsonb_build_object('refunded', false); end if;
  select * into o from public.orders where id = p_order for update;
  if not found then return jsonb_build_object('refunded', false); end if;
  select * into cp from public.card_payments where order_id = o.id and status in ('paid','partially_refunded') for update;
  if not found then return jsonb_build_object('refunded', false); end if;
  if cp.provider = 'mock' and (public._flags()).payments_mode <> 'mock' then
    raise exception 'Test card payments can only be refunded while the mock gateway is on'; end if;
  amt := round(p_amount_xcd * 100)::bigint;
  if amt > cp.amount_cents - cp.refunded_cents then amt := cp.amount_cents - cp.refunded_cents; end if;
  if amt <= 0 then return jsonb_build_object('refunded', false); end if;
  r := public._pay_provider(cp.provider, 'refund', null, amt, cp.exp_month, cp.exp_year, cp.provider_ref);
  full_ref := cp.refunded_cents + amt = cp.amount_cents;
  update public.card_payments set refunded_cents = refunded_cents + amt, refunded_at = now(),
    status = case when full_ref then 'refunded' else 'partially_refunded' end where id = cp.id;
  insert into public.card_payment_events(payment_id, kind, amount_cents, status_after, provider_ref, payload, is_test, created_by)
    values (cp.id, 'refund', amt, case when full_ref then 'refunded' else 'partially_refunded' end, r->>'provider_ref',
            jsonb_build_object('reason', left(coalesce(p_reason, ''), 200), 'source', 'packing'), cp.is_test, auth.uid());
  perform set_config('cc.pay_internal', '1', true);
  update public.orders set card_refunded_xcd = (cp.refunded_cents + amt) / 100.0,
    payment_status = case when full_ref then 'refunded' else payment_status end where id = o.id;
  perform set_config('cc.pay_internal', '', true);
  if not full_ref then
    select delta into earn from public.cc_points_ledger where order_id = o.id and kind = 'earn';
    if earn is not null then
      target := floor(earn::numeric * (cp.refunded_cents + amt) / cp.amount_cents)::int;
      rev := -coalesce((select sum(delta) from public.cc_points_ledger where order_id = o.id and kind = 'reverse'), 0);
      bal := greatest(public._points_bal(o.consumer_id), 0);
      if target - rev > 0 and bal > 0 then
        insert into public.cc_points_ledger(user_id, delta, kind, order_id, note)
          values (o.consumer_id, -least(target - rev, bal), 'reverse', o.id, 'Order ' || o.order_number || ' packed lighter');
      end if;
    end if;
  end if;
  perform public._audit(o.vendor_id, 'card_refund', o.id, jsonb_build_object('cents', amt, 'full', full_ref, 'source', 'packing'));
  return jsonb_build_object('refunded', true, 'refunded_cents', amt, 'full', full_ref);
end $$;
revoke all on function public._fs_refund_card(uuid, numeric, text) from public, anon, authenticated;

create or replace function public.vendor_packing_board(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then raise exception 'Only the shop team can open the packing board'; end if;
  if not public._fs_shop(p_vendor) then return jsonb_build_object('is_food_store', false, 'orders', '[]'::jsonb); end if;
  return jsonb_build_object('is_food_store', true, 'can_pack', public.vendor_perm(p_vendor, 'orders_update') or public.is_admin(),
    'orders', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'order_number', o.order_number, 'status', o.status,
        'fulfilment', o.fulfilment, 'payment_method', o.payment_method, 'payment_status', o.payment_status,
        'pickup_slot_start', o.pickup_slot_start, 'subtotal_xcd', o.subtotal_xcd, 'total_xcd', o.total_xcd,
        'packing_due_xcd', o.packing_due_xcd, 'contact_name', o.contact_name, 'contact_phone', o.contact_phone,
        'created_at', o.created_at,
        'items', (select jsonb_agg(jsonb_build_object('id', i.id, 'product_id', i.product_id, 'name', i.product_name,
                    'qty', i.quantity, 'unit_price_xcd', i.unit_price_xcd, 'line_total_xcd', i.line_total_xcd,
                    'ordered_weight', i.ordered_weight, 'packed_weight', i.packed_weight, 'packing_status', i.packing_status,
                    'packing_note', i.packing_note, 'options_summary', i.options_summary,
                    'max_increase_pct', public._fs_inc_pct(p_vendor, i.product_id),
                    'price_per_unit', (select pr.price_xcd from public.products pr where pr.id = i.product_id),
                    'weight_unit', (select pr.weight_unit from public.products pr where pr.id = i.product_id)) order by i.id)
                  from public.order_items i where i.order_id = o.id))
        order by o.pickup_slot_start nulls last, o.created_at)
      from public.orders o where o.vendor_id = p_vendor and o.status in ('placed','confirmed') ), '[]'::jsonb));
end $$;
revoke all on function public.vendor_packing_board(uuid) from public, anon;
grant execute on function public.vendor_packing_board(uuid) to authenticated;

create or replace function public.vendor_packing_update(p_vendor uuid, p_order uuid, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orders; e jsonb; iid uuid; st text; wt numeric; note text; it public.order_items; pr public.products;
  new_unit numeric; cap_unit numeric; new_line numeric; new_sub numeric; money jsonb; delta numeric;
  has_card boolean; outs text[] := '{}'; changes int := 0; pct numeric;
begin
  if not (public.vendor_perm(p_vendor, 'orders_update') or public.is_admin()) then
    raise exception 'Only the shop team can pack an order'; end if;
  if not public._fs_shop(p_vendor) then raise exception 'Packing is part of the Food Store template'; end if;
  select * into o from public.orders where id = p_order and vendor_id = p_vendor for update;
  if not found then raise exception 'Order not found'; end if;
  if o.status not in ('placed','confirmed') then raise exception 'Only open orders can be packed'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Choose what you packed'; end if;
  for e in select * from jsonb_array_elements(p_items) loop
    begin iid := (e->>'id')::uuid; st := e->>'status'; wt := nullif(e->>'packed_weight','')::numeric; note := nullif(btrim(coalesce(e->>'note','')), '');
    exception when others then raise exception 'Check the packed amounts'; end;
    if st not in ('packed','out') then raise exception 'Each line is packed or out of stock'; end if;
    if note is not null and char_length(note) > 200 then raise exception 'The packing note can be up to 200 characters'; end if;
    select * into it from public.order_items where id = iid and order_id = o.id;
    if not found then raise exception 'That line is not on this order'; end if;
    select * into pr from public.products where id = it.product_id;
    if st = 'out' then
      update public.order_items set packing_status = 'out', packed_weight = null, packing_note = note,
        unit_price_xcd = 0, line_total_xcd = 0 where id = it.id;
      outs := outs || it.product_name;
    else
      if it.ordered_weight is not null then
        if wt is null or wt <= 0 then raise exception 'Enter the packed weight for %', it.product_name; end if;
        if wt > 1000 then raise exception 'Packed weight is too high'; end if;
        pct := public._fs_inc_pct(p_vendor, it.product_id);
        new_unit := round(coalesce(pr.price_xcd, it.base_price_xcd) * wt, 2);
        -- packed price cannot go above the estimated line * (1 + the shop's max increase)
        cap_unit := round(it.unit_price_xcd * (1 + coalesce(pct, 10) / 100.0), 2);
        if new_unit > cap_unit then new_unit := cap_unit; end if;
        new_line := new_unit;
      else
        new_unit := it.unit_price_xcd; new_line := it.line_total_xcd; wt := null;
      end if;
      update public.order_items set packing_status = 'packed', packed_weight = wt, packing_note = note,
        unit_price_xcd = new_unit, line_total_xcd = new_line where id = it.id;
    end if;
    insert into public.order_packing_events(order_id, item_id, packed_weight, status, note, created_by)
    values (o.id, it.id, wt, st, note, auth.uid());
    changes := changes + 1;
  end loop;
  select coalesce(sum(line_total_xcd),0) into new_sub from public.order_items where order_id = o.id;
  money := public._order_money(o.vendor_id, new_sub, o.discount_xcd, o.fulfilment, o.delivery_area);
  delta := (money->>'total_xcd')::numeric - o.total_xcd;
  has_card := exists (select 1 from public.card_payments cp where cp.order_id = o.id and cp.status in ('paid','partially_refunded'));
  perform set_config('cc.pay_internal', '1', true);
  if has_card and delta < 0 then
    perform public._fs_refund_card(o.id, -delta, 'Packed lighter or an item was out of stock');
    update public.orders set subtotal_xcd = new_sub, delivery_fee_xcd = (money->>'delivery_fee_xcd')::numeric,
      tax_xcd = (money->>'tax_xcd')::numeric, total_xcd = (money->>'total_xcd')::numeric, packing_due_xcd = 0
     where id = o.id;
  elsif has_card and delta > 0 then
    update public.orders set subtotal_xcd = new_sub, delivery_fee_xcd = (money->>'delivery_fee_xcd')::numeric,
      tax_xcd = (money->>'tax_xcd')::numeric, total_xcd = (money->>'total_xcd')::numeric,
      packing_due_xcd = round(o.packing_due_xcd + delta, 2)
     where id = o.id;
  else
    update public.orders set subtotal_xcd = new_sub, delivery_fee_xcd = (money->>'delivery_fee_xcd')::numeric,
      tax_xcd = (money->>'tax_xcd')::numeric, total_xcd = (money->>'total_xcd')::numeric, packing_due_xcd = 0
     where id = o.id;
  end if;
  perform set_config('cc.pay_internal', '', true);
  if cardinality(outs) > 0 then
    perform public._rt_add(o.consumer_id, 'packing_out', 'Something in your order was out of stock',
      left(o.order_number || ': ' || array_to_string(outs, ', ') || '. The shop will contact you. There are no substitutes.', 300),
      'dashboard-consumer.html#orders', 'order', o.id, o.vendor_id, false);
  elsif changes > 0 then
    perform public._rt_add(o.consumer_id, 'packing_update', 'Your order has been packed',
      left('Order ' || o.order_number || ' is packed. The total is now EC$' || trim(to_char((select total_xcd from public.orders where id = o.id), 'FM999990.00')) || '.', 300),
      'dashboard-consumer.html#orders', 'order', o.id, o.vendor_id, false);
  end if;
  perform public._audit(p_vendor, 'packing_update', o.id, jsonb_build_object('changes', changes, 'outs', to_jsonb(outs)));
  return public.vendor_packing_board(p_vendor);
end $$;
revoke all on function public.vendor_packing_update(uuid, uuid, jsonb) from public, anon;
grant execute on function public.vendor_packing_update(uuid, uuid, jsonb) to authenticated;

-- Guest cart login merge: keep by-weight amounts when lines are written to the account cart.
create or replace function public.cart_replace_lines(p_lines jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); e jsonb; pid uuid; q int; wt numeric; n int := 0;
begin
  if u is null then raise exception 'Please log in'; end if;
  delete from public.account_carts where user_id = u and config_key <> '';
  if p_lines is not null and jsonb_typeof(p_lines) = 'array' then
    for e in select * from jsonb_array_elements(p_lines) loop
      n := n + 1; if n > 60 then exit; end if;
      begin pid := (e->>'product_id')::uuid; q := coalesce(e->>'qty', e->>'quantity')::int; wt := nullif(e->>'weight','')::numeric;
      exception when others then continue; end;
      if pid is null or q is null or q < 1 then continue; end if;
      if wt is not null then
        begin perform public.cart_add_weight_line(pid, wt, e->>'note'); exception when others then null; end;
      else
        perform public._cart_put_line(u, pid, q, case when jsonb_typeof(e->'selections') = 'array' then e->'selections' end, e->>'note', true, false);
      end if;
    end loop;
  end if;
  return public._cart_lines_json(u);
end $$;
revoke all on function public.cart_replace_lines(jsonb) from public, anon;
grant execute on function public.cart_replace_lines(jsonb) to authenticated;

-- =====================================================================================================
-- Combo Deals and specials (vendor_promos / shop_promos) stay combo-only. Multi-buy deals are listed in
-- Food Store tools (vendor_foodstore_setup) and applied at checkout by _deal_discount. Re-run this file
-- if storefront_pizzeria.sql is applied again.
-- =====================================================================================================
create or replace function public.vendor_promos(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'products_view') then raise exception 'Only the shop team can see deals'; end if;
  return jsonb_build_object('template_live', public._template_live(p_vendor), 'can_edit', public.vendor_perm(p_vendor, 'products_edit'),
    'deals', coalesce((select jsonb_agg(public._deal_json(x.id, true) order by x.active desc, x.position, x.created_at)
                         from public.shop_deals x where x.vendor_id = p_vendor and coalesce(x.kind, 'combo') = 'combo'), '[]'::jsonb),
    'specials', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'product_id', s.product_id, 'deal_id', s.deal_id, 'label', s.label,
                            'starts_at', s.starts_at, 'ends_at', s.ends_at, 'position', s.position, 'name', coalesce(p.name, d.name)) order by s.position, s.created_at)
                            from public.shop_specials s left join public.products p on p.id = s.product_id left join public.shop_deals d on d.id = s.deal_id
                           where s.vendor_id = p_vendor), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price_xcd', p.price_xcd, 'active', p.active,
                            'has_options', p.has_options, 'preset_mode', p.preset_mode, 'section_id', p.section_id,
                            'sold_out', coalesce(p.sold_out_until > now(), false), 'sold_out_until', p.sold_out_until) order by p.name)
                            from public.products p where p.vendor_id = p_vendor), '[]'::jsonb),
    'sizes', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'name', it.name, 'group', og.name) order by og.position, it.position, it.name)
                         from public.option_items it join public.option_groups og on og.id = it.group_id
                        where og.vendor_id = p_vendor and og.is_size and og.active and it.active), '[]'::jsonb));
end $$;
revoke all on function public.vendor_promos(uuid) from public, anon;
grant execute on function public.vendor_promos(uuid) to authenticated;

create or replace function public.shop_promos(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare live text := public._template_live(p_vendor);
begin
  return jsonb_build_object('live', live is not null,
    'deals', case when live is null then '[]'::jsonb else coalesce((select jsonb_agg(public._deal_json(x.id, false) order by x.position, x.created_at)
       from public.shop_deals x where x.vendor_id = p_vendor and x.active and coalesce(x.kind, 'combo') = 'combo'
        and (x.starts_at is null or x.starts_at <= now()) and (x.ends_at is null or x.ends_at > now())), '[]'::jsonb) end,
    'specials', case when live is null then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'label', s.label,
         'kind', case when s.deal_id is not null then 'deal' else 'item' end, 'product_id', s.product_id, 'deal_id', s.deal_id,
         'name', coalesce(p.name, d.name), 'description', coalesce(nullif(p.description, ''), d.description), 'price_xcd', coalesce(p.price_xcd, d.price_xcd),
         'image_url', p.image_url, 'ends_at', s.ends_at, 'sold_out', coalesce(p.sold_out_until > now(), false)) order by s.position, s.created_at)
       from public.shop_specials s
       left join public.products p on p.id = s.product_id and p.active
       left join public.shop_deals d on d.id = s.deal_id and d.active and (d.starts_at is null or d.starts_at <= now()) and (d.ends_at is null or d.ends_at > now())
      where s.vendor_id = p_vendor and (s.starts_at is null or s.starts_at <= now()) and (s.ends_at is null or s.ends_at > now())
        and (p.id is not null or d.id is not null)), '[]'::jsonb) end,
    'sold_out', coalesce((select jsonb_agg(p.id) from public.products p where p.vendor_id = p_vendor and p.active and p.sold_out_until > now()), '[]'::jsonb));
end $$;
revoke all on function public.shop_promos(uuid) from public;
grant execute on function public.shop_promos(uuid) to anon, authenticated;

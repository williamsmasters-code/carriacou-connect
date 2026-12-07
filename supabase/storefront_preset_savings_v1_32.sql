-- Carriacou Connect v1.32 : optional custom price on preset pizzas + "You saved" on cart, checkout, order and receipt.
-- Safe to re-run (idempotent). RUN LAST, after order_board_v1_32.sql (or after security_l4_v1_31.sql if the board file is not applied).
-- Replaces _opt_price with the automotive signature (p_product, p_sel, p_note, p_weight, p_length) so this file stays the live
-- definition. Does not change charged prices when preset_price_xcd is unset (existing presets keep the current computation).
--
-- Preset custom price
--   products.preset_price_xcd (optional). When set on an editable or locked preset, the charged unit is
--     preset_price_xcd + listed extras for options added beyond the preset defaults
--     + max(0, current size price − default size price).
--   Removing a default topping does not reduce the preset price. Unset = current build-your-own computation.
--
-- "You saved"
--   orders.regular_subtotal_xcd / orders.savings_xcd are computed on the server at place_order (via order_items
--   triggers) and are not client-trusted. Hide the line when savings is 0. Merchandise only: tax and delivery
--   are not included unless a delivery discount exists (none found).
--
-- Discount sources included in savings:
--   1. Preset custom price versus the build-your-own price of the same choices
--   2. Campaign / promo codes (orders.discount_source = 'code')
--   3. Combo deals (orders.discount_source = 'deal'; never stacked with a code)
--   4. Building Supplies quantity price breaks (_bld_apply_breaks)
--   5. Building Supplies trade-account prices (trade vs catalogue base)
-- Sources looked for and not found:
--   - compare-at / sale / was-price product fields
--   - plan or subscription item discounts (plans only limit features and product caps)
--   - delivery-fee discounts
--   - Specials and shop promos are merchandising (featured items or a code at checkout), not automatic markdowns
--   - Gift cards and wallets are payment, not discounts
-- Applied sitewide (all templates): promo codes, deals, price breaks and trade prices exist outside food shops.

-- =====================================================================================================
-- 1. Columns
-- =====================================================================================================
alter table public.products add column if not exists preset_price_xcd numeric(10,2);
alter table public.products drop constraint if exists products_preset_price_ck;
alter table public.products add constraint products_preset_price_ck
  check (preset_price_xcd is null or (preset_price_xcd >= 0 and preset_price_xcd <= 100000));
comment on column public.products.preset_price_xcd is
  'Optional custom selling price for a preset pizza (or other preset). Null = charge the usual build-your-own computation.';
grant select (preset_price_xcd) on public.products to anon, authenticated;

alter table public.order_items add column if not exists regular_unit_price_xcd numeric(10,2);
comment on column public.order_items.regular_unit_price_xcd is
  'Unit price without discounts (build-your-own or catalogue). Null on old rows is treated as unit_price_xcd.';

alter table public.orders add column if not exists regular_subtotal_xcd numeric(10,2);
alter table public.orders add column if not exists savings_xcd numeric(10,2);
comment on column public.orders.regular_subtotal_xcd is
  'Merchandise total without discounts, stored at place_order. Does not include tax or delivery.';
comment on column public.orders.savings_xcd is
  'regular_subtotal_xcd minus the charged merchandise (subtotal minus order-level discount). Hidden in the UI when 0.';

-- =====================================================================================================
-- 2. Savings helper and preset-price adjustment on a priced line
-- =====================================================================================================
create or replace function public._savings_of(p_regular numeric, p_subtotal numeric, p_discount numeric)
returns numeric
language sql immutable as $$
  select round(greatest(0, coalesce(p_regular, 0) - (coalesce(p_subtotal, 0) - coalesce(p_discount, 0))), 2);
$$;
revoke all on function public._savings_of(numeric, numeric, numeric) from public, anon, authenticated;

-- Adjust a successful _opt_price result: apply optional preset_price_xcd, keep the build-your-own figure as
-- regular_unit_price_xcd, and fold in a trade-account catalogue saving when trade was applied.
create or replace function public._price_result_finalize(p_res jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  pid uuid;
  pm text;
  pp numeric;
  defs jsonb;
  byo numeric;
  extras numeric := 0;
  charged numeric;
  size_extra numeric := 0;
  add_extra numeric := 0;
  def_size uuid;
  cur_size uuid;
  def_size_p numeric := 0;
  cur_size_p numeric := 0;
  catalog numeric;
  ppf numeric;
  ctl boolean;
  trade numeric;
  ln numeric;
  trade_regular numeric;
  vid uuid;
begin
  if p_res is null or coalesce((p_res->>'ok')::boolean, false) is not true then
    return p_res;
  end if;
  byo := coalesce((p_res->>'unit_price_xcd')::numeric, 0);
  pid := nullif(p_res->>'product_id', '')::uuid;
  if pid is null then
    return p_res || jsonb_build_object('regular_unit_price_xcd', byo);
  end if;

  select p.preset_mode, p.preset_price_xcd, coalesce(p.preset_defaults, '[]'::jsonb),
         p.price_xcd, p.price_per_foot, coalesce(p.cut_to_length, false), p.vendor_id
    into pm, pp, defs, catalog, ppf, ctl, vid
    from public.products p where p.id = pid;

  -- Trade account: charged unit already used the trade base; regular is the catalogue computation.
  if coalesce((p_res->>'trade_applied')::boolean, false) then
    select tp.trade_price_xcd into trade
      from public.product_trade_prices tp
      join public.vendor_trade_accounts ta
        on ta.vendor_id = vid and ta.customer_id = auth.uid() and ta.status = 'approved'
     where tp.product_id = pid;
    ln := (p_res->>'length')::numeric;
    if trade is not null and catalog is not null and trade is distinct from catalog then
      if ctl and ln is not null then
        -- price_per_foot, when set, is not overwritten by trade in _opt_price; only fall back uses price_xcd.
        if ppf is null then
          trade_regular := round(catalog * ln, 2);
          byo := greatest(byo, trade_regular);
        end if;
      else
        trade_regular := round(byo + (catalog - trade), 2);
        byo := greatest(byo, trade_regular);
      end if;
    end if;
  end if;

  if pp is null or coalesce(pm, 'none') not in ('editable', 'locked') then
    return p_res || jsonb_build_object('regular_unit_price_xcd', byo, 'preset_save_xcd', 0);
  end if;

  -- Default size (one size group) and its list price
  select (coalesce(d->>'option_id', d->>'o'))::uuid into def_size
    from jsonb_array_elements(defs) d
    join public.option_items it on it.id = (coalesce(d->>'option_id', d->>'o'))::uuid
    join public.option_groups og on og.id = it.group_id
   where og.is_size
   limit 1;
  if def_size is not null then
    select it.price_xcd into def_size_p from public.option_items it where it.id = def_size;
  end if;

  -- Current size from the snapshot (list_price_xcd / option_id)
  if jsonb_typeof(p_res->'selections') = 'array' then
    select (s->>'option_id')::uuid, coalesce((s->>'list_price_xcd')::numeric, (s->>'price_xcd')::numeric, 0)
      into cur_size, cur_size_p
      from jsonb_array_elements(p_res->'selections') s
      join public.option_items it on it.id = (s->>'option_id')::uuid
      join public.option_groups og on og.id = it.group_id
     where og.is_size
     limit 1;
  end if;
  size_extra := greatest(0, coalesce(cur_size_p, 0) - coalesce(def_size_p, 0));

  -- Listed extras: current non-size picks that are not in the preset defaults (same option + placement).
  -- Use the snapshot's charged price_xcd so a half topping adds the same listed half amount.
  if jsonb_typeof(p_res->'selections') = 'array' then
    select coalesce(sum(coalesce((s->>'price_xcd')::numeric, 0)), 0) into add_extra
      from jsonb_array_elements(p_res->'selections') s
      join public.option_items it on it.id = (s->>'option_id')::uuid
      join public.option_groups og on og.id = it.group_id
     where not coalesce(og.is_size, false)
       and not exists (
         select 1 from jsonb_array_elements(defs) d
          where (coalesce(d->>'option_id', d->>'o'))::uuid = (s->>'option_id')::uuid
            and coalesce(d->>'placement', d->>'p', 'whole') = coalesce(s->>'placement', 'whole')
       );
  end if;

  extras := round(coalesce(add_extra, 0) + coalesce(size_extra, 0), 2);
  charged := round(pp + extras, 2);
  return p_res || jsonb_build_object(
    'unit_price_xcd', charged,
    'regular_unit_price_xcd', byo,
    'preset_price_xcd', pp,
    'preset_extras_xcd', extras,
    'preset_save_xcd', greatest(0, round(byo - charged, 2))
  );
end $$;
revoke all on function public._price_result_finalize(jsonb) from public, anon, authenticated;

-- =====================================================================================================
-- 3. Live _opt_price (automotive signature) with finalize on every successful price
-- =====================================================================================================
-- Drop earlier overloads so a 3-argument call is not ambiguous with this 5-argument function (defaults on weight/length).
drop function if exists public._opt_price(uuid, jsonb, text);
drop function if exists public._opt_price(uuid, jsonb, text, numeric);

create or replace function public._opt_price(p_product uuid, p_sel jsonb, p_note text default null, p_weight numeric default null, p_length numeric default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  prd record; ng int; sel jsonb; e jsonb; oid uuid; plc text; picks jsonb := '[]'::jsonb; idx int := 0;
  nt text := nullif(btrim(coalesce(p_note, '')), ''); bad record; g record; cnt int; size_opt uuid;
  snap jsonb; optsum numeric := 0; summ text; keytxt text; inp jsonb; given text; dflt text;
  nm text; qid text := nullif(current_setting('cc.catering', true), ''); qln record; mt text;
  bqid text := nullif(current_setting('cc.building_quote', true), '');
  aqid text := nullif(current_setting('cc.auto_quote', true), ''); aqln record;
  trade numeric; per_ft numeric; ln numeric; su text; bqln record; catalog_price numeric;
begin
  select pr.id, pr.vendor_id, pr.name, pr.price_xcd, pr.active, pr.preset_mode, pr.preset_defaults, pr.line_note_enabled, pr.sold_out_until,
         pr.catering_only, coalesce(pr.sell_mode, 'each') as sell_mode, pr.weight_unit, pr.weight_step, pr.weight_min, pr.weight_max,
         pr.max_per_order, pr.pack_label,
         coalesce(pr.sell_unit, 'each') as sell_unit, coalesce(pr.cut_to_length, false) as cut_to_length,
         pr.length_min, pr.length_step, pr.length_max, pr.price_per_foot, coalesce(pr.is_heavy, false) as is_heavy
    into prd from public.products pr where pr.id = p_product;
  if not found or not prd.active then return jsonb_build_object('ok', false, 'error', 'This item is no longer available'); end if;
  nm := prd.name;
  catalog_price := prd.price_xcd;
  -- v1.27 Restaurant: an accepted catering quote is ordered at the prices the shop quoted (catering_quote_accept sets cc.catering)
  if qid is not null then
    select ql.id, ql.unit_price_xcd, ql.note into qln from public.shop_quote_lines ql join public.shop_quotes q on q.id = ql.quote_id
     where q.id::text = qid and q.vendor_id = prd.vendor_id and ql.product_id = prd.id;
    if not found then return jsonb_build_object('ok', false, 'error', nm || ' is not part of this catering quote'); end if;
    return public._price_result_finalize(jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', qln.unit_price_xcd,
      'options_price_xcd', 0, 'unit_price_xcd', qln.unit_price_xcd, 'summary', nullif(qln.note, ''), 'selections', null, 'input', null,
      'note', null, 'configured', false, 'key', 'q' || replace(qln.id::text, '-', '')));
  end if;
  if bqid is not null then
    select ql.id, ql.unit_price_xcd, ql.note, ql.length_amount into bqln
      from public.building_quote_lines ql join public.building_quotes q on q.id = ql.quote_id
     where q.id::text = bqid and q.vendor_id = prd.vendor_id and ql.product_id = prd.id;
    if not found then return jsonb_build_object('ok', false, 'error', nm || ' is not part of this quote'); end if;
    return public._price_result_finalize(jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', bqln.unit_price_xcd,
      'options_price_xcd', 0, 'unit_price_xcd', bqln.unit_price_xcd, 'summary', nullif(bqln.note, ''), 'selections', null, 'input', null,
      'note', null, 'configured', false, 'length', bqln.length_amount, 'sell_unit', prd.sell_unit, 'is_heavy', prd.is_heavy,
      'key', 'bq' || replace(bqln.id::text, '-', '')));
  end if;
  -- v1.30 Automotive: an accepted request quote is ordered at the prices the shop quoted (auto_quote_place sets cc.auto_quote)
  if aqid is not null then
    select ql.id, ql.unit_price_xcd, ql.note into aqln
      from public.auto_quote_lines ql join public.auto_quotes q on q.id = ql.quote_id
     where q.id::text = aqid and q.vendor_id = prd.vendor_id and ql.product_id = prd.id;
    if not found then return jsonb_build_object('ok', false, 'error', nm || ' is not part of this quote'); end if;
    return public._price_result_finalize(jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', aqln.unit_price_xcd,
      'options_price_xcd', 0, 'unit_price_xcd', aqln.unit_price_xcd, 'summary', nullif(aqln.note, ''), 'selections', null, 'input', null,
      'note', null, 'configured', false, 'length', null, 'sell_unit', prd.sell_unit, 'is_heavy', prd.is_heavy,
      'key', 'aq' || replace(aqln.id::text, '-', '')));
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
    return public._price_result_finalize(jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm,
      'base_price_xcd', prd.price_xcd, 'options_price_xcd', 0,
      'unit_price_xcd', round(prd.price_xcd * p_weight, 2),
      'summary', trim(to_char(p_weight, 'FM999990.999')) || ' ' || coalesce(prd.weight_unit, 'lb') || ' (estimated)'
        || case when prd.pack_label is not null then ' · ' || prd.pack_label else '' end,
      'selections', null, 'input', null, 'note', nt, 'configured', false,
      'weight', p_weight, 'weight_unit', coalesce(prd.weight_unit, 'lb'), 'estimated', true,
      'key', 'w' || trim(to_char(p_weight, 'FM999990.000')) || case when nt is null then '' else 'n' || md5(nt) end));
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
    return public._price_result_finalize(jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm,
      'base_price_xcd', per_ft, 'options_price_xcd', 0,
      'unit_price_xcd', round(per_ft * ln, 2),
      'summary', trim(to_char(ln, 'FM999990.999')) || ' ' || su
        || case when trade is not null then ' (trade)' else '' end,
      'selections', null, 'input', null, 'note', nt, 'configured', false,
      'length', ln, 'sell_unit', su, 'is_heavy', prd.is_heavy, 'trade_applied', trade is not null,
      'key', 'L' || trim(to_char(ln, 'FM999990.000')) || case when nt is null then '' else 'n' || md5(nt) end));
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
    return public._price_result_finalize(jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', prd.price_xcd,
      'options_price_xcd', 0, 'unit_price_xcd', prd.price_xcd, 'summary', null, 'selections', null, 'input', null, 'note', nt,
      'configured', false, 'key', case when nt is null then '' else 'n' || md5(nt) end));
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

  return public._price_result_finalize(jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', prd.price_xcd,
    'options_price_xcd', round(optsum, 2), 'unit_price_xcd', round(prd.price_xcd + optsum, 2), 'summary', summ, 'selections', snap,
    'input', inp, 'note', nt, 'configured', true, 'preset_mode', prd.preset_mode,
    'key', 'k' || md5(coalesce(keytxt, '') || '|' || coalesce(nt, ''))));
end $$;

revoke all on function public._opt_price(uuid, jsonb, text, numeric, numeric) from public, anon, authenticated;

-- =====================================================================================================
-- 4. vendor_pizza_preset_save: optional preset_price_xcd (empty or omitted = no custom price)
-- =====================================================================================================
create or replace function public.vendor_pizza_preset_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare b public.products; pid uuid; nm text; ds text; pm text; gs jsonb; made boolean := false; r jsonb; pp numeric;
begin
  perform public._opt_editor(p_vendor, true);
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Nothing to save'; end if;
  begin pid := nullif(p->>'id', '')::uuid; select * into b from public.products where id = nullif(p->>'base_product_id', '')::uuid and vendor_id = p_vendor;
  exception when others then raise exception 'Choose the base pizza'; end;
  if b.id is null then raise exception 'Choose the base pizza'; end if;
  if not b.has_options or b.preset_mode <> 'none' then raise exception 'The base must be a build-your-own item with options (not a preset)'; end if;
  if pid is not null and not exists (select 1 from public.products where id = pid and vendor_id = p_vendor) then raise exception 'That product belongs to another shop'; end if;
  if pid = b.id then raise exception 'A preset cannot be its own base'; end if;
  nm := btrim(coalesce(p->>'name', ''));
  if char_length(nm) < 2 or char_length(nm) > 120 then raise exception 'Item names must be 2 to 120 characters'; end if;
  ds := btrim(coalesce(p->>'description', ''));
  if char_length(ds) > 500 then raise exception 'The description can be up to 500 characters'; end if;
  pm := coalesce(nullif(p->>'preset_mode', ''), 'editable');
  if pm not in ('editable','locked') then raise exception 'Preset: choose editable or locked'; end if;
  if jsonb_typeof(coalesce(p->'defaults', '[]'::jsonb)) <> 'array' then raise exception 'Check the preset choices'; end if;
  pp := null;
  if p ? 'preset_price_xcd' and nullif(btrim(p->>'preset_price_xcd'), '') is not null then
    begin pp := (p->>'preset_price_xcd')::numeric;
    exception when others then raise exception 'The preset price must be a number in EC$'; end;
    if pp < 0 or pp > 100000 then raise exception 'The preset price must be between EC$0 and EC$100,000'; end if;
    pp := round(pp, 2);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('group_id', l.group_id, 'free_picks_override', l.free_picks_override) order by l.position), '[]'::jsonb) into gs
    from public.product_option_groups l join public.option_groups og on og.id = l.group_id and og.active where l.product_id = b.id;
  if pid is null then
    insert into public.products(vendor_id, name, description, price_xcd, category, active, section_id, preset_price_xcd)
    values (p_vendor, nm, ds, b.price_xcd, b.category, true, b.section_id, pp) returning id into pid;
    made := true;
  else
    update public.products set name = nm, description = ds, price_xcd = b.price_xcd, preset_price_xcd = pp
     where id = pid and vendor_id = p_vendor;
  end if;
  perform public.vendor_product_options_save(p_vendor, pid, jsonb_build_object('groups', gs, 'preset_mode', pm,
            'preset_defaults', coalesce(p->'defaults', '[]'::jsonb), 'line_note_enabled', b.line_note_enabled));
  r := public._opt_price(pid, null, null);
  perform public._audit(p_vendor, 'pizza_preset_saved', null, jsonb_build_object('product_id', pid, 'base_product_id', b.id, 'preset_mode', pm, 'created', made, 'preset_price_xcd', pp));
  return jsonb_build_object('id', pid, 'name', nm, 'preset_mode', pm, 'created', made, 'base_product_id', b.id,
    'start_price_xcd', case when (r->>'ok')::boolean then r->'unit_price_xcd' end,
    'computed_price_xcd', case when (r->>'ok')::boolean then r->'regular_unit_price_xcd' end,
    'preset_price_xcd', pp,
    'preset_save_xcd', case when (r->>'ok')::boolean then r->'preset_save_xcd' end,
    'summary', r->'summary');
end $$;
revoke all on function public.vendor_pizza_preset_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_pizza_preset_save(uuid, jsonb) to authenticated;

-- =====================================================================================================
-- 5. product_options / shop_option_products / vendor_promos: start price is the charged price; also return the saving
-- =====================================================================================================
create or replace function public.product_options(p_product uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare p public.products; live text; gs jsonb; fr jsonb;
begin
  select * into p from public.products where id = p_product and active;
  if not found then raise exception 'This item is no longer available'; end if;
  live := public._template_live(p.vendor_id);
  select coalesce(jsonb_agg(public._opt_group_json(og.id, p.id, false) order by l.position, og.position, og.name), '[]'::jsonb) into gs
    from public.product_option_groups l join public.option_groups og on og.id = l.group_id
   where l.product_id = p.id and og.active and og.vendor_id = p.vendor_id;
  fr := public._opt_price(p.id, null, null);
  return jsonb_build_object('product_id', p.id, 'vendor_id', p.vendor_id, 'name', p.name, 'description', p.description,
    'base_price_xcd', p.price_xcd, 'has_options', jsonb_array_length(gs) > 0,
    'orderable', jsonb_array_length(gs) = 0 or live is not null,
    'reason', case when jsonb_array_length(gs) > 0 and live is null then 'This item cannot be ordered right now (its options are switched off).' end,
    'preset_mode', p.preset_mode, 'defaults', case when p.preset_mode <> 'none' then coalesce(fr->'input', p.preset_defaults) end,
    'line_note_enabled', p.line_note_enabled and live is not null,
    'preset_price_xcd', p.preset_price_xcd,
    'start_price_xcd', case when (fr->>'ok')::boolean then (fr->>'unit_price_xcd')::numeric end,
    'computed_price_xcd', case when (fr->>'ok')::boolean then coalesce((fr->>'regular_unit_price_xcd')::numeric, (fr->>'unit_price_xcd')::numeric) end,
    'save_xcd', case when (fr->>'ok')::boolean then coalesce((fr->>'preset_save_xcd')::numeric, 0) end,
    'start_summary', case when (fr->>'ok')::boolean then fr->>'summary' end,
    'groups', gs);
end $$;
revoke all on function public.product_options(uuid) from public;
grant execute on function public.product_options(uuid) to anon, authenticated;

create or replace function public.shop_option_products(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare live text := public._template_live(p_vendor);
begin
  return coalesce((select jsonb_object_agg(p.id, jsonb_build_object('preset_mode', p.preset_mode, 'orderable', live is not null,
      'start_price_xcd', case when live is not null then (select case when (r->>'ok')::boolean then (r->>'unit_price_xcd')::numeric end from (select public._opt_price(p.id, null, null) r) z) end,
      'computed_price_xcd', case when live is not null then (select case when (r->>'ok')::boolean then coalesce((r->>'regular_unit_price_xcd')::numeric, (r->>'unit_price_xcd')::numeric) end from (select public._opt_price(p.id, null, null) r) z) end,
      'save_xcd', case when live is not null then (select case when (r->>'ok')::boolean then coalesce((r->>'preset_save_xcd')::numeric, 0) end from (select public._opt_price(p.id, null, null) r) z) end,
      'preset_price_xcd', p.preset_price_xcd,
      'line_note_enabled', p.line_note_enabled))
    from public.products p where p.vendor_id = p_vendor and p.active and p.has_options), '{}'::jsonb);
end $$;
revoke all on function public.shop_option_products(uuid) from public;
grant execute on function public.shop_option_products(uuid) to anon, authenticated;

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
                            'preset_price_xcd', p.preset_price_xcd,
                            'sold_out', coalesce(p.sold_out_until > now(), false), 'sold_out_until', p.sold_out_until) order by p.name)
                            from public.products p where p.vendor_id = p_vendor), '[]'::jsonb),
    'sizes', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'name', it.name, 'group', og.name) order by og.position, it.position, it.name)
                         from public.option_items it join public.option_groups og on og.id = it.group_id
                        where og.vendor_id = p_vendor and og.is_size and og.active and it.active), '[]'::jsonb));
end $$;
revoke all on function public.vendor_promos(uuid) from public, anon;
grant execute on function public.vendor_promos(uuid) to authenticated;

-- =====================================================================================================
-- 6. Cart pricing + checkout quote (regular unit and savings; charged totals unchanged)
-- =====================================================================================================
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
          pr := pr || jsonb_build_object(
            'regular_unit_price_xcd', to_jsonb(coalesce((pr->>'regular_unit_price_xcd')::numeric, (pr->>'unit_price_xcd')::numeric)),
            'unit_price_xcd', br->'unit_price_xcd', 'break_min_qty', br->'break_min_qty',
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
        'unit_price_xcd', pr->'unit_price_xcd', 'regular_unit_price_xcd', pr->'regular_unit_price_xcd', 'base_price_xcd', pr->'base_price_xcd', 'options_price_xcd', pr->'options_price_xcd',
        'summary', pr->'summary', 'selections', pr->'selections', 'input', coalesce(pr->'input', el->'sel'), 'note', coalesce(pr->'note', el->'note'),
        'configured', coalesce((pr->>'configured')::boolean, el->'sel' is not null and jsonb_typeof(el->'sel') <> 'null'),
        'weight', pr->'weight', 'weight_unit', pr->'weight_unit', 'estimated', pr->'estimated', 'length', pr->'length', 'sell_unit', pr->'sell_unit', 'is_heavy', pr->'is_heavy', 'trade_applied', pr->'trade_applied', 'break_min_qty', pr->'break_min_qty'));
    end if;
  end loop;
  return coalesce((select jsonb_agg(value || jsonb_build_object('line_total_xcd',
           case when (value->>'ok')::boolean then round((value->>'unit_price_xcd')::numeric * (value->>'qty')::int, 2) end)) from jsonb_each(outm)), '[]'::jsonb);
end $$;
;
revoke all on function public._cart_priced(jsonb) from public, anon, authenticated;

create or replace function public.checkout_quote(p_cart jsonb, p_plan jsonb, p_campaign_code text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare uid uuid := auth.uid(); vid uuid; vname text; sub numeric; disc numeric; ful text; area text; m jsonb; c public.campaigns; cr jsonb;
  outl jsonb := '[]'::jsonb; grand numeric := 0; cerr text; cid uuid; code text := nullif(btrim(coalesce(p_campaign_code, '')), ''); rw jsonb;
  lines jsonb; vl jsonb; dj jsonb; dl numeric; cd numeric; codeon boolean; src text; dnote text; nerr int; anyerr int := 0; reg numeric; save numeric;
begin
  if uid is null then raise exception 'Please log in'; end if;
  if p_plan is null or jsonb_typeof(p_plan) <> 'object' then p_plan := '{}'::jsonb; end if;
  if code is not null then
    perform public._pay_throttle(uid, 'campaign', 10, 'Too many wrong codes. Please wait a few minutes and try again.');
    cr := public._campaign_resolve(code, uid, false);
    if cr ? 'err' then
      if cr ? 'bad' then insert into public.pay_attempts(user_id, kind) values (uid, 'campaign'); end if;
      cerr := cr->>'err';
    else cid := (cr->>'id')::uuid; select * into c from public.campaigns where id = cid; end if;
  end if;
  lines := public._cart_priced(p_cart);
  for vid in select unnest(public._cart_vendor_ids(p_cart)) loop
    select name into vname from public.vendors where id = vid;
    select coalesce(jsonb_agg(x), '[]'::jsonb) into vl from jsonb_array_elements(lines) x where (x->>'vendor_id')::uuid = vid;
    select coalesce(sum((x->>'line_total_xcd')::numeric), 0), count(*) filter (where not (x->>'ok')::boolean) into sub, nerr
      from jsonb_array_elements(vl) x;
    anyerr := anyerr + nerr;
    cd := 0; codeon := false;
    if cid is not null and c.vendor_id = vid then
      codeon := true;
      if c.discount_pct is not null then cd := least(round(sub * c.discount_pct / 100, 2), sub); end if;
    end if;
    dj := public._deal_discount(vid, (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements(vl) x where (x->>'ok')::boolean));
    dl := least(greatest(coalesce((dj->>'amount')::numeric, 0), 0), sub);
    dnote := null; src := null;
    if dl > 0 and dl >= cd then
      disc := round(dl, 2); src := 'deal';
      if codeon then dnote := 'Your deal (' || coalesce(dj->>'label', 'deal') || ') saves more than code ' || c.code || ', so the code was not applied.'; end if;
    elsif codeon then
      disc := cd; src := 'code';
      if dl > 0 then dnote := 'Code ' || c.code || ' saves more than the deal, so the deal was not applied.'; end if;
    else disc := 0; end if;
    ful := coalesce(nullif(p_plan->(vid::text)->>'fulfilment', ''), 'pickup');
    area := nullif(btrim(coalesce(p_plan->(vid::text)->>'area', '')), '');
    select coalesce(sum(round(coalesce((x->>'regular_unit_price_xcd')::numeric, (x->>'unit_price_xcd')::numeric) * (x->>'qty')::int, 2)), 0)
      into reg from jsonb_array_elements(vl) x where (x->>'ok')::boolean;
    save := public._savings_of(reg, sub, disc);
    rw := jsonb_build_object('vendor_id', vid, 'vendor_name', vname, 'fulfilment', ful, 'subtotal_xcd', sub, 'discount_xcd', disc,
            'regular_subtotal_xcd', reg, 'savings_xcd', save,
            'discount_source', src, 'discount_label', case src when 'deal' then coalesce(dj->>'label', 'Deal') when 'code' then c.code end,
            'discount_note', dnote, 'deal_xcd', dl, 'code_discount_xcd', cd, 'line_errors', nerr,
            'lines', (select coalesce(jsonb_agg(jsonb_build_object('product_id', x->'product_id', 'name', x->'name', 'key', x->'key', 'qty', x->'qty',
                        'unit_price_xcd', x->'unit_price_xcd', 'regular_unit_price_xcd', x->'regular_unit_price_xcd',
                        'line_total_xcd', x->'line_total_xcd', 'summary', x->'summary', 'note', x->'note',
                        'configured', x->'configured', 'ok', x->'ok', 'error', x->'error')), '[]'::jsonb) from jsonb_array_elements(vl) x));
    begin
      m := public._order_money(vid, sub, disc, ful, area);
      rw := rw || jsonb_build_object('delivery_fee_xcd', m->'delivery_fee_xcd', 'delivery_area', m->'delivery_area', 'tax_rate_pct', m->'tax_rate_pct',
               'tax_inclusive', m->'tax_inclusive', 'tax_xcd', m->'tax_xcd', 'total_xcd', m->'total_xcd', 'vat_registered', m->'vat_registered', 'vat_number', m->'vat_number');
      grand := grand + (m->>'total_xcd')::numeric;
    exception when others then
      rw := rw || jsonb_build_object('error', sqlerrm, 'delivery_fee_xcd', 0, 'tax_xcd', 0, 'total_xcd', greatest(sub - disc, 0));
      grand := grand + greatest(sub - disc, 0);
    end;
    outl := outl || jsonb_build_array(rw);
  end loop;
  return jsonb_build_object('orders', outl, 'grand_total_xcd', grand, 'code_error', cerr, 'campaign_vendor_id', case when cid is not null then c.vendor_id end,
                            'line_errors', anyerr);
end $$;;
revoke all on function public.checkout_quote(jsonb, jsonb, text) from public, anon;
grant execute on function public.checkout_quote(jsonb, jsonb, text) to authenticated;

-- =====================================================================================================
-- 7. Store regular unit and roll up savings on the order at place_order (all variants; not client-trusted)
-- =====================================================================================================
create or replace function public._order_refresh_savings(p_order uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare rs numeric; sub numeric; disc numeric;
begin
  if p_order is null then return; end if;
  select coalesce(sum(round(coalesce(regular_unit_price_xcd, unit_price_xcd) * quantity, 2)), 0)
    into rs from public.order_items where order_id = p_order;
  select coalesce(subtotal_xcd, 0), coalesce(discount_xcd, 0) into sub, disc from public.orders where id = p_order;
  if not found then return; end if;
  update public.orders
     set regular_subtotal_xcd = rs,
         savings_xcd = public._savings_of(rs, sub, disc)
   where id = p_order
     and (regular_subtotal_xcd is distinct from rs
          or savings_xcd is distinct from public._savings_of(rs, sub, disc));
end $$;
revoke all on function public._order_refresh_savings(uuid) from public, anon, authenticated;

create or replace function public._order_items_regular_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare r jsonb; sel jsonb; wt numeric; ln numeric; nt text;
begin
  if tg_op = 'DELETE' then
    perform public._order_refresh_savings(old.order_id);
    return old;
  end if;
  if new.regular_unit_price_xcd is null and new.product_id is not null then
    sel := case
      when jsonb_typeof(new.selections) = 'array' then (
        select coalesce(jsonb_agg(jsonb_build_object(
                 'option_id', coalesce(x->>'option_id', x->>'o'),
                 'placement', coalesce(x->>'placement', x->>'p', 'whole'))), '[]'::jsonb)
          from jsonb_array_elements(new.selections) x)
      else new.selections end;
    -- Column names differ across migrations; read what exists on the row.
    wt := case when to_jsonb(new) ? 'ordered_weight' then (to_jsonb(new)->>'ordered_weight')::numeric end;
    ln := case when to_jsonb(new) ? 'cut_length' then (to_jsonb(new)->>'cut_length')::numeric end;
    nt := new.line_note;
    begin
      r := public._opt_price(new.product_id, sel, nt, wt, ln);
      if coalesce((r->>'ok')::boolean, false) then
        new.regular_unit_price_xcd := coalesce((r->>'regular_unit_price_xcd')::numeric, (r->>'unit_price_xcd')::numeric, new.unit_price_xcd);
      else
        new.regular_unit_price_xcd := new.unit_price_xcd;
      end if;
    exception when others then
      new.regular_unit_price_xcd := new.unit_price_xcd;
    end;
  end if;
  if new.regular_unit_price_xcd is null then
    new.regular_unit_price_xcd := new.unit_price_xcd;
  end if;
  return new;
end $$;
revoke all on function public._order_items_regular_trg() from public, anon, authenticated;

drop trigger if exists trg_order_items_regular on public.order_items;
create trigger trg_order_items_regular
  before insert or update of unit_price_xcd, quantity, selections, line_note, product_id on public.order_items
  for each row execute function public._order_items_regular_trg();

create or replace function public._order_items_savings_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'DELETE' then
    perform public._order_refresh_savings(old.order_id);
    return old;
  end if;
  perform public._order_refresh_savings(new.order_id);
  return new;
end $$;
revoke all on function public._order_items_savings_trg() from public, anon, authenticated;

drop trigger if exists trg_order_items_savings on public.order_items;
create trigger trg_order_items_savings
  after insert or update of unit_price_xcd, regular_unit_price_xcd, quantity or delete on public.order_items
  for each row execute function public._order_items_savings_trg();

create or replace function public._orders_savings_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._order_refresh_savings(new.id);
  return new;
end $$;
revoke all on function public._orders_savings_trg() from public, anon, authenticated;

drop trigger if exists trg_orders_savings on public.orders;
create trigger trg_orders_savings
  after update of subtotal_xcd, discount_xcd on public.orders
  for each row execute function public._orders_savings_trg();

notify pgrst, 'reload schema';

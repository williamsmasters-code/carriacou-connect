-- v1.23 Storefront templates, Phase 2: item-options engine, configured cart lines, checkout and order snapshots.
-- See Storefront_Templates_Plan (Phase 2, blocks B2 and B3, section 4).
--
-- RUN ORDER: run this file AFTER storefront_templates.sql (v1.22). It needs schema, orders, tax_delivery (place_order, checkout_quote),
--   standard_analytics (campaign codes), staff (vendor_perm, _audit), financial_v2 / payments_mock (place_order_v2, card mock),
--   account_cart.sql (account_carts) and storefront_templates.sql (_template_live).
-- Idempotent: safe to run more than once.
-- RE-RUN THIS FILE if any of these are ever re-run, because it redefines functions they also define:
--   account_cart.sql (cart_set, cart_replace, cart_merge, cart_remove, _cart_dump), tax_delivery.sql (place_order, checkout_quote),
--   standard_analytics.sql (_cart_vendor_subtotal, orders_apply_campaign_tax), orders.sql (place_order).
-- Supabase uses pg-safeupdate: every UPDATE / DELETE below has a WHERE. No user data is deleted by running this file.
--
-- WHAT IT ADDS
--   * option_groups, option_items, option_item_size_prices, product_option_groups (RLS on, no direct client writes).
--     Option groups and options do NOT count toward the product limit; each product (dish, preset, drink) still counts as one.
--   * products.has_options / preset_mode (none | editable | locked) / preset_defaults / line_note_enabled, written only through the RPCs.
--   * _opt_price(): THE one place a configured line is priced and validated (required groups, min / max picks, options from this
--     product only, active and not sold out, halves only where allowed, flat or per-size prices, free picks: cheapest / first chosen /
--     marked included, half toppings at the full price). The browser may show a price; only this function decides it.
--   * Only shops whose template is live (_template_live) may sell items with options. Products without options behave exactly as before.
--   * account_carts gets its own line id (existing rows become lines with no selections), selections, a line note and a config key:
--     the same configuration merges into one line, different configurations are separate lines.
--   * place_order() accepts configured lines ({product_id, quantity, selections, note}) and copies a snapshot onto order_items
--     (selections with names and charged prices, options_summary, line_note, base and options prices). unit_price_xcd stays the final
--     unit price, so reports, refunds, stock and points keep working.
--   * deals vs campaign codes: a deal hook (_deal_discount, returns nothing until the deals phase) and the rule that the order keeps
--     whichever saves the customer more, never both (orders.discount_source / discount_label).

-- =====================================================================================================
-- 1. Tables
-- =====================================================================================================
create table if not exists public.option_groups (
  id          uuid primary key default gen_random_uuid(),
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  name        text not null check (char_length(name) between 1 and 60),
  required    boolean not null default false,
  min_picks   int not null default 0 check (min_picks between 0 and 30),
  max_picks   int not null default 1 check (max_picks between 1 and 30),
  free_picks  int not null default 0 check (free_picks between 0 and 30),
  free_rule   text not null default 'cheapest' check (free_rule in ('cheapest','first','included')),
  allow_half  boolean not null default false,
  is_size     boolean not null default false,
  price_mode  text not null default 'flat' check (price_mode in ('flat','per_size')),
  position    int not null default 0,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint option_groups_minmax_ck check (min_picks <= max_picks),
  constraint option_groups_size_ck check (not is_size or (max_picks = 1 and not allow_half and price_mode = 'flat'))
);
create index if not exists option_groups_vendor_idx on public.option_groups(vendor_id, position);

create table if not exists public.option_items (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references public.option_groups(id) on delete cascade,
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  name        text not null check (char_length(name) between 1 and 60),
  price_xcd   numeric(10,2) not null default 0 check (price_xcd >= 0 and price_xcd <= 10000),
  included    boolean not null default false,
  sold_out    boolean not null default false,
  active      boolean not null default true,
  position    int not null default 0,
  tags        text[] not null default '{}',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists option_items_group_idx on public.option_items(group_id, position);
create index if not exists option_items_vendor_idx on public.option_items(vendor_id);

create table if not exists public.option_item_size_prices (
  option_id      uuid not null references public.option_items(id) on delete cascade,
  size_option_id uuid not null references public.option_items(id) on delete cascade,
  price_xcd      numeric(10,2) not null check (price_xcd >= 0 and price_xcd <= 10000),
  primary key (option_id, size_option_id)
);
create index if not exists option_item_size_prices_size_idx on public.option_item_size_prices(size_option_id);

create table if not exists public.product_option_groups (
  product_id          uuid not null references public.products(id) on delete cascade,
  group_id            uuid not null references public.option_groups(id) on delete cascade,
  vendor_id           uuid not null references public.vendors(id) on delete cascade,
  position            int not null default 0,
  free_picks_override int check (free_picks_override is null or free_picks_override between 0 and 30),
  primary key (product_id, group_id)
);
create index if not exists product_option_groups_group_idx on public.product_option_groups(group_id);
create index if not exists product_option_groups_vendor_idx on public.product_option_groups(vendor_id);

-- RLS: the shop team (products_view) and the platform admin may read their rows; nobody writes directly (RPCs only).
do $$ declare t text; begin
  foreach t in array array['option_groups','option_items','product_option_groups'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t || '_read', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.is_admin() or public.vendor_perm(vendor_id, %L))', t || '_read', t, 'products_view');
    execute format('revoke insert, update, delete, truncate on public.%I from public, anon, authenticated', t);
    execute format('revoke select on public.%I from anon', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
alter table public.option_item_size_prices enable row level security;
drop policy if exists option_item_size_prices_read on public.option_item_size_prices;
create policy option_item_size_prices_read on public.option_item_size_prices for select to authenticated
  using (exists (select 1 from public.option_items i where i.id = option_id and (public.is_admin() or public.vendor_perm(i.vendor_id, 'products_view'))));
revoke insert, update, delete, truncate on public.option_item_size_prices from public, anon, authenticated;
revoke select on public.option_item_size_prices from anon;
grant select on public.option_item_size_prices to authenticated;

-- products: configurable flags (readable by shoppers, written only through the option RPCs)
alter table public.products add column if not exists has_options boolean not null default false;
alter table public.products add column if not exists preset_mode text not null default 'none';
alter table public.products add column if not exists preset_defaults jsonb;
alter table public.products add column if not exists line_note_enabled boolean not null default false;
alter table public.products drop constraint if exists products_preset_mode_ck;
alter table public.products add constraint products_preset_mode_ck check (preset_mode in ('none','editable','locked'));
grant select (has_options, preset_mode, preset_defaults, line_note_enabled) on public.products to anon, authenticated;

create or replace function public.products_options_guard() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if coalesce(current_setting('cc.opt_internal', true), '') = '1' then return new; end if;
  if tg_op = 'INSERT' then
    new.has_options := false; new.preset_mode := 'none'; new.preset_defaults := null; new.line_note_enabled := false;
  else
    new.has_options := old.has_options; new.preset_mode := old.preset_mode; new.preset_defaults := old.preset_defaults;
    new.line_note_enabled := old.line_note_enabled;
  end if;
  return new;
end $$;
revoke all on function public.products_options_guard() from public, anon, authenticated;
drop trigger if exists trg_products_options_guard on public.products;
create trigger trg_products_options_guard before insert or update on public.products for each row execute function public.products_options_guard();

-- order lines: snapshot of what was chosen (names and charged prices at the time). Old lines keep nulls.
alter table public.order_items add column if not exists selections jsonb;
alter table public.order_items add column if not exists options_summary text;
alter table public.order_items add column if not exists line_note text;
alter table public.order_items add column if not exists base_price_xcd numeric(10,2);
alter table public.order_items add column if not exists options_price_xcd numeric(10,2);
alter table public.order_items add column if not exists config_key text;
-- which discount an order used: a deal or a campaign code, never both
alter table public.orders add column if not exists discount_source text;
alter table public.orders add column if not exists discount_label text;
alter table public.orders drop constraint if exists orders_discount_source_ck;
alter table public.orders add constraint orders_discount_source_ck check (discount_source is null or discount_source in ('code','deal'));

-- =====================================================================================================
-- 2. Pricing: the one server function that validates and prices a line
-- =====================================================================================================
-- p_sel: [{"option_id": uuid, "placement": "whole|left|right"}, ...] in the order chosen (a bare uuid string means whole).
--        null = not given: a preset uses its default choices, any other item has no choices.
-- Returns {ok, error} or {ok:true, unit_price_xcd, base_price_xcd, options_price_xcd, summary, selections (snapshot), input, key, note}.
-- Never raises for a customer mistake (callers decide); key '' means a plain line (no options and no note).
create or replace function public._opt_price(p_product uuid, p_sel jsonb, p_note text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  prd record; ng int; sel jsonb; e jsonb; oid uuid; plc text; picks jsonb := '[]'::jsonb; idx int := 0;
  nt text := nullif(btrim(coalesce(p_note, '')), ''); bad record; g record; cnt int; size_opt uuid;
  snap jsonb; optsum numeric := 0; summ text; keytxt text; inp jsonb; given text; dflt text;
  nm text;
begin
  select pr.id, pr.vendor_id, pr.name, pr.price_xcd, pr.active, pr.preset_mode, pr.preset_defaults, pr.line_note_enabled
    into prd from public.products pr where pr.id = p_product;
  if not found or not prd.active then return jsonb_build_object('ok', false, 'error', 'This item is no longer available'); end if;
  nm := prd.name;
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

  -- price every pick (per-size price when the group uses one and a size is chosen), then mark the free ones
  with px as (
    select x.o, x.p, x.i, it.name as iname, it.position as ipos, it.included, og.id as gid, og.name as gname, og.position as gpos, og.free_rule,
           l.position as lpos, coalesce(l.free_picks_override, og.free_picks) as nfree,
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
      from px)
  select coalesce(jsonb_agg(jsonb_build_object('group_id', gid, 'group', gname, 'option_id', o, 'option', iname, 'placement', p,
           'list_price_xcd', list_price, 'price_xcd', case when free then 0 else list_price end, 'free', free) order by lpos, gpos, gname, i), '[]'::jsonb),
         coalesce(sum(case when free then 0 else list_price end), 0),
         coalesce(jsonb_agg(jsonb_build_object('option_id', o, 'placement', p) order by lpos, gpos, gname, i), '[]'::jsonb),
         string_agg(o::text || ':' || p, ',' order by lpos, gpos, gname, case when free_rule = 'first' then i else 0 end, o::text, p)
    into snap, optsum, inp, keytxt
    from rk;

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
revoke all on function public._opt_price(uuid, jsonb, text) from public, anon, authenticated;

-- public: price a configuration (the configurator shows this answer; checkout prices again on its own)
create or replace function public.price_configured_item(p_product uuid, p_selections jsonb default null, p_note text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r jsonb;
begin
  r := public._opt_price(p_product, p_selections, p_note);
  return r - 'key';
end $$;
revoke all on function public.price_configured_item(uuid, jsonb, text) from public;
grant execute on function public.price_configured_item(uuid, jsonb, text) to anon, authenticated;

-- deal hook: the deals phase (B10) fills this in. Until then there are no deals. Returns {"amount": EC$, "label": text}.
create or replace function public._deal_discount(p_vendor uuid, p_lines jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  return jsonb_build_object('amount', 0, 'label', null);
end $$;
revoke all on function public._deal_discount(uuid, jsonb) from public, anon, authenticated;

-- =====================================================================================================
-- 3. Reading options: public builder data, a shop summary, and the vendor's own setup
-- =====================================================================================================
create or replace function public._opt_group_json(p_group uuid, p_product uuid, p_all boolean) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', og.id, 'name', og.name, 'required', og.required, 'min_picks', og.min_picks, 'max_picks', og.max_picks,
    'free_picks', coalesce(l.free_picks_override, og.free_picks), 'group_free_picks', og.free_picks, 'free_picks_override', l.free_picks_override,
    'free_rule', og.free_rule, 'allow_half', og.allow_half, 'is_size', og.is_size, 'price_mode', og.price_mode, 'position', og.position,
    'active', og.active,
    'options', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'name', it.name, 'price_xcd', it.price_xcd, 'included', it.included,
        'sold_out', it.sold_out, 'active', it.active, 'position', it.position,
        'size_prices', coalesce((select jsonb_object_agg(sp.size_option_id, sp.price_xcd) from public.option_item_size_prices sp where sp.option_id = it.id), '{}'::jsonb))
        order by it.position, it.name)
      from public.option_items it where it.group_id = og.id and (p_all or it.active)), '[]'::jsonb))
    from public.option_groups og
    left join public.product_option_groups l on l.group_id = og.id and l.product_id = p_product
   where og.id = p_group;
$$;
revoke all on function public._opt_group_json(uuid, uuid, boolean) from public, anon, authenticated;

-- everything the configurator needs for one product (anyone may read an active product)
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
    'start_price_xcd', case when (fr->>'ok')::boolean then (fr->>'unit_price_xcd')::numeric end,
    'start_summary', case when (fr->>'ok')::boolean then fr->>'summary' end,
    'groups', gs);
end $$;
revoke all on function public.product_options(uuid) from public;
grant execute on function public.product_options(uuid) to anon, authenticated;

-- for shop pages: which products have options, their starting price and preset kind (one call per shop)
create or replace function public.shop_option_products(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare live text := public._template_live(p_vendor);
begin
  return coalesce((select jsonb_object_agg(p.id, jsonb_build_object('preset_mode', p.preset_mode, 'orderable', live is not null,
      'start_price_xcd', case when live is not null then (select case when (r->>'ok')::boolean then (r->>'unit_price_xcd')::numeric end from (select public._opt_price(p.id, null, null) r) z) end,
      'line_note_enabled', p.line_note_enabled))
    from public.products p where p.vendor_id = p_vendor and p.active and p.has_options), '{}'::jsonb);
end $$;
revoke all on function public.shop_option_products(uuid) from public;
grant execute on function public.shop_option_products(uuid) to anon, authenticated;

-- the shop's own setup screen (owner, sub-admin and staff can look; only products_edit can change)
create or replace function public.vendor_option_setup(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'products_view') then raise exception 'Only the shop team can see item options'; end if;
  return jsonb_build_object('template_live', public._template_live(p_vendor), 'can_edit', public.vendor_perm(p_vendor, 'products_edit'),
    'groups', coalesce((select jsonb_agg(public._opt_group_json(og.id, null, true) order by og.active desc, og.position, og.name)
                          from public.option_groups og where og.vendor_id = p_vendor), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price_xcd', p.price_xcd, 'active', p.active,
        'has_options', p.has_options, 'preset_mode', p.preset_mode, 'preset_defaults', p.preset_defaults, 'line_note_enabled', p.line_note_enabled,
        'links', coalesce((select jsonb_agg(jsonb_build_object('group_id', l.group_id, 'position', l.position, 'free_picks_override', l.free_picks_override)
                             order by l.position) from public.product_option_groups l where l.product_id = p.id), '[]'::jsonb)) order by p.name)
      from public.products p where p.vendor_id = p_vendor), '[]'::jsonb));
end $$;
revoke all on function public.vendor_option_setup(uuid) from public, anon;
grant execute on function public.vendor_option_setup(uuid) to authenticated;

-- =====================================================================================================
-- 4. Writing options (owner and sub-admin: products_edit; only while the shop's template is live)
-- =====================================================================================================
create or replace function public._opt_editor(p_vendor uuid, p_need_live boolean) returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if p_vendor is null or not public.vendor_perm(p_vendor, 'products_edit') then
    raise exception 'Only the shop owner or a sub-admin can change item options'; end if;
  if p_need_live and public._template_live(p_vendor) is null then
    raise exception 'Item options are a storefront template tool. They can be set up while the shop''s template is live.'; end if;
end $$;
revoke all on function public._opt_editor(uuid, boolean) from public, anon, authenticated;

-- has_options follows the product's links to active groups
create or replace function public._opt_refresh(p_vendor uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform set_config('cc.opt_internal', '1', true);
  update public.products p set has_options = exists (select 1 from public.product_option_groups l join public.option_groups og on og.id = l.group_id
                                                       where l.product_id = p.id and og.active)
   where p.vendor_id = p_vendor
     and p.has_options is distinct from exists (select 1 from public.product_option_groups l join public.option_groups og on og.id = l.group_id
                                                 where l.product_id = p.id and og.active);
  perform set_config('cc.opt_internal', '', true);
end $$;
revoke all on function public._opt_refresh(uuid) from public, anon, authenticated;

-- money from JSON: 0 to 10000, at most two decimals
create or replace function public._opt_money(v jsonb, p_what text) returns numeric
language plpgsql immutable set search_path = public, pg_temp as $$
declare n numeric;
begin
  if v is null or jsonb_typeof(v) = 'null' then return 0; end if;
  begin n := (v #>> '{}')::numeric; exception when others then raise exception 'Enter a price for %', p_what; end;
  if n < 0 or n > 10000 or n <> round(n, 2) then raise exception 'Prices for % must be EC$0 to EC$10,000 with at most two decimals', p_what; end if;
  return n;
end $$;
revoke all on function public._opt_money(jsonb, text) from public, anon, authenticated;

-- save one option group with its options. p: {id?, name, required, min_picks, max_picks, free_picks, free_rule, allow_half, is_size,
--   price_mode, position, active, options:[{id?, name, price_xcd, included, sold_out, active, size_prices:{size_option_id: price}}]}
-- Options left out of the list are archived (kept, so past orders and settings stay intact), never deleted.
create or replace function public.vendor_option_group_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare gid uuid; g public.option_groups; nm text; req boolean; mn int; mx int; fr int; rule text; half boolean; isz boolean; pm text;
  e jsonb; oid uuid; onm text; keep uuid[] := '{}'; i int := 0; names text[] := '{}'; k text; v jsonb; sid uuid; isnew boolean := false;
begin
  perform public._opt_editor(p_vendor, true);
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Nothing to save'; end if;
  begin gid := nullif(p->>'id', '')::uuid; exception when others then raise exception 'Unknown option group'; end;
  if gid is not null then
    select * into g from public.option_groups where id = gid and vendor_id = p_vendor;
    if not found then raise exception 'That option group belongs to another shop'; end if;
  end if;
  nm := btrim(coalesce(p->>'name', ''));
  if char_length(nm) < 1 or char_length(nm) > 60 then raise exception 'Group names must be 1 to 60 characters'; end if;
  if exists (select 1 from public.option_groups x where x.vendor_id = p_vendor and x.active and lower(x.name) = lower(nm) and x.id is distinct from gid) then
    raise exception 'You already have an option group called "%"', nm; end if;
  begin
    req := coalesce((p->>'required')::boolean, false); half := coalesce((p->>'allow_half')::boolean, false); isz := coalesce((p->>'is_size')::boolean, false);
    mn := coalesce((p->>'min_picks')::int, 0); mx := coalesce((p->>'max_picks')::int, 1); fr := coalesce((p->>'free_picks')::int, 0);
  exception when others then raise exception 'Check the group settings'; end;
  rule := coalesce(nullif(p->>'free_rule', ''), 'cheapest'); pm := coalesce(nullif(p->>'price_mode', ''), 'flat');
  if rule not in ('cheapest','first','included') then raise exception 'Free picks: choose cheapest, first chosen or marked as included'; end if;
  if pm not in ('flat','per_size') then raise exception 'Prices: choose one price for every size, or a price per size'; end if;
  if mx < 1 or mx > 30 then raise exception 'Most picks must be 1 to 30'; end if;
  if mn < 0 or mn > mx then raise exception 'Fewest picks must be 0 to %', mx; end if;
  if req and mn < 1 then mn := 1; end if;
  if fr < 0 or fr > 30 then raise exception 'Free picks must be 0 to 30'; end if;
  if isz then
    if mx <> 1 then raise exception 'A size group allows exactly one choice'; end if;
    if half then raise exception 'A size group cannot be split into halves'; end if;
    if pm <> 'flat' then raise exception 'A size group has one price per size'; end if;
  end if;
  if jsonb_typeof(coalesce(p->'options', '[]'::jsonb)) <> 'array' then raise exception 'Options must be a list'; end if;
  if jsonb_array_length(coalesce(p->'options', '[]'::jsonb)) > 40 then raise exception 'Up to 40 options in a group'; end if;
  if gid is null and (select count(*) from public.option_groups where vendor_id = p_vendor) >= 60 then raise exception 'A shop can have up to 60 option groups'; end if;

  if gid is null then
    insert into public.option_groups(vendor_id, name, required, min_picks, max_picks, free_picks, free_rule, allow_half, is_size, price_mode, position, active)
    values (p_vendor, nm, req, mn, mx, fr, rule, half, isz, pm, coalesce((p->>'position')::int, 0), coalesce((p->>'active')::boolean, true))
    returning id into gid;
    isnew := true;
  else
    update public.option_groups set name = nm, required = req, min_picks = mn, max_picks = mx, free_picks = fr, free_rule = rule, allow_half = half,
           is_size = isz, price_mode = pm, position = coalesce((p->>'position')::int, position), active = coalesce((p->>'active')::boolean, active), updated_at = now()
     where id = gid and vendor_id = p_vendor;
  end if;
  -- one size group per product
  if isz and exists (select 1 from public.product_option_groups l join public.product_option_groups l2 on l2.product_id = l.product_id and l2.group_id <> l.group_id
                       join public.option_groups o2 on o2.id = l2.group_id and o2.is_size and o2.active where l.group_id = gid) then
    raise exception 'A product can have only one size group, and a product using this group already has one'; end if;

  for e in select * from jsonb_array_elements(coalesce(p->'options', '[]'::jsonb)) loop
    i := i + 1;
    onm := btrim(coalesce(e->>'name', ''));
    if char_length(onm) < 1 or char_length(onm) > 60 then raise exception 'Option names must be 1 to 60 characters'; end if;
    if lower(onm) = any(names) then raise exception 'Two options in "%" are called "%"', nm, onm; end if;
    names := names || lower(onm);
    begin oid := nullif(e->>'id', '')::uuid; exception when others then oid := null; end;
    if oid is not null and not exists (select 1 from public.option_items where id = oid and group_id = gid) then
      raise exception 'That option belongs to another group'; end if;
    if oid is null then
      insert into public.option_items(group_id, vendor_id, name, price_xcd, included, sold_out, active, position)
      values (gid, p_vendor, onm, public._opt_money(e->'price_xcd', onm), coalesce((e->>'included')::boolean, false),
              coalesce((e->>'sold_out')::boolean, false), coalesce((e->>'active')::boolean, true), i)
      returning id into oid;
    else
      update public.option_items set name = onm, price_xcd = public._opt_money(e->'price_xcd', onm), included = coalesce((e->>'included')::boolean, false),
             sold_out = coalesce((e->>'sold_out')::boolean, false), active = coalesce((e->>'active')::boolean, true), position = i, updated_at = now()
       where id = oid and group_id = gid;
    end if;
    keep := keep || oid;
    -- per-size prices (only for groups priced per size); a size missing from the grid uses the option's flat price
    delete from public.option_item_size_prices where option_id = oid;
    if pm = 'per_size' and jsonb_typeof(e->'size_prices') = 'object' then
      for k, v in select * from jsonb_each(e->'size_prices') loop
        if v is null or jsonb_typeof(v) = 'null' or (v #>> '{}') = '' then continue; end if;
        begin sid := k::uuid; exception when others then raise exception 'Unknown size in the price grid'; end;
        if not exists (select 1 from public.option_items si join public.option_groups sg on sg.id = si.group_id
                        where si.id = sid and sg.vendor_id = p_vendor and sg.is_size) then
          raise exception 'The price grid uses a size from another shop or a group that is not a size group'; end if;
        insert into public.option_item_size_prices(option_id, size_option_id, price_xcd) values (oid, sid, public._opt_money(v, onm || ' (per size)'));
      end loop;
    end if;
  end loop;
  update public.option_items set active = false, updated_at = now() where group_id = gid and active and not (id = any(keep));
  perform public._opt_refresh(p_vendor);
  perform public._audit(p_vendor, case when isnew then 'option_group_created' else 'option_group_saved' end, null,
                        jsonb_build_object('group_id', gid, 'name', nm, 'options', i));
  return public._opt_group_json(gid, null, true);
end $$;
revoke all on function public.vendor_option_group_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_option_group_save(uuid, jsonb) to authenticated;

-- archive or restore a whole group (kept, never deleted)
create or replace function public.vendor_option_group_set_active(p_vendor uuid, p_group uuid, p_active boolean) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._opt_editor(p_vendor, coalesce(p_active, false));
  if not exists (select 1 from public.option_groups where id = p_group and vendor_id = p_vendor) then raise exception 'That option group belongs to another shop'; end if;
  if p_active and exists (select 1 from public.option_groups g where g.id = p_group and g.is_size)
     and exists (select 1 from public.product_option_groups l join public.product_option_groups l2 on l2.product_id = l.product_id and l2.group_id <> l.group_id
                   join public.option_groups o2 on o2.id = l2.group_id and o2.is_size and o2.active where l.group_id = p_group) then
    raise exception 'A product can have only one size group, and a product using this group already has one'; end if;
  update public.option_groups set active = coalesce(p_active, false), updated_at = now() where id = p_group and vendor_id = p_vendor;
  perform public._opt_refresh(p_vendor);
  perform public._audit(p_vendor, case when p_active then 'option_group_restored' else 'option_group_archived' end, null, jsonb_build_object('group_id', p_group));
  return public._opt_group_json(p_group, null, true);
end $$;
revoke all on function public.vendor_option_group_set_active(uuid, uuid, boolean) from public, anon;
grant execute on function public.vendor_option_group_set_active(uuid, uuid, boolean) to authenticated;

-- the sold out button for one option (works even while the template is paused, so a vendor can always stop sales)
create or replace function public.vendor_option_sold_out(p_vendor uuid, p_option uuid, p_sold_out boolean) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._opt_editor(p_vendor, false);
  if not exists (select 1 from public.option_items where id = p_option and vendor_id = p_vendor) then raise exception 'That option belongs to another shop'; end if;
  update public.option_items set sold_out = coalesce(p_sold_out, false), updated_at = now() where id = p_option and vendor_id = p_vendor;
  perform public._audit(p_vendor, 'option_sold_out', null, jsonb_build_object('option_id', p_option, 'sold_out', coalesce(p_sold_out, false)));
  return (select jsonb_build_object('id', id, 'name', name, 'sold_out', sold_out) from public.option_items where id = p_option);
end $$;
revoke all on function public.vendor_option_sold_out(uuid, uuid, boolean) from public, anon;
grant execute on function public.vendor_option_sold_out(uuid, uuid, boolean) to authenticated;

-- attach groups to a product and set its preset. p: {groups:[{group_id, free_picks_override}], preset_mode, preset_defaults, line_note_enabled}
-- The product stays ONE product for the plan limit, however many groups and options it has.
create or replace function public.vendor_product_options_save(p_vendor uuid, p_product uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare e jsonb; gid uuid; keep uuid[] := '{}'; i int := 0; fo int; pm text; dflt jsonb; note boolean; r jsonb; nsize int;
begin
  perform public._opt_editor(p_vendor, true);
  if not exists (select 1 from public.products where id = p_product and vendor_id = p_vendor) then raise exception 'That product belongs to another shop'; end if;
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Nothing to save'; end if;
  if jsonb_typeof(coalesce(p->'groups', '[]'::jsonb)) <> 'array' then raise exception 'Groups must be a list'; end if;
  if jsonb_array_length(coalesce(p->'groups', '[]'::jsonb)) > 15 then raise exception 'Up to 15 option groups on one product'; end if;
  pm := coalesce(nullif(p->>'preset_mode', ''), 'none');
  if pm not in ('none','editable','locked') then raise exception 'Preset: choose none, editable or locked'; end if;
  dflt := case when pm = 'none' then null else coalesce(p->'preset_defaults', '[]'::jsonb) end;
  if dflt is not null and (jsonb_typeof(dflt) <> 'array' or jsonb_array_length(dflt) > 60) then raise exception 'Check the preset choices'; end if;
  begin note := coalesce((p->>'line_note_enabled')::boolean, false); exception when others then raise exception 'Check the special instructions switch'; end;
  for e in select * from jsonb_array_elements(coalesce(p->'groups', '[]'::jsonb)) loop
    begin gid := coalesce(e->>'group_id', e #>> '{}')::uuid; fo := (e->>'free_picks_override')::int; exception when others then raise exception 'Check the groups on this product'; end;
    if not exists (select 1 from public.option_groups where id = gid and vendor_id = p_vendor and active) then
      raise exception 'That option group belongs to another shop or is archived'; end if;
    if gid = any(keep) then raise exception 'A group is listed twice'; end if;
    if fo is not null and (fo < 0 or fo > 30) then raise exception 'Free picks must be 0 to 30'; end if;
    keep := keep || gid;
  end loop;
  select count(*) into nsize from public.option_groups where id = any(keep) and is_size;
  if nsize > 1 then raise exception 'A product can have only one size group'; end if;
  if pm <> 'none' and cardinality(keep) = 0 then raise exception 'A preset needs at least one option group'; end if;
  delete from public.product_option_groups where product_id = p_product and vendor_id = p_vendor and not (group_id = any(keep));
  for e in select * from jsonb_array_elements(coalesce(p->'groups', '[]'::jsonb)) loop
    i := i + 1; gid := coalesce(e->>'group_id', e #>> '{}')::uuid; fo := (e->>'free_picks_override')::int;
    insert into public.product_option_groups(product_id, group_id, vendor_id, position, free_picks_override) values (p_product, gid, p_vendor, i, fo)
    on conflict (product_id, group_id) do update set position = excluded.position, free_picks_override = excluded.free_picks_override;
  end loop;
  perform set_config('cc.opt_internal', '1', true);
  update public.products set preset_mode = pm, preset_defaults = dflt, line_note_enabled = note where id = p_product and vendor_id = p_vendor;
  perform set_config('cc.opt_internal', '', true);
  perform public._opt_refresh(p_vendor);
  -- the preset's own choices must be a valid order (checked as the customer would see it)
  if pm <> 'none' then
    r := public._opt_price(p_product, null, null);
    if not (r->>'ok')::boolean then raise exception 'The preset choices are not valid: %', r->>'error'; end if;
    perform set_config('cc.opt_internal', '1', true);
    update public.products set preset_defaults = r->'input' where id = p_product and vendor_id = p_vendor;
    perform set_config('cc.opt_internal', '', true);
  end if;
  perform public._audit(p_vendor, 'product_options_saved', null, jsonb_build_object('product_id', p_product, 'groups', cardinality(keep), 'preset_mode', pm));
  return (select jsonb_build_object('id', id, 'has_options', has_options, 'preset_mode', preset_mode, 'preset_defaults', preset_defaults,
            'line_note_enabled', line_note_enabled) from public.products where id = p_product);
end $$;
revoke all on function public.vendor_product_options_save(uuid, uuid, jsonb) from public, anon;
grant execute on function public.vendor_product_options_save(uuid, uuid, jsonb) to authenticated;

-- =====================================================================================================
-- 5. Cart lines priced on the server (shared by the checkout preview, the code check and the account cart)
-- =====================================================================================================
-- Same cart shapes as place_order: [{product_id, quantity, selections?, note?}] or {"<product uuid>": qty}.
-- Lenient: bad rows are skipped, missing or inactive products are left out, lines with invalid choices come back with ok=false and
-- the reason (they are flagged, never silently priced). Identical lines merge (quantity capped at 99).
create or replace function public._cart_priced(p_cart jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare el jsonb; k text; v jsonb; pid uuid; q int; sel jsonb; nt text; pr jsonb; raw jsonb := '[]'::jsonb; outm jsonb := '{}'::jsonb;
  mk text; key text; vid uuid; cur jsonb;
begin
  if p_cart is null then return '[]'::jsonb; end if;
  if jsonb_typeof(p_cart) = 'array' then
    for el in select * from jsonb_array_elements(p_cart) loop
      if jsonb_typeof(el) <> 'object' then continue; end if;
      begin pid := (el->>'product_id')::uuid; q := coalesce(el->>'quantity', el->>'qty')::int; exception when others then continue; end;
      if pid is null or q is null or q < 1 or q > 999 then continue; end if;
      sel := case when el ? 'selections' and jsonb_typeof(el->'selections') <> 'null' then el->'selections' end;
      nt := case when jsonb_typeof(el->'note') = 'string' then el->>'note' end;
      raw := raw || jsonb_build_array(jsonb_build_object('product_id', pid, 'qty', least(q, 99), 'sel', sel, 'note', nt));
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
    pr := public._opt_price(pid, case when jsonb_typeof(el->'sel') = 'null' then null else el->'sel' end, el->>'note');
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
        'configured', coalesce((pr->>'configured')::boolean, el->'sel' is not null and jsonb_typeof(el->'sel') <> 'null')));
    end if;
  end loop;
  return coalesce((select jsonb_agg(value || jsonb_build_object('line_total_xcd',
           case when (value->>'ok')::boolean then round((value->>'unit_price_xcd')::numeric * (value->>'qty')::int, 2) end)) from jsonb_each(outm)), '[]'::jsonb);
end $$;
revoke all on function public._cart_priced(jsonb) from public, anon, authenticated;

-- how many EC$ of this cart belong to one vendor (valid lines, server prices). Used by check_campaign_code and place_order_with_code.
create or replace function public._cart_vendor_subtotal(p_cart jsonb, p_vendor uuid) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum((x->>'line_total_xcd')::numeric), 0) from jsonb_array_elements(public._cart_priced(p_cart)) x
   where (x->>'vendor_id')::uuid = p_vendor and (x->>'ok')::boolean;
$$;
revoke all on function public._cart_vendor_subtotal(jsonb, uuid) from public, anon, authenticated;

-- =====================================================================================================
-- 6. Orders: deals vs campaign codes (never both), configured lines and snapshots
-- =====================================================================================================
-- Same as standard_analytics.sql, plus: when a deal applies (setting cc.deal, set by place_order) the order keeps whichever of the
-- deal or the code saves the customer more. A deal that wins leaves the code unused (campaign_id stays empty).
create or replace function public.orders_apply_campaign_tax() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare cid uuid; c public.campaigns; d numeric := 0; ts record; dj jsonb; dl numeric := 0; codeok boolean := false;
begin
  begin cid := nullif(current_setting('cc.campaign_id', true), '')::uuid; exception when others then cid := null; end;
  begin dj := nullif(current_setting('cc.deal', true), '')::jsonb; exception when others then dj := null; end;
  if dj is not null and jsonb_typeof(dj) = 'object' and (dj->>'vendor_id') = new.vendor_id::text then
    dl := least(greatest(coalesce((dj->>'amount')::numeric, 0), 0), new.subtotal_xcd);
  end if;
  if cid is not null then
    select * into c from public.campaigns where id = cid;
    if found and c.vendor_id = new.vendor_id then
      codeok := true;
      d := least(case when c.discount_pct is null then 0 else round(new.subtotal_xcd * c.discount_pct / 100, 2) end, new.subtotal_xcd);
    end if;
  end if;
  if dl > 0 and dl >= d then
    new.discount_xcd := round(dl, 2);
    new.total_xcd := greatest(0, new.total_xcd - new.discount_xcd);
    new.discount_source := 'deal'; new.discount_label := left(coalesce(dj->>'label', 'Deal'), 120);
  elsif codeok then
    new.discount_xcd := d;
    new.total_xcd := greatest(0, new.total_xcd - new.discount_xcd);
    new.campaign_id := c.id;
    new.discount_source := 'code'; new.discount_label := c.code;
  end if;
  if new.tax_rate_pct is null then
    select s.tax_rate_pct, s.tax_inclusive into ts from public.vendor_tax_settings s where s.vendor_id = new.vendor_id and s.tax_rate_pct is not null;
    if found then new.tax_rate_pct := ts.tax_rate_pct; new.tax_inclusive := ts.tax_inclusive; end if;
  end if;
  return new;
end $$;
revoke all on function public.orders_apply_campaign_tax() from public, anon, authenticated;
drop trigger if exists trg_orders_apply_campaign_tax on public.orders;
create trigger trg_orders_apply_campaign_tax before insert on public.orders
  for each row execute function public.orders_apply_campaign_tax();

-- place_order(): same rules as tax_delivery.sql (all or nothing, prices from the server, one order per vendor, stock, suspension,
-- closed-shop and campaign triggers still apply) PLUS configured lines. Cart shapes: {"<product uuid>": qty} or
-- [{product_id, quantity, selections?, note?}]. Each line is priced by _opt_price only; a line the server cannot price stops the order
-- with the reason. Identical lines merge; the same product with different choices stays separate lines.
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
  el jsonb; k text; v jsonb; pid uuid; q integer; sel jsonb; lnote text; raw jsonb := '[]'::jsonb; pr jsonb; nraw int;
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
      raw := raw || jsonb_build_array(jsonb_build_object('p', pid, 'q', q, 's', sel, 'n', lnote));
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
    summary text, snap jsonb, note text, primary key (product_id, line_key)) on commit drop;
  delete from _cart_lines_v2 where true;
  for el in select * from jsonb_array_elements(raw) loop
    pr := public._opt_price((el->>'p')::uuid, case when jsonb_typeof(el->'s') = 'array' then el->'s' end, el->>'n');
    if not (pr->>'ok')::boolean then raise exception '%', pr->>'error'; end if;
    insert into _cart_lines_v2 values ((el->>'p')::uuid, pr->>'key', (el->>'q')::int, (pr->>'unit_price_xcd')::numeric,
        (pr->>'base_price_xcd')::numeric, (pr->>'options_price_xcd')::numeric, pr->>'summary',
        case when jsonb_typeof(pr->'selections') = 'array' then pr->'selections' end, pr->>'note')
    on conflict (product_id, line_key) do update set qty = least(99, _cart_lines_v2.qty + excluded.qty);
  end loop;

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
                                   base_price_xcd, options_price_xcd, selections, options_summary, line_note, config_key)
    select oid, p.id, p.name, c.unit, c.qty, round(c.unit * c.qty, 2),
           c.base, c.optp, c.snap, c.summary, c.note, nullif(c.line_key, '')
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

-- Server-side preview of what place_order_plan will do (display only; place_order recomputes everything).
-- Adds to the v1.5 answer: per-line server prices and summaries ("lines"), lines that cannot be ordered ("line_errors"),
-- and which discount applies: a deal or the code, whichever saves more, never both ("discount_source", "discount_note").
create or replace function public.checkout_quote(p_cart jsonb, p_plan jsonb, p_campaign_code text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare uid uuid := auth.uid(); vid uuid; vname text; sub numeric; disc numeric; ful text; area text; m jsonb; c public.campaigns; cr jsonb;
  outl jsonb := '[]'::jsonb; grand numeric := 0; cerr text; cid uuid; code text := nullif(btrim(coalesce(p_campaign_code, '')), ''); rw jsonb;
  lines jsonb; vl jsonb; dj jsonb; dl numeric; cd numeric; codeon boolean; src text; dnote text; nerr int; anyerr int := 0;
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
    rw := jsonb_build_object('vendor_id', vid, 'vendor_name', vname, 'fulfilment', ful, 'subtotal_xcd', sub, 'discount_xcd', disc,
            'discount_source', src, 'discount_label', case src when 'deal' then coalesce(dj->>'label', 'Deal') when 'code' then c.code end,
            'discount_note', dnote, 'deal_xcd', dl, 'code_discount_xcd', cd, 'line_errors', nerr,
            'lines', (select coalesce(jsonb_agg(jsonb_build_object('product_id', x->'product_id', 'name', x->'name', 'key', x->'key', 'qty', x->'qty',
                        'unit_price_xcd', x->'unit_price_xcd', 'line_total_xcd', x->'line_total_xcd', 'summary', x->'summary', 'note', x->'note',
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
end $$;
revoke all on function public.checkout_quote(jsonb, jsonb, text) from public, anon;
grant execute on function public.checkout_quote(jsonb, jsonb, text) to authenticated;

-- =====================================================================================================
-- 7. Account cart: a line id per line (careful migration of the live v1.21 cart)
-- =====================================================================================================
-- Existing rows become plain lines (no selections, config_key ''), so nobody's cart changes. Plain lines keep working through the
-- v1.21 RPCs (cart_get / cart_set / cart_replace / cart_merge / cart_remove), which now only touch plain lines. Configured lines use the
-- new line RPCs below. Two identical configurations merge into one line; different ones stay separate.
alter table public.account_carts add column if not exists line_id uuid not null default gen_random_uuid();
alter table public.account_carts add column if not exists config_key text not null default '';
alter table public.account_carts add column if not exists selections jsonb;
alter table public.account_carts add column if not exists line_note text;
alter table public.account_carts add column if not exists created_at timestamptz not null default now();
alter table public.account_carts drop constraint if exists account_carts_line_note_ck;
alter table public.account_carts add constraint account_carts_line_note_ck check (line_note is null or char_length(line_note) <= 200);
alter table public.account_carts drop constraint if exists account_carts_selections_ck;
alter table public.account_carts add constraint account_carts_selections_ck check (selections is null or (jsonb_typeof(selections) = 'array' and jsonb_array_length(selections) <= 60));
do $$
begin
  if exists (select 1 from pg_constraint where conrelid = 'public.account_carts'::regclass and contype = 'p'
               and pg_get_constraintdef(oid) <> 'PRIMARY KEY (line_id)') then
    execute (select format('alter table public.account_carts drop constraint %I', conname) from pg_constraint
              where conrelid = 'public.account_carts'::regclass and contype = 'p');
  end if;
  if not exists (select 1 from pg_constraint where conrelid = 'public.account_carts'::regclass and contype = 'p') then
    alter table public.account_carts add constraint account_carts_pkey primary key (line_id);
  end if;
end $$;
create unique index if not exists account_carts_line_uq on public.account_carts(user_id, product_id, config_key);
create index if not exists account_carts_product_idx on public.account_carts(product_id);

-- plain lines only, as the v1.21 clients expect: {"<product uuid>": qty}
create or replace function public._cart_dump(p_user uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform public._cart_prune(p_user);
  return coalesce((select jsonb_object_agg(product_id::text, qty) from public.account_carts where user_id = p_user and config_key = ''), '{}'::jsonb);
end;
$$;

create or replace function public.cart_set(p_product uuid, p_qty int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare u uuid; q int;
begin
  u := auth.uid();
  if u is null then raise exception 'Please log in'; end if;
  q := public._cart_clamp(p_product, p_qty);
  if q = 0 then
    delete from public.account_carts where user_id = u and product_id = p_product and config_key = '';
  else
    insert into public.account_carts(user_id, product_id, qty, updated_at, config_key)
    values (u, p_product, q, now(), '')
    on conflict (user_id, product_id, config_key) do update set qty = excluded.qty, updated_at = now();
  end if;
  return public._cart_dump(u);
end;
$$;

create or replace function public.cart_replace(p_cart jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare u uuid; r record; q int;
begin
  u := auth.uid();
  if u is null then raise exception 'Please log in'; end if;
  delete from public.account_carts where user_id = u and config_key = '';
  for r in select * from public._cart_parse(p_cart) loop
    q := public._cart_clamp(r.product_id, r.qty);
    if q > 0 then
      insert into public.account_carts(user_id, product_id, qty, updated_at, config_key)
      values (u, r.product_id, q, now(), '')
      on conflict (user_id, product_id, config_key) do update set qty = excluded.qty, updated_at = now();
    end if;
  end loop;
  return public._cart_dump(u);
end;
$$;

create or replace function public.cart_merge(p_cart jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare u uuid; r record; q int; cur int;
begin
  u := auth.uid();
  if u is null then raise exception 'Please log in'; end if;
  for r in select * from public._cart_parse(p_cart) loop
    select qty into cur from public.account_carts where user_id = u and product_id = r.product_id and config_key = '';
    q := public._cart_clamp(r.product_id, coalesce(cur, 0) + coalesce(r.qty, 0));
    if q = 0 then
      delete from public.account_carts where user_id = u and product_id = r.product_id and config_key = '';
    else
      insert into public.account_carts(user_id, product_id, qty, updated_at, config_key)
      values (u, r.product_id, q, now(), '')
      on conflict (user_id, product_id, config_key) do update set qty = excluded.qty, updated_at = now();
    end if;
    cur := null;
  end loop;
  return public._cart_dump(u);
end;
$$;

create or replace function public.cart_remove(p_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare u uuid;
begin
  u := auth.uid();
  if u is null then raise exception 'Please log in'; end if;
  if p_ids is not null then
    delete from public.account_carts where user_id = u and product_id = any(p_ids) and config_key = '';
  end if;
  return public._cart_dump(u);
end;
$$;

-- every line with its server price and summary. A line whose choices no longer work is flagged (ok=false, problem), not dropped.
create or replace function public._cart_lines_json(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._cart_prune(p_user);
  return coalesce((select jsonb_agg(jsonb_build_object('line_id', a.line_id, 'product_id', a.product_id, 'qty', a.qty, 'configured', a.config_key <> '',
      'selections', a.selections, 'note', a.line_note, 'ok', (r->>'ok')::boolean, 'problem', r->>'error',
      'unit_price_xcd', r->'unit_price_xcd', 'summary', r->'summary', 'name', p.name) order by a.created_at, a.line_id)
    from public.account_carts a join public.products p on p.id = a.product_id
    cross join lateral (select public._opt_price(a.product_id, case when a.config_key = '' then null else coalesce(a.selections, '[]'::jsonb) end, a.line_note) r) z
   where a.user_id = p_user), '[]'::jsonb);
end $$;
revoke all on function public._cart_lines_json(uuid) from public, anon, authenticated;

-- write one line (merging into an identical one). Strict: the choices must price, or the reason is raised.
create or replace function public._cart_put_line(p_user uuid, p_product uuid, p_qty int, p_sel jsonb, p_note text, p_add boolean, p_strict boolean) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare pr jsonb; key text; sel jsonb; nt text; q int; cur int; lid uuid;
begin
  q := public._cart_clamp(p_product, p_qty);
  if q = 0 then
    if p_strict then raise exception 'This item is not available in that quantity'; end if;
    return null;
  end if;
  pr := public._opt_price(p_product, case when p_sel is null or jsonb_typeof(p_sel) = 'null' then null else p_sel end, p_note);
  if (pr->>'ok')::boolean then
    key := pr->>'key'; sel := case when key = '' then null else coalesce(pr->'input', '[]'::jsonb) end; nt := pr->>'note';
  else
    if p_strict then raise exception '%', pr->>'error'; end if;
    -- keep the customer's line so they can fix it (flagged on read); only well-formed lists are kept
    if p_sel is null or jsonb_typeof(p_sel) <> 'array' or jsonb_array_length(p_sel) > 60 or char_length(p_sel::text) > 6000 then return null; end if;
    nt := left(nullif(btrim(coalesce(p_note, '')), ''), 200); sel := p_sel;
    key := 'x' || md5(p_sel::text || '|' || coalesce(nt, ''));
  end if;
  select qty, line_id into cur, lid from public.account_carts where user_id = p_user and product_id = p_product and config_key = key;
  if found then
    q := public._cart_clamp(p_product, case when p_add then cur + q else q end);
    update public.account_carts set qty = greatest(q, 1), updated_at = now() where line_id = lid;
    return lid;
  end if;
  if (select count(*) from public.account_carts where user_id = p_user) >= 50 then
    if p_strict then raise exception 'Your cart is full (50 lines). Check out or remove something first.'; end if;
    return null;
  end if;
  insert into public.account_carts(user_id, product_id, qty, config_key, selections, line_note, updated_at)
  values (p_user, p_product, q, key, sel, nt, now()) returning line_id into lid;
  return lid;
end $$;
revoke all on function public._cart_put_line(uuid, uuid, int, jsonb, text, boolean, boolean) from public, anon, authenticated;

create or replace function public.cart_lines() returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  return public._cart_lines_json(auth.uid());
end $$;

-- add a configured line (or a plain one when the product has no options and no note)
create or replace function public.cart_add_line(p_product uuid, p_qty int, p_selections jsonb default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  perform public._cart_put_line(auth.uid(), p_product, p_qty, p_selections, p_note, true, true);
  return public._cart_lines_json(auth.uid());
end $$;

-- change a line: quantity only (p_selections null and p_reconfigure false), or new choices / note (Edit in the cart).
-- New choices that match another line merge into it.
create or replace function public.cart_update_line(p_line uuid, p_qty int, p_selections jsonb default null, p_note text default null,
  p_reconfigure boolean default false) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); a public.account_carts; lid uuid;
begin
  if u is null then raise exception 'Please log in'; end if;
  select * into a from public.account_carts where line_id = p_line and user_id = u;
  if not found then raise exception 'That cart line is no longer there'; end if;
  if coalesce(p_qty, 0) <= 0 then
    delete from public.account_carts where line_id = p_line and user_id = u;
    return public._cart_lines_json(u);
  end if;
  if not coalesce(p_reconfigure, false) then
    update public.account_carts set qty = greatest(1, public._cart_clamp(a.product_id, p_qty)), updated_at = now() where line_id = p_line and user_id = u;
    return public._cart_lines_json(u);
  end if;
  delete from public.account_carts where line_id = p_line and user_id = u;
  lid := public._cart_put_line(u, a.product_id, p_qty, p_selections, p_note, true, true);
  return public._cart_lines_json(u);
end $$;

create or replace function public.cart_remove_lines(p_lines uuid[]) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if p_lines is not null then delete from public.account_carts where user_id = auth.uid() and line_id = any(p_lines); end if;
  return public._cart_lines_json(auth.uid());
end $$;

-- guest cart -> account on sign-in: [{product_id, qty, selections, note}] added to what is there (same lines merge)
create or replace function public.cart_merge_lines(p_lines jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); e jsonb; pid uuid; q int; n int := 0;
begin
  if u is null then raise exception 'Please log in'; end if;
  if p_lines is not null and jsonb_typeof(p_lines) = 'array' then
    for e in select * from jsonb_array_elements(p_lines) loop
      n := n + 1; if n > 60 then exit; end if;
      begin pid := (e->>'product_id')::uuid; q := coalesce(e->>'qty', e->>'quantity')::int; exception when others then continue; end;
      if pid is null or q is null or q < 1 then continue; end if;
      perform public._cart_put_line(u, pid, q, case when jsonb_typeof(e->'selections') = 'array' then e->'selections' end, e->>'note', true, false);
    end loop;
  end if;
  return public._cart_lines_json(u);
end $$;

-- replace the account's CONFIGURED lines with this list (plain lines are left to cart_replace)
create or replace function public.cart_replace_lines(p_lines jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); e jsonb; pid uuid; q int; n int := 0;
begin
  if u is null then raise exception 'Please log in'; end if;
  delete from public.account_carts where user_id = u and config_key <> '';
  if p_lines is not null and jsonb_typeof(p_lines) = 'array' then
    for e in select * from jsonb_array_elements(p_lines) loop
      n := n + 1; if n > 60 then exit; end if;
      begin pid := (e->>'product_id')::uuid; q := coalesce(e->>'qty', e->>'quantity')::int; exception when others then continue; end;
      if pid is null or q is null or q < 1 then continue; end if;
      perform public._cart_put_line(u, pid, q, case when jsonb_typeof(e->'selections') = 'array' then e->'selections' end, e->>'note', true, false);
    end loop;
  end if;
  return public._cart_lines_json(u);
end $$;

revoke all on function public.cart_lines() from public, anon;
revoke all on function public.cart_add_line(uuid, int, jsonb, text) from public, anon;
revoke all on function public.cart_update_line(uuid, int, jsonb, text, boolean) from public, anon;
revoke all on function public.cart_remove_lines(uuid[]) from public, anon;
revoke all on function public.cart_merge_lines(jsonb) from public, anon;
revoke all on function public.cart_replace_lines(jsonb) from public, anon;
grant execute on function public.cart_lines() to authenticated;
grant execute on function public.cart_add_line(uuid, int, jsonb, text) to authenticated;
grant execute on function public.cart_update_line(uuid, int, jsonb, text, boolean) to authenticated;
grant execute on function public.cart_remove_lines(uuid[]) to authenticated;
grant execute on function public.cart_merge_lines(jsonb) to authenticated;
grant execute on function public.cart_replace_lines(jsonb) to authenticated;
revoke all on function public._cart_dump(uuid) from public, anon, authenticated;
revoke all on function public.cart_set(uuid, integer) from public, anon;
revoke all on function public.cart_replace(jsonb) from public, anon;
revoke all on function public.cart_merge(jsonb) from public, anon;
revoke all on function public.cart_remove(uuid[]) from public, anon;
grant execute on function public.cart_set(uuid, integer) to authenticated;
grant execute on function public.cart_replace(jsonb) to authenticated;
grant execute on function public.cart_merge(jsonb) to authenticated;
grant execute on function public.cart_remove(uuid[]) to authenticated;

notify pgrst, 'reload schema';

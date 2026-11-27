-- v1.24 Storefront templates, Phase 3: the Pizzeria (Pizza Builder setup, presets, sold out today, deals and combos, specials strip,
-- kitchen view support, Waiting for opening, pizzeria insights). See Storefront_Templates_Plan (5.1 Pizzeria, B9, B10, B13, Phase 3).
--
-- RUN ORDER: run this file ONCE, AFTER storefront_options.sql (v1.23). It needs storefront_templates.sql (v1.22: _template_live,
--   vendor hours, shop_sections) and storefront_options.sql (v1.23: option groups, _opt_price, the deal hook, place_order, checkout_quote).
-- Idempotent: safe to run more than once.
-- RE-RUN THIS FILE if storefront_options.sql is ever re-run, because it redefines two functions that file also defines:
--   _opt_price (adds the "sold out today" check for whole items) and _deal_discount (the deals engine, empty in v1.23).
-- Supabase uses pg-safeupdate: every UPDATE / DELETE below has a WHERE. No user data is deleted by running this file.
--
-- WHAT IT ADDS
--   * products.sold_out_until: one-tap "Sold out today" for a whole item. It resets on its own at 4 AM Carriacou time (no job).
--     Written only through vendor_product_sold_out. Sold out toppings already exist (option_items.sold_out, v1.23).
--   * shop_deals: combo deals (B10, combo type first), e.g. "2 large pizzas + a 2 L drink for EC$75". A deal has 1 to 4 slots;
--     each slot is "N of these items" (optionally only in these sizes). Extra toppings are charged on top unless the vendor ticks
--     "extras included". Start / end dates, at most N uses per order, on / off.
--   * _deal_discount (the v1.23 hook) now works the deals out on the server from the server's own line prices: it picks the
--     combination that saves the customer the most (best deal first, the dearest matching items first) and never goes below EC$0.
--     checkout_quote and place_order already call it, and the v1.23 rule still holds: deals and campaign codes NEVER stack, the order
--     keeps whichever saves the customer more and says which was used.
--   * order_discounts: one row per deal used on an order (deal, description, times, amount), for receipts and insights.
--   * shop_specials: the specials strip (B9): chosen items or deals with an optional label and start / end dates.
--   * shop_promos (public): live deals, current specials and today's sold out items for the shop page.
--     cart_deal_preview (public): which deals a cart would get, for the cart page (checkout always works it out again).
--   * vendor_pizza_starter: the guided Pizza Builder setup (Size, Crust, Sauce, Cheese, Toppings with halves and per-size prices),
--     optionally with a "Build your own pizza" item in a Pizzas section. vendor_pizza_preset_save: preset pizzas made from the base
--     pizza (editable or locked); each preset is one product for the plan limit, option groups never count.
--   * orders.placed_while_closed: set when an order was taken while the shop was closed (accept-orders-while-closed on), for the
--     vendor's Waiting for opening list.
--   * vendor_pizzeria_insights: top toppings, size mix, presets versus build-your-own, halves and deal usage.

-- =====================================================================================================
-- 1. Sold out today (whole items)
-- =====================================================================================================
alter table public.products add column if not exists sold_out_until timestamptz;
grant select (sold_out_until) on public.products to anon, authenticated;

create or replace function public.products_soldout_guard() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if coalesce(current_setting('cc.opt_internal', true), '') = '1' then return new; end if;
  if tg_op = 'INSERT' then new.sold_out_until := null; else new.sold_out_until := old.sold_out_until; end if;
  return new;
end $$;
revoke all on function public.products_soldout_guard() from public, anon, authenticated;
drop trigger if exists trg_products_soldout_guard on public.products;
create trigger trg_products_soldout_guard before insert or update on public.products for each row execute function public.products_soldout_guard();

-- next 4:00 AM in Carriacou (America/Grenada, no daylight saving): "today" for a kitchen ends overnight
create or replace function public._next_morning(p_at timestamptz default now()) returns timestamptz
language sql stable set search_path = public, pg_temp as $$
  select ((((p_at at time zone 'America/Grenada') - interval '4 hours')::date + 1) + time '04:00') at time zone 'America/Grenada';
$$;
revoke all on function public._next_morning(timestamptz) from public, anon, authenticated;

create or replace function public.vendor_product_sold_out(p_vendor uuid, p_product uuid, p_sold_out boolean) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._opt_editor(p_vendor, false);
  if not exists (select 1 from public.products where id = p_product and vendor_id = p_vendor) then raise exception 'That product belongs to another shop'; end if;
  perform set_config('cc.opt_internal', '1', true);
  update public.products set sold_out_until = case when coalesce(p_sold_out, false) then public._next_morning() end
   where id = p_product and vendor_id = p_vendor;
  perform set_config('cc.opt_internal', '', true);
  perform public._audit(p_vendor, 'product_sold_out', null, jsonb_build_object('product_id', p_product, 'sold_out', coalesce(p_sold_out, false)));
  return (select jsonb_build_object('id', id, 'name', name, 'sold_out', coalesce(sold_out_until > now(), false), 'sold_out_until', sold_out_until)
            from public.products where id = p_product);
end $$;
revoke all on function public.vendor_product_sold_out(uuid, uuid, boolean) from public, anon;
grant execute on function public.vendor_product_sold_out(uuid, uuid, boolean) to authenticated;

-- =====================================================================================================
-- 2. Tables: deals, order discounts, specials; orders taken while closed
-- =====================================================================================================
create table if not exists public.shop_deals (
  id              uuid primary key default gen_random_uuid(),
  vendor_id       uuid not null references public.vendors(id) on delete cascade,
  name            text not null check (char_length(btrim(name)) between 1 and 60),
  description     text check (description is null or char_length(description) <= 200),
  kind            text not null default 'combo' check (kind in ('combo')),
  price_xcd       numeric(10,2) not null check (price_xcd > 0 and price_xcd <= 10000),
  extras_included boolean not null default false,
  slots           jsonb not null check (jsonb_typeof(slots) = 'array' and jsonb_array_length(slots) between 1 and 4),
  max_per_order   int not null default 5 check (max_per_order between 1 and 20),
  starts_at       timestamptz,
  ends_at         timestamptz,
  active          boolean not null default true,
  position        int not null default 0,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  updated_by      uuid,
  constraint shop_deals_dates_ck check (starts_at is null or ends_at is null or ends_at > starts_at)
);
create index if not exists shop_deals_vendor_idx on public.shop_deals(vendor_id, active, position);

create table if not exists public.order_discounts (
  id          bigint generated always as identity primary key,
  order_id    uuid not null references public.orders(id) on delete cascade,
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  deal_id     uuid references public.shop_deals(id) on delete set null,
  description text not null check (char_length(description) between 1 and 120),
  times       int not null default 1 check (times between 1 and 99),
  amount_xcd  numeric(10,2) not null check (amount_xcd >= 0),
  created_at  timestamptz not null default now()
);
create index if not exists order_discounts_order_idx on public.order_discounts(order_id);
create index if not exists order_discounts_deal_idx on public.order_discounts(deal_id);
create index if not exists order_discounts_vendor_idx on public.order_discounts(vendor_id, created_at);

create table if not exists public.shop_specials (
  id         uuid primary key default gen_random_uuid(),
  vendor_id  uuid not null references public.vendors(id) on delete cascade,
  product_id uuid references public.products(id) on delete cascade,
  deal_id    uuid references public.shop_deals(id) on delete cascade,
  label      text check (label is null or char_length(label) <= 60),
  starts_at  timestamptz,
  ends_at    timestamptz,
  position   int not null default 0,
  created_at timestamptz not null default now(),
  constraint shop_specials_one_ck check ((product_id is null) <> (deal_id is null)),
  constraint shop_specials_dates_ck check (starts_at is null or ends_at is null or ends_at > starts_at)
);
create index if not exists shop_specials_vendor_idx on public.shop_specials(vendor_id, position);
create index if not exists shop_specials_product_idx on public.shop_specials(product_id);
create index if not exists shop_specials_deal_idx on public.shop_specials(deal_id);

-- RLS: the shop team and the platform admin read deals and specials (shoppers read them through shop_promos); nobody writes directly.
do $$ declare t text; begin
  foreach t in array array['shop_deals','shop_specials'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t || '_read', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.is_admin() or public.vendor_perm(vendor_id, %L))', t || '_read', t, 'products_view');
    execute format('revoke insert, update, delete, truncate on public.%I from public, anon, authenticated', t);
    execute format('revoke select on public.%I from anon', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
-- order discounts: the customer, the shop team (orders_view) and the admin can read; written only by the order trigger
alter table public.order_discounts enable row level security;
drop policy if exists order_discounts_read on public.order_discounts;
create policy order_discounts_read on public.order_discounts for select to authenticated
  using (exists (select 1 from public.orders o where o.id = order_id
                  and (o.consumer_id = auth.uid() or public.is_admin() or public.vendor_perm(o.vendor_id, 'orders_view'))));
revoke insert, update, delete, truncate on public.order_discounts from public, anon, authenticated;
revoke select on public.order_discounts from anon;
grant select on public.order_discounts to authenticated;

-- orders taken while the shop was closed (only possible when the vendor accepts orders while closed): Waiting for opening
alter table public.orders add column if not exists placed_while_closed boolean not null default false;
create or replace function public.orders_waiting_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  new.placed_while_closed := public._template_live(new.vendor_id) is not null and public._shop_hours_set(new.vendor_id)
                             and not public._shop_open_at(new.vendor_id, now());
  return new;
end $$;
revoke all on function public.orders_waiting_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_waiting on public.orders;
create trigger trg_orders_waiting before insert on public.orders for each row execute function public.orders_waiting_trg();
-- nobody edits the flag afterwards
create or replace function public.orders_waiting_lock_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin new.placed_while_closed := old.placed_while_closed; return new; end $$;
revoke all on function public.orders_waiting_lock_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_waiting_lock on public.orders;
create trigger trg_orders_waiting_lock before update of placed_while_closed on public.orders for each row execute function public.orders_waiting_lock_trg();

-- =====================================================================================================
-- 3. Pricing: _opt_price again (same as v1.23 plus "sold out today" for whole items)
-- =====================================================================================================
create or replace function public._opt_price(p_product uuid, p_sel jsonb, p_note text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  prd record; ng int; sel jsonb; e jsonb; oid uuid; plc text; picks jsonb := '[]'::jsonb; idx int := 0;
  nt text := nullif(btrim(coalesce(p_note, '')), ''); bad record; g record; cnt int; size_opt uuid;
  snap jsonb; optsum numeric := 0; summ text; keytxt text; inp jsonb; given text; dflt text;
  nm text;
begin
  select pr.id, pr.vendor_id, pr.name, pr.price_xcd, pr.active, pr.preset_mode, pr.preset_defaults, pr.line_note_enabled, pr.sold_out_until
    into prd from public.products pr where pr.id = p_product;
  if not found or not prd.active then return jsonb_build_object('ok', false, 'error', 'This item is no longer available'); end if;
  nm := prd.name;
  if prd.sold_out_until is not null and prd.sold_out_until > now() then
    return jsonb_build_object('ok', false, 'error', nm || ' is sold out today'); end if;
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


-- =====================================================================================================
-- 4. The deals engine (B10, combo deals). Fills in the v1.23 hook that checkout_quote and place_order already call.
-- =====================================================================================================
-- p_lines: the server's own priced lines for ONE shop: [{product_id, qty, unit_price_xcd, selections (snapshot), ok?}].
-- Returns {"amount": EC$ saved, "label": "2 Large + Drink ×2", "deals": [{deal_id, name, times, amount}]}. amount 0 = no deal.
-- Rules: only while the shop's template is live; only active deals inside their dates; each deal at most max_per_order times;
--   each item unit is used by one deal at most; a combo is used only when it saves money. The deal with the biggest saving is
--   applied first, filling each slot with the dearest matching items, until nothing more saves (at most 20 uses per order).
--   Unless the deal says "extras included", paid extras (toppings, crust, cheese...) stay charged: the deal covers the item with its
--   size. The browser never sends a price: unit prices here come from _opt_price.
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
begin
  if p_vendor is null or p_lines is null or jsonb_typeof(p_lines) <> 'array' then return zero; end if;
  if public._template_live(p_vendor) is null then return zero; end if;
  if not exists (select 1 from public.shop_deals x where x.vendor_id = p_vendor and x.active
                   and (x.starts_at is null or x.starts_at <= now()) and (x.ends_at is null or x.ends_at > now())) then return zero; end if;
  -- the cart as buckets of identical units (same product, size and price)
  for el in select * from jsonb_array_elements(p_lines) loop
    if jsonb_typeof(el) <> 'object' then continue; end if;
    if el ? 'ok' and not coalesce((el->>'ok')::boolean, false) then continue; end if;
    begin
      pid := (el->>'product_id')::uuid; q := coalesce(el->>'qty', el->>'quantity')::int; unitp := (el->>'unit_price_xcd')::numeric;
    exception when others then continue; end;
    if pid is null or q is null or q < 1 or unitp is null or unitp < 0 then continue; end if;
    if not exists (select 1 from public.products pr where pr.id = pid and pr.vendor_id = p_vendor) then continue; end if;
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
      if okd then
        save := save - d.price_xcd;
        if save > best_save + 0.004 then best_save := save; best_id := d.id; best_take := take; best_name := d.name; end if;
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

-- one order_discounts row per deal used (the order trigger from v1.23 has already decided deal versus code)
create or replace function public.orders_deal_record_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare dj jsonb; e jsonb; did uuid;
begin
  if new.discount_source is distinct from 'deal' or coalesce(new.discount_xcd, 0) <= 0 then return null; end if;
  begin dj := nullif(current_setting('cc.deal', true), '')::jsonb; exception when others then dj := null; end;
  if dj is null or jsonb_typeof(dj) <> 'object' or (dj->>'vendor_id') is distinct from new.vendor_id::text then return null; end if;
  if jsonb_typeof(dj->'deals') = 'array' and jsonb_array_length(dj->'deals') > 0 then
    for e in select * from jsonb_array_elements(dj->'deals') loop
      begin did := (e->>'deal_id')::uuid; exception when others then did := null; end;
      if did is not null and not exists (select 1 from public.shop_deals where id = did and vendor_id = new.vendor_id) then did := null; end if;
      insert into public.order_discounts(order_id, vendor_id, deal_id, description, times, amount_xcd)
      values (new.id, new.vendor_id, did, left(coalesce(nullif(btrim(e->>'name'), ''), 'Deal'), 120),
              greatest(1, least(99, coalesce((e->>'times')::int, 1))), greatest(0, coalesce((e->>'amount')::numeric, 0)));
    end loop;
  else
    insert into public.order_discounts(order_id, vendor_id, deal_id, description, times, amount_xcd)
    values (new.id, new.vendor_id, null, left(coalesce(nullif(btrim(new.discount_label), ''), 'Deal'), 120), 1, new.discount_xcd);
  end if;
  return null;
end $$;
revoke all on function public.orders_deal_record_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_deal_record on public.orders;
create trigger trg_orders_deal_record after insert on public.orders for each row execute function public.orders_deal_record_trg();

-- =====================================================================================================
-- 5. Reading deals and specials
-- =====================================================================================================
create or replace function public._deal_json(p_deal uuid, p_all boolean) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', d.id, 'name', d.name, 'description', d.description, 'kind', d.kind, 'price_xcd', d.price_xcd,
    'extras_included', d.extras_included, 'max_per_order', d.max_per_order, 'starts_at', d.starts_at, 'ends_at', d.ends_at,
    'active', d.active, 'position', d.position,
    'running', d.active and (d.starts_at is null or d.starts_at <= now()) and (d.ends_at is null or d.ends_at > now()),
    'slots', coalesce((select jsonb_agg(jsonb_build_object('qty', (s->>'qty')::int,
        'label', coalesce(nullif(s->>'label', ''),
                   concat_ws(' ', (select string_agg(it.name, '/' order by it.position, it.name) from public.option_items it
                                     where it.id::text in (select jsonb_array_elements_text(coalesce(s->'size_option_ids', '[]'::jsonb)))),
                     case when jsonb_array_length(coalesce(s->'product_ids', '[]'::jsonb)) = 1
                          then (select p.name from public.products p where p.id::text = s->'product_ids'->>0)
                          else 'item (' || jsonb_array_length(coalesce(s->'product_ids', '[]'::jsonb)) || ' to choose from)' end)),
        'custom_label', nullif(s->>'label', ''),
        'product_ids', coalesce(s->'product_ids', '[]'::jsonb), 'size_option_ids', coalesce(s->'size_option_ids', '[]'::jsonb),
        'products', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name) order by p.name) from public.products p
                               where p.id::text in (select jsonb_array_elements_text(coalesce(s->'product_ids', '[]'::jsonb))) and (p_all or p.active)), '[]'::jsonb),
        'sizes', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'name', it.name) order by it.position, it.name) from public.option_items it
                               where it.id::text in (select jsonb_array_elements_text(coalesce(s->'size_option_ids', '[]'::jsonb)))), '[]'::jsonb))
        order by o.n) from jsonb_array_elements(d.slots) with ordinality as o(s, n)), '[]'::jsonb))
  from public.shop_deals d where d.id = p_deal;
$$;
revoke all on function public._deal_json(uuid, boolean) from public, anon, authenticated;

-- public: what the shop page shows: running deals, current specials, items sold out today
create or replace function public.shop_promos(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare live text := public._template_live(p_vendor);
begin
  return jsonb_build_object('live', live is not null,
    'deals', case when live is null then '[]'::jsonb else coalesce((select jsonb_agg(public._deal_json(x.id, false) order by x.position, x.created_at)
       from public.shop_deals x where x.vendor_id = p_vendor and x.active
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

-- public: the deals a cart would get, per shop (display only; checkout_quote and place_order work it out again)
create or replace function public.cart_deal_preview(p_cart jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare lines jsonb; vid uuid; vl jsonb; dj jsonb; sub numeric; outp jsonb := '[]'::jsonb;
begin
  lines := public._cart_priced(p_cart);
  for vid in select distinct (x->>'vendor_id')::uuid from jsonb_array_elements(lines) x limit 10 loop
    select coalesce(jsonb_agg(x), '[]'::jsonb), coalesce(sum((x->>'line_total_xcd')::numeric), 0) into vl, sub
      from jsonb_array_elements(lines) x where (x->>'vendor_id')::uuid = vid and (x->>'ok')::boolean;
    dj := public._deal_discount(vid, vl);
    if coalesce((dj->>'amount')::numeric, 0) > 0 then
      outp := outp || jsonb_build_array(jsonb_build_object('vendor_id', vid, 'subtotal_xcd', sub,
                'amount', least((dj->>'amount')::numeric, sub), 'label', dj->>'label', 'deals', dj->'deals'));
    end if;
  end loop;
  return outp;
end $$;
revoke all on function public.cart_deal_preview(jsonb) from public;
grant execute on function public.cart_deal_preview(jsonb) to anon, authenticated;

-- the shop's own deals and specials screen (the shop team can look; products_edit can change)
create or replace function public.vendor_promos(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'products_view') then raise exception 'Only the shop team can see deals'; end if;
  return jsonb_build_object('template_live', public._template_live(p_vendor), 'can_edit', public.vendor_perm(p_vendor, 'products_edit'),
    'deals', coalesce((select jsonb_agg(public._deal_json(x.id, true) order by x.active desc, x.position, x.created_at)
                         from public.shop_deals x where x.vendor_id = p_vendor), '[]'::jsonb),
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

-- =====================================================================================================
-- 6. Writing deals and specials (owner and sub-admin: products_edit; only while the shop's template is live)
-- =====================================================================================================
create or replace function public._ts_or_null(v text, p_what text) returns timestamptz
language plpgsql stable set search_path = public, pg_temp as $$
begin
  if v is null or btrim(v) = '' then return null; end if;
  return v::timestamptz;
exception when others then raise exception 'Check the % date', p_what;
end $$;
revoke all on function public._ts_or_null(text, text) from public, anon, authenticated;

-- p: {id?, name, description?, price_xcd, extras_included?, max_per_order?, starts_at?, ends_at?, active?,
--     slots:[{qty, label?, product_ids:[uuid], size_option_ids?:[uuid]}]}
create or replace function public.vendor_deal_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare did uuid; nm text; ds text; pr numeric; ex boolean; mx int; st timestamptz; en timestamptz; act boolean;
  s jsonb; clean jsonb := '[]'::jsonb; q int; lb text; pids jsonb; szs jsonb; n int; x text;
begin
  perform public._opt_editor(p_vendor, true);
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Nothing to save'; end if;
  begin did := nullif(p->>'id', '')::uuid; exception when others then raise exception 'Unknown deal'; end;
  if did is not null and not exists (select 1 from public.shop_deals where id = did and vendor_id = p_vendor) then
    raise exception 'That deal belongs to another shop'; end if;
  nm := btrim(coalesce(p->>'name', ''));
  if char_length(nm) < 1 or char_length(nm) > 60 then raise exception 'Deal names must be 1 to 60 characters'; end if;
  ds := nullif(btrim(coalesce(p->>'description', '')), '');
  if char_length(coalesce(ds, '')) > 200 then raise exception 'The description can be up to 200 characters'; end if;
  begin pr := (p->>'price_xcd')::numeric; exception when others then raise exception 'Enter the deal price'; end;
  if pr is null or pr <= 0 or pr > 10000 then raise exception 'The deal price must be more than EC$0 and up to EC$10,000'; end if;
  if round(pr, 2) <> pr then raise exception 'Prices have at most two decimals'; end if;
  begin
    ex := coalesce((p->>'extras_included')::boolean, false); mx := coalesce(nullif(p->>'max_per_order', '')::int, 5);
    act := coalesce((p->>'active')::boolean, true);
  exception when others then raise exception 'Check the deal settings'; end;
  if mx < 1 or mx > 20 then raise exception 'Uses per order must be 1 to 20'; end if;
  st := public._ts_or_null(p->>'starts_at', 'start'); en := public._ts_or_null(p->>'ends_at', 'end');
  if st is not null and en is not null and en <= st then raise exception 'The end date must be after the start date'; end if;
  if jsonb_typeof(coalesce(p->'slots', 'null'::jsonb)) <> 'array' or jsonb_array_length(p->'slots') < 1 then
    raise exception 'Add at least one part to the deal (for example 2 large pizzas)'; end if;
  if jsonb_array_length(p->'slots') > 4 then raise exception 'A deal can have up to 4 parts'; end if;
  for s in select * from jsonb_array_elements(p->'slots') loop
    if jsonb_typeof(s) <> 'object' then raise exception 'Check the parts of the deal'; end if;
    begin q := coalesce((s->>'qty')::int, 1); exception when others then raise exception 'Check the quantities in the deal'; end;
    if q < 1 or q > 10 then raise exception 'Each part of a deal can be 1 to 10 items'; end if;
    lb := nullif(btrim(coalesce(s->>'label', '')), '');
    if char_length(coalesce(lb, '')) > 40 then raise exception 'Part names can be up to 40 characters'; end if;
    pids := coalesce(s->'product_ids', '[]'::jsonb); szs := coalesce(s->'size_option_ids', '[]'::jsonb);
    if jsonb_typeof(pids) <> 'array' or jsonb_array_length(pids) < 1 then raise exception 'Choose the items for each part of the deal'; end if;
    if jsonb_array_length(pids) > 60 then raise exception 'Up to 60 items in one part of a deal'; end if;
    if jsonb_typeof(szs) <> 'array' or jsonb_array_length(szs) > 10 then raise exception 'Check the sizes in the deal'; end if;
    for x in select jsonb_array_elements_text(pids) loop
      if x !~* '^[0-9a-f-]{36}$' or not exists (select 1 from public.products where id = x::uuid and vendor_id = p_vendor) then
        raise exception 'One of the deal items belongs to another shop'; end if;
    end loop;
    for x in select jsonb_array_elements_text(szs) loop
      if x !~* '^[0-9a-f-]{36}$' or not exists (select 1 from public.option_items it join public.option_groups og on og.id = it.group_id
                                                 where it.id = x::uuid and it.vendor_id = p_vendor and og.is_size) then
        raise exception 'Deal sizes must be options from one of your size groups'; end if;
    end loop;
    select count(distinct v) into n from jsonb_array_elements_text(pids) v;
    if n <> jsonb_array_length(pids) then raise exception 'An item is listed twice in one part of the deal'; end if;
    clean := clean || jsonb_build_array(jsonb_build_object('qty', q, 'label', lb,
               'product_ids', (select jsonb_agg(lower(v)) from jsonb_array_elements_text(pids) v),
               'size_option_ids', coalesce((select jsonb_agg(distinct lower(v)) from jsonb_array_elements_text(szs) v), '[]'::jsonb)));
  end loop;
  if act and (select count(*) from public.shop_deals where vendor_id = p_vendor and active and id is distinct from did) >= 30 then
    raise exception 'Up to 30 deals can be on at once. Switch one off first.'; end if;
  if did is null then
    insert into public.shop_deals(vendor_id, name, description, price_xcd, extras_included, slots, max_per_order, starts_at, ends_at, active, position, updated_by)
    values (p_vendor, nm, ds, pr, ex, clean, mx, st, en, act, coalesce((select max(position) from public.shop_deals where vendor_id = p_vendor), 0) + 1, auth.uid())
    returning id into did;
  else
    update public.shop_deals set name = nm, description = ds, price_xcd = pr, extras_included = ex, slots = clean, max_per_order = mx,
           starts_at = st, ends_at = en, active = act, updated_at = now(), updated_by = auth.uid()
     where id = did and vendor_id = p_vendor;
  end if;
  perform public._audit(p_vendor, 'deal_saved', null, jsonb_build_object('deal_id', did, 'name', nm, 'price_xcd', pr, 'active', act));
  return public._deal_json(did, true);
end $$;
revoke all on function public.vendor_deal_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_deal_save(uuid, jsonb) to authenticated;

-- switch a deal off (any time) or on again (while the template is live). Deals are never deleted, so past orders keep them.
create or replace function public.vendor_deal_set_active(p_vendor uuid, p_deal uuid, p_active boolean) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public._opt_editor(p_vendor, coalesce(p_active, false));
  if not exists (select 1 from public.shop_deals where id = p_deal and vendor_id = p_vendor) then raise exception 'That deal belongs to another shop'; end if;
  if coalesce(p_active, false) and (select count(*) from public.shop_deals where vendor_id = p_vendor and active and id <> p_deal) >= 30 then
    raise exception 'Up to 30 deals can be on at once. Switch one off first.'; end if;
  update public.shop_deals set active = coalesce(p_active, false), updated_at = now(), updated_by = auth.uid() where id = p_deal and vendor_id = p_vendor;
  perform public._audit(p_vendor, 'deal_active', null, jsonb_build_object('deal_id', p_deal, 'active', coalesce(p_active, false)));
  return public._deal_json(p_deal, true);
end $$;
revoke all on function public.vendor_deal_set_active(uuid, uuid, boolean) from public, anon;
grant execute on function public.vendor_deal_set_active(uuid, uuid, boolean) to authenticated;

-- the specials strip, saved as a whole list (up to 12): [{product_id | deal_id, label?, starts_at?, ends_at?}]
create or replace function public.vendor_specials_save(p_vendor uuid, p_list jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare e jsonb; i int := 0; pid uuid; did uuid; lb text; st timestamptz; en timestamptz;
begin
  perform public._opt_editor(p_vendor, true);
  if p_list is null or jsonb_typeof(p_list) <> 'array' then raise exception 'Specials must be a list'; end if;
  if jsonb_array_length(p_list) > 12 then raise exception 'Up to 12 specials in the strip'; end if;
  delete from public.shop_specials where vendor_id = p_vendor;
  for e in select * from jsonb_array_elements(p_list) loop
    i := i + 1;
    if jsonb_typeof(e) <> 'object' then raise exception 'Check the specials'; end if;
    begin pid := nullif(e->>'product_id', '')::uuid; did := nullif(e->>'deal_id', '')::uuid; exception when others then raise exception 'Check the specials'; end;
    if (pid is null) = (did is null) then raise exception 'Each special is either an item or a deal'; end if;
    if pid is not null and not exists (select 1 from public.products where id = pid and vendor_id = p_vendor) then
      raise exception 'That item belongs to another shop'; end if;
    if did is not null and not exists (select 1 from public.shop_deals where id = did and vendor_id = p_vendor) then
      raise exception 'That deal belongs to another shop'; end if;
    lb := nullif(btrim(coalesce(e->>'label', '')), '');
    if char_length(coalesce(lb, '')) > 60 then raise exception 'Special labels can be up to 60 characters'; end if;
    st := public._ts_or_null(e->>'starts_at', 'start'); en := public._ts_or_null(e->>'ends_at', 'end');
    if st is not null and en is not null and en <= st then raise exception 'The end date must be after the start date'; end if;
    insert into public.shop_specials(vendor_id, product_id, deal_id, label, starts_at, ends_at, position) values (p_vendor, pid, did, lb, st, en, i);
  end loop;
  perform public._audit(p_vendor, 'specials_saved', null, jsonb_build_object('count', i));
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'product_id', s.product_id, 'deal_id', s.deal_id, 'label', s.label,
            'starts_at', s.starts_at, 'ends_at', s.ends_at, 'position', s.position) order by s.position) from public.shop_specials s where s.vendor_id = p_vendor), '[]'::jsonb);
end $$;
revoke all on function public.vendor_specials_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_specials_save(uuid, jsonb) to authenticated;

-- =====================================================================================================
-- 7. Pizza Builder setup and preset pizzas (Pizzeria template)
-- =====================================================================================================
-- Starter groups the vendor then edits, renames or archives in Item options. Groups that already exist (same name) are kept as they are.
-- p: {create_product (default true), product_name (default "Build your own pizza"), base_price_xcd (default 20)}
create or replace function public.vendor_pizza_starter(p_vendor uuid, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare g jsonb; gid uuid; ids jsonb := '[]'::jsonb; made jsonb := '[]'::jsonb; sz jsonb; s_small uuid; s_med uuid; s_large uuid;
  spec jsonb; mk boolean; pname text; base numeric; pid uuid; pnew boolean := false; sec uuid; tops jsonb := '[]'::jsonb; t record;
begin
  perform public._opt_editor(p_vendor, true);
  if public._template_live(p_vendor) is distinct from 'pizzeria' then raise exception 'The Pizza Builder setup is part of the Pizzeria template'; end if;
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

-- a preset pizza made from the base pizza: same groups and base price, the vendor's default choices, editable or locked.
-- p: {id? (an existing preset to change), base_product_id, name, description?, preset_mode: editable | locked, defaults:[{option_id, placement}]}
-- A new preset is a new product (it counts as one product for the plan limit); its From price is worked out by the server.
create or replace function public.vendor_pizza_preset_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare b public.products; pid uuid; nm text; ds text; pm text; gs jsonb; made boolean := false; r jsonb;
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
  select coalesce(jsonb_agg(jsonb_build_object('group_id', l.group_id, 'free_picks_override', l.free_picks_override) order by l.position), '[]'::jsonb) into gs
    from public.product_option_groups l join public.option_groups og on og.id = l.group_id and og.active where l.product_id = b.id;
  if pid is null then
    insert into public.products(vendor_id, name, description, price_xcd, category, active, section_id)
    values (p_vendor, nm, ds, b.price_xcd, b.category, true, b.section_id) returning id into pid;
    made := true;
  else
    update public.products set name = nm, description = ds, price_xcd = b.price_xcd where id = pid and vendor_id = p_vendor;
  end if;
  perform public.vendor_product_options_save(p_vendor, pid, jsonb_build_object('groups', gs, 'preset_mode', pm,
            'preset_defaults', coalesce(p->'defaults', '[]'::jsonb), 'line_note_enabled', b.line_note_enabled));
  r := public._opt_price(pid, null, null);
  perform public._audit(p_vendor, 'pizza_preset_saved', null, jsonb_build_object('product_id', pid, 'base_product_id', b.id, 'preset_mode', pm, 'created', made));
  return jsonb_build_object('id', pid, 'name', nm, 'preset_mode', pm, 'created', made, 'base_product_id', b.id,
    'start_price_xcd', case when (r->>'ok')::boolean then r->'unit_price_xcd' end, 'summary', r->'summary');
end $$;
revoke all on function public.vendor_pizza_preset_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_pizza_preset_save(uuid, jsonb) to authenticated;

-- the Pizza Builder for shoppers: the item's groups (as product_options) plus which template the shop runs
create or replace function public.pizza_builder(p_product uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r jsonb; v uuid; so boolean;
begin
  r := public.product_options(p_product);
  v := (r->>'vendor_id')::uuid;
  select coalesce(sold_out_until > now(), false) into so from public.products where id = p_product;
  return r || jsonb_build_object('template', public._template_live(v), 'sold_out', so,
    'orderable', coalesce((r->>'orderable')::boolean, false) and not so,
    'reason', case when so then to_jsonb('Sold out today. Please check back tomorrow.'::text) else r->'reason' end);
end $$;
revoke all on function public.pizza_builder(uuid) from public;
grant execute on function public.pizza_builder(uuid) to anon, authenticated;

-- =====================================================================================================
-- 8. Pizzeria insights (team members with analytics): top toppings, size mix, presets versus build-your-own, halves, deals
-- =====================================================================================================
create or replace function public.vendor_pizzeria_insights(p_vendor uuid, p_days int default 30) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare d int := greatest(1, least(coalesce(p_days, 30), 365)); res jsonb;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not (public.is_admin() or public.vendor_perm(p_vendor, 'analytics')) then raise exception 'Only team members who can see analytics can see these insights'; end if;
  with it as (
    select oi.quantity as q, oi.selections, oi.product_id, oi.order_id from public.order_items oi join public.orders o on o.id = oi.order_id
     where o.vendor_id = p_vendor and o.status <> 'cancelled' and o.created_at > now() - make_interval(days => d)),
  pk as (
    select it.q, x->>'group' as g, x->>'option' as opt, coalesce(x->>'placement', 'whole') as pl, coalesce(og.is_size, false) as is_size
      from it cross join lateral jsonb_array_elements(case when jsonb_typeof(it.selections) = 'array' then it.selections else '[]'::jsonb end) x
      left join public.option_groups og on og.id = case when (x->>'group_id') ~* '^[0-9a-f-]{36}$' then (x->>'group_id')::uuid end)
  select jsonb_build_object('days', d,
    'orders', (select count(distinct order_id) from it),
    'top_options', coalesce((select jsonb_agg(jsonb_build_object('group', g, 'option', opt, 'qty', n) order by n desc, opt) from
        (select g, opt, sum(q) n from pk where not is_size group by g, opt order by sum(q) desc, opt limit 10) a), '[]'::jsonb),
    'sizes', coalesce((select jsonb_agg(jsonb_build_object('size', opt, 'qty', n) order by n desc, opt) from
        (select opt, sum(q) n from pk where is_size group by opt) b), '[]'::jsonb),
    'halves', (select coalesce(sum(q), 0) from pk where pl in ('left','right')),
    'kinds', jsonb_build_object(
        'build_your_own', (select coalesce(sum(it.q), 0) from it join public.products p on p.id = it.product_id where it.selections is not null and p.preset_mode = 'none'),
        'presets', (select coalesce(sum(it.q), 0) from it join public.products p on p.id = it.product_id where p.preset_mode <> 'none'),
        'regular', (select coalesce(sum(it.q), 0) from it left join public.products p on p.id = it.product_id where it.selections is null and coalesce(p.preset_mode, 'none') = 'none')),
    'deals', coalesce((select jsonb_agg(jsonb_build_object('deal', description, 'times', n, 'orders', ords, 'saved_xcd', amt) order by n desc, description) from
        (select od.description, sum(od.times) n, count(distinct od.order_id) ords, sum(od.amount_xcd) amt from public.order_discounts od join public.orders o on o.id = od.order_id
          where od.vendor_id = p_vendor and o.status <> 'cancelled' and o.created_at > now() - make_interval(days => d) group by od.description limit 10) c), '[]'::jsonb))
  into res;
  return res;
end $$;
revoke all on function public.vendor_pizzeria_insights(uuid, int) from public, anon;
grant execute on function public.vendor_pizzeria_insights(uuid, int) to authenticated;

notify pgrst, 'reload schema';

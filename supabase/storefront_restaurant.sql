-- =====================================================================================================
-- Carriacou Connect v1.27: Restaurant template (Phase 4) and Pizzeria half-and-half prices.
-- Run AFTER storefront_looks.sql (order: ... storefront_templates.sql, storefront_options.sql, storefront_pizzeria.sql,
--   storefronts.sql, storefront_looks.sql, storefront_restaurant.sql). Safe to run more than once.
-- Re-run dependencies: this file redefines _opt_price (last set by storefront_pizzeria.sql), _opt_group_json (storefront_options.sql)
--   and orders_template_hours_trg (storefront_templates.sql). If any of those three files is ever run again, run this file again after it.
-- Payments stay in mock mode: nothing here charges a card.
-- =====================================================================================================

-- =====================================================================================================
-- 0. Restaurant tables and columns (needed by the pricing below)
-- =====================================================================================================
-- dietary tags from a fixed list, on dishes (products.dietary) and on options (option_items.tags, set through the RPC only)
alter table public.products add column if not exists dietary text[] not null default '{}';
alter table public.products add column if not exists catering_only boolean not null default false;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'products_dietary_ck') then
    alter table public.products add constraint products_dietary_ck
      check (dietary <@ array['vegetarian','vegan','spicy','gluten_free','dairy_free','contains_nuts']::text[] and cardinality(dietary) <= 6); end if;
end $$;
create or replace function public._rs_diet_ok(p text[]) returns boolean language sql immutable set search_path = public, pg_temp as $$
  select coalesce(p, '{}') <@ array['vegetarian','vegan','spicy','gluten_free','dairy_free','contains_nuts']::text[] and cardinality(coalesce(p, '{}')) <= 6 $$;

-- menus by time of day (Carriacou time). A dish can be on more than one menu; dishes on no menu can be ordered at any time.
create table if not exists public.shop_menus (
  id          uuid primary key default gen_random_uuid(),
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  name        text not null check (char_length(btrim(name)) between 1 and 40),
  days        int[] not null default '{0,1,2,3,4,5,6}' check (cardinality(days) between 1 and 7 and days <@ '{0,1,2,3,4,5,6}'::int[]),
  starts_at   time not null,
  ends_at     time not null,
  section_ids uuid[] not null default '{}' check (cardinality(section_ids) <= 50),
  product_ids uuid[] not null default '{}' check (cardinality(product_ids) <= 300),
  position    int not null default 0,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint shop_menus_time_ck check (starts_at < ends_at)
);
create unique index if not exists shop_menus_name_uq on public.shop_menus(vendor_id, lower(name));
create index if not exists shop_menus_vendor_idx on public.shop_menus(vendor_id, position);

-- catering settings (each shop sets its own notice period; no deposit)
alter table public.vendor_template_settings add column if not exists catering_enabled boolean not null default false;
alter table public.vendor_template_settings add column if not exists catering_notice_hours int not null default 48;
alter table public.vendor_template_settings add column if not exists catering_min_people int;
alter table public.vendor_template_settings add column if not exists catering_min_order_xcd numeric(10,2);
alter table public.vendor_template_settings add column if not exists catering_days int[] not null default '{0,1,2,3,4,5,6}';
alter table public.vendor_template_settings add column if not exists catering_note text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'vts_catering_ck') then
    alter table public.vendor_template_settings add constraint vts_catering_ck check (
      catering_notice_hours between 1 and 720 and (catering_min_people is null or catering_min_people between 1 and 5000)
      and (catering_min_order_xcd is null or catering_min_order_xcd between 0 and 100000)
      and cardinality(catering_days) between 1 and 7 and catering_days <@ '{0,1,2,3,4,5,6}'::int[]
      and (catering_note is null or char_length(catering_note) <= 300)); end if;
end $$;

-- B12 requests and quotes (first used for catering)
create table if not exists public.shop_requests (
  id            uuid primary key default gen_random_uuid(),
  vendor_id     uuid not null references public.vendors(id) on delete cascade,
  storefront_id uuid references public.storefronts(id) on delete set null,
  customer_id   uuid not null references auth.users(id) on delete cascade,
  kind          text not null default 'catering' check (kind in ('catering')),
  status        text not null default 'new' check (status in ('new','quoted','accepted','declined','cancelled','expired')),
  event_at      timestamptz not null,
  people        int not null check (people between 1 and 5000),
  budget_xcd    numeric(10,2) check (budget_xcd is null or budget_xcd between 0 and 100000),
  details       text not null check (char_length(btrim(details)) between 1 and 1000),
  contact_name  text check (contact_name is null or char_length(contact_name) <= 80),
  contact_phone text not null check (char_length(contact_phone) between 7 and 20),
  order_id      uuid references public.orders(id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index if not exists shop_requests_vendor_idx on public.shop_requests(vendor_id, created_at desc);
create index if not exists shop_requests_customer_idx on public.shop_requests(customer_id, created_at desc);
create table if not exists public.shop_request_messages (
  id          bigint generated always as identity primary key,
  request_id  uuid not null references public.shop_requests(id) on delete cascade,
  author_id   uuid references auth.users(id) on delete set null,
  from_shop   boolean not null,
  body        text not null check (char_length(btrim(body)) between 1 and 1000),
  created_at  timestamptz not null default now()
);
create index if not exists shop_request_messages_req_idx on public.shop_request_messages(request_id, id);
create table if not exists public.shop_quotes (
  id          uuid primary key default gen_random_uuid(),
  request_id  uuid not null references public.shop_requests(id) on delete cascade,
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  status      text not null default 'open' check (status in ('open','accepted','declined','withdrawn','expired')),
  total_xcd   numeric(10,2) not null check (total_xcd between 0 and 100000),
  note        text check (note is null or char_length(note) <= 500),
  expires_at  timestamptz not null,
  created_by  uuid,
  created_at  timestamptz not null default now(),
  decided_at  timestamptz
);
create index if not exists shop_quotes_req_idx on public.shop_quotes(request_id, created_at desc);
create table if not exists public.shop_quote_lines (
  id             uuid primary key default gen_random_uuid(),
  quote_id       uuid not null references public.shop_quotes(id) on delete cascade,
  product_id     uuid not null references public.products(id) on delete restrict,
  qty            int not null check (qty between 1 and 99),
  unit_price_xcd numeric(10,2) not null check (unit_price_xcd between 0 and 10000),
  note           text check (note is null or char_length(note) <= 120),
  position       int not null default 0,
  unique (quote_id, product_id)
);
-- catering orders and the menu an order was taken on
alter table public.orders add column if not exists is_catering boolean not null default false;
alter table public.orders add column if not exists scheduled_for timestamptz;
alter table public.orders add column if not exists quote_id uuid;
alter table public.orders add column if not exists menu_name text;

-- RLS on, no client policies: everything goes through the functions below
do $$ declare t text; begin
  foreach t in array array['shop_menus','shop_requests','shop_request_messages','shop_quotes','shop_quote_lines'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- local time helpers (Carriacou, AST, no daylight saving)
create or replace function public._rs_fmt(t time) returns text language sql immutable set search_path = public, pg_temp as $$
  select to_char(t, 'FMHH12:MI AM') $$;
-- the menus served at a moment
create or replace function public._rs_menus_at(p_vendor uuid, p_at timestamptz) returns setof public.shop_menus
language sql stable security definer set search_path = public, pg_temp as $$
  select m.* from public.shop_menus m
   where m.vendor_id = p_vendor and m.active
     and extract(dow from (p_at at time zone 'America/Grenada'))::int = any(m.days)
     and (p_at at time zone 'America/Grenada')::time >= m.starts_at and (p_at at time zone 'America/Grenada')::time < m.ends_at
   order by m.position, m.starts_at;
$$;
revoke all on function public._rs_menus_at(uuid, timestamptz) from public, anon, authenticated;
-- the active menus a dish is on (directly or through its section)
create or replace function public._rs_product_menus(p_product uuid) returns setof public.shop_menus
language sql stable security definer set search_path = public, pg_temp as $$
  select m.* from public.shop_menus m join public.products p on p.id = p_product and p.vendor_id = m.vendor_id
   where m.active and (p.id = any(m.product_ids) or (p.section_id is not null and p.section_id = any(m.section_ids)))
   order by m.position, m.starts_at;
$$;
revoke all on function public._rs_product_menus(uuid) from public, anon, authenticated;
-- null when the dish can be ordered now, otherwise the reason. Only Restaurant shops with menus; a dish on no menu is always fine.
-- When the shop is closed but takes orders for later, the dish is checked at the opening time.
create or replace function public._rs_menu_block(p_product uuid, p_vendor uuid) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare at timestamptz := now(); s public.vendor_template_settings; nm text; txt text;
begin
  if not exists (select 1 from public.shop_menus where vendor_id = p_vendor and active) then return null; end if;
  if not coalesce(public._shop_has_template(p_vendor, 'restaurant'), false) then return null; end if;
  if not exists (select 1 from public._rs_product_menus(p_product)) then return null; end if;
  if not public._shop_open_at(p_vendor, at) then
    select * into s from public.vendor_template_settings where vendor_id = p_vendor;
    if coalesce(s.accept_orders_when_closed, false) then at := coalesce(public._shop_next_open(p_vendor, at), at); end if;
  end if;
  if exists (select 1 from public._rs_product_menus(p_product) m where m.id in (select id from public._rs_menus_at(p_vendor, at))) then return null; end if;
  select name into nm from public.products where id = p_product;
  select string_agg(m.name || ' (' || public._rs_fmt(m.starts_at) || ' to ' || public._rs_fmt(m.ends_at) || ')', ' or ' order by m.position, m.starts_at)
    into txt from public._rs_product_menus(p_product) m;
  return 'MENU: ' || nm || ' is on the ' || txt || ' menu. You can order it while that menu is being served.';
end $$;
revoke all on function public._rs_menu_block(uuid, uuid) from public, anon, authenticated;

-- =====================================================================================================
-- 1. Pizzeria: half-and-half topping prices, chosen by the shop per topping group (groups that allow halves).
--   half_mode 'half'   : a topping on one half costs half the topping price (rounded to the cent). THE DEFAULT (Daniel, 1 Dec 2026):
--                        it also applies to existing pizzerias, which charged the full price up to v1.26.
--             'full'   : a topping on one half costs the full topping price
--             'paired' : a left-half topping and a right-half topping are charged as ONE topping, at the GREATER or the LESSER
--                        of the two prices (half_pair_rule). Pairs: dearest left with dearest right, next with next...
--                        A half with no partner costs half or full price (half_unpaired).
--             'custom' : each topping has its own half price (option_items.half_price_xcd); blank = half the topping price.
--   Free picks stay free whatever the mode. The server prices every order line with _opt_price; the browser never sends a price.
-- =====================================================================================================
alter table public.option_groups add column if not exists half_mode text not null default 'half';
alter table public.option_groups alter column half_mode set default 'half';
-- half_mode_set: true once the shop has saved a half-price choice. Groups the shop never set follow the default (half price);
-- re-running this file never changes a choice the shop made.
alter table public.option_groups add column if not exists half_mode_set boolean not null default false;
update public.option_groups set half_mode = 'half' where not half_mode_set and half_mode <> 'half';
alter table public.option_groups add column if not exists half_pair_rule text not null default 'greater';
alter table public.option_groups add column if not exists half_unpaired text not null default 'half';
alter table public.option_items add column if not exists half_price_xcd numeric(10,2);
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'option_groups_half_mode_ck') then
    alter table public.option_groups add constraint option_groups_half_mode_ck check (half_mode in ('full','half','paired','custom')); end if;
  if not exists (select 1 from pg_constraint where conname = 'option_groups_half_pair_ck') then
    alter table public.option_groups add constraint option_groups_half_pair_ck check (half_pair_rule in ('greater','lesser')); end if;
  if not exists (select 1 from pg_constraint where conname = 'option_groups_half_unpaired_ck') then
    alter table public.option_groups add constraint option_groups_half_unpaired_ck check (half_unpaired in ('half','full')); end if;
  if not exists (select 1 from pg_constraint where conname = 'option_items_half_price_ck') then
    alter table public.option_items add constraint option_items_half_price_ck
      check (half_price_xcd is null or (half_price_xcd >= 0 and half_price_xcd <= 10000 and half_price_xcd = round(half_price_xcd, 2))); end if;
end $$;

create or replace function public._opt_price(p_product uuid, p_sel jsonb, p_note text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  prd record; ng int; sel jsonb; e jsonb; oid uuid; plc text; picks jsonb := '[]'::jsonb; idx int := 0;
  nt text := nullif(btrim(coalesce(p_note, '')), ''); bad record; g record; cnt int; size_opt uuid;
  snap jsonb; optsum numeric := 0; summ text; keytxt text; inp jsonb; given text; dflt text;
  nm text; qid text := nullif(current_setting('cc.catering', true), ''); qln record; mt text;
begin
  select pr.id, pr.vendor_id, pr.name, pr.price_xcd, pr.active, pr.preset_mode, pr.preset_defaults, pr.line_note_enabled, pr.sold_out_until,
         pr.catering_only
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
revoke all on function public._opt_price(uuid, jsonb, text) from public, anon, authenticated;

-- the configurator data for one group, now with the half-price settings and dietary tags
create or replace function public._opt_group_json(p_group uuid, p_product uuid, p_all boolean) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', og.id, 'name', og.name, 'required', og.required, 'min_picks', og.min_picks, 'max_picks', og.max_picks,
    'free_picks', coalesce(l.free_picks_override, og.free_picks), 'group_free_picks', og.free_picks, 'free_picks_override', l.free_picks_override,
    'free_rule', og.free_rule, 'allow_half', og.allow_half, 'is_size', og.is_size, 'price_mode', og.price_mode, 'position', og.position,
    'active', og.active, 'half_mode', og.half_mode, 'half_pair_rule', og.half_pair_rule, 'half_unpaired', og.half_unpaired,
    'options', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'name', it.name, 'price_xcd', it.price_xcd, 'included', it.included,
        'sold_out', it.sold_out, 'active', it.active, 'position', it.position, 'half_price_xcd', it.half_price_xcd, 'tags', to_jsonb(it.tags),
        'size_prices', coalesce((select jsonb_object_agg(sp.size_option_id, sp.price_xcd) from public.option_item_size_prices sp where sp.option_id = it.id), '{}'::jsonb))
        order by it.position, it.name)
      from public.option_items it where it.group_id = og.id and (p_all or it.active)), '[]'::jsonb))
    from public.option_groups og
    left join public.product_option_groups l on l.group_id = og.id and l.product_id = p_product
   where og.id = p_group;
$$;
revoke all on function public._opt_group_json(uuid, uuid, boolean) from public, anon, authenticated;

-- the shop sets how half toppings are priced for one group. p: {mode, pair_rule, unpaired, custom: {option_id: price or null}}
create or replace function public.vendor_option_half_pricing_save(p_vendor uuid, p_group uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare g public.option_groups; m text; pr text; un text; k text; v jsonb; n int := 0;
begin
  perform public._opt_editor(p_vendor, true);
  select * into g from public.option_groups where id = p_group and vendor_id = p_vendor;
  if not found then raise exception 'That option group belongs to another shop'; end if;
  if not g.allow_half then raise exception '"%" does not take half-and-half choices', g.name; end if;
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Choose how half toppings are priced'; end if;
  m := coalesce(p->>'mode', g.half_mode); pr := coalesce(p->>'pair_rule', g.half_pair_rule); un := coalesce(p->>'unpaired', g.half_unpaired);
  if m not in ('full','half','paired','custom') then raise exception 'Choose full price, half price, paired halves or your own half prices'; end if;
  if pr not in ('greater','lesser') then raise exception 'Paired halves are charged at the greater or the lesser price'; end if;
  if un not in ('half','full') then raise exception 'A half with no partner costs half or full price'; end if;
  if p ? 'custom' then
    if jsonb_typeof(p->'custom') <> 'object' then raise exception 'Invalid half prices'; end if;
    for k, v in select * from jsonb_each(p->'custom') loop
      n := n + 1; if n > 200 then raise exception 'Too many toppings'; end if;
      if k !~* '^[0-9a-f-]{36}$' or not exists (select 1 from public.option_items where id = k::uuid and group_id = g.id) then
        raise exception 'One of the toppings is not in "%"', g.name; end if;
      update public.option_items set half_price_xcd = case when v is null or jsonb_typeof(v) = 'null' or btrim(v #>> '{}') = '' then null
               else public._opt_money(v, 'a half topping') end, updated_at = now()
       where id = k::uuid;
    end loop;
  end if;
  update public.option_groups set half_mode = m, half_mode_set = true, half_pair_rule = pr, half_unpaired = un, updated_at = now() where id = g.id;
  return public._opt_group_json(g.id, null, true);
end $$;
revoke all on function public.vendor_option_half_pricing_save(uuid, uuid, jsonb) from public, anon;
grant execute on function public.vendor_option_half_pricing_save(uuid, uuid, jsonb) to authenticated;

-- =====================================================================================================
-- 2. Orders on Restaurant shops: the menu an order was taken on, and catering orders (scheduled, priced by the quote)
-- =====================================================================================================
-- runs first among the insert triggers: a catering order never gets a combo deal (the shop already priced it)
create or replace function public.orders_rs_first_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if nullif(current_setting('cc.catering', true), '') is not null then perform set_config('cc.deal', '', true); end if;
  return new;
end $$;
revoke all on function public.orders_rs_first_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_00_catering on public.orders;
create trigger trg_orders_00_catering before insert on public.orders for each row execute function public.orders_rs_first_trg();

-- after the hours checks, before the money trigger (trg_orders_zz_tax_delivery)
create or replace function public.orders_rs_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare qid text := nullif(current_setting('cc.catering', true), ''); r public.shop_requests;
begin
  new.is_catering := false; new.scheduled_for := null; new.quote_id := null; new.menu_name := null;
  if qid is not null then
    select rq.* into r from public.shop_requests rq join public.shop_quotes q on q.request_id = rq.id
     where q.id::text = qid and q.vendor_id = new.vendor_id;
    if found then
      new.is_catering := true; new.quote_id := qid::uuid; new.scheduled_for := r.event_at;
      new.placed_while_closed := false; new.ready_estimate_at := r.event_at; new.menu_name := 'Catering';
      return new;
    end if;
  end if;
  if coalesce(public._shop_has_template(new.vendor_id, 'restaurant'), false) then
    select left(string_agg(m.name, ', ' order by m.position, m.starts_at), 80) into new.menu_name
      from public._rs_menus_at(new.vendor_id, case when new.placed_while_closed then coalesce(new.ready_estimate_at, now()) else now() end) m;
  end if;
  return new;
end $$;
revoke all on function public.orders_rs_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_zy_restaurant on public.orders;
create trigger trg_orders_zy_restaurant before insert on public.orders for each row execute function public.orders_rs_trg();

-- the catering fields are fixed once placed
create or replace function public.orders_rs_lock_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  new.is_catering := old.is_catering; new.scheduled_for := old.scheduled_for; new.quote_id := old.quote_id; new.menu_name := old.menu_name;
  return new;
end $$;
revoke all on function public.orders_rs_lock_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_rs_lock on public.orders;
create trigger trg_orders_rs_lock before update of is_catering, scheduled_for, quote_id, menu_name on public.orders
  for each row execute function public.orders_rs_lock_trg();

-- v1.24 hours check, unchanged except that a catering order (already scheduled for its date) is not stopped by today's hours
create or replace function public.orders_template_hours_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.vendor_template_settings; mins int; base timestamptz; nx timestamptz; nm text;
begin
  if nullif(current_setting('cc.catering', true), '') is not null then return new; end if;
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

-- =====================================================================================================
-- 3. Restaurant setup in the Studio (owner and sub-admin: products_edit; the shop must use the Restaurant template)
-- =====================================================================================================
create or replace function public._rs_editor(p_vendor uuid) returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public._opt_editor(p_vendor, false);
  if not coalesce(public._shop_has_template(p_vendor, 'restaurant'), false) then
    raise exception 'Menus, dietary tags and catering are part of the Restaurant template. Choose it in the Storefront tab first.'; end if;
end $$;
revoke all on function public._rs_editor(uuid) from public, anon, authenticated;

create or replace function public._rs_menu_json(m public.shop_menus) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', m.id, 'name', m.name, 'days', to_jsonb(m.days), 'starts', to_char(m.starts_at, 'HH24:MI'), 'ends', to_char(m.ends_at, 'HH24:MI'),
    'label', public._rs_fmt(m.starts_at) || ' to ' || public._rs_fmt(m.ends_at), 'active', m.active, 'position', m.position,
    'section_ids', to_jsonb(m.section_ids), 'product_ids', to_jsonb(m.product_ids),
    'serving', m.active and exists (select 1 from public._rs_menus_at(m.vendor_id, now()) x where x.id = m.id),
    'items', coalesce((select jsonb_agg(p.id order by p.name) from public.products p
       where p.vendor_id = m.vendor_id and p.active and (p.id = any(m.product_ids) or (p.section_id is not null and p.section_id = any(m.section_ids)))), '[]'::jsonb));
$$;
revoke all on function public._rs_menu_json(public.shop_menus) from public, anon, authenticated;

create or replace function public._rs_catering_json(p_vendor uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('enabled', coalesce(s.catering_enabled, false), 'notice_hours', coalesce(s.catering_notice_hours, 48),
    'min_people', s.catering_min_people, 'min_order_xcd', s.catering_min_order_xcd, 'days', to_jsonb(coalesce(s.catering_days, '{0,1,2,3,4,5,6}')),
    'note', s.catering_note, 'earliest', now() + make_interval(hours => coalesce(s.catering_notice_hours, 48)))
    from (select 1) one left join public.vendor_template_settings s on s.vendor_id = p_vendor;
$$;
revoke all on function public._rs_catering_json(uuid) from public, anon, authenticated;

-- everything the Restaurant Studio needs (the shop team can look)
create or replace function public.vendor_restaurant_setup(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'products_view') then raise exception 'Only the shop team can see the restaurant setup'; end if;
  return jsonb_build_object(
    'is_restaurant', coalesce(public._shop_has_template(p_vendor, 'restaurant'), false),
    'can_edit', public.vendor_perm(p_vendor, 'products_edit') and coalesce(public._shop_has_template(p_vendor, 'restaurant'), false),
    'can_quote', public.vendor_perm(p_vendor, 'products_edit'),
    'template_live', public._template_live(p_vendor),
    'menus', coalesce((select jsonb_agg(public._rs_menu_json(m) order by m.position, m.starts_at) from public.shop_menus m where m.vendor_id = p_vendor), '[]'::jsonb),
    'sections', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by s.position, s.name) from public.shop_sections s where s.vendor_id = p_vendor), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price_xcd', p.price_xcd, 'active', p.active, 'section_id', p.section_id,
        'dietary', to_jsonb(p.dietary), 'catering_only', p.catering_only, 'has_options', p.has_options, 'preset_mode', p.preset_mode,
        'sold_out', coalesce(p.sold_out_until > now(), false)) order by p.name) from public.products p where p.vendor_id = p_vendor), '[]'::jsonb),
    'options', coalesce((select jsonb_agg(jsonb_build_object('id', it.id, 'name', it.name, 'group', og.name, 'group_id', og.id, 'tags', to_jsonb(it.tags),
        'sold_out', it.sold_out) order by og.position, og.name, it.position, it.name)
        from public.option_items it join public.option_groups og on og.id = it.group_id where og.vendor_id = p_vendor and og.active and it.active), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', og.id, 'name', og.name, 'is_size', og.is_size,
        'product_ids', coalesce((select jsonb_agg(l.product_id) from public.product_option_groups l where l.group_id = og.id), '[]'::jsonb)) order by og.position, og.name)
        from public.option_groups og where og.vendor_id = p_vendor and og.active), '[]'::jsonb),
    'catering', public._rs_catering_json(p_vendor),
    'requests_waiting', (select count(*) from public.shop_requests r where r.vendor_id = p_vendor and r.status = 'new' and r.event_at > now()));
end $$;
revoke all on function public.vendor_restaurant_setup(uuid) from public, anon;
grant execute on function public.vendor_restaurant_setup(uuid) to authenticated;

-- save all menus at once. p_menus: [{id?, name, days:[0..6] (0 = Sunday), starts:"HH:MI", ends:"HH:MI", active, section_ids, product_ids}]
-- Menus left out are deleted (past orders keep the menu name they were taken on).
create or replace function public.vendor_menus_save(p_vendor uuid, p_menus jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare e jsonb; mid uuid; nm text; ds int[]; st time; en time; secs uuid[]; prods uuid[]; keep uuid[] := '{}'; i int := 0; act boolean;
begin
  perform public._rs_editor(p_vendor);
  if p_menus is null or jsonb_typeof(p_menus) <> 'array' then raise exception 'Menus must be a list'; end if;
  if jsonb_array_length(p_menus) > 8 then raise exception 'Up to 8 menus'; end if;
  if (select count(distinct lower(btrim(z->>'name'))) from jsonb_array_elements(p_menus) z) < jsonb_array_length(p_menus) then
    raise exception 'Two menus have the same name'; end if;
  -- the old names step aside while the new list is written (names are unique per shop)
  update public.shop_menus set name = id::text where vendor_id = p_vendor;
  for e in select * from jsonb_array_elements(p_menus) loop
    i := i + 1;
    if jsonb_typeof(e) <> 'object' then raise exception 'Check menu %', i; end if;
    nm := btrim(coalesce(e->>'name', ''));
    if char_length(nm) not between 1 and 40 then raise exception 'Give each menu a name (up to 40 characters)'; end if;
    begin
      mid := nullif(e->>'id', '')::uuid;
      select coalesce(array_agg(distinct x::int), '{}') into ds from jsonb_array_elements_text(coalesce(e->'days', '[0,1,2,3,4,5,6]'::jsonb)) x;
      st := (e->>'starts')::time; en := (e->>'ends')::time;
      select coalesce(array_agg(distinct x::uuid), '{}') into secs from jsonb_array_elements_text(coalesce(e->'section_ids', '[]'::jsonb)) x;
      select coalesce(array_agg(distinct x::uuid), '{}') into prods from jsonb_array_elements_text(coalesce(e->'product_ids', '[]'::jsonb)) x;
    exception when others then raise exception 'Check the days, times and dishes of the % menu', nm; end;
    if st is null or en is null then raise exception 'Set a start and end time for the % menu', nm; end if;
    if st >= en then raise exception 'The % menu must end after it starts (menus cannot run past midnight)', nm; end if;
    if cardinality(ds) = 0 or not ds <@ '{0,1,2,3,4,5,6}'::int[] then raise exception 'Choose the days for the % menu', nm; end if;
    if cardinality(prods) > 300 or cardinality(secs) > 50 then raise exception 'Too many dishes on the % menu', nm; end if;
    if exists (select 1 from unnest(secs) x where not exists (select 1 from public.shop_sections s where s.id = x and s.vendor_id = p_vendor)) then
      raise exception 'A section on the % menu belongs to another shop', nm; end if;
    if exists (select 1 from unnest(prods) x where not exists (select 1 from public.products p where p.id = x and p.vendor_id = p_vendor)) then
      raise exception 'A dish on the % menu belongs to another shop', nm; end if;
    act := coalesce((e->>'active')::boolean, true);
    if mid is not null and not exists (select 1 from public.shop_menus where id = mid and vendor_id = p_vendor) then mid := null; end if;
    if mid = any(keep) then mid := null; end if;
    if mid is null then
      insert into public.shop_menus(vendor_id, name, days, starts_at, ends_at, section_ids, product_ids, position, active)
      values (p_vendor, nm, ds, st, en, secs, prods, i, act) returning id into mid;
    else
      update public.shop_menus set name = nm, days = ds, starts_at = st, ends_at = en, section_ids = secs, product_ids = prods, position = i,
             active = act, updated_at = now() where id = mid;
    end if;
    keep := keep || mid;
  end loop;
  delete from public.shop_menus where vendor_id = p_vendor and not (id = any(keep));
  perform public._audit(p_vendor, 'menus_saved', null, jsonb_build_object('menus', cardinality(keep)));
  return coalesce((select jsonb_agg(public._rs_menu_json(m) order by m.position) from public.shop_menus m where m.vendor_id = p_vendor), '[]'::jsonb);
end $$;
revoke all on function public.vendor_menus_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_menus_save(uuid, jsonb) to authenticated;

-- dietary tags and catering-only flags. p: {products: {id: {dietary: [..], catering_only: bool}}, options: {id: [..]}}
create or replace function public.vendor_dietary_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare k text; v jsonb; tg text[]; n int := 0;
begin
  perform public._rs_editor(p_vendor);
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Nothing to save'; end if;
  for k, v in select * from jsonb_each(coalesce(p->'products', '{}'::jsonb)) loop
    n := n + 1; if n > 500 then raise exception 'Too many dishes at once'; end if;
    if k !~* '^[0-9a-f-]{36}$' or not exists (select 1 from public.products where id = k::uuid and vendor_id = p_vendor) then
      raise exception 'A dish belongs to another shop'; end if;
    if v ? 'dietary' then
      begin select coalesce(array_agg(distinct x), '{}') into tg from jsonb_array_elements_text(v->'dietary') x; exception when others then raise exception 'Check the dietary tags'; end;
      if not public._rs_diet_ok(tg) then raise exception 'Dietary tags can be vegetarian, vegan, spicy, gluten-free, dairy-free or contains nuts'; end if;
      perform set_config('cc.opt_internal', '1', true);
      update public.products set dietary = tg where id = k::uuid;
    end if;
    if v ? 'catering_only' then
      perform set_config('cc.opt_internal', '1', true);
      update public.products set catering_only = coalesce((v->>'catering_only')::boolean, false) where id = k::uuid;
    end if;
    perform set_config('cc.opt_internal', '', true);
  end loop;
  for k, v in select * from jsonb_each(coalesce(p->'options', '{}'::jsonb)) loop
    n := n + 1; if n > 500 then raise exception 'Too many options at once'; end if;
    if k !~* '^[0-9a-f-]{36}$' or not exists (select 1 from public.option_items where id = k::uuid and vendor_id = p_vendor) then
      raise exception 'An option belongs to another shop'; end if;
    begin select coalesce(array_agg(distinct x), '{}') into tg from jsonb_array_elements_text(v) x; exception when others then raise exception 'Check the dietary tags'; end;
    if not public._rs_diet_ok(tg) then raise exception 'Dietary tags can be vegetarian, vegan, spicy, gluten-free, dairy-free or contains nuts'; end if;
    update public.option_items set tags = tg, updated_at = now() where id = k::uuid;
  end loop;
  return jsonb_build_object('saved', n);
end $$;
revoke all on function public.vendor_dietary_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_dietary_save(uuid, jsonb) to authenticated;

-- catering settings. p: {enabled, notice_hours, min_people, min_order_xcd, days, note}
create or replace function public.vendor_catering_settings_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare en boolean; nh int; mp int; mo numeric; ds int[]; nt text;
begin
  perform public._rs_editor(p_vendor);
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Nothing to save'; end if;
  begin
    en := coalesce((p->>'enabled')::boolean, false);
    nh := coalesce(nullif(p->>'notice_hours', '')::int, 48);
    mp := nullif(p->>'min_people', '')::int;
    mo := nullif(p->>'min_order_xcd', '')::numeric;
    select coalesce(array_agg(distinct x::int), '{}') into ds from jsonb_array_elements_text(coalesce(p->'days', '[0,1,2,3,4,5,6]'::jsonb)) x;
  exception when others then raise exception 'Check the catering settings'; end;
  nt := nullif(btrim(coalesce(p->>'note', '')), '');
  if nh not between 1 and 720 then raise exception 'Notice must be 1 to 720 hours (30 days)'; end if;
  if mp is not null and mp not between 1 and 5000 then raise exception 'Minimum head count must be 1 to 5000'; end if;
  if mo is not null and (mo < 0 or mo > 100000 or mo <> round(mo, 2)) then raise exception 'Minimum order must be EC$0 to EC$100,000'; end if;
  if cardinality(ds) = 0 or not ds <@ '{0,1,2,3,4,5,6}'::int[] then raise exception 'Choose at least one day for catering'; end if;
  if char_length(coalesce(nt, '')) > 300 then raise exception 'The note can be up to 300 characters'; end if;
  insert into public.vendor_template_settings(vendor_id, catering_enabled, catering_notice_hours, catering_min_people, catering_min_order_xcd, catering_days, catering_note, updated_at, updated_by)
  values (p_vendor, en, nh, mp, mo, ds, nt, now(), auth.uid())
  on conflict (vendor_id) do update set catering_enabled = excluded.catering_enabled, catering_notice_hours = excluded.catering_notice_hours,
    catering_min_people = excluded.catering_min_people, catering_min_order_xcd = excluded.catering_min_order_xcd, catering_days = excluded.catering_days,
    catering_note = excluded.catering_note, updated_at = now(), updated_by = auth.uid();
  perform public._audit(p_vendor, 'catering_settings', null, jsonb_build_object('enabled', en, 'notice_hours', nh));
  return public._rs_catering_json(p_vendor);
end $$;
revoke all on function public.vendor_catering_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_catering_settings_save(uuid, jsonb) to authenticated;

-- ready-made option groups for a menu: Portion (Regular / Large), Sides (pick 2, included) and Add-ons, attached to the dishes chosen.
-- p: {product_ids: [..], notes: true}. Groups that already exist (same name) are reused, never duplicated.
create or replace function public.vendor_restaurant_starter(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare made text[] := '{}'; gid uuid; g jsonb; pid uuid; n int := 0; pos int; nm text;
  defs jsonb := '[
    {"name":"Portion","required":true,"min_picks":1,"max_picks":1,"free_picks":0,"free_rule":"included","is_size":true,"price_mode":"flat","position":1,
     "options":[{"name":"Regular","price_xcd":0,"included":true},{"name":"Large","price_xcd":10}]},
    {"name":"Sides","required":false,"min_picks":0,"max_picks":2,"free_picks":2,"free_rule":"first","price_mode":"flat","position":2,
     "options":[{"name":"Rice and peas","price_xcd":0},{"name":"Macaroni pie","price_xcd":0},{"name":"Green salad","price_xcd":0},{"name":"Fried plantain","price_xcd":0},{"name":"Ground provisions","price_xcd":0}]},
    {"name":"Add-ons","required":false,"min_picks":0,"max_picks":5,"free_picks":0,"free_rule":"cheapest","price_mode":"flat","position":3,
     "options":[{"name":"Extra meat","price_xcd":8},{"name":"Extra sauce","price_xcd":2},{"name":"Fried egg","price_xcd":3},{"name":"Cheese","price_xcd":2.5}]}]';
  pids uuid[];
begin
  perform public._rs_editor(p_vendor);
  perform public._opt_editor(p_vendor, true);
  begin select coalesce(array_agg(distinct x::uuid), '{}') into pids from jsonb_array_elements_text(coalesce(p->'product_ids', '[]'::jsonb)) x;
  exception when others then raise exception 'Choose the dishes'; end;
  if cardinality(pids) > 200 then raise exception 'Up to 200 dishes at once'; end if;
  if exists (select 1 from unnest(pids) x where not exists (select 1 from public.products pr where pr.id = x and pr.vendor_id = p_vendor)) then
    raise exception 'A dish belongs to another shop'; end if;
  for g in select * from jsonb_array_elements(defs) loop
    nm := g->>'name';
    select id into gid from public.option_groups where vendor_id = p_vendor and lower(name) = lower(nm) and active limit 1;
    if gid is null then
      gid := (public.vendor_option_group_save(p_vendor, g)->>'id')::uuid; made := made || nm;
    end if;
    foreach pid in array pids loop
      if exists (select 1 from public.product_option_groups where product_id = pid and group_id = gid) then continue; end if;
      if (g->>'is_size')::boolean is true and exists (select 1 from public.product_option_groups l join public.option_groups og on og.id = l.group_id
                                                        where l.product_id = pid and og.is_size and og.active) then continue; end if;
      select coalesce(max(position), 0) + 1 into pos from public.product_option_groups where product_id = pid;
      insert into public.product_option_groups(product_id, group_id, vendor_id, position) values (pid, gid, p_vendor, pos);
      n := n + 1;
    end loop;
    gid := null;
  end loop;
  if coalesce((p->>'notes')::boolean, true) and cardinality(pids) > 0 then
    perform set_config('cc.opt_internal', '1', true);
    update public.products set line_note_enabled = true where id = any(pids) and vendor_id = p_vendor;
    perform set_config('cc.opt_internal', '', true);
  end if;
  perform public._opt_refresh(p_vendor);
  perform public._audit(p_vendor, 'restaurant_starter', null, jsonb_build_object('groups_made', to_jsonb(made), 'links', n));
  return jsonb_build_object('groups_made', to_jsonb(made), 'links_added', n);
end $$;
revoke all on function public.vendor_restaurant_starter(uuid, jsonb) from public, anon;
grant execute on function public.vendor_restaurant_starter(uuid, jsonb) to authenticated;

-- =====================================================================================================
-- 4. The public menu (anyone): menus and what is served now, dietary tags, catering-only dishes, catering settings
-- =====================================================================================================
create or replace function public.restaurant_menu(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not exists (select 1 from public.vendors where id = p_vendor and status = 'approved') then return null; end if;
  if not coalesce(public._shop_has_template(p_vendor, 'restaurant'), false) then return null; end if;
  return jsonb_build_object(
    'now', now(), 'now_local', to_char(now() at time zone 'America/Grenada', 'FMDay FMHH12:MI AM'),
    'menus', coalesce((select jsonb_agg(public._rs_menu_json(m) - 'section_ids' - 'product_ids' order by m.position, m.starts_at)
                         from public.shop_menus m where m.vendor_id = p_vendor and m.active), '[]'::jsonb),
    'serving', coalesce((select jsonb_agg(m.id) from public._rs_menus_at(p_vendor, now()) m), '[]'::jsonb),
    'open_now', public._shop_open_at(p_vendor, now()),
    'dietary', coalesce((select jsonb_object_agg(p.id, to_jsonb(p.dietary)) from public.products p
                           where p.vendor_id = p_vendor and p.active and cardinality(p.dietary) > 0), '{}'::jsonb),
    'option_tags', coalesce((select jsonb_object_agg(it.id, to_jsonb(it.tags)) from public.option_items it
                               where it.vendor_id = p_vendor and it.active and cardinality(it.tags) > 0), '{}'::jsonb),
    'catering_only', coalesce((select jsonb_agg(p.id) from public.products p where p.vendor_id = p_vendor and p.active and p.catering_only), '[]'::jsonb),
    'catering', public._rs_catering_json(p_vendor));
end $$;
revoke all on function public.restaurant_menu(uuid) from public;
grant execute on function public.restaurant_menu(uuid) to anon, authenticated;

-- =====================================================================================================
-- 5. Catering requests and quotes (B12). Notices are in-app only. Quote prices are set by the shop and locked here.
-- =====================================================================================================
create or replace function public._rs_expire() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.shop_quotes set status = 'expired', decided_at = now() where status = 'open' and expires_at <= now();
  update public.shop_requests set status = 'expired', updated_at = now() where status in ('new','quoted') and event_at <= now();
end $$;
revoke all on function public._rs_expire() from public, anon, authenticated;

create or replace function public._rs_req_json(p_req uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', r.id, 'vendor_id', r.vendor_id, 'vendor_name', v.name, 'storefront_id', r.storefront_id,
    'storefront_name', (select s.name from public.storefronts s where s.id = r.storefront_id),
    'customer_name', coalesce(nullif(r.contact_name, ''), pf.full_name), 'contact_phone', r.contact_phone,
    'status', r.status, 'event_at', r.event_at, 'event_local', to_char(r.event_at at time zone 'America/Grenada', 'FMDay FMDD FMMonth YYYY, FMHH12:MI AM'),
    'people', r.people, 'budget_xcd', r.budget_xcd, 'details', r.details, 'created_at', r.created_at,
    'order_id', r.order_id, 'order_number', (select o.order_number from public.orders o where o.id = r.order_id),
    'messages', coalesce((select jsonb_agg(jsonb_build_object('from_shop', m.from_shop, 'body', m.body, 'at', m.created_at) order by m.id)
                            from public.shop_request_messages m where m.request_id = r.id), '[]'::jsonb),
    'quotes', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'status', q.status, 'total_xcd', q.total_xcd, 'note', q.note,
        'expires_at', q.expires_at, 'created_at', q.created_at,
        'lines', coalesce((select jsonb_agg(jsonb_build_object('product_id', l.product_id, 'name', p.name, 'qty', l.qty, 'unit_price_xcd', l.unit_price_xcd,
                   'line_total_xcd', round(l.qty * l.unit_price_xcd, 2), 'note', l.note) order by l.position)
                   from public.shop_quote_lines l join public.products p on p.id = l.product_id where l.quote_id = q.id), '[]'::jsonb))
        order by q.created_at desc) from public.shop_quotes q where q.request_id = r.id), '[]'::jsonb))
    from public.shop_requests r join public.vendors v on v.id = r.vendor_id left join public.profiles pf on pf.id = r.customer_id
   where r.id = p_req;
$$;
revoke all on function public._rs_req_json(uuid) from public, anon, authenticated;

-- customer: ask for catering. p: {storefront_id?, event_at, people, budget_xcd?, details, contact_name?, contact_phone}
create or replace function public.catering_request_submit(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare uid uuid := auth.uid(); s public.vendor_template_settings; ev timestamptz; ppl int; bud numeric; det text; cn text; ph text; sid uuid;
  sf public.storefronts; rid uuid; vname text; who uuid;
begin
  if uid is null then raise exception 'Please log in to plan a catering order'; end if;
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Fill in the catering form'; end if;
  select name into vname from public.vendors where id = p_vendor and status = 'approved';
  if not found or not coalesce(public._shop_has_template(p_vendor, 'restaurant'), false) then raise exception 'This shop does not take catering requests'; end if;
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  if not coalesce(s.catering_enabled, false) then raise exception '% is not taking catering requests right now', vname; end if;
  if public.vendor_role(p_vendor) is not null then raise exception 'You cannot send a catering request to your own shop'; end if;
  begin
    ev := (p->>'event_at')::timestamptz; ppl := (p->>'people')::int; bud := nullif(p->>'budget_xcd', '')::numeric;
    sid := nullif(p->>'storefront_id', '')::uuid;
  exception when others then raise exception 'Check the date, time and head count'; end;
  if ev is null then raise exception 'Choose the date and time of your event'; end if;
  if ev < now() + make_interval(hours => s.catering_notice_hours) then
    raise exception 'CATERING_NOTICE: % needs at least % hours'' notice for catering. The earliest is %.', vname, s.catering_notice_hours,
      to_char((now() + make_interval(hours => s.catering_notice_hours)) at time zone 'America/Grenada', 'FMDay FMDD FMMonth, FMHH12:MI AM'); end if;
  if ev > now() + interval '180 days' then raise exception 'Catering can be booked up to 6 months ahead'; end if;
  if not (extract(dow from ev at time zone 'America/Grenada')::int = any(s.catering_days)) then
    raise exception '% does not cater on %s', vname, to_char(ev at time zone 'America/Grenada', 'FMDay'); end if;
  if ppl is null or ppl not between 1 and 5000 then raise exception 'Enter how many people (1 to 5000)'; end if;
  if s.catering_min_people is not null and ppl < s.catering_min_people then
    raise exception '% caters for at least % people', vname, s.catering_min_people; end if;
  if bud is not null and (bud < 0 or bud > 100000 or bud <> round(bud, 2)) then raise exception 'Check the budget'; end if;
  det := btrim(coalesce(p->>'details', ''));
  if char_length(det) not between 1 and 1000 then raise exception 'Tell the shop what you would like (up to 1000 characters)'; end if;
  cn := nullif(left(btrim(coalesce(p->>'contact_name', '')), 80), '');
  ph := regexp_replace(coalesce(p->>'contact_phone', ''), '[^0-9+]', '', 'g');
  if char_length(ph) not between 7 and 20 then raise exception 'Enter a phone number the shop can call'; end if;
  if (select count(*) from public.shop_requests where customer_id = uid and vendor_id = p_vendor and status in ('new','quoted')) >= 5 then
    raise exception 'You already have 5 open catering requests with this shop'; end if;
  if (select count(*) from public.shop_requests where customer_id = uid and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Too many catering requests today. Please try again tomorrow.'; end if;
  if sid is not null then
    select * into sf from public.storefronts where id = sid and vendor_id = p_vendor;
    if not found or not public._sf_active(sf) then raise exception 'That pickup location was not found'; end if;
  else sid := public._sf_primary(p_vendor); end if;
  insert into public.shop_requests(vendor_id, storefront_id, customer_id, event_at, people, budget_xcd, details, contact_name, contact_phone)
  values (p_vendor, sid, uid, ev, ppl, bud, det, cn, ph) returning id into rid;
  for who in select * from public._rt_team(p_vendor, 'orders_view') loop
    perform public._rt_add(who, 'catering_request', 'New catering request: ' || ppl || ' people',
      to_char(ev at time zone 'America/Grenada', 'FMDay FMDD FMMonth, FMHH12:MI AM') || '. ' || left(det, 120),
      'dashboard-vendor.html#storefront', 'vendor', p_vendor, p_vendor);
  end loop;
  return public._rs_req_json(rid);
end $$;
revoke all on function public.catering_request_submit(uuid, jsonb) from public, anon;
grant execute on function public.catering_request_submit(uuid, jsonb) to authenticated;

-- customer: my requests (optionally for one shop)
create or replace function public.my_catering_requests(p_vendor uuid default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  perform public._rs_expire();
  return coalesce((select jsonb_agg(public._rs_req_json(r.id) order by r.created_at desc) from (select id, created_at from public.shop_requests
           where customer_id = auth.uid() and (p_vendor is null or vendor_id = p_vendor) order by created_at desc limit 30) r), '[]'::jsonb);
end $$;
revoke all on function public.my_catering_requests(uuid) from public, anon;
grant execute on function public.my_catering_requests(uuid) to authenticated;

-- shop: the requests inbox (the shop team with orders_view)
create or replace function public.vendor_catering_inbox(p_vendor uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'orders_view') then raise exception 'Only the shop team can see catering requests'; end if;
  perform public._rs_expire();
  return jsonb_build_object('can_quote', public.vendor_perm(p_vendor, 'products_edit'), 'can_reply', public.vendor_perm(p_vendor, 'orders_update'),
    'requests', coalesce((select jsonb_agg(public._rs_req_json(r.id) order by (r.status in ('new','quoted')) desc, r.event_at)
       from (select id, status, event_at from public.shop_requests where vendor_id = p_vendor order by created_at desc limit 60) r), '[]'::jsonb));
end $$;
revoke all on function public.vendor_catering_inbox(uuid) from public, anon;
grant execute on function public.vendor_catering_inbox(uuid) to authenticated;

-- either side: a message on a request
create or replace function public.catering_request_message(p_request uuid, p_body text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.shop_requests; shop boolean; b text := btrim(coalesce(p_body, '')); who uuid;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select * into r from public.shop_requests where id = p_request;
  if not found then raise exception 'Request not found'; end if;
  shop := public.vendor_perm(r.vendor_id, 'orders_update');
  if r.customer_id <> auth.uid() and not shop then raise exception 'Request not found'; end if;
  if r.status in ('cancelled','expired','declined') then raise exception 'This request is closed'; end if;
  if char_length(b) not between 1 and 1000 then raise exception 'Write a message (up to 1000 characters)'; end if;
  if (select count(*) from public.shop_request_messages where request_id = r.id) >= 100 then raise exception 'This conversation is full'; end if;
  shop := shop and r.customer_id <> auth.uid();
  insert into public.shop_request_messages(request_id, author_id, from_shop, body) values (r.id, auth.uid(), shop, b);
  if shop then
    perform public._rt_add(r.customer_id, 'catering_message', 'Message about your catering request', left(b, 200),
      'vendor.html?id=' || r.vendor_id || '#catering', 'vendor', r.vendor_id, r.vendor_id);
  else
    for who in select * from public._rt_team(r.vendor_id, 'orders_view') loop
      perform public._rt_add(who, 'catering_message', 'Message on a catering request', left(b, 200), 'dashboard-vendor.html#storefront', 'vendor', r.vendor_id, r.vendor_id);
    end loop;
  end if;
  return public._rs_req_json(r.id);
end $$;
revoke all on function public.catering_request_message(uuid, text) from public, anon;
grant execute on function public.catering_request_message(uuid, text) to authenticated;

-- shop (owner or sub-admin: products_edit): send a priced quote. p: {lines: [{product_id, qty, unit_price_xcd, note?}], note?, expires_at?}
create or replace function public.vendor_catering_quote_send(p_vendor uuid, p_request uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.shop_requests; e jsonb; pid uuid; q int; up numeric; ln text; tot numeric := 0; ex timestamptz; qid uuid; i int := 0; nt text;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'products_edit') then raise exception 'Only the shop owner or a sub-admin can send a quote'; end if;
  perform public._rs_expire();
  select * into r from public.shop_requests where id = p_request and vendor_id = p_vendor;
  if not found then raise exception 'Request not found'; end if;
  if r.status not in ('new','quoted') then raise exception 'This request is %', r.status; end if;
  if p is null or jsonb_typeof(p->'lines') <> 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Add at least one dish to the quote'; end if;
  if jsonb_array_length(p->'lines') > 30 then raise exception 'Up to 30 lines in a quote'; end if;
  begin ex := coalesce(nullif(p->>'expires_at', '')::timestamptz, least(now() + interval '7 days', r.event_at - interval '1 hour'));
  exception when others then raise exception 'Check the date the quote expires'; end;
  if ex <= now() then raise exception 'The quote must still be open when the customer reads it'; end if;
  if ex > r.event_at then raise exception 'The quote must expire before the event'; end if;
  nt := nullif(btrim(coalesce(p->>'note', '')), '');
  if char_length(coalesce(nt, '')) > 500 then raise exception 'The quote note can be up to 500 characters'; end if;
  update public.shop_quotes set status = 'withdrawn', decided_at = now() where request_id = r.id and status = 'open';
  insert into public.shop_quotes(request_id, vendor_id, total_xcd, note, expires_at, created_by) values (r.id, p_vendor, 0, nt, ex, auth.uid()) returning id into qid;
  for e in select * from jsonb_array_elements(p->'lines') loop
    i := i + 1;
    begin pid := (e->>'product_id')::uuid; q := (e->>'qty')::int; up := (e->>'unit_price_xcd')::numeric;
    exception when others then raise exception 'Check line % of the quote', i; end;
    if pid is null or not exists (select 1 from public.products where id = pid and vendor_id = p_vendor and active) then
      raise exception 'Line %: choose one of your dishes or trays', i; end if;
    if q is null or q not between 1 and 99 then raise exception 'Line %: quantity 1 to 99', i; end if;
    if up is null or up < 0 or up > 10000 or up <> round(up, 2) then raise exception 'Line %: price EC$0 to EC$10,000', i; end if;
    ln := nullif(left(btrim(coalesce(e->>'note', '')), 120), '');
    if exists (select 1 from public.shop_quote_lines where quote_id = qid and product_id = pid) then
      raise exception 'Line %: each dish once (change the quantity instead)', i; end if;
    insert into public.shop_quote_lines(quote_id, product_id, qty, unit_price_xcd, note, position) values (qid, pid, q, up, ln, i);
    tot := tot + round(q * up, 2);
  end loop;
  if tot > 100000 then raise exception 'A quote can be up to EC$100,000'; end if;
  update public.shop_quotes set total_xcd = tot where id = qid;
  update public.shop_requests set status = 'quoted', updated_at = now() where id = r.id;
  perform public._rt_add(r.customer_id, 'catering_quote', 'Your catering quote: ' || public._rt_money(tot),
    'From ' || (select name from public.vendors where id = p_vendor) || '. Open it to accept or decline.',
    'vendor.html?id=' || p_vendor || '#catering', 'vendor', p_vendor, p_vendor);
  perform public._audit(p_vendor, 'catering_quote', null, jsonb_build_object('request_id', r.id, 'quote_id', qid, 'total', tot));
  return public._rs_req_json(r.id);
end $$;
revoke all on function public.vendor_catering_quote_send(uuid, uuid, jsonb) from public, anon;
grant execute on function public.vendor_catering_quote_send(uuid, uuid, jsonb) to authenticated;

-- shop: decline a request (with a reason the customer sees)
create or replace function public.vendor_catering_decline(p_vendor uuid, p_request uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.shop_requests; why text := nullif(left(btrim(coalesce(p_reason, '')), 500), '');
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if not public.vendor_perm(p_vendor, 'orders_update') then raise exception 'Only the shop team can answer catering requests'; end if;
  select * into r from public.shop_requests where id = p_request and vendor_id = p_vendor;
  if not found then raise exception 'Request not found'; end if;
  if r.status not in ('new','quoted') then raise exception 'This request is %', r.status; end if;
  update public.shop_quotes set status = 'withdrawn', decided_at = now() where request_id = r.id and status = 'open';
  update public.shop_requests set status = 'declined', updated_at = now() where id = r.id;
  if why is not null then insert into public.shop_request_messages(request_id, author_id, from_shop, body) values (r.id, auth.uid(), true, why); end if;
  perform public._rt_add(r.customer_id, 'catering_declined', 'Catering request declined', coalesce(why, 'The shop cannot take this catering order.'),
    'vendor.html?id=' || p_vendor || '#catering', 'vendor', p_vendor, p_vendor);
  return public._rs_req_json(r.id);
end $$;
revoke all on function public.vendor_catering_decline(uuid, uuid, text) from public, anon;
grant execute on function public.vendor_catering_decline(uuid, uuid, text) to authenticated;

-- customer: cancel my request (before it becomes an order)
create or replace function public.catering_request_cancel(p_request uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.shop_requests; who uuid;
begin
  select * into r from public.shop_requests where id = p_request and customer_id = auth.uid();
  if not found then raise exception 'Request not found'; end if;
  if r.status not in ('new','quoted') then raise exception 'This request is %', r.status; end if;
  update public.shop_quotes set status = 'withdrawn', decided_at = now() where request_id = r.id and status = 'open';
  update public.shop_requests set status = 'cancelled', updated_at = now() where id = r.id;
  for who in select * from public._rt_team(r.vendor_id, 'orders_view') loop
    perform public._rt_add(who, 'catering_cancelled', 'Catering request cancelled by the customer', null, 'dashboard-vendor.html#storefront', 'vendor', r.vendor_id, r.vendor_id);
  end loop;
  return public._rs_req_json(r.id);
end $$;
revoke all on function public.catering_request_cancel(uuid) from public, anon;
grant execute on function public.catering_request_cancel(uuid) to authenticated;

-- customer: decline a quote (the shop may send another)
create or replace function public.catering_quote_decline(p_quote uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.shop_quotes; r public.shop_requests; who uuid;
begin
  select * into q from public.shop_quotes where id = p_quote;
  select * into r from public.shop_requests where id = q.request_id and customer_id = auth.uid();
  if q.id is null or r.id is null then raise exception 'Quote not found'; end if;
  if q.status <> 'open' then raise exception 'This quote is %', q.status; end if;
  update public.shop_quotes set status = 'declined', decided_at = now() where id = q.id;
  update public.shop_requests set status = 'new', updated_at = now() where id = r.id and status = 'quoted';
  for who in select * from public._rt_team(r.vendor_id, 'orders_view') loop
    perform public._rt_add(who, 'catering_message', 'Catering quote declined', 'The customer declined your quote. You can send another.', 'dashboard-vendor.html#storefront', 'vendor', r.vendor_id, r.vendor_id);
  end loop;
  return public._rs_req_json(r.id);
end $$;
revoke all on function public.catering_quote_decline(uuid) from public, anon;
grant execute on function public.catering_quote_decline(uuid) to authenticated;

-- customer: accept a quote. The order goes through the normal place order path (place_order_v2) at the quoted prices, scheduled for the
-- event, picked up at the request's location. Paid like any other order (on pickup, or by card where the platform allows it; mock mode).
create or replace function public.catering_quote_accept(p_quote uuid, p_payment text default 'pickup') returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.shop_quotes; r public.shop_requests; res jsonb; cart jsonb; oid uuid; who uuid;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  perform public._rs_expire();
  select * into q from public.shop_quotes where id = p_quote for update;
  select * into r from public.shop_requests where id = q.request_id and customer_id = auth.uid() for update;
  if q.id is null or r.id is null then raise exception 'Quote not found'; end if;
  if q.status <> 'open' then raise exception 'This quote is % and cannot be accepted', q.status; end if;
  if r.status <> 'quoted' then raise exception 'This request is %', r.status; end if;
  select jsonb_agg(jsonb_build_object('product_id', l.product_id, 'quantity', l.qty) order by l.position) into cart from public.shop_quote_lines l where l.quote_id = q.id;
  if exists (select 1 from public.shop_quote_lines l join public.products p on p.id = l.product_id where l.quote_id = q.id and not p.active) then
    raise exception 'A dish on this quote is no longer available. Ask the shop for a new quote.'; end if;
  perform set_config('cc.catering', q.id::text, true);
  begin
    res := public.place_order_v2(cart, jsonb_build_object(r.vendor_id::text, jsonb_build_object('fulfilment', 'pickup', 'storefront_id', r.storefront_id)),
             r.contact_phone, left('Catering for ' || r.people || ' people, ' || to_char(r.event_at at time zone 'America/Grenada', 'FMDay FMDD FMMonth, FMHH12:MI AM')
             || '. ' || r.details, 500), r.contact_name, null, coalesce(p_payment, 'pickup'), null);
  exception when others then perform set_config('cc.catering', '', true); raise; end;
  perform set_config('cc.catering', '', true);
  oid := (res->0->>'id')::uuid;
  update public.shop_quotes set status = 'accepted', decided_at = now() where id = q.id;
  update public.shop_quotes set status = 'withdrawn', decided_at = now() where request_id = r.id and status = 'open';
  update public.shop_requests set status = 'accepted', order_id = oid, updated_at = now() where id = r.id;
  for who in select * from public._rt_team(r.vendor_id, 'orders_view') loop
    perform public._rt_add(who, 'catering_accepted', 'Catering quote accepted: order #' || (res->0->>'order_number'),
      'For ' || to_char(r.event_at at time zone 'America/Grenada', 'FMDay FMDD FMMonth, FMHH12:MI AM') || ', ' || r.people || ' people.',
      'dashboard-vendor.html#orders', 'vendor', r.vendor_id, r.vendor_id);
  end loop;
  return jsonb_build_object('order', res->0, 'request', public._rs_req_json(r.id));
end $$;
revoke all on function public.catering_quote_accept(uuid, text) from public, anon;
grant execute on function public.catering_quote_accept(uuid, text) to authenticated;

-- =====================================================================================================
-- 6. Restaurant insights (analytics permission): top dishes per menu, popular sides and add-ons, catering revenue and quote acceptance
-- =====================================================================================================
create or replace function public.vendor_restaurant_insights(p_vendor uuid, p_days int default 30) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare d int := greatest(1, least(coalesce(p_days, 30), 365)); since timestamptz;
begin
  if auth.uid() is null or not public.vendor_perm(p_vendor, 'analytics') then raise exception 'Restaurant insights need the analytics permission'; end if;
  since := now() - make_interval(days => d);
  return jsonb_build_object('days', d,
    'by_menu', coalesce((select jsonb_agg(jsonb_build_object('menu', menu, 'dishes', dishes) order by menu) from (
        select menu, jsonb_agg(jsonb_build_object('dish', dish, 'qty', qty) order by qty desc, dish) filter (where rn <= 5) dishes from (
          select coalesce(o.menu_name, 'Any time') menu, oi.product_name dish, sum(oi.quantity)::int qty,
                 row_number() over (partition by coalesce(o.menu_name, 'Any time') order by sum(oi.quantity) desc, oi.product_name) rn
            from public.order_items oi join public.orders o on o.id = oi.order_id
           where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'
           group by 1, 2) t group by menu) m), '[]'::jsonb),
    'extras', coalesce((select jsonb_agg(jsonb_build_object('group', g, 'option', opt, 'qty', qty) order by qty desc, opt) from (
        select s->>'group' g, s->>'option' opt, sum(oi.quantity)::int qty
          from public.order_items oi join public.orders o on o.id = oi.order_id, jsonb_array_elements(coalesce(oi.selections, '[]'::jsonb)) s
         where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled' and jsonb_typeof(oi.selections) = 'array'
           and (s->>'group') not in ('Portion','Size')
         group by 1, 2 order by 3 desc limit 10) x), '[]'::jsonb),
    'catering', (select jsonb_build_object(
        'orders', (select count(*) from public.orders o where o.vendor_id = p_vendor and o.is_catering and o.created_at >= since and o.status <> 'cancelled'),
        'revenue_xcd', (select coalesce(sum(o.total_xcd), 0) from public.orders o where o.vendor_id = p_vendor and o.is_catering and o.created_at >= since and o.status <> 'cancelled'),
        'requests', (select count(*) from public.shop_requests r where r.vendor_id = p_vendor and r.created_at >= since),
        'quotes_sent', (select count(*) from public.shop_quotes q where q.vendor_id = p_vendor and q.created_at >= since and q.status <> 'withdrawn'),
        'quotes_accepted', (select count(*) from public.shop_quotes q where q.vendor_id = p_vendor and q.created_at >= since and q.status = 'accepted'))));
end $$;
revoke all on function public.vendor_restaurant_insights(uuid, int) from public, anon;
grant execute on function public.vendor_restaurant_insights(uuid, int) to authenticated;

-- storefront_automotive.sql
-- Carriacou Connect v1.30 — Automotive Parts template (Storefront templates plan, Phase 7, section 5.3).
--
-- Run AFTER storefront_building.sql (which runs after storefront_foodstore.sql and vendor_rename.sql). Do NOT redefine
-- _shop_has_template (keep the strict true/false helper from storefront_template_check.sql).
--
-- Adds: a central make/model list, part details (part and OEM numbers, cross-references, brand, condition, warranty,
-- core charge note, tyre size, fluid grade), fitment by make / model / year range / engine, My Garage (private saved
-- vehicles; plate and VIN are optional and private), a "fits my vehicle" search and a fitment check at checkout,
-- part requests and special-order quotes with a recorded deposit, service menu and appointment slots, pickup
-- (reusing vendor_pickup_rules) and an optional heavy-item delivery fee (reusing the Building Supplies columns).
-- Every tool is off until the shop turns it on. Existing products and prices are not changed.
--
-- Re-run dependencies: this file redefines _opt_price, place_order, vendor_pickup_rules_save, orders_foodstore_slot and
-- foodstore_slots (last set by storefront_building.sql). If storefront_building.sql, storefront_foodstore.sql,
-- storefront_restaurant.sql, storefront_options.sql, storefront_pizzeria.sql or financial_v2.sql is run again, run this file
-- AFTER it (the chain is: ... foodstore, vendor_rename, building, automotive). Re-running storefront_building.sql
-- alone removes the Automotive hooks from those functions until this file is run again.
-- Idempotent: safe to run twice.

-- =====================================================================================================
-- 0. Tables and columns (defaults change no live prices; every tool is off)
-- =====================================================================================================
create table if not exists public.vehicle_makes (
  id        uuid primary key default gen_random_uuid(),
  name      text not null check (char_length(btrim(name)) between 1 and 40),
  position  int not null default 0,
  active    boolean not null default true
);
create unique index if not exists vehicle_makes_name_uq on public.vehicle_makes(lower(name));
create table if not exists public.vehicle_models (
  id        uuid primary key default gen_random_uuid(),
  make_id   uuid not null references public.vehicle_makes(id) on delete cascade,
  name      text not null check (char_length(btrim(name)) between 1 and 40),
  active    boolean not null default true
);
create unique index if not exists vehicle_models_uq on public.vehicle_models(make_id, lower(name));
create table if not exists public.vehicle_list_requests (
  id          uuid primary key default gen_random_uuid(),
  requested_by uuid references auth.users(id) on delete set null,
  vendor_id   uuid references public.vendors(id) on delete set null,
  make_text   text not null check (char_length(btrim(make_text)) between 1 and 40),
  model_text  text check (model_text is null or char_length(model_text) <= 40),
  note        text check (note is null or char_length(note) <= 300),
  status      text not null default 'open' check (status in ('open','added','dismissed')),
  created_at  timestamptz not null default now()
);

-- one row of part details per product; the product price itself is untouched
create table if not exists public.product_part_details (
  product_id    uuid primary key references public.products(id) on delete cascade,
  vendor_id     uuid not null references public.vendors(id) on delete cascade,
  kind          text not null default 'part' check (kind in ('part','tyre','fluid','accessory')),
  part_number   text check (part_number is null or char_length(part_number) <= 40),
  part_clean    text,
  oem_numbers   text[] not null default '{}',
  oem_clean     text[] not null default '{}',
  cross_numbers text[] not null default '{}',
  cross_clean   text[] not null default '{}',
  brand         text check (brand is null or char_length(brand) <= 40),
  condition     text not null default 'new' check (condition in ('new','used','reconditioned')),
  warranty_text text check (warranty_text is null or char_length(warranty_text) <= 120),
  core_charge_xcd numeric(10,2) check (core_charge_xcd is null or (core_charge_xcd >= 0 and core_charge_xcd <= 10000)),
  core_note     text check (core_note is null or char_length(core_note) <= 200),
  universal     boolean not null default false,
  tyre_width    int check (tyre_width is null or tyre_width between 100 and 500),
  tyre_aspect   int check (tyre_aspect is null or tyre_aspect between 20 and 95),
  tyre_rim      int check (tyre_rim is null or tyre_rim between 10 and 30),
  fluid_grade   text check (fluid_grade is null or char_length(fluid_grade) <= 30),
  fluid_volume  text check (fluid_volume is null or char_length(fluid_volume) <= 30),
  special_order boolean not null default false,
  deposit_pct   numeric(5,2) check (deposit_pct is null or (deposit_pct > 0 and deposit_pct <= 100)),
  lead_time_text text check (lead_time_text is null or char_length(lead_time_text) <= 80),
  updated_at    timestamptz not null default now()
);
create index if not exists ppd_vendor_idx on public.product_part_details(vendor_id);
create index if not exists ppd_part_idx on public.product_part_details(vendor_id, part_clean);
create table if not exists public.product_fitment (
  id         uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  make_id    uuid not null references public.vehicle_makes(id) on delete restrict,
  model_id   uuid references public.vehicle_models(id) on delete restrict,
  year_from  int check (year_from is null or year_from between 1950 and 2100),
  year_to    int check (year_to is null or year_to between 1950 and 2100),
  engine     text check (engine is null or char_length(engine) <= 40),
  check (year_to is null or year_from is null or year_to >= year_from)
);
create index if not exists product_fitment_idx on public.product_fitment(product_id);
create index if not exists product_fitment_make_idx on public.product_fitment(make_id, model_id);

-- My Garage: private to the customer. Plate and VIN are optional and never shown on public pages.
create table if not exists public.customer_vehicles (
  id        uuid primary key default gen_random_uuid(),
  user_id   uuid not null references auth.users(id) on delete cascade,
  make_id   uuid not null references public.vehicle_makes(id) on delete restrict,
  model_id  uuid references public.vehicle_models(id) on delete restrict,
  year      int check (year is null or year between 1950 and 2100),
  engine    text check (engine is null or char_length(engine) <= 40),
  nickname  text check (nickname is null or char_length(nickname) <= 40),
  tyre_size text check (tyre_size is null or char_length(tyre_size) <= 20),
  plate     text check (plate is null or char_length(plate) <= 15),
  vin       text check (vin is null or char_length(vin) between 5 and 20),
  created_at timestamptz not null default now()
);
create index if not exists customer_vehicles_user_idx on public.customer_vehicles(user_id, created_at);

-- shop settings (everything off by default); heavy-item delivery reuses vendor_template_settings.heavy_delivery_*
alter table public.vendor_template_settings add column if not exists auto_fitment_enabled boolean not null default false;
alter table public.vendor_template_settings add column if not exists auto_requests_enabled boolean not null default false;
alter table public.vendor_template_settings add column if not exists auto_special_enabled boolean not null default false;
alter table public.vendor_template_settings add column if not exists auto_service_enabled boolean not null default false;
comment on column public.vendor_template_settings.auto_fitment_enabled is 'Automotive: show the vehicle picker and require a fitment confirmation at checkout. Off by default.';

-- service appointments (off until the shop turns them on)
create table if not exists public.vendor_service_rules (
  vendor_id       uuid primary key references public.vendors(id) on delete cascade,
  enabled         boolean not null default false,
  days            int[] not null default '{1,2,3,4,5}',
  opens           time not null default '08:00',
  closes          time not null default '16:00',
  slot_minutes    int not null default 60 check (slot_minutes in (30,60,90,120)),
  capacity        int not null default 2 check (capacity between 1 and 20),
  book_ahead_days int not null default 14 check (book_ahead_days between 1 and 60),
  cutoff_minutes  int not null default 120 check (cutoff_minutes between 0 and 2880),
  updated_at      timestamptz not null default now(),
  updated_by      uuid
);
create table if not exists public.auto_services (
  id          uuid primary key default gen_random_uuid(),
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  name        text not null check (char_length(btrim(name)) between 1 and 80),
  description text check (description is null or char_length(description) <= 300),
  price_from_xcd numeric(10,2) check (price_from_xcd is null or (price_from_xcd >= 0 and price_from_xcd <= 100000)),
  duration_minutes int not null default 60 check (duration_minutes between 15 and 480),
  quote_only  boolean not null default false,
  active      boolean not null default true,
  position    int not null default 0
);
create index if not exists auto_services_vendor_idx on public.auto_services(vendor_id, position);
create table if not exists public.auto_appointments (
  id          uuid primary key default gen_random_uuid(),
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  service_id  uuid references public.auto_services(id) on delete set null,
  service_name text not null,
  slot_start  timestamptz not null,
  status      text not null default 'requested' check (status in ('requested','confirmed','declined','cancelled','done')),
  vehicle     jsonb,
  notes       text check (notes is null or char_length(notes) <= 500),
  contact_phone text not null check (char_length(contact_phone) between 7 and 20),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists auto_appt_vendor_idx on public.auto_appointments(vendor_id, slot_start);
create index if not exists auto_appt_cust_idx on public.auto_appointments(customer_id, slot_start desc);

-- requests (part request, special order, service quote) with messages and quotes
create table if not exists public.auto_requests (
  id          uuid primary key default gen_random_uuid(),
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  kind        text not null check (kind in ('part','special','service')),
  status      text not null default 'new' check (status in ('new','quoted','accepted','declined','cancelled','expired','ordered')),
  part_name   text not null check (char_length(btrim(part_name)) between 1 and 120),
  part_number text check (part_number is null or char_length(part_number) <= 40),
  vehicle     jsonb,
  details     text check (details is null or char_length(details) <= 1000),
  contact_phone text not null check (char_length(contact_phone) between 7 and 20),
  order_id    uuid references public.orders(id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists auto_requests_vendor_idx on public.auto_requests(vendor_id, created_at desc);
create index if not exists auto_requests_cust_idx on public.auto_requests(customer_id, created_at desc);
create table if not exists public.auto_request_messages (
  id         bigint generated always as identity primary key,
  request_id uuid not null references public.auto_requests(id) on delete cascade,
  author_id  uuid references auth.users(id) on delete set null,
  from_shop  boolean not null,
  body       text not null check (char_length(btrim(body)) between 1 and 1000),
  created_at timestamptz not null default now()
);
create table if not exists public.auto_quotes (
  id          uuid primary key default gen_random_uuid(),
  request_id  uuid not null references public.auto_requests(id) on delete cascade,
  vendor_id   uuid not null references public.vendors(id) on delete cascade,
  status      text not null default 'open' check (status in ('open','accepted','declined','withdrawn','expired')),
  total_xcd   numeric(10,2) not null check (total_xcd between 0 and 100000),
  deposit_xcd numeric(10,2) not null default 0 check (deposit_xcd >= 0),
  note        text check (note is null or char_length(note) <= 500),
  expires_at  timestamptz not null,
  created_by  uuid,
  created_at  timestamptz not null default now(),
  decided_at  timestamptz
);
create table if not exists public.auto_quote_lines (
  id             uuid primary key default gen_random_uuid(),
  quote_id       uuid not null references public.auto_quotes(id) on delete cascade,
  product_id     uuid not null references public.products(id) on delete restrict,
  qty            int not null check (qty between 1 and 99),
  unit_price_xcd numeric(10,2) not null check (unit_price_xcd between 0 and 10000),
  note           text check (note is null or char_length(note) <= 120),
  position       int not null default 0
);
create table if not exists public.auto_search_log (
  id         bigint generated always as identity primary key,
  vendor_id  uuid not null references public.vendors(id) on delete cascade,
  term       text not null,
  created_at timestamptz not null default now()
);
create index if not exists auto_search_log_idx on public.auto_search_log(vendor_id, created_at desc);

-- per-order extras (the vehicle and fitment confirmation; deposit received). Read only through auto_order_details.
create table if not exists public.auto_order_extra (
  order_id      uuid primary key references public.orders(id) on delete cascade,
  vendor_id     uuid not null references public.vendors(id) on delete cascade,
  consumer_id   uuid not null,
  vehicle       jsonb,
  fit_confirmed boolean not null default false,
  request_id    uuid,
  deposit_xcd   numeric(10,2) not null default 0,
  deposit_paid_at timestamptz,
  deposit_marked_by uuid
);
alter table public.order_items add column if not exists auto_part jsonb;
alter table public.order_items add column if not exists auto_deposit_xcd numeric(10,2) not null default 0;

do $$ declare t text; begin
  foreach t in array array['vehicle_makes','vehicle_models','vehicle_list_requests','product_part_details','product_fitment','customer_vehicles',
    'vendor_service_rules','auto_services','auto_appointments','auto_requests','auto_request_messages','auto_quotes','auto_quote_lines',
    'auto_search_log','auto_order_extra'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- =====================================================================================================
-- 1. Central make / model list (platform-owned; the admin maintains it) and helpers
-- =====================================================================================================
do $$
declare mk text; md text; mid uuid; i int := 0;
  lst jsonb := '{
   "Toyota":["Hilux","Corolla","Yaris","RAV4","Land Cruiser","Hiace","Camry","Vitz","Probox","Noah","Prado","Rav4","Tacoma"],
   "Nissan":["Navara","Sunny","Tiida","X-Trail","Note","March","Frontier","Caravan","Hardbody","Qashqai","Juke"],
   "Honda":["Civic","Fit","CR-V","Accord","Vezel","Odyssey","HR-V"],
   "Suzuki":["Jimny","Swift","Vitara","Alto","Grand Vitara","Every","Carry","Escudo","Ignis"],
   "Mitsubishi":["L200","Pajero","Lancer","Outlander","Canter","ASX","Montero"],
   "Hyundai":["Elantra","Tucson","Santa Fe","Accent","i10","H100","Sonata"],
   "Kia":["Sportage","Picanto","Rio","Sorento","Cerato","K2700"],
   "Mazda":["Demio","Bongo","BT-50","Axela","CX-5","Mazda3"],
   "Isuzu":["D-Max","NPR","Elf","Trooper"],
   "Ford":["Ranger","F-150","Focus","Escape","Transit"],
   "Daihatsu":["Terios","Hijet","Mira"],
   "Subaru":["Forester","Impreza","Outback"],
   "Chevrolet":["Silverado","Spark","Cruze"],
   "Jeep":["Wrangler","Cherokee"],
   "Land Rover":["Defender","Discovery"]
  }'::jsonb;
begin
  if (select count(*) from public.vehicle_makes) = 0 then
    for mk in select k from jsonb_object_keys(lst) k loop
      i := i + 1;
      insert into public.vehicle_makes(name, position) values (mk, i) returning id into mid;
      for md in select jsonb_array_elements_text(lst->mk) loop
        insert into public.vehicle_models(make_id, name) values (mid, md) on conflict do nothing;
      end loop;
    end loop;
  end if;
end $$;

create or replace function public._auto_shop(p_vendor uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(public._shop_has_template(p_vendor, 'auto_parts'), false);
$$;
revoke all on function public._auto_shop(uuid) from public, anon, authenticated;

create or replace function public._auto_editor(p_vendor uuid) returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  if p_vendor is null or not (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin()) then
    raise exception 'Only the shop owner or a sub-admin can change Automotive Parts settings'; end if;
  if not public._auto_shop(p_vendor) then
    raise exception 'These tools are part of the Automotive Parts template'; end if;
end $$;
revoke all on function public._auto_editor(uuid) from public, anon, authenticated;

-- part numbers are matched ignoring case, spaces, dashes and dots
create or replace function public._auto_clean(t text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select nullif(upper(regexp_replace(coalesce(t, ''), '[^A-Za-z0-9]', '', 'g')), '');
$$;
create or replace function public._auto_clean_arr(a text[]) returns text[]
language sql immutable set search_path = public, pg_temp as $$
  select coalesce(array_agg(distinct c) filter (where c is not null), '{}') from (select public._auto_clean(x) c from unnest(coalesce(a, '{}')) x) s;
$$;
revoke all on function public._auto_clean(text), public._auto_clean_arr(text[]) from public, anon, authenticated;

-- a vehicle for a customer: either one of their saved vehicles (private fields included) or make/model/year chosen on the spot
create or replace function public._auto_veh(p_user uuid, p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v record; mk uuid; md uuid; yr int; eng text; mn text; mdn text;
begin
  if p is null or jsonb_typeof(p) <> 'object' then return null; end if;
  if nullif(p->>'vehicle_id','') is not null then
    begin
      select cv.*, m.name as mname, mo.name as moname into v
        from public.customer_vehicles cv join public.vehicle_makes m on m.id = cv.make_id left join public.vehicle_models mo on mo.id = cv.model_id
       where cv.id = (p->>'vehicle_id')::uuid and cv.user_id = p_user;
    exception when others then v := null; end;
    if v.id is null then raise exception 'That saved vehicle was not found'; end if;
    return jsonb_strip_nulls(jsonb_build_object('vehicle_id', v.id, 'make_id', v.make_id, 'model_id', v.model_id, 'make', v.mname, 'model', v.moname,
      'year', v.year, 'engine', v.engine, 'nickname', v.nickname, 'tyre_size', v.tyre_size, 'plate', v.plate, 'vin', v.vin));
  end if;
  if nullif(p->>'make_id','') is null then return null; end if;
  begin
    mk := (p->>'make_id')::uuid; md := nullif(p->>'model_id','')::uuid; yr := nullif(p->>'year','')::int; eng := nullif(btrim(p->>'engine'),'');
  exception when others then raise exception 'Check the vehicle make, model and year'; end;
  select name into mn from public.vehicle_makes where id = mk;
  if mn is null then raise exception 'Choose a make from the list'; end if;
  if md is not null then
    select name into mdn from public.vehicle_models where id = md and make_id = mk;
    if mdn is null then raise exception 'That model does not belong to that make'; end if;
  end if;
  if yr is not null and (yr < 1950 or yr > 2100) then raise exception 'Check the vehicle year'; end if;
  return jsonb_strip_nulls(jsonb_build_object('make_id', mk, 'model_id', md, 'make', mn, 'model', mdn, 'year', yr, 'engine', eng,
    'tyre_size', nullif(btrim(p->>'tyre_size'),'')));
end $$;
revoke all on function public._auto_veh(uuid, jsonb) from public, anon, authenticated;

-- does a part fit a vehicle? fits | universal | check_engine | nofit | no_vehicle | no_data | n/a
create or replace function public._auto_fit(p_product uuid, p_veh jsonb) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare d public.product_part_details; mk uuid; md uuid; yr int; eng text; has_rows boolean; exact boolean; loose boolean; tsize text;
begin
  select * into d from public.product_part_details where product_id = p_product;
  if not found then return 'n/a'; end if;
  if d.kind in ('fluid','accessory') then return 'n/a'; end if;
  if d.universal then return 'universal'; end if;
  if p_veh is null or nullif(p_veh->>'make_id','') is null then return 'no_vehicle'; end if;
  mk := (p_veh->>'make_id')::uuid; md := nullif(p_veh->>'model_id','')::uuid;
  yr := nullif(p_veh->>'year','')::int; eng := nullif(btrim(p_veh->>'engine'),'');
  if d.kind = 'tyre' and d.tyre_width is not null and d.tyre_aspect is not null and d.tyre_rim is not null and nullif(p_veh->>'tyre_size','') is not null then
    tsize := d.tyre_width::text || d.tyre_aspect::text || d.tyre_rim::text;
    if regexp_replace(upper(p_veh->>'tyre_size'), '[^0-9]', '', 'g') = tsize then return 'fits'; end if;
  end if;
  select exists (select 1 from public.product_fitment where product_id = p_product) into has_rows;
  if not has_rows then return 'no_data'; end if;
  select exists (select 1 from public.product_fitment f where f.product_id = p_product and f.make_id = mk
      and (f.model_id is null or f.model_id = md)
      and (yr is null or ((f.year_from is null or yr >= f.year_from) and (f.year_to is null or yr <= f.year_to)))
      and (f.engine is null or (eng is not null and lower(f.engine) = lower(eng)))) into exact;
  if exact then
    if yr is null then return 'check_engine'; end if;
    return 'fits';
  end if;
  select exists (select 1 from public.product_fitment f where f.product_id = p_product and f.make_id = mk
      and (f.model_id is null or f.model_id = md)
      and (yr is null or ((f.year_from is null or yr >= f.year_from) and (f.year_to is null or yr <= f.year_to)))) into loose;
  if loose then return 'check_engine'; end if;
  return 'nofit';
end $$;
revoke all on function public._auto_fit(uuid, jsonb) from public, anon, authenticated;
-- =====================================================================================================
-- 2. Hooks into shared functions (copied from storefront_building.sql with Automotive additions)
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
  aqid text := nullif(current_setting('cc.auto_quote', true), ''); aqln record;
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
  -- v1.30 Automotive: an accepted request quote is ordered at the prices the shop quoted (auto_quote_place sets cc.auto_quote)
  if aqid is not null then
    select ql.id, ql.unit_price_xcd, ql.note into aqln
      from public.auto_quote_lines ql join public.auto_quotes q on q.id = ql.quote_id
     where q.id::text = aqid and q.vendor_id = prd.vendor_id and ql.product_id = prd.id;
    if not found then return jsonb_build_object('ok', false, 'error', nm || ' is not part of this quote'); end if;
    return jsonb_build_object('ok', true, 'product_id', prd.id, 'vendor_id', prd.vendor_id, 'name', nm, 'base_price_xcd', aqln.unit_price_xcd,
      'options_price_xcd', 0, 'unit_price_xcd', aqln.unit_price_xcd, 'summary', nullif(aqln.note, ''), 'selections', null, 'input', null,
      'note', null, 'configured', false, 'length', null, 'sell_unit', prd.sell_unit, 'is_heavy', prd.is_heavy,
      'key', 'aq' || replace(aqln.id::text, '-', ''));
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


create or replace function public.vendor_pickup_rules_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare d int[]; opens time; closes time; mins int; cap int; ahead int; cut int; en boolean;
begin
  if public._fs_shop(p_vendor) then perform public._fs_editor(p_vendor);
  elsif public._bld_shop(p_vendor) then perform public._bld_editor(p_vendor);
  elsif public._auto_shop(p_vendor) then perform public._auto_editor(p_vendor);
  else raise exception 'Pickup slots are part of the Food Store, Building Supplies or Automotive Parts template'; end if;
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
  is_b := public._bld_shop(new.vendor_id) or public._auto_shop(new.vendor_id);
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


create or replace function public.foodstore_slots(p_vendor uuid, p_from date default null, p_days int default 7) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r public.vendor_pickup_rules; start_d date; n int; d date; dow int; t time; st timestamptz; en timestamptz;
  out jsonb := '[]'::jsonb; used int; nowg timestamptz := now(); today date;
begin
  if not (public._fs_shop(p_vendor) or public._bld_shop(p_vendor) or public._auto_shop(p_vendor)) then return jsonb_build_object('enabled', false, 'slots', '[]'::jsonb); end if;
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


-- =====================================================================================================
-- 3. Order hooks: the vehicle and fitment confirmation go on the order; each part line keeps a snapshot
-- =====================================================================================================
create or replace function public._auto_plan(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare plan jsonb := '{}'::jsonb; vp jsonb;
begin
  begin plan := coalesce(nullif(current_setting('cc.order_plan', true), '')::jsonb, '{}'::jsonb); exception when others then plan := '{}'::jsonb; end;
  if jsonb_typeof(plan) <> 'object' then return '{}'::jsonb; end if;
  vp := plan->(p_vendor::text);
  if vp is null or jsonb_typeof(vp) <> 'object' then return '{}'::jsonb; end if;
  return vp;
end $$;
revoke all on function public._auto_plan(uuid) from public, anon, authenticated;

create or replace function public._auto_plan_vehicle(p_vendor uuid, p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare vp jsonb := public._auto_plan(p_vendor);
begin
  if nullif(vp->>'vehicle_id','') is not null then
    return public._auto_veh(p_user, jsonb_build_object('vehicle_id', vp->>'vehicle_id'));
  elsif jsonb_typeof(vp->'vehicle') = 'object' then
    return public._auto_veh(p_user, vp->'vehicle');
  end if;
  return null;
end $$;
revoke all on function public._auto_plan_vehicle(uuid, uuid) from public, anon, authenticated;

create or replace function public.order_items_auto_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare o record; d public.product_part_details; st public.vendor_template_settings; veh jsonb; fs text := 'n/a'; vp jsonb;
  conf boolean; dep numeric := 0; nm text;
begin
  select vendor_id, consumer_id into o from public.orders where id = new.order_id;
  if not found or not public._auto_shop(o.vendor_id) then return new; end if;
  select * into d from public.product_part_details where product_id = new.product_id;
  if not found then return new; end if;
  select * into st from public.vendor_template_settings where vendor_id = o.vendor_id;
  vp := public._auto_plan(o.vendor_id);
  conf := coalesce(vp->>'fit_confirm', '') in ('true','t','1');
  if coalesce(st.auto_fitment_enabled, false) then
    veh := public._auto_plan_vehicle(o.vendor_id, o.consumer_id);
    fs := public._auto_fit(new.product_id, veh);
    if fs not in ('fits','universal','n/a') and not conf then
      select name into nm from public.products where id = new.product_id;
      raise exception 'FITMENT: % may not fit your vehicle. Choose your vehicle, or confirm that you have checked this part fits.', nm;
    end if;
  end if;
  if d.special_order and coalesce(st.auto_special_enabled, false) and coalesce(d.deposit_pct, 0) > 0
     and nullif(current_setting('cc.auto_quote', true), '') is null then
    dep := round(new.line_total_xcd * d.deposit_pct / 100, 2);
  end if;
  new.auto_deposit_xcd := dep;
  new.auto_part := jsonb_strip_nulls(jsonb_build_object('kind', d.kind, 'part_number', d.part_number, 'brand', d.brand, 'condition', d.condition,
    'warranty', d.warranty_text, 'core_charge_xcd', d.core_charge_xcd, 'core_note', d.core_note, 'fit_status', fs,
    'special_order', case when d.special_order then true end,
    'tyre_size', case when d.tyre_width is not null then d.tyre_width::text || '/' || d.tyre_aspect::text || 'R' || d.tyre_rim::text end,
    'fluid_grade', d.fluid_grade));
  return new;
end $$;
revoke all on function public.order_items_auto_trg() from public, anon, authenticated;
drop trigger if exists trg_order_items_auto on public.order_items;
create trigger trg_order_items_auto before insert on public.order_items for each row execute function public.order_items_auto_trg();

create or replace function public.orders_auto_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare veh jsonb; vp jsonb; aq text := nullif(current_setting('cc.auto_quote', true), ''); q public.auto_quotes; conf boolean;
begin
  if not public._auto_shop(new.vendor_id) then return new; end if;
  vp := public._auto_plan(new.vendor_id);
  conf := coalesce(vp->>'fit_confirm', '') in ('true','t','1');
  veh := public._auto_plan_vehicle(new.vendor_id, new.consumer_id);
  if aq is not null then select * into q from public.auto_quotes where id::text = aq; end if;
  if veh is not null or q.id is not null then
    insert into public.auto_order_extra(order_id, vendor_id, consumer_id, vehicle, fit_confirmed, request_id, deposit_xcd)
    values (new.id, new.vendor_id, new.consumer_id, veh, conf, q.request_id, coalesce(q.deposit_xcd, 0))
    on conflict (order_id) do nothing;
  end if;
  return new;
end $$;
revoke all on function public.orders_auto_trg() from public, anon, authenticated;
drop trigger if exists trg_orders_auto on public.orders;
create trigger trg_orders_auto after insert on public.orders for each row execute function public.orders_auto_trg();

-- =====================================================================================================
-- 4. Make / model list, My Garage, requests to extend the list
-- =====================================================================================================
create or replace function public.auto_vehicle_lists() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('makes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
      'models', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name) order by o.name)
                            from public.vehicle_models o where o.make_id = m.id and o.active), '[]'::jsonb)) order by m.position, m.name)
    from public.vehicle_makes m where m.active), '[]'::jsonb));
$$;
revoke all on function public.auto_vehicle_lists() from public;
grant execute on function public.auto_vehicle_lists() to anon, authenticated;

create or replace function public.admin_vehicle_list_save(p_make text, p_models text[] default '{}') returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare mid uuid; nm text := btrim(coalesce(p_make, '')); m text; added int := 0;
begin
  if not public.is_admin() then raise exception 'Only the platform admin can change the vehicle list'; end if;
  if char_length(nm) < 1 or char_length(nm) > 40 then raise exception 'Enter a make (up to 40 characters)'; end if;
  select id into mid from public.vehicle_makes where lower(name) = lower(nm);
  if mid is null then
    insert into public.vehicle_makes(name, position) values (nm, coalesce((select max(position) from public.vehicle_makes), 0) + 1) returning id into mid;
  else update public.vehicle_makes set active = true where id = mid; end if;
  foreach m in array coalesce(p_models, '{}') loop
    m := btrim(coalesce(m, ''));
    if m = '' then continue; end if;
    if char_length(m) > 40 then raise exception 'Model names are up to 40 characters'; end if;
    insert into public.vehicle_models(make_id, name) values (mid, m) on conflict do nothing;
    if found then added := added + 1; end if;
  end loop;
  update public.vehicle_list_requests set status = 'added'
   where status = 'open' and lower(make_text) = lower(nm);
  return jsonb_build_object('ok', true, 'make_id', mid, 'models_added', added);
end $$;
revoke all on function public.admin_vehicle_list_save(text, text[]) from public, anon;
grant execute on function public.admin_vehicle_list_save(text, text[]) to authenticated;

create or replace function public.admin_vehicle_requests() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_admin() then raise exception 'Only the platform admin can see these requests'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'make', r.make_text, 'model', r.model_text, 'note', r.note,
      'vendor_id', r.vendor_id, 'status', r.status, 'created_at', r.created_at) order by r.created_at desc)
    from public.vehicle_list_requests r where r.status = 'open'), '[]'::jsonb);
end $$;
revoke all on function public.admin_vehicle_requests() from public, anon;
grant execute on function public.admin_vehicle_requests() to authenticated;

create or replace function public.auto_list_request(p_vendor uuid, p_make text, p_model text default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please log in'; end if;
  if char_length(btrim(coalesce(p_make, ''))) not between 1 and 40 then raise exception 'Enter the make'; end if;
  if char_length(coalesce(p_model, '')) > 40 or char_length(coalesce(p_note, '')) > 300 then raise exception 'Model or note too long'; end if;
  if (select count(*) from public.vehicle_list_requests where requested_by = u and status = 'open') >= 20 then
    raise exception 'You already have 20 open requests'; end if;
  insert into public.vehicle_list_requests(requested_by, vendor_id, make_text, model_text, note)
  values (u, p_vendor, btrim(p_make), nullif(btrim(coalesce(p_model, '')), ''), nullif(btrim(coalesce(p_note, '')), ''));
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.auto_list_request(uuid, text, text, text) from public, anon;
grant execute on function public.auto_list_request(uuid, text, text, text) to authenticated;

create or replace function public.my_garage() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please log in'; end if;
  return coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', v.id, 'make_id', v.make_id, 'model_id', v.model_id,
      'make', m.name, 'model', o.name, 'year', v.year, 'engine', v.engine, 'nickname', v.nickname, 'tyre_size', v.tyre_size,
      'plate', v.plate, 'vin', v.vin)) order by v.created_at)
    from public.customer_vehicles v join public.vehicle_makes m on m.id = v.make_id left join public.vehicle_models o on o.id = v.model_id
   where v.user_id = u), '[]'::jsonb);
end $$;
revoke all on function public.my_garage() from public, anon;
grant execute on function public.my_garage() to authenticated;

create or replace function public.garage_save(p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); vid uuid; mk uuid; md uuid; yr int; eng text; nick text; ts text; pl text; vn text;
begin
  if u is null then raise exception 'Please log in'; end if;
  p := coalesce(p, '{}'::jsonb);
  begin
    vid := nullif(p->>'id','')::uuid; mk := (p->>'make_id')::uuid; md := nullif(p->>'model_id','')::uuid; yr := nullif(p->>'year','')::int;
    eng := nullif(btrim(p->>'engine'),''); nick := nullif(btrim(p->>'nickname'),''); ts := nullif(btrim(p->>'tyre_size'),'');
    pl := nullif(upper(btrim(p->>'plate')),''); vn := nullif(upper(regexp_replace(coalesce(p->>'vin',''), '\s', '', 'g')),'');
  exception when others then raise exception 'Check the vehicle details'; end;
  if not exists (select 1 from public.vehicle_makes where id = mk and active) then raise exception 'Choose a make from the list'; end if;
  if md is not null and not exists (select 1 from public.vehicle_models where id = md and make_id = mk) then raise exception 'That model does not belong to that make'; end if;
  if yr is not null and (yr < 1950 or yr > extract(year from now())::int + 1) then raise exception 'Check the vehicle year'; end if;
  if vn is not null and vn !~ '^[A-Z0-9]{5,20}$' then raise exception 'A VIN is letters and numbers only (5 to 20 characters)'; end if;
  if pl is not null and char_length(pl) > 15 then raise exception 'Plate numbers are up to 15 characters'; end if;
  if vid is null then
    if (select count(*) from public.customer_vehicles where user_id = u) >= 10 then raise exception 'My Garage keeps up to 10 vehicles'; end if;
    insert into public.customer_vehicles(user_id, make_id, model_id, year, engine, nickname, tyre_size, plate, vin)
    values (u, mk, md, yr, eng, nick, ts, pl, vn) returning id into vid;
  else
    update public.customer_vehicles set make_id = mk, model_id = md, year = yr, engine = eng, nickname = nick, tyre_size = ts, plate = pl, vin = vn
     where id = vid and user_id = u;
    if not found then raise exception 'That vehicle was not found'; end if;
  end if;
  return public.my_garage();
end $$;
revoke all on function public.garage_save(jsonb) from public, anon;
grant execute on function public.garage_save(jsonb) to authenticated;

create or replace function public.garage_delete(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  delete from public.customer_vehicles where id = p_id and user_id = auth.uid();
  return public.my_garage();
end $$;
revoke all on function public.garage_delete(uuid) from public, anon;
grant execute on function public.garage_delete(uuid) to authenticated;

-- =====================================================================================================
-- 5. Vendor setup: starter tiles, settings, part details and fitment, services
-- =====================================================================================================
create or replace function public._auto_product_json(p_product uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_strip_nulls(jsonb_build_object('kind', d.kind, 'part_number', d.part_number, 'oem_numbers', to_jsonb(d.oem_numbers),
    'cross_numbers', to_jsonb(d.cross_numbers), 'brand', d.brand, 'condition', d.condition, 'warranty_text', d.warranty_text,
    'core_charge_xcd', d.core_charge_xcd, 'core_note', d.core_note, 'universal', d.universal,
    'tyre_width', d.tyre_width, 'tyre_aspect', d.tyre_aspect, 'tyre_rim', d.tyre_rim,
    'tyre_size', case when d.tyre_width is not null then d.tyre_width::text || '/' || d.tyre_aspect::text || 'R' || d.tyre_rim::text end,
    'fluid_grade', d.fluid_grade, 'fluid_volume', d.fluid_volume, 'special_order', d.special_order, 'deposit_pct', d.deposit_pct,
    'lead_time_text', d.lead_time_text,
    'fitment', coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('make_id', f.make_id, 'make', m.name, 'model_id', f.model_id, 'model', o.name,
        'year_from', f.year_from, 'year_to', f.year_to, 'engine', f.engine)) order by m.name, o.name, f.year_from)
      from public.product_fitment f join public.vehicle_makes m on m.id = f.make_id left join public.vehicle_models o on o.id = f.model_id
     where f.product_id = d.product_id), '[]'::jsonb)))
  from public.product_part_details d where d.product_id = p_product;
$$;
revoke all on function public._auto_product_json(uuid) from public, anon, authenticated;

create or replace function public.vendor_auto_setup(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.vendor_template_settings;
begin
  if not public._auto_shop(p_vendor) then return jsonb_build_object('is_auto_parts', false); end if;
  if auth.uid() is null or not (public.vendor_perm(p_vendor, 'products_edit') or public.is_admin()) then
    raise exception 'Only the shop owner or a sub-admin can view Automotive Parts settings'; end if;
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  return jsonb_build_object('is_auto_parts', true,
    'can_edit', public.vendor_perm(p_vendor, 'products_edit') or public.is_admin(),
    'fitment_enabled', coalesce(s.auto_fitment_enabled, false), 'requests_enabled', coalesce(s.auto_requests_enabled, false),
    'special_enabled', coalesce(s.auto_special_enabled, false), 'service_enabled', coalesce(s.auto_service_enabled, false),
    'heavy_delivery_enabled', coalesce(s.heavy_delivery_enabled, false), 'heavy_delivery_fee_xcd', coalesce(s.heavy_delivery_fee_xcd, 0),
    'heavy_delivery_basis', coalesce(s.heavy_delivery_basis, 'flat'), 'heavy_vehicle_fees', coalesce(s.heavy_vehicle_fees, '{}'::jsonb),
    'pickup', (select to_jsonb(r) from public.vendor_pickup_rules r where r.vendor_id = p_vendor),
    'service_rules', (select to_jsonb(r) from public.vendor_service_rules r where r.vendor_id = p_vendor),
    'services', coalesce((select jsonb_agg(to_jsonb(x) order by x.position, x.name) from public.auto_services x where x.vendor_id = p_vendor), '[]'::jsonb),
    'sections', coalesce((select jsonb_agg(jsonb_build_object('id', sec.id, 'name', sec.name) order by sec.position, sec.name)
      from public.shop_sections sec where sec.vendor_id = p_vendor), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(jsonb_build_object('id', pr.id, 'name', pr.name, 'price_xcd', pr.price_xcd,
        'is_heavy', coalesce(pr.is_heavy, false), 'stock_display', pr.stock_display, 'details', public._auto_product_json(pr.id)) order by pr.name)
      from public.products pr where pr.vendor_id = p_vendor), '[]'::jsonb));
end $$;
revoke all on function public.vendor_auto_setup(uuid) from public, anon;
grant execute on function public.vendor_auto_setup(uuid) to authenticated;

create or replace function public.vendor_auto_starter(p_vendor uuid, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare names text[] := array['Brakes','Filters','Electrical','Suspension','Engine','Body','Tyres','Fluids']; i int; existing int;
begin
  perform public._auto_editor(p_vendor);
  select count(*) into existing from public.shop_sections where vendor_id = p_vendor;
  if existing = 0 then
    for i in 1..array_length(names, 1) loop
      insert into public.shop_sections(vendor_id, name, position) values (p_vendor, names[i], i);
    end loop;
  end if;
  insert into public.vendor_template_settings(vendor_id, updated_at, updated_by) values (p_vendor, now(), auth.uid())
  on conflict (vendor_id) do update set updated_at = now(), updated_by = auth.uid();
  perform public._audit(p_vendor, 'auto_starter', null, jsonb_build_object('tiles', names));
  return public.vendor_auto_setup(p_vendor) || jsonb_build_object('sections_added', case when existing = 0 then 8 else 0 end);
end $$;
revoke all on function public.vendor_auto_starter(uuid, jsonb) from public, anon;
grant execute on function public.vendor_auto_starter(uuid, jsonb) to authenticated;

create or replace function public.vendor_auto_settings_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare fit boolean; req boolean; spc boolean; svc boolean; hen boolean; hfee numeric; hbasis text; hveh jsonb;
begin
  perform public._auto_editor(p_vendor);
  p := coalesce(p, '{}'::jsonb);
  begin
    fit := coalesce((p->>'fitment_enabled')::boolean, false); req := coalesce((p->>'requests_enabled')::boolean, false);
    spc := coalesce((p->>'special_enabled')::boolean, false); svc := coalesce((p->>'service_enabled')::boolean, false);
    hen := coalesce((p->>'heavy_delivery_enabled')::boolean, false); hfee := coalesce(nullif(p->>'heavy_delivery_fee_xcd','')::numeric, 0);
    hbasis := coalesce(nullif(p->>'heavy_delivery_basis',''), 'flat');
    hveh := case when jsonb_typeof(p->'heavy_vehicle_fees') = 'object' then p->'heavy_vehicle_fees' else '{}'::jsonb end;
  exception when others then raise exception 'Check the settings'; end;
  if hbasis not in ('flat','vehicle','weight') then raise exception 'Delivery fee is flat, by vehicle size, or by weight'; end if;
  if hfee < 0 or hfee > 10000 then raise exception 'The heavy-item delivery fee is 0 to EC$10,000'; end if;
  insert into public.vendor_template_settings(vendor_id, auto_fitment_enabled, auto_requests_enabled, auto_special_enabled, auto_service_enabled,
    heavy_delivery_enabled, heavy_delivery_fee_xcd, heavy_delivery_basis, heavy_vehicle_fees, updated_at, updated_by)
  values (p_vendor, fit, req, spc, svc, hen, hfee, hbasis, hveh, now(), auth.uid())
  on conflict (vendor_id) do update set auto_fitment_enabled = excluded.auto_fitment_enabled, auto_requests_enabled = excluded.auto_requests_enabled,
    auto_special_enabled = excluded.auto_special_enabled, auto_service_enabled = excluded.auto_service_enabled,
    heavy_delivery_enabled = excluded.heavy_delivery_enabled, heavy_delivery_fee_xcd = excluded.heavy_delivery_fee_xcd,
    heavy_delivery_basis = excluded.heavy_delivery_basis, heavy_vehicle_fees = excluded.heavy_vehicle_fees, updated_at = now(), updated_by = auth.uid();
  perform public._audit(p_vendor, 'auto_settings', null, jsonb_build_object('fitment', fit, 'requests', req, 'special', spc, 'service', svc));
  return public.vendor_auto_setup(p_vendor);
end $$;
revoke all on function public.vendor_auto_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_auto_settings_save(uuid, jsonb) to authenticated;

create or replace function public._auto_text_arr(j jsonb, maxn int) returns text[]
language plpgsql immutable set search_path = public, pg_temp as $$
declare r text[] := '{}'; x text;
begin
  if j is null or jsonb_typeof(j) <> 'array' then return '{}'; end if;
  for x in select btrim(e) from jsonb_array_elements_text(j) e loop
    if x = '' then continue; end if;
    if char_length(x) > 40 then raise exception 'Part numbers are up to 40 characters'; end if;
    r := r || x;
  end loop;
  if cardinality(r) > maxn then raise exception 'Up to % numbers are allowed', maxn; end if;
  return r;
end $$;
revoke all on function public._auto_text_arr(jsonb, int) from public, anon, authenticated;

create or replace function public.vendor_auto_product_save(p_vendor uuid, p_product uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare d jsonb; kind text; pn text; oem text[]; crs text[]; brand text; cond text; warr text; core numeric; cnote text; uni boolean;
  tw int; ta int; tr int; fg text; fv text; spc boolean; dep numeric; lead text; el jsonb; mk uuid; md uuid; yf int; yt int; eng text; heavy boolean; stock text;
begin
  perform public._auto_editor(p_vendor);
  if not exists (select 1 from public.products where id = p_product and vendor_id = p_vendor) then raise exception 'That product is not in this shop'; end if;
  p := coalesce(p, '{}'::jsonb);
  if coalesce((p->>'remove_details')::boolean, false) then
    delete from public.product_part_details where product_id = p_product;
    delete from public.product_fitment where product_id = p_product;
    return jsonb_build_object('ok', true, 'product_id', p_product, 'details', null);
  end if;
  d := case when jsonb_typeof(p->'details') = 'object' then p->'details' else '{}'::jsonb end;
  begin
    kind := coalesce(nullif(d->>'kind',''), 'part'); pn := nullif(btrim(d->>'part_number'),''); oem := public._auto_text_arr(d->'oem_numbers', 10);
    crs := public._auto_text_arr(d->'cross_numbers', 10); brand := nullif(btrim(d->>'brand'),''); cond := coalesce(nullif(d->>'condition',''), 'new');
    warr := nullif(btrim(d->>'warranty_text'),''); core := nullif(d->>'core_charge_xcd','')::numeric; cnote := nullif(btrim(d->>'core_note'),'');
    uni := coalesce((d->>'universal')::boolean, false); tw := nullif(d->>'tyre_width','')::int; ta := nullif(d->>'tyre_aspect','')::int; tr := nullif(d->>'tyre_rim','')::int;
    fg := nullif(btrim(d->>'fluid_grade'),''); fv := nullif(btrim(d->>'fluid_volume'),'');
    spc := coalesce((d->>'special_order')::boolean, false); dep := nullif(d->>'deposit_pct','')::numeric; lead := nullif(btrim(d->>'lead_time_text'),'');
    heavy := coalesce((p->>'is_heavy')::boolean, false); stock := coalesce(nullif(p->>'stock_display',''), 'hidden');
  exception when others then
    if sqlerrm like 'Part numbers%' or sqlerrm like 'Up to %' then raise; end if;
    raise exception 'Check the part details'; end;
  if kind not in ('part','tyre','fluid','accessory') then raise exception 'Choose part, tyre, fluid or accessory'; end if;
  if cond not in ('new','used','reconditioned') then raise exception 'Condition is new, used or reconditioned'; end if;
  if (tw is null) <> (ta is null) or (ta is null) <> (tr is null) then raise exception 'Enter the tyre width, profile and rim together (for example 205 / 55 / 16)'; end if;
  if spc and (dep is null) then dep := null; end if;
  if stock not in ('hidden','exact','level') then stock := 'hidden'; end if;
  insert into public.product_part_details(product_id, vendor_id, kind, part_number, part_clean, oem_numbers, oem_clean, cross_numbers, cross_clean,
    brand, condition, warranty_text, core_charge_xcd, core_note, universal, tyre_width, tyre_aspect, tyre_rim, fluid_grade, fluid_volume,
    special_order, deposit_pct, lead_time_text, updated_at)
  values (p_product, p_vendor, kind, pn, public._auto_clean(pn), oem, public._auto_clean_arr(oem), crs, public._auto_clean_arr(crs),
    brand, cond, warr, core, cnote, uni, tw, ta, tr, fg, fv, spc, dep, lead, now())
  on conflict (product_id) do update set kind = excluded.kind, part_number = excluded.part_number, part_clean = excluded.part_clean,
    oem_numbers = excluded.oem_numbers, oem_clean = excluded.oem_clean, cross_numbers = excluded.cross_numbers, cross_clean = excluded.cross_clean,
    brand = excluded.brand, condition = excluded.condition, warranty_text = excluded.warranty_text, core_charge_xcd = excluded.core_charge_xcd,
    core_note = excluded.core_note, universal = excluded.universal, tyre_width = excluded.tyre_width, tyre_aspect = excluded.tyre_aspect,
    tyre_rim = excluded.tyre_rim, fluid_grade = excluded.fluid_grade, fluid_volume = excluded.fluid_volume, special_order = excluded.special_order,
    deposit_pct = excluded.deposit_pct, lead_time_text = excluded.lead_time_text, updated_at = now();
  update public.products set is_heavy = heavy, stock_display = stock where id = p_product and vendor_id = p_vendor;
  if p ? 'fitment' then
    if jsonb_typeof(p->'fitment') <> 'array' then raise exception 'Fitment is a list of vehicles'; end if;
    if jsonb_array_length(p->'fitment') > 60 then raise exception 'Up to 60 fitment lines per part'; end if;
    delete from public.product_fitment where product_id = p_product;
    for el in select * from jsonb_array_elements(p->'fitment') loop
      begin
        mk := (el->>'make_id')::uuid; md := nullif(el->>'model_id','')::uuid; yf := nullif(el->>'year_from','')::int; yt := nullif(el->>'year_to','')::int;
        eng := nullif(btrim(el->>'engine'),'');
      exception when others then raise exception 'Check the fitment lines'; end;
      if not exists (select 1 from public.vehicle_makes where id = mk) then raise exception 'Choose a make from the list'; end if;
      if md is not null and not exists (select 1 from public.vehicle_models where id = md and make_id = mk) then raise exception 'That model does not belong to that make'; end if;
      if yf is not null and yt is not null and yt < yf then raise exception 'The last year cannot be before the first year'; end if;
      insert into public.product_fitment(product_id, make_id, model_id, year_from, year_to, engine) values (p_product, mk, md, yf, yt, eng);
    end loop;
  end if;
  return jsonb_build_object('ok', true, 'product_id', p_product, 'details', public._auto_product_json(p_product));
end $$;
revoke all on function public.vendor_auto_product_save(uuid, uuid, jsonb) from public, anon;
grant execute on function public.vendor_auto_product_save(uuid, uuid, jsonb) to authenticated;

-- =====================================================================================================
-- 6. Service menu and appointments (default off)
-- =====================================================================================================
create or replace function public.vendor_auto_service_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare sid uuid; nm text; descr text; px numeric; dur int; qo boolean; act boolean; pos int;
begin
  perform public._auto_editor(p_vendor);
  p := coalesce(p, '{}'::jsonb);
  begin sid := nullif(p->>'id','')::uuid; exception when others then raise exception 'Check the service'; end;
  if coalesce((p->>'delete')::boolean, false) then
    if sid is null then raise exception 'Choose a service to remove'; end if;
    delete from public.auto_services where id = sid and vendor_id = p_vendor;
    return public.vendor_auto_setup(p_vendor);
  end if;
  begin
    nm := btrim(coalesce(p->>'name','')); descr := nullif(btrim(coalesce(p->>'description','')),''); px := nullif(p->>'price_from_xcd','')::numeric;
    dur := coalesce(nullif(p->>'duration_minutes','')::int, 60); qo := coalesce((p->>'quote_only')::boolean, false);
    act := coalesce((p->>'active')::boolean, true); pos := coalesce(nullif(p->>'position','')::int, 0);
  exception when others then raise exception 'Check the service details'; end;
  if char_length(nm) < 1 or char_length(nm) > 80 then raise exception 'Give the service a name (up to 80 characters)'; end if;
  if px is not null and (px < 0 or px > 100000) then raise exception 'Check the price'; end if;
  if dur < 15 or dur > 480 then raise exception 'A service takes 15 minutes to 8 hours'; end if;
  if sid is null then
    if (select count(*) from public.auto_services where vendor_id = p_vendor) >= 40 then raise exception 'Up to 40 services'; end if;
    insert into public.auto_services(vendor_id, name, description, price_from_xcd, duration_minutes, quote_only, active, position)
    values (p_vendor, nm, descr, px, dur, qo, act, pos);
  else
    update public.auto_services set name = nm, description = descr, price_from_xcd = px, duration_minutes = dur, quote_only = qo, active = act, position = pos
     where id = sid and vendor_id = p_vendor;
    if not found then raise exception 'That service was not found'; end if;
  end if;
  return public.vendor_auto_setup(p_vendor);
end $$;
revoke all on function public.vendor_auto_service_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_auto_service_save(uuid, jsonb) to authenticated;

create or replace function public.vendor_service_rules_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare d int[]; opens time; closes time; mins int; cap int; ahead int; cut int; en boolean;
begin
  perform public._auto_editor(p_vendor);
  p := coalesce(p, '{}'::jsonb);
  begin
    en := coalesce((p->>'enabled')::boolean, false); opens := coalesce(nullif(p->>'opens','')::time, '08:00'); closes := coalesce(nullif(p->>'closes','')::time, '16:00');
    mins := coalesce(nullif(p->>'slot_minutes','')::int, 60); cap := coalesce(nullif(p->>'capacity','')::int, 2);
    ahead := coalesce(nullif(p->>'book_ahead_days','')::int, 14); cut := coalesce(nullif(p->>'cutoff_minutes','')::int, 120);
  exception when others then raise exception 'Check the appointment hours and slot settings'; end;
  if jsonb_typeof(p->'days') = 'array' then
    select coalesce(array_agg(distinct (x #>> '{}')::int order by (x #>> '{}')::int), '{}') into d from jsonb_array_elements(p->'days') x;
  else d := '{1,2,3,4,5}'::int[]; end if;
  if d is null or cardinality(d) = 0 or not (d <@ '{0,1,2,3,4,5,6}'::int[]) then raise exception 'Choose the days of the week (Sunday is 0)'; end if;
  if closes <= opens then raise exception 'Appointments must end after they start'; end if;
  if mins not in (30,60,90,120) then raise exception 'Slots are 30, 60, 90 or 120 minutes'; end if;
  if cap < 1 or cap > 20 then raise exception 'Each slot can take 1 to 20 vehicles (bays)'; end if;
  if ahead < 1 or ahead > 60 then raise exception 'Customers can book 1 to 60 days ahead'; end if;
  if cut < 0 or cut > 2880 then raise exception 'The cut-off is 0 to 48 hours before the slot'; end if;
  insert into public.vendor_service_rules(vendor_id, enabled, days, opens, closes, slot_minutes, capacity, book_ahead_days, cutoff_minutes, updated_at, updated_by)
  values (p_vendor, en, d, opens, closes, mins, cap, ahead, cut, now(), auth.uid())
  on conflict (vendor_id) do update set enabled = excluded.enabled, days = excluded.days, opens = excluded.opens, closes = excluded.closes,
    slot_minutes = excluded.slot_minutes, capacity = excluded.capacity, book_ahead_days = excluded.book_ahead_days,
    cutoff_minutes = excluded.cutoff_minutes, updated_at = now(), updated_by = auth.uid();
  perform public._audit(p_vendor, 'service_rules', null, jsonb_build_object('enabled', en));
  return public.vendor_auto_setup(p_vendor);
end $$;
revoke all on function public.vendor_service_rules_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_service_rules_save(uuid, jsonb) to authenticated;

create or replace function public.auto_service_slots(p_vendor uuid, p_from date default null, p_days int default 7) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r public.vendor_service_rules; s public.vendor_template_settings; start_d date; n int; d date; t time; st timestamptz; en timestamptz;
  out jsonb := '[]'::jsonb; used int; nowg timestamptz := now(); today date;
begin
  if not public._auto_shop(p_vendor) then return jsonb_build_object('enabled', false, 'slots', '[]'::jsonb); end if;
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  select * into r from public.vendor_service_rules where vendor_id = p_vendor;
  if not found or not r.enabled or not coalesce(s.auto_service_enabled, false) then return jsonb_build_object('enabled', false, 'slots', '[]'::jsonb); end if;
  today := (nowg at time zone 'America/Grenada')::date; start_d := greatest(coalesce(p_from, today), today);
  n := least(greatest(coalesce(p_days, 7), 1), r.book_ahead_days);
  for d in select gs::date from generate_series(start_d, least(start_d + (n - 1), today + r.book_ahead_days), interval '1 day') gs loop
    if not extract(dow from d)::int = any(r.days) then continue; end if;
    t := r.opens;
    while t + (r.slot_minutes || ' minutes')::interval <= r.closes loop
      st := (d::text || ' ' || t::text)::timestamp at time zone 'America/Grenada'; en := st + (r.slot_minutes || ' minutes')::interval;
      if st >= nowg + (r.cutoff_minutes || ' minutes')::interval then
        select count(*)::int into used from public.auto_appointments a where a.vendor_id = p_vendor and a.slot_start = st and a.status in ('requested','confirmed');
        out := out || jsonb_build_array(jsonb_build_object('start', st, 'end', en, 'capacity', r.capacity, 'used', used,
          'remaining', greatest(r.capacity - used, 0), 'full', used >= r.capacity));
      end if;
      t := t + (r.slot_minutes || ' minutes')::interval;
    end loop;
  end loop;
  return jsonb_build_object('enabled', true, 'slots', out, 'opens', r.opens, 'closes', r.closes, 'slot_minutes', r.slot_minutes,
    'capacity', r.capacity, 'days', to_jsonb(r.days), 'book_ahead_days', r.book_ahead_days);
end $$;
revoke all on function public.auto_service_slots(uuid, date, int) from public;
grant execute on function public.auto_service_slots(uuid, date, int) to anon, authenticated;

create or replace function public.auto_appointment_book(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); r public.vendor_service_rules; s public.vendor_template_settings; sv public.auto_services; slot timestamptz; local_ts timestamp;
  d date; t time; mins numeric; used int; veh jsonb; ph text; nts text; aid uuid;
begin
  if u is null then raise exception 'Please log in'; end if;
  if not public._auto_shop(p_vendor) then raise exception 'Appointments are part of the Automotive Parts template'; end if;
  p := coalesce(p, '{}'::jsonb);
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  select * into r from public.vendor_service_rules where vendor_id = p_vendor;
  if not found or not r.enabled or not coalesce(s.auto_service_enabled, false) then raise exception 'This shop is not taking service appointments online'; end if;
  begin select * into sv from public.auto_services where id = (p->>'service_id')::uuid and vendor_id = p_vendor and active;
  exception when others then sv := null; end;
  if sv.id is null then raise exception 'Choose a service from the menu'; end if;
  if sv.quote_only then raise exception 'This service is by quote. Request a quote instead.'; end if;
  begin slot := (p->>'slot_start')::timestamptz; exception when others then raise exception 'Choose an appointment time'; end;
  if slot is null then raise exception 'Choose an appointment time'; end if;
  ph := btrim(coalesce(p->>'contact_phone','')); nts := nullif(btrim(coalesce(p->>'notes','')),'');
  if char_length(ph) not between 7 and 20 then raise exception 'Enter a contact phone number'; end if;
  if char_length(coalesce(nts,'')) > 500 then raise exception 'Notes are up to 500 characters'; end if;
  veh := public._auto_veh(u, case when nullif(p->>'vehicle_id','') is not null then jsonb_build_object('vehicle_id', p->>'vehicle_id') else p->'vehicle' end);
  veh := veh - 'plate' - 'vin';
  local_ts := slot at time zone 'America/Grenada'; d := local_ts::date; t := local_ts::time;
  if not extract(dow from d)::int = any(r.days) then raise exception 'That day is not available for appointments'; end if;
  if t < r.opens or (t + (r.slot_minutes || ' minutes')::interval) > r.closes then raise exception 'Choose a time between % and %', to_char(r.opens, 'FMHH:MI AM'), to_char(r.closes, 'FMHH:MI AM'); end if;
  mins := extract(epoch from (t - r.opens)) / 60.0;
  if mod(round(mins::numeric, 6), r.slot_minutes) <> 0 then raise exception 'Choose one of the listed appointment times'; end if;
  if slot < now() + (r.cutoff_minutes || ' minutes')::interval then raise exception 'That time is too soon'; end if;
  if d > ((now() at time zone 'America/Grenada')::date + r.book_ahead_days) then raise exception 'Appointments can be booked up to % days ahead', r.book_ahead_days; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_vendor::text || '|svc|' || slot::text, 0));
  select count(*)::int into used from public.auto_appointments a where a.vendor_id = p_vendor and a.slot_start = slot and a.status in ('requested','confirmed');
  if used >= r.capacity then raise exception 'That time is full. Please choose another.'; end if;
  if (select count(*) from public.auto_appointments where customer_id = u and vendor_id = p_vendor and status in ('requested','confirmed') and slot_start > now()) >= 5 then
    raise exception 'You already have 5 upcoming appointments with this shop'; end if;
  insert into public.auto_appointments(vendor_id, customer_id, service_id, service_name, slot_start, vehicle, notes, contact_phone)
  values (p_vendor, u, sv.id, sv.name, slot, veh, nts, ph) returning id into aid;
  return jsonb_build_object('ok', true, 'id', aid, 'status', 'requested', 'slot_start', slot, 'service', sv.name);
end $$;
revoke all on function public.auto_appointment_book(uuid, jsonb) from public, anon;
grant execute on function public.auto_appointment_book(uuid, jsonb) to authenticated;

create or replace function public.my_auto_appointments() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please log in'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'vendor_id', a.vendor_id, 'vendor_name', v.name, 'service', a.service_name,
      'slot_start', a.slot_start, 'status', a.status, 'vehicle', a.vehicle, 'notes', a.notes) order by a.slot_start desc)
    from public.auto_appointments a join public.vendors v on v.id = a.vendor_id where a.customer_id = u), '[]'::jsonb);
end $$;
revoke all on function public.my_auto_appointments() from public, anon;
grant execute on function public.my_auto_appointments() to authenticated;

create or replace function public.auto_appointment_cancel(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  update public.auto_appointments set status = 'cancelled', updated_at = now()
   where id = p_id and customer_id = auth.uid() and status in ('requested','confirmed') and slot_start > now();
  if not found then raise exception 'That appointment cannot be cancelled'; end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.auto_appointment_cancel(uuid) from public, anon;
grant execute on function public.auto_appointment_cancel(uuid) to authenticated;

create or replace function public.vendor_auto_appointments(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then raise exception 'Only the shop team can see appointments'; end if;
  if not public._auto_shop(p_vendor) then return jsonb_build_object('is_auto_parts', false, 'appointments', '[]'::jsonb); end if;
  return jsonb_build_object('is_auto_parts', true, 'appointments', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'customer_id', a.customer_id,
      'customer_name', p.full_name, 'service', a.service_name, 'slot_start', a.slot_start, 'status', a.status, 'vehicle', a.vehicle, 'notes', a.notes,
      'contact_phone', a.contact_phone) order by a.slot_start)
    from public.auto_appointments a join public.profiles p on p.id = a.customer_id
   where a.vendor_id = p_vendor and a.slot_start > now() - interval '2 days'), '[]'::jsonb));
end $$;
revoke all on function public.vendor_auto_appointments(uuid) from public, anon;
grant execute on function public.vendor_auto_appointments(uuid) to authenticated;

create or replace function public.vendor_auto_appointment_set(p_vendor uuid, p_id uuid, p_status text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (public.vendor_perm(p_vendor, 'orders_update') or public.is_admin()) then raise exception 'Only the shop team can update appointments'; end if;
  if not public._auto_shop(p_vendor) then raise exception 'These tools are part of the Automotive Parts template'; end if;
  if p_status not in ('confirmed','declined','done','cancelled') then raise exception 'Choose confirmed, declined, done or cancelled'; end if;
  update public.auto_appointments set status = p_status, updated_at = now() where id = p_id and vendor_id = p_vendor and status <> 'cancelled';
  if not found then raise exception 'That appointment was not found'; end if;
  return public.vendor_auto_appointments(p_vendor);
end $$;
revoke all on function public.vendor_auto_appointment_set(uuid, uuid, text) from public, anon;
grant execute on function public.vendor_auto_appointment_set(uuid, uuid, text) to authenticated;

-- =====================================================================================================
-- 7. Shop page data, part search and the fitment check
-- =====================================================================================================
create or replace function public.auto_page(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.vendor_template_settings; r public.vendor_service_rules;
begin
  if not public._auto_shop(p_vendor) then return jsonb_build_object('is_auto_parts', false); end if;
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  select * into r from public.vendor_service_rules where vendor_id = p_vendor;
  return jsonb_build_object('is_auto_parts', true,
    'fitment_enabled', coalesce(s.auto_fitment_enabled, false), 'requests_enabled', coalesce(s.auto_requests_enabled, false),
    'special_enabled', coalesce(s.auto_special_enabled, false),
    'service_enabled', coalesce(s.auto_service_enabled, false) and coalesce(r.enabled, false),
    'pickup', (select to_jsonb(x) from public.vendor_pickup_rules x where x.vendor_id = p_vendor),
    'heavy_delivery_enabled', coalesce(s.heavy_delivery_enabled, false), 'heavy_delivery_fee_xcd', coalesce(s.heavy_delivery_fee_xcd, 0),
    'heavy_delivery_basis', coalesce(s.heavy_delivery_basis, 'flat'),
    'services', case when coalesce(s.auto_service_enabled, false) and coalesce(r.enabled, false) then coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', x.id, 'name', x.name, 'description', x.description, 'price_from_xcd', x.price_from_xcd, 'duration_minutes', x.duration_minutes,
        'quote_only', x.quote_only)) order by x.position, x.name) from public.auto_services x where x.vendor_id = p_vendor and x.active), '[]'::jsonb) else '[]'::jsonb end,
    'products', coalesce((select jsonb_object_agg(pr.id::text, public._auto_product_json(pr.id) || jsonb_build_object('name', pr.name, 'price_xcd', pr.price_xcd,
        'is_heavy', coalesce(pr.is_heavy, false)))
      from public.products pr join public.product_part_details d on d.product_id = pr.id where pr.vendor_id = p_vendor and pr.active), '{}'::jsonb));
end $$;
revoke all on function public.auto_page(uuid) from public;
grant execute on function public.auto_page(uuid) to anon, authenticated;

create or replace function public.auto_parts_search(p_vendor uuid, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare q text; c text; veh jsonb; ids uuid[]; fit jsonb := '{}'::jsonb; matches jsonb := '[]'::jsonb; tyre text; nums int[]; tk text; fits_only boolean;
  rec record; m text; u uuid := auth.uid();
begin
  if not public._auto_shop(p_vendor) then return jsonb_build_object('is_auto_parts', false); end if;
  p := coalesce(p, '{}'::jsonb);
  q := nullif(btrim(coalesce(p->>'q','')), ''); c := public._auto_clean(q); tk := nullif(p->>'kind','');
  tyre := nullif(btrim(coalesce(p->>'tyre','')), ''); fits_only := coalesce((p->>'fits_only')::boolean, false);
  if char_length(coalesce(q,'')) > 80 then raise exception 'Search for up to 80 characters'; end if;
  if tyre is not null then
    select array_agg(x::int) into nums from regexp_split_to_table(regexp_replace(tyre, '[^0-9]+', ' ', 'g'), '\s+') x where x <> '';
    if nums is null or cardinality(nums) <> 3 then raise exception 'Enter a tyre size like 205/55R16'; end if;
  end if;
  veh := public._auto_veh(u, case when nullif(p->>'vehicle_id','') is not null then jsonb_build_object('vehicle_id', p->>'vehicle_id') else p->'vehicle' end);
  for rec in select pr.id, pr.name, d.* from public.products pr join public.product_part_details d on d.product_id = pr.id
              where pr.vendor_id = p_vendor and pr.active loop
    fit := fit || jsonb_build_object(rec.id::text, public._auto_fit(rec.id, veh));
    m := null;
    if c is not null then
      if rec.part_clean = c then m := 'part_number';
      elsif c = any(rec.oem_clean) then m := 'oem';
      elsif c = any(rec.cross_clean) then m := 'cross_reference';
      elsif char_length(c) >= 3 and rec.part_clean like '%' || c || '%' then m := 'part_number';
      elsif lower(rec.name) like '%' || lower(q) || '%' then m := 'name';
      elsif lower(coalesce(rec.brand,'')) like '%' || lower(q) || '%' then m := 'brand';
      end if;
      if m is null then continue; end if;
    end if;
    if tk is not null and rec.kind <> tk then continue; end if;
    if tyre is not null and not (rec.kind = 'tyre' and rec.tyre_width = nums[1] and rec.tyre_aspect = nums[2] and rec.tyre_rim = nums[3]) then continue; end if;
    if fits_only and (fit->>(rec.id::text)) not in ('fits','universal','n/a') then continue; end if;
    matches := matches || jsonb_build_array(jsonb_build_object('product_id', rec.id, 'match', m, 'fit', fit->>(rec.id::text)));
  end loop;
  if c is not null and char_length(c) >= 3 and jsonb_array_length(matches) = 0
     and (select count(*) from public.auto_search_log where vendor_id = p_vendor and created_at > now() - interval '1 hour') < 200 then
    insert into public.auto_search_log(vendor_id, term) values (p_vendor, c);
  end if;
  return jsonb_build_object('is_auto_parts', true, 'matches', matches, 'fit', fit, 'vehicle', case when veh is null then null else veh - 'plate' - 'vin' end);
end $$;
revoke all on function public.auto_parts_search(uuid, jsonb) from public;
grant execute on function public.auto_parts_search(uuid, jsonb) to anon, authenticated;

create or replace function public.auto_fitment_check(p_vendor uuid, p_vehicle jsonb, p_products uuid[]) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.vendor_template_settings; veh jsonb; lines jsonb := '[]'::jsonb; pid uuid; st text; need boolean := false; u uuid := auth.uid();
begin
  if not public._auto_shop(p_vendor) then return jsonb_build_object('enabled', false, 'lines', '[]'::jsonb, 'needs_confirm', false); end if;
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  if not coalesce(s.auto_fitment_enabled, false) then return jsonb_build_object('enabled', false, 'lines', '[]'::jsonb, 'needs_confirm', false); end if;
  veh := public._auto_veh(u, p_vehicle);
  foreach pid in array coalesce(p_products, '{}') loop
    if not exists (select 1 from public.products where id = pid and vendor_id = p_vendor) then continue; end if;
    st := public._auto_fit(pid, veh);
    if st not in ('fits','universal','n/a') then need := true; end if;
    lines := lines || jsonb_build_array(jsonb_build_object('product_id', pid, 'name', (select name from public.products where id = pid), 'status', st));
  end loop;
  return jsonb_build_object('enabled', true, 'lines', lines, 'needs_confirm', need,
    'vehicle', case when veh is null then null else veh - 'plate' - 'vin' end);
end $$;
revoke all on function public.auto_fitment_check(uuid, jsonb, uuid[]) from public;
grant execute on function public.auto_fitment_check(uuid, jsonb, uuid[]) to anon, authenticated;

create or replace function public.auto_slots(p_vendor uuid, p_from date default null, p_days int default 7) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public._auto_shop(p_vendor) then return jsonb_build_object('enabled', false, 'slots', '[]'::jsonb); end if;
  return public.foodstore_slots(p_vendor, p_from, p_days);
end $$;
revoke all on function public.auto_slots(uuid, date, int) from public;
grant execute on function public.auto_slots(uuid, date, int) to anon, authenticated;

-- =====================================================================================================
-- 8. Requests (part request, special order, service quote): messages and quotes
-- =====================================================================================================
create or replace function public._auto_expire() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.auto_quotes set status = 'expired' where status = 'open' and expires_at < now();
  update public.auto_requests r set status = 'expired', updated_at = now()
   where r.status = 'quoted' and not exists (select 1 from public.auto_quotes q where q.request_id = r.id and q.status = 'open');
end $$;
revoke all on function public._auto_expire() from public, anon, authenticated;

create or replace function public._auto_req_json(p_req uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', r.id, 'vendor_id', r.vendor_id, 'kind', r.kind, 'status', r.status, 'part_name', r.part_name,
    'part_number', r.part_number, 'vehicle', r.vehicle, 'details', r.details, 'order_id', r.order_id, 'created_at', r.created_at,
    'messages', coalesce((select jsonb_agg(jsonb_build_object('from_shop', m.from_shop, 'body', m.body, 'created_at', m.created_at) order by m.id)
        from public.auto_request_messages m where m.request_id = r.id), '[]'::jsonb),
    'quote', (select jsonb_build_object('id', q.id, 'status', q.status, 'total_xcd', q.total_xcd, 'deposit_xcd', q.deposit_xcd, 'note', q.note,
        'expires_at', q.expires_at,
        'lines', coalesce((select jsonb_agg(jsonb_build_object('product_id', l.product_id, 'name', p.name, 'qty', l.qty, 'unit_price_xcd', l.unit_price_xcd, 'note', l.note) order by l.position)
            from public.auto_quote_lines l join public.products p on p.id = l.product_id where l.quote_id = q.id), '[]'::jsonb))
        from public.auto_quotes q where q.request_id = r.id and q.status <> 'withdrawn' order by q.created_at desc limit 1))
  from public.auto_requests r where r.id = p_req;
$$;
revoke all on function public._auto_req_json(uuid) from public, anon, authenticated;

create or replace function public.auto_request_submit(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); s public.vendor_template_settings; r public.vendor_service_rules; kind text; nm text; pn text; dt text; ph text; veh jsonb; rid uuid;
begin
  if u is null then raise exception 'Please log in'; end if;
  if not public._auto_shop(p_vendor) then raise exception 'Requests are part of the Automotive Parts template'; end if;
  p := coalesce(p, '{}'::jsonb);
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  select * into r from public.vendor_service_rules where vendor_id = p_vendor;
  kind := coalesce(nullif(p->>'kind',''), 'part');
  if kind not in ('part','special','service') then raise exception 'Choose part request, special order or service quote'; end if;
  if kind = 'part' and not coalesce(s.auto_requests_enabled, false) then raise exception 'This shop is not taking part requests online'; end if;
  if kind = 'special' and not coalesce(s.auto_special_enabled, false) then raise exception 'This shop is not taking special orders online'; end if;
  if kind = 'service' and not (coalesce(s.auto_service_enabled, false) and coalesce(r.enabled, false)) then raise exception 'This shop is not taking service quote requests online'; end if;
  nm := btrim(coalesce(p->>'part_name','')); pn := nullif(btrim(coalesce(p->>'part_number','')),''); dt := nullif(btrim(coalesce(p->>'details','')),'');
  ph := btrim(coalesce(p->>'contact_phone',''));
  if char_length(nm) not between 1 and 120 then raise exception 'Tell the shop what you need (up to 120 characters)'; end if;
  if char_length(coalesce(pn,'')) > 40 or char_length(coalesce(dt,'')) > 1000 then raise exception 'Part number or details too long'; end if;
  if char_length(ph) not between 7 and 20 then raise exception 'Enter a contact phone number'; end if;
  if (select count(*) from public.auto_requests where customer_id = u and vendor_id = p_vendor and status in ('new','quoted')) >= 10 then
    raise exception 'You already have 10 open requests with this shop'; end if;
  veh := public._auto_veh(u, case when nullif(p->>'vehicle_id','') is not null then jsonb_build_object('vehicle_id', p->>'vehicle_id') else p->'vehicle' end);
  veh := veh - 'plate' - 'vin';
  insert into public.auto_requests(vendor_id, customer_id, kind, part_name, part_number, vehicle, details, contact_phone)
  values (p_vendor, u, kind, nm, pn, veh, dt, ph) returning id into rid;
  return public._auto_req_json(rid);
end $$;
revoke all on function public.auto_request_submit(uuid, jsonb) from public, anon;
grant execute on function public.auto_request_submit(uuid, jsonb) to authenticated;

create or replace function public.my_auto_requests(p_vendor uuid default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Please log in'; end if;
  perform public._auto_expire();
  return coalesce((select jsonb_agg(public._auto_req_json(r.id) || jsonb_build_object('vendor_name', v.name) order by r.created_at desc)
    from public.auto_requests r join public.vendors v on v.id = r.vendor_id
   where r.customer_id = u and (p_vendor is null or r.vendor_id = p_vendor)), '[]'::jsonb);
end $$;
revoke all on function public.my_auto_requests(uuid) from public, anon;
grant execute on function public.my_auto_requests(uuid) to authenticated;

create or replace function public.vendor_auto_inbox(p_vendor uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then raise exception 'Only the shop team can see requests'; end if;
  if not public._auto_shop(p_vendor) then return jsonb_build_object('is_auto_parts', false, 'requests', '[]'::jsonb); end if;
  perform public._auto_expire();
  return jsonb_build_object('is_auto_parts', true, 'requests', coalesce((select jsonb_agg(public._auto_req_json(r.id)
      || jsonb_build_object('customer_name', p.full_name, 'contact_phone', r.contact_phone) order by r.created_at desc)
    from public.auto_requests r join public.profiles p on p.id = r.customer_id where r.vendor_id = p_vendor), '[]'::jsonb));
end $$;
revoke all on function public.vendor_auto_inbox(uuid) from public, anon;
grant execute on function public.vendor_auto_inbox(uuid) to authenticated;

create or replace function public.auto_request_message(p_request uuid, p_body text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); r public.auto_requests; shop boolean; b text := btrim(coalesce(p_body, ''));
begin
  if u is null then raise exception 'Please log in'; end if;
  select * into r from public.auto_requests where id = p_request;
  if not found then raise exception 'That request was not found'; end if;
  shop := public.vendor_perm(r.vendor_id, 'orders_update');
  if r.customer_id is distinct from u and not shop then raise exception 'That request was not found'; end if;
  if char_length(b) not between 1 and 1000 then raise exception 'Write a message (up to 1000 characters)'; end if;
  if r.status in ('cancelled','expired','declined','ordered') then raise exception 'This request is closed'; end if;
  insert into public.auto_request_messages(request_id, author_id, from_shop, body) values (r.id, u, shop and r.customer_id is distinct from u, b);
  update public.auto_requests set updated_at = now() where id = r.id;
  return public._auto_req_json(r.id);
end $$;
revoke all on function public.auto_request_message(uuid, text) from public, anon;
grant execute on function public.auto_request_message(uuid, text) to authenticated;

create or replace function public.vendor_auto_quote_send(p_vendor uuid, p_request uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.auto_requests; el jsonb; pid uuid; qy int; px numeric; tot numeric := 0; i int := 0; days int; dep numeric; qid uuid; hasl boolean; nt text;
begin
  perform public._auto_editor(p_vendor);
  select * into r from public.auto_requests where id = p_request and vendor_id = p_vendor;
  if not found then raise exception 'That request was not found'; end if;
  if r.status not in ('new','quoted') then raise exception 'This request is closed'; end if;
  p := coalesce(p, '{}'::jsonb);
  begin days := least(greatest(coalesce(nullif(p->>'days','')::int, 14), 1), 60); dep := coalesce(nullif(p->>'deposit_xcd','')::numeric, 0);
  exception when others then raise exception 'Check the quote'; end;
  nt := nullif(btrim(coalesce(p->>'note','')), '');
  if char_length(coalesce(nt,'')) > 500 then raise exception 'The note is up to 500 characters'; end if;
  hasl := jsonb_typeof(p->'lines') = 'array' and jsonb_array_length(p->'lines') > 0;
  update public.auto_quotes set status = 'withdrawn' where request_id = r.id and status = 'open';
  insert into public.auto_quotes(request_id, vendor_id, total_xcd, deposit_xcd, note, expires_at, created_by)
  values (r.id, p_vendor, 0, 0, nt, now() + (days || ' days')::interval, auth.uid()) returning id into qid;
  if hasl then
    for el in select * from jsonb_array_elements(p->'lines') loop
      begin pid := (el->>'product_id')::uuid; qy := (el->>'qty')::int; px := (el->>'unit_price_xcd')::numeric;
      exception when others then raise exception 'Each quote line needs a product, quantity and unit price'; end;
      if not exists (select 1 from public.products where id = pid and vendor_id = p_vendor and active) then raise exception 'Every line must be a product from this shop'; end if;
      if qy is null or qy < 1 or qy > 99 or px is null or px < 0 or px > 10000 then raise exception 'Each quote line needs a product, quantity and unit price'; end if;
      i := i + 1;
      insert into public.auto_quote_lines(quote_id, product_id, qty, unit_price_xcd, note, position) values (qid, pid, qy, px, nullif(btrim(coalesce(el->>'note','')),''), i);
      tot := tot + round(px * qy, 2);
    end loop;
  else
    begin tot := (p->>'total_xcd')::numeric; exception when others then raise exception 'Enter the quote total'; end;
    if tot is null or tot < 0 or tot > 100000 then raise exception 'Enter the quote total'; end if;
  end if;
  if dep < 0 or dep > tot then raise exception 'The deposit cannot be more than the quote total'; end if;
  if dep > 0 and r.kind = 'service' then raise exception 'Service quotes do not take a deposit'; end if;
  update public.auto_quotes set total_xcd = tot, deposit_xcd = dep where id = qid;
  update public.auto_requests set status = 'quoted', updated_at = now() where id = r.id;
  return public._auto_req_json(r.id);
end $$;
revoke all on function public.vendor_auto_quote_send(uuid, uuid, jsonb) from public, anon;
grant execute on function public.vendor_auto_quote_send(uuid, uuid, jsonb) to authenticated;

create or replace function public.vendor_auto_decline(p_vendor uuid, p_request uuid, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.auto_requests; why text := nullif(btrim(coalesce(p_reason,'')), '');
begin
  perform public._auto_editor(p_vendor);
  select * into r from public.auto_requests where id = p_request and vendor_id = p_vendor;
  if not found then raise exception 'That request was not found'; end if;
  if r.status not in ('new','quoted') then raise exception 'This request is closed'; end if;
  if char_length(coalesce(why,'')) > 500 then raise exception 'The reason is up to 500 characters'; end if;
  update public.auto_quotes set status = 'withdrawn' where request_id = r.id and status = 'open';
  update public.auto_requests set status = 'declined', updated_at = now() where id = r.id;
  insert into public.auto_request_messages(request_id, author_id, from_shop, body) values (r.id, auth.uid(), true, coalesce(why, 'Sorry, we cannot supply this part.'));
  return public._auto_req_json(r.id);
end $$;
revoke all on function public.vendor_auto_decline(uuid, uuid, text) from public, anon;
grant execute on function public.vendor_auto_decline(uuid, uuid, text) to authenticated;

create or replace function public.auto_request_cancel(p_request uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  update public.auto_requests set status = 'cancelled', updated_at = now() where id = p_request and customer_id = auth.uid() and status in ('new','quoted');
  if not found then raise exception 'That request cannot be cancelled'; end if;
  update public.auto_quotes set status = 'withdrawn' where request_id = p_request and status = 'open';
  return public._auto_req_json(p_request);
end $$;
revoke all on function public.auto_request_cancel(uuid) from public, anon;
grant execute on function public.auto_request_cancel(uuid) to authenticated;

create or replace function public.auto_quote_decline(p_quote uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.auto_quotes; r public.auto_requests;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select q2.* into q from public.auto_quotes q2 join public.auto_requests r2 on r2.id = q2.request_id where q2.id = p_quote and r2.customer_id = auth.uid();
  if not found or q.status <> 'open' then raise exception 'That quote cannot be declined'; end if;
  update public.auto_quotes set status = 'declined', decided_at = now() where id = q.id;
  update public.auto_requests set status = 'declined', updated_at = now() where id = q.request_id;
  return public._auto_req_json(q.request_id);
end $$;
revoke all on function public.auto_quote_decline(uuid) from public, anon;
grant execute on function public.auto_quote_decline(uuid) to authenticated;

create or replace function public.auto_quote_accept(p_quote uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.auto_quotes;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select q2.* into q from public.auto_quotes q2 join public.auto_requests r2 on r2.id = q2.request_id where q2.id = p_quote and r2.customer_id = auth.uid();
  if not found then raise exception 'That quote was not found'; end if;
  if q.status <> 'open' then raise exception 'This quote is no longer open'; end if;
  if q.expires_at < now() then update public.auto_quotes set status = 'expired' where id = q.id; raise exception 'This quote has expired'; end if;
  update public.auto_quotes set status = 'accepted', decided_at = now() where id = q.id;
  update public.auto_requests set status = 'accepted', updated_at = now() where id = q.request_id;
  return public._auto_req_json(q.request_id);
end $$;
revoke all on function public.auto_quote_accept(uuid) from public, anon;
grant execute on function public.auto_quote_accept(uuid) to authenticated;

create or replace function public.auto_quote_place(p_quote uuid, p_contact_phone text, p_plan jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.auto_quotes; r public.auto_requests; cart jsonb; res jsonb; plan jsonb; oid uuid;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select q2.* into q from public.auto_quotes q2 join public.auto_requests r2 on r2.id = q2.request_id where q2.id = p_quote and r2.customer_id = auth.uid();
  if not found then raise exception 'That quote was not found'; end if;
  select * into r from public.auto_requests where id = q.request_id;
  if q.status <> 'accepted' or r.status <> 'accepted' then raise exception 'Accept the quote before placing the order'; end if;
  if q.expires_at < now() then raise exception 'This quote has expired'; end if;
  select jsonb_agg(jsonb_build_object('product_id', l.product_id, 'quantity', l.qty) order by l.position) into cart from public.auto_quote_lines l where l.quote_id = q.id;
  if cart is null then raise exception 'This quote is for you to settle with the shop (it has no lines to order)'; end if;
  plan := coalesce(p_plan, '{}'::jsonb);
  perform set_config('cc.auto_quote', q.id::text, true);
  begin res := public.place_order_v2(cart, plan, p_contact_phone, null, null, null, 'pickup', null);
  exception when others then perform set_config('cc.auto_quote', '', true); raise; end;
  perform set_config('cc.auto_quote', '', true);
  begin oid := (res->0->>'id')::uuid; exception when others then oid := null; end;
  update public.auto_requests set status = 'ordered', order_id = oid, updated_at = now() where id = r.id;
  return res;
end $$;
revoke all on function public.auto_quote_place(uuid, text, jsonb) from public, anon;
grant execute on function public.auto_quote_place(uuid, text, jsonb) to authenticated;

-- =====================================================================================================
-- 9. Orders: vehicle, part snapshot, deposit received. Plate and VIN are only visible to the customer and the shop.
-- =====================================================================================================
create or replace function public.auto_order_details(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare o record; x public.auto_order_extra; dep numeric;
begin
  if auth.uid() is null then raise exception 'Please log in'; end if;
  select id, vendor_id, consumer_id into o from public.orders where id = p_order;
  if not found or not (o.consumer_id = auth.uid() or public.vendor_perm(o.vendor_id, 'orders_view')) then raise exception 'That order was not found'; end if;
  select * into x from public.auto_order_extra where order_id = p_order;
  select coalesce(sum(auto_deposit_xcd), 0) into dep from public.order_items where order_id = p_order;
  dep := dep + coalesce(x.deposit_xcd, 0);
  return jsonb_build_object('order_id', p_order, 'vehicle', x.vehicle, 'fit_confirmed', coalesce(x.fit_confirmed, false),
    'deposit_xcd', dep, 'deposit_paid_at', x.deposit_paid_at,
    'balance_xcd', greatest((select total_xcd from public.orders where id = p_order) - case when x.deposit_paid_at is not null then dep else 0 end, 0),
    'lines', coalesce((select jsonb_agg(jsonb_build_object('item_id', i.id, 'name', i.product_name, 'qty', i.quantity, 'part', i.auto_part, 'deposit_xcd', i.auto_deposit_xcd) order by i.product_name)
        from public.order_items i where i.order_id = p_order and (i.auto_part is not null)), '[]'::jsonb));
end $$;
revoke all on function public.auto_order_details(uuid) from public, anon;
grant execute on function public.auto_order_details(uuid) to authenticated;

create or replace function public.vendor_auto_deposit_mark(p_order uuid, p_paid boolean default true) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare o record; dep numeric;
begin
  select id, vendor_id, consumer_id into o from public.orders where id = p_order;
  if not found or not (public.vendor_perm(o.vendor_id, 'orders_update')) then raise exception 'Only the shop team can record a deposit'; end if;
  if not public._auto_shop(o.vendor_id) then raise exception 'These tools are part of the Automotive Parts template'; end if;
  select coalesce(sum(auto_deposit_xcd), 0) + coalesce((select deposit_xcd from public.auto_order_extra where order_id = p_order), 0) into dep
    from public.order_items where order_id = p_order;
  if dep <= 0 then raise exception 'This order has no deposit'; end if;
  insert into public.auto_order_extra(order_id, vendor_id, consumer_id, deposit_paid_at, deposit_marked_by)
  values (p_order, o.vendor_id, o.consumer_id, case when coalesce(p_paid, true) then now() end, auth.uid())
  on conflict (order_id) do update set deposit_paid_at = case when coalesce(p_paid, true) then now() end, deposit_marked_by = auth.uid();
  perform public._audit(o.vendor_id, 'auto_deposit', p_order, jsonb_build_object('paid', coalesce(p_paid, true), 'deposit_xcd', dep));
  return public.auto_order_details(p_order);
end $$;
revoke all on function public.vendor_auto_deposit_mark(uuid, boolean) from public, anon;
grant execute on function public.vendor_auto_deposit_mark(uuid, boolean) to authenticated;

create or replace function public.vendor_auto_orders(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then raise exception 'Only the shop team can see orders'; end if;
  if not public._auto_shop(p_vendor) then return jsonb_build_object('is_auto_parts', false, 'orders', '[]'::jsonb); end if;
  return jsonb_build_object('is_auto_parts', true, 'orders', coalesce((select jsonb_agg(public.auto_order_details(o.id)
      || jsonb_build_object('order_number', o.order_number, 'status', o.status, 'total_xcd', o.total_xcd, 'customer_name', p.full_name, 'created_at', o.created_at)
      order by o.created_at desc)
    from (select oo.* from public.orders oo where oo.vendor_id = p_vendor and oo.created_at > now() - interval '90 days'
            and (exists (select 1 from public.auto_order_extra e where e.order_id = oo.id) or exists (select 1 from public.order_items i where i.order_id = oo.id and i.auto_part is not null))
           order by oo.created_at desc limit 40) o
    join public.profiles p on p.id = o.consumer_id), '[]'::jsonb));
end $$;
revoke all on function public.vendor_auto_orders(uuid) from public, anon;
grant execute on function public.vendor_auto_orders(uuid) to authenticated;

create or replace function public.vendor_auto_insights(p_vendor uuid, p_days int default 30) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare d int := least(greatest(coalesce(p_days, 30), 1), 365); since timestamptz := now() - make_interval(days => least(greatest(coalesce(p_days, 30), 1), 365));
begin
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then raise exception 'Only the shop team can see insights'; end if;
  if not public._auto_shop(p_vendor) then return jsonb_build_object('is_auto_parts', false); end if;
  return jsonb_build_object('is_auto_parts', true, 'days', d,
    'orders', (select count(*) from public.orders o where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'),
    'sales_xcd', (select coalesce(sum(o.total_xcd), 0) from public.orders o where o.vendor_id = p_vendor and o.created_at >= since and o.status <> 'cancelled'),
    'no_match_searches', coalesce((select jsonb_agg(jsonb_build_object('term', s.term, 'count', s.n) order by s.n desc, s.term)
        from (select term, count(*) n from public.auto_search_log where vendor_id = p_vendor and created_at >= since group by term order by count(*) desc, term limit 10) s), '[]'::jsonb),
    'top_makes', coalesce((select jsonb_agg(jsonb_build_object('make', s.mk, 'orders', s.n) order by s.n desc, s.mk)
        from (select e.vehicle->>'make' mk, count(*) n from public.auto_order_extra e join public.orders o on o.id = e.order_id
               where e.vendor_id = p_vendor and o.created_at >= since and e.vehicle->>'make' is not null group by 1 order by count(*) desc limit 8) s), '[]'::jsonb),
    'top_models', coalesce((select jsonb_agg(jsonb_build_object('make', s.mk, 'model', s.md, 'orders', s.n) order by s.n desc, s.md)
        from (select e.vehicle->>'make' mk, e.vehicle->>'model' md, count(*) n from public.auto_order_extra e join public.orders o on o.id = e.order_id
               where e.vendor_id = p_vendor and o.created_at >= since and e.vehicle->>'model' is not null group by 1, 2 order by count(*) desc limit 8) s), '[]'::jsonb),
    'requests', (select count(*) from public.auto_requests r where r.vendor_id = p_vendor and r.created_at >= since),
    'requests_ordered', (select count(*) from public.auto_requests r where r.vendor_id = p_vendor and r.created_at >= since and r.status = 'ordered'),
    'appointments', (select count(*) from public.auto_appointments a where a.vendor_id = p_vendor and a.created_at >= since and a.status <> 'cancelled'),
    'deposits_outstanding', (select count(*) from public.orders o where o.vendor_id = p_vendor and o.status <> 'cancelled'
        and (coalesce((select sum(i.auto_deposit_xcd) from public.order_items i where i.order_id = o.id), 0) + coalesce((select e.deposit_xcd from public.auto_order_extra e where e.order_id = o.id), 0)) > 0
        and not exists (select 1 from public.auto_order_extra e where e.order_id = o.id and e.deposit_paid_at is not null)));
end $$;
revoke all on function public.vendor_auto_insights(uuid, int) from public, anon;
grant execute on function public.vendor_auto_insights(uuid, int) to authenticated;

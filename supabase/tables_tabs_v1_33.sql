-- =====================================================================================================
-- v1.33 Order Board Phase 2: tables, dine-in running tabs, served ticks (Pizzeria_Order_Board_Plan.txt, Phase 2 + section 11
-- defaults; Daniel t191u "start phase 2 of the order board"). Pizzeria and Restaurant shops only (same gate as the board).
-- RUN ORDER: after order_board_v1_32.sql, then order_throttle_split_v1_33.sql. Safe to run more than once (additive).
--
--  * vendor_tables        : the shop's tables (name or number, optional seats, optional storefront). Owner / sub-admin manage them.
--  * vendor_tabs          : a running tab on a table (party name optional). One open tab per table (partial unique index).
--  * orders               : + channel (online | waiter | front_desk | table), table_id, table_name, tab_id, round_no, placed_by.
--                           A dine-in round is a normal order with fulfilment 'dine_in' and NO customer (consumer_id null, tab_id set).
--                           Every round goes through place_order, so prices are worked out on the server (_opt_price, Pizza Builder,
--                           preset breaks, deals, VAT) exactly like an online order. Rounds land accepted (Preparing).
--  * order_items          : + delivered_qty / delivered_at / delivered_by (served ticks). order_item_serves logs every tick (undo 120 s).
--  * RPCs (all SECURITY DEFINER, all check vendor_perm): vendor_tables_board, vendor_tables_save, vendor_tab_open, vendor_tab_update,
--      vendor_tab_get, vendor_tab_add_round, vendor_tab_serve, vendor_tab_serve_ticket, vendor_tab_serve_undo, vendor_tab_pay,
--      vendor_tab_close. Viewing needs orders_view; working a tab needs orders_update (owner, sub-admin, staff); managing tables
--      needs vendor_edit or products_edit (owner, sub-admin). Customers never see tables, tabs or dine-in tickets.
--  * Payment on a tab is recorded, not taken: cash or card at the counter, through the existing vendor_record_payment
--    (order_payments), spread over the tab's tickets oldest first. No new payment taking.
-- Vendor numbers and product prices are not touched.
-- =====================================================================================================

-- ---------- small helper: patch one line inside an existing function (idempotent, fails loudly if the text moved) ----------
create or replace function public._cc_patch_fn(p_fn regprocedure, p_old text, p_new text) returns void
language plpgsql set search_path = public, pg_temp as $$
declare def text;
begin
  def := pg_get_functiondef(p_fn);
  if position(p_new in def) > 0 then return; end if;          -- already patched
  if position(p_old in def) = 0 then raise exception 'v1.33 patch: expected text not found in %', p_fn; end if;
  execute replace(def, p_old, p_new);
end $$;
revoke all on function public._cc_patch_fn(regprocedure, text, text) from public, anon, authenticated;

-- =====================================================================================================
-- 1. Tables and tabs
-- =====================================================================================================
create table if not exists public.vendor_tables (
  id            uuid primary key default gen_random_uuid(),
  vendor_id     uuid not null references public.vendors(id) on delete cascade,
  storefront_id uuid references public.storefronts(id) on delete set null,
  name          text not null check (char_length(btrim(name)) between 1 and 30),
  seats         int check (seats is null or seats between 1 and 99),
  position      int not null default 0,
  active        boolean not null default true,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create unique index if not exists vendor_tables_name_uq on public.vendor_tables(vendor_id, lower(btrim(name))) where active;
create index if not exists vendor_tables_vendor_idx on public.vendor_tables(vendor_id, position);

create sequence if not exists public.vendor_tab_seq;
create table if not exists public.vendor_tabs (
  id           uuid primary key default gen_random_uuid(),
  tab_number   text not null unique default ('T-' || lpad(nextval('public.vendor_tab_seq')::text, 5, '0')),
  vendor_id    uuid not null references public.vendors(id) on delete cascade,
  table_id     uuid not null references public.vendor_tables(id),
  table_name   text not null,
  party_name   text check (party_name is null or char_length(party_name) between 1 and 60),
  covers       int check (covers is null or covers between 1 and 99),
  status       text not null default 'open' check (status in ('open','closed')),
  opened_by    uuid,
  opened_at    timestamptz not null default now(),
  closed_by    uuid,
  closed_at    timestamptz,
  close_method text check (close_method is null or close_method in ('cash','card','mixed','none')),
  close_note   text check (close_note is null or char_length(close_note) <= 200),
  total_xcd    numeric(10,2),
  paid_xcd     numeric(10,2),
  savings_xcd  numeric(10,2),
  updated_at   timestamptz not null default now(),
  constraint vendor_tabs_closed_ck check ((status = 'open') = (closed_at is null))
);
create unique index if not exists vendor_tabs_one_open on public.vendor_tabs(table_id) where status = 'open';
create index if not exists vendor_tabs_vendor_idx on public.vendor_tabs(vendor_id, status, opened_at desc);

alter table public.vendor_tables enable row level security;
alter table public.vendor_tabs enable row level security;
revoke all on public.vendor_tables, public.vendor_tabs from public, anon, authenticated;
revoke all on sequence public.vendor_tab_seq from public, anon, authenticated;
grant select on public.vendor_tables, public.vendor_tabs to authenticated;
drop policy if exists vendor_tables_team on public.vendor_tables;
create policy vendor_tables_team on public.vendor_tables for select to authenticated
  using (public.vendor_perm(vendor_id, 'orders_view') or public.is_admin());
drop policy if exists vendor_tabs_team on public.vendor_tabs;
create policy vendor_tabs_team on public.vendor_tabs for select to authenticated
  using (public.vendor_perm(vendor_id, 'orders_view') or public.is_admin());

-- =====================================================================================================
-- 2. Orders and order items
-- =====================================================================================================
alter table public.orders add column if not exists channel    text not null default 'online';
alter table public.orders add column if not exists table_id   uuid references public.vendor_tables(id);
alter table public.orders add column if not exists table_name text;
alter table public.orders add column if not exists tab_id     uuid references public.vendor_tabs(id);
alter table public.orders add column if not exists round_no   int;
alter table public.orders add column if not exists placed_by  uuid;
alter table public.orders add column if not exists client_key text;
alter table public.orders alter column consumer_id drop not null;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'orders_channel_ck') then
    alter table public.orders add constraint orders_channel_ck check (channel in ('online','waiter','front_desk','table'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'orders_consumer_or_tab_ck') then
    alter table public.orders add constraint orders_consumer_or_tab_ck check (consumer_id is not null or tab_id is not null);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'orders_dinein_tab_ck') then
    alter table public.orders add constraint orders_dinein_tab_ck
      check ((fulfilment = 'dine_in') = (tab_id is not null) and (tab_id is null or channel <> 'online'));
  end if;
end $$;
alter table public.orders drop constraint if exists orders_fulfilment_check;
alter table public.orders add constraint orders_fulfilment_check check (fulfilment in ('pickup','delivery','dine_in'));
alter table public.orders drop constraint if exists orders_payment_matches;
alter table public.orders add constraint orders_payment_matches check (
  payment_method in ('pay_with_wallet','pay_card_online')
  or (fulfilment in ('pickup','dine_in') and payment_method = 'pay_on_pickup')
  or (fulfilment = 'delivery' and payment_method = 'pay_on_delivery'));
create index if not exists orders_tab_idx on public.orders(tab_id) where tab_id is not null;
create unique index if not exists orders_tab_key_uq on public.orders(tab_id, client_key) where tab_id is not null and client_key is not null;
create index if not exists orders_vendor_channel_idx on public.orders(vendor_id, channel, created_at);
grant select (channel, table_id, table_name, tab_id, round_no, placed_by) on public.orders to authenticated;

alter table public.order_items add column if not exists delivered_qty int not null default 0;
alter table public.order_items add column if not exists delivered_at timestamptz;
alter table public.order_items add column if not exists delivered_by uuid;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'order_items_delivered_ck') then
    alter table public.order_items add constraint order_items_delivered_ck check (delivered_qty >= 0 and delivered_qty <= quantity);
  end if;
end $$;
grant select (delivered_qty, delivered_at) on public.order_items to authenticated;

create table if not exists public.order_item_serves (
  id         uuid primary key default gen_random_uuid(),
  item_id    uuid not null references public.order_items(id) on delete cascade,
  order_id   uuid not null,
  tab_id     uuid,
  vendor_id  uuid not null,
  qty        int not null check (qty between 1 and 99),
  batch      uuid,                       -- one "serve the whole ticket" tap = one batch, undone together
  client_key text check (client_key is null or char_length(client_key) <= 80),
  served_by  uuid,
  served_at  timestamptz not null default now(),
  undone_at  timestamptz,
  undone_by  uuid
);
create unique index if not exists order_item_serves_key_uq on public.order_item_serves(item_id, client_key) where client_key is not null;
create index if not exists order_item_serves_tab_idx on public.order_item_serves(tab_id, served_at desc);
alter table public.order_item_serves enable row level security;
revoke all on public.order_item_serves from public, anon, authenticated;

-- =====================================================================================================
-- 3. The dine-in insert trigger (sorts first: orders_00_dinein runs before orders_throttle and every trg_orders_* trigger)
--    cc.dinein is set only by vendor_tab_add_round. Without it every order is an online order with no tab.
-- =====================================================================================================
create or replace function public.orders_dinein_trg() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare d jsonb; t public.vendor_tabs;
begin
  begin d := nullif(current_setting('cc.dinein', true), '')::jsonb; exception when others then d := null; end;
  if d is null or jsonb_typeof(d) <> 'object' then
    if new.fulfilment = 'dine_in' or new.tab_id is not null then raise exception 'Dine-in tickets are added from a table tab on the Order Board'; end if;
    new.channel := 'online'; new.table_id := null; new.table_name := null; new.round_no := null; new.placed_by := null; new.client_key := null;
    return new;
  end if;
  select * into t from public.vendor_tabs where id = (d->>'tab')::uuid;
  if not found or t.status <> 'open' or t.vendor_id <> new.vendor_id then raise exception 'This tab is not open'; end if;
  if auth.uid() is null or not public.vendor_perm(t.vendor_id, 'orders_update') then raise exception 'Only the shop team can add to a tab'; end if;
  new.consumer_id := null; new.fulfilment := 'dine_in'; new.payment_method := 'pay_on_pickup';
  new.channel := case when d->>'channel' in ('waiter','front_desk') then d->>'channel' else 'waiter' end;
  new.table_id := t.table_id; new.table_name := t.table_name; new.tab_id := t.id;
  new.round_no := (d->>'round')::int; new.placed_by := auth.uid(); new.client_key := nullif(d->>'key', '');
  new.contact_name := coalesce(t.party_name, 'Guest'); new.contact_phone := null;
  new.delivery_address := null; new.delivery_area := null; new.pickup_slot_start := null;
  return new;
end $$;
revoke all on function public.orders_dinein_trg() from public, anon, authenticated;
drop trigger if exists orders_00_dinein on public.orders;
create trigger orders_00_dinein before insert on public.orders for each row execute function public.orders_dinein_trg();

-- dine-in never waits for opening hours (staff are serving at the table), and Ready -> Completed is allowed like pickup
select public._cc_patch_fn('public.orders_template_hours_trg()'::regprocedure,
  '  if public._shop_open_at(new.vendor_id, now()) then',
  '  if new.fulfilment = ''dine_in'' or public._shop_open_at(new.vendor_id, now()) then');
select public._cc_patch_fn('public.orders_waiting_trg()'::regprocedure,
  'new.placed_while_closed := public._template_live(new.vendor_id) is not null',
  'new.placed_while_closed := new.fulfilment is distinct from ''dine_in'' and public._template_live(new.vendor_id) is not null');
select public._cc_patch_fn('public.orders_before_update()'::regprocedure,
  'and new.status = ''completed''        and old.fulfilment = ''pickup'' then true',
  'and new.status = ''completed''        and old.fulfilment in (''pickup'',''dine_in'') then true');
-- money: dine-in has no delivery fee and is not blocked by "pickup off" (VAT works as for pickup)
select public._cc_patch_fn('public._order_money(uuid,numeric,numeric,text,text)'::regprocedure,
  E'  elsif p_ful = ''delivery'' then\n    if not del_on',
  E'  elsif p_ful = ''dine_in'' then\n    null;   -- v1.33: served at the table\n  elsif p_ful = ''delivery'' then\n    if not del_on');
-- team bell for a new dine-in ticket names the table
select public._cc_patch_fn('public.trg_rt_order_new()'::regprocedure,
  'select id, order_number, vendor_id, total_xcd, fulfilment into o',
  'select id, order_number, vendor_id, total_xcd, fulfilment, table_name into o');
select public._cc_patch_fn('public.trg_rt_order_new()'::regprocedure,
  'case when o.fulfilment = ''delivery'' then ''Delivery'' else ''Pickup'' end',
  'case when o.fulfilment = ''delivery'' then ''Delivery'' when o.fulfilment = ''dine_in'' then ''Dine-in · '' || coalesce(o.table_name, ''table'') else ''Pickup'' end');

create or replace function public._rt_status_label(p_status text, p_fulfilment text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case p_status
    when 'placed' then 'Placed'
    when 'confirmed' then 'Confirmed by the vendor'
    when 'ready' then case when p_fulfilment = 'delivery' then 'Packed and ready for delivery' when p_fulfilment = 'dine_in' then 'Ready to serve' else 'Ready for pickup' end
    when 'out_for_delivery' then 'Out for delivery'
    when 'completed' then case when p_fulfilment = 'delivery' then 'Delivered' when p_fulfilment = 'dine_in' then 'Served' else 'Collected' end
    when 'cancelled' then 'Cancelled'
    else p_status end $$;

-- customer reports count customers, so tab tickets (no customer) stay out of them (sales totals still include them)
do $$
declare r record;
begin
  for r in select * from (values
    ('public.vendor_customer_report(uuid,date,date,integer)', 'o.payment_status <> ''refunded''),', 'o.payment_status <> ''refunded'' and o.consumer_id is not null),'),
    ('public.vendor_clv_report(uuid,integer)',                'o.payment_status <> ''refunded''),', 'o.payment_status <> ''refunded'' and o.consumer_id is not null),'),
    ('public.vendor_fraud_monitor(uuid,integer)',             'o.created_at >= t0 and o.created_at < t1),', 'o.created_at >= t0 and o.created_at < t1 and o.consumer_id is not null),'),
    ('public.vendor_credit_readiness(uuid)',                  'select o.consumer_id, count(*) as n from public.orders o where o.vendor_id = p_vendor and', 'select o.consumer_id, count(*) as n from public.orders o where o.consumer_id is not null and o.vendor_id = p_vendor and'),
    ('public._bench_metrics(uuid,text,uuid,timestamp with time zone,timestamp with time zone)',
       'where b.status <> ''cancelled'' and b.payment_status <> ''refunded'' group by b.id, b.consumer_id',
       'where b.status <> ''cancelled'' and b.payment_status <> ''refunded'' and b.consumer_id is not null group by b.id, b.consumer_id'),
    ('public.admin_pa_flags(date,date)', 'where o.created_at >= lo and o.created_at < hi group by o.consumer_id',
       'where o.created_at >= lo and o.created_at < hi and o.consumer_id is not null group by o.consumer_id')
  ) as x(fn, a, b) loop
    if to_regprocedure(r.fn) is not null then perform public._cc_patch_fn(to_regprocedure(r.fn), r.a, r.b); end if;
  end loop;
end $$;

-- =====================================================================================================
-- 4. Helpers
-- =====================================================================================================
-- the shop may use tables at all (Pizzeria / Restaurant, the board gate)
create or replace function public._tab_shop_ok(p_vendor uuid) returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public._board_shop(p_vendor) then raise exception 'Tables and tabs are for Pizzeria and Restaurant shops.'; end if;
end $$;
revoke all on function public._tab_shop_ok(uuid) from public, anon, authenticated;

create or replace function public._tab_can_manage(p_vendor uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select public.vendor_perm(p_vendor, 'vendor_edit') or public.vendor_perm(p_vendor, 'products_edit') $$;
revoke all on function public._tab_can_manage(uuid) from public, anon, authenticated;

-- what is still owed on one order (same sum vendor_record_payment uses)
create or replace function public._order_balance(p_order uuid) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select greatest(round(o.total_xcd - coalesce((select sum(p.amount_xcd) from public.order_payments p where p.order_id = o.id and not p.voided), 0), 2), 0)
    from public.orders o where o.id = p_order $$;
revoke all on function public._order_balance(uuid) from public, anon, authenticated;

-- money and service summary of a tab, always worked out from its orders (cancelled tickets do not count)
create or replace function public._tab_sums(p_tab uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'rounds', count(*) filter (where o.status <> 'cancelled'),
    'subtotal_xcd', coalesce(sum(o.subtotal_xcd) filter (where o.status <> 'cancelled'), 0),
    'discount_xcd', coalesce(sum(o.discount_xcd) filter (where o.status <> 'cancelled'), 0),
    'tax_xcd', coalesce(sum(o.tax_xcd) filter (where o.status <> 'cancelled'), 0),
    'total_xcd', coalesce(sum(o.total_xcd) filter (where o.status <> 'cancelled'), 0),
    'savings_xcd', coalesce(sum(o.savings_xcd) filter (where o.status <> 'cancelled'), 0),
    'paid_xcd', coalesce(sum(o.total_xcd - public._order_balance(o.id)) filter (where o.status <> 'cancelled'), 0),
    'balance_xcd', coalesce(sum(public._order_balance(o.id)) filter (where o.status <> 'cancelled'), 0),
    'tickets_new', count(*) filter (where o.status = 'placed'),
    'tickets_prep', count(*) filter (where o.status = 'confirmed'),
    'tickets_ready', count(*) filter (where o.status = 'ready'),
    'items', coalesce((select sum(i.quantity) from public.order_items i join public.orders x on x.id = i.order_id where x.tab_id = p_tab and x.status <> 'cancelled'), 0),
    'unserved', coalesce((select sum(i.quantity - i.delivered_qty) from public.order_items i join public.orders x on x.id = i.order_id where x.tab_id = p_tab and x.status <> 'cancelled'), 0),
    'unserved_ready', coalesce((select sum(i.quantity - i.delivered_qty) from public.order_items i join public.orders x on x.id = i.order_id where x.tab_id = p_tab and x.status = 'ready'), 0))
  from public.orders o where o.tab_id = p_tab $$;
revoke all on function public._tab_sums(uuid) from public, anon, authenticated;

-- free | seated | cooking | ready | served  (for the Tables grid)
create or replace function public._tab_state(p_sums jsonb) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case
    when p_sums is null then 'free'
    when coalesce((p_sums->>'rounds')::int, 0) = 0 then 'seated'
    when coalesce((p_sums->>'unserved_ready')::int, 0) > 0 then 'ready'
    when coalesce((p_sums->>'tickets_new')::int, 0) + coalesce((p_sums->>'tickets_prep')::int, 0) > 0 then 'cooking'
    else 'served' end $$;
revoke all on function public._tab_state(jsonb) from public, anon, authenticated;

-- the whole tab: header, rounds with items and served state, payments, totals
create or replace function public._tab_json(p_tab uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare t public.vendor_tabs; s jsonb; v record;
begin
  select * into t from public.vendor_tabs where id = p_tab;
  if not found then return null; end if;
  s := public._tab_sums(t.id);
  select vd.name, vd.location, (select n.vendor_number from public.vendor_numbers n where n.vendor_id = vd.id) as num into v
    from public.vendors vd where vd.id = t.vendor_id;
  return jsonb_build_object(
    'id', t.id, 'tab_number', t.tab_number, 'vendor_id', t.vendor_id, 'vendor_name', v.name, 'vendor_location', v.location, 'vendor_number', v.num,
    'table_id', t.table_id, 'table_name', t.table_name, 'party_name', t.party_name, 'covers', t.covers, 'status', t.status,
    'opened_at', t.opened_at, 'opened_by_name', (select p.full_name from public.profiles p where p.id = t.opened_by),
    'closed_at', t.closed_at, 'closed_by_name', (select p.full_name from public.profiles p where p.id = t.closed_by),
    'close_method', t.close_method, 'close_note', t.close_note,
    'state', case when t.status = 'closed' then 'closed' else public._tab_state(s) end,
    'can_update', public.vendor_perm(t.vendor_id, 'orders_update'),
    'can_close', t.status = 'open' and coalesce((s->>'tickets_new')::int, 0) + coalesce((s->>'tickets_prep')::int, 0) = 0,
    'undo_seconds', 120, 'now', now(),
    'totals', s,
    'rounds', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'order_number', o.order_number, 'round_no', o.round_no, 'status', o.status, 'channel', o.channel,
        'created_at', o.created_at, 'ready_estimate_at', o.ready_estimate_at, 'notes', o.notes,
        'placed_by_name', (select p.full_name from public.profiles p where p.id = o.placed_by),
        'subtotal_xcd', o.subtotal_xcd, 'discount_xcd', o.discount_xcd, 'discount_label', o.discount_label, 'discount_source', o.discount_source,
        'tax_xcd', o.tax_xcd, 'tax_rate_pct', o.tax_rate_pct, 'tax_inclusive', o.tax_inclusive, 'vendor_vat_number', o.vendor_vat_number,
        'total_xcd', o.total_xcd, 'savings_xcd', o.savings_xcd, 'balance_xcd', public._order_balance(o.id),
        'cancel_reason', o.cancel_reason,
        'items', coalesce((select jsonb_agg(jsonb_build_object(
            'id', i.id, 'product_name', i.product_name, 'options_summary', i.options_summary, 'line_note', i.line_note,
            'quantity', i.quantity, 'delivered_qty', i.delivered_qty, 'delivered_at', i.delivered_at,
            'unit_price_xcd', i.unit_price_xcd, 'line_total_xcd', i.line_total_xcd, 'regular_unit_price_xcd', to_jsonb(i)->'regular_unit_price_xcd',
            'undo', (select jsonb_build_object('serve_id', sv.id, 'qty', sv.qty, 'batch', sv.batch, 'until', sv.served_at + interval '120 seconds')
                       from public.order_item_serves sv where sv.item_id = i.id and sv.undone_at is null and sv.served_at > now() - interval '120 seconds'
                      order by sv.served_at desc limit 1))
            order by i.product_name, i.id) from public.order_items i where i.order_id = o.id), '[]'::jsonb))
        order by o.round_no, o.created_at) from public.orders o where o.tab_id = t.id), '[]'::jsonb),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('order_number', o.order_number, 'amount_xcd', p.amount_xcd, 'method', p.method,
        'kind', p.kind, 'created_at', p.created_at, 'voided', p.voided) order by p.created_at)
        from public.order_payments p join public.orders o on o.id = p.order_id where o.tab_id = t.id), '[]'::jsonb));
end $$;
revoke all on function public._tab_json(uuid) from public, anon, authenticated;

-- =====================================================================================================
-- 5. Tables: grid + settings
-- =====================================================================================================
create or replace function public.vendor_tables_board(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then raise exception 'Only the shop team can see tables'; end if;
  perform public._tab_shop_ok(p_vendor);
  return jsonb_build_object('vendor_id', p_vendor,
    'can_update', public.vendor_perm(p_vendor, 'orders_update'), 'can_manage', public._tab_can_manage(p_vendor), 'now', now(),
    'tables', coalesce((select jsonb_agg(x.j order by x.position, x.nm) from (
        select tb.position, lower(tb.name) as nm, jsonb_build_object('id', tb.id, 'name', tb.name, 'seats', tb.seats, 'position', tb.position,
          'storefront_id', tb.storefront_id,
          'tab', case when tt.id is not null then jsonb_build_object('id', tt.id, 'tab_number', tt.tab_number, 'party_name', tt.party_name,
                    'covers', tt.covers, 'opened_at', tt.opened_at, 'totals', public._tab_sums(tt.id), 'state', public._tab_state(public._tab_sums(tt.id))) end,
          'state', case when tt.id is null then 'free' else public._tab_state(public._tab_sums(tt.id)) end) as j
        from public.vendor_tables tb left join public.vendor_tabs tt on tt.table_id = tb.id and tt.status = 'open'
       where tb.vendor_id = p_vendor and tb.active) x), '[]'::jsonb),
    'archived', coalesce((select jsonb_agg(jsonb_build_object('id', tb.id, 'name', tb.name, 'seats', tb.seats) order by lower(tb.name))
        from public.vendor_tables tb where tb.vendor_id = p_vendor and not tb.active), '[]'::jsonb),
    'closed_today', coalesce((select jsonb_agg(jsonb_build_object('id', tt.id, 'tab_number', tt.tab_number, 'table_name', tt.table_name,
          'party_name', tt.party_name, 'closed_at', tt.closed_at, 'total_xcd', tt.total_xcd, 'close_method', tt.close_method) order by tt.closed_at desc)
        from public.vendor_tabs tt where tt.vendor_id = p_vendor and tt.status = 'closed' and tt.closed_at > now() - interval '18 hours'), '[]'::jsonb),
    'storefronts', coalesce((select jsonb_agg(jsonb_build_object('id', sf.id, 'name', sf.name) order by sf.is_primary desc, sf.position)
        from public.storefronts sf where sf.vendor_id = p_vendor and public._sf_active(sf)), '[]'::jsonb));
end $$;
revoke all on function public.vendor_tables_board(uuid) from public, anon;
grant execute on function public.vendor_tables_board(uuid) to authenticated;

-- p_tables: [{id?, name, seats?, position?, active?, storefront_id?}]. Rows not listed are left alone; a table is never deleted,
-- only archived (active=false), and not while it has an open tab.
create or replace function public.vendor_tables_save(p_vendor uuid, p_tables jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare e jsonb; tid uuid; nm text; st int; pos int; act boolean; sf uuid; cur public.vendor_tables; n int := 0;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  if not public._tab_can_manage(p_vendor) then raise exception 'Only the owner or a sub-admin can set up tables'; end if;
  perform public._tab_shop_ok(p_vendor);
  if p_tables is null or jsonb_typeof(p_tables) <> 'array' then raise exception 'Send a list of tables'; end if;
  if jsonb_array_length(p_tables) > 200 then raise exception 'Up to 200 tables'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cc_tables:' || p_vendor::text, 0));
  for e in select * from jsonb_array_elements(p_tables) loop
    n := n + 1;
    if jsonb_typeof(e) <> 'object' then raise exception 'Table % is not valid', n; end if;
    begin
      tid := nullif(e->>'id', '')::uuid;
      st := nullif(e->>'seats', '')::int;
      pos := coalesce(nullif(e->>'position', '')::int, n * 10);
      sf := nullif(e->>'storefront_id', '')::uuid;
    exception when others then raise exception 'Table % has a value that is not valid', n; end;
    nm := btrim(coalesce(e->>'name', ''));
    act := coalesce((e->>'active')::boolean, true);
    if char_length(nm) < 1 or char_length(nm) > 30 then raise exception 'Give each table a name or number (up to 30 characters)'; end if;
    if st is not null and (st < 1 or st > 99) then raise exception 'Seats must be 1 to 99 (%)', nm; end if;
    if pos < 0 or pos > 100000 then pos := n * 10; end if;
    if sf is not null and not exists (select 1 from public.storefronts s where s.id = sf and s.vendor_id = p_vendor) then
      raise exception 'That storefront is not part of this shop'; end if;
    if tid is not null then
      select * into cur from public.vendor_tables where id = tid and vendor_id = p_vendor for update;
      if not found then raise exception 'Table not found'; end if;
      if cur.active and not act and exists (select 1 from public.vendor_tabs t where t.table_id = tid and t.status = 'open') then
        raise exception 'Close the open tab on % before removing it', cur.name; end if;
      begin
        update public.vendor_tables set name = nm, seats = st, position = pos, active = act, storefront_id = sf, updated_at = now() where id = tid;
      exception when unique_violation then raise exception 'There is already a table called %', nm; end;
    else
      if act and (select count(*) from public.vendor_tables where vendor_id = p_vendor and active) >= 200 then raise exception 'Up to 200 tables'; end if;
      begin
        insert into public.vendor_tables(vendor_id, name, seats, position, active, storefront_id) values (p_vendor, nm, st, pos, act, sf);
      exception when unique_violation then raise exception 'There is already a table called %', nm; end;
    end if;
  end loop;
  return public.vendor_tables_board(p_vendor);
end $$;
revoke all on function public.vendor_tables_save(uuid, jsonb) from public, anon;
grant execute on function public.vendor_tables_save(uuid, jsonb) to authenticated;

-- =====================================================================================================
-- 6. Tabs
-- =====================================================================================================
create or replace function public.vendor_tab_open(p_table uuid, p_party text default null, p_covers int default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare tb public.vendor_tables; t public.vendor_tabs; pn text := nullif(btrim(coalesce(p_party, '')), '');
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  select * into tb from public.vendor_tables where id = p_table for update;
  if not found or not public.vendor_perm(tb.vendor_id, 'orders_update') then raise exception 'Table not found'; end if;
  perform public._tab_shop_ok(tb.vendor_id);
  if not tb.active then raise exception 'This table has been removed'; end if;
  if char_length(coalesce(pn, '')) > 60 then raise exception 'Name is too long (max 60 characters)'; end if;
  if p_covers is not null and (p_covers < 1 or p_covers > 99) then raise exception 'Guests must be 1 to 99'; end if;
  select * into t from public.vendor_tabs where table_id = tb.id and status = 'open';
  if found then raise exception 'TAB_OPEN: % already has an open tab (%). Add to it or close it first.', tb.name, t.tab_number; end if;
  begin
    insert into public.vendor_tabs(vendor_id, table_id, table_name, party_name, covers, opened_by)
      values (tb.vendor_id, tb.id, tb.name, pn, p_covers, auth.uid()) returning * into t;
  exception when unique_violation then raise exception 'TAB_OPEN: % already has an open tab. Add to it or close it first.', tb.name; end;
  return public._tab_json(t.id);
end $$;
revoke all on function public.vendor_tab_open(uuid, text, int) from public, anon;
grant execute on function public.vendor_tab_open(uuid, text, int) to authenticated;

create or replace function public.vendor_tab_update(p_tab uuid, p_party text default null, p_covers int default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.vendor_tabs; pn text := nullif(btrim(coalesce(p_party, '')), '');
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  select * into t from public.vendor_tabs where id = p_tab for update;
  if not found or not public.vendor_perm(t.vendor_id, 'orders_update') then raise exception 'Tab not found'; end if;
  if t.status <> 'open' then raise exception 'This tab is closed'; end if;
  if char_length(coalesce(pn, '')) > 60 then raise exception 'Name is too long (max 60 characters)'; end if;
  if p_covers is not null and (p_covers < 1 or p_covers > 99) then raise exception 'Guests must be 1 to 99'; end if;
  update public.vendor_tabs set party_name = pn, covers = p_covers, updated_at = now() where id = t.id;
  return public._tab_json(t.id);
end $$;
revoke all on function public.vendor_tab_update(uuid, text, int) from public, anon;
grant execute on function public.vendor_tab_update(uuid, text, int) to authenticated;

create or replace function public.vendor_tab_get(p_tab uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare t public.vendor_tabs;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  select * into t from public.vendor_tabs where id = p_tab;
  if not found or not (public.vendor_perm(t.vendor_id, 'orders_view') or public.is_admin()) then raise exception 'Tab not found'; end if;
  return public._tab_json(t.id);
end $$;
revoke all on function public.vendor_tab_get(uuid) from public, anon;
grant execute on function public.vendor_tab_get(uuid) to authenticated;

-- one round = one kitchen ticket. p_cart is the same cart shape place_order takes (product_id, quantity, selections, note);
-- every price is worked out again on the server. p_key makes a retry on a poor connection safe (same key = same round).
-- p_channel: 'waiter' (default) or 'front_desk'.
create or replace function public.vendor_tab_add_round(p_tab uuid, p_cart jsonb, p_note text default null, p_key text default null,
                                                       p_channel text default 'waiter') returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.vendor_tabs; tb public.vendor_tables; ex public.orders; vs uuid[]; rnd int; res jsonb; oid uuid; o public.orders;
        k text := nullif(btrim(coalesce(p_key, '')), ''); plan jsonb;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  select * into t from public.vendor_tabs where id = p_tab for update;
  if not found or not public.vendor_perm(t.vendor_id, 'orders_update') then raise exception 'Tab not found'; end if;
  if k is not null and char_length(k) > 80 then raise exception 'Key too long'; end if;
  if k is not null then
    select * into ex from public.orders where tab_id = t.id and client_key = k;
    if found then
      return jsonb_build_object('repeat', true, 'order_id', ex.id, 'order_number', ex.order_number, 'round_no', ex.round_no,
        'status', ex.status, 'total_xcd', ex.total_xcd, 'ready_estimate_at', ex.ready_estimate_at, 'tab', public._tab_json(t.id));
    end if;
  end if;
  if t.status <> 'open' then raise exception 'This tab is closed'; end if;
  perform public._tab_shop_ok(t.vendor_id);
  if coalesce(p_channel, 'waiter') not in ('waiter','front_desk') then raise exception 'Unknown channel'; end if;
  if p_cart is null or jsonb_typeof(p_cart) not in ('array','object') then raise exception 'Add at least one item'; end if;
  vs := public._order_throttle_vendors(p_cart);
  if vs is null or array_length(vs, 1) is null then raise exception 'Add at least one item'; end if;
  if vs <> array[t.vendor_id] then raise exception 'Only this shop''s menu items can go on the tab'; end if;
  select coalesce(max(round_no), 0) + 1 into rnd from public.orders where tab_id = t.id;
  select * into tb from public.vendor_tables where id = t.table_id;
  perform set_config('cc.dinein', jsonb_build_object('tab', t.id, 'round', rnd, 'channel', coalesce(p_channel, 'waiter'), 'key', k)::text, true);
  plan := case when tb.storefront_id is not null then jsonb_build_object(t.vendor_id::text, jsonb_build_object('storefront_id', tb.storefront_id)) end;
  perform set_config('cc.order_plan', coalesce(plan::text, ''), true);
  res := public.place_order(p_cart, 'pickup', '0000000', null, p_note, coalesce(t.party_name, 'Guest'));
  perform set_config('cc.dinein', '', true);
  perform set_config('cc.order_plan', '', true);
  if jsonb_typeof(res) = 'object' and res ? 'error' then return res; end if;   -- throttled: logged + alerted, nothing created
  oid := (res->0->>'id')::uuid;
  if oid is null then raise exception 'The round could not be added'; end if;
  perform public.vendor_order_accept(oid, null);                           -- waiter tickets land accepted (Preparing)
  select * into o from public.orders where id = oid;
  update public.vendor_tabs set updated_at = now() where id = t.id;
  return jsonb_build_object('order_id', o.id, 'order_number', o.order_number, 'round_no', o.round_no, 'status', o.status,
    'total_xcd', o.total_xcd, 'ready_estimate_at', o.ready_estimate_at, 'tab', public._tab_json(t.id));
end $$;
revoke all on function public.vendor_tab_add_round(uuid, jsonb, text, text, text) from public, anon;
grant execute on function public.vendor_tab_add_round(uuid, jsonb, text, text, text) to authenticated;

-- ---------- served ticks ----------
-- p_qty null = everything still to serve on that line. p_key makes a double tap / retry safe.
create or replace function public.vendor_tab_serve(p_item uuid, p_qty int default null, p_key text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare i public.order_items; o public.orders; t public.vendor_tabs; left_q int; q int; sv public.order_item_serves; k text := nullif(btrim(coalesce(p_key, '')), '');
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  select * into i from public.order_items where id = p_item for update;
  if not found then raise exception 'Item not found'; end if;
  select * into o from public.orders where id = i.order_id;
  if o.tab_id is null or not public.vendor_perm(o.vendor_id, 'orders_update') then raise exception 'Item not found'; end if;
  if k is not null then
    select * into sv from public.order_item_serves where item_id = i.id and client_key = k;
    if found then return jsonb_build_object('repeat', true, 'serve_id', sv.id, 'item_id', i.id, 'delivered_qty', i.delivered_qty, 'quantity', i.quantity); end if;
  end if;
  select * into t from public.vendor_tabs where id = o.tab_id;
  if t.status <> 'open' then raise exception 'This tab is closed'; end if;
  if o.status = 'cancelled' then raise exception 'This ticket was cancelled'; end if;
  left_q := i.quantity - i.delivered_qty;
  if left_q <= 0 then raise exception 'Already served'; end if;
  q := coalesce(p_qty, left_q);
  if q < 1 then raise exception 'Serve at least one'; end if;
  if q > left_q then raise exception 'Only % left to serve on this line', left_q; end if;
  insert into public.order_item_serves(item_id, order_id, tab_id, vendor_id, qty, client_key, served_by)
    values (i.id, o.id, t.id, o.vendor_id, q, k, auth.uid()) returning * into sv;
  update public.order_items set delivered_qty = delivered_qty + q, delivered_at = now(), delivered_by = auth.uid() where id = i.id returning * into i;
  return jsonb_build_object('serve_id', sv.id, 'item_id', i.id, 'delivered_qty', i.delivered_qty, 'quantity', i.quantity,
    'undo_until', sv.served_at + interval '120 seconds');
end $$;
revoke all on function public.vendor_tab_serve(uuid, int, text) from public, anon;
grant execute on function public.vendor_tab_serve(uuid, int, text) to authenticated;

-- everything still to serve on one ticket, as one batch (one undo)
create or replace function public.vendor_tab_serve_ticket(p_order uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orders; t public.vendor_tabs; b uuid := gen_random_uuid(); n int := 0; r record;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or o.tab_id is null or not public.vendor_perm(o.vendor_id, 'orders_update') then raise exception 'Ticket not found'; end if;
  select * into t from public.vendor_tabs where id = o.tab_id;
  if t.status <> 'open' then raise exception 'This tab is closed'; end if;
  if o.status = 'cancelled' then raise exception 'This ticket was cancelled'; end if;
  for r in select * from public.order_items where order_id = o.id and delivered_qty < quantity order by id for update loop
    insert into public.order_item_serves(item_id, order_id, tab_id, vendor_id, qty, batch, served_by)
      values (r.id, o.id, t.id, o.vendor_id, r.quantity - r.delivered_qty, b, auth.uid());
    update public.order_items set delivered_qty = quantity, delivered_at = now(), delivered_by = auth.uid() where id = r.id;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'Everything on this ticket is already served'; end if;
  return jsonb_build_object('batch', b, 'lines', n, 'undo_until', now() + interval '120 seconds');
end $$;
revoke all on function public.vendor_tab_serve_ticket(uuid) from public, anon;
grant execute on function public.vendor_tab_serve_ticket(uuid) to authenticated;

-- undo one tick (p_serve) or one whole-ticket batch (p_batch), within 120 seconds, while the tab is open
create or replace function public.vendor_tab_serve_undo(p_serve uuid default null, p_batch uuid default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare sv public.order_item_serves; t public.vendor_tabs; n int := 0;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  if (p_serve is null) = (p_batch is null) then raise exception 'Say which tick to undo'; end if;
  for sv in select * from public.order_item_serves where (id = p_serve or batch = p_batch) order by served_at for update loop
    if not public.vendor_perm(sv.vendor_id, 'orders_update') then raise exception 'Not found'; end if;
    if sv.undone_at is not null then continue; end if;
    if sv.served_at < now() - interval '120 seconds' then raise exception 'Too late to undo (2 minutes have passed)'; end if;
    select * into t from public.vendor_tabs where id = sv.tab_id;
    if t.status <> 'open' then raise exception 'This tab is closed'; end if;
    update public.order_item_serves set undone_at = now(), undone_by = auth.uid() where id = sv.id;
    update public.order_items set delivered_qty = greatest(delivered_qty - sv.qty, 0) where id = sv.item_id;
    n := n + 1;
  end loop;
  if n = 0 and not exists (select 1 from public.order_item_serves where id = p_serve or batch = p_batch) then raise exception 'Not found'; end if;
  return jsonb_build_object('undone', n);
end $$;
revoke all on function public.vendor_tab_serve_undo(uuid, uuid) from public, anon;
grant execute on function public.vendor_tab_serve_undo(uuid, uuid) to authenticated;

-- ---------- paying and closing ----------
-- record money received (cash or card at the counter) against the tab, spread over its tickets oldest first.
-- p_amount null = the whole balance. Never more than the balance (a tab cannot be over-paid).
create or replace function public._tab_record(t public.vendor_tabs, p_method text, p_amount numeric, p_note text) returns numeric
language plpgsql security definer set search_path = public, pg_temp as $$
declare bal numeric; amt numeric; left_amt numeric; r record; b numeric;
begin
  if coalesce(p_method, '') not in ('cash','card') then raise exception 'Choose cash or card'; end if;
  bal := coalesce((public._tab_sums(t.id)->>'balance_xcd')::numeric, 0);
  if bal <= 0 then raise exception 'Nothing is owed on this tab'; end if;
  amt := round(coalesce(p_amount, bal), 2);
  if amt <= 0 then raise exception 'Enter the amount received'; end if;
  if amt > bal then raise exception 'That is more than the balance (EC$%)', to_char(bal, 'FM999990.00'); end if;
  left_amt := amt;
  for r in select o.id from public.orders o where o.tab_id = t.id and o.status <> 'cancelled' order by o.round_no, o.created_at loop
    exit when left_amt <= 0;
    b := public._order_balance(r.id);
    continue when b <= 0;
    if left_amt >= b then
      perform public.vendor_record_payment(r.id, 'full', null, p_method, coalesce(p_note, 'Tab ' || t.tab_number));
      left_amt := left_amt - b;
    else
      perform public.vendor_record_payment(r.id, 'partial', left_amt, p_method, coalesce(p_note, 'Tab ' || t.tab_number));
      left_amt := 0;
    end if;
  end loop;
  return amt;
end $$;
revoke all on function public._tab_record(public.vendor_tabs, text, numeric, text) from public, anon, authenticated;

create or replace function public.vendor_tab_pay(p_tab uuid, p_method text, p_amount numeric default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.vendor_tabs; amt numeric; nt text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  select * into t from public.vendor_tabs where id = p_tab for update;
  if not found or not public.vendor_perm(t.vendor_id, 'orders_update') then raise exception 'Tab not found'; end if;
  if t.status <> 'open' then raise exception 'This tab is closed'; end if;
  if char_length(coalesce(nt, '')) > 200 then raise exception 'Note is too long (max 200 characters)'; end if;
  amt := public._tab_record(t, p_method, p_amount, nt);
  update public.vendor_tabs set updated_at = now() where id = t.id;
  return jsonb_build_object('recorded_xcd', amt, 'tab', public._tab_json(t.id));
end $$;
revoke all on function public.vendor_tab_pay(uuid, text, numeric, text) from public, anon;
grant execute on function public.vendor_tab_pay(uuid, text, numeric, text) to authenticated;

-- close: refused while a ticket is still New or Preparing (served is not required). Whatever is still owed is recorded with
-- p_method (cash | card). Ready tickets become Completed. The table is free again straight away.
create or replace function public.vendor_tab_close(p_tab uuid, p_method text default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.vendor_tabs; s jsonb; nt text := nullif(btrim(coalesce(p_note, '')), ''); methods text[]; r record;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  select * into t from public.vendor_tabs where id = p_tab for update;
  if not found or not public.vendor_perm(t.vendor_id, 'orders_update') then raise exception 'Tab not found'; end if;
  if t.status <> 'open' then raise exception 'This tab is already closed'; end if;
  if char_length(coalesce(nt, '')) > 200 then raise exception 'Note is too long (max 200 characters)'; end if;
  s := public._tab_sums(t.id);
  if coalesce((s->>'tickets_new')::int, 0) + coalesce((s->>'tickets_prep')::int, 0) > 0 then
    raise exception 'TAB_BUSY: A ticket on this tab is still in the kitchen. Mark it Ready (or cancel it) before closing the tab.'; end if;
  if coalesce((s->>'balance_xcd')::numeric, 0) > 0 then
    if coalesce(p_method, '') not in ('cash','card') then raise exception 'Choose how the bill was paid: cash or card'; end if;
    perform public._tab_record(t, p_method, null, nt);
  end if;
  for r in select id from public.orders where tab_id = t.id and status = 'ready' order by round_no loop
    update public.orders set status = 'completed' where id = r.id;
  end loop;
  s := public._tab_sums(t.id);
  select array_agg(distinct p.method) into methods from public.order_payments p join public.orders o on o.id = p.order_id
   where o.tab_id = t.id and not p.voided;
  update public.vendor_tabs set status = 'closed', closed_at = now(), closed_by = auth.uid(), close_note = nt,
         close_method = case when methods is null then 'none' when array_length(methods, 1) > 1 then 'mixed' else methods[1] end,
         total_xcd = (s->>'total_xcd')::numeric, paid_xcd = (s->>'paid_xcd')::numeric, savings_xcd = (s->>'savings_xcd')::numeric,
         updated_at = now()
   where id = t.id;
  return public._tab_json(t.id);
end $$;
revoke all on function public.vendor_tab_close(uuid, text, text) from public, anon;
grant execute on function public.vendor_tab_close(uuid, text, text) to authenticated;

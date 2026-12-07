-- =====================================================================================================
-- v1.32 Pizzeria Order Board, Phase 1 (Pizzeria_Order_Board_Plan.txt, section 8; Daniel: "use the defaults", t179u)
-- t180u (7 Dec 2026): the board is only for shops that run a live Pizzeria or Restaurant storefront template
--   (any of the vendor's storefronts). Other templates keep the usual order-card status flow, including cancel.
-- Run AFTER storefronts.sql (needs _shop_has_template / _template_live_primary), staff.sql and realtime.sql.
-- Safe to run more than once.
--
--  * orders.cancel_reason / cancel_note: why the shop declined or cancelled (short list + optional note), shown to the customer.
--  * vendor_template_settings.board_ticket_minutes / board_extra_cap_minutes: the wait suggestion is
--      shop ready time (or 20 min if none) + ticket_minutes (default 3) for each order already being made, capped at extra_cap (default 30).
--  * vendor_board(p_vendor)                      : board header facts + suggested wait (needs orders_view)
--  * vendor_board_settings_save(p_vendor, p)     : change the two numbers (needs vendor_edit: owner)
--  * vendor_order_accept(p_order, p_minutes)     : placed -> confirmed and ready in p_minutes, in one step (needs orders_update)
--  * vendor_order_set_eta(p_order, p_minutes, p_add) : set "ready in N minutes from now" or add/remove minutes (orders_update)
--  * vendor_order_decline(p_order, p_reason, p_note) : cancel with a reason (orders_update; a wallet-paid order still needs refunds)
--  The browser still cannot write any of these columns directly (orders has a column grant for status only), and every
--  status change still goes through the existing orders_before_update guard (allowed moves + history).
-- =====================================================================================================

alter table public.orders add column if not exists cancel_reason text;
alter table public.orders add column if not exists cancel_note text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'orders_cancel_reason_ck') then
    alter table public.orders add constraint orders_cancel_reason_ck
      check (cancel_reason is null or cancel_reason in ('too_busy','sold_out','cannot_make','customer_request','other'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'orders_cancel_note_ck') then
    alter table public.orders add constraint orders_cancel_note_ck check (cancel_note is null or char_length(cancel_note) <= 140);
  end if;
end $$;

alter table public.vendor_template_settings add column if not exists board_ticket_minutes int;
alter table public.vendor_template_settings add column if not exists board_extra_cap_minutes int;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'vts_board_ticket_ck') then
    alter table public.vendor_template_settings add constraint vts_board_ticket_ck check (board_ticket_minutes is null or board_ticket_minutes between 0 and 15);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'vts_board_cap_ck') then
    alter table public.vendor_template_settings add constraint vts_board_cap_ck check (board_extra_cap_minutes is null or board_extra_cap_minutes between 0 and 120);
  end if;
end $$;

create index if not exists orders_vendor_open_idx on public.orders(vendor_id, status) where status in ('placed','confirmed','ready');

create or replace function public._board_reason_label(p_reason text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case p_reason
    when 'too_busy' then 'The shop is too busy right now'
    when 'sold_out' then 'An item in your order is sold out'
    when 'cannot_make' then 'The shop cannot make this order'
    when 'customer_request' then 'Cancelled at your request'
    when 'other' then 'Other reason'
  end $$;


-- t180u: the board is only for a live Pizzeria or Restaurant template (the main storefront or any extra one).
create or replace function public._board_template(p_key text) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select p_key in ('pizzeria','restaurant');
$$;

create or replace function public._board_shop(p_vendor uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select public._shop_has_template(p_vendor, 'pizzeria') or public._shop_has_template(p_vendor, 'restaurant');
$$;

-- template of one storefront: the main one uses vendor_layouts; extra storefronts use storefronts.template_key.
-- a missing storefront_id follows the main storefront (the same rule as old orders on the Orders tab).
create or replace function public._board_sf_key(p_vendor uuid, p_storefront uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when p_storefront is null then public._template_live_primary(p_vendor)
    else (select case when s.is_primary then public._template_live_primary(p_vendor) else s.template_key end
            from public.storefronts s where s.id = p_storefront and s.vendor_id = p_vendor)
  end;
$$;

create or replace function public._board_order_ok(p_vendor uuid, p_storefront uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select public._board_shop(p_vendor) and public._board_template(public._board_sf_key(p_vendor, p_storefront));
$$;

-- suggested wait in minutes for a new order at this shop right now
create or replace function public._board_suggest(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.vendor_template_settings; base int; per int; cap int; n int; extra int;
begin
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  base := coalesce(public._shop_ready_minutes(s), 20);
  per := coalesce(s.board_ticket_minutes, 3);
  cap := coalesce(s.board_extra_cap_minutes, 30);
  select count(*)::int into n from public.orders o where o.vendor_id = p_vendor and o.status = 'confirmed' and public._board_order_ok(o.vendor_id, o.storefront_id);
  extra := least(cap, per * n);
  return jsonb_build_object('minutes', least(600, base + extra), 'base', base, 'per_ticket', per, 'cap', cap, 'preparing', n, 'extra', extra,
                            'ready_minutes_set', public._shop_ready_minutes(s) is not null);
end $$;

create or replace function public.vendor_board(p_vendor uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v record; s public.vendor_template_settings;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  if not (public.vendor_perm(p_vendor, 'orders_view') or public.is_admin()) then raise exception 'Only the shop team can open the order board'; end if;
  select id, name, status into v from public.vendors where id = p_vendor;
  if not found then raise exception 'Shop not found'; end if;
  if not public._board_shop(p_vendor) then raise exception 'The Order Board is for Pizzeria and Restaurant shops.'; end if;
  select * into s from public.vendor_template_settings where vendor_id = p_vendor;
  return jsonb_build_object('vendor_id', v.id, 'vendor_name', v.name, 'vendor_status', v.status,
    'can_update', public.vendor_perm(p_vendor, 'orders_update'), 'can_refund', public.vendor_perm(p_vendor, 'refunds'),
    'can_settings', public.vendor_perm(p_vendor, 'vendor_edit'),
    'has_settings_row', s.vendor_id is not null,
    'open_now', case when public._shop_hours_set(p_vendor) then public._shop_open_at(p_vendor, now()) end,
    'busy', coalesce(s.busy_until > now() and s.busy_minutes is not null, false),
    'suggest', public._board_suggest(p_vendor),
    'reasons', jsonb_build_array(
       jsonb_build_object('k','too_busy','t','Too busy right now'), jsonb_build_object('k','sold_out','t','An item is sold out'),
       jsonb_build_object('k','cannot_make','t','We cannot make this'), jsonb_build_object('k','customer_request','t','Customer asked to cancel'),
       jsonb_build_object('k','other','t','Other')),
    'now', now(),
    'include_unassigned', public._board_template(public._template_live_primary(p_vendor)),
    'board_storefronts', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'template_key', x.k) order by x.is_primary desc, x.position, x.created_at)
      from (select sf.id, sf.name, sf.is_primary, sf.position, sf.created_at,
                   case when sf.is_primary then public._template_live_primary(p_vendor) else sf.template_key end as k
              from public.storefronts sf where sf.vendor_id = p_vendor and public._sf_active(sf)) x
     where public._board_template(x.k)), '[]'::jsonb));
end $$;

create or replace function public.vendor_board_settings_save(p_vendor uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare per int; cap int;
begin
  if not public.vendor_perm(p_vendor, 'vendor_edit') then raise exception 'Only the shop owner can change the board settings'; end if;
  if not public._board_shop(p_vendor) then raise exception 'The Order Board is for Pizzeria and Restaurant shops.'; end if;
  begin
    per := nullif(p->>'ticket_minutes', '')::int; cap := nullif(p->>'extra_cap_minutes', '')::int;
  exception when others then raise exception 'Use whole minutes'; end;
  if per is not null and (per < 0 or per > 15) then raise exception 'Minutes per order being made must be 0 to 15'; end if;
  if cap is not null and (cap < 0 or cap > 120) then raise exception 'The most extra minutes must be 0 to 120'; end if;
  insert into public.vendor_template_settings(vendor_id, board_ticket_minutes, board_extra_cap_minutes, updated_at, updated_by)
    values (p_vendor, per, cap, now(), auth.uid())
  on conflict (vendor_id) do update set board_ticket_minutes = excluded.board_ticket_minutes, board_extra_cap_minutes = excluded.board_extra_cap_minutes,
    updated_at = now(), updated_by = auth.uid();
  perform public._audit(p_vendor, 'board_settings_saved', null, jsonb_build_object('ticket_minutes', per, 'extra_cap_minutes', cap));
  return public._board_suggest(p_vendor);
end $$;

-- tell the customer about a new ready time (one unread notice per order: the newest replaces the older one)
create or replace function public._board_eta_notice(p_order uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare o record; vname text; u uuid;
begin
  select id, order_number, vendor_id, consumer_id, ready_estimate_at into o from public.orders where id = p_order;
  if not found or o.consumer_id is null or o.ready_estimate_at is null then return; end if;
  select name into vname from public.vendors where id = o.vendor_id;
  delete from public.notifications where user_id = o.consumer_id and kind = 'order_eta' and ref_id = o.id and read_at is null;
  perform public._rt_add(o.consumer_id, 'order_eta', 'Order ' || o.order_number || ': ready around '
      || to_char(o.ready_estimate_at at time zone 'America/Grenada', 'FMHH12:MI AM') || ' AST',
    coalesce(vname, 'The shop') || ' updated the ready time (about '
      || greatest(0, round(extract(epoch from (o.ready_estimate_at - now())) / 60))::int || ' min from now)',
    'dashboard-consumer.html?order=' || o.id, 'order', o.id, o.vendor_id);
  for u in select * from public._rt_team(o.vendor_id, 'orders_view') loop
    perform public._rt_add(u, 'order_sync', 'Order ' || o.order_number || ' updated', null, 'board.html?v=' || o.vendor_id, 'order', o.id, o.vendor_id, true);
  end loop;
exception when others then
  raise warning 'ready time notice skipped: %', sqlerrm;
end $$;

create or replace function public.vendor_order_accept(p_order uuid, p_minutes int) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orders; m int := p_minutes;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or not public.vendor_perm(o.vendor_id, 'orders_update') then raise exception 'Order not found'; end if;
  if not public._board_order_ok(o.vendor_id, o.storefront_id) then raise exception 'The Order Board is for Pizzeria and Restaurant shops.'; end if;
  if m is null then m := (public._board_suggest(o.vendor_id)->>'minutes')::int; end if;
  if m < 1 or m > 600 then raise exception 'The wait must be 1 to 600 minutes'; end if;
  if o.status = 'confirmed' then   -- already accepted (a repeated tap): nothing more to do
    return jsonb_build_object('id', o.id, 'status', o.status, 'ready_estimate_at', o.ready_estimate_at, 'repeat', true);
  end if;
  if o.status <> 'placed' then raise exception 'This order is already %', lower(public._rt_status_label(o.status, o.fulfilment)); end if;
  update public.orders set status = 'confirmed', ready_estimate_at = now() + make_interval(mins => m) where id = o.id returning * into o;
  perform public._board_eta_notice(o.id);
  return jsonb_build_object('id', o.id, 'status', o.status, 'ready_estimate_at', o.ready_estimate_at);
end $$;

create or replace function public.vendor_order_set_eta(p_order uuid, p_minutes int default null, p_add int default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orders; t timestamptz;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  if (p_minutes is null) = (p_add is null) then raise exception 'Give either the minutes from now or the minutes to add'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or not public.vendor_perm(o.vendor_id, 'orders_update') then raise exception 'Order not found'; end if;
  if not public._board_order_ok(o.vendor_id, o.storefront_id) then raise exception 'The Order Board is for Pizzeria and Restaurant shops.'; end if;
  if o.status not in ('placed','confirmed') then raise exception 'The ready time can only change before the order is ready'; end if;
  if p_minutes is not null then
    if p_minutes < 1 or p_minutes > 600 then raise exception 'The wait must be 1 to 600 minutes'; end if;
    t := now() + make_interval(mins => p_minutes);
  else
    if p_add < -60 or p_add > 120 or p_add = 0 then raise exception 'Add between -60 and 120 minutes'; end if;
    t := greatest(coalesce(o.ready_estimate_at, now()), now()) + make_interval(mins => p_add);
    if t < now() + interval '1 minute' then t := now() + interval '1 minute'; end if;
    if t > now() + interval '600 minutes' then raise exception 'The wait cannot be more than 600 minutes'; end if;
  end if;
  update public.orders set ready_estimate_at = t where id = o.id returning * into o;
  perform public._board_eta_notice(o.id);
  return jsonb_build_object('id', o.id, 'status', o.status, 'ready_estimate_at', o.ready_estimate_at);
end $$;

create or replace function public.vendor_order_decline(p_order uuid, p_reason text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.orders; nt text := nullif(btrim(coalesce(p_note, '')), ''); rb text;
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  if p_reason is null or p_reason not in ('too_busy','sold_out','cannot_make','customer_request','other') then raise exception 'Choose a reason'; end if;
  if char_length(coalesce(nt, '')) > 140 then raise exception 'Keep the note under 140 characters'; end if;
  nt := regexp_replace(nt, '[[:cntrl:]]+', ' ', 'g');
  select * into o from public.orders where id = p_order for update;
  if not found or not public.vendor_perm(o.vendor_id, 'orders_update') then raise exception 'Order not found'; end if;
  if not public._board_order_ok(o.vendor_id, o.storefront_id) then raise exception 'The Order Board is for Pizzeria and Restaurant shops.'; end if;
  if o.status = 'cancelled' then return jsonb_build_object('id', o.id, 'status', o.status, 'repeat', true); end if;
  if o.status not in ('placed','confirmed','ready') then raise exception 'This order can no longer be cancelled'; end if;
  update public.orders set status = 'cancelled', cancel_reason = p_reason, cancel_note = nt where id = o.id returning * into o;
  -- put the reason into the customer's "Cancelled" notice written by the status trigger in this same transaction
  rb := left(public._board_reason_label(p_reason) || coalesce(': ' || nt, ''), 300);
  update public.notifications n set body = left(coalesce(n.body || ' · ', '') || rb, 300)
   where n.user_id = o.consumer_id and n.ref_id = o.id and n.kind = 'order_status' and n.created_at = now();
  delete from public.notifications where user_id = o.consumer_id and kind = 'order_eta' and ref_id = o.id and read_at is null;
  return jsonb_build_object('id', o.id, 'status', o.status, 'cancel_reason', o.cancel_reason, 'cancel_note', o.cancel_note);
end $$;

revoke all on function public._board_reason_label(text), public._board_suggest(uuid), public._board_eta_notice(uuid),
  public._board_template(text), public._board_shop(uuid), public._board_sf_key(uuid, uuid), public._board_order_ok(uuid, uuid) from public, anon, authenticated;
grant execute on function public._board_reason_label(text) to authenticated;
revoke all on function public.vendor_board(uuid), public.vendor_board_settings_save(uuid, jsonb), public.vendor_order_accept(uuid, int),
  public.vendor_order_set_eta(uuid, int, int), public.vendor_order_decline(uuid, text, text) from public, anon;
grant execute on function public.vendor_board(uuid), public.vendor_board_settings_save(uuid, jsonb), public.vendor_order_accept(uuid, int),
  public.vendor_order_set_eta(uuid, int, int), public.vendor_order_decline(uuid, text, text) to authenticated;

notify pgrst, 'reload schema';
